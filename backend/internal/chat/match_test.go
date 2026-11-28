package chat

import (
	"os"
	"regexp"
	"sort"
	"strings"
	"testing"
)

func TestРасстояниеДамерауЛевенштейна(t *testing.T) {
	cases := []struct {
		a, b string
		want int
	}{
		{"", "", 0},
		{"расход", "расход", 0},
		{"расход", "расхот", 1},  // замена
		{"расход", "расхд", 1},   // пропуск
		{"расход", "расхоод", 1}, // вставка
		{"расход", "расхдо", 1},  // перестановка соседних
		{"расход", "рсхдо", 2},
		{"абв", "", 3},
	}
	for _, c := range cases {
		if got := osa([]rune(c.a), []rune(c.b)); got != c.want {
			t.Errorf("osa(%q, %q) = %d, ждали %d", c.a, c.b, got, c.want)
		}
	}
}

func TestПрефиксСОпечаткой(t *testing.T) {
	cases := []struct {
		tok, root string
		fuzzy     bool
		want      bool
	}{
		{"расходы", "расход", false, true}, // начало слова
		{"расходы", "расход", true, true},
		{"рассходы", "расход", true, true}, // лишняя буква
		{"рсходы", "расход", true, true},   // пропущенная буква
		{"расхлды", "расход", true, true},  // замена
		{"расходы", "расход", false, true},
		{"рассходы", "расход", false, false}, // без опечаток не принимается
		{"расхдоы", "расход", true, true},    // перестановка
		{"раасхдоы", "расход", true, false},  // две опечатки
		{"сасходы", "расход", true, false},   // первая буква обязана совпасть
		{"налок", "налог", true, true},       // корень из пяти знаков допускает опечатку
		{"долк", "долг", true, false},        // корень короче пяти знаков — только точно
		{"срок", "срок", true, true},
		{"", "расход", true, false},
	}
	for _, c := range cases {
		if got := prefixMatch([]rune(c.tok), []rune(c.root), c.fuzzy); got != c.want {
			t.Errorf("prefixMatch(%q, %q, fuzzy=%v) = %v, ждали %v", c.tok, c.root, c.fuzzy, got, c.want)
		}
	}
}

// Слово, которое узнала другая лексема, чужим корнем с опечаткой не считается («день» не «деньги», «против» не «прожив»).
func TestОпечаткаНеПринимаетСловоДругойЛексемы(t *testing.T) {
	for _, w := range []string{"день", "против", "оборот", "дела", "статьи", "будущем"} {
		f := newFeats([]string{w})
		if f.has(lMoney) && w == "день" {
			t.Errorf("«день» принято за деньги")
		}
		if f.has(lRunway) && w == "против" {
			t.Errorf("«против» принято за запас хода")
		}
		if f.has(lOverWord) && w == "оборот" {
			t.Errorf("«оборот» принято за обзор")
		}
		if f.has(lDelat) && w == "дела" {
			t.Errorf("«дела» принято за «делать»")
		}
	}
	// а настоящая опечатка принимается
	if !newFeats([]string{"деняг"}).has(lMoney) {
		t.Errorf("«деняг» не принято за деньги")
	}
}

// Какие лексемы узнают слово. Разрешённые пересечения: слово принадлежит двум лексемам намеренно (общее слово правил).
var allowedOverlap = map[lexName][]lexName{
	lBolshe:  {lChange},
	lChange:  {lBolshe, lCompare, lImprove, lProfit}, // «больше», «сравнение», «вырастить», «заработать» — формы изменения
	lCompare: {lChange},
	lImprove: {lChange, lProfit},
	lProfit:  {lImprove},
}

// Каждое слово и корень словаря узнаёт только своя лексема (и разрешённые). Ловит корень, который опечаткой цепляет чужое слово.
func TestЛексемыНеСталкиваются(t *testing.T) {
	for name, lx := range lexicon {
		forms := append(append([][]rune{}, lx.roots...), lx.exact...)
		for _, form := range forms {
			f := newFeats([]string{string(form)})
			var got []lexName
			for n := range f.pos {
				got = append(got, n)
			}
			sort.Slice(got, func(i, j int) bool { return got[i] < got[j] })
			for _, n := range got {
				if n == name || containsLex(allowedOverlap[name], n) {
					continue
				}
				t.Errorf("слово «%s» из лексемы %s узнаёт и лексема %s", string(form), name, n)
			}
			if !containsLex(got, name) && len(lx.not) == 0 {
				t.Errorf("слово «%s» не узнаёт собственная лексема %s (узнали %v)", string(form), name, got)
			}
		}
	}
}

func containsLex(ss []lexName, n lexName) bool {
	for _, s := range ss {
		if s == n {
			return true
		}
	}
	return false
}

// Обычные слова вне темы ни одной лексемой не узнаются.
func TestБытовыеСловаЛексемуНеЗадевают(t *testing.T) {
	words := strings.Fields(`привет здравствуйте спасибо пожалуйста погода футбол анекдот президент город машина собака кошка дом работа
		жена муж ребёнок отпуск море гора книга фильм музыка кофе чай завтра утром вечером ночью красный синий зелёный маленький
		быстро медленно москва россия париж привет пока хорошо плохо нормально спорт игра друг подруга вечеринка подарок цветы здоровье
		врач лекарство аптека самолёт поезд билет гостиница ресторан меню пицца суши`)
	for _, w := range words {
		toks := normalize(w)
		f := newFeats(toks)
		if len(f.pos) != 0 {
			var names []string
			for n := range f.pos {
				names = append(names, string(n))
			}
			t.Errorf("слово «%s» узнали лексемы %v", w, names)
		}
	}
}

// Каждая лексема, названная в правилах, есть в словаре, а каждая константа — в словаре под своим значением.
func TestИменаЛексемСвязаны(t *testing.T) {
	src, err := os.ReadFile("lexicon.go")
	if err != nil {
		t.Fatal(err)
	}
	decl := regexp.MustCompile(`(?m)^\s*(l[A-Z][A-Za-z0-9]*)\s+lexName\s*=\s*"([a-z0-9]+)"`)
	consts := map[string]string{}
	values := map[string]bool{}
	for _, m := range decl.FindAllStringSubmatch(string(src), -1) {
		if values[m[2]] {
			t.Errorf("значение лексемы %q объявлено дважды", m[2])
		}
		consts[m[1]] = m[2]
		values[m[2]] = true
	}
	if len(consts) < 60 {
		t.Fatalf("нашли %d констант лексем, разбор объявлений сломан", len(consts))
	}
	for name, v := range consts {
		if _, ok := lexicon[lexName(v)]; !ok {
			t.Errorf("лексема %s (%q) объявлена, но в словаре её нет", name, v)
		}
	}
	for k := range lexicon {
		if !values[string(k)] {
			t.Errorf("в словаре лексема %q без константы", k)
		}
	}
	use := regexp.MustCompile(`\bl[A-Z][A-Za-z0-9]*\b`)
	for _, file := range []string{"router.go", "period.go"} {
		body, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		for _, id := range use.FindAllString(string(body), -1) {
			if id == "lMonth" {
				continue
			}
			if _, ok := consts[id]; !ok {
				t.Errorf("%s: идентификатор %s не объявлен как лексема", file, id)
			}
		}
	}
	// лексемы, которые нигде не используются, в словаре не нужны
	var all strings.Builder
	for _, file := range []string{"router.go", "period.go"} {
		body, _ := os.ReadFile(file)
		all.Write(body)
	}
	for id := range consts {
		if strings.HasPrefix(id, "lM") && len(id) == 4 {
			continue // месяцы идут через lMonth
		}
		if !regexp.MustCompile(`\b` + id + `\b`).MatchString(all.String()) {
			t.Errorf("лексема %s нигде не используется в правилах", id)
		}
	}
}

func TestПоследовательностьИБлизость(t *testing.T) {
	f := newFeats(normalize("что мне делать с долгами"))
	if !f.seq(2, lChto, lDelat) {
		t.Errorf("«что мне делать» не найдено")
	}
	if f.seq(0, lChto, lDelat) {
		t.Errorf("«что» и «делать» не рядом, а seq(0) нашёл")
	}
	if f.seq(2, lDelat, lChto) {
		t.Errorf("порядок «делать, что» не тот")
	}
}

func TestНеизвестнаяЛексемаПаникует(t *testing.T) {
	defer func() {
		if recover() == nil {
			t.Errorf("обращение к неизвестной лексеме должно паниковать: ошибку в правиле нельзя пропустить молча")
		}
	}()
	newFeats([]string{"слово"}).has("нет-такой")
}
