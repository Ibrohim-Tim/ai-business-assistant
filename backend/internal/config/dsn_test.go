package config

import "testing"

// LoadDatabaseDSN читает только DATABASE_URL: pepper и настройки модели ему не нужны.
func TestLoadDatabaseDSN(t *testing.T) {
	t.Setenv("AUTH_HASH_PEPPER", "")
	t.Setenv("DATABASE_URL", "  "+testDSN+"  ")
	got, err := LoadDatabaseDSN()
	if err != nil || got != testDSN {
		t.Fatalf("DSN %q, ошибка %v", got, err)
	}
}

func TestLoadDatabaseDSNRequiresTheVariable(t *testing.T) {
	for _, v := range []string{"", "   "} {
		t.Setenv("DATABASE_URL", v)
		got, err := LoadDatabaseDSN()
		if err == nil || got != "" {
			t.Fatalf("значение %q принято: %q", v, got)
		}
		if err.Error() != wantDatabaseURLError {
			t.Errorf("текст ошибки: %q", err.Error())
		}
	}
}
