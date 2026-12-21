// dbidentity — роль базы данных (dev, pilot, rehearsal, prod), записанная в самой базе (internal/dbidentity, docs/design/real-client-loader.md).
//
//	dbidentity show
//	dbidentity init --role ROLE --confirm-db ИМЯ_БАЗЫ
//
// Работает с базой из DATABASE_URL. init пишет роль только пустой базе и только если --confirm-db совпадает с реальным именем базы (защита от
// записи в другую базу из-за забытой переменной); у базы с ролью другую роль команда не ставит. Коды возврата: 0 готово, 1 отказ, 2 ошибка запуска.
package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"os"

	"gorm.io/gorm"

	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
	"assistant-backend/internal/dbidentity"
	"assistant-backend/internal/models"
)

func main() { os.Exit(run(os.Args[1:], os.Stdout, os.Stderr)) }

func say(w io.Writer, format string, a ...any) { _, _ = fmt.Fprintf(w, format, a...) }

func run(args []string, out, errOut io.Writer) int {
	if len(args) == 0 || (args[0] != "show" && args[0] != "init") {
		say(errOut, "использование: dbidentity show | dbidentity init --role ROLE --confirm-db ИМЯ_БАЗЫ\n")
		return 2
	}
	fs := flag.NewFlagSet(args[0], flag.ContinueOnError)
	fs.SetOutput(errOut)
	role := fs.String("role", "", "роль базы: dev, pilot, rehearsal, prod (только init)")
	confirm := fs.String("confirm-db", "", "имя базы, в которую пишется роль (только init)")
	if err := fs.Parse(args[1:]); err != nil {
		return 2
	}
	cfg, err := config.Load()
	if err != nil {
		say(errOut, "конфигурация: %v\n", err)
		return 2
	}
	target, err := db.TargetOf(cfg.DatabaseDSN)
	if err != nil {
		say(errOut, "%v\n", err)
		return 2
	}
	gormDB, err := db.Connect(cfg.DatabaseDSN)
	if err != nil {
		say(errOut, "не удалось подключиться к базе\n")
		return 2
	}
	if err := db.Migrate(gormDB); err != nil {
		say(errOut, "миграции не выполнены\n")
		return 2
	}
	say(out, "%s\n", target)
	return execute(gormDB, target.Database, args[0], *role, *confirm, out, errOut)
}

// execute — сама команда на подключённой базе; отделена от разбора конфигурации ради тестов.
func execute(gormDB *gorm.DB, database, command, role, confirm string, out, errOut io.Writer) int {
	switch command {
	case "show":
		have, err := dbidentity.Read(gormDB)
		if errors.Is(err, dbidentity.ErrNoIdentity) {
			say(out, "Роль базы: не записана\n")
			return 0
		}
		if err != nil {
			say(errOut, "чтение роли: %v\n", err)
			return 2
		}
		say(out, "Роль базы: %s\n", have)
		return 0
	}
	if confirm != database {
		say(errOut, "отказ: --confirm-db должен совпасть с именем базы %q. Ничего не изменено.\n", database)
		return 1
	}
	created, err := dbidentity.Init(gormDB, role)
	switch {
	case errors.Is(err, dbidentity.ErrBadRole):
		say(errOut, "отказ: роль из списка %v. Ничего не изменено.\n", models.DBRoles)
		return 1
	case errors.Is(err, dbidentity.ErrRoleConflict):
		say(errOut, "отказ: %v. Ничего не изменено.\n", err)
		return 1
	case err != nil:
		say(errOut, "запись роли: %v\n", err)
		return 2
	}
	if created {
		say(out, "Роль базы записана: %s\n", role)
	} else {
		say(out, "Роль базы уже была: %s. Ничего не изменено.\n", role)
	}
	return 0
}
