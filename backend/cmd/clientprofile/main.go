// clientprofile — служебная команда саппорта: профиль клиента (вид бизнеса, налоговый режим, плательщик НДС, метод учёта). Профиль задаёт
// только наша сторона, пользователь в приложении его не меняет; приложение читает его из GET /v1/me.
//
//	clientprofile show --client <uuid>
//	clientprofile set  --client <uuid> [--kind K] [--tax-regime R] [--rate-bps N] [--min-tax-bps N] [--vat payer|not_payer|unknown] [--accounting cash|accrual] [--staff yes|no|unknown]
//	clientprofile period-set --client <uuid> --from YYYY-MM-DD --tax-regime R [--rate-bps N] [--min-tax-bps N] [--vat payer|not_payer|unknown]
//	clientprofile period-remove --client <uuid> --from YYYY-MM-DD
//
// Вид бизнеса: retail, wholesale, services, catering, marketplace, mixed. Налоговый режим: usn_income_expense и usn_income (считаются
// приложением; у «доходов» ставку задают явно, умолчания нет), osno, patent, npd (расчёта нет: блок «Налоги» клиенту не показывается).
// Ставки в базисных пунктах (600 = 6%). set задаёт условия «с начала учёта», period-set — изменение «с даты» (режим, ставка, НДС:
// период заменяет условия целиком с этой даты, период с той же датой перезаписывается). У видов services и marketplace магазинов нет: экраны
// «Магазины» и фильтр магазина клиенту не показываются. set меняет только названные поля. Коды возврата: 0 — выполнено, 1 — ошибка или
// отказ (нет клиента, сбой базы), 2 — неверное использование. Схему базы команда не мигрирует (как subscription): таблица появляется при
// старте сервера или запуске issuecode. Пишет в базу из DATABASE_URL, поэтому запускается владельцем, не автоматически. Не печатает
// хэши, коды, токены, пользователя и пароль подключения.
package main

import (
	"context"
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/accounts"
	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/tax"
)

const usage = `Использование: clientprofile <команда> --client <uuid> [параметры]

  show --client <uuid>                      показать профиль клиента
  set  --client <uuid> [параметры]          задать названные поля (остальные не меняются)
  period-set    --client <uuid> --from ДАТА --tax-regime R [--rate-bps N] [--min-tax-bps N] [--vat V]
                                            изменение налоговых условий «с даты» (ГГГГ-ММ-ДД); режим «доходы» требует --rate-bps
  period-remove --client <uuid> --from ДАТА убрать период «с даты»

Параметры set (нужен хотя бы один):
  --kind K         вид бизнеса: retail, wholesale, services, catering, marketplace, mixed
  --tax-regime R   налоговый режим: usn_income_expense, usn_income, osno, patent, npd
  --rate-bps N     ставка налога в базисных пунктах (600 = 6%); у режима «доходы» обязательна при смене режима
  --min-tax-bps N  минимальный налог в базисных пунктах (только «доходы минус расходы»)
  --vat V          плательщик НДС: payer, not_payer, unknown
  --accounting M   метод учёта: cash, accrual
  --staff S        штат: yes (штат есть: раздел «Сотрудники» виден), no (отметки нет), unknown (сбросить)

Коды возврата: 0 — готово, 1 — ошибка или отказ, 2 — неверное использование.
`

// operationTimeout ограничивает всю работу команды с базой.
const operationTimeout = 30 * time.Second

// safeError — ошибка подключения, текст которой заведомо не содержит секретов; run печатает только такие.
type safeError string

func (e safeError) Error() string { return string(e) }

// connectFunc открывает базу и описывает её для печати.
type connectFunc func() (*gorm.DB, db.Target, error)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr, connectFromConfig))
}

func connectFromConfig() (*gorm.DB, db.Target, error) {
	dsn, err := config.LoadDatabaseDSN()
	if err != nil {
		return nil, db.Target{}, safeError(err.Error())
	}
	target, err := db.TargetOf(dsn)
	if err != nil {
		return nil, db.Target{}, safeError(db.ErrParseDSN.Error())
	}
	gdb, err := db.Connect(dsn)
	if err != nil {
		return nil, target, safeError("не удалось подключиться к базе (" + target.String() + ")")
	}
	return gdb, target, nil
}

type command struct {
	name   string
	client uuid.UUID
	change clientprofile.Change
	// period — изменение «с даты» (period-set); periodFrom — дата периода (period-set, period-remove).
	period     clientprofile.PeriodChange
	periodFrom time.Time
}

type usageError string

func (e usageError) Error() string { return string(e) }

// parseArgs разбирает командную строку; usageError — неверное использование, flag.ErrHelp — запрошена справка.
func parseArgs(args []string) (command, error) {
	if len(args) == 0 {
		return command{}, usageError("не указана команда")
	}
	cmd := command{name: args[0]}
	fs := flag.NewFlagSet(cmd.name, flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	var client, kind, regime, vat, accounting, from, staff string
	var rateBps, minTaxBps int
	switch cmd.name {
	case "show":
		fs.StringVar(&client, "client", "", "")
	case "set":
		fs.StringVar(&client, "client", "", "")
		fs.StringVar(&kind, "kind", "", "")
		fs.StringVar(&regime, "tax-regime", "", "")
		fs.StringVar(&vat, "vat", "", "")
		fs.StringVar(&accounting, "accounting", "", "")
		fs.StringVar(&staff, "staff", "", "")
		fs.IntVar(&rateBps, "rate-bps", 0, "")
		fs.IntVar(&minTaxBps, "min-tax-bps", 0, "")
	case "period-set":
		fs.StringVar(&client, "client", "", "")
		fs.StringVar(&from, "from", "", "")
		fs.StringVar(&regime, "tax-regime", "", "")
		fs.StringVar(&vat, "vat", "", "")
		fs.IntVar(&rateBps, "rate-bps", 0, "")
		fs.IntVar(&minTaxBps, "min-tax-bps", 0, "")
	case "period-remove":
		fs.StringVar(&client, "client", "", "")
		fs.StringVar(&from, "from", "", "")
	case "-h", "--help", "help":
		return command{}, flag.ErrHelp
	default:
		return command{}, usageError(fmt.Sprintf("неизвестная команда %q", args[0]))
	}
	if err := fs.Parse(args[1:]); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return command{}, flag.ErrHelp
		}
		return command{}, usageError(err.Error())
	}
	if len(fs.Args()) != 0 {
		return command{}, usageError("лишние аргументы")
	}
	if client == "" {
		return command{}, usageError("--client обязателен")
	}
	id, err := uuid.Parse(client)
	if err != nil {
		return command{}, usageError("--client должен быть UUID клиента")
	}
	cmd.client = id
	given := map[string]bool{}
	fs.Visit(func(f *flag.Flag) { given[f.Name] = true })
	parseVAT := func() (*clientprofile.VATChange, error) {
		switch vat {
		case "payer":
			return &clientprofile.VATChange{Payer: true}, nil
		case "not_payer":
			return &clientprofile.VATChange{}, nil
		case "unknown":
			return &clientprofile.VATChange{Unknown: true}, nil
		}
		return nil, usageError("--vat: payer, not_payer или unknown")
	}
	if cmd.name == "period-set" || cmd.name == "period-remove" {
		if !given["from"] {
			return command{}, usageError("--from обязателен")
		}
		d, err := time.Parse("2006-01-02", from)
		if err != nil {
			return command{}, usageError("--from: дата вида ГГГГ-ММ-ДД")
		}
		cmd.periodFrom = d
	}
	if cmd.name == "period-set" {
		if !given["tax-regime"] {
			return command{}, usageError("--tax-regime обязателен")
		}
		p := clientprofile.PeriodChange{From: cmd.periodFrom, Regime: regime, RateBps: rateBps, MinTaxBps: minTaxBps}
		// Явность ставки: у поддерживаемого режима её нужно назвать, умолчаний нет.
		if clientprofile.SupportedTaxRegime(regime) && !given["rate-bps"] {
			return command{}, usageError("--rate-bps обязателен для этого режима: умолчания нет")
		}
		if regime == models.TaxRegimeUSNIncomeExpense && !given["min-tax-bps"] {
			return command{}, usageError("--min-tax-bps обязателен для «доходы минус расходы»")
		}
		if given["vat"] {
			v, err := parseVAT()
			if err != nil {
				return command{}, err
			}
			p.VAT = v
		}
		if err := p.Validate(); err != nil {
			return command{}, usageError(err.Error())
		}
		cmd.period = p
	}
	if cmd.name == "set" {
		if given["kind"] {
			cmd.change.BusinessKind = &kind
		}
		if given["tax-regime"] {
			cmd.change.TaxRegime = &regime
		}
		if given["accounting"] {
			cmd.change.AccountingMethod = &accounting
		}
		if given["rate-bps"] {
			cmd.change.RateBps = &rateBps
		}
		if given["min-tax-bps"] {
			cmd.change.MinTaxBps = &minTaxBps
		}
		if given["vat"] {
			v, err := parseVAT()
			if err != nil {
				return command{}, err
			}
			cmd.change.VAT = v
		}
		if given["staff"] {
			switch staff {
			case "yes":
				cmd.change.Staff = &clientprofile.StaffChange{Has: true}
			case "no":
				cmd.change.Staff = &clientprofile.StaffChange{}
			case "unknown":
				cmd.change.Staff = &clientprofile.StaffChange{Unknown: true}
			default:
				return command{}, usageError("--staff: yes, no или unknown")
			}
		}
		if cmd.change == (clientprofile.Change{}) {
			return command{}, usageError("set: укажите хотя бы одно поле")
		}
		if err := cmd.change.Validate(); err != nil {
			return command{}, usageError(err.Error())
		}
	}
	return cmd, nil
}

// run выполняет команду и возвращает код возврата. База открывается только для верно набранной команды.
func run(args []string, out, errOut io.Writer, connect connectFunc) int {
	cmd, err := parseArgs(args)
	if errors.Is(err, flag.ErrHelp) {
		_, _ = fmt.Fprint(out, usage)
		return 0
	}
	if err != nil {
		_, _ = fmt.Fprintf(errOut, "Ошибка: %v\n\n%s", err, usage)
		return 2
	}
	gdb, target, err := connect()
	if err != nil {
		var safe safeError
		if errors.As(err, &safe) {
			_, _ = fmt.Fprintf(errOut, "Ошибка: %s\n", safe)
		} else {
			_, _ = fmt.Fprintln(errOut, "Ошибка: не удалось подключиться к базе")
		}
		return 1
	}
	_, _ = fmt.Fprintf(out, "Работаю на: %s\n", target)

	ctx, cancel := context.WithTimeout(context.Background(), operationTimeout)
	defer cancel()
	quiet := gdb.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).WithContext(ctx)

	code, err := execute(quiet, cmd, out, errOut)
	if err != nil {
		reportDBError(errOut, err)
		return 1
	}
	return code
}

func execute(gdb *gorm.DB, cmd command, out, errOut io.Writer) (int, error) {
	var name string
	if err := gdb.Model(&models.Client{}).Select("name").Where("id = ?", cmd.client).Limit(1).Scan(&name).Error; err != nil {
		return 0, err
	}
	var prof clientprofile.Profile
	var err error
	switch cmd.name {
	case "show":
		var n int64
		if err := gdb.Model(&models.Client{}).Where("id = ?", cmd.client).Count(&n).Error; err != nil {
			return 0, err
		}
		if n == 0 {
			_, _ = fmt.Fprintln(errOut, "Клиент с таким id не найден.")
			return 1, nil
		}
		prof, err = clientprofile.Get(gdb, cmd.client)
	case "set":
		prof, err = clientprofile.Set(gdb, cmd.client, cmd.change)
	case "period-set":
		if err = clientprofile.SetPeriod(gdb, cmd.client, cmd.period); err == nil {
			prof, err = clientprofile.Get(gdb, cmd.client)
		}
	case "period-remove":
		if err = clientprofile.RemovePeriod(gdb, cmd.client, cmd.periodFrom); err == nil {
			prof, err = clientprofile.Get(gdb, cmd.client)
		}
	}
	if errors.Is(err, clientprofile.ErrClientNotFound) {
		_, _ = fmt.Fprintln(errOut, "Клиент с таким id не найден. Ничего не изменено.")
		return 1, nil
	}
	if errors.Is(err, clientprofile.ErrRateRequired) || errors.Is(err, clientprofile.ErrNoBaseProfile) || errors.Is(err, clientprofile.ErrPeriodNotFound) {
		_, _ = fmt.Fprintf(errOut, "Отказ: %v. Ничего не изменено.\n", err)
		return 1, nil
	}
	var objectChange tax.ObjectChangeError
	if errors.As(err, &objectChange) {
		_, _ = fmt.Fprintf(errOut, "Отказ: объект налогообложения нельзя менять внутри года (%d): за налоговый период он один (НК РФ, ст. 346.14, п. 2). Начните новый режим с 1 января. Ничего не изменено.\n", objectChange.Year)
		return 1, nil
	}
	var invalid clientprofile.ErrInvalid
	if errors.As(err, &invalid) {
		_, _ = fmt.Fprintf(errOut, "Отказ: %v. Ничего не изменено.\n", err)
		return 1, nil
	}
	if err != nil {
		return 0, err
	}
	_, _ = fmt.Fprintf(out, "Клиент: %s (%s)\n", accounts.Sanitize(name), cmd.client)
	printProfile(out, prof)
	periods, err := clientprofile.ListPeriods(gdb, cmd.client)
	if err != nil {
		return 0, err
	}
	printPeriods(out, periods)
	return 0, nil
}

func orUnset(v string) string {
	if v == "" {
		return "не задано"
	}
	return v
}

func printProfile(out io.Writer, p clientprofile.Profile) {
	_, _ = fmt.Fprintf(out, "Вид бизнеса: %s\n", orUnset(p.BusinessKind))
	_, _ = fmt.Fprintf(out, "Налоговый режим: %s\n", orUnset(p.TaxRegime))
	vat := "неизвестно"
	if p.VATPayer != nil {
		vat = map[bool]string{true: "плательщик", false: "не плательщик"}[*p.VATPayer]
	}
	_, _ = fmt.Fprintf(out, "НДС: %s\n", vat)
	_, _ = fmt.Fprintf(out, "Метод учёта: %s\n", orUnset(p.AccountingMethod))
	staff := "не задано"
	if p.HasStaff != nil {
		staff = map[bool]string{true: "есть", false: "отметки нет"}[*p.HasStaff]
	}
	_, _ = fmt.Fprintf(out, "Штат: %s\n", staff)
	if p.TaxRegime != "" && !clientprofile.SupportedTaxRegime(p.TaxRegime) {
		_, _ = fmt.Fprintln(out, "Режим не поддерживается расчётом: блок «Налоги» клиенту не показывается.")
	}
	if !clientprofile.StoresApplicable(p.BusinessKind) {
		_, _ = fmt.Fprintln(out, "У этого вида бизнеса магазинов нет: экраны «Магазины» и фильтр магазина клиенту не показываются.")
	}
}

// printPeriods печатает изменения налоговых условий «с даты»: ставки в базисных пунктах, как их задавали.
func printPeriods(out io.Writer, periods []models.TaxProfilePeriod) {
	for _, p := range periods {
		vat := "неизвестно"
		if p.VATPayer != nil {
			vat = map[bool]string{true: "плательщик", false: "не плательщик"}[*p.VATPayer]
		}
		_, _ = fmt.Fprintf(out, "С %s: режим %s, ставка %d б.п., минимальный налог %d б.п., НДС: %s\n",
			p.ValidFrom.Format("2006-01-02"), p.Regime, p.RateBps, p.MinTaxBps, vat)
	}
}

// reportDBError печатает ошибку базы без её текста: в нём могут быть значения запроса и параметры подключения.
func reportDBError(w io.Writer, err error) {
	var pgErr *pgconn.PgError
	switch {
	case errors.As(err, &pgErr) && (pgErr.Code == "42P01" || pgErr.Code == "42703"):
		_, _ = fmt.Fprintln(w, "Схема базы устарела (нет таблицы client_profiles): clientprofile схему не меняет. Обновите её запуском сервера или issuecode и повторите.")
	case errors.As(err, &pgErr):
		_, _ = fmt.Fprintf(w, "Ошибка базы данных, SQLSTATE %s.\n", pgErr.Code)
	case errors.Is(err, context.DeadlineExceeded):
		_, _ = fmt.Fprintln(w, "Ошибка базы данных: превышено время ожидания.")
	default:
		_, _ = fmt.Fprintln(w, "Ошибка базы данных.")
	}
}
