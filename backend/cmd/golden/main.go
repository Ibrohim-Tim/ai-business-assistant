// golden — прогон эталонных сценариев (docs/design/golden-clients.md) во временной схеме тестовой базы (TEST_DATABASE_URL, имя *_test; рабочая
// база, пилот и репетиция отвергаются). Таблица «сценарий / проверка / поле / ожидалось / получено»; расхождение до копейки даёт код 1.
//
//	golden [--root КАТАЛОГ] [--scenario ID] [--list]
//
// Коды возврата: 0 всё совпало (заготовки считаются пропущенными), 1 есть расхождение или сценарий не запустился, 2 ошибка запуска.
package main

import (
	"context"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"

	"github.com/joho/godotenv"

	"assistant-backend/internal/golden"
)

func main() { os.Exit(run(os.Args[1:], os.Stdout, os.Stderr)) }

func say(w io.Writer, format string, a ...any) { _, _ = fmt.Fprintf(w, format, a...) }

func run(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("golden", flag.ContinueOnError)
	fs.SetOutput(errw)
	root := fs.String("root", "internal/golden/scenarios", "каталог сценариев (от каталога backend)")
	only := fs.String("scenario", "", "один сценарий по id")
	list := fs.Bool("list", false, "перечень сценариев и статусов, без запуска")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	ids, err := golden.List(*root)
	if err != nil || len(ids) == 0 {
		say(errw, "нет сценариев в %s\n", *root)
		return 2
	}
	var scenarios []golden.Scenario
	for _, id := range ids {
		if *only != "" && id != *only {
			continue
		}
		sc, err := golden.Load(filepath.Join(*root, id))
		if err != nil {
			say(errw, "%v\n", err)
			return 2
		}
		scenarios = append(scenarios, sc)
	}
	if len(scenarios) == 0 {
		say(errw, "сценарий %q не найден\n", *only)
		return 2
	}
	if *list {
		for _, sc := range scenarios {
			say(out, "%-34s %-5s %s\n", sc.ID, sc.Status, sc.Title)
		}
		return 0
	}
	_ = godotenv.Load(".env")
	dsn := os.Getenv("TEST_DATABASE_URL")
	if dsn == "" {
		say(errw, "TEST_DATABASE_URL не задан (backend/.env или окружение): эталоны идут только во временной схеме тестовой базы\n")
		return 2
	}
	db, cleanup, err := golden.OpenIsolated(dsn)
	if err != nil {
		say(errw, "%v\n", err)
		return 2
	}
	defer cleanup()
	var rows []golden.Row
	failed, stubs := 0, 0
	for _, sc := range scenarios {
		r, err := golden.Run(context.Background(), db, *root, sc)
		if err != nil {
			say(errw, "сценарий %s не запущен: %v\n", sc.ID, err)
			failed++
			continue
		}
		if sc.Status == golden.StatusStub {
			stubs++
		}
		rows = append(rows, r...)
	}
	bad := golden.Table(out, rows)
	say(out, "\nсценариев: %d (заготовок без чисел: %d), проверок: %d, расхождений: %d, не запущено: %d\n", len(scenarios), stubs, len(rows), bad, failed)
	if bad > 0 || failed > 0 {
		return 1
	}
	return 0
}
