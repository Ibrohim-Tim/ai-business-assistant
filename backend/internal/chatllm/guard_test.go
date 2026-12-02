package chatllm

import (
	"go/parser"
	"go/token"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Пакет не пишет в журнал, не ходит в сеть и в базу напрямую: текст вопроса, результаты инструментов и ответы модели никуда не
// попадают, кроме запроса к модели через интерфейс клиента и ответа пользователю. Любой импорт вне списка это повод остановиться.
var allowedImports = map[string]bool{
	"bytes": true, "context": true, "encoding/json": true, "errors": true, "regexp": true, "sort": true, "strconv": true,
	"strings": true, "sync": true, "time": true, "unicode": true, "unicode/utf8": true,
	"github.com/google/uuid":                  true,
	"assistant-backend/internal/chat":         true,
	"assistant-backend/internal/format":       true,
	"assistant-backend/internal/insights":     true,
	"assistant-backend/internal/reports":      true,
	"assistant-backend/internal/subscription": true,
}

func TestПакетНеПишетВЖурналИНеХодитВСеть(t *testing.T) {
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
			if path := strings.Trim(imp.Path.Value, `"`); !allowedImports[path] {
				t.Errorf("%s: недопустимый импорт %q", file, path)
			}
		}
		body, _ := os.ReadFile(file)
		for _, banned := range []string{"fmt.", "log.", "slog.", "os.Std", "net/http", "gorm"} {
			if strings.Contains(string(body), banned) {
				t.Errorf("%s: %q: вывода, журнала, сети и базы в пакете быть не должно", file, banned)
			}
		}
		// буквальные неразрывный пробел, узкие пробелы, знак рубля и минус: только эскейпами
		for i, line := range strings.Split(string(body), "\n") {
			if strings.ContainsAny(line, "\u00a0\u202f\u2009\u20bd\u2212") {
				t.Errorf("%s:%d: буквальный специальный символ, нужен эскейп", file, i+1)
			}
		}
	}
	if checked < 6 {
		t.Errorf("проверено %d файлов пакета, ждали не меньше 6", checked)
	}
}
