package main

import (
	"context"
	"log"
	"net"
	"os"
	"os/signal"
	"syscall"

	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
	"assistant-backend/internal/llm"
	"assistant-backend/internal/router"
	"assistant-backend/internal/server"
)

func main() {
	os.Exit(run())
}

// run — весь запуск; код возврата: 0 — штатная остановка по SIGINT/SIGTERM, 1 — ошибка запуска или остановки (в том числе
// когда начатые запросы не успели завершиться за server.ShutdownTimeout). log.Fatal здесь не используется: он выходит
// мимо отложенных вызовов и не закрыл бы базу.
func run() int {
	cfg, err := config.Load()
	if err != nil {
		log.Printf("конфигурация: %v", err)
		return 1
	}

	// Настройка модели проверяется на старте: ошибка в адресе или схеме не должна
	// всплыть только на первом запросе. Сам формулировщик создаёт роутер из той же
	// конфигурации; здесь фиксируем режим в логе.
	formulator, err := llm.FromConfig(cfg.LLM)
	if err != nil {
		log.Printf("LLM: %v", err)
		return 1
	}
	if formulator == nil {
		log.Print("LLM: режим «только шаблоны»")
	} else {
		log.Printf("LLM: %v", cfg.LLM) // печатается без ключа
	}

	gormDB, err := db.Connect(cfg.DatabaseDSN)
	if err != nil {
		log.Printf("не удалось подключиться к базе: %v", err)
		return 1
	}
	closeDB := func() error {
		sqlDB, err := gormDB.DB()
		if err != nil {
			return err
		}
		return sqlDB.Close()
	}

	if err := db.Migrate(gormDB); err != nil {
		log.Printf("не удалось выполнить миграции: %v", err)
		_ = closeDB()
		return 1
	}

	r := router.New(gormDB, cfg)
	srv := server.New(r, cfg.Addr())
	ln, err := net.Listen("tcp", cfg.Addr())
	if err != nil {
		log.Printf("не удалось занять адрес %s: %v", cfg.Addr(), err)
		_ = closeDB()
		return 1
	}

	// SIGINT и SIGTERM останавливают сервер аккуратно. После первого сигнала обработка возвращается системной: второй
	// Ctrl+C (или kill) завершает процесс сразу, если ждать окончания не хочется.
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	go func() { <-ctx.Done(); stop() }()

	if cfg.ListensBeyondLoopback() {
		log.Printf("сервер слушает %s: доступен не только с этого компьютера; перед выкладкой настройте доверенные прокси", cfg.Addr())
	} else {
		log.Printf("сервер слушает %s (только этот компьютер)", cfg.Addr())
	}
	if err := server.Serve(ctx, srv, ln, server.ShutdownTimeout, closeDB); err != nil {
		log.Printf("остановка с ошибкой: %v", err)
		return 1
	}
	log.Print("сервер остановлен")
	return 0
}
