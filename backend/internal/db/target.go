package db

import (
	"errors"
	"fmt"
	"net"
	"strconv"

	"github.com/jackc/pgx/v5/pgconn"
)

// Target — база, на которой работает служебная команда; только то, что безопасно печатать: адрес и имя базы,
// без пользователя и пароля.
type Target struct {
	Host     string
	Port     uint16
	Database string
}

func (t Target) String() string {
	return fmt.Sprintf("база %q на %s", t.Database, net.JoinHostPort(t.Host, strconv.Itoa(int(t.Port))))
}

// ErrParseDSN — единственная ошибка разбора DSN: её текст не содержит ничего из строки подключения.
var ErrParseDSN = errors.New("не удалось разобрать DATABASE_URL (значение и причина не показываются, чтобы не вывести пароль)")

// TargetOf разбирает DSN и оставляет host, port и имя базы. Пользователь и пароль нигде не сохраняются и не
// печатаются; при любой ошибке разбора возвращается ErrParseDSN без подробностей.
func TargetOf(dsn string) (Target, error) {
	cfg, err := pgconn.ParseConfig(dsn)
	if err != nil {
		return Target{}, ErrParseDSN
	}
	return Target{Host: cfg.Host, Port: cfg.Port, Database: cfg.Database}, nil
}
