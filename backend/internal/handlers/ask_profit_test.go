package handlers

import (
	"context"
	"encoding/json"
	"reflect"
	"sort"
	"testing"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

// profitOnlyStub отвечает заданным отчётом о прибыли на любой период и помнит запрошенные периоды;
// другие отчёты не заданы (вызов упадёт паникой): /ask по прибыли их не запрашивает.
type profitOnlyStub struct {
	insights.Reports
	report  reports.ProfitReport
	periods []string
}

func (s *profitOnlyStub) Profit(_ context.Context, _ uuid.UUID, period string) (reports.ProfitReport, error) {
	s.periods = append(s.periods, period)
	return s.report, nil
}

func hDate(y int, m time.Month, d int) reports.Date {
	return reports.Date(time.Date(y, m, d, 0, 0, 0, 0, time.UTC))
}

func hI64(v int64) *int64 { return &v }

// augustProfit — август 2026 целиком: прибыль 200 тыс. ₽ против 100 тыс. ₽ в июле, доходы выросли на
// 100 тыс. ₽, расходы те же; ряд из шести завершённых месяцев растёт (серии снижений нет).
func augustProfit() reports.ProfitReport {
	asOf, dataFrom := hDate(2026, time.September, 29), hDate(2020, time.January, 1)
	bps := 10_000
	months := make([]reports.ProfitMonth, 0, 6)
	for i, p := range []int64{50, 60, 70, 80, 100, 200} {
		key := time.Date(2026, time.March+time.Month(i), 1, 0, 0, 0, 0, time.UTC).Format("2006-01")
		kop := p * 1000 * 100
		months = append(months, reports.ProfitMonth{Key: key, ProfitKopecks: hI64(kop), IncomeKopecks: hI64(kop + 300_000_00), ExpenseKopecks: hI64(300_000_00)})
	}
	return reports.ProfitReport{
		AsOf:           &asOf,
		DataFrom:       &dataFrom,
		Period:         &reports.PeriodView{Key: "2026-08", From: hDate(2026, time.August, 1), To: hDate(2026, time.August, 31)},
		IncomeKopecks:  hI64(500_000_00),
		ExpenseKopecks: hI64(300_000_00),
		ProfitKopecks:  hI64(200_000_00),
		Comparison: &reports.ProfitComparison{
			Period:              reports.PeriodView{Key: "2026-07", From: hDate(2026, time.July, 1), To: hDate(2026, time.July, 31)},
			IncomeKopecks:       400_000_00,
			ExpenseKopecks:      300_000_00,
			ProfitKopecks:       100_000_00,
			ProfitChangeKopecks: 100_000_00,
			ProfitChangeBps:     &bps,
		},
		Months: months,
	}
}

// Неверный формат периода у profit отвергает handler до обращения к данным; верный (и отсутствие
// периода) доходит до отчёта.
func TestAskProfitPeriodSyntaxIsCheckedBeforeTheReport(t *testing.T) {
	stub := &profitOnlyStub{}
	h := &AssistantHandler{Reports: stub, Narrator: insights.NewNarrator(nil)}
	r := assistantEngine(h)
	client := uuid.New()

	for _, p := range []string{"garbage", "2026-13", "2026-9", "THIS_MONTH", " 2026-09", "2026-09-01", "10000-01"} {
		w := postAsk(r, client, `{"report":"profit","period":"`+p+`"}`)
		if w.Code != 400 || w.Body.String() != `{"error":"invalid_period"}` {
			t.Errorf("период %q: %d %s", p, w.Code, w.Body.String())
		}
	}
	if len(stub.periods) != 0 {
		t.Errorf("отчёт вызван для неверного формата: %v", stub.periods)
	}
	for _, body := range []string{
		`{"report":"profit"}`, `{"report":"profit","period":""}`, `{"report":"profit","period":"this_month"}`,
		`{"report":"profit","period":"last_month"}`, `{"report":"profit","period":"2026-09"}`,
	} {
		if w := postAsk(r, client, body); w.Code != 200 {
			t.Errorf("%s: %d %s", body, w.Code, w.Body.String())
		}
	}
	if want := []string{"", "", "this_month", "last_month", "2026-09"}; !reflect.DeepEqual(stub.periods, want) {
		t.Errorf("периоды, дошедшие до отчёта: %q, ожидались %q", stub.periods, want)
	}
}

// Форма ответа /ask по прибыли: те же шесть полей, что у других отчётов; тексты по шаблону, модель
// не вызывается, находки и notes — списки, а не null.
func TestAskProfitResponseShape(t *testing.T) {
	model := &fakeModel{out: "ответ модели, которого быть не должно"}
	stub := &profitOnlyStub{report: augustProfit()}
	r := assistantEngine(&AssistantHandler{Reports: stub, Narrator: insights.NewNarrator(model), ModelDeadline: 2 * time.Second})

	w := postAsk(r, uuid.New(), `{"report":"profit","period":"last_month"}`)
	resp := decodeAsk(t, w)

	var raw map[string]any
	_ = json.Unmarshal(w.Body.Bytes(), &raw)
	var keys []string
	for k := range raw {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	if want := []string{"as_of", "findings", "notes", "report", "source", "status"}; !reflect.DeepEqual(keys, want) {
		t.Errorf("поля ответа %v, ожидались %v", keys, want)
	}
	if resp.Status != "ok" || resp.Report != "profit" || resp.Source != "template" || resp.AsOf == nil || *resp.AsOf != "2026-09-29" {
		t.Errorf("ответ %+v", resp)
	}
	if len(resp.Findings) != 2 ||
		resp.Findings[0].Kind != "profit_change" ||
		norm(resp.Findings[0].Text) != "Прибыль за месяц выросла на 100%: 200 тыс. ₽ против 100 тыс. ₽ месяцем ранее." ||
		resp.Findings[1].Kind != "profit_drivers" ||
		norm(resp.Findings[1].Text) != "Доходы выросли на 100 тыс. ₽, расходы не изменились." {
		t.Errorf("находки %+v", resp.Findings)
	}
	if len(resp.Notes) != 1 || norm(resp.Notes[0]) != "Период: август 2026 (весь месяц); сравнение с июлем 2026." {
		t.Errorf("notes %q", resp.Notes)
	}
	if model.callCount() != 0 {
		t.Errorf("модель вызвана %d раз: фразы прибыли в А3 идут по шаблону", model.callCount())
	}
	if len(stub.periods) != 1 || stub.periods[0] != "last_month" {
		t.Errorf("запрошенные отчёты: %q, ожидался один last_month", stub.periods)
	}
}

// Нет данных: статус no_data, одна находка, пустой notes, as_of null.
func TestAskProfitNoData(t *testing.T) {
	r := assistantEngine(&AssistantHandler{Reports: &profitOnlyStub{}, Narrator: insights.NewNarrator(nil)})
	w := postAsk(r, uuid.New(), `{"report":"profit"}`)
	resp := decodeAsk(t, w)
	if resp.Status != "no_data" || resp.Report != "profit" || resp.AsOf != nil || len(resp.Findings) != 1 ||
		resp.Findings[0].Kind != "no_data" || resp.Notes == nil || len(resp.Notes) != 0 {
		t.Errorf("ответ %+v", resp)
	}
}
