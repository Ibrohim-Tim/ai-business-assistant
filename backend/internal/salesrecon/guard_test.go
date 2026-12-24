package salesrecon_test

import (
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Пакет чистый: ни базы, ни сети, ни часов, ни журнала (docs/design/store-sales-loader.md, раздел 8).
func TestPackageStaysPure(t *testing.T) {
	files, err := filepath.Glob("*.go")
	if err != nil || len(files) == 0 {
		t.Fatal(err, files)
	}
	banned := []string{"gorm.io", "database/sql", "net/http", "\"log\"", "log/slog", "time.Now(", "os.Getenv", "\"fmt\""}
	for _, f := range files {
		if strings.HasSuffix(f, "_test.go") {
			continue
		}
		raw, _ := os.ReadFile(f)
		for _, b := range banned {
			if strings.Contains(string(raw), b) {
				t.Errorf("%s: %s", f, b)
			}
		}
	}
}
