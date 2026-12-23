// Package demodata генерирует синтетический демо-датасет одного виртуального
// клиента с заложенными сценариями из ТЗ (раздел 3, шаг 3): рост аренды без
// роста выручки, просроченный дебитор, скачок расходов в одной категории,
// плавное падение прибыли, сезонный провал выручки (обратный тест на
// ложные тревоги).
//
// Пакет не ходит в БД: Generate возвращает готовые строки моделей без
// ClientID, запись делает cmd/seeddemo. Те же данные служат эталоном для
// тестов отчётов и проверки LLM — все цифры детерминированы.
//
// Даты считаются от AnchorToday. Месячные итоги по категориям точные, без
// шума; случайны только дни и разбиение суммы внутри месяца.
package demodata

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"math"
	"math/rand"
	"sort"
	"time"

	"assistant-backend/internal/models"
	"assistant-backend/internal/tax"
)

const (
	ClientName     = "ООО «Тёплый Дом» (демо)"
	ClientIndustry = "Ремонт и отделка помещений"

	// IncomeClientName — второй выдуманный демо-клиент на УСН «доходы» (экран «Налоги» без расходов и минимального налога); данные те же, что
	// у первого, налоговый профиль другой. Посев: seeddemo --income-client.
	IncomeClientName     = "ИП Ветрова (демо, УСН «доходы»)"
	IncomeClientIndustry = "Ремонт и отделка помещений"
	// IncomeRateBps — ставка УСН «доходы» второго демо-клиента: 6%.
	IncomeRateBps = 600
)

// Категории расходов.
const (
	CatRent      = "Аренда"
	CatSalary    = "Зарплата"
	CatMaterials = "Материалы"
	CatAds       = "Реклама"
	CatTransport = "Транспорт и логистика"
	CatTaxes     = "Налоги и взносы"
	CatSoftware  = "Связь и ПО"
	CatOther     = "Прочее"
)

// Категории доходов.
const (
	IncomeTurnkey    = "Ремонт квартир под ключ"
	IncomeCommercial = "Отделка коммерческих помещений"
	IncomeDesign     = "Дизайн-проекты"
)

const (
	seed = 42

	// ownerDrawDay — день выплаты собственнику. Выплата (распределение
	// прибыли) влияет только на остаток, в Expense её нет: это не расход.
	ownerDrawDay = 25
)

var (
	// AnchorToday — «сегодня» датасета. Отчёты должны получать «сегодня»
	// параметром, а не из time.Now().
	AnchorToday = date(2026, time.September, 29)
	// StartDate — 22 месяца истории: два января нужны, чтобы сезонный
	// провал был доказуемо сезонным.
	StartDate = date(2024, time.December, 1)

	OpeningBalanceKopecks = rub(1_200_000)
	OwnerDrawKopecks      = rub(350_000)
)

// revenueByMonth — выручка по месяцам, ₽. Сценарии:
//   - январь 2025 и 2026 — сезонный провал (≈ −39% к декабрю);
//   - март–сентябрь 2026 — «стабильная» выручка в коридоре ±0,2%.
var revenueByMonth = map[string]int64{
	"2024-12": 2_600_000,
	"2025-01": 1_580_000,
	"2025-02": 2_300_000,
	"2025-03": 2_400_000,
	"2025-04": 2_500_000,
	"2025-05": 2_500_000,
	"2025-06": 2_500_000,
	"2025-07": 2_500_000,
	"2025-08": 2_500_000,
	"2025-09": 2_500_000,
	"2025-10": 2_550_000,
	"2025-11": 2_500_000,
	"2025-12": 2_600_000,
	"2026-01": 1_600_000,
	"2026-02": 2_400_000,
	"2026-03": 2_500_000,
	"2026-04": 2_504_000,
	"2026-05": 2_497_000,
	"2026-06": 2_503_000,
	"2026-07": 2_498_000,
	"2026-08": 2_502_000,
	"2026-09": 2_500_000,
}

// Dataset — строки моделей без ClientID (проставляет сидер).
type Dataset struct {
	Incomes     []models.Income
	Expenses    []models.Expense
	Balances    []models.BalanceSnapshot
	Receivables []models.Receivable
	Payables    []models.Payable
	Deadlines   []models.Deadline
	// Withdrawals — прочие движения денег: выплата собственнику каждого месяца (она лежит в остатке по дням, но не в расходах),
	// поэтому «Движение денег» в демо сходится без невязки.
	Withdrawals []models.CashWithdrawal
	// TaxProfiles — налоговый профиль демо-клиента: УСН «доходы минус расходы», 5% и минимальный налог 1%; он открывает экраны «Налоги».
	TaxProfiles []models.TaxProfile
}

type generator struct {
	rng *rand.Rand
	ds  Dataset
	seq int
	// regime — налоговый режим профиля (usn_income_expense или usn_income)
	regime string
}

// Generate строит весь датасет. Результат детерминирован.
func Generate() Dataset { return generate(models.TaxRegimeUSNIncomeExpense) }

// GenerateIncome — тот же датасет, но налоговый профиль УСН «доходы» (6%): сумма аванса УСН за девять месяцев считается по этому профилю.
func GenerateIncome() Dataset { return generate(models.TaxRegimeUSNIncome) }

func generate(regime string) Dataset {
	g := &generator{rng: rand.New(rand.NewSource(seed)), regime: regime}

	for m := StartDate; !m.After(AnchorToday); m = m.AddDate(0, 1, 0) {
		g.month(m)
	}
	sort.SliceStable(g.ds.Incomes, func(i, j int) bool { return g.ds.Incomes[i].Date.Before(g.ds.Incomes[j].Date) })
	sort.SliceStable(g.ds.Expenses, func(i, j int) bool { return g.ds.Expenses[i].Date.Before(g.ds.Expenses[j].Date) })
	assignExpenseKeys(g.ds.Expenses)

	g.balances()
	g.withdrawals()
	g.receivables()
	g.payables()
	g.deadlines()
	return g.ds
}

func (g *generator) month(m time.Time) {
	maxDay := lastDay(m)
	if m.Year() == AnchorToday.Year() && m.Month() == AnchorToday.Month() {
		maxDay = AnchorToday.Day()
	}
	g.incomes(m, maxDay)
	g.expenses(m, maxDay)
}

var counterparties = []string{
	"ООО «Ветер Перемен»", "ИП Никитин Д.С.", "ООО «Аврора-Строй»", "АО «Северный Двор»",
	"ООО «Комфорт-Сервис»", "ИП Лебедева О.А.", "ООО «Гарант Девелопмент»", "ООО «Уют-Плюс»",
}

var suppliers = []string{
	"ООО «ЛесТорг»", "ООО «КраскиОпт»", "АО «СтройБаза»", "ООО «ПолМастер»", "ИП Гордеев Р.П.",
}

func (g *generator) incomes(m time.Time, maxDay int) {
	revenue, ok := revenueByMonth[monthKey(m)]
	if !ok {
		panic("demodata: нет выручки для месяца " + monthKey(m))
	}
	n := 10 + g.rng.Intn(5)
	days := g.randomDays(m, n, 1, maxDay, true)
	amounts := g.split(rub(revenue), n)
	for i := 0; i < n; i++ {
		g.seq++
		g.ds.Incomes = append(g.ds.Incomes, models.Income{
			Category:      g.incomeCategory(),
			AmountKopecks: amounts[i],
			Date:          dayOf(m, days[i]),
			Description: fmt.Sprintf("Оплата по договору №%d: %s",
				g.seq, counterparties[g.rng.Intn(len(counterparties))]),
		})
	}
}

func (g *generator) incomeCategory() string {
	switch r := g.rng.Float64(); {
	case r < 0.6:
		return IncomeTurnkey
	case r < 0.9:
		return IncomeCommercial
	default:
		return IncomeDesign
	}
}

func (g *generator) expenses(m time.Time, maxDay int) {
	revenue := revenueByMonth[monthKey(m)]
	creep := creepFactor(m)

	// Аренда: сценарий 1 — с 01.09.2026 180 000 → 240 000 при плоской выручке.
	rent, rentDesc := int64(180_000), "Аренда офиса и склада"
	if !m.Before(date(2026, time.September, 1)) {
		rent, rentDesc = 240_000, "Аренда офиса и склада (новые условия с 01.09.2026)"
	}
	g.addExpense(CatRent, m, 1, rub(rent), rentDesc)

	// Зарплата: сценарий 4 — рост +1,5% в месяц с марта 2026.
	salary := rub(int64(math.Round(780_000 * creep)))
	first := rub(int64(math.Round(float64(salary/100) * 0.6)))
	g.addExpense(CatSalary, m, 10, first, "Зарплата: окончательный расчёт за прошлый месяц")
	g.addExpense(CatSalary, m, 20, salary-first, "Зарплата: аванс")

	// Материалы: до марта 2026 — 24% выручки, дальше база 600 000 с ростом.
	materials := rub(int64(math.Round(0.24 * float64(revenue))))
	if creep > 1 {
		materials = rub(int64(math.Round(600_000 * creep)))
	}
	g.materialPurchases(m, maxDay, materials)

	g.addExpense(CatTaxes, m, 28, rub(200_000), "ЕНП: НДФЛ и страховые взносы")
	g.addExpense(CatSoftware, m, 10, rub(30_000), "Связь и программное обеспечение")

	g.spread(CatAds, m, 3, 3, 25, rub(110_000), "Контекстная реклама и печать")
	g.spread(CatTransport, m, 4, 1, maxDay, rub(80_000), "Транспорт и доставка")
	g.spread(CatOther, m, 2+g.rng.Intn(2), 1, maxDay, rub(50_000), "Хозяйственные расходы")

	// Сценарий 3: разовый скачок по транспорту в октябре 2025 (80 000 → 240 000).
	if monthKey(m) == "2025-10" {
		g.addExpense(CatTransport, m, 14, rub(160_000),
			"Аренда спецтехники (срочная доставка материалов, разовая)")
	}
}

// materialPurchases — закупки по понедельникам и четвергам.
func (g *generator) materialPurchases(m time.Time, maxDay int, total int64) {
	var days []int
	for d := 1; d <= maxDay; d++ {
		if wd := dayOf(m, d).Weekday(); wd == time.Monday || wd == time.Thursday {
			days = append(days, d)
		}
	}
	amounts := g.split(total, len(days))
	for i, d := range days {
		g.addExpense(CatMaterials, m, d, amounts[i],
			"Закупка материалов: "+suppliers[g.rng.Intn(len(suppliers))])
	}
}

// spread раскладывает месячный итог категории на n платежей в случайные дни.
func (g *generator) spread(cat string, m time.Time, n, minDay, maxDay int, total int64, desc string) {
	days := g.randomDays(m, n, minDay, maxDay, false)
	amounts := g.split(total, n)
	for i := 0; i < n; i++ {
		g.addExpense(cat, m, days[i], amounts[i], desc)
	}
}

func (g *generator) addExpense(cat string, m time.Time, day int, amount int64, desc string) {
	g.ds.Expenses = append(g.ds.Expenses, models.Expense{
		Category:      cat,
		AmountKopecks: amount,
		Date:          dayOf(m, day),
		Description:   desc,
	})
}

// creepFactor — множитель роста зарплаты и материалов: +1,5% в месяц,
// начиная с марта 2026 (март = 1 шаг, сентябрь = 7). До марта — 1.
func creepFactor(m time.Time) float64 {
	k := (m.Year()-2026)*12 + int(m.Month()) - 2
	if k < 1 {
		return 1
	}
	return math.Pow(1.015, float64(k))
}

// balances считает остаток на конец каждого дня: вчера + доходы − расходы −
// выплата собственнику (25-го числа, только в остатке).
func (g *generator) balances() {
	in := map[string]int64{}
	for _, r := range g.ds.Incomes {
		in[dayKey(r.Date)] += r.AmountKopecks
	}
	out := map[string]int64{}
	for _, r := range g.ds.Expenses {
		out[dayKey(r.Date)] += r.AmountKopecks
	}

	balance := OpeningBalanceKopecks
	for d := StartDate; !d.After(AnchorToday); d = d.AddDate(0, 0, 1) {
		receipts, payments := in[dayKey(d)], out[dayKey(d)]
		if d.Day() == ownerDrawDay {
			payments += OwnerDrawKopecks
		}
		balance += receipts - payments
		cash := int64(0)
		g.ds.Balances = append(g.ds.Balances, models.BalanceSnapshot{
			Date: d, BalanceKopecks: balance, AccountReceiptsKopecks: &receipts, AccountPaymentsKopecks: &payments, CashBalanceKopecks: &cash,
		})
	}
}

// withdrawals — выплата собственнику (OwnerDrawKopecks в ownerDrawDay каждого месяца до даты данных) строкой «прочие движения»: минус,
// деньги ушли со счёта. Суммы доходов, расходов и остатков демо она не меняет.
func (g *generator) withdrawals() {
	for m := StartDate; !m.After(AnchorToday); m = m.AddDate(0, 1, 0) {
		if m.AddDate(0, 0, ownerDrawDay-1).After(AnchorToday) {
			continue
		}
		g.ds.Withdrawals = append(g.ds.Withdrawals, models.CashWithdrawal{Month: m, Kind: models.WithdrawalOtherMovement, AmountKopecks: -OwnerDrawKopecks})
	}
}

// receivables — сценарий 2: ООО «СтройАльянс» не платит 62 дня.
func (g *generator) receivables() {
	rows := []struct {
		name   string
		amount int64
		due    time.Time
	}{
		{"ООО «СтройАльянс»", 640_000, date(2026, time.July, 29)},   // 62 дня просрочки
		{"ИП Крылов А.В.", 185_000, date(2026, time.August, 25)},    // 35 дней
		{"ООО «Домовой»", 95_000, date(2026, time.September, 22)},   // 7 дней, ниже порога
		{"ООО «Меридиан»", 420_000, date(2026, time.October, 10)},   // не просрочен
		{"АО «Ремстрой-Юг»", 310_000, date(2026, time.October, 20)}, // не просрочен
		{"ИП Соколова Н.Г.", 150_000, date(2026, time.November, 5)}, // не просрочен
	}
	for _, r := range rows {
		g.ds.Receivables = append(g.ds.Receivables, models.Receivable{
			CounterpartyName: r.name, AmountKopecks: rub(r.amount), DueDate: ptr(r.due),
		})
	}
}

func (g *generator) payables() {
	rows := []struct {
		name   string
		amount int64
		due    time.Time
	}{
		{"ООО «ЛесТорг»", 380_000, date(2026, time.October, 3)}, // ближайший, через 4 дня
		{"ИП Гордеев Р.П.", 95_000, date(2026, time.October, 8)},
		{"ООО «ТрансЛайн»", 120_000, date(2026, time.October, 15)},
		{"ООО «КраскиОпт»", 210_000, date(2026, time.October, 25)},
		{"ООО «Реклама-Медиа»", 60_000, date(2026, time.November, 10)},
	}
	for _, r := range rows {
		g.ds.Payables = append(g.ds.Payables, models.Payable{
			CounterpartyName: r.name, AmountKopecks: rub(r.amount), DueDate: ptr(r.due),
		})
	}
}

// deadlines — сроки по календарю 2026 с учётом переносов на рабочие дни.
// Аванс УСН за 9 месяцев — то, что считает экран «Расчёт УСН» по профилю демо-клиента (5% и минимальный налог 1%): налог за 9 месяцев
// нарастающим итогом минус налог за полугодие, округлён до тысячи рублей. Сумма и экран «Налоги» сходятся по построению.
func (g *generator) deadlines() {
	if g.regime == models.TaxRegimeUSNIncome {
		g.ds.TaxProfiles = []models.TaxProfile{{Regime: models.TaxRegimeUSNIncome, RateBps: IncomeRateBps, MinTaxBps: 0}}
	} else {
		g.ds.TaxProfiles = []models.TaxProfile{{Regime: models.TaxRegimeUSNIncomeExpense, RateBps: models.DefaultTaxRateBps, MinTaxBps: models.DefaultMinTaxBps}}
	}
	usn := rub(int64(math.Round(float64(g.usnAdvanceNineMonths())/100/1000)) * 1000)
	enp := rub(200_000)

	rows := []struct {
		title  string
		due    time.Time
		amount *int64
	}{
		{"РСВ и 6-НДФЛ за 9 месяцев (25.10 — воскресенье)", date(2026, time.October, 26), nil},
		{"Авансовый платёж по УСН за 9 месяцев", date(2026, time.October, 28), ptrInt(usn)},
		{"ЕНП: НДФЛ и страховые взносы за сентябрь", date(2026, time.October, 28), ptrInt(enp)},
		{"ЕНП: НДФЛ и страховые взносы за октябрь (28.11 — суббота)", date(2026, time.November, 30), ptrInt(enp)},
		{"ЕНП: НДФЛ и страховые взносы за ноябрь", date(2026, time.December, 28), ptrInt(enp)},
	}
	for _, r := range rows {
		g.ds.Deadlines = append(g.ds.Deadlines, models.Deadline{
			Title: r.title, DueDate: r.due, AmountKopecks: r.amount,
		})
	}
}

// usnAdvanceNineMonths — оценка аванса УСН за девять месяцев 2026 года по доходам и расходам демо-клиента и профилю демо (пакет tax).
func (g *generator) usnAdvanceNineMonths() int64 {
	b := tax.Book{Profile: tax.DefaultProfile(), AsOf: AnchorToday}
	if g.regime == models.TaxRegimeUSNIncome {
		line, err := tax.NewTimeline([]tax.ProfilePeriod{{From: StartDate, Regime: models.TaxRegimeUSNIncome, RateBps: IncomeRateBps}})
		if err != nil {
			panic(err) // один период: ошибки быть не может
		}
		b.Periods = line
	}
	for _, in := range g.ds.Incomes {
		b.Incomes = append(b.Incomes, tax.Income{Date: in.Date, Amount: in.AmountKopecks})
	}
	for _, e := range g.ds.Expenses {
		b.Expenses = append(b.Expenses, tax.Expense{Date: e.Date, Category: e.Category, Amount: e.AmountKopecks})
	}
	for _, q := range b.Year(AnchorToday.Year()) {
		if q.Key == tax.PeriodM9 {
			return q.Increment
		}
	}
	return 0
}

// split делит сумму (кратную рублю) на n положительных частей, тоже кратных
// рублю, с случайными весами; сумма частей точно равна total.
func (g *generator) split(total int64, n int) []int64 {
	weights := make([]float64, n)
	var sum float64
	for i := range weights {
		weights[i] = 0.5 + g.rng.Float64()
		sum += weights[i]
	}
	rubles := total / 100
	parts := make([]int64, n)
	var acc int64
	for i := 0; i < n-1; i++ {
		p := int64(math.Round(float64(rubles) * weights[i] / sum))
		parts[i] = rub(p)
		acc += p
	}
	parts[n-1] = rub(rubles - acc)
	return parts
}

// randomDays выбирает n дней месяца из [minDay, maxDay] (с повторами),
// по возрастанию.
func (g *generator) randomDays(m time.Time, n, minDay, maxDay int, weekdaysOnly bool) []int {
	var candidates []int
	for d := minDay; d <= maxDay; d++ {
		if weekdaysOnly {
			if wd := dayOf(m, d).Weekday(); wd == time.Saturday || wd == time.Sunday {
				continue
			}
		}
		candidates = append(candidates, d)
	}
	days := make([]int, n)
	for i := range days {
		days[i] = candidates[g.rng.Intn(len(candidates))]
	}
	sort.Ints(days)
	return days
}

func date(y int, m time.Month, d int) time.Time {
	return time.Date(y, m, d, 0, 0, 0, 0, time.UTC)
}

func dayOf(m time.Time, day int) time.Time { return date(m.Year(), m.Month(), day) }

func lastDay(m time.Time) int { return date(m.Year(), m.Month()+1, 0).Day() }

func monthKey(m time.Time) string { return m.Format("2006-01") }

func dayKey(d time.Time) string { return d.Format("2006-01-02") }

func rub(n int64) int64 { return n * 100 }

func ptr(t time.Time) *time.Time { return &t }

// ptrInt возвращает указатель на копию: каждая строка получает свой *int64,
// а не общий на несколько записей.
func ptrInt(v int64) *int64 { return &v }

// assignExpenseKeys даёт каждому демо-расходу стабильный ключ (хэш даты, статьи, суммы и порядкового номера среди одинаковых), чтобы демо-клиент
// работал так же, как пилот: платёж с ключом можно найти и назначить ему категорию. Дата, статья, сумма и описание не меняются: отчёты и
// эталонные кадры прежние (охрана TestDemoExpensesAreUnchangedByKeys).
func assignExpenseKeys(es []models.Expense) {
	seen := map[string]int{}
	for i := range es {
		base := fmt.Sprintf("demo|%s|%s|%d", es[i].Date.Format("2006-01-02"), es[i].Category, es[i].AmountKopecks)
		n := seen[base]
		seen[base]++
		sum := sha256.Sum256([]byte(fmt.Sprintf("%s|%d", base, n)))
		es[i].ExternalKey = hex.EncodeToString(sum[:])
	}
}
