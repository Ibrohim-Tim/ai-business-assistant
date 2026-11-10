// subscription — служебная команда саппорта: дата «подписка оплачена до» клиента (ТЗ, «Биллинг»: оплата вручную).
//
//	subscription show  --client <uuid>
//	subscription set   --client <uuid> --until YYYY-MM-DD
//	subscription clear --client <uuid>
//
// Статус считается по сегодняшней дате в Москве: в день paid_until подписка активна, со следующего дня истекла; пустое
// значение — «не оформлена» (none). Пока подписка не active, отчёты и ассистент отвечают 403 subscription_inactive.
//
// Команда пишет в базу из DATABASE_URL (set и clear) и поэтому запускается владельцем, не автоматически. Коды возврата:
// 0 — выполнено, 1 — ошибка или отказ (нет такого клиента, сбой базы), 2 — неверное использование. Схему базы она не
// мигрирует (как tokens): колонка paid_until появляется при старте сервера или запуске issuecode; без неё команда
// подскажет это и ничего не изменит. Не печатает хэши, коды, токены, пользователя и пароль подключения.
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
	"assistant-backend/internal/subscription"
)

const usage = `Использование: subscription <команда> --client <uuid> [параметры]

  show  --client <uuid>                      показать дату «оплачено до» и статус
  set   --client <uuid> --until YYYY-MM-DD   выставить дату (включительно: в этот день подписка ещё активна)
  clear --client <uuid>                      очистить дату (подписка «не оформлена»)

Сегодняшний день считается по Москве. Коды возврата: 0 — готово, 1 — ошибка или отказ, 2 — неверное использование.
`

// operationTimeout ограничивает всю работу команды с базой.
const operationTimeout = 30 * time.Second

// safeError — ошибка подключения, текст которой заведомо не содержит секретов; run печатает только такие.
type safeError string

func (e safeError) Error() string { return string(e) }

// connectFunc открывает базу и описывает её для печати. Её ошибки выводятся, только если это safeError.
type connectFunc func() (*gorm.DB, db.Target, error)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr, connectFromConfig, time.Now))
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
	name   string
	client uuid.UUID
	until  *subscription.Date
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
	var client, until string
	switch cmd.name {
	case "show", "clear":
		fs.StringVar(&client, "client", "", "")
	case "set":
		fs.StringVar(&client, "client", "", "")
		fs.StringVar(&until, "until", "", "")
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
	if cmd.name == "set" {
		if until == "" {
			return command{}, usageError("--until обязателен (YYYY-MM-DD)")
		}
		d, err := subscription.ParseDate(until)
		if err != nil {
			return command{}, usageError("--until: " + err.Error())
		}
		cmd.until = &d
	}
	return cmd, nil
}

// run выполняет команду и возвращает код возврата. База открывается только для верно набранной команды.
func run(args []string, out, errOut io.Writer, connect connectFunc, now func() time.Time) int {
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

	ctx, cancel := context.WithTimeout(context.Background(), operationTimeout)
	defer cancel()
	quiet := gdb.Session(&gorm.Session{Logger: logger.Default.LogMode(logger.Silent)}).WithContext(ctx)

	code, err := execute(quiet, cmd, out, errOut, now())
	if err != nil {
		reportDBError(errOut, err)
		return 1
	}
	return code
}

func show(d *subscription.Date) string {
	if d == nil {
		return "не задано"
	}
	return d.String()
}

func execute(gdb *gorm.DB, cmd command, out, errOut io.Writer, now time.Time) (int, error) {
	var res subscription.ClientSubscription
	var err error
	switch cmd.name {
	case "show":
		res, err = subscription.Get(gdb, cmd.client)
	case "set":
		res, err = subscription.Set(gdb, cmd.client, cmd.until)
	case "clear":
		res, err = subscription.Set(gdb, cmd.client, nil)
	}
	if errors.Is(err, subscription.ErrClientNotFound) {
		fmt.Fprintln(errOut, "Клиент с таким id не найден. Ничего не изменено.")
		return 1, nil
	}
	if err != nil {
		return 0, err
	}

	today := subscription.Today(now)
	status := subscription.StatusOf(res.After, today)
	fmt.Fprintf(out, "Клиент: %s (%s)\n", accounts.Sanitize(res.ClientName), cmd.client)
	if cmd.name != "show" {
		fmt.Fprintf(out, "Было: оплачено до %s\n", show(res.Before))
	}
	fmt.Fprintf(out, "Оплачено до: %s\n", show(res.After))
	fmt.Fprintf(out, "Сегодня (Москва): %s\n", today)
	fmt.Fprintf(out, "Статус: %s\n", status)
	if status != subscription.Active {
		fmt.Fprintln(out, "Подписка не активна: отчёты и ассистент отвечают 403 subscription_inactive, /v1/me и выход работают.")
	}
	return 0, nil
}

// reportDBError печатает ошибку базы без её текста: в нём могут быть значения запроса и параметры подключения.
func reportDBError(w io.Writer, err error) {
	var pgErr *pgconn.PgError
	switch {
	case errors.As(err, &pgErr) && (pgErr.Code == "42P01" || pgErr.Code == "42703"):
		fmt.Fprintln(w, "Схема базы устарела (нет колонки paid_until): subscription схему не меняет. Обновите её запуском сервера или issuecode и повторите.")
	case errors.As(err, &pgErr):
		fmt.Fprintf(w, "Ошибка базы данных, SQLSTATE %s.\n", pgErr.Code)
	case errors.Is(err, context.DeadlineExceeded):
		fmt.Fprintln(w, "Ошибка базы данных: превышено время ожидания.")
	default:
		fmt.Fprintln(w, "Ошибка базы данных.")
	}
}
