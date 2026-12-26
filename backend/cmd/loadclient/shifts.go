package main

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"flag"
	"io"
	"os"
	"strings"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/storesales"
)

// Команды выручки по сменам кассы ОФД (docs/design/shift-revenue.md, шаг S3):
//
//	loadclient shifts-load    --expect-role ROLE --client UUID --store A --file shifts.jsonl [--confirm КОД] [--accept-diff] [--allow-older] [--dry-run] [--no-backup-check]
//	loadclient shifts-status  --expect-role ROLE --client UUID
//	loadclient shifts-unload  --expect-role ROLE --client UUID --source UUID --confirm КОД
//	loadclient shifts-suggest --expect-role ROLE --client UUID --file shifts.jsonl
//
// Файл смен это нормализованный *.jsonl одной кассы (`backend/tools/storesales/storesales.py parse-shifts`); он лежит вне репозитория. Код магазина в
// shifts-load и есть подтверждение владельца «эта касса принадлежит этому магазину»: оно записывается при первой загрузке файла кассы, и дальше касса
// в другой магазин не грузится. shifts-suggest ничего не пишет: он только показывает, у какого магазина дневные суммы товарных продаж совпали с кассой.
// В выводе нет названий кассы и сумм: коды магазинов, счётчики и первые знаки отпечатка.

// maxShiftsFile — предел размера файла смен, байт.
var maxShiftsFile int64 = 256 << 20

// readShiftsFile читает нормализованный файл смен и считает sha256 его байтов.
func readShiftsFile(path string) (*storesales.ShiftFile, string, error) {
	st, err := os.Stat(path)
	if err != nil || !st.Mode().IsRegular() {
		return nil, "", errors.New("файл смен не найден")
	}
	if st.Size() == 0 || st.Size() > maxShiftsFile {
		return nil, "", errors.New("файл смен пуст или слишком велик")
	}
	b, err := os.ReadFile(path)
	if err != nil {
		return nil, "", errors.New("файл смен не читается")
	}
	f, err := storesales.ReadShifts(bytes.NewReader(b))
	if err != nil {
		return nil, "", err
	}
	sum := sha256.Sum256(b)
	return f, hex.EncodeToString(sum[:]), nil
}

func runShiftsLoad(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("shifts-load", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	client := fs.String("client", "", "UUID клиента")
	store := fs.String("store", "", "код магазина (stores add): подтверждение владельца, что касса принадлежит этому магазину")
	file := fs.String("file", "", "нормализованный файл смен *.jsonl вне репозитория")
	confirm := fs.String("confirm", "", "код подтверждения замены (первые 8 символов UUID клиента)")
	acceptDiff := fs.Bool("accept-diff", false, "принять изменение сумм уже загруженных дней после проверки")
	allowOlder := fs.Bool("allow-older", false, "разрешить файл, заканчивающийся раньше уже загруженных смен кассы")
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
	code := strings.TrimSpace(*store)
	if !loadclient.ValidStoreCode(code) {
		return fail("нужен --store с кодом магазина (заглавные латинские буквы и цифры)")
	}
	if strings.TrimSpace(*file) == "" {
		return fail("нужен --file с нормализованным файлом смен")
	}
	root := repoRoot()
	path := expand(*file)
	for _, p := range []string{path, expand(*backupDir)} {
		if insideRepo(p, root) {
			return fail("путь внутри репозитория запрещён: данные клиента не должны попадать в репозиторий")
		}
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
	f, sha, err := readShiftsFile(path)
	if err != nil {
		return fail("%s", sanitize(err))
	}
	outc, err := loadclient.LoadShifts(s.gorm, loadclient.ShiftsInput{ClientID: id, StoreCode: code, File: f, SHA: sha,
		Confirm: *confirm, AcceptDiff: *acceptDiff, AllowOlder: *allowOlder, DryRun: *dry})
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
	say(out, "магазин %s: касса %s…, период %s … %s, дней %d, смен %d, отпечаток %s…\n", code, f.RegisterKey[:8],
		f.FirstDay.Format("2006-01-02"), f.LastDay.Format("2006-01-02"), outc.Days, outc.Shifts, sha[:12])
	if outc.AlreadyLoaded {
		say(out, "уже загружено: этот файл загружен, данные не изменены\n")
		return 0
	}
	if outc.DryRun {
		say(out, "пробный прогон, в базу не писалось\n")
	} else {
		say(out, "записано; источник %s\n", outc.SourceID)
	}
	if outc.NewBinding {
		say(out, "касса связывается с магазином %s впервые (подтверждение владельца: код магазина в команде)\n", code)
	}
	say(out, "дней: новых %d, без изменений %d, изменённых %d, убранных %d; замещено источников %d\n", outc.NewDays, outc.SameDays, outc.ChangedDays, outc.RemovedDays, outc.Superseded)
	if outc.Gaps > 0 {
		say(out, "пустые серии дней внутри периода (от %d дней): %d, самая длинная %d дн.\n", loadclient.SalesGapDays, outc.Gaps, outc.LongestGap)
	}
	if outc.TotalsUnverified {
		say(out, "ИТОГ НЕ СВЕРЕН: итоговая строка отчёта не содержит чисел (формулы с сохранённым нулём), суммы смен с итогом отчёта не сверены\n")
	}
	return 0
}

func runShiftsStatus(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("shifts-status", flag.ContinueOnError)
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
	views, err := loadclient.ShiftsStatusOf(s.gorm, id)
	if err != nil {
		return refuse(errw, err)
	}
	say(out, "база: %s на %s, роль %s\n", s.name, s.host, *c.expectRole)
	if len(views) == 0 {
		say(out, "магазинов источника продаж нет\n")
	}
	for _, v := range views {
		if v.Days == 0 {
			say(out, "магазин %s: смен нет, касс %d\n", v.Code, v.Registers)
		} else {
			say(out, "магазин %s: касс %d, дней %d, период %s … %s, пустых серий %d (самая длинная %d дн.)\n", v.Code, v.Registers, v.Days,
				v.FirstDay.Format("2006-01-02"), v.LastDay.Format("2006-01-02"), v.Gaps, v.LongestGap)
		}
		for _, sv := range v.Sources {
			say(out, "  источник %s: касса %s…, %s … %s, дней %d, смен %d, %s, загружен %s\n", sv.ID, sv.KeyShort, sv.FirstDay.Format("2006-01-02"),
				sv.LastDay.Format("2006-01-02"), sv.Days, sv.Shifts, sv.Status, sv.LoadedAt.Format("2006-01-02 15:04"))
		}
	}
	return 0
}

func runShiftsUnload(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("shifts-unload", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	client := fs.String("client", "", "UUID клиента")
	source := fs.String("source", "", "UUID источника (shifts-status)")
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
		say(errw, "нужен --source с UUID источника смен\n")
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
	res, err := loadclient.UnloadShifts(s.gorm, id, sid, *confirm)
	if err != nil {
		rc := refuse(errw, err)
		if rc == 2 {
			say(errw, "источник не снят: %s\n", sanitize(err))
		}
		return rc
	}
	say(out, "база: %s на %s, роль %s\n", s.name, s.host, *c.expectRole)
	say(out, "источник снят: убрано дней %d\n", res.Days)
	if res.LastOfKey {
		say(out, "это был последний источник кассы: связка кассы с магазином снята\n")
	}
	return 0
}

func runShiftsSuggest(args []string, out, errw io.Writer) int {
	fs := flag.NewFlagSet("shifts-suggest", flag.ContinueOnError)
	fs.SetOutput(errw)
	c := addCommon(fs)
	client := fs.String("client", "", "UUID клиента")
	file := fs.String("file", "", "нормализованный файл смен *.jsonl вне репозитория")
	if err := fs.Parse(args); err != nil {
		return 2
	}
	id, ok := parseClient(*client, errw)
	if !ok {
		return 2
	}
	if strings.TrimSpace(*file) == "" {
		say(errw, "нужен --file с нормализованным файлом смен\n")
		return 2
	}
	root := repoRoot()
	path := expand(*file)
	if insideRepo(path, root) {
		say(errw, "путь внутри репозитория запрещён: данные клиента не должны попадать в репозиторий\n")
		return 2
	}
	f, sha, err := readShiftsFile(path)
	if err != nil {
		say(errw, "%s\n", sanitize(err))
		return 2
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
	res, err := loadclient.SuggestRegister(s.gorm, id, f)
	if err != nil {
		return refuse(errw, err)
	}
	say(out, "база: %s на %s, роль %s\n", s.name, s.host, *c.expectRole)
	say(out, "касса %s…, файл %s…, период %s … %s, смен %d\n", f.RegisterKey[:8], sha[:12], f.FirstDay.Format("2006-01-02"), f.LastDay.Format("2006-01-02"), len(f.Shifts))
	suggested := 0
	for _, r := range res {
		mark := ""
		if r.Suggested {
			mark = "  ← подходит"
			suggested++
		}
		say(out, "магазин %s: общих дней %d, суммы совпали %d%s\n", r.Code, r.CommonDays, r.MatchDays, mark)
	}
	switch {
	case suggested == 0:
		say(out, "подсказки нет (общих дней мало или суммы не сходятся): связку подтверждает владелец по коду магазина в shifts-load\n")
	case suggested > 1:
		say(out, "подходит больше одного магазина: связку выбирает владелец\n")
	}
	say(out, "подсказка ничего не записала; связку подтверждает владелец: shifts-load --store КОД\n")
	return 0
}
