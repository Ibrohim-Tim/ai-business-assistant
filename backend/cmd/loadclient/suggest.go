package main

import (
	"flag"
	"fmt"
	"io"
	"path/filepath"
	"strings"
	"time"

	"assistant-backend/internal/import1c"
)

// runSuggest — `loadclient rules-suggest`: читает книгу клиента, прогоняет движок с текущими правилами клиента и пишет в личный файл
// нераспознанные статьи по убыванию суммы (кандидаты в правила). Базу не трогает, правила сам не меняет: строку в файл правил добавляем мы.
// В вывод идут только счётчики, названия статей только в файл (права 600, вне репозитория).
func runSuggest(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("rules-suggest", flag.ContinueOnError)
	fs.SetOutput(errw)
	client := fs.String("client", "", "UUID клиента (по названию клиент не выбирается)")
	base := fs.String("dir", "", "каталог файлов клиента вне репозитория (по умолчанию ~/ClientData/clients/<первые 8 символов UUID>)")
	ledgerPath := fs.String("ledger", "", "книга проводок (по умолчанию <dir>/ledger.jsonl)")
	rulesPath := fs.String("rules", "", "файл правил категорий клиента (по умолчанию <dir>/categories.json)")
	outPath := fs.String("out", "", "куда записать подсказки (по умолчанию <dir>/rules_suggest.md)")
	min := fs.Int("min-count", 3, "сколько платежей должно быть у статьи, чтобы она попала в подсказки")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	fail := func(format string, a ...any) int {
		say(errw, format+"\n", a...)
		return 2
	}
	id, ok := parseClient(*client, errw)
	if !ok {
		return 2
	}
	if *min < 1 {
		return fail("--min-count: нужно число не меньше 1")
	}
	dir := *base
	if dir == "" {
		dir = "~/ClientData/clients/" + id.String()[:8]
	}
	pick := func(v, name string) string {
		if v != "" {
			return expand(v)
		}
		return filepath.Join(expand(dir), name)
	}
	ledger, rulesFile, dest := pick(*ledgerPath, "ledger.jsonl"), pick(*rulesPath, "categories.json"), pick(*outPath, "rules_suggest.md")
	root := repoRoot()
	for _, p := range []string{ledger, rulesFile, dest, expand(dir)} {
		if insideRepo(p, root) {
			return fail("путь внутри репозитория запрещён: данные клиента не должны попадать в репозиторий")
		}
	}
	entries, _, err := import1c.ReadLedger(ledger)
	if err != nil {
		return fail("%v", err)
	}
	if len(entries) == 0 {
		return fail("в книге нет проводок")
	}
	rules, err := import1c.ReadRules(rulesFile)
	if err != nil {
		return fail("%v", err)
	}
	first, last := entries[0].Day, entries[0].Day
	for _, e := range entries {
		if e.Day.Before(first) {
			first = e.Day
		}
		if e.Day.After(last) {
			last = e.Day
		}
	}
	res, err := import1c.Run(entries, import1c.Options{Rules: rules, WindowStart: import1c.Day(first.Year(), 1, 1), Cutoff: last, DebtTermDays: 14})
	if err != nil {
		return fail("%v", err)
	}
	list, other := import1c.Suggestions(res, *min), import1c.OtherSuggestions(res, *min)
	var b strings.Builder
	fmt.Fprintf(&b, "# Подсказки правил категорий (%s)\n\nФайл личный: названия статей клиента, в репозиторий не попадает. Правила в файл категорий добавляем вручную.\n\n", time.Now().Format("2006-01-02"))
	fmt.Fprintf(&b, "Правила клиента: %s. Статьи с числом платежей не меньше %d, по убыванию суммы.\n\n## Требует проверки\n\n", rulesWord(rules), *min)
	total := suggestTable(&b, list)
	fmt.Fprintf(&b, "\n## Прочее (счёт 91)\n\nСтатьи прочих расходов, которым не нашлось правила: на этом счёте общие правила знают только банк и эквайринг, остальное можно назвать правилом клиента.\n\n")
	totalOther := suggestTable(&b, other)
	if err := writePrivate(dest, b.String()); err != nil {
		return fail("подсказки не записаны")
	}
	say(out, "кандидатов: %d, на сумму %s ₽; «Прочее» (счёт 91): %d, на сумму %s ₽; файл: %s\n", len(list), import1c.Rubles(total), len(other), import1c.Rubles(totalOther), strings.Replace(dest, expand("~/"), "~/", 1))
	return 0
}

// suggestTable пишет таблицу кандидатов и возвращает их общую сумму.
func suggestTable(b *strings.Builder, list []import1c.Suggestion) int64 {
	fmt.Fprint(b, "| Статья | Платежей | Сумма, ₽ |\n|---|---|---|\n")
	var total int64
	for _, s := range list {
		fmt.Fprintf(b, "| %s | %d | %s |\n", strings.ReplaceAll(s.Key, "|", "/"), s.Count, import1c.Rubles(s.Amount))
		total += s.Amount
	}
	return total
}
