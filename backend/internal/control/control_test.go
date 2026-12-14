package control

import (
	"context"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

// Находки на выдуманных данных. Суммы подобраны так, чтобы границы порогов (включительно и на копейку ниже) проверялись точно.

func d(y int, m time.Month, day int) time.Time { return time.Date(y, m, day, 0, 0, 0, 0, time.UTC) }

func rubK(r int64) int64 { return r * 100 }

type env struct {
	db *gorm.DB
	id uuid.UUID
	s  *Service
}

// newEnv создаёт клиента со снимками остатка: первый 2025-01-01 и последний asOf (положительные, чтобы правило остатка не срабатывало).
func newEnv(t *testing.T, asOf time.Time) env {
	t.Helper()
	return envOn(t, testutil.NewDB(t), "Контроль", asOf)
}

// envOn создаёт ещё одного клиента в уже поднятой базе теста: NewDB берёт общую блокировку базы, второй вызов в том же тесте зависает.
func envOn(t *testing.T, db *gorm.DB, name string, asOf time.Time) env {
	t.Helper()
	c := testutil.CreateClient(t, db, name, "")
	for _, day := range []time.Time{d(2025, 1, 1), asOf} {
		if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: day, BalanceKopecks: rubK(1_000_000)}).Error; err != nil {
			t.Fatal(err)
		}
	}
	return env{db, c.ID, &Service{DB: db}}
}

func (e env) income(t *testing.T, day time.Time, kop int64) {
	t.Helper()
	if err := e.db.Create(&models.Income{ClientID: e.id, Category: "Выручка", AmountKopecks: kop, Date: day}).Error; err != nil {
		t.Fatal(err)
	}
}

func (e env) expense(t *testing.T, day time.Time, category string, kop int64, key string) {
	t.Helper()
	if err := e.db.Create(&models.Expense{ClientID: e.id, Category: category, AmountKopecks: kop, Date: day, ExternalKey: key}).Error; err != nil {
		t.Fatal(err)
	}
}

func (e env) cash(t *testing.T, month time.Time, kind string, kop int64) {
	t.Helper()
	if err := e.db.Create(&models.CashWithdrawal{ClientID: e.id, Month: month, Kind: kind, AmountKopecks: kop}).Error; err != nil {
		t.Fatal(err)
	}
}

func (e env) fact(t *testing.T, key string, count int, amount int64, note string) {
	t.Helper()
	if err := e.db.Create(&models.DataFact{ClientID: e.id, Key: key, Count: count, AmountKopecks: amount, Note: note}).Error; err != nil {
		t.Fatal(err)
	}
}

func (e env) find(t *testing.T, rule string) []Finding {
	t.Helper()
	l, err := e.s.Findings(context.Background(), e.id, true)
	if err != nil {
		t.Fatal(err)
	}
	var out []Finding
	for _, f := range append(append([]Finding{}, l.Findings...), l.Resolved...) {
		if f.ID == rule {
			out = append(out, f)
		}
	}
	return out
}

func (e env) one(t *testing.T, rule string) Finding {
	t.Helper()
	fs := e.find(t, rule)
	if len(fs) != 1 {
		t.Fatalf("правило %s: находок %d, ожидалась одна: %+v", rule, len(fs), fs)
	}
	full, err := e.s.Finding(context.Background(), e.id, fs[0].Key)
	if err != nil {
		t.Fatal(err)
	}
	return full
}

var sep30 = d(2026, 9, 30) // конец месяца: сентябрь завершён, окно июль — сентябрь

func TestEmptyClientAndClientWithoutSnapshots(t *testing.T) {
	e := newEnv(t, sep30)
	l, err := e.s.Findings(context.Background(), e.id, false)
	if err != nil || len(l.Findings) != 0 || l.Counts != (Counts{}) || l.ResolvedCount != 0 || l.AsOf == nil {
		t.Errorf("клиент без находок: %+v %v", l, err)
	}
	fresh := testutil.CreateClient(t, e.db, "Без снимков", "")
	l, err = e.s.Findings(context.Background(), fresh.ID, false)
	if err != nil || l.AsOf != nil || len(l.Findings) != 0 {
		t.Errorf("без снимков: %+v %v", l, err)
	}
	if n, err := e.s.Summary(context.Background(), fresh.ID); err != nil || n != 0 {
		t.Errorf("сводка: %d %v", n, err)
	}
}

func TestEveryRuleHasAFixedQuestionNotAdvice(t *testing.T) {
	for _, r := range Rules {
		q := Question(r)
		if !strings.HasSuffix(q, "?") || len([]rune(q)) < 20 {
			t.Errorf("%s: вопрос %q", r, q)
		}
		for _, bad := range []string{"рекоменд", "следует", "необходимо", "нужно сделать", "советуем"} {
			if strings.Contains(strings.ToLower(q), bad) {
				t.Errorf("%s: в вопросе совет %q", r, bad)
			}
		}
	}
	if Question("нет такого") != "" {
		t.Error("у неизвестного правила вопроса нет")
	}
}

func TestCashAccumulatesThresholdsAndWindow(t *testing.T) {
	db := testutil.NewDB(t)
	for _, c := range []struct {
		name string
		cash int64
		want string // "" — находки нет
	}{
		{"ровно 10%: внимание", rubK(100_000), Attention},
		{"на копейку ниже 10%: нет", rubK(100_000) - 1, ""},
		{"ровно 30%: важно", rubK(300_000), Important},
		{"на копейку ниже 30%: внимание", rubK(300_000) - 1, Attention},
		{"нулевой прирост: нет", 0, ""},
		{"отрицательный прирост (внесено в кассу): нет", -rubK(500_000), ""},
	} {
		e := envOn(t, db, c.name, sep30)
		e.income(t, d(2026, 7, 10), rubK(400_000))
		e.income(t, d(2026, 8, 10), rubK(300_000))
		e.income(t, d(2026, 9, 10), rubK(300_000))
		e.income(t, d(2026, 6, 10), rubK(9_000_000)) // июнь вне окна
		e.cash(t, d(2026, 9, 1), models.WithdrawalCashNotBooked, c.cash)
		e.cash(t, d(2026, 6, 1), models.WithdrawalCashNotBooked, rubK(9_000_000)) // вне окна
		e.cash(t, d(2026, 9, 1), models.WithdrawalOtherMovement, rubK(9_000_000)) // прочие движения не изъятие
		e.cash(t, d(2026, 8, 1), models.WithdrawalOwnerPayout, rubK(9_000_000))   // выплата собственнику отдельный вид
		fs := e.find(t, RuleCashAccumulates)
		switch {
		case c.want == "" && len(fs) != 0:
			t.Errorf("%s: находка есть: %+v", c.name, fs)
		case c.want != "" && (len(fs) != 1 || fs[0].Importance != c.want):
			t.Errorf("%s: %+v, ожидалась %s", c.name, fs, c.want)
		}
	}
	// прироста нет и выручки нет: находки нет (иначе деление на ноль выглядело бы «стопроцентной» долей)
	empty := envOn(t, db, "Пусто", sep30)
	empty.cash(t, d(2026, 9, 1), models.WithdrawalCashNotBooked, 0)
	if fs := empty.find(t, RuleCashAccumulates); len(fs) != 0 {
		t.Errorf("нулевой прирост без выручки: %+v", fs)
	}
	// прирост есть, выручки нет: находка важная
	noIncome := envOn(t, db, "Без выручки", sep30)
	noIncome.cash(t, d(2026, 9, 1), models.WithdrawalCashNotBooked, rubK(10))
	if f := noIncome.one(t, RuleCashAccumulates); f.Importance != Important {
		t.Errorf("прирост без выручки: %+v", f)
	}
	e := envOn(t, db, "Подробности", sep30)
	e.income(t, d(2026, 9, 10), rubK(1_000_000))
	e.cash(t, d(2026, 9, 1), models.WithdrawalCashNotBooked, rubK(500_000))
	f := e.one(t, RuleCashAccumulates)
	if f.Key != "cash_accumulates|cash|2026-09" || f.Importance != Important || f.Chart == nil || len(f.Chart.Points) != 6 || f.Chart.Points[5].ValueKopecks != rubK(500_000) || f.Chart.Speech == "" {
		t.Errorf("находка: %+v", f)
	}
	if !strings.Contains(f.Headline, "50%") || len(f.Facts) != 4 || f.Question != Question(RuleCashAccumulates) {
		t.Errorf("текст и факты: %q %+v", f.Headline, f.Facts)
	}
}

func TestCashWindowFollowsCompletedMonths(t *testing.T) {
	// as_of в середине сентября: последний завершённый месяц август, окно июнь — август; сентябрь в окно не входит
	e := newEnv(t, d(2026, 9, 15))
	e.income(t, d(2026, 8, 10), rubK(1_000_000))
	e.cash(t, d(2026, 9, 1), models.WithdrawalCashNotBooked, rubK(900_000)) // текущий неполный месяц: не считается
	if fs := e.find(t, RuleCashAccumulates); len(fs) != 0 {
		t.Fatalf("неполный месяц попал в окно: %+v", fs)
	}
	e.cash(t, d(2026, 8, 1), models.WithdrawalCashNotBooked, rubK(200_000))
	f := e.one(t, RuleCashAccumulates)
	if f.Key != "cash_accumulates|cash|2026-08" {
		t.Errorf("ключ %q", f.Key)
	}
}

func TestOverduePayables(t *testing.T) {
	asOf := sep30
	mk := func(t *testing.T, e env, name string, kop int64, due time.Time) {
		t.Helper()
		if err := e.db.Create(&models.Payable{ClientID: e.id, CounterpartyName: name, AmountKopecks: kop, DueDate: &due}).Error; err != nil {
			t.Fatal(err)
		}
	}
	db := testutil.NewDB(t)
	e := envOn(t, db, "П-1", asOf)
	mk(t, e, "П1", rubK(100), asOf) // срок сегодня: не просрочено
	if fs := e.find(t, RuleOverduePayables); len(fs) != 0 {
		t.Fatalf("срок в день данных не просрочка: %+v", fs)
	}
	mk(t, e, "П2", rubK(10), asOf.AddDate(0, 0, -30)) // 30 дней, 10/110 < 20%: внимание
	f := e.one(t, RuleOverduePayables)
	if f.Importance != Attention || !strings.Contains(f.Headline, format.Days(30)) {
		t.Errorf("30 дней и малая доля: %+v", f)
	}
	mk(t, e, "П3", rubK(1), asOf.AddDate(0, 0, -31)) // 31 день: важно
	if f := e.one(t, RuleOverduePayables); f.Importance != Important {
		t.Errorf("31 день: %+v", f)
	}

	e2 := envOn(t, db, "П-2", asOf)
	mk(t, e2, "П1", rubK(80), asOf.AddDate(0, 0, 5))
	mk(t, e2, "П2", rubK(20), asOf.AddDate(0, 0, -5)) // 20 из 100: ровно 20%, 5 дней: важно
	if f := e2.one(t, RuleOverduePayables); f.Importance != Important {
		t.Errorf("ровно 20%%: %+v", f)
	}
	e3 := envOn(t, db, "П-3", asOf)
	mk(t, e3, "П1", rubK(80)+1, asOf.AddDate(0, 0, 5))
	mk(t, e3, "П2", rubK(20), asOf.AddDate(0, 0, -5)) // 20 из 100,01: чуть меньше 20%
	if f := e3.one(t, RuleOverduePayables); f.Importance != Attention {
		t.Errorf("чуть меньше 20%%: %+v", f)
	}
}

func TestUncategorizedExpensesThresholdsAndDecisions(t *testing.T) {
	db := testutil.NewDB(t)
	for i, c := range []struct {
		review int64
		want   string
	}{{rubK(100), Attention}, {rubK(100) - 1, ""}, {rubK(300), Important}, {rubK(300) - 1, Attention}} {
		e := envOn(t, db, "Порог "+string(rune('A'+i)), sep30)
		e.expense(t, d(2026, 8, 5), "Аренда", rubK(1000)-c.review, "a")
		e.expense(t, d(2026, 8, 6), models.ExpenseNeedsReview, c.review, "u")
		e.expense(t, d(2026, 5, 6), models.ExpenseNeedsReview, rubK(9000), "old") // май вне окна
		fs := e.find(t, RuleUncategorized)
		if (c.want == "") != (len(fs) == 0) || (len(fs) == 1 && fs[0].Importance != c.want) {
			t.Errorf("%d коп. без категории: %+v, ожидалось %q", c.review, fs, c.want)
		}
	}
	e := envOn(t, db, "Решение", sep30)
	e.expense(t, d(2026, 9, 5), "Аренда", rubK(600), "a")
	e.expense(t, d(2026, 9, 6), models.ExpenseNeedsReview, rubK(400), "u")
	if f := e.one(t, RuleUncategorized); f.Importance != Important || !strings.Contains(f.Headline, "40%") {
		t.Fatalf("до решения: %+v", f)
	}
	// решение пользователя убирает находку: расход получил категорию
	e.db.Create(&models.ExpenseFix{ClientID: e.id, ExternalKey: "u", Category: "Аренда"})
	if fs := e.find(t, RuleUncategorized); len(fs) != 0 {
		t.Errorf("после назначения категории находка осталась: %+v", fs)
	}
}

func TestSupplierAdvancesDuplicatesAndReconFromFacts(t *testing.T) {
	e := newEnv(t, sep30)
	e.fact(t, models.FactSupplierAdvances, 0, 0, "")
	e.fact(t, models.FactDuplicateEntries, 0, 0, "")
	if l, _ := e.s.Findings(context.Background(), e.id, true); len(l.Findings) != 0 {
		t.Fatalf("нулевые сведения дают находки: %+v", l.Findings)
	}
	e.db.Model(&models.DataFact{}).Where("client_id = ? AND key = ?", e.id, models.FactSupplierAdvances).Updates(map[string]any{"count": 3, "amount_kopecks": rubK(250)})
	e.db.Model(&models.DataFact{}).Where("client_id = ? AND key = ?", e.id, models.FactDuplicateEntries).Updates(map[string]any{"count": 2, "amount_kopecks": rubK(40)})
	e.fact(t, models.FactReconOSV, 120, 4, "")
	adv, dup, rec := e.one(t, RuleSupplierAdvances), e.one(t, RuleDuplicateEntries), e.one(t, RuleReconGaps)
	if adv.Importance != Attention || !strings.Contains(adv.Headline, "3 поставщика") || adv.Key != "supplier_advances|payables|2026-09" {
		t.Errorf("авансы: %+v", adv)
	}
	if dup.Importance != Info || !strings.Contains(dup.Headline, "2 копии") {
		t.Errorf("дубли: %+v", dup)
	}
	if rec.Importance != Info || !strings.Contains(rec.Headline, "4 из 120") {
		t.Errorf("сверка: %+v", rec)
	}
}

func TestOldReceivableBoundaryAndImportance(t *testing.T) {
	asOf := sep30
	mk := func(t *testing.T, e env, name string, kop int64, due time.Time) {
		t.Helper()
		if err := e.db.Create(&models.Receivable{ClientID: e.id, CounterpartyName: name, AmountKopecks: kop, DueDate: &due, TermAssumed: true}).Error; err != nil {
			t.Fatal(err)
		}
	}
	db := testutil.NewDB(t)
	e := envOn(t, db, "Д-1", asOf)
	mk(t, e, "Покупатель 001", rubK(100), asOf.AddDate(0, 0, -180)) // ровно 180 дней: не старше
	if fs := e.find(t, RuleOldReceivable); len(fs) != 0 {
		t.Fatalf("180 дней это не старше 180: %+v", fs)
	}
	mk(t, e, "Покупатель 002", rubK(20), asOf.AddDate(0, 0, -181))
	mk(t, e, "Покупатель 002", rubK(5), asOf.AddDate(0, 0, -400)) // два счёта одного покупателя: одна находка
	mk(t, e, "Покупатель 003", rubK(1), asOf.AddDate(0, 0, -200))
	mk(t, e, "Покупатель 004", rubK(874), asOf.AddDate(0, 0, 10))
	fs := e.find(t, RuleOldReceivable)
	if len(fs) != 2 {
		t.Fatalf("находок %d: %+v", len(fs), fs)
	}
	// всего дебиторки 100 + 20 + 5 + 1 + 874 = 1000; у 002 25 ₽ (2,5%): внимание; ровно 20% нет ни у кого
	first := fs[0]
	if first.Key != "old_receivable|Покупатель 002|" || first.Importance != Attention || !strings.HasPrefix(first.Headline, "Покупатель 002: 25 ₽") && !strings.Contains(first.Headline, "Покупатель 002") {
		t.Errorf("первая: %+v", first)
	}
	if strings.Contains(first.Headline, "срок по договору") {
		t.Errorf("подпись про срок попала в находку: %q", first.Headline)
	}
	e2 := envOn(t, db, "Д-2", asOf)
	mk(t, e2, "Покупатель 001", rubK(20), asOf.AddDate(0, 0, -300))
	mk(t, e2, "Покупатель 002", rubK(80), asOf.AddDate(0, 0, 20))
	if f := e2.one(t, RuleOldReceivable); f.Importance != Important {
		t.Errorf("ровно 20%% дебиторки: %+v", f)
	}
}

func TestNegativeBalanceWindowAndMinimum(t *testing.T) {
	e := newEnv(t, sep30)
	neg := func(day time.Time, kop int64) {
		e.db.Create(&models.BalanceSnapshot{ClientID: e.id, Date: day, BalanceKopecks: kop})
	}
	neg(d(2025, 8, 1), -rubK(900)) // старше 12 месяцев: не считается
	if fs := e.find(t, RuleNegativeBalance); len(fs) != 0 {
		t.Fatalf("старый минус: %+v", fs)
	}
	neg(d(2026, 2, 10), -rubK(50))
	neg(d(2026, 2, 11), -rubK(70))
	neg(d(2026, 6, 3), -rubK(20))
	f := e.one(t, RuleNegativeBalance)
	if f.Importance != Important || f.Key != "negative_balance|balance|2026-02" || !strings.Contains(f.Headline, format.Rubles(-rubK(70))) || f.Chart == nil || f.Chart.Speech == "" {
		t.Errorf("находка: %+v", f)
	}
	var days string
	for _, fa := range f.Facts {
		if strings.HasPrefix(fa.Label, "Дней") {
			days = fa.Value
		}
	}
	if days != "3" {
		t.Errorf("дней с минусом %q", days)
	}
}

func TestOrderingCountsAndStatuses(t *testing.T) {
	e := newEnv(t, sep30)
	e.fact(t, models.FactDuplicateEntries, 1, rubK(5), "")
	e.fact(t, models.FactSupplierAdvances, 2, rubK(100), "")
	e.income(t, d(2026, 9, 10), rubK(1000))
	e.cash(t, d(2026, 9, 1), models.WithdrawalCashNotBooked, rubK(400)) // важно
	l, err := e.s.Findings(context.Background(), e.id, false)
	if err != nil {
		t.Fatal(err)
	}
	var ids []string
	for _, f := range l.Findings {
		ids = append(ids, f.ID)
		if f.Facts != nil || f.Chart != nil {
			t.Errorf("в списке факты и график не нужны: %+v", f)
		}
	}
	if strings.Join(ids, ",") != "cash_accumulates,supplier_advances,duplicate_entries" || l.Counts != (Counts{Important: 1, Attention: 1, Info: 1}) {
		t.Errorf("порядок %v, счётчики %+v", ids, l.Counts)
	}
	key := l.Findings[0].Key
	for _, st := range []string{StatusChecked, StatusHidden} {
		e.db.Where("client_id = ?", e.id).Delete(&models.FindingState{})
		e.db.Create(&models.FindingState{ClientID: e.id, Key: key, Status: st})
		l, _ = e.s.Findings(context.Background(), e.id, true)
		if len(l.Findings) != 2 || l.ResolvedCount != 1 || len(l.Resolved) != 1 || l.Resolved[0].Status != st || l.Counts.Important != 0 {
			t.Errorf("статус %s: открытых %d, решённых %d %+v", st, len(l.Findings), l.ResolvedCount, l.Resolved)
		}
		short, _ := e.s.Findings(context.Background(), e.id, false)
		if short.ResolvedCount != 1 || len(short.Resolved) != 0 {
			t.Errorf("без include=resolved список решённых не нужен: %+v", short)
		}
		if n, _ := e.s.Summary(context.Background(), e.id); n != 0 {
			t.Errorf("сводка при решённой важной находке: %d", n)
		}
	}
	f, err := e.s.Finding(context.Background(), e.id, key)
	if err != nil || f.Status != StatusHidden || len(f.Facts) == 0 {
		t.Errorf("находка по ключу: %+v %v", f, err)
	}
	if _, err := e.s.Finding(context.Background(), e.id, "нет|такого|ключа"); err != ErrNotFound {
		t.Errorf("неизвестный ключ: %v", err)
	}
}

func TestFindingsAreIsolatedBetweenClients(t *testing.T) {
	e := newEnv(t, sep30)
	e.fact(t, models.FactDuplicateEntries, 5, rubK(5), "")
	other := testutil.CreateClient(t, e.db, "Чужой", "")
	e.db.Create(&models.BalanceSnapshot{ClientID: other.ID, Date: sep30, BalanceKopecks: 1})
	l, err := e.s.Findings(context.Background(), other.ID, true)
	if err != nil || len(l.Findings) != 0 || l.ResolvedCount != 0 {
		t.Errorf("чужие находки: %+v %v", l, err)
	}
	key := e.one(t, RuleDuplicateEntries).Key
	if _, err := e.s.Finding(context.Background(), other.ID, key); err != ErrNotFound {
		t.Errorf("ключ чужого клиента: %v", err)
	}
	e.db.Create(&models.FindingState{ClientID: other.ID, Key: key, Status: StatusHidden})
	if f := e.one(t, RuleDuplicateEntries); f.Status != StatusOpen {
		t.Errorf("статус чужого клиента скрыл мою находку: %+v", f)
	}
}

func TestQuality(t *testing.T) {
	e := newEnv(t, sep30)
	q, err := e.s.Quality(context.Background(), e.id)
	if err != nil || len(q.Coverage) != 0 || q.UpdatedAt != nil || q.Source != "" || q.Manual != (ManualProgress{}) || q.Period.To == nil || q.Period.From == nil {
		t.Fatalf("пустой клиент: %+v %v", q, err)
	}
	// у пустого клиента сверки не проводились: каждая строка называет это прямо, а не молчит
	if len(q.Checks) != 4 {
		t.Fatalf("строк проверок %d, ждали 4: %+v", len(q.Checks), q.Checks)
	}
	for _, c := range q.Checks {
		if c.Result != "not_run" || c.Detail != "Сверка не проводилась: нет данных" || c.Label == "" {
			t.Errorf("проверка без данных: %+v", c)
		}
	}
	e.expense(t, d(2026, 9, 1), "Аренда", 100, "a")
	e.expense(t, d(2026, 9, 2), "Аренда", 100, "b")
	e.expense(t, d(2026, 9, 3), models.ExpenseNeedsReview, 100, "c")
	e.expense(t, d(2026, 9, 4), "", 100, "d")
	due := sep30
	e.db.Create(&models.Payable{ClientID: e.id, CounterpartyName: "Поставщик 001", AmountKopecks: 1, DueDate: &due, TermAssumed: true})
	e.db.Create(&models.Payable{ClientID: e.id, CounterpartyName: "Выдуманный поставщик", AmountKopecks: 1, DueDate: &due})
	e.db.Create(&models.Receivable{ClientID: e.id, CounterpartyName: "Покупатель 001", AmountKopecks: 1, DueDate: &due, TermAssumed: true})
	e.db.Create(&models.Receivable{ClientID: e.id, CounterpartyName: "Без срока", AmountKopecks: 1})
	amount := rubK(5)
	e.db.Create(&models.Deadline{ClientID: e.id, Title: "НДС", DueDate: sep30, AmountKopecks: &amount})
	e.db.Create(&models.Deadline{ClientID: e.id, Title: "Отчёт", DueDate: sep30})
	e.fact(t, models.FactSource, 0, 0, "1С, выгрузка проводок")
	e.fact(t, models.FactLoadedAt, 0, 0, "2026-12-03")
	e.fact(t, models.FactLoaderControl, 500, 0, "")
	e.fact(t, models.FactReconBank, 20, 2, "")
	e.fact(t, models.FactDuplicateEntries, 1, 1, "")
	q, err = e.s.Quality(context.Background(), e.id)
	if err != nil {
		t.Fatal(err)
	}
	cov := map[string]CoverageItem{}
	for _, c := range q.Coverage {
		cov[c.ID] = c
	}
	if c := cov["expenses_categorized"]; c.Count != 2 || c.Total != 4 || c.ShareBps != 5000 {
		t.Errorf("расходы с категорией: %+v", c)
	}
	if c := cov["debts_with_term"]; c.Count != 1 || c.Total != 4 || c.ShareBps != 2500 {
		t.Errorf("долги со сроком по договору: %+v", c)
	}
	if c := cov["deadlines_with_amount"]; c.Count != 1 || c.Total != 2 || c.ShareBps != 5000 {
		t.Errorf("сроки с суммой: %+v", c)
	}
	checks := map[string]Check{}
	for _, c := range q.Checks {
		checks[c.ID] = c
	}
	if len(q.Checks) != 4 || checks[models.FactLoaderControl].Result != "ok" || checks[models.FactReconBank].Result != "issues" || !strings.Contains(checks[models.FactReconBank].Detail, "расхождений: 2") ||
		checks[models.FactReconOSV].Result != "not_run" || checks[models.FactReconReports].Result != "not_run" {
		t.Errorf("проверки: %+v", q.Checks)
	}
	if q.Source != "1С, выгрузка проводок" || q.UpdatedAt == nil || q.UpdatedAt.Time().Format("2006-01-02") != "2026-12-03" {
		t.Errorf("источник и дата: %q %v", q.Source, q.UpdatedAt)
	}
	// «Вручную проверено N из M»: находок три (расходы без категории, дубли и расхождения сверки), одна из них помечена проверенной
	key := e.one(t, RuleDuplicateEntries).Key
	e.db.Create(&models.FindingState{ClientID: e.id, Key: key, Status: StatusChecked})
	q, _ = e.s.Quality(context.Background(), e.id)
	if q.Manual != (ManualProgress{Checked: 1, Total: 3}) {
		t.Errorf("вручную проверено: %+v", q.Manual)
	}
}

func TestSupplierAdvancesNeedBothCountAndAmount(t *testing.T) {
	db := testutil.NewDB(t)
	for i, c := range []struct {
		count  int
		amount int64
	}{{3, 0}, {0, rubK(10)}, {0, 0}} {
		e := envOn(t, db, "Аванс "+string(rune('A'+i)), sep30)
		e.fact(t, models.FactSupplierAdvances, c.count, c.amount, "")
		if fs := e.find(t, RuleSupplierAdvances); len(fs) != 0 {
			t.Errorf("количество %d, сумма %d: находка есть %+v", c.count, c.amount, fs)
		}
	}
}

func TestNegativeBalanceBoundaries(t *testing.T) {
	e := newEnv(t, sep30)
	e.db.Create(&models.BalanceSnapshot{ClientID: e.id, Date: d(2025, 9, 30), BalanceKopecks: -rubK(5)}) // ровно 12 месяцев назад: за окном
	e.db.Create(&models.BalanceSnapshot{ClientID: e.id, Date: d(2026, 3, 1), BalanceKopecks: 0})         // нулевой остаток минусом не считается
	if fs := e.find(t, RuleNegativeBalance); len(fs) != 0 {
		t.Fatalf("граница окна и нулевой остаток: %+v", fs)
	}
	e.db.Create(&models.BalanceSnapshot{ClientID: e.id, Date: d(2025, 10, 1), BalanceKopecks: -1}) // на день внутри окна
	if f := e.one(t, RuleNegativeBalance); f.Key != "negative_balance|balance|2025-10" {
		t.Errorf("находка: %+v", f)
	}
}

func TestQualityManualCountsOnlyChecked(t *testing.T) {
	e := newEnv(t, sep30)
	e.fact(t, models.FactDuplicateEntries, 1, 1, "")
	e.fact(t, models.FactSupplierAdvances, 1, rubK(1), "")
	k1, k2 := e.one(t, RuleDuplicateEntries).Key, e.one(t, RuleSupplierAdvances).Key
	e.db.Create(&models.FindingState{ClientID: e.id, Key: k1, Status: StatusHidden})
	e.db.Create(&models.FindingState{ClientID: e.id, Key: k2, Status: StatusChecked})
	q, err := e.s.Quality(context.Background(), e.id)
	if err != nil || q.Manual != (ManualProgress{Checked: 1, Total: 2}) {
		t.Errorf("скрытая находка не считается проверенной: %+v %v", q.Manual, err)
	}
}

func TestQualityShareIsRounded(t *testing.T) {
	e := newEnv(t, sep30)
	for i, c := range []string{"Аренда", "Аренда", models.ExpenseNeedsReview} {
		e.expense(t, d(2026, 9, 1+i), c, 100, string(rune('a'+i)))
	}
	q, _ := e.s.Quality(context.Background(), e.id)
	if len(q.Coverage) == 0 || q.Coverage[0].ShareBps != 6667 {
		t.Errorf("две трети: %+v (ожидалось 6667, округление до ближайшего)", q.Coverage)
	}
}

// ---- порог мелких долгов, сумма и возраст вместе

func TestSmallOldReceivablesAreGroupedAndAgeComesWithAmount(t *testing.T) {
	asOf := sep30
	e := newEnv(t, asOf)
	e.s.Config = Config{MinDebtKopecks: rubK(1000)}
	mk := func(name string, kop int64, days int) {
		due := asOf.AddDate(0, 0, -days)
		e.db.Create(&models.Receivable{ClientID: e.id, CounterpartyName: name, AmountKopecks: kop, DueDate: &due, TermAssumed: true})
	}
	mk("Покупатель 001", rubK(5000), 300) // старый счёт покупателя 001 на 2 000 ₽ и новее на 3 000 ₽
	mk("Покупатель 001", rubK(2000), 400)
	mk("Покупатель 002", rubK(999), 900)  // ровно ниже порога: мелкий
	mk("Покупатель 003", rubK(1000), 250) // ровно порог: отдельная находка
	mk("Покупатель 004", rubK(30), 700)
	mk("Покупатель 004", rubK(20), 500)
	mk("Покупатель 005", rubK(1), 800)
	fs := e.find(t, RuleOldReceivable)
	byKey := map[string]Finding{}
	for _, f := range fs {
		byKey[f.Key] = f
	}
	if len(fs) != 3 {
		t.Fatalf("находок %d, ожидалось 3 (покупатели 001, 003 и группа мелких): %+v", len(fs), fs)
	}
	c1 := e.one2(t, byKey["old_receivable|Покупатель 001|"].Key)
	// возраст самого старого счёта показан вместе с его суммой, а не отдельно
	if want := "Покупатель 001: " + format.Rubles(rubK(7000)) + "; самый старый счёт " + format.Rubles(rubK(2000)) + ", " + format.Days(400); c1.Headline != want {
		t.Errorf("заголовок %q, ожидалось %q", c1.Headline, want)
	}
	if _, ok := byKey["old_receivable|Покупатель 003|"]; !ok {
		t.Error("ровно порог должен давать отдельную находку")
	}
	small, ok := byKey["old_receivable|small|"]
	if !ok || small.Importance != Info {
		t.Fatalf("группа мелких: %+v", small)
	}
	// 999 ₽, 50 ₽ и 1 ₽: три покупателя, 1 050 ₽
	if want := "Ещё 3 мелких долга на " + format.Rubles(rubK(999)+rubK(50)+rubK(1)); small.Headline != want {
		t.Errorf("группа: %q, ожидалось %q", small.Headline, want)
	}
	full := e.one2(t, small.Key)
	var oldest string
	for _, f := range full.Facts {
		if strings.HasPrefix(f.Label, "Самый старый") {
			oldest = f.Value
		}
	}
	if want := format.Rubles(rubK(999)) + ", " + format.Days(900); oldest != want {
		t.Errorf("самый старый мелкий долг: %q, ожидалось %q", oldest, want)
	}
	// без минимума мелких долгов нет, каждый покупатель даёт свою находку
	e.s.Config = Config{}
	if fs := e.find(t, RuleOldReceivable); len(fs) != 5 {
		t.Errorf("без порога находок %d, ожидалось 5", len(fs))
	}
}

func (e env) one2(t *testing.T, key string) Finding {
	t.Helper()
	f, err := e.s.Finding(context.Background(), e.id, key)
	if err != nil {
		t.Fatal(err)
	}
	return f
}

func TestOverduePayablesHeadlineShowsAmountWithAge(t *testing.T) {
	asOf := sep30
	db := testutil.NewDB(t)
	mk := func(e env, name string, kop int64, days int) {
		due := asOf.AddDate(0, 0, -days)
		e.db.Create(&models.Payable{ClientID: e.id, CounterpartyName: name, AmountKopecks: kop, DueDate: &due})
	}
	// копеечный хвост старше всех не определяет заголовок и важность: возраст берётся у платежа не меньше минимума
	e := envOn(t, db, "Хвост", asOf)
	e.s.Config = Config{MinDebtKopecks: rubK(1000)}
	mk(e, "П1", rubK(40), 900)
	mk(e, "П2", rubK(5000), 10)
	mk(e, "П3", rubK(100_000), 10)
	f := e.one(t, RuleOverduePayables)
	want := "Просрочено: " + format.Rubles(rubK(105_040)) + ", платежей 3; самый старый платёж " + format.Rubles(rubK(100_000)) + ", " + format.Days(10)
	if f.Headline != want {
		t.Errorf("заголовок %q, ожидалось %q", f.Headline, want)
	}
	if f.Importance != Important { // 105 040 из 105 040: доля больше 20%, но и по возрасту 10 дней не важно; важность от доли
		t.Errorf("важность %s", f.Importance)
	}
	// копеечный хвост в 900 дней при остальном малом и свежем долге: не «важно» по возрасту
	e2 := envOn(t, db, "Хвост-2", asOf)
	e2.s.Config = Config{MinDebtKopecks: rubK(1000)}
	mk(e2, "П1", rubK(40), 900)
	mk(e2, "П2", rubK(1000), 10)
	mk(e2, "П3", rubK(1_000_000), -5) // не просрочен
	f2 := e2.one(t, RuleOverduePayables)
	if f2.Importance != Attention || strings.Contains(f2.Headline, format.Days(900)) || !strings.Contains(f2.Headline, format.Days(10)) {
		t.Errorf("хвост определил заголовок или важность: %+v", f2)
	}
	// все просроченные платежи мелкие: возраста в заголовке нет
	e3 := envOn(t, db, "Хвост-3", asOf)
	e3.s.Config = Config{MinDebtKopecks: rubK(1000)}
	mk(e3, "П1", rubK(40), 900)
	f3 := e3.one(t, RuleOverduePayables)
	if strings.Contains(f3.Headline, "самый старый") || f3.Importance != Important /* 100% кредиторки */ {
		t.Errorf("все платежи мелкие: %+v", f3)
	}
}

// ---- согласованность находки «без категории» с экраном «Расходы»

func TestUncategorizedFindingMatchesTheExpensesScreen(t *testing.T) {
	e := newEnv(t, sep30)
	e.expense(t, d(2026, 6, 10), "Аренда", rubK(900), "a0")
	e.expense(t, d(2026, 6, 11), models.ExpenseNeedsReview, rubK(100), "u0") // июнь вне окна
	e.expense(t, d(2026, 7, 10), "Аренда", rubK(400), "a1")
	e.expense(t, d(2026, 7, 11), models.ExpenseNeedsReview, rubK(100), "u1")
	e.expense(t, d(2026, 8, 10), "Аренда", rubK(300), "a2")
	e.expense(t, d(2026, 8, 11), "", rubK(150), "u2")
	e.expense(t, d(2026, 9, 10), "Аренда", rubK(200), "a3")
	e.expense(t, d(2026, 9, 11), models.ExpenseNeedsReview, rubK(250), "u3")
	f := e.one(t, RuleUncategorized)
	// те же числа, что экран «Расходы» показывает по месяцам окна (июль, август, сентябрь)
	rep := &reports.Service{DB: e.db}
	var review, total int64
	for _, month := range []string{"2026-07", "2026-08", "2026-09"} {
		ov, err := rep.ExpensesOverview(context.Background(), e.id, "month", month)
		if err != nil {
			t.Fatal(err)
		}
		total += *ov.TotalKopecks
		cat, err := rep.ExpensesCategory(context.Background(), e.id, models.ExpenseNeedsReview, "month", month, "suppliers")
		if err != nil {
			t.Fatal(err)
		}
		review += cat.TotalKopecks
	}
	if want := pct(review, total) + " расходов за июль 2026 — сентябрь 2026: " + format.Rubles(review); f.Headline != want {
		t.Errorf("заголовок %q, по экрану ожидалось %q", f.Headline, want)
	}
	facts := map[string]string{}
	for _, fa := range f.Facts {
		facts[fa.Label] = fa.Value
	}
	if facts["Без категории за период"] != format.Rubles(review) || facts["Все расходы за период"] != format.Rubles(total) {
		t.Errorf("факты %v, по экрану без категории %s из %s", facts, format.Rubles(review), format.Rubles(total))
	}
	// за всё время (экран «Всё»): та же сумма без ограничения окном
	all, err := rep.ExpensesOverview(context.Background(), e.id, "all", "")
	if err != nil {
		t.Fatal(err)
	}
	allCat, err := rep.ExpensesCategory(context.Background(), e.id, models.ExpenseNeedsReview, "all", "", "suppliers")
	if err != nil {
		t.Fatal(err)
	}
	want := pct1(allCat.TotalKopecks, *all.TotalKopecks) + ": " + format.Rubles(allCat.TotalKopecks) + " из " + format.Rubles(*all.TotalKopecks)
	if got := facts["Доля за всё время (экран «Расходы», «Всё»)"]; got != want {
		t.Errorf("за всё время %q, по экрану ожидалось %q", got, want)
	}
	if facts["Период"] == "" || !strings.Contains(facts["Период"], "июль 2026") {
		t.Errorf("период в фактах: %q", facts["Период"])
	}
}

// ---- сверка: сведения загрузчика, находка и проверки

func TestReconFactsFeedFindingAndChecks(t *testing.T) {
	e := newEnv(t, sep30)
	e.fact(t, models.FactReconOSV, 1000, 6, "")
	e.fact(t, models.FactReconBank, 48, 3, "")
	e.fact(t, models.FactReconReports, 200, 0, "")
	e.fact(t, models.FactReconManual, 9, 0, "")
	f := e.one(t, RuleReconGaps)
	if want := "Расхождений со сверкой: 9 из 1248 сверенных значений, разобрано вручную 9"; f.Headline != want || f.Importance != Info {
		t.Errorf("находка: %q %s", f.Headline, f.Importance)
	}
	q, err := e.s.Quality(context.Background(), e.id)
	if err != nil {
		t.Fatal(err)
	}
	checks := map[string]Check{}
	for _, c := range q.Checks {
		checks[c.ID] = c
	}
	if len(q.Checks) != 5 || checks[models.FactLoaderControl].Result != "not_run" || checks[models.FactReconOSV].Result != "issues" || checks[models.FactReconReports].Result != "ok" ||
		checks[models.FactReconReports].Label != "Сверка с карточкой банковского счёта и анализом выручки и расходов" ||
		checks[models.FactReconManual].Result != "ok" || checks[models.FactReconManual].Detail != "Разобрано 9 из 9 расхождений" {
		t.Errorf("проверки: %+v", q.Checks)
	}
	// разобрано меньше, чем расхождений: проверка с замечанием
	e.db.Model(&models.DataFact{}).Where("client_id = ? AND key = ?", e.id, models.FactReconManual).Update("count", 5)
	q, _ = e.s.Quality(context.Background(), e.id)
	for _, c := range q.Checks {
		if c.ID == models.FactReconManual && (c.Result != "issues" || c.Detail != "Разобрано 5 из 9 расхождений") {
			t.Errorf("не всё разобрано: %+v", c)
		}
	}
}

func TestPct1HasOneDecimal(t *testing.T) {
	for _, c := range []struct {
		part, whole int64
		want        string
	}{{98, 1000, "9,8%"}, {1, 3, "33,3%"}, {2, 3, "66,7%"}, {0, 5, "0,0%"}, {5, 5, "100,0%"}, {1, 0, "—"}} {
		if got := pct1(c.part, c.whole); got != c.want {
			t.Errorf("%d из %d: %q, ожидалось %q", c.part, c.whole, got, c.want)
		}
	}
}
