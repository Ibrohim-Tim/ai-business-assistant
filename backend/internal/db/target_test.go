package db_test

import (
	"strings"
	"testing"

	appdb "assistant-backend/internal/db"
)

// Выдуманные значения: настоящих паролей и имён баз в тестах нет.
const (
	targetPassword = "SYNTHETIC-pass-9f3c1"
	targetUser     = "synthetic_user"
)

func noTargetSecrets(t *testing.T, text string) {
	t.Helper()
	for _, secret := range []string{targetPassword, targetUser} {
		if strings.Contains(text, secret) {
			t.Errorf("в тексте есть %q: %s", secret, text)
		}
	}
}

func TestTargetOfKeepsOnlyHostPortAndDatabase(t *testing.T) {
	cases := []struct {
		name, dsn string
		want      appdb.Target
	}{
		{"пары ключ=значение", "host=db.example.test port=5433 user=" + targetUser + " password=" + targetPassword + " dbname=workdb sslmode=disable",
			appdb.Target{Host: "db.example.test", Port: 5433, Database: "workdb"}},
		{"порт по умолчанию", "host=h.example.test user=u password=" + targetPassword + " dbname=d", appdb.Target{Host: "h.example.test", Port: 5432, Database: "d"}},
		{"значение в кавычках", "host=h.example.test password='" + targetPassword + " with space' dbname='my db' port=5434", appdb.Target{Host: "h.example.test", Port: 5434, Database: "my db"}},
		{"URL", "postgres://" + targetUser + ":" + targetPassword + "@u.example.test:5435/urldb?sslmode=disable", appdb.Target{Host: "u.example.test", Port: 5435, Database: "urldb"}},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			got, err := appdb.TargetOf(c.dsn)
			if err != nil {
				t.Fatalf("TargetOf: %v", err)
			}
			if got != c.want {
				t.Errorf("получено %+v, ожидалось %+v", got, c.want)
			}
			noTargetSecrets(t, got.String())
		})
	}
	got, _ := appdb.TargetOf("host=db.example.test port=5433 user=u password=p dbname=workdb")
	if got.String() != `база "workdb" на db.example.test:5433` {
		t.Errorf("String() = %s", got.String())
	}
	v6, _ := appdb.TargetOf("host=::1 port=5432 dbname=d")
	if v6.String() != `база "d" на [::1]:5432` {
		t.Errorf("IPv6: %s", v6.String())
	}
}

// Ошибка разбора не показывает ничего из DSN: ни пароль, ни пользователя, ни причину.
func TestTargetOfErrorNeverShowsTheDSN(t *testing.T) {
	for _, dsn := range []string{
		"host=h password=" + targetPassword + " port=notaport dbname=d",
		"postgres://" + targetUser + ":" + targetPassword + "@h:badport/d",
		"password=" + targetPassword + " ===",
		"host=h password='" + targetPassword + " dbname=d",
		"postgres://" + targetUser + ":" + targetPassword + "@h/d?sslmode=bogus",
	} {
		_, err := appdb.TargetOf(dsn)
		if err == nil {
			t.Errorf("DSN %q разобран без ошибки", dsn)
			continue
		}
		if err != appdb.ErrParseDSN {
			t.Errorf("ошибка отличается от фиксированной: %v", err)
		}
		noTargetSecrets(t, err.Error())
	}
}
