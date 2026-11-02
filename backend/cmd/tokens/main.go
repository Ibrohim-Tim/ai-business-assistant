// tokens — служебная команда саппорта: токены устройств и неиспользованные коды активации клиентов.
//
//	tokens list [--client <uuid>]
//	tokens revoke <id токена>
//	tokens revoke --all --client <uuid> --confirm-name "<точное имя клиента>"
//	tokens codes [--client <uuid>]
//	tokens revoke-code <id кода>
//
// Коды возврата: 0 — выполнено или нечего делать (токен уже отозван или истёк), 1 — ошибка или отказ (нет такого
// id, код уже использован, подтверждение не совпало, сбой базы), 2 — неверное использование.
//
// Команда не печатает хэши, коды и токены и не показывает пользователя и пароль подключения: первой строкой
// выводится только база и host:port. Схему базы она не мигрирует (Migrate не вызывается). Все моменты — UTC.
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
	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
)

const usage = `Использование: tokens <команда> [параметры]

  list [--client <uuid>]                       токены (без --client — всех клиентов)
  revoke <id токена>                           отозвать один токен
  revoke --all --client <uuid> --confirm-name "<имя клиента>"
                                               отозвать все активные токены клиента
  codes [--client <uuid>]                      действующие неиспользованные коды
  revoke-code <id кода>                        отозвать неиспользованный код

Время в UTC. Коды возврата: 0 — готово или нечего делать, 1 — ошибка или отказ, 2 — неверное использование.
`

// operationTimeout ограничивает всю работу команды с базой (в том числе ожидание блокировки клиента).
const operationTimeout = 30 * time.Second

// safeError — ошибка подключения, текст которой заведомо не содержит секретов; run печатает только такие.
type safeError string

func (e safeError) Error() string { return string(e) }

// connectFunc открывает базу и описывает её для печати. Её ошибки выводятся, только если это safeError.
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
		// Текст ошибки драйвера не печатаем: в нём адрес и пользователь подключения.
		return nil, target, safeError("не удалось подключиться к базе (" + target.String() + ")")
	}
	return gdb, target, nil
}

// command — разобранные аргументы.
type command struct {
	name    string
	client  *uuid.UUID
	id      uuid.UUID
	all     bool
	confirm string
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
	var client string
	switch cmd.name {
	case "list", "codes":
		fs.StringVar(&client, "client", "", "")
	case "revoke":
		fs.BoolVar(&cmd.all, "all", false, "")
		fs.StringVar(&client, "client", "", "")
		fs.StringVar(&cmd.confirm, "confirm-name", "", "")
	case "revoke-code":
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
	if client != "" {
		id, err := uuid.Parse(client)
		if err != nil {
			return command{}, usageError("--client должен быть UUID клиента")
		}
		cmd.client = &id
	}

	rest := fs.Args()
	needID := cmd.name == "revoke-code" || (cmd.name == "revoke" && !cmd.all)
	switch {
	case needID && len(rest) != 1:
		return command{}, usageError("нужен ровно один id")
	case !needID && len(rest) != 0:
		return command{}, usageError("лишние аргументы: " + fmt.Sprint(len(rest)))
	}
	if needID {
		id, err := uuid.Parse(rest[0])
		if err != nil {
			return command{}, usageError("id должен быть UUID")
		}
		cmd.id = id
	}
	if cmd.name == "revoke" {
		switch {
		case cmd.all && cmd.client == nil:
			return command{}, usageError("--all требует --client <uuid>")
		case !cmd.all && (cmd.client != nil || cmd.confirm != ""):
			return command{}, usageError("--client и --confirm-name относятся только к revoke --all")
		}
	}
	return cmd, nil
}

// run выполняет команду и возвращает код возврата. База открывается только для верно набранной команды.
func run(args []string, out, errOut io.Writer, connect connectFunc) int {
	cmd, err := parseArgs(args)
	if errors.Is(err, flag.ErrHelp) {
		fmt.Fprint(out, usage)
		return 0
	}
	if err != nil {
		fmt.Fprintf(errOut, "Ошибка: %v\n\n%s", err, usage)
		return 2
	}

	gdb, target, err := connect()
	if err != nil {
		var safe safeError
		if errors.As(err, &safe) {
			fmt.Fprintf(errOut, "Ошибка: %s\n", safe)
		} else {
			fmt.Fprintln(errOut, "Ошибка: не удалось подключиться к базе")
		}
		return 1
	}
	fmt.Fprintf(out, "Работаю на: %s\n", target)

	// Беззвучный логгер GORM и общий таймаут на всю работу с базой.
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
	switch cmd.name {
	case "list":
		rows, err := accounts.ListTokens(gdb, cmd.client)
		if err != nil {
			return 0, err
		}
		accounts.PrintTokens(out, rows, cmd.client == nil)
	case "codes":
		rows, err := accounts.ListCodes(gdb, cmd.client)
		if err != nil {
			return 0, err
		}
		accounts.PrintCodes(out, rows, cmd.client == nil)
	case "revoke":
		if cmd.all {
			return revokeAll(gdb, cmd, out, errOut)
		}
		outcome, row, err := accounts.RevokeToken(gdb, cmd.id)
		if err != nil {
			return 0, err
		}
		accounts.PrintTokenRevocation(out, outcome, row)
		if outcome == accounts.TokenNotFound {
			return 1, nil
		}
	case "revoke-code":
		outcome, row, err := accounts.RevokeCode(gdb, cmd.id)
		if err != nil {
			return 0, err
		}
		accounts.PrintCodeRevocation(out, outcome, row)
		if outcome == accounts.CodeNotFound || outcome == accounts.CodeUsed {
			return 1, nil
		}
	}
	return 0, nil
}

func revokeAll(gdb *gorm.DB, cmd command, out, errOut io.Writer) (int, error) {
	plan, err := accounts.PlanRevokeAll(gdb, *cmd.client)
	if errors.Is(err, accounts.ErrClientNotFound) {
		fmt.Fprintln(errOut, "Клиент с таким id не найден. Ничего не изменено.")
		return 1, nil
	}
	if err != nil {
		return 0, err
	}
	if cmd.confirm == "" {
		accounts.PrintRevokeAllPlan(out, plan)
		fmt.Fprintln(errOut, "Подтверждение не передано. Ничего не изменено.")
		return 1, nil
	}
	res, err := accounts.RevokeAllTokens(gdb, *cmd.client, cmd.confirm)
	switch {
	case errors.Is(err, accounts.ErrConfirmMismatch):
		fmt.Fprintln(errOut, "Подтверждение не совпадает с именем клиента (сравнение точное: регистр и пробелы значимы). Ничего не изменено.")
		return 1, nil
	case errors.Is(err, accounts.ErrClientNotFound):
		fmt.Fprintln(errOut, "Клиент с таким id не найден. Ничего не изменено.")
		return 1, nil
	case err != nil:
		return 0, err
	}
	fmt.Fprintf(out, "Отозвано токенов: %d (клиент %q).\n", res.Revoked, accounts.Sanitize(res.ClientName))
	return 0, nil
}

// reportDBError печатает ошибку базы без её текста: в нём могут быть значения запроса и параметры подключения.
func reportDBError(w io.Writer, err error) {
	var pgErr *pgconn.PgError
	switch {
	case errors.As(err, &pgErr) && (pgErr.Code == "42P01" || pgErr.Code == "42703"):
		fmt.Fprintln(w, "Схема базы устарела (нет нужных таблиц или колонок): tokens схему не меняет. Обновите её запуском сервера или issuecode и повторите.")
	case errors.As(err, &pgErr):
		fmt.Fprintf(w, "Ошибка базы данных, SQLSTATE %s.\n", pgErr.Code)
	case errors.Is(err, context.DeadlineExceeded):
		fmt.Fprintln(w, "Ошибка базы данных: превышено время ожидания.")
	default:
		fmt.Fprintln(w, "Ошибка базы данных.")
	}
}
