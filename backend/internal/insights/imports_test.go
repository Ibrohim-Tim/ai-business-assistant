package insights

import (
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// forbidden — прямые импорты, которых у слоя правил быть не должно: в БД он не
// ходит, данные получает только из структур отчётов. (Пакет reports, из типов
// которого правила будут читать данные, сам использует gorm; транзитивная
// зависимость неизбежна и допустима, запрещено только ходить в БД напрямую.)
func forbidden(path string) bool {
	switch {
	case strings.HasPrefix(path, "gorm.io/"):
		return true
	case path == "database/sql" || strings.HasPrefix(path, "database/sql/"):
		return true
	case path == "assistant-backend/internal/db" || path == "assistant-backend/internal/models":
		return true
	}
	return false
}

// importsOf возвращает пути импортов одного исходного файла.
func importsOf(t *testing.T, filename string, src any) []string {
	t.Helper()
	f, err := parser.ParseFile(token.NewFileSet(), filename, src, parser.ImportsOnly)
	if err != nil {
		t.Fatalf("разбор %s: %v", filename, err)
	}
	var out []string
	for _, imp := range f.Imports {
		out = append(out, strings.Trim(imp.Path.Value, `"`))
	}
	return out
}

// Положительный контроль: проверка обязана замечать запрещённые импорты. Без
// него «ничего не найдено» могло бы значить, что проверка просто не работает.
func TestForbiddenImportCheckDetectsBadImports(t *testing.T) {
	src := `package x

import (
	"fmt"
	"gorm.io/gorm"
	"database/sql"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)
`
	var bad []string
	for _, p := range importsOf(t, "synthetic.go", src) {
		if forbidden(p) {
			bad = append(bad, p)
		}
	}
	want := []string{"gorm.io/gorm", "database/sql", "assistant-backend/internal/models"}
	if len(bad) != len(want) {
		t.Fatalf("найдено запрещённых импортов %v, ожидалось %v", bad, want)
	}
	for i := range want {
		if bad[i] != want[i] {
			t.Errorf("запрещённый импорт %d: %q, ожидался %q", i, bad[i], want[i])
		}
	}
}

func TestInsightsPackageDoesNotImportTheDatabase(t *testing.T) {
	files, err := filepath.Glob("*.go")
	if err != nil || len(files) == 0 {
		t.Fatalf("файлы пакета не найдены: %v", err)
	}
	checked := 0
	for _, name := range files {
		if strings.HasSuffix(name, "_test.go") {
			continue
		}
		checked++
		for _, p := range importsOf(t, name, nil) {
			if forbidden(p) {
				t.Errorf("%s импортирует %q: слой правил не должен ходить в БД", name, p)
			}
		}
	}
	if checked < 3 {
		t.Errorf("проверено %d файлов пакета, ожидалось не меньше 3 (flag.go, priority.go, select.go)", checked)
	}
	if _, err := os.Stat("flag.go"); err != nil {
		t.Errorf("flag.go не найден: проверка запущена не в каталоге пакета")
	}
}
