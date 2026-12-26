package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"

	"gorm.io/gorm"

	"assistant-backend/internal/import1c"
	"assistant-backend/internal/loadclient"
)

func runLoad(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("load", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	client := fs.String("client", "", "UUID клиента (по названию клиент не выбирается)")
	base := fs.String("dir", "", "каталог файлов клиента вне репозитория (по умолчанию ~/ClientData/clients/<первые 8 символов UUID>)")
	ledgerPath := fs.String("ledger", "", "книга проводок (по умолчанию <dir>/ledger.jsonl)")
	reconPath := fs.String("recon", "", "отчёт сверки (по умолчанию <dir>/recon_report.md)")
	rulesPath := fs.String("rules", "", "файл правил категорий клиента (по умолчанию <dir>/categories.json; нет файла — только общие правила)")
	aliasPath := fs.String("aliases", "", "таблица псевдонимов контрагентов (по умолчанию <dir>/aliases.json, права 600)")
	reportPath := fs.String("report", "", "куда записать отчёт загрузки (по умолчанию <dir>/load_report.md)")
	windowStr := fs.String("window-start", "", "первый день окна ГГГГ-ММ-ДД (по умолчанию 1 января года первой проводки)")
	cutoffStr := fs.String("cutoff", "", "последний день окна ГГГГ-ММ-ДД (по умолчанию дата последней проводки книги)")
	closedThrough := fs.String("closed-through", "", "последний месяц ГГГГ-ММ, закрытый бухгалтером (обязателен): сверка С8 только до него, остальные месяцы грузятся и перечисляются как не сверенные")
	openingPath := fs.String("opening", "", "файл начальных остатков кассы, расчётного счёта и денег в пути на первый день окна (по умолчанию <dir>/opening.json, если он есть)")
	noOpening := fs.Bool("no-opening", false, "не применять начальные остатки, даже если файл есть")
	debtTerm := fs.Int("debt-term-days", 14, "срок оплаты долгов по умолчанию, дней")
	confirm := fs.String("confirm", "", "код подтверждения замены данных (первые 8 символов UUID клиента)")
	acceptDiff := fs.Bool("accept-diff", false, "принять изменение закрытых месяцев больше 1% после проверки")
	allowOlder := fs.Bool("allow-older", false, "разрешить отсечку раньше уже загруженной")
	dry := fs.Bool("dry-run", false, "проверить защиты и посчитать, в базу не писать")
	noBackup := fs.Bool("no-backup-check", false, "не проверять резервную копию базы (только для репетиции)")
	backupDir := fs.String("backup-dir", "~/Backups/ai-assistant", "каталог резервных копий базы (*.sql, *.sql.gz, *.dump, *.pgdump не старше 24 часов)")
	todayStr := fs.String("today", "", "дата запуска ГГГГ-ММ-ДД (для проверок; по умолчанию сегодня по Москве)")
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
	ledger, recon, aliases, report := pick(*ledgerPath, "ledger.jsonl"), pick(*reconPath, "recon_report.md"), pick(*aliasPath, "aliases.json"), pick(*reportPath, "load_report.md")
	rulesFile := pick(*rulesPath, "categories.json")
	root := repoRoot()
	for _, p := range []string{ledger, recon, aliases, report, rulesFile, expand(dir), expand(*backupDir)} {
		if insideRepo(p, root) {
			return fail("путь внутри репозитория запрещён: данные клиента не должны попадать в репозиторий")
		}
	}
	today := moscowToday(time.Now())
	if *todayStr != "" {
		d, err := time.Parse("2006-01-02", *todayStr)
		if err != nil {
			return fail("--today: нужна дата ГГГГ-ММ-ДД")
		}
		today = d
	}

	s, code := open(c, root, errw)
	if s == nil {
		return code
	}
	defer s.close()
	if err := loadclient.CheckSchema(s.gorm); err != nil {
		return refuse(errw, err)
	}
	if _, err := loadclient.CheckClient(s.gorm, id); err != nil {
		return refuse(errw, err)
	}
	if err := loadclient.CheckBackup(*c.expectRole, *noBackup, *dry, expand(*backupDir), time.Now()); err != nil {
		if errors.Is(err, loadclient.ErrBackupLocked) {
			say(errw, "отказ: проверку резервной копии для этой роли базы отключить нельзя\n")
		} else {
			say(errw, "отказ: нет свежей резервной копии базы (файл *.sql, *.sql.gz, *.dump или *.pgdump не старше 24 часов в каталоге копий); на репетиции можно --no-backup-check\n")
		}
		return 1
	}

	if strings.TrimSpace(*closedThrough) == "" {
		return fail("нужен --closed-through ГГГГ-ММ: последний месяц, закрытый бухгалтером (сверка С8 идёт только до него; угадывать месяц загрузчик не будет)")
	}
	entries, sha, err := import1c.ReadLedger(ledger)
	if err != nil {
		return fail("%v", err)
	}
	if len(entries) == 0 {
		return fail("в книге нет проводок")
	}
	if err := import1c.CheckGate(recon, sha); err != nil {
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
	rules, err := import1c.ReadRules(rulesFile)
	if err != nil {
		return fail("%v", err)
	}
	var opening *import1c.Opening
	openingFile := pick(*openingPath, "opening.json")
	if insideRepo(openingFile, root) {
		return fail("путь внутри репозитория запрещён: данные клиента не должны попадать в репозиторий")
	}
	if _, statErr := os.Stat(openingFile); !*noOpening && (*openingPath != "" || statErr == nil) {
		if opening, err = import1c.ReadOpening(openingFile); err != nil {
			return fail("%v", err)
		}
	}
	opts := import1c.Options{Rules: rules, Opening: opening, ShiftYears: 0, DebtTermDays: *debtTerm, WindowStart: import1c.Day(first.Year(), 1, 1), Cutoff: last, ClosedThrough: strings.TrimSpace(*closedThrough)}
	if *windowStr != "" {
		d, err := time.Parse("2006-01-02", *windowStr)
		if err != nil {
			return fail("--window-start: нужна дата ГГГГ-ММ-ДД")
		}
		opts.WindowStart = d
	}
	if *cutoffStr != "" {
		d, err := time.Parse("2006-01-02", *cutoffStr)
		if err != nil {
			return fail("--cutoff: нужна дата ГГГГ-ММ-ДД")
		}
		opts.Cutoff = d
	}
	if err := import1c.ValidateClosedThrough(opts); err != nil {
		return fail("--closed-through: %v", err)
	}
	unverified := import1c.UnverifiedMonths(opts)
	res, err := import1c.Run(entries, opts)
	if err != nil {
		return fail("%v", err)
	}
	al, err := import1c.LoadAliases(aliases)
	if err != nil {
		return fail("%v", err)
	}
	al.Assign(res)
	rows := import1c.BuildRows(res, al)
	rows.Facts = import1c.WithLoadedAt(rows.Facts, today)
	rows.Facts = append(rows.Facts, import1c.ControlFact(import1c.Control(entries, opts, res, al, rows)))
	if rc, err := import1c.ReadRecon(recon); err == nil {
		rows.Facts = append(rows.Facts, import1c.ReconFacts(rc)...)
	}

	var control import1c.ControlResult
	outcome, err := loadclient.Run(s.gorm, loadclient.Input{
		ClientID: id, Rows: rows, LedgerSHA: sha, Cutoff: opts.Cutoff,
		ClosedThrough: opts.ClosedThrough, UnverifiedMonths: unverified,
		Settings: rules.Settings(), RulesSHA: import1c.CombineSHA(rulesSHA(rules), opening),
		Confirm: *confirm, AcceptDiff: *acceptDiff, AllowOlder: *allowOlder, DryRun: *dry,
		Verify: func(tx *gorm.DB, stored import1c.Rows) error {
			control = controlFn(entries, opts, res, al, stored)
			if len(control.Findings) > 0 {
				return import1c.ErrControlFailed
			}
			return nil
		},
	})
	say(out, "база: %s на %s, роль %s\n", s.name, s.host, *c.expectRole)
	if err != nil {
		if errors.Is(err, import1c.ErrControlFailed) {
			say(errw, "контроль после загрузки нашёл расхождений: %d; запись отменена\n", len(control.Findings))
			return 1
		}
		for _, d := range outcome.Diffs {
			say(out, "закрытый месяц %s, %s: изменение %d%%\n", d.Month, d.Kind, d.Percent)
		}
		code := refuse(errw, err)
		if code == 2 {
			say(errw, "загрузка не выполнена: %s\n", sanitize(err))
		}
		return code
	}
	switch {
	case outcome.AlreadyLoaded:
		say(out, "уже загружено: книга с этим отпечатком загружена последней, данные не изменены\n")
		return 0
	case outcome.DryRun:
		say(out, "пробный прогон, в базу не писалось: заменяется строк %d, будет записано %d (%s)\n", outcome.Replaced, outcome.Counts.Total(), outcome.Counts)
		say(out, "окно данных: %s … %s\n", opts.WindowStart.Format("2006-01-02"), opts.Cutoff.Format("2006-01-02"))
		sayUnverified(out, opts.ClosedThrough, unverified)
		say(out, "правила клиента: %s; доли: %s\n", rulesWord(rules), import1c.SharesOf(rows))
		say(out, "начальные остатки: %s\n", openingWord(opening))
		for _, d := range outcome.Diffs {
			say(out, "закрытый месяц %s, %s: изменение %d%% (нужен --accept-diff)\n", d.Month, d.Kind, d.Percent)
		}
		return 0
	}
	text := fmt.Sprintf("# Отчёт загрузки клиента %s\n\n- книга: %d строк, sha256 %s\n- окно: %s … %s (без сдвига дат)\n- заменено строк: %d, записано: %s\n- контроль: расхождений %d\n- закрыто бухгалтером по %s; месяцы, по которым закрытие счёта 90 не сверялось: %s\n- правила клиента: %s\n- начальные остатки: %s\n- доли: %s\n",
		id.String()[:8], len(entries), sha, opts.WindowStart.Format("2006-01-02"), opts.Cutoff.Format("2006-01-02"), outcome.Replaced, outcome.Counts, len(control.Findings),
		opts.ClosedThrough, monthsOrNone(unverified), rulesWord(rules), openingWord(opening), import1c.SharesOf(rows))
	if err := writePrivate(report, text); err != nil {
		return fail("отчёт загрузки не записан")
	}
	if err := al.Save(aliases); err != nil {
		return fail("%v", err)
	}
	say(out, "записано: %s; заменено строк %d\n", outcome.Counts, outcome.Replaced)
	sayUnverified(out, opts.ClosedThrough, unverified)
	say(out, "правила клиента: %s; доли: %s\n", rulesWord(rules), import1c.SharesOf(rows))
	say(out, "начальные остатки: %s\n", openingWord(opening))
	say(out, "as_of данных: %s; отчёт: %s\n", import1c.AsOf(opts).Format("2006-01-02"), strings.Replace(report, expand("~/"), "~/", 1))
	return 0
}

func monthsOrNone(m []string) string {
	if len(m) == 0 {
		return "нет"
	}
	return strings.Join(m, ", ")
}

// sayUnverified печатает месяцы, загруженные без сверки С8: владелец видит, что они не проверены.
func sayUnverified(out io.Writer, closedThrough string, unverified []string) {
	say(out, "сверка С8 выполнена по %s включительно\n", closedThrough)
	if len(unverified) > 0 {
		say(out, "НЕ СВЕРЕНО (загружено без сверки закрытия счёта 90): %s\n", strings.Join(unverified, ", "))
	}
}

func writePrivate(path, text string) error {
	if err := os.MkdirAll(filepath.Dir(path), 0o700); err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, []byte(text), 0o600); err != nil {
		return err
	}
	if err := os.Chmod(tmp, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

func rulesSHA(r *import1c.ClientRules) string {
	if r == nil {
		return ""
	}
	return r.SHA
}

// openingWord — для вывода: есть ли файл начальных остатков (дата и отпечаток, без сумм).
func openingWord(o *import1c.Opening) string {
	if o == nil {
		return "не заданы, остатки считаются с нуля"
	}
	return fmt.Sprintf("на %s, отпечаток %s", o.Date.Format("2006-01-02"), o.SHA[:8])
}

// rulesWord — для вывода: есть ли файл правил и сколько в нём записей (без названий).
func rulesWord(r *import1c.ClientRules) string {
	if r == nil {
		return "файла нет, только общие"
	}
	return fmt.Sprintf("категорий %d, правил расходов %d, правил доходов %d, отпечаток %s", len(r.Categories), len(r.ExpenseArticles), len(r.IncomeActivities), r.SHA[:8])
}
