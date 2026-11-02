package config

import "testing"

func TestAuthTokenTTLDays(t *testing.T) {
	cases := []struct {
		name, value string
		wantDays    int
		wantErr     bool
	}{
		{"по умолчанию 90", "", 90, false},
		{"один день", "1", 1, false},
		{"90", "90", 90, false},
		{"ровно потолок 365", "365", 365, false},
		{"потолок плюс день", "366", 0, true},
		{"намного больше", "36500", 0, true},
		{"ноль", "0", 0, true},
		{"отрицательное", "-5", 0, true},
		{"не число", "много", 0, true},
		{"дробное", "90.5", 0, true},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			setEnv(t, nil)
			t.Setenv("AUTH_TOKEN_TTL_DAYS", c.value)
			cfg, err := Load()
			if (err != nil) != c.wantErr {
				t.Fatalf("ошибка %v, ожидалась ошибка: %v", err, c.wantErr)
			}
			if c.wantErr {
				if cfg != (Config{}) {
					t.Errorf("при ошибке должна вернуться нулевая конфигурация: %+v", cfg)
				}
				return
			}
			if got := int(cfg.AuthTokenTTL.Hours() / 24); got != c.wantDays {
				t.Errorf("срок %d суток, ожидалось %d", got, c.wantDays)
			}
		})
	}
	if MaxAuthTokenLifetimeDays != 365 {
		t.Errorf("MaxAuthTokenLifetimeDays = %d, по ТЗ 365", MaxAuthTokenLifetimeDays)
	}
}
