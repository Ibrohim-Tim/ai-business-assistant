package config

import (
	"errors"
	"os"
	"strconv"
	"time"

	"github.com/joho/godotenv"
)

const minPepperLength = 32

type Config struct {
	DatabaseDSN    string
	Port           string
	AuthHashPepper string
	AuthTokenTTL   time.Duration
}

// Load читает .env (если есть) и переменные окружения. Возвращает ошибку,
// если AUTH_HASH_PEPPER пустой или короче 32 символов — короткий/пустой
// pepper обесценивает защиту хэшей кода и токена от офлайн-перебора при
// утечке БД, поэтому дефолт или мягкое предупреждение здесь неуместны.
func Load() (Config, error) {
	_ = godotenv.Load()

	pepper := os.Getenv("AUTH_HASH_PEPPER")
	if len(pepper) < minPepperLength {
		return Config{}, errors.New("AUTH_HASH_PEPPER не задан или короче 32 символов")
	}

	ttlDays := 90
	if raw := os.Getenv("AUTH_TOKEN_TTL_DAYS"); raw != "" {
		parsed, err := strconv.Atoi(raw)
		if err != nil || parsed <= 0 {
			return Config{}, errors.New("AUTH_TOKEN_TTL_DAYS должен быть положительным целым числом")
		}
		ttlDays = parsed
	}

	dsn := os.Getenv("DATABASE_URL")
	if dsn == "" {
		dsn = "host=127.0.0.1 user=assistant password=dev_password dbname=assistant port=5432 sslmode=disable"
	}

	port := os.Getenv("PORT")
	if port == "" {
		port = "8080"
	}

	return Config{
		DatabaseDSN:    dsn,
		Port:           port,
		AuthHashPepper: pepper,
		AuthTokenTTL:   time.Duration(ttlDays) * 24 * time.Hour,
	}, nil
}
