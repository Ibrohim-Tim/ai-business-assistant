package chat

import (
	"fmt"
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"reflect"
	"sort"
	"strings"
	"testing"
)

// Пакет чистый: ни журнала, ни сети, ни базы, ни вывода на экран. Любой импорт вне списка — повод остановиться и подумать:
// текст вопроса не должен оказаться ни в журнале, ни в чужом пакете.
var allowedImports = map[string]bool{
	"errors": true, "regexp": true, "sort": true, "strconv": true, "strings": true, "time": true, "unicode": true, "unicode/utf8": true,
}

// Файлы сборки ответов (answer*.go) читают отчёты и форматируют числа, поэтому им разрешены ещё пакеты отчётов, форматов и
// правил, контекст и идентификатор клиента. Роутер и каталог (всё остальное) остаются чистыми. Ни тем ни другим нельзя в базу,
// в сеть, в журнал и на экран.
var allowedAnswerImports = map[string]bool{
	"context": true, "github.com/google/uuid": true,
	"assistant-backend/internal/format": true, "assistant-backend/internal/insights": true, "assistant-backend/internal/reports": true,
}

func TestПакетЧистый(t *testing.T) {
	files, err := filepath.Glob("*.go")
	if err != nil || len(files) == 0 {
		t.Fatalf("файлы пакета не найдены: %v", err)
	}
	checked := 0
	for _, file := range files {
		if strings.HasSuffix(file, "_test.go") {
			continue
		}
		checked++
		f, err := parser.ParseFile(token.NewFileSet(), file, nil, parser.ImportsOnly)
		if err != nil {
			t.Fatal(err)
		}
		for _, imp := range f.Imports {
			path := strings.Trim(imp.Path.Value, `"`)
			if !allowedImports[path] && !(strings.HasPrefix(file, "answer") && allowedAnswerImports[path]) {
				t.Errorf("%s: недопустимый импорт %q (пакет не пишет в журнал и не ходит наружу)", file, path)
			}
		}
		body, _ := os.ReadFile(file)
		for _, banned := range []string{"fmt.", "log.", "slog.", "os.Std"} {
			if strings.Contains(string(body), banned) {
				t.Errorf("%s: вызов %q: вывода в пакете быть не должно", file, banned)
			}
		}
	}
	if checked < 6 {
		t.Errorf("проверено %d файлов пакета, ждали не меньше 6", checked)
	}
}

// Result состоит из закрытых значений. Новое поле с произвольной строкой или срезом строк сначала должно пройти этот тест, то
// есть осознанно: так в результат не попадёт текст вопроса.
func TestРезультатНеНосителТекстаВопроса(t *testing.T) {
	want := map[string]reflect.Type{
		"Status":        reflect.TypeOf(Status("")),
		"Intent":        reflect.TypeOf(Intent("")),
		"Period":        reflect.TypeOf(""), // только ключ периода: this_month, last_month, YYYY-MM (проверяет ValidPeriod)
		"PeriodIgnored": reflect.TypeOf(true),
		"Reason":        reflect.TypeOf(Reason("")),
		"Suggestions":   reflect.TypeOf([]Chip(nil)),
		"Horizon":       reflect.TypeOf(0),  // 30/60/90
		"Scenario":      reflect.TypeOf(""), // закрытый список трёх сценариев
	}
	rt := reflect.TypeOf(Result{})
	if rt.NumField() != len(want) {
		t.Errorf("в Result %d полей, ждали %d: новое поле нужно добавить сюда осознанно", rt.NumField(), len(want))
	}
	for i := 0; i < rt.NumField(); i++ {
		f := rt.Field(i)
		if w, ok := want[f.Name]; !ok || f.Type != w {
			t.Errorf("поле Result.%s типа %v не из списка", f.Name, f.Type)
		}
	}
	ct := reflect.TypeOf(Chip{})
	if ct.NumField() != 3 {
		t.Errorf("в Chip %d полей, ждали 3", ct.NumField())
	}
}

// Метка в вопросе не попадает ни в одно поле результата (в том числе в чипы), какой бы ни был исход.
func TestТекстВопросаНеПопадаетВРезультат(t *testing.T) {
	markers := []string{"зхкъ-метка-77", "ZXQMARKER9", "ЖЖЖ-УНИКАЛЬНО"}
	templates := []string{
		"%s", "Сколько на счетах %s", "Кто мне должен %s", "Расходы в мае %s", "Брать ли кредит %s", "Что делать %s",
		"А если %s", "Что будет с деньгами %s", "Долги %s", "Расходы за год %s", "Прибыль в августе %s",
	}
	for _, m := range markers {
		for _, tpl := range templates {
			q := fmt.Sprintf(tpl, m)
			r := route(q)
			dump := fmt.Sprintf("%+v %#v", r, r)
			for _, part := range strings.FieldsFunc(m, func(c rune) bool { return c == '-' }) {
				if strings.Contains(strings.ToLower(dump), strings.ToLower(part)) {
					t.Errorf("текст вопроса %q просочился в результат: %s", q, dump)
				}
			}
			if r.Period != "" && !ValidPeriod(r.Period) {
				t.Errorf("%q: период %q недопустим", q, r.Period)
			}
		}
	}
}

// Все ключи интентов, статусов и причин — латиница и подчёркивание (годятся для журнала и JSON как есть).
func TestКлючиЗакрытыеИЧитаемые(t *testing.T) {
	var keys []string
	for _, in := range catalog {
		keys = append(keys, string(in.Intent))
	}
	for _, i := range serviceIntents {
		keys = append(keys, string(i))
	}
	keys = append(keys, string(StatusRouted), string(StatusRefusal), string(StatusUnclear),
		string(ReasonNoMatch), string(ReasonAmbiguous), string(ReasonPeriod), string(ReasonEmpty), string(ReasonTooLong))
	sort.Strings(keys)
	for _, k := range keys {
		for _, r := range k {
			if !(r >= 'a' && r <= 'z' || r == '_') {
				t.Errorf("ключ %q: недопустимый знак %q", k, r)
			}
		}
	}
}

// Невидимые и похожие на ASCII знаки в исходниках задаются эскейпами: неразрывный пробел и настоящий минус (CLAUDE.md, скилл
// pre-commit-check). Буквальный знак в строке не отличить глазами от обычного пробела и дефиса.
func TestВИсходникахНетБуквальныхНеразрывныхПробеловИМинуса(t *testing.T) {
	files, _ := filepath.Glob("*.go")
	for _, file := range files {
		body, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		for n, line := range strings.Split(string(body), "\n") {
			if strings.ContainsRune(line, '\u00a0') || strings.ContainsRune(line, '\u2212') {
				t.Errorf("%s:%d: буквальный неразрывный пробел или минус, нужен эскейп", file, n+1)
			}
		}
	}
}
