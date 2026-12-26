package storesales

import (
	"encoding/json"
	"errors"
	"strings"
	"testing"
	"time"
)

const testKey = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"

// shiftBody — три смены двух дней: 1 июля одна смена и 2 июля две (вторая через полночь и без закрытия).
const (
	shiftMeta = `{"card_kopecks":30000,"cash_kopecks":100000,"days":2,"first_day":"2026-07-01","kind":"shifts","last_day":"2026-07-02","receipts":10,` +
		`"register_key":"` + testKey + `","shifts":3,"total_kopecks":130000,"totals_verified":true,"type":"meta","version":1}` + "\n"
	shiftBody = `{"card_kopecks":10000,"cash_kopecks":50000,"closed":"2026-07-01T21:00:00","opened":"2026-07-01T09:00:00","receipts":4,"total_kopecks":60000,"type":"shift"}` + "\n" +
		`{"card_kopecks":15000,"cash_kopecks":30000,"closed":"2026-07-03T01:00:00","opened":"2026-07-02T09:00:00","receipts":3,"total_kopecks":45000,"type":"shift"}` + "\n" +
		`{"card_kopecks":5000,"cash_kopecks":20000,"closed":null,"opened":"2026-07-02T14:30:00","receipts":3,"total_kopecks":25000,"type":"shift"}` + "\n"
)

func readShiftStr(t *testing.T, s string) *ShiftFile {
	t.Helper()
	f, err := ReadShifts(strings.NewReader(s))
	if err != nil {
		t.Fatalf("ReadShifts: %v", err)
	}
	return f
}

func TestReadShiftsAndDayTotals(t *testing.T) {
	f := readShiftStr(t, shiftMeta+shiftBody)
	if f.RegisterKey != testKey || len(f.Shifts) != 3 || !f.TotalsVerified || !f.FirstDay.Equal(day("2026-07-01")) || !f.LastDay.Equal(day("2026-07-02")) {
		t.Fatalf("файл: %+v", f)
	}
	if f.Shifts[1].Closed == nil || f.Shifts[2].Closed != nil {
		t.Errorf("закрытие смен: %+v", f.Shifts)
	}
	got := f.DayTotals()
	want := []ShiftDay{
		{Day: day("2026-07-01"), CashKopecks: 50000, CardKopecks: 10000, TotalKopecks: 60000, Receipts: 4, Shifts: 1},
		{Day: day("2026-07-02"), CashKopecks: 50000, CardKopecks: 20000, TotalKopecks: 70000, Receipts: 6, Shifts: 2},
	}
	if len(got) != len(want) {
		t.Fatalf("дней %d, ожидалось %d", len(got), len(want))
	}
	for i := range want {
		if got[i] != want[i] {
			t.Errorf("день %d: %+v, ожидалось %+v", i, got[i], want[i])
		}
	}
}

func TestShiftOfAMidnightCrossingIsOnTheDayOfOpening(t *testing.T) {
	f := readShiftStr(t, shiftMeta+shiftBody)
	for _, d := range f.DayTotals() {
		if d.Day.Equal(day("2026-07-03")) {
			t.Error("смена через полночь попала на день закрытия")
		}
	}
}

// sl — строка смены для сборки файла; шапка считается из строк, поэтому в каждом случае ломается ровно одна проверка.
type sl struct {
	opened, closed              string
	receipts, cash, card, total int64
}

func good() []sl {
	return []sl{
		{"2026-07-01T09:00:00", "2026-07-01T21:00:00", 4, 50000, 10000, 60000},
		{"2026-07-02T09:00:00", "2026-07-03T01:00:00", 3, 30000, 15000, 45000},
		{"2026-07-02T14:30:00", "", 3, 20000, 5000, 25000},
	}
}

// render собирает файл: шапка из строк (суммы, дни, период), mod правит шапку до сериализации.
func render(lines []sl, mod func(*shiftMetaJSON)) string {
	m := shiftMetaJSON{Type: "meta", Version: 1, Kind: "shifts", RegisterKey: testKey, Shifts: len(lines), TotalsVerified: true}
	days := map[string]bool{}
	for i, l := range lines {
		d := l.opened[:10]
		days[d] = true
		if i == 0 || d < m.FirstDay {
			m.FirstDay = d
		}
		if i == 0 || d > m.LastDay {
			m.LastDay = d
		}
		m.Receipts += l.receipts
		m.CashKopecks += l.cash
		m.CardKopecks += l.card
		m.TotalKopecks += l.total
	}
	m.Days = len(days)
	if mod != nil {
		mod(&m)
	}
	var b strings.Builder
	enc := func(v any) {
		raw, err := json.Marshal(v)
		if err != nil {
			panic(err)
		}
		b.Write(raw)
		b.WriteString("\n")
	}
	enc(m)
	for _, l := range lines {
		j := shiftLineJSON{Type: "shift", Opened: l.opened, Receipts: l.receipts, CashKopecks: l.cash, CardKopecks: l.card, TotalKopecks: l.total}
		if l.closed != "" {
			c := l.closed
			j.Closed = &c
		}
		enc(j)
	}
	return b.String()
}

func with(lines []sl, i int, f func(*sl)) []sl {
	out := append([]sl(nil), lines...)
	f(&out[i])
	return out
}

func TestReadShiftsAcceptsTheGoodFile(t *testing.T) {
	f := readShiftStr(t, render(good(), nil))
	if len(f.Shifts) != 3 || f.RegisterKey != testKey {
		t.Fatalf("файл: %+v", f)
	}
}

func TestReadShiftsRefusals(t *testing.T) {
	g := good()
	cases := []struct {
		name, in, want string
	}{
		{"пустой файл", "", "файл пуст"},
		{"версия 2", render(g, func(m *shiftMetaJSON) { m.Version = 2 }), "версия формата"},
		{"версия 0", render(g, func(m *shiftMetaJSON) { m.Version = 0 }), "версия формата"},
		{"другой вид", render(g, func(m *shiftMetaJSON) { m.Kind = "sales" }), "вид файла"},
		{"ключ короче", render(g, func(m *shiftMetaJSON) { m.RegisterKey = testKey[:63] }), "ключ кассы"},
		{"ключ длиннее", render(g, func(m *shiftMetaJSON) { m.RegisterKey = testKey + "0" }), "ключ кассы"},
		{"ключ в верхнем регистре", render(g, func(m *shiftMetaJSON) { m.RegisterKey = strings.ToUpper(testKey) }), "ключ кассы"},
		{"ключ не шестнадцатеричный", render(g, func(m *shiftMetaJSON) { m.RegisterKey = strings.Repeat("g", 64) }), "ключ кассы"},
		{"ключ из букв ниже g", render(g, func(m *shiftMetaJSON) { m.RegisterKey = strings.Repeat("z", 64) }), "ключ кассы"},
		{"тип шапки", strings.Replace(render(g, nil), `"type":"meta"`, `"type":"head"`, 1), "шапка"},
		{"лишнее поле шапки", strings.Replace(render(g, nil), `"type":"meta"`, `"type":"meta","name":"x"`, 1), "шапка"},
		{"период шапки не дата", render(g, func(m *shiftMetaJSON) { m.FirstDay = "2026-02-30" }), "дата дня"},
		{"период наоборот при тех же днях", render(g, func(m *shiftMetaJSON) { m.FirstDay, m.LastDay = m.LastDay, m.FirstDay }), "период"},
		{"смен в шапке больше", render(g, func(m *shiftMetaJSON) { m.Shifts = 4 }), "смен меньше"},
		{"смен в шапке меньше", render(g, func(m *shiftMetaJSON) { m.Shifts = 2 }), "смен больше"},
		{"смен в шапке на одну меньше при одной строке", render(g[:1], func(m *shiftMetaJSON) { m.Shifts = 0 }), "счётчики шапки"},
		{"нет смен и нет дней", render(nil, func(m *shiftMetaJSON) { m.FirstDay, m.LastDay = "2026-07-01", "2026-07-01" }), "счётчики шапки"},
		{"нет дней в шапке", render(g, func(m *shiftMetaJSON) { m.Days = 0 }), "счётчики шапки"},
		{"смен в шапке больше предела", render(g, func(m *shiftMetaJSON) { m.Shifts = MaxShifts + 1 }), "счётчики шапки"},
		{"дней в шапке больше", render(g, func(m *shiftMetaJSON) { m.Days = 3 }), "число дней"},
		{"дней в шапке меньше", render(g, func(m *shiftMetaJSON) { m.Days = 1 }), "число дней"},
		{"первый день шапки раньше смен", render(g, func(m *shiftMetaJSON) { m.FirstDay = "2026-06-30" }), "период шапки"},
		{"первый день шапки позже первой смены", render(g, func(m *shiftMetaJSON) { m.FirstDay = "2026-07-02" }), "период шапки"},
		{"последний день шапки позже смен", render(g, func(m *shiftMetaJSON) { m.LastDay = "2026-07-03" }), "период шапки"},
		{"последний день шапки раньше смен", render(g, func(m *shiftMetaJSON) { m.LastDay = "2026-07-01" }), "период шапки"},
		{"наличные шапки", render(g, func(m *shiftMetaJSON) { m.CashKopecks++ }), "суммы шапки"},
		{"безналичные шапки", render(g, func(m *shiftMetaJSON) { m.CardKopecks-- }), "суммы шапки"},
		{"итого шапки", render(g, func(m *shiftMetaJSON) { m.TotalKopecks++ }), "суммы шапки"},
		{"чеки шапки", render(g, func(m *shiftMetaJSON) { m.Receipts++ }), "суммы шапки"},
		{"наличные плюс безналичные не равны итогу на копейку больше", render(with(g, 0, func(l *sl) { l.total++ }), nil), "наличные и безналичные"},
		{"наличные плюс безналичные не равны итогу на копейку меньше", render(with(g, 0, func(l *sl) { l.total-- }), nil), "наличные и безналичные"},
		{"закрытие раньше открытия на секунду", render(with(g, 0, func(l *sl) { l.closed = "2026-07-01T08:59:59" }), nil), "закрытие раньше открытия"},
		{"отрицательное число чеков", render(with(g, 0, func(l *sl) { l.receipts = -1 }), func(m *shiftMetaJSON) {}), "число чеков"},
		{"смены не по порядку", render([]sl{g[1], g[0], g[2]}, nil), "не по порядку"},
		{"смены не по порядку на секунду", render([]sl{{"2026-07-01T09:00:01", "", 1, 1, 0, 1}, {"2026-07-01T09:00:00", "", 1, 1, 0, 1}}, nil), "не по порядку"},
		{"момент открытия без секунд", render(with(g, 0, func(l *sl) { l.opened = "2026-07-01T09:00" }), nil), "момент открытия"},
		{"момент открытия с пробелом вместо T", render(with(g, 0, func(l *sl) { l.opened = "2026-07-01 09:00:00" }), nil), "момент открытия"},
		{"момент открытия с одной цифрой часа", render(with(g, 0, func(l *sl) { l.opened = "2026-07-01T9:00:00" }), nil), "момент открытия"},
		{"момент открытия с долями секунды", render(with(g, 0, func(l *sl) { l.opened = "2026-07-01T09:00:00.5" }), nil), "момент открытия"},
		{"несуществующая дата открытия", render(with(g, 0, func(l *sl) { l.opened = "2026-02-30T09:00:00" }), func(m *shiftMetaJSON) { m.FirstDay, m.LastDay = "2026-07-01", "2026-07-02" }), "момент открытия"},
		{"момент закрытия с одной цифрой часа", render(with(g, 0, func(l *sl) { l.closed = "2026-07-01T9:00:00" }), nil), "момент закрытия"},
		{"момент закрытия с долями секунды", render(with(g, 0, func(l *sl) { l.closed = "2026-07-01T21:00:00.5" }), nil), "момент закрытия"},
		{"момент закрытия не разобран", render(with(g, 0, func(l *sl) { l.closed = "вечер" }), nil), "момент закрытия"},
		{"лишнее поле смены", strings.Replace(render(g, nil), `"type":"shift"`, `"type":"shift","cashier":"x"`, 1), "строка 2"},
		{"чужой тип строки", strings.Replace(render(g, nil), `"type":"shift"`, `"type":"line"`, 1), "строка 2"},
		{"мусор вместо строки", render(g[:2], func(m *shiftMetaJSON) { m.Shifts = 3 }) + "не json\n", "строка 4"},
		{"лишняя строка после всех смен", render(g, nil) + "не json\n", "смен больше"},
		{"два объекта в строке", strings.TrimSuffix(render(g, nil), "\n") + "{}\n", "строка 4"},
	}
	for _, c := range cases {
		_, err := ReadShifts(strings.NewReader(c.in))
		if err == nil {
			t.Errorf("%s: файл принят", c.name)
			continue
		}
		if !errors.Is(err, ErrFormat) {
			t.Errorf("%s: ошибка не ErrFormat: %v", c.name, err)
		}
		if c.name == "период наоборот при тех же днях" && strings.Contains(err.Error(), "период шапки") {
			t.Errorf("%s: причина %q, а должна быть проверка периода шапки до сверки с днями", c.name, err.Error())
		}
		if !strings.Contains(err.Error(), c.want) {
			t.Errorf("%s: причина %q, ожидалась с %q", c.name, err.Error(), c.want)
		}
		if strings.Contains(err.Error(), testKey) || strings.Contains(err.Error(), "2026-") {
			t.Errorf("%s: в сообщении значения из файла: %v", c.name, err)
		}
	}
}

func TestEqualOpeningMomentsAndAZeroLengthShiftAreAccepted(t *testing.T) {
	f := readShiftStr(t, render([]sl{
		{"2026-07-01T09:00:00", "2026-07-01T09:00:00", 0, 0, 0, 0},
		{"2026-07-01T09:00:00", "2026-07-01T10:00:00", 1, 100, 0, 100},
	}, nil))
	if len(f.Shifts) != 2 {
		t.Fatalf("смены: %+v", f.Shifts)
	}
}

func TestAPaddedHeaderIsReadButAnOversizedLineIsRefused(t *testing.T) {
	text := render(good(), nil)
	head, rest, _ := strings.Cut(text, "\n")
	padded := head + strings.Repeat(" ", 70_000) + "\n" + rest
	if _, err := ReadShifts(strings.NewReader(padded)); err != nil {
		t.Errorf("строка в 70 тысяч знаков из-за пробелов принимается: %v", err)
	}
	huge := head + strings.Repeat(" ", maxLine+10) + "\n" + rest
	if _, err := ReadShifts(strings.NewReader(huge)); err == nil || !errors.Is(err, ErrFormat) {
		t.Errorf("строка больше предела: %v", err)
	}
}

func TestShiftBoundaries(t *testing.T) {
	one := `{"card_kopecks":0,"cash_kopecks":0,"days":1,"first_day":"2026-07-01","kind":"shifts","last_day":"2026-07-01","receipts":0,"register_key":"` + testKey + `","shifts":1,"total_kopecks":0,"totals_verified":false,"type":"meta","version":1}` + "\n" +
		`{"card_kopecks":0,"cash_kopecks":0,"closed":"2026-07-01T09:00:00","opened":"2026-07-01T09:00:00","receipts":0,"total_kopecks":0,"type":"shift"}` + "\n"
	f := readShiftStr(t, one)
	if f.TotalsVerified || len(f.Shifts) != 1 {
		t.Errorf("граничный файл (одна смена, нулевая выручка, закрытие в момент открытия, итог не сверен): %+v", f)
	}
	neg := strings.NewReplacer(`"card_kopecks":0,"cash_kopecks":0`, `"card_kopecks":-200,"cash_kopecks":-300`, `"total_kopecks":0,"totals_verified"`, `"total_kopecks":-500,"totals_verified"`,
		`"total_kopecks":0,"type":"shift"`, `"total_kopecks":-500,"type":"shift"`).Replace(one)
	if f := readShiftStr(t, neg); f.DayTotals()[0].TotalKopecks != -500 {
		t.Errorf("отрицательная выручка (возвраты больше продаж) допустима: %+v", f.DayTotals())
	}
}

func TestDayTotalsAreSortedAndSumShiftsOfADay(t *testing.T) {
	f := &ShiftFile{Shifts: []Shift{
		{Opened: time.Date(2026, 7, 2, 9, 0, 0, 0, time.UTC), CashKopecks: 1, CardKopecks: 2, TotalKopecks: 3, Receipts: 1},
		{Opened: time.Date(2026, 7, 1, 23, 59, 59, 0, time.UTC), CashKopecks: 10, CardKopecks: 20, TotalKopecks: 30, Receipts: 5},
		{Opened: time.Date(2026, 7, 2, 0, 0, 0, 0, time.UTC), CashKopecks: 100, CardKopecks: 200, TotalKopecks: 300, Receipts: 7},
	}}
	got := f.DayTotals()
	if len(got) != 2 || !got[0].Day.Equal(day("2026-07-01")) || got[0].TotalKopecks != 30 || got[1].TotalKopecks != 303 || got[1].Shifts != 2 || got[1].Receipts != 8 {
		t.Errorf("дни: %+v", got)
	}
}
