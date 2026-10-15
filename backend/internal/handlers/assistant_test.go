package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/http/httptest"
	"os"
	"reflect"
	"sort"
	"strings"
	"sync"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

const (
	insightPath = "/v1/assistant/daily-insight"
	askPath     = "/v1/assistant/ask"
)

// fakeModel — подставная модель: считает вызовы и отдаёт заданный ответ либо ждёт
// отмены контекста (медленная модель).
type fakeModel struct {
	mu    sync.Mutex
	calls int
	out   string
	block bool
	// delay — сколько модель «думает» до ответа (прерывается отменой контекста).
	delay time.Duration
}

func (f *fakeModel) Formulate(ctx context.Context, req insights.LLMRequest) (string, error) {
	f.mu.Lock()
	f.calls++
	f.mu.Unlock()
	if err := ctx.Err(); err != nil { // как настоящий клиент: отменённый контекст не обслуживается
		return "", err
	}
	if f.delay > 0 {
		select {
		case <-ctx.Done():
			return "", ctx.Err()
		case <-time.After(f.delay):
		}
	}
	if f.block {
		select {
		case <-ctx.Done():
			return "", ctx.Err()
		case <-time.After(3 * time.Second):
			return "", errors.New("тест: модель не получила отмену по дедлайну")
		}
	}
	return f.out, nil
}

func (f *fakeModel) callCount() int {
	f.mu.Lock()
	defer f.mu.Unlock()
	return f.calls
}

// seedOverdueClient создаёт клиента, у которого единственный флаг — дебитор с
// просрочкой больше 60 дней: остальные правила на таких данных не оцениваются.
func seedOverdueClient(t *testing.T, db *gorm.DB, name string, rubles int64, daysOverdue int) uuid.UUID {
	t.Helper()
	client := testutil.CreateClient(t, db, "Клиент "+name, "Тест")
	asOf := time.Date(2026, time.September, 29, 0, 0, 0, 0, time.UTC)
	due := asOf.AddDate(0, 0, -daysOverdue)
	rows := []any{
		&models.BalanceSnapshot{ClientID: client.ID, Date: asOf, BalanceKopecks: 100_000_000},
		&models.Receivable{ClientID: client.ID, CounterpartyName: name, AmountKopecks: rubles * 100, DueDate: &due},
	}
	for _, row := range rows {
		if err := db.Create(row).Error; err != nil {
			t.Fatalf("запись данных клиента: %v", err)
		}
	}
	return client.ID
}

// assistantEngine ставит клиента из заголовка X-Test-Client вместо RequireAuth.
func assistantEngine(h *AssistantHandler) *gin.Engine {
	gin.SetMode(gin.TestMode)
	r := gin.New()
	r.Use(func(c *gin.Context) {
		if raw := c.GetHeader("X-Test-Client"); raw != "" {
			c.Set(clientIDContextKey, uuid.MustParse(raw))
		}
		c.Next()
	})
	r.GET(insightPath, h.DailyInsight)
	r.POST(askPath, h.Ask)
	return r
}

func getInsight(r http.Handler, client uuid.UUID) *httptest.ResponseRecorder {
	req := httptest.NewRequest(http.MethodGet, insightPath, nil)
	if client != uuid.Nil {
		req.Header.Set("X-Test-Client", client.String())
	}
	w := httptest.NewRecorder()
	r.ServeHTTP(w, req)
	return w
}

func decodeInsight(t *testing.T, w *httptest.ResponseRecorder) DailyInsightResponse {
	t.Helper()
	if w.Code != http.StatusOK {
		t.Fatalf("статус %d, ожидался 200; тело: %s", w.Code, w.Body.String())
	}
	if cc := w.Header().Get("Cache-Control"); cc != "no-store" {
		t.Errorf("Cache-Control %q, ожидался no-store", cc)
	}
	var resp DailyInsightResponse
	if err := json.Unmarshal(w.Body.Bytes(), &resp); err != nil {
		t.Fatalf("тело %q не разбирается: %v", w.Body.String(), err)
	}
	return resp
}

func norm(s string) string { return strings.ReplaceAll(s, string(rune(0xA0)), " ") }

func quietLog(t *testing.T) {
	t.Helper()
	log.SetOutput(io.Discard)
	t.Cleanup(func() { log.SetOutput(os.Stderr) })
}

// Клиенты A и B с одним смыслом получают одну формулировку модели (она вызвана один
// раз и взята из общего кэша), но каждый со своим именем и своими суммами.
func TestDailyInsightSameMeaningSameWordingOwnNumbers(t *testing.T) {
	db := testutil.NewDB(t)
	a := seedOverdueClient(t, db, "Первый", 640_000, 100)
	b := seedOverdueClient(t, db, "Второй", 12_000, 91)
	model := &fakeModel{out: "{counterparty} не платит уже {days}, а это {amount} просрочки."}
	r := assistantEngine(&AssistantHandler{
		Reports: &reports.Service{DB: db}, Narrator: insights.NewNarrator(model), ModelDeadline: 2 * time.Second,
	})

	respA := decodeInsight(t, getInsight(r, a))
	respB := decodeInsight(t, getInsight(r, b))

	if got := norm(respA.Main); got != "Первый не платит уже 100 дней, а это 640 тыс. ₽ просрочки." {
		t.Errorf("текст клиента A: %q", got)
	}
	if got := norm(respB.Main); got != "Второй не платит уже 91 день, а это 12 тыс. ₽ просрочки." {
		t.Errorf("текст клиента B: %q", got)
	}
	if model.callCount() != 1 {
		t.Errorf("модель вызвана %d раз, ожидался один: формулировка должна браться из кэша", model.callCount())
	}
	for _, leak := range []string{"Первый", "640", "100"} {
		if strings.Contains(respB.Main, leak) {
			t.Errorf("в тексте клиента B данные клиента A (%q): %q", leak, respB.Main)
		}
	}
	for name, resp := range map[string]DailyInsightResponse{"A": respA, "B": respB} {
		if resp.Status != "flag" || resp.Variant != "alert" || resp.Rule != "receivable_overdue" || resp.Tone != "alarm" ||
			resp.Source != "llm" || resp.AsOf == nil || *resp.AsOf != "2026-09-29" {
			t.Errorf("клиент %s: %+v", name, resp)
		}
	}
}

// Модель не успела за дедлайн: шаблон, 200, и укладываемся во время.
func TestDailyInsightModelTimeoutFallsBackToTemplate(t *testing.T) {
	quietLog(t)
	db := testutil.NewDB(t)
	a := seedOverdueClient(t, db, "Первый", 640_000, 100)
	r := assistantEngine(&AssistantHandler{
		Reports: &reports.Service{DB: db}, Narrator: insights.NewNarrator(&fakeModel{block: true}), ModelDeadline: 100 * time.Millisecond,
	})

	started := time.Now()
	w := getInsight(r, a)
	elapsed := time.Since(started)
	resp := decodeInsight(t, w)

	if resp.Source != "template" || norm(resp.Main) != "Дебитор Первый не платит уже 100 дней — просрочено 640 тыс. ₽." {
		t.Errorf("при таймауте модели ожидался шаблон: %+v", resp)
	}
	if elapsed > 2*time.Second {
		t.Errorf("ответ занял %v при дедлайне модели 100 мс", elapsed)
	}
}

// Дедлайн не задан: применяется значение по умолчанию, а не нулевое (иначе модель
// никогда не успевала бы).
func TestDailyInsightDefaultModelDeadline(t *testing.T) {
	db := testutil.NewDB(t)
	a := seedOverdueClient(t, db, "Первый", 640_000, 100)
	model := &fakeModel{out: "{counterparty} не платит уже {days}, а это {amount} просрочки."}
	r := assistantEngine(&AssistantHandler{Reports: &reports.Service{DB: db}, Narrator: insights.NewNarrator(model)})

	if resp := decodeInsight(t, getInsight(r, a)); resp.Source != "llm" {
		t.Errorf("при незаданном дедлайне модель не получила времени: %+v", resp)
	}
}

func TestDailyInsightWithoutModelUsesTemplates(t *testing.T) {
	db := testutil.NewDB(t)
	a := seedOverdueClient(t, db, "Первый", 640_000, 100)
	r := assistantEngine(&AssistantHandler{Reports: &reports.Service{DB: db}, Narrator: insights.NewNarrator(nil)})

	resp := decodeInsight(t, getInsight(r, a))
	if resp.Source != "template" || norm(resp.Main) != "Дебитор Первый не платит уже 100 дней — просрочено 640 тыс. ₽." {
		t.Errorf("без модели: %+v", resp)
	}
}

// Ровно перечисленные поля; списки пусты как [], а не null; as_of — null, пока данных нет.
func TestDailyInsightResponseShape(t *testing.T) {
	db := testutil.NewDB(t)
	withData := seedOverdueClient(t, db, "Первый", 640_000, 100)
	empty := testutil.CreateClient(t, db, "Без данных", "Тест")
	r := assistantEngine(&AssistantHandler{Reports: &reports.Service{DB: db}, Narrator: insights.NewNarrator(nil)})

	wantKeys := []string{"as_of", "main", "notes", "others", "rule", "source", "status", "tone", "variant"}
	keys := func(w *httptest.ResponseRecorder) (map[string]json.RawMessage, []string) {
		var m map[string]json.RawMessage
		if err := json.Unmarshal(w.Body.Bytes(), &m); err != nil {
			t.Fatalf("тело %q: %v", w.Body.String(), err)
		}
		var ks []string
		for k := range m {
			ks = append(ks, k)
		}
		sort.Strings(ks)
		return m, ks
	}

	m, ks := keys(getInsight(r, withData))
	if !reflect.DeepEqual(ks, wantKeys) {
		t.Errorf("поля ответа %v, ожидались ровно %v", ks, wantKeys)
	}
	if string(m["notes"]) != "[]" || string(m["others"]) != "[]" {
		t.Errorf("пустые списки должны быть [], есть notes=%s others=%s", m["notes"], m["others"])
	}

	// Клиент без данных: пустое состояние, не нейтральная сводка.
	w := getInsight(r, empty.ID)
	m, ks = keys(w)
	resp := decodeInsight(t, w)
	if !reflect.DeepEqual(ks, wantKeys) || string(m["as_of"]) != "null" {
		t.Errorf("клиент без данных: поля %v, as_of=%s", ks, m["as_of"])
	}
	if resp.Status != "no_data" || resp.Variant != "info" || resp.Rule != "" || resp.Tone != "" ||
		resp.Source != "template" || resp.Main != "Данных пока нет: синхронизация ещё не прошла." {
		t.Errorf("клиент без данных: %+v", resp)
	}
}

// failingReports — все отчёты падают, как при недоступной БД.
type failingReports struct{}

func (failingReports) Balance(context.Context, uuid.UUID) (reports.BalanceReport, error) {
	return reports.BalanceReport{}, errors.New("db down")
}
func (failingReports) Receivables(context.Context, uuid.UUID) (reports.ReceivablesReport, error) {
	return reports.ReceivablesReport{}, errors.New("db down")
}
func (failingReports) Payables(context.Context, uuid.UUID) (reports.PayablesReport, error) {
	return reports.PayablesReport{}, errors.New("db down")
}
func (failingReports) Deadlines(context.Context, uuid.UUID) (reports.DeadlinesReport, error) {
	return reports.DeadlinesReport{}, errors.New("db down")
}
func (failingReports) Expenses(context.Context, uuid.UUID, string) (reports.ExpensesReport, error) {
	return reports.ExpensesReport{}, errors.New("db down")
}
func (failingReports) Profit(context.Context, uuid.UUID, string) (reports.ProfitReport, error) {
	return reports.ProfitReport{}, errors.New("db down")
}

// Сбой отчёта — 500 как у остальных маршрутов (без подробностей и с no-store), а
// не карточка «Данных нет»; без клиента в контексте тоже 500.
func TestDailyInsightErrorsAreInternalErrors(t *testing.T) {
	quietLog(t)
	r := assistantEngine(&AssistantHandler{Reports: failingReports{}, Narrator: insights.NewNarrator(nil)})

	assertInternalError(t, getInsight(r, uuid.New()))
	assertInternalError(t, getInsight(r, uuid.Nil))
}

// Дебитор с просрочкой 31–60 дней: карточка только по шаблону, модель не вызывается;
// 61 день и больше по-прежнему идёт через модель.
func TestDailyInsightOver30IsTemplateOnly(t *testing.T) {
	db := testutil.NewDB(t)
	over30 := seedOverdueClient(t, db, "Первый", 185_000, 35)
	over60 := seedOverdueClient(t, db, "Второй", 640_000, 62)
	model := &fakeModel{out: "{counterparty} не платит уже {days}, а это {amount} просрочки."}
	r := assistantEngine(&AssistantHandler{
		Reports: &reports.Service{DB: db}, Narrator: insights.NewNarrator(model), ModelDeadline: 2 * time.Second,
	})

	resp := decodeInsight(t, getInsight(r, over30))
	if resp.Source != "template" || resp.Rule != "receivable_overdue" ||
		norm(resp.Main) != "Дебитор Первый задерживает оплату: 35 дней просрочки, 185 тыс. ₽." {
		t.Errorf("уровень 30: %+v", resp)
	}
	if model.callCount() != 0 {
		t.Errorf("модель вызвана %d раз для уровня «больше 30 дней»", model.callCount())
	}

	resp = decodeInsight(t, getInsight(r, over60))
	if resp.Source != "llm" || model.callCount() != 1 {
		t.Errorf("уровень 60: источник %q, вызовов модели %d; ожидались llm и 1", resp.Source, model.callCount())
	}
}
