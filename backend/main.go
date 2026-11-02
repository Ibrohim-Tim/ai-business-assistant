package main

import (
	"log"

	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
	"assistant-backend/internal/llm"
	"assistant-backend/internal/router"
)

func main() {
	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("конфигурация: %v", err)
	}

	// Настройка модели проверяется на старте: ошибка в адресе или схеме не должна
	// всплыть только на первом запросе. Сам формулировщик создаёт роутер из той же
	// конфигурации; здесь фиксируем режим в логе.
	formulator, err := llm.FromConfig(cfg.LLM)
	if err != nil {
		log.Fatalf("LLM: %v", err)
	}
	if formulator == nil {
		log.Print("LLM: режим «только шаблоны»")
	} else {
		log.Printf("LLM: %v", cfg.LLM) // печатается без ключа
	}

	gormDB, err := db.Connect(cfg.DatabaseDSN)
	if err != nil {
		log.Fatalf("не удалось подключиться к базе: %v", err)
	}

	if err := db.Migrate(gormDB); err != nil {
		log.Fatalf("не удалось выполнить миграции: %v", err)
	}

	r := router.New(gormDB, cfg)
	if cfg.ListensBeyondLoopback() {
		log.Printf("сервер слушает %s: доступен не только с этого компьютера; перед выкладкой настройте доверенные прокси", cfg.Addr())
	} else {
		log.Printf("сервер слушает %s (только этот компьютер)", cfg.Addr())
	}
	if err := r.Run(cfg.Addr()); err != nil {
		log.Fatal(err)
	}
}
