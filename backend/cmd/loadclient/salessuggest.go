package main

import (
	"flag"
	"fmt"
	"io"
	"path/filepath"
	"strings"
	"time"

	"assistant-backend/internal/import1c"
	"assistant-backend/internal/loadclient"
)

// runSalesSuggest — `loadclient sales-suggest`: ищет в файле продаж магазина строки выше порога, у которых в книге проводок клиента есть документ
// реализации покупателю (счёт 62, выручка 90) на ту же сумму в пределах суток, и пишет их в личный файл как кандидатов в `sales_exclusions` (раздел 9
// docs/design/store-sales-loader.md). База не читается и не пишется, файл правил не меняется: запись добавляем вручную. В вывод идут только
// счётчики и общая сумма, дни и суммы строк только в файл (права 600, вне репозитория).
func runSalesSuggest(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("sales-suggest", flag.ContinueOnError)
	fs.SetOutput(errw)
	client := fs.String("client", "", "UUID клиента (по названию клиент не выбирается)")
	store := fs.String("store", "", "код магазина (stores add)")
	file := fs.String("file", "", "нормализованный файл продаж магазина *.jsonl вне репозитория (отчёт по позициям)")
	base := fs.String("dir", "", "каталог файлов клиента вне репозитория (по умолчанию ~/ClientData/clients/<первые 8 символов UUID>)")
	ledgerPath := fs.String("ledger", "", "книга проводок (по умолчанию <dir>/ledger.jsonl)")
	rulesPath := fs.String("rules", "", "файл правил клиента (по умолчанию <dir>/categories.json): записи, уже стоящие в списке, не предлагаются")
	outPath := fs.String("out", "", "куда записать кандидатов (по умолчанию <dir>/sales_suggest.md)")
	minKop := fs.Int64("min-amount-kopecks", loadclient.DefaultWholesaleMinKopecks, "порог суммы строки продаж в копейках")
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
	code := strings.TrimSpace(*store)
	if !loadclient.ValidStoreCode(code) {
		return fail("нужен --store с кодом магазина (заглавные латинские буквы и цифры)")
	}
	if strings.TrimSpace(*file) == "" {
		return fail("нужен --file с нормализованным файлом продаж")
	}
	if *minKop < 1 {
		return fail("--min-amount-kopecks: нужно число не меньше 1")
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
	sales, ledger, rulesFile, dest := expand(*file), pick(*ledgerPath, "ledger.jsonl"), pick(*rulesPath, "categories.json"), pick(*outPath, "sales_suggest.md")
	root := repoRoot()
	for _, p := range []string{sales, ledger, rulesFile, dest, expand(dir)} {
		if insideRepo(p, root) {
			return fail("путь внутри репозитория запрещён: данные клиента не должны попадать в репозиторий")
		}
	}
	f, _, err := readSalesFile(sales)
	if err != nil {
		return fail("%s", sanitize(err))
	}
	if f.Granularity != "item" {
		return fail("нужен отчёт по позициям: у отчёта только по дням строк-отгрузок нет")
	}
	entries, _, err := import1c.ReadLedger(ledger)
	if err != nil {
		return fail("%v", err)
	}
	rules, err := import1c.ReadRules(rulesFile)
	if err != nil {
		return fail("%v", err)
	}
	var known []loadclient.SalesExclusionRule
	for _, x := range rules.ExclusionsOf(code) {
		known = append(known, loadclient.SalesExclusionRule{Day: x.Day, AmountKopecks: x.AmountKopecks})
	}
	var docs []loadclient.LedgerDoc
	for _, e := range entries {
		if import1c.DocKind(e.Doc) == salesDocKind && e.DtAcc() == "62" && e.KtAcc() == "90" && e.Amt() > 0 {
			docs = append(docs, loadclient.LedgerDoc{Day: e.Day, AmountKopecks: e.Amt()})
		}
	}
	above := 0
	for _, l := range f.Lines {
		if l.RevenueKopecks >= *minKop {
			above++
		}
	}
	cands := loadclient.SuggestExclusions(f.Lines, docs, *minKop, known)
	var b strings.Builder
	fmt.Fprintf(&b, "# Кандидаты в sales_exclusions (%s)\n\nФайл личный: дни и суммы клиента, в репозиторий не попадает. Кандидат это строка продаж магазина %s на сумму не меньше порога, для которой в книге есть документ реализации покупателю на ту же сумму в пределах суток. Запись в файл правил добавляем вручную после проверки с бухгалтером.\n\n", time.Now().Format("2006-01-02"), code)
	fmt.Fprint(&b, "| День строки | Сумма, ₽ | День документа | Таких строк в день | Запись для файла правил |\n|---|---|---|---|---|\n")
	var total int64
	ambiguous := 0
	for _, c := range cands {
		total += c.AmountKopecks
		note := ""
		if c.SameDayLines > 1 {
			ambiguous++
			note = " (неоднозначно: сверка такую запись не применит)"
		}
		fmt.Fprintf(&b, "| %s | %s | %s | %d | `{\"store\": %q, \"date\": %q, \"amount_kopecks\": %d}`%s |\n", c.Day.Format("2006-01-02"), import1c.Rubles(c.AmountKopecks),
			c.DocDay.Format("2006-01-02"), c.SameDayLines, code, c.Day.Format("2006-01-02"), c.AmountKopecks, note)
	}
	if err := writePrivate(dest, b.String()); err != nil {
		return fail("подсказки не записаны")
	}
	say(out, "магазин %s: строк не меньше порога %d, документов реализации покупателям в книге %d, кандидатов %d на сумму %s ₽, неоднозначных %d; файл: %s\n",
		code, above, len(docs), len(cands), import1c.Rubles(total), ambiguous, strings.Replace(dest, expand("~/"), "~/", 1))
	return 0
}

// salesDocKind — вид документа реализации в книге проводок (import1c.DocKind).
const salesDocKind = "Реализация (акт, накладная, УПД)"
