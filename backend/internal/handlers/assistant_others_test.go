package handlers

import (
	"bytes"
	"context"
	"fmt"
	"log"
	"net/http"
	"os"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/format"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// manyDebtors — клиент с одним дебитором дольше 60 дней (он главная карточка) и n дебиторами дольше 30 дней
// (по одному остальному флагу на каждого). Суммы у остальных различны и убывают с номером, поэтому порядок
// others однозначен: сначала больший долг.
type manyDebtors struct {
	client uuid.UUID
	main   string   // имя дебитора главной карточки
	names  []string // имена остальных по порядку ожидаемого вывода
	amount []string // их суммы, как их пишет сервер (неразрывные пробелы заменены обычными)
}

const (
	mainDebtorName   = "ООО «Главный»"
	mainDebtorRubles = 900_000
)

func seedManyDebtors(t *testing.T, db *gorm.DB, n int) manyDebtors {
	t.Helper()
	client := testutil.CreateClient(t, db, "Клиент много флагов", "Тест")
	asOf := time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC)
	rows := []any{&models.BalanceSnapshot{ClientID: client.ID, Date: asOf, BalanceKopecks: 100_000_000}}
	due60 := asOf.AddDate(0, 0, -62)
	rows = append(rows, &models.Receivable{ClientID: client.ID, CounterpartyName: mainDebtorName, AmountKopecks: mainDebtorRubles * 100, DueDate: &due60})

	d := manyDebtors{client: client.ID, main: mainDebtorName}
	due30 := asOf.AddDate(0, 0, -35)
	for i := 0; i < n; i++ {
		name := fmt.Sprintf("ООО «Секрет-%02d»", i)
		rubles := int64(200_000 - 1_000*i)
		d.names = append(d.names, name)
		d.amount = append(d.amount, norm(format.RublesShort(rubles*100)))
		rows = append(rows, &models.Receivable{ClientID: client.ID, CounterpartyName: name, AmountKopecks: rubles * 100, DueDate: &due30})
	}
	for _, row := range rows {
		if err := db.Create(row).Error; err != nil {
			t.Fatalf("запись данных клиента: %v", err)
		}
	}
	return d
}

// recordingModel запоминает всё, что ему отправили.
type recordingModel struct {
	mu   sync.Mutex
	reqs []insights.LLMRequest
	out  string
}

func (m *recordingModel) Formulate(_ context.Context, req insights.LLMRequest) (string, error) {
	m.mu.Lock()
	defer m.mu.Unlock()
	m.reqs = append(m.reqs, req)
	return m.out, nil
}

// failingPayables — настоящие отчёты, кроме кредиторки: она падает, когда дебиторка с именами уже прочитана.
type failingPayables struct{ *reports.Service }

func (failingPayables) Payables(context.Context, uuid.UUID) (reports.PayablesReport, error) {
	return reports.PayablesReport{}, fmt.Errorf("db down")
}

// Тридцать остальных флагов: все в ответе, в порядке сервера, ничего не отброшено и не сокращено; имена и суммы
// из них не попадают ни в запрос к модели, ни в журнал сервера.
func TestDailyInsightThirtyOthers(t *testing.T) {
	db := testutil.NewDB(t)
	d := seedManyDebtors(t, db, 30)
	model := &recordingModel{out: "{counterparty} не платит уже {days}, а это {amount} просрочки."}
	r := assistantEngine(&AssistantHandler{
		Reports: &reports.Service{DB: db}, Narrator: insights.NewNarrator(model), ModelDeadline: 2 * time.Second,
	})

	var logBuf bytes.Buffer
	log.SetOutput(&logBuf)
	t.Cleanup(func() { log.SetOutput(os.Stderr) })

	w := getInsight(r, d.client)
	resp := decodeInsight(t, w)

	if resp.Status != "flag" || resp.Rule != "receivable_overdue" || !strings.Contains(norm(resp.Main), mainDebtorName) {
		t.Fatalf("карточка: %+v", resp)
	}
	if len(resp.Others) != 30 {
		t.Fatalf("остальных флагов %d, ожидалось 30: %q", len(resp.Others), resp.Others)
	}
	for i, got := range resp.Others {
		want := fmt.Sprintf("Дебитор %s задерживает оплату: 35 дней просрочки, %s.", d.names[i], d.amount[i])
		if norm(got) != want {
			t.Errorf("остальной флаг %d:\n got  %q\n want %q", i, norm(got), want)
		}
	}

	// Модель вызвана один раз, для главной карточки; в запросе нет ни одного имени и ни одной суммы.
	model.mu.Lock()
	defer model.mu.Unlock()
	if len(model.reqs) != 1 {
		t.Fatalf("запросов к модели %d, ожидался 1 (остальные флаги идут по шаблону)", len(model.reqs))
	}
	request := model.reqs[0].System + "\n" + model.reqs[0].User
	secrets := append([]string{mainDebtorName, "Главный", "Секрет", norm(format.RublesShort(mainDebtorRubles * 100))}, append(d.names, d.amount...)...)
	for _, s := range secrets {
		if strings.Contains(norm(request), s) {
			t.Errorf("в запросе к модели есть %q", s)
		}
	}
	for _, s := range secrets {
		if strings.Contains(norm(logBuf.String()), s) {
			t.Errorf("в журнале сервера есть %q: %q", s, logBuf.String())
		}
	}
}

// Сбой одного из отчётов после чтения дебиторки: 500 без подробностей, имена и суммы остальных флагов ни в теле
// ответа, ни в журнале.
func TestDailyInsightFailureAfterOthersWereReadLeaksNothing(t *testing.T) {
	db := testutil.NewDB(t)
	d := seedManyDebtors(t, db, 30)
	r := assistantEngine(&AssistantHandler{
		Reports: failingPayables{&reports.Service{DB: db}}, Narrator: insights.NewNarrator(nil),
	})

	var logBuf bytes.Buffer
	log.SetOutput(&logBuf)
	t.Cleanup(func() { log.SetOutput(os.Stderr) })

	w := getInsight(r, d.client)
	if w.Code != http.StatusInternalServerError || strings.TrimSpace(w.Body.String()) != `{"error":"internal_error"}` {
		t.Fatalf("статус %d, тело %q; ожидался 500 internal_error", w.Code, w.Body.String())
	}
	if !strings.Contains(logBuf.String(), "db down") {
		t.Fatalf("сбой в журнал не попал (тест не доходит до нужной ветки): %q", logBuf.String())
	}
	for _, s := range append([]string{mainDebtorName, "Секрет"}, append(d.names, d.amount...)...) {
		if strings.Contains(norm(w.Body.String()), s) || strings.Contains(norm(logBuf.String()), s) {
			t.Errorf("в ответе или журнале есть %q", s)
		}
	}
}
