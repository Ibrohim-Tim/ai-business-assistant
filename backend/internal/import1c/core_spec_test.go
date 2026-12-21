package import1c

import (
	"errors"
	"os"
	"path/filepath"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/jackc/pgx/v5"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
)

// Спецификация ядра загрузчика, добавленная по итогам мутационного прогона `import1c_core` (backend/tools/mutation/specs): значения написаны
// отдельно от кода, названия и суммы выдуманные.

func TestShiftDateCenturyIsNotLeap(t *testing.T) {
	d := Day(2024, time.February, 29)
	if got := ShiftDate(d, 76).Format("2006-01-02"); got != "2100-02-28" {
		t.Errorf("2100 год не високосный: %s", got)
	}
	if got := ShiftDate(d, 376).Format("2006-01-02"); got != "2400-02-29" {
		t.Errorf("2400 год високосный: %s", got)
	}
}

func TestDocKindCollapsesSpaces(t *testing.T) {
	for _, in := range []string{"Списание  с   расчетного счета 000012 от 01.02.2023", "  Списание с расчётного счёта № 5", "СПИСАНИЕ С РАСЧЕТНОГО СЧЕТА1"} {
		doc := in
		if got := DocKind(&doc); got != "Списание с расчетного счета" {
			t.Errorf("%q: %q", in, got)
		}
	}
	unknown := "Документ неизвестного вида 12"
	if got := DocKind(&unknown); got != "Документ" {
		t.Errorf("незнакомый вид: %q", got)
	}
}

func TestExpenseKeyDependsOnNumber(t *testing.T) {
	a, b, a2 := ExpenseKey("база", 0), ExpenseKey("база", 1), ExpenseKey("база", 0)
	if a == b || a != a2 || len(a) != 64 {
		t.Errorf("ключи: %s %s %s", a, b, a2)
	}
}

func TestGateNoFingerprintHasItsOwnReason(t *testing.T) {
	sha := strings.Repeat("a", 64)
	p := filepath.Join(t.TempDir(), "r.md")
	if err := os.WriteFile(p, []byte("ИТОГ: сошлось (без отпечатка)\n"), 0o600); err != nil {
		t.Fatal(err)
	}
	// пустой отпечаток книги у вызывающего не должен совпасть с отсутствием отпечатка в отчёте
	for _, ledger := range []string{sha, ""} {
		err := CheckGate(p, ledger)
		if err == nil || !strings.Contains(err.Error(), "нет отпечатка книги") {
			t.Errorf("отпечаток книги %q: %v", ledger, err)
		}
	}
}

func TestGateReasonsAreDistinct(t *testing.T) {
	sha := strings.Repeat("a", 64)
	head := "Книга проводок: sha256 " + sha + ", строк 5\n"
	cases := map[string]string{
		"непринятых расхождений 1":        head + "- [РАСХОЖДЕНИЕ] С1\nИТОГ: сошлось\n",
		"несработавших исключений 1":      head + "- [НЕ СРАБОТАЛО] С1\nИТОГ: сошлось\n",
		"нет итога «сошлось»":             head + "ИТОГ: НЕ СОШЛОСЬ\n",
		"отчёт сверки относится к другой": strings.Replace(head, sha, strings.Repeat("c", 64), 1) + "ИТОГ: сошлось\n",
	}
	for want, text := range cases {
		p := filepath.Join(t.TempDir(), "r.md")
		if err := os.WriteFile(p, []byte(text), 0o600); err != nil {
			t.Fatal(err)
		}
		if err := CheckGate(p, sha); err == nil || !strings.Contains(err.Error(), want) {
			t.Errorf("ожидалась причина %q: %v", want, err)
		}
	}
}

func TestEnsureDatabaseRefusalReason(t *testing.T) {
	for _, dsn := range []string{
		"host=127.0.0.1 user=u password=SYNTHETIC-pw dbname=assistant port=5432",
		"host=127.0.0.1 user=u password=SYNTHETIC-pw dbname=assistant_pilot_x port=5432",
		"host=127.0.0.1 user=u password=SYNTHETIC-pw dbname=postgres port=5432",
	} {
		created, err := EnsureDatabase(t.Context(), dsn)
		if created || err == nil || !strings.Contains(err.Error(), "создаётся только база") {
			t.Errorf("отказ должен быть по имени базы, а не по сети: %v %v", created, err)
		}
	}
}

// Существующая база пилота не пересоздаётся и не создаётся заново: нужен живой сервер с базой assistant_pilot, иначе тест пропускается.
func TestEnsureDatabaseLeavesAnExistingPilotAlone(t *testing.T) {
	_ = schemaDB(t) // читает backend/.env и проверяет, что работаем с тестовой базой
	base := os.Getenv("TEST_DATABASE_URL")
	if base == "" {
		t.Skip("нет TEST_DATABASE_URL")
	}
	cfg, err := pgx.ParseConfig(base)
	if err != nil {
		t.Skip("строка подключения не разобрана")
	}
	admin := cfg.Copy()
	admin.Database = "postgres"
	conn, err := pgx.ConnectConfig(t.Context(), admin)
	if err != nil {
		t.Skip("служебная база недоступна")
	}
	var exists bool
	err = conn.QueryRow(t.Context(), `SELECT EXISTS (SELECT 1 FROM pg_database WHERE datname = $1)`, PilotDatabase).Scan(&exists)
	_ = conn.Close(t.Context())
	if err != nil || !exists {
		t.Skip("базы пилота на этом сервере нет: проверка только на машине разработки")
	}
	pilotDSN := regexp.MustCompile(`dbname=\S+`).ReplaceAllString(base, "dbname="+PilotDatabase)
	if pilotDSN == base {
		t.Skip("строка подключения не в виде ключ=значение")
	}
	created, err := EnsureDatabase(t.Context(), pilotDSN)
	if err != nil || created {
		t.Errorf("существующая база пилота: создана=%v, ошибка=%v", created, err)
	}
}

func TestReplaceExtendsButNeverShortensTheSubscription(t *testing.T) {
	db := schemaDB(t)
	_, _, _, rows := newWorld(t)
	read := func() *time.Time {
		var c models.Client
		if err := db.Where("name = ?", ClientName).First(&c).Error; err != nil {
			t.Fatal(err)
		}
		return c.PaidUntil
	}
	first, later, earlier := Day(2027, 12, 2), Day(2028, 6, 1), Day(2027, 1, 1)
	for _, step := range []struct {
		paid, want time.Time
	}{{first, first}, {later, later}, {earlier, later}, {later, later}} {
		if _, _, err := Replace(db, rows, step.paid, nil); err != nil {
			t.Fatal(err)
		}
		if got := read(); got == nil || !got.Equal(step.want) {
			t.Errorf("срок подписки после загрузки с %v: %v, ожидался %v", step.paid, got, step.want)
		}
	}
}

func TestCategoryByTextRulesOneByOne(t *testing.T) {
	cases := []struct{ text, want string }{
		{"Оплата труда", CatSalary}, {"Больничные листы", CatSalary}, {"Заработная плата", CatSalary}, {"Отпускные", CatSalary}, {"Зарплата за месяц", CatSalary},
		{"Страховые взносы", CatTaxes}, {"Налог на имущество", CatTaxes}, {"Страхование", CatTaxes},
		{"Аренда помещения", CatRent}, {"Электроэнергия", CatUtilities}, {"Вывоз ТКО", CatUtilities}, {"Водоснабжение", CatUtilities},
		{"Водоотведение", CatUtilities}, {"Отопление", CatUtilities}, {"Коммунальные услуги", CatUtilities},
		{"Реклама в интернете", CatAds},
		{"Транспортные услуги", CatTransport}, {"Доставка товара", CatTransport}, {"Перевозка", CatTransport},
		{"Интернет и связь", CatSoftware}, {"Программное обеспечение", CatSoftware}, {"Обслуживание 1С", CatSoftware}, {"Услуги ОФД", CatSoftware},
		{"Информационные услуги", CatSoftware}, {"Связь", CatSoftware}, {"Kaspersky", CatSoftware}, {"Антивирус", CatSoftware}, {"Лицензия", CatSoftware},
		{"Бухучёт на аутсорсинге", CatProfessional}, {"Бухгалтерские услуги", CatProfessional}, {"Юридические услуги", CatProfessional},
		{"Услуги юриста", CatProfessional}, {"Консультации", CatProfessional}, {"Аудит", CatProfessional}, {"Нотариальные услуги", CatProfessional},
		{"Банковское обслуживание", CatBank}, {"Эквайринг", CatBank},
		{"Материалы", CatMaterials}, {"Хозяйственные товары", CatMaterials}, {"Инвентарь", CatMaterials}, {"Канцелярия", CatMaterials}, {"Упаковка", CatMaterials},
		{"Охрана объекта", CatOther}, {"Обучение", CatOther}, {"Вакансии", CatOther}, {"Монтаж", CatOther}, {"Специальной оценки условий труда", CatOther},
		{"Командировочные", CatOther}, {"Прочие расходы", CatOther}, {"Проценты по займу", CatOther}, {"Штрафы", CatOther}, {"Пени", CatOther},
	}
	for _, c := range cases {
		if got := CategoryByText(c.text); got != c.want {
			t.Errorf("%q: %q, ожидалось %q", c.text, got, c.want)
		}
	}
	for _, none := range []string{"", "   ", "Статья 1", "Закупка товара"} {
		if got := CategoryByText(none); got != "" {
			t.Errorf("%q: категория %q, ожидалось пусто", none, got)
		}
	}
}

// Порядок правил это часть решения: первое совпадение в списке выигрывает.
func TestCategoryByTextFirstRuleWins(t *testing.T) {
	cases := []struct{ text, want string }{
		{"Налог на заработную плату", CatSalary},
		{"Страховые взносы за аренду", CatTaxes},
		{"Аренда транспорта", CatRent},
		{"Реклама и доставка", CatAds},
	}
	for _, c := range cases {
		if got := CategoryByText(c.text); got != c.want {
			t.Errorf("%q: %q, ожидалось %q", c.text, got, c.want)
		}
	}
}

func TestIncomeCategoryAndGenericArticle(t *testing.T) {
	for in, want := range map[string]string{"Аренда": IncRent, "Розничная торговля": IncRetail, "РОЗНИЧНАЯ ТОРГОВЛЯ": IncRetail, "Оптовая торговля": IncOther, "": IncOther} {
		if got := IncomeCategory(in); got != want {
			t.Errorf("%q: %q, ожидалось %q", in, got, want)
		}
	}
	if !GenericArticles[NormName("«Розничная  торговля»")] || GenericArticles[NormName("Аренда")] {
		t.Error("общей статьёй должна быть только «Розничная торговля»")
	}
}

func TestNormNameSpec(t *testing.T) {
	cases := map[string]string{
		"ООО «Ёлка»":       "оооелка",
		"Ёж":               "еж",
		"а б в г\tд\nе":    "абвгде",
		`"Тест" 'кавычки'`: "тесткавычки",
		"“Лапки”":          "лапки",
		"":                 "",
	}
	for in, want := range cases {
		if got := NormName(in); got != want {
			t.Errorf("%q: %q, ожидалось %q", in, got, want)
		}
	}
}

func TestWindowStartDayIsIncludedAndEarlierFlowsAreNot(t *testing.T) {
	es := book(
		ent{date: "2022-12-31", dt: "51", kt: "90.01.1", kop: rub(7), sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-01-01", dt: "51", kt: "90.01.1", kop: rub(100), sk: [3]string{"Розничная торговля"}},
	)
	r := mustRun(t, es, testOpts)
	if got := sums(r)["доход Розничная торговля"]; got != rub(100) {
		t.Errorf("доход %d, ожидалось %d: день начала окна входит, предыдущий нет", got, rub(100))
	}
	for _, f := range r.Flows {
		if f.Date.Before(testOpts.WindowStart) || f.Amount == 0 {
			t.Errorf("лишний поток: %+v", f)
		}
	}
	if r.OpeningMoney != rub(7) {
		t.Errorf("входной остаток %d: деньги до окна входят в остаток", r.OpeningMoney)
	}
}

func TestTaxCreditIsCreditMinusDebit(t *testing.T) {
	es := book(
		ent{date: "2023-02-01", dt: "26", kt: "68.01", kop: rub(500)},
		ent{date: "2023-02-10", dt: "68.01", kt: "51", kop: rub(200)},
		ent{date: "2023-02-11", dt: "26", kt: "69.02", kop: rub(90)},
	)
	r := mustRun(t, es, testOpts)
	if r.TaxCredit["68.01"] != rub(300) || r.TaxCredit["69.02"] != rub(90) {
		t.Errorf("остаток по кредиту: %v", r.TaxCredit)
	}
}

func TestTargetCheckUnixSocketAndLoopbackAreLocal(t *testing.T) {
	for _, host := range []string{"/var/run/postgresql", "localhost", "127.0.0.1", "::1"} {
		dsn := "host=" + host + " user=u password=SYNTHETIC-pw dbname=assistant_pilot"
		if _, err := CheckTarget(dsn, false); err != nil {
			t.Errorf("хост %q локальный: %v", host, err)
		}
	}
	for _, host := range []string{"10.0.0.5", "db.example.test", "192.168.1.2"} {
		dsn := "host=" + host + " user=u password=SYNTHETIC-pw dbname=assistant_pilot"
		if _, err := CheckTarget(dsn, false); err == nil || !strings.Contains(err.Error(), "--allow-remote") {
			t.Errorf("хост %q не локальный: %v", host, err)
		}
	}
}

// База, которая молча теряет строки (здесь триггер), не должна давать «успешную» загрузку: счётчики после записи сверяются с набором.
func TestReplaceFailsWhenTheDatabaseDropsRows(t *testing.T) {
	db := schemaDB(t)
	if err := db.Exec(`CREATE FUNCTION drop_row() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RETURN NULL; END $$`).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Exec(`CREATE TRIGGER drop_incomes BEFORE INSERT ON incomes FOR EACH ROW EXECUTE FUNCTION drop_row()`).Error; err != nil {
		t.Fatal(err)
	}
	_, _, _, rows := newWorld(t)
	if len(rows.Incomes) == 0 {
		t.Fatal("в наборе нет доходов: тест ничего не проверяет")
	}
	_, _, err := Replace(db, rows, paid, nil)
	if err == nil || !strings.Contains(err.Error(), "счётчики не сходятся") {
		t.Errorf("потеря строк не замечена: %v", err)
	}
	var n int64
	db.Model(&models.Client{}).Where("name = ?", ClientName).Count(&n)
	if n != 0 {
		t.Errorf("после отказа клиент остался: %d", n)
	}
}

// Ошибка пересчёта сроков оплаты останавливает загрузку и откатывает её целиком.
func TestReplaceFailsWhenTheTermRecomputeFails(t *testing.T) {
	db := schemaDB(t)
	if err := db.Exec(`CREATE FUNCTION refuse() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'нельзя'; END $$`).Error; err != nil {
		t.Fatal(err)
	}
	if err := db.Exec(`CREATE TRIGGER refuse_payables BEFORE UPDATE ON payables FOR EACH ROW EXECUTE FUNCTION refuse()`).Error; err != nil {
		t.Fatal(err)
	}
	r := debtRun(t)
	al := NewAliases()
	al.Assign(r)
	rows := BuildRows(r, al)
	if len(rows.Payables) == 0 {
		t.Fatal("в наборе нет кредиторки: тест ничего не проверяет")
	}
	if _, _, err := Replace(db, rows, paid, nil); err == nil {
		t.Error("ошибка пересчёта сроков должна остановить загрузку")
	}
	var n int64
	db.Model(&models.Payable{}).Count(&n)
	if n != 0 {
		t.Errorf("после отказа в базе осталось %d строк кредиторки", n)
	}
}

// Движок не выпускает потоков и исключений с нулевой суммой: этим держится равенство «ноль не пишется» в flow и excl (защита там избыточна).
func TestEngineNeverEmitsZeroAmounts(t *testing.T) {
	for _, es := range [][]Entry{world(), debtWorld(), book(
		ent{date: "2023-02-01", dt: "51", kt: "90.01.1", kop: 0, sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-02-02", dt: "60.01", kt: "51", kop: 0, sd: [3]string{supA, "Д", "С"}},
		ent{date: "2023-02-03", dt: "91.02", kt: "51", kop: 0},
		ent{date: "2023-02-04", dt: "41.01", kt: "60.01", kop: rub(100), sk: [3]string{supA, "Д", "П"}},
		ent{date: "2023-02-05", dt: "60.01", kt: "51", kop: rub(100), sd: [3]string{supA, "Д", "С"}},
		ent{date: "2023-02-06", dt: "51", kt: "60.01", kop: rub(100), sk: [3]string{supA, "Д", "В"}},
	)} {
		o := testOpts
		o.Cutoff = Day(2023, 4, 30)
		r := mustRun(t, es, o)
		for _, f := range r.Flows {
			if f.Amount == 0 {
				t.Errorf("нулевой поток: %+v", f)
			}
		}
		for _, x := range r.Excluded {
			if x.Effect == 0 {
				t.Errorf("нулевое исключение: %+v", x)
			}
		}
	}
}

func clientKind(t *testing.T, db *gorm.DB) string {
	t.Helper()
	var c models.Client
	if err := db.Where("name = ?", ClientName).First(&c).Error; err != nil {
		t.Fatal(err)
	}
	return c.Kind
}

func TestReplaceMarksThePilotClientAndRefusesARealOne(t *testing.T) {
	db := schemaDB(t)
	_, _, _, rows := newWorld(t)
	if _, _, err := Replace(db, rows, paid, nil); err != nil {
		t.Fatal(err)
	}
	if got := clientKind(t, db); got != models.ClientKindPilot {
		t.Errorf("новый клиент пилота: вид %q", got)
	}
	// клиент, созданный прежней версией, получает вид «демо» по умолчанию: загрузка исправляет его на pilot
	if err := db.Model(&models.Client{}).Where("name = ?", ClientName).Update("kind", models.ClientKindDemo).Error; err != nil {
		t.Fatal(err)
	}
	if _, _, err := Replace(db, rows, paid, nil); err != nil {
		t.Fatal(err)
	}
	if got := clientKind(t, db); got != models.ClientKindPilot {
		t.Errorf("после повторной загрузки вид %q", got)
	}
	// настоящий клиент с этим именем не загружается и не меняется
	if err := db.Model(&models.Client{}).Where("name = ?", ClientName).Update("kind", models.ClientKindReal).Error; err != nil {
		t.Fatal(err)
	}
	var before int64
	db.Model(&models.Income{}).Count(&before)
	if _, _, err := Replace(db, rows, paid, nil); !errors.Is(err, ErrNotPilotClient) {
		t.Errorf("настоящий клиент: %v", err)
	}
	var after int64
	db.Model(&models.Income{}).Count(&after)
	if after != before || clientKind(t, db) != models.ClientKindReal {
		t.Errorf("загрузка пилота изменила настоящего клиента: строк %d→%d, вид %q", before, after, clientKind(t, db))
	}
}
