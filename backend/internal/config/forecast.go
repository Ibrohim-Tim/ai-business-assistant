package config

import (
	"errors"
	"math"
	"strconv"
	"strings"

	"assistant-backend/internal/forecast"
)

func loadForecastMultipliers(raw string) (forecast.Multipliers, error) {
	if strings.TrimSpace(raw) == "" {
		return forecast.DefaultMultipliers(), nil
	}
	parts := strings.Split(raw, ",")
	var m forecast.Multipliers
	errInvalid := errors.New("FORECAST_MULTIPLIERS: укажите три множителя в порядке возрастания от 0.1 до 3.0 (до трёх знаков после точки)")
	if len(parts) != len(m) {
		return m, errInvalid
	}
	for i, part := range parts {
		v, err := strconv.ParseFloat(strings.TrimSpace(part), 64)
		scaled := math.Round(v * 1000)
		if err != nil || math.IsNaN(v) || v < 0.1 || v > 3 || math.Abs(v*1000-scaled) > 1e-8 {
			return m, errInvalid
		}
		m[i] = int64(scaled)
	}
	if !m.Valid() {
		return m, errInvalid
	}
	return m, nil
}
