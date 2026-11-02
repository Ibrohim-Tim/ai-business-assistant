// migratelegacy — ВРЕМЕННАЯ команда переноса рабочей базы со старой схемы входа (AccessCode, токены без
// скользящего срока) на коды активации. После миграции dev-базы удалить её вместе с db.PrepareLegacy и
// вызовом PrepareLegacy в testutil.NewDB.
//
// Всегда печатает, на какой базе работает: host:port и имя базы из DATABASE_URL (без пользователя и
// пароля; текст ошибки разбора DSN не показывается, чтобы в вывод не попал пароль).
//
// Без --apply только считает и печатает, что будет удалено (сухой прогон), и ничего не меняет. С --apply
// в одной транзакции удаляет строки старых токенов и таблицу access_codes, но только вместе с
// --db <имя базы>, точно совпадающим с реальным именем: без флага или при несовпадении команда ничего не
// меняет и завершается с ошибкой. Указанный --db проверяется и без --apply (опечатка заметна сразу).
// Перед --apply сделайте pg_dump (каталог 700, файл 600, вне репозитория).
package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"net"
	"os"
	"strconv"

	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"

	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
)

// Target — база, на которой работает команда; только то, что безопасно печатать.
type Target struct {
	Host     string
	Port     uint16
	Database string
}

func (t Target) String() string {
	return fmt.Sprintf("база %q на %s", t.Database, net.JoinHostPort(t.Host, strconv.Itoa(int(t.Port))))
}

// errParseDSN — единственная ошибка разбора DSN: её текст не содержит ничего из строки подключения.
var errParseDSN = errors.New("не удалось разобрать DATABASE_URL (значение и причина не показываются, чтобы не вывести пароль)")

// targetOf разбирает DSN и оставляет host, port и имя базы. Пользователь и пароль нигде не сохраняются и не
// печатаются; при любой ошибке разбора возвращается errParseDSN без подробностей.
func targetOf(dsn string) (Target, error) {
	cfg, err := pgconn.ParseConfig(dsn)
	if err != nil {
		return Target{}, errParseDSN
	}
	return Target{Host: cfg.Host, Port: cfg.Port, Database: cfg.Database}, nil
}

func main() {
	apply := flag.Bool("apply", false, "выполнить удаление (по умолчанию только сухой прогон)")
	confirmDB := flag.String("db", "", "имя базы для подтверждения; обязательно с --apply и должно точно совпасть с реальным")
	flag.Parse()

	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("конфигурация: %v", err)
	}
	target, err := targetOf(cfg.DatabaseDSN)
	if err != nil {
		log.Fatal(err)
	}
	gormDB, err := db.Connect(cfg.DatabaseDSN)
	if err != nil {
		log.Fatalf("не удалось подключиться к базе (%s)", target)
	}
	if err := run(gormDB, target, *apply, *confirmDB, os.Stdout); err != nil {
		log.Fatalf("migratelegacy: %v", err)
	}
}

// run печатает базу и найденное в старой схеме и, если apply, удаляет его. Защита от удаления не на той
// базе проверяется до любого обращения к данным.
func run(gormDB *gorm.DB, target Target, apply bool, confirmDB string, out io.Writer) error {
	fmt.Fprintf(out, "Работаю на: %s\n", target)
	if confirmDB != "" && confirmDB != target.Database {
		return fmt.Errorf("--db %q не совпадает с реальной базой %q: ничего не изменено", confirmDB, target.Database)
	}
	if apply && confirmDB == "" {
		return errors.New("--apply требует --db <имя базы> (имя из строки «Работаю на»): ничего не изменено")
	}

	report, err := db.InspectLegacy(gormDB)
	if err != nil {
		return err
	}
	describe(out, report)
	if report.Empty() {
		fmt.Fprintln(out, "Старой схемы нет, делать нечего.")
		return nil
	}
	if !apply {
		fmt.Fprintln(out, "Сухой прогон: ничего не изменено. Для удаления запустите с --apply --db <имя базы>.")
		return nil
	}
	if _, err := db.PrepareLegacy(gormDB); err != nil {
		return err
	}
	fmt.Fprintln(out, "Готово: старые токены и таблица access_codes удалены.")
	return nil
}

func describe(out io.Writer, r db.LegacyReport) {
	if r.AccessCodesTable {
		fmt.Fprintf(out, "access_codes: таблица будет удалена, строк %d\n", r.AccessCodes)
	} else {
		fmt.Fprintln(out, "access_codes: таблицы нет")
	}
	if r.LegacyTokensTable {
		fmt.Fprintf(out, "auth_tokens: старой формы, будут удалены все строки: %d\n", r.LegacyTokens)
	} else {
		fmt.Fprintln(out, "auth_tokens: удалять нечего (таблицы нет или она уже новой формы)")
	}
}
