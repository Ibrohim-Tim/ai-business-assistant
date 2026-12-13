package config

import (
	"assistant-backend/internal/forecast"
	"testing"
)

func TestForecastMultipliersConfig(t *testing.T) {
	for _, test := range []struct {
		raw  string
		want forecast.Multipliers
	}{
		{"", forecast.Multipliers{800, 1000, 1200}},
		{"0.1, 1.375, 3", forecast.Multipliers{100, 1375, 3000}},
	} {
		if got, err := loadForecastMultipliers(test.raw); err != nil || got != test.want {
			t.Fatalf("%q: %v, %v", test.raw, got, err)
		}
	}
	for _, raw := range []string{"1,2", "NaN,1,2", "0.01,1,2", "1,2,3.1", "1,2,1.5", "0.9999,1,2"} {
		if _, err := loadForecastMultipliers(raw); err == nil {
			t.Fatalf("accepted %q", raw)
		}
	}
}
