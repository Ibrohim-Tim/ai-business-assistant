// seeddemo — CLI, который записывает в базу синтетический демо-датасет
// виртуального клиента (см. internal/demodata и ТЗ, порядок разработки,
// шаг 3). Пишет в базу из DATABASE_URL, а не в тестовую.
//
// Без --reset команда не трогает клиента, у которого уже есть данные, и
// явно отказывается. С --reset данные демо-клиента пересоздаются; коды
// активации и токены при этом не сбрасываются. Код активации выдаётся отдельно:
// issuecode --client <uuid> --label директор --code-fd 3 (клиента по имени issuecode не выбирает и сам не создаёт).
package main

import (
	"errors"
	"flag"
	"fmt"
	"log"
	"os"

	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
	"assistant-backend/internal/demodata"
)

func main() {
	reset := flag.Bool("reset", false, "пересоздать данные демо-клиента, если они уже есть")
	allowRemote := flag.Bool("allow-remote", false, "разрешить запись в базу на нелокальном хосте")
	flag.Parse()

	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("конфигурация: %v", err)
	}

	host, dbname, err := demodata.CheckTarget(cfg.DatabaseDSN, *allowRemote)
	if err != nil {
		log.Fatalf("отказ: %v", err)
	}
	fmt.Printf("База: host=%s dbname=%s\n", host, dbname)

	gormDB, err := db.Connect(cfg.DatabaseDSN)
	if err != nil {
		log.Fatalf("не удалось подключиться к базе: %v", err)
	}
	if err := db.Migrate(gormDB); err != nil {
		log.Fatalf("не удалось выполнить миграции: %v", err)
	}

	counts, err := demodata.Seed(gormDB, demodata.Generate(), *reset)
	if errors.Is(err, demodata.ErrDataExists) {
		fmt.Fprintf(os.Stderr,
			"У демо-клиента %q уже есть данные (%s).\nНичего не изменено. Чтобы пересоздать датасет, запустите с --reset.\n",
			demodata.ClientName, counts)
		os.Exit(1)
	}
	if err != nil {
		log.Fatalf("запись демо-данных: %v", err)
	}

	fmt.Printf("Демо-датасет записан для клиента %q.\n", demodata.ClientName)
	fmt.Printf("Строк: %s\n", counts)
	fmt.Printf("«Сегодня» датасета: %s (данные до этой даты).\n", demodata.AnchorToday.Format("2006-01-02"))
	fmt.Printf("Код активации выдаётся отдельно, по id клиента (issuecode --client <uuid>); id демо-клиента %q: app/README.md, «Выдача кода активации».\n", demodata.ClientName)
}
