package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"flag"
	"io"
	"os"
	"path/filepath"
	"strings"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/import1c"
	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/storesales"
)

// Команды продаж магазинных баз (docs/design/store-sales-loader.md, шаг 4):
//
//	loadclient stores add     --expect-role ROLE --client UUID --code A --name «…» --opened-on ГГГГ-ММ-ДД
//	loadclient sales-load     --expect-role ROLE --client UUID --store A --file sales.jsonl [--expect-from … --expect-to …] [--confirm КОД] [--accept-diff] [--allow-older] [--dry-run] [--no-backup-check]
//	loadclient sales-status   --expect-role ROLE --client UUID
//	loadclient sales-unload   --expect-role ROLE --client UUID --source UUID --confirm КОД
//
// Файл продаж это нормализованный *.jsonl (backend/tools/storesales, формат docs/design/store-sales-loader.md); он лежит вне репозитория. Название
// магазина задаёт владелец командой stores add и в вывод не попадает: магазины называются кодом. Порог вероятной ошибки себестоимости один для всех
// клиентов (margin.DefaultSuspectFactor).

// maxSalesFile — предел размера файла продаж, байт.
var maxSalesFile int64 = 1 << 30

func parseDate(raw, flagName string, errw io.Writer) (time.Time, bool) {
	d, err := time.Parse("2006-01-02", strings.TrimSpace(raw))
	if err != nil {
		say(errw, "%s: нужна дата ГГГГ-ММ-ДД\n", flagName)
		return time.Time{}, false
	}
	return d, true
}

func runStores(args []string, out, errw io.Writer) int {
	if len(args) == 0 || args[0] != "add" {
		say(errw, "использование: loadclient stores add --expect-role ROLE --client UUID --code A --name … --opened-on ГГГГ-ММ-ДД\n")
		return 2
	}
	fs := flag.NewFlagSet("stores add", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	client := fs.String("client", "", "UUID клиента")
	code := fs.String("code", "", "код магазина: заглавная латинская буква и до 15 заглавных латинских букв или цифр")
	name := fs.String("name", "", "название магазина (задаёт владелец; не печатается)")
	opened := fs.String("opened-on", "", "дата открытия ГГГГ-ММ-ДД")
	if err := fs.Parse(args[1:]); err != nil {
		return 2
	}
	id, ok := parseClient(*client, errw)
	if !ok {
		return 2
	}
	if strings.TrimSpace(*code) == "" || strings.TrimSpace(*name) == "" || *opened == "" {
		say(errw, "stores add требует --code, --name и --opened-on\n")
		return 2
	}
	d, ok := parseDate(*opened, "--opened-on", errw)
	if !ok {
		return 2
	}
	s, rc := open(c, repoRoot(), errw)
	if s == nil {
		return rc
	}
	defer s.close()
	if err := loadclient.CheckSchema(s.gorm); err != nil {
		return refuse(errw, err)
	}
	st, err := loadclient.AddStore(s.gorm, id, strings.TrimSpace(*code), *name, d)
	if err != nil {
		rc := refuse(errw, err)
		if rc == 2 {
			say(errw, "магазин не создан: %s\n", sanitize(err))
		}
		return rc
	}
	say(out, "база: %s на %s, роль %s\n", s.name, s.host, *c.expectRole)
	say(out, "магазин %s создан (источник продаж), открыт %s; id %s\n", st.Code, st.OpenedOn.Format("2006-01-02"), st.ID)
	return 0
}

// readSalesFile читает нормализованный файл продаж и считает sha256 его байтов.
func readSalesFile(path string) (*storesales.File, string, error) {
	st, err := os.Stat(path)
	if err != nil || !st.Mode().IsRegular() {
		return nil, "", errors.New("файл продаж не найден")
	}
	if st.Size() == 0 || st.Size() > maxSalesFile {
		return nil, "", errors.New("файл продаж пуст или слишком велик")
	}
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, "", errors.New("файл продаж не читается")
	}
	f, err := storesales.Read(bytes.NewReader(b))
	if err != nil {
		return nil, "", err
	}
	sum := sha256.Sum256(b)
	return f, hex.EncodeToString(sum[:]), nil
}

func runSalesLoad(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("sales-load", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	client := fs.String("client", "", "UUID клиента")
	store := fs.String("store", "", "код магазина (stores add)")
	file := fs.String("file", "", "нормализованный файл продаж *.jsonl вне репозитория")
	base := fs.String("dir", "", "каталог файлов клиента вне репозитория (по умолчанию ~/ClientData/clients/<первые 8 символов UUID>)")
	rulesPath := fs.String("rules", "", "файл правил клиента (по умолчанию <dir>/categories.json); из него берётся список sales_exclusions магазина; нет файла — список не меняется")
	expFrom := fs.String("expect-from", "", "заявленное начало периода ГГГГ-ММ-ДД (необязательно)")
	expTo := fs.String("expect-to", "", "заявленный конец периода ГГГГ-ММ-ДД (необязательно): если данные кончаются раньше, это попадёт в итог")
	confirm := fs.String("confirm", "", "код подтверждения замены (первые 8 символов UUID клиента)")
	acceptDiff := fs.Bool("accept-diff", false, "принять изменение сумм уже загруженных дней после проверки")
	allowOlder := fs.Bool("allow-older", false, "разрешить файл, заканчивающийся раньше уже загруженных продаж магазина")
	dry := fs.Bool("dry-run", false, "проверить защиты и посчитать, в базу не писать")
	noBackup := fs.Bool("no-backup-check", false, "не проверять резервную копию базы (только для репетиции)")
	backupDir := fs.String("backup-dir", "~/Backups/ai-assistant", "каталог резервных копий базы (*.sql, *.sql.gz, *.dump, *.pgdump не старше 24 часов)")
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
	if !loadclient.ValidStoreCode(strings.TrimSpace(*store)) {
		return fail("нужен --store с кодом магазина (заглавные латинские буквы и цифры)")
	}
	if strings.TrimSpace(*file) == "" {
		return fail("нужен --file с нормализованным файлом продаж")
	}
	root := repoRoot()
	path := expand(*file)
	dir := *base
	if dir == "" {
		dir = "~/ClientData/clients/" + id.String()[:8]
	}
	rulesFile := expand(*rulesPath)
	if *rulesPath == "" {
		rulesFile = filepath.Join(expand(dir), "categories.json")
	}
	for _, p := range []string{path, expand(*backupDir), rulesFile, expand(dir)} {
		if insideRepo(p, root) {
			return fail("путь внутри репозитория запрещён: данные клиента не должны попадать в репозиторий")
		}
	}
	var from, to *time.Time
	if *expFrom != "" {
		d, ok := parseDate(*expFrom, "--expect-from", errw)
		if !ok {
			return 2
		}
		from = &d
	}
	if *expTo != "" {
		d, ok := parseDate(*expTo, "--expect-to", errw)
		if !ok {
			return 2
		}
		to = &d
	}
	if from != nil && to != nil && to.Before(*from) {
		return fail("--expect-to раньше --expect-from")
	}
	s, rc := open(c, root, errw)
	if s == nil {
		return rc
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
	f, sha, err := readSalesFile(path)
	if err != nil {
		return fail("%s", sanitize(err))
	}
	code := strings.TrimSpace(*store)
	rules, err := import1c.ReadRules(rulesFile)
	if err != nil {
		return fail("%v", err)
	}
	in := loadclient.SalesInput{ClientID: id, StoreCode: code, File: f, SHA: sha,
		ExpectFrom: from, ExpectTo: to, Confirm: *confirm, AcceptDiff: *acceptDiff, AllowOlder: *allowOlder, DryRun: *dry}
	if rules != nil {
		in.SyncExclusions = true
		for _, x := range rules.ExclusionsOf(code) {
			in.Exclusions = append(in.Exclusions, loadclient.SalesExclusionRule{Day: x.Day, AmountKopecks: x.AmountKopecks})
		}
	}
	outc, err := loadclient.LoadSales(s.gorm, in)
	say(out, "база: %s на %s, роль %s\n", s.name, s.host, *c.expectRole)
	if err != nil {
		for _, m := range outc.Changes {
			say(out, "месяц %s: выручка уже загруженных дней изменится на %d%%\n", m.Month, m.Percent)
		}
		rc := refuse(errw, err)
		if rc == 2 {
			say(errw, "загрузка не выполнена: %s\n", sanitize(err))
		}
		return rc
	}
	say(out, "магазин %s: файл %s, раскладка %s, период %s … %s, дней %d, строк %d, отпечаток %s…\n", strings.TrimSpace(*store), f.Granularity, f.Layout,
		f.FirstDay.Format("2006-01-02"), f.LastDay.Format("2006-01-02"), outc.Days, len(f.Lines), sha[:12])
	switch {
	case outc.AlreadyLoaded:
		say(out, "уже загружено: этот файл загружен, данные не изменены\n")
		sayExclusions(out, rules != nil, outc.Exclusions)
		return 0
	case outc.DryRun:
		say(out, "пробный прогон, в базу не писалось\n")
	default:
		say(out, "записано; источник %s\n", outc.SourceID)
	}
	say(out, "дней: новых %d, без изменений %d, изменённых %d; замещено источников %d\n", outc.NewDays, outc.SameDays, outc.ChangedDays, outc.Superseded)
	if outc.Granularity == storesales.GranItem {
		say(out, "строк без себестоимости %d, с себестоимостью выше цены %d, вероятных ошибок себестоимости %d\n", outc.NoCostLines, outc.LossLines, outc.SuspectLines)
	} else {
		say(out, "отчёт только по дням: в маржу не входит, идёт в сверку\n")
	}
	if outc.Gaps > 0 {
		say(out, "пустые серии дней внутри периода (от %d дней): %d, самая длинная %d дн.\n", loadclient.SalesGapDays, outc.Gaps, outc.LongestGap)
	}
	if outc.EndsEarlyDays > 0 {
		say(out, "ДАННЫЕ КОНЧАЮТСЯ РАНЬШЕ ЗАЯВЛЕННОГО на %d дн.\n", outc.EndsEarlyDays)
	}
	sayExclusions(out, rules != nil, outc.Exclusions)
	return 0
}

// sayExclusions печатает итог по списку исключений из сверки: только счётчики; записи, которые сверка не применит, названы отдельной строкой.
func sayExclusions(out io.Writer, haveRules bool, c loadclient.ExclusionCounts) {
	if !haveRules {
		say(out, "файла правил клиента нет: список исключений из сверки не менялся\n")
		return
	}
	say(out, "исключения из сверки: подтверждено %d, неоднозначно %d, нет строки в файле %d, ждут файла %d\n", c.Matched, c.Ambiguous, c.Missing, c.Pending)
	if c.Ambiguous+c.Missing > 0 {
		say(out, "ВНИМАНИЕ: записей списка, которые сверка не применит: %d (неоднозначно %d, нет строки %d); проверьте сумму и день в файле правил\n", c.Ambiguous+c.Missing, c.Ambiguous, c.Missing)
	}
}

func runSalesStatus(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("sales-status", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	client := fs.String("client", "", "UUID клиента")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	id, ok := parseClient(*client, errw)
	if !ok {
		return 2
	}
	s, rc := open(c, repoRoot(), errw)
	if s == nil {
		return rc
	}
	defer s.close()
	if err := loadclient.CheckSchema(s.gorm); err != nil {
		return refuse(errw, err)
	}
	views, err := loadclient.SalesStatusOf(s.gorm, id)
	if err != nil {
		return refuse(errw, err)
	}
	say(out, "база: %s на %s, роль %s\n", s.name, s.host, *c.expectRole)
	if len(views) == 0 {
		say(out, "магазинов источника продаж нет\n")
	}
	for _, v := range views {
		if v.Days == 0 {
			say(out, "магазин %s: дней продаж нет\n", v.Code)
		} else {
			say(out, "магазин %s: дней %d, период %s … %s, пустых серий %d (самая длинная %d дн.)\n", v.Code, v.Days, v.FirstDay.Format("2006-01-02"), v.LastDay.Format("2006-01-02"), v.Gaps, v.LongestGap)
		}
		if v.Exclusions.Total() > 0 {
			say(out, "  исключения из сверки: подтверждено %d, неоднозначно %d, нет строки %d, ждут %d\n", v.Exclusions.Matched, v.Exclusions.Ambiguous, v.Exclusions.Missing, v.Exclusions.Pending)
		}
		for _, sv := range v.Sources {
			line := "  источник %s: %s, раскладка %s, %s … %s, дней %d, строк %d, %s, загружен %s"
			say(out, line+"\n", sv.ID, sv.Kind, sv.Layout, sv.FirstDay.Format("2006-01-02"), sv.LastDay.Format("2006-01-02"), sv.Days, sv.Lines, sv.Status, sv.LoadedAt.Format("2006-01-02 15:04"))
			if sv.EndsEarly > 0 {
				say(out, "    данные кончаются раньше заявленного на %d дн.\n", sv.EndsEarly)
			}
		}
	}
	return 0
}

func runSalesUnload(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("sales-unload", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	client := fs.String("client", "", "UUID клиента")
	source := fs.String("source", "", "UUID источника (sales-status)")
	confirm := fs.String("confirm", "", "код подтверждения (первые 8 символов UUID клиента)")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	id, ok := parseClient(*client, errw)
	if !ok {
		return 2
	}
	sid, err := uuid.Parse(strings.TrimSpace(*source))
	if err != nil || sid == uuid.Nil {
		say(errw, "нужен --source с UUID источника продаж\n")
		return 2
	}
	s, rc := open(c, repoRoot(), errw)
	if s == nil {
		return rc
	}
	defer s.close()
	if err := loadclient.CheckSchema(s.gorm); err != nil {
		return refuse(errw, err)
	}
	res, err := loadclient.UnloadSales(s.gorm, id, sid, *confirm)
	if err != nil {
		rc := refuse(errw, err)
		if rc == 2 {
			say(errw, "источник не снят: %s\n", sanitize(err))
		}
		return rc
	}
	say(out, "база: %s на %s, роль %s\n", s.name, s.host, *c.expectRole)
	say(out, "источник снят: убрано дней продаж %d, строк маржи %d\n", res.SalesDays, res.MarginDays)
	return 0
}
