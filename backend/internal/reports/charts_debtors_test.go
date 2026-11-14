package reports

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"
	"testing"
	"time"
	"unicode/utf8"

	"assistant-backend/internal/demodata"
	"assistant-backend/internal/format"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"

	"gorm.io/gorm"
)

// Список должников одной корзины (`metric=receivables_debtors`): границы корзин, группировка по контрагенту, первые двадцать и
// остаток, порядок, сумма до копейки против графика «Кто должен», чистка имён, изоляция клиентов, тексты. Названия тестов
// начинаются с TestChart: группа мутантов `charts` отбирает тесты по этому префиксу.

var asOfDebtors = date(2026, time.September, 29)

type debtorsClient struct {
	db     *gorm.DB
	client models.Client
}

func newDebtorsClient(t *testing.T, name string) (*Service, *debtorsClient) {
	t.Helper()
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, name, "Тест")
	snapshot(t, db, c.ID, asOfDebtors, 1)
	return chartSvc(db), &debtorsClient{db: db, client: c}
}

func rowNames(items []DebtorRow) []string {
	names := make([]string, 0, len(items))
	for _, it := range items {
		names = append(names, it.Name)
	}
	return names
}

func sameStrings(a, b []string) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if a[i] != b[i] {
			return false
		}
	}
	return true
}

// ---- границы корзин и поля строки

func TestChartDebtorsBucketBoundaries(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: границы")
	// срок через 5 дней, сегодня, вчера, 30, 31, 60, 61 дней назад; имя говорит, откуда строка
	offsets := []struct {
		off    int
		name   string
		bucket string
		days   int
	}{
		{+5, "через 5", BucketCurrent, 0},
		{0, "сегодня", BucketCurrent, 0},
		{-1, "1 день", BucketOverdue1to30, 1},
		{-30, "30 дней", BucketOverdue1to30, 30},
		{-31, "31 день", BucketOverdue31to60, 31},
		{-60, "60 дней", BucketOverdue31to60, 60},
		{-61, "61 день", BucketOverdue60Plus, 61},
	}
	for i, o := range offsets {
		d := asOfDebtors.AddDate(0, 0, o.off)
		receivable(t, tc.db, tc.client.ID, o.name, int64(100+i), &d)
	}
	for _, bucket := range []string{BucketCurrent, BucketOverdue1to30, BucketOverdue31to60, BucketOverdue60Plus} {
		got, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, bucket)
		mustNoErr(t, err)
		var want []string
		for _, o := range offsets {
			if o.bucket == bucket {
				want = append(want, o.name)
			}
		}
		have := rowNames(got.Items)
		sort.Strings(have)
		sort.Strings(want)
		if !sameStrings(have, want) {
			t.Errorf("%s: должники %q, ожидались %q", bucket, have, want)
		}
		for _, it := range got.Items {
			for _, o := range offsets {
				if o.name != it.Name {
					continue
				}
				if it.DaysOverdue == nil || *it.DaysOverdue != o.days {
					t.Errorf("%s «%s»: просрочка %v, ожидалось %d", bucket, it.Name, it.DaysOverdue, o.days)
				}
				if want := asOfDebtors.AddDate(0, 0, o.off).Format("2006-01-02"); strPtr(it.DueDate) != want {
					t.Errorf("%s «%s»: срок %s, ожидался %s", bucket, it.Name, strPtr(it.DueDate), want)
				}
			}
		}
		if strPtr(got.AsOf) != "2026-09-29" || got.Bucket != bucket || got.Metric != ChartReceivablesDebtors {
			t.Errorf("%s: заголовок ответа %+v", bucket, got)
		}
	}
}

// ---- группировка по контрагенту

func TestChartDebtorsGroupByCounterparty(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: группировка")
	due := func(off int) *time.Time { d := asOfDebtors.AddDate(0, 0, off); return &d }
	// три долга одного контрагента в корзине 1–30: суммы складываются, срок самый ранний, просрочка наибольшая
	receivable(t, tc.db, tc.client.ID, "ООО Ромашка", 100, due(-5))
	receivable(t, tc.db, tc.client.ID, "ООО Ромашка", 200, due(-20))
	receivable(t, tc.db, tc.client.ID, "ООО Ромашка", 400, due(-12))
	// имя пишут по-разному (лишние пробелы, неразрывный пробел, перевод строки): это один контрагент
	receivable(t, tc.db, tc.client.ID, "  ООО   Ромашка ", 800, due(-3))
	receivable(t, tc.db, tc.client.ID, "ООО\u00a0Ромашка\n", 1600, due(-1))
	// тот же контрагент ещё и в другой корзине: там его сумма своя
	receivable(t, tc.db, tc.client.ID, "ООО Ромашка", 5000, due(-45))
	// другой контрагент
	receivable(t, tc.db, tc.client.ID, "ИП Иванов", 50, due(-2))

	got, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketOverdue1to30)
	mustNoErr(t, err)
	if len(got.Items) != 2 || got.DebtorsCount != 2 || got.DebtsCount != 6 {
		t.Fatalf("1–30: %+v, ожидалось 2 должника и 6 долгов", got)
	}
	r := got.Items[0]
	if r.Name != "ООО Ромашка" || r.AmountKopecks != 100+200+400+800+1600 {
		t.Errorf("первая строка: %+v", r)
	}
	if r.DaysOverdue == nil || *r.DaysOverdue != 20 || strPtr(r.DueDate) != asOfDebtors.AddDate(0, 0, -20).Format("2006-01-02") {
		t.Errorf("срок и просрочка: срок %s, дней %v; ожидались самый ранний срок (−20 дней) и 20", strPtr(r.DueDate), r.DaysOverdue)
	}
	if got.Items[1].Name != "ИП Иванов" || got.Items[1].AmountKopecks != 50 {
		t.Errorf("вторая строка: %+v", got.Items[1])
	}

	other, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketOverdue31to60)
	mustNoErr(t, err)
	if len(other.Items) != 1 || other.Items[0].AmountKopecks != 5000 || other.Items[0].Name != "ООО Ромашка" {
		t.Errorf("31–60: %+v, ожидалась одна строка на 5000 (долги других корзин не складываются)", other.Items)
	}
}

// ---- первые двадцать и остаток

func TestChartDebtorsTopTwentyAndMore(t *testing.T) {
	for _, n := range []int{19, 20, 21, 25} {
		t.Run(fmt.Sprintf("%d должников", n), func(t *testing.T) {
			svc, tc := newDebtorsClient(t, "Должники: топ")
			due := asOfDebtors.AddDate(0, 0, -10)
			var all []int64
			for i := 0; i < n; i++ {
				amount := int64(1000 + (i*11)%n) // все суммы разные (11 взаимно просто с n), порядок вставки не совпадает с порядком по сумме
				all = append(all, amount)
				receivable(t, tc.db, tc.client.ID, fmt.Sprintf("Должник %02d", i), amount, &due)
			}
			got, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketOverdue1to30)
			mustNoErr(t, err)
			sort.Slice(all, func(i, j int) bool { return all[i] > all[j] })

			wantRows := min(n, DebtorsTop)
			if len(got.Items) != wantRows || got.DebtorsCount != n {
				t.Fatalf("строк %d, должников %d; ожидалось %d и %d", len(got.Items), got.DebtorsCount, wantRows, n)
			}
			var sum int64
			for i, it := range got.Items {
				if it.AmountKopecks != all[i] {
					t.Errorf("строка %d: %d, ожидалось %d (самые крупные сверху)", i, it.AmountKopecks, all[i])
				}
				sum += it.AmountKopecks
			}
			if n <= DebtorsTop {
				if got.More != nil {
					t.Errorf("должников %d, остатка быть не должно: %+v", n, got.More)
				}
			} else {
				var rest int64
				for _, a := range all[DebtorsTop:] {
					rest += a
				}
				if got.More == nil || got.More.Count != n-DebtorsTop || got.More.AmountKopecks != rest {
					t.Errorf("остаток %+v, ожидалось %d должников на %d", got.More, n-DebtorsTop, rest)
				}
				sum += got.More.AmountKopecks
			}
			if sum != got.TotalKopecks {
				t.Errorf("строки и остаток дают %d, итог корзины %d", sum, got.TotalKopecks)
			}
		})
	}
}

func TestChartDebtorsTopIsTwenty(t *testing.T) {
	if DebtorsTop != 20 || DebtorNameMaxRunes != 80 {
		t.Fatalf("пределы списка: %d строк и %d знаков в имени, ТЗ требует 20 и 80", DebtorsTop, DebtorNameMaxRunes)
	}
}

// ---- порядок

func TestChartDebtorsOrder(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: порядок")
	due := func(off int) *time.Time { d := asOfDebtors.AddDate(0, 0, off); return &d }
	// суммы равны у трёх: решает просрочка (больше сверху), при равной просрочке — имя по алфавиту
	receivable(t, tc.db, tc.client.ID, "Б равный, 10 дней", 500, due(-10))
	receivable(t, tc.db, tc.client.ID, "Я равный, 20 дней", 500, due(-20))
	receivable(t, tc.db, tc.client.ID, "А равный, 10 дней", 500, due(-10))
	receivable(t, tc.db, tc.client.ID, "Самый крупный", 900, due(-2))
	receivable(t, tc.db, tc.client.ID, "Нулевой", 0, due(-3))
	receivable(t, tc.db, tc.client.ID, "Возврат", -300, due(-4))
	got, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketOverdue1to30)
	mustNoErr(t, err)
	want := []string{"Самый крупный", "Я равный, 20 дней", "А равный, 10 дней", "Б равный, 10 дней", "Нулевой", "Возврат"}
	if have := rowNames(got.Items); !sameStrings(have, want) {
		t.Errorf("порядок %q, ожидался %q", have, want)
	}
	// нулевые и отрицательные не пропадают: иначе сумма строк разойдётся с суммой корзины
	var sum int64
	for _, it := range got.Items {
		sum += it.AmountKopecks
	}
	if sum != got.TotalKopecks || got.TotalKopecks != 500*3+900-300 {
		t.Errorf("сумма строк %d, итог %d, ожидалось %d", sum, got.TotalKopecks, 500*3+900-300)
	}
}

// ---- сумма корзины до копейки против графика «Кто должен»

func assertDebtorsMatchAging(t *testing.T, get func(bucket string) (DebtorsChart, error), aging AgingChart) {
	t.Helper()
	for _, b := range aging.Buckets {
		got, err := get(b.Key)
		mustNoErr(t, err)
		var sum int64
		for _, it := range got.Items {
			sum += it.AmountKopecks
		}
		if got.More != nil {
			sum += got.More.AmountKopecks
		}
		if got.TotalKopecks != b.AmountKopecks || sum != b.AmountKopecks || got.DebtsCount != b.Count {
			t.Errorf("%s: итог %d, строки и остаток %d, долгов %d; в графике %d и %d долгов", b.Key, got.TotalKopecks, sum, got.DebtsCount, b.AmountKopecks, b.Count)
		}
		if got.More != nil && got.More.Count != got.DebtorsCount-len(got.Items) {
			t.Errorf("%s: в остатке %d должников, ожидалось %d", b.Key, got.More.Count, got.DebtorsCount-len(got.Items))
		}
	}
}

func TestChartDebtorsSumsEqualAgingBucketsOnDemo(t *testing.T) {
	db, id, _ := seedDemo(t)
	svc := chartSvc(db)
	aging, err := svc.ChartReceivablesAgingSeries(bg, id)
	mustNoErr(t, err)
	assertDebtorsMatchAging(t, func(b string) (DebtorsChart, error) { return svc.ChartReceivablesDebtorsSeries(bg, id, b) }, aging)
}

func TestChartDebtorsSumsEqualAgingBucketsOnSyntheticData(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: сверка с графиком")
	for i := 0; i < 47; i++ {
		d := asOfDebtors.AddDate(0, 0, -(i * 3))
		name := fmt.Sprintf("Контрагент %d", i%31) // часть имён повторяется
		receivable(t, tc.db, tc.client.ID, name, int64(777+i*131)*int64(1-2*(i%9/8)), &d)
	}
	receivable(t, tc.db, tc.client.ID, "Без срока 1", 12345, nil)
	receivable(t, tc.db, tc.client.ID, "Без срока 2", 999, nil)
	aging, err := svc.ChartReceivablesAgingSeries(bg, tc.client.ID)
	mustNoErr(t, err)
	assertDebtorsMatchAging(t, func(b string) (DebtorsChart, error) {
		return svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, b)
	}, aging)
}

// ---- корзины «срок не указан» и «возраст не определён»

func TestChartDebtorsNoDueDateAndUnknownBuckets(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: без срока")
	receivable(t, tc.db, tc.client.ID, "Без срока", 700, nil)
	got, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketNoDueDate)
	mustNoErr(t, err)
	if len(got.Items) != 1 || got.Items[0].DueDate != nil || got.Items[0].DaysOverdue != nil || got.Items[0].AmountKopecks != 700 {
		t.Errorf("без срока: %+v, срок и просрочка должны быть null", got.Items)
	}

	// снимков остатка нет вовсе: as_of неизвестен, долги со сроком лежат в «unknown», просрочка null, а не 0
	c := testutil.CreateClient(t, tc.db, "Должники: без снимков", "Тест")
	d := date(2026, time.September, 1)
	receivable(t, tc.db, c.ID, "Со сроком", 100, &d)
	unk, err := svc.ChartReceivablesDebtorsSeries(bg, c.ID, BucketUnknown)
	mustNoErr(t, err)
	if unk.AsOf != nil || len(unk.Items) != 1 || unk.Items[0].DaysOverdue != nil || strPtr(unk.Items[0].DueDate) != "2026-09-01" {
		t.Errorf("unknown: %+v", unk)
	}
	cur, err := svc.ChartReceivablesDebtorsSeries(bg, c.ID, BucketCurrent)
	mustNoErr(t, err)
	if len(cur.Items) != 0 || cur.TotalKopecks != 0 {
		t.Errorf("current без as_of: %+v", cur)
	}
}

// ---- пустая корзина и разбор параметра

func TestChartDebtorsEmptyBucket(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: пусто")
	got, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketOverdue60Plus)
	mustNoErr(t, err)
	if got.TotalKopecks != 0 || got.DebtsCount != 0 || got.DebtorsCount != 0 || got.More != nil || got.Items == nil || len(got.Items) != 0 {
		t.Errorf("пустая корзина: %+v", got)
	}
	raw, _ := json.Marshal(got)
	var m map[string]any
	_ = json.Unmarshal(raw, &m)
	if items, ok := m["items"].([]any); !ok || len(items) != 0 {
		t.Errorf("items в JSON: %s, ожидался []", raw)
	}
	if v, ok := m["more"]; !ok || v != nil {
		t.Errorf("more в JSON: %s, ожидался null", raw)
	}
	if got.SummaryText != "Просрочка больше 60 дней: долгов нет." || got.SpeechText != "Кто должен. Просрочка больше 60 дней: долгов нет." {
		t.Errorf("тексты пустой корзины: %q / %q", got.SummaryText, got.SpeechText)
	}
}

func TestChartDebtorsInvalidBucket(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: корзина")
	for _, b := range []string{"", "CURRENT", " current", "overdue", "overdue_1_30 ", "nonsense"} {
		if _, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, b); err != ErrInvalidBucket {
			t.Errorf("корзина %q: ошибка %v, ожидалась ErrInvalidBucket", b, err)
		}
	}
	for _, k := range agingBucketOrder {
		if !ValidAgingBucket(k) {
			t.Errorf("корзина %q признана неверной", k)
		}
		if _, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, k); err != nil {
			t.Errorf("корзина %q: %v", k, err)
		}
	}
	if !ValidChartMetric(ChartReceivablesDebtors) || ChartReceivablesDebtors != "receivables_debtors" {
		t.Errorf("метрика списка должников не в списке допустимых")
	}
}

// ---- изоляция клиентов

func TestChartDebtorsClientIsolation(t *testing.T) {
	db := testutil.NewDB(t)
	a := testutil.CreateClient(t, db, "Должники: А", "Тест")
	b := testutil.CreateClient(t, db, "Должники: Б", "Тест")
	snapshot(t, db, a.ID, asOfDebtors, 1)
	snapshot(t, db, b.ID, asOfDebtors, 1)
	d := asOfDebtors.AddDate(0, 0, -10)
	receivable(t, db, a.ID, "Свой должник", 111, &d)
	receivable(t, db, b.ID, "Чужой должник", 222, &d)
	receivable(t, db, b.ID, "Свой должник", 333, &d)

	svc := chartSvc(db)
	gotA, err := svc.ChartReceivablesDebtorsSeries(bg, a.ID, BucketOverdue1to30)
	mustNoErr(t, err)
	if len(gotA.Items) != 1 || gotA.Items[0].Name != "Свой должник" || gotA.Items[0].AmountKopecks != 111 || gotA.TotalKopecks != 111 {
		t.Errorf("клиент А видит %+v", gotA)
	}
	gotB, err := svc.ChartReceivablesDebtorsSeries(bg, b.ID, BucketOverdue1to30)
	mustNoErr(t, err)
	if gotB.TotalKopecks != 555 || len(gotB.Items) != 2 {
		t.Errorf("клиент Б видит %+v", gotB)
	}
	for _, txt := range []string{gotA.SummaryText, gotA.SpeechText} {
		if strings.Contains(txt, "Чужой") {
			t.Errorf("в тексте клиента А имя чужого должника: %q", txt)
		}
	}
}

// ---- чистка имён

func TestChartDebtorsCleanName(t *testing.T) {
	long := strings.Repeat("Строительная ", 10) // 130 знаков
	cases := []struct{ name, in, want string }{
		{"обычное имя", "ООО Ромашка", "ООО Ромашка"},
		{"края и двойные пробелы", "  ООО   Ромашка  ", "ООО Ромашка"},
		{"табуляция и перевод строки", "ООО\tРомашка\r\nПлюс", "ООО Ромашка Плюс"},
		{"неразрывный и тонкий пробелы", "ООО\u00a0Ромашка\u2009Плюс", "ООО Ромашка Плюс"},
		{"разделитель строк", "ООО\u2028Ромашка", "ООО Ромашка"},
		{"управляющие знаки", "ООО\x00Ром\x07ашка\x1b", "ОООРомашка"},
		{"нулевой ширины", "ООО\u200bРом\u200cашка\ufeff", "ОООРомашка"},
		{"направление письма", "\u202eООО Ромашка\u202c", "ООО Ромашка"},
		{"управляющий между пробелами", "ООО \x00 Ромашка", "ООО Ромашка"},
		{"невалидный UTF-8", "ab\xffc", "abc"},
		{"только пробелы", "   \t ", "Без названия"},
		{"только невидимое", "\u200b\x00\u202e", "Без названия"},
		{"пустое", "", "Без названия"},
		{"пунктуация и цифры сохраняются", `ИП «Иванов И. И.» №5, д. 3/1 — "Альфа"`, `ИП «Иванов И. И.» №5, д. 3/1 — "Альфа"`},
		{"длинное не обрезается при чистке", long, strings.TrimSpace(long)},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			if got := cleanCounterpartyName(c.in); got != c.want {
				t.Errorf("cleanCounterpartyName(%q) = %q, ожидалось %q", c.in, got, c.want)
			}
		})
	}
}

func TestChartDebtorsTruncateRunes(t *testing.T) {
	name := strings.Repeat("Я", 79) + " Б" + strings.Repeat("в", 20) // граница на пробеле: 79 знаков, пробел, дальше
	cases := []struct {
		in   string
		max  int
		want string
	}{
		{strings.Repeat("Я", 80), 80, strings.Repeat("Я", 80)},
		{strings.Repeat("Я", 81), 80, strings.Repeat("Я", 80)},
		{strings.Repeat("Я", 79), 80, strings.Repeat("Я", 79)},
		{name, 80, strings.Repeat("Я", 79)}, // обрезка по 80-му знаку оставила бы пробел на краю: он убирается
		{"абвгд", 3, "абв"},
		{"", 80, ""},
	}
	for _, c := range cases {
		if got := truncateRunes(c.in, c.max); got != c.want {
			t.Errorf("truncateRunes(%d знаков, %d) = %q, ожидалось %q", utf8.RuneCountInString(c.in), c.max, got, c.want)
		}
	}
}

func TestChartDebtorsNamesTrimmedTo80RunesInAnswer(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: длинные имена")
	d := asOfDebtors.AddDate(0, 0, -10)
	first := strings.Repeat("Ж", 100) + "1" // 101 знак кириллицы (202 байта), различаются только хвостом после 80-го знака
	second := strings.Repeat("Ж", 100) + "2"
	receivable(t, tc.db, tc.client.ID, first, 300, &d)
	receivable(t, tc.db, tc.client.ID, second, 200, &d)
	got, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketOverdue1to30)
	mustNoErr(t, err)
	// два разных контрагента не склеиваются из-за общего начала, хотя показаны одинаково
	if len(got.Items) != 2 || got.DebtorsCount != 2 {
		t.Fatalf("строки %+v, ожидалось две (по полному имени)", got.Items)
	}
	for _, it := range got.Items {
		if n := utf8.RuneCountInString(it.Name); n != DebtorNameMaxRunes {
			t.Errorf("имя %d знаков, ожидалось %d", n, DebtorNameMaxRunes)
		}
		if !utf8.ValidString(it.Name) {
			t.Errorf("имя разрезано посреди знака: %q", it.Name)
		}
	}
	if got.Items[0].AmountKopecks != 300 || got.Items[1].AmountKopecks != 200 {
		t.Errorf("суммы %d и %d", got.Items[0].AmountKopecks, got.Items[1].AmountKopecks)
	}
}

func TestChartDebtorsNamesAreCleanedInAnswerAndGrouped(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: чистка")
	d := asOfDebtors.AddDate(0, 0, -10)
	receivable(t, tc.db, tc.client.ID, "ООО\u200b  Ромашка\x07", 10, &d)
	receivable(t, tc.db, tc.client.ID, "ООО Ромашка", 20, &d)
	receivable(t, tc.db, tc.client.ID, " \u200b ", 30, &d)
	got, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketOverdue1to30)
	mustNoErr(t, err)
	want := []string{"Без названия", "ООО Ромашка"}
	if have := rowNames(got.Items); !sameStrings(have, want) || got.Items[1].AmountKopecks != 30 {
		t.Errorf("строки %+v, ожидались %q (ООО Ромашка = 10 + 20)", got.Items, want)
	}
	for _, txt := range []string{got.SummaryText, got.SpeechText} {
		if strings.ContainsAny(txt, "\u200b\x07") {
			t.Errorf("в тексте остались невидимые знаки: %q", txt)
		}
	}
}

// ---- тексты

func TestChartDebtorsTexts(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: тексты")
	due := func(off int) *time.Time { d := asOfDebtors.AddDate(0, 0, off); return &d }
	receivable(t, tc.db, tc.client.ID, "Альфа", rk(500_000), due(-12))
	receivable(t, tc.db, tc.client.ID, "Бета", rk(300_000), due(-1))
	got, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketOverdue1to30)
	mustNoErr(t, err)
	wantSummary := "Просрочка до 30 дней: " + format.Rubles(rk(800_000)) + ", 2" + nb + "должника. Больше всех должен «Альфа»: " + format.Rubles(rk(500_000)) + "."
	if got.SummaryText != wantSummary {
		t.Errorf("строка:\n%q\nожидалось\n%q", got.SummaryText, wantSummary)
	}
	wantSpeech := "Кто должен. Просрочка до 30 дней: " + format.Rubles(rk(800_000)) + ", 2" + nb + "должника. " +
		"«Альфа» — " + format.Rubles(rk(500_000)) + ", срок 17" + nb + "сентября 2026" + nb + "года, просрочено 12" + nb + "дней; " +
		"«Бета» — " + format.Rubles(rk(300_000)) + ", срок 28" + nb + "сентября 2026" + nb + "года, просрочено 1" + nb + "день."
	// неразрывный пробел между числом и словом: «2 должника», «12 дней»; даты через LongDateBreakable
	if got.SpeechText != wantSpeech {
		t.Errorf("озвучка:\n%q\nожидалось\n%q", got.SpeechText, wantSpeech)
	}
	for _, name := range []string{got.SummaryText, got.SpeechText} {
		if n, word := longestRun(name); n > format.MaxNoBreakRun {
			t.Errorf("неразрывная цепочка %d знаков: %q", n, word)
		}
	}
}

func TestChartDebtorsTextsMoreAndNoDueDate(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: тексты 2")
	for i := 0; i < DebtorsTop+3; i++ {
		receivable(t, tc.db, tc.client.ID, fmt.Sprintf("Д%02d", i), int64(1000-i)*100, nil)
	}
	got, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketNoDueDate)
	mustNoErr(t, err)
	if got.More == nil || got.More.Count != 3 {
		t.Fatalf("остаток %+v", got.More)
	}
	tail := " Ещё 3" + nb + "должника на " + format.Rubles(got.More.AmountKopecks) + "."
	if !strings.HasSuffix(got.SpeechText, tail) {
		t.Errorf("озвучка не кончается остатком %q: %q", tail, got.SpeechText)
	}
	if !strings.Contains(got.SpeechText, "«Д00» — "+format.Rubles(100_000)+", срок оплаты не указан;") {
		t.Errorf("первая строка без срока: %q", got.SpeechText)
	}
	if strings.Contains(got.SpeechText, "просрочено") {
		t.Errorf("у корзины без срока нет просрочки: %q", got.SpeechText)
	}
	if !strings.HasPrefix(got.SummaryText, "Срок оплаты не указан: ") {
		t.Errorf("строка: %q", got.SummaryText)
	}
}

// Падежи числа должников: 1, 2, 5, 11, 21.
func TestChartDebtorsCountForms(t *testing.T) {
	for n, want := range map[int]string{1: "1" + nb + "должник", 2: "2" + nb + "должника", 5: "5" + nb + "должников", 11: "11" + nb + "должников", 21: "21" + nb + "должник"} {
		if got := debtorsCount(n); got != want {
			t.Errorf("debtorsCount(%d) = %q, ожидалось %q", n, got, want)
		}
	}
}

// ---- демо-данные против датасета, прямым циклом

func TestChartDebtorsDemoAgainstDataset(t *testing.T) {
	db, id, ds := seedDemo(t)
	svc := chartSvc(db)
	type agg struct {
		sum  int64
		days int
	}
	for _, bucket := range agingBucketOrder {
		want := map[string]*agg{}
		var total int64
		for _, r := range ds.Receivables {
			key := BucketNoDueDate
			days := -1
			if r.DueDate != nil {
				days = max(int(demodata.AnchorToday.Sub(*r.DueDate).Hours()/24), 0)
				switch {
				case days <= 0:
					key = BucketCurrent
				case days <= 30:
					key = BucketOverdue1to30
				case days <= 60:
					key = BucketOverdue31to60
				default:
					key = BucketOverdue60Plus
				}
			}
			if key != bucket {
				continue
			}
			total += r.AmountKopecks
			a := want[r.CounterpartyName]
			if a == nil {
				a = &agg{days: -1}
				want[r.CounterpartyName] = a
			}
			a.sum += r.AmountKopecks
			a.days = max(a.days, days)
		}
		got, err := svc.ChartReceivablesDebtorsSeries(bg, id, bucket)
		mustNoErr(t, err)
		if got.TotalKopecks != total || got.DebtorsCount != len(want) {
			t.Errorf("%s: итог %d и %d должников, эталон %d и %d", bucket, got.TotalKopecks, got.DebtorsCount, total, len(want))
		}
		if len(got.Items)+boolToInt(got.More != nil) == 0 && len(want) > 0 {
			t.Errorf("%s: строк нет, а должники есть", bucket)
		}
		prev := int64(1) << 62
		for _, it := range got.Items {
			w := want[it.Name]
			if w == nil || w.sum != it.AmountKopecks {
				t.Errorf("%s «%s»: %d, эталон %+v", bucket, it.Name, it.AmountKopecks, w)
				continue
			}
			if w.days >= 0 && (it.DaysOverdue == nil || *it.DaysOverdue != w.days) {
				t.Errorf("%s «%s»: просрочка %v, эталон %d", bucket, it.Name, it.DaysOverdue, w.days)
			}
			if it.AmountKopecks > prev {
				t.Errorf("%s: суммы не по убыванию", bucket)
			}
			prev = it.AmountKopecks
		}
	}
}

func boolToInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

// Не просрочено: у строки срок, просрочки в тексте нет; корзина с долгами, сумма которых нулевая, не «пуста».
func TestChartDebtorsTextsCurrentBucketAndZeroNet(t *testing.T) {
	svc, tc := newDebtorsClient(t, "Должники: тексты 3")
	due := func(off int) *time.Time { d := asOfDebtors.AddDate(0, 0, off); return &d }
	receivable(t, tc.db, tc.client.ID, "Будущий", rk(40_000), due(+6))
	receivable(t, tc.db, tc.client.ID, "Сегодняшний", rk(10_000), due(0))
	got, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketCurrent)
	mustNoErr(t, err)
	want := "Кто должен. Не просрочено: " + format.Rubles(rk(50_000)) + ", 2" + nb + "должника. " +
		"«Будущий» — " + format.Rubles(rk(40_000)) + ", срок 5" + nb + "октября 2026" + nb + "года; " +
		"«Сегодняшний» — " + format.Rubles(rk(10_000)) + ", срок 29" + nb + "сентября 2026" + nb + "года."
	if got.SpeechText != want {
		t.Errorf("озвучка:\n%q\nожидалось\n%q", got.SpeechText, want)
	}
	if strings.Contains(got.SpeechText, ", просрочено") {
		t.Errorf("у непросроченных в тексте просрочка: %q", got.SpeechText)
	}

	// долг и возврат одного контрагента дают в сумме ноль: корзина не пуста, должник в ней есть
	receivable(t, tc.db, tc.client.ID, "Ноль", rk(7_000), due(-3))
	receivable(t, tc.db, tc.client.ID, "Ноль", rk(-7_000), due(-2))
	zero, err := svc.ChartReceivablesDebtorsSeries(bg, tc.client.ID, BucketOverdue1to30)
	mustNoErr(t, err)
	if zero.TotalKopecks != 0 || zero.DebtsCount != 2 || len(zero.Items) != 1 {
		t.Fatalf("нулевая корзина: %+v", zero)
	}
	if strings.Contains(zero.SummaryText, "долгов нет") || !strings.HasPrefix(zero.SummaryText, "Просрочка до 30 дней: "+format.Rubles(0)+", 1"+nb+"должник.") {
		t.Errorf("строка нулевой корзины: %q", zero.SummaryText)
	}
}
