// seeddemo — CLI, который записывает в базу синтетический демо-датасет
// виртуального клиента (см. internal/demodata и ТЗ, порядок разработки,
// шаг 3). Пишет в базу из DATABASE_URL, а не в тестовую.
//
// Без --reset команда не трогает клиента, у которого уже есть данные, и
// явно отказывается. С --reset данные демо-клиента пересоздаются (вместе с разбивкой по магазинам); коды
// активации и токены при этом не сбрасываются. С --enrich у существующего демо-клиента добавляется недостающее (налоговый профиль,
// магазины с долями продаж и расходов), ничего не удаляется и не дублируется, повторный запуск ничего не меняет (internal/demoenrich).
// После первой записи и после --reset разбивка добавляется сразу. Код активации выдаётся отдельно:
// issuecode --client <uuid> --label директор --code-fd 3 (клиента по имени issuecode не выбирает и сам не создаёт).
package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"os"

	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
	"assistant-backend/internal/demodata"
	"assistant-backend/internal/demoenrich"
)

func main() {
	reset := flag.Bool("reset", false, "пересоздать данные демо-клиента, если они уже есть")
	enrich := flag.Bool("enrich", false, "добавить у существующего демо-клиента недостающее (налоговый профиль, магазины), ничего не удаляя")
	allowRemote := flag.Bool("allow-remote", false, "разрешить запись в базу на нелокальном хосте")
	flag.Parse()
	if *enrich && *reset {
		log.Fatal("--enrich и --reset вместе не используются: --reset сам пересоздаёт данные вместе с разбивкой")
	}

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

	if *enrich {
		rep, err := demoenrich.Enrich(gormDB)
		if err != nil {
			log.Fatalf("дополнение демо-клиента: %v", err)
		}
		printEnrich(os.Stdout, rep)
		printProfile(os.Stdout, rep)
		printBreakdown(os.Stdout, rep)
		printMargin(os.Stdout, rep)
		return
	}

	counts, err := demodata.Seed(gormDB, demodata.Generate(), *reset)
	if errors.Is(err, demodata.ErrDataExists) {
		fmt.Fprintf(os.Stderr,
			"У демо-клиента %q уже есть данные (%s).\nНичего не изменено. Чтобы пересоздать датасет, запустите с --reset; чтобы только добавить недостающее — с --enrich.\n",
			demodata.ClientName, counts)
		os.Exit(1)
	}
	if err != nil {
		log.Fatalf("запись демо-данных: %v", err)
	}

	fmt.Printf("Демо-датасет записан для клиента %q.\n", demodata.ClientName)
	fmt.Printf("Строк: %s\n", counts)
	rep, err := demoenrich.Enrich(gormDB)
	if err != nil {
		log.Fatalf("дополнение демо-клиента (данные записаны, повторить: seeddemo --enrich): %v", err)
	}
	printEnrich(os.Stdout, rep)
	printProfile(os.Stdout, rep)
	printBreakdown(os.Stdout, rep)
	printMargin(os.Stdout, rep)
	fmt.Printf("«Сегодня» датасета: %s (данные до этой даты).\n", demodata.AnchorToday.Format("2006-01-02"))
	fmt.Printf("Код активации выдаётся отдельно, по id клиента (issuecode --client <uuid>); id демо-клиента %q: app/README.md, «Выдача кода активации».\n", demodata.ClientName)
}

// printProfile — отдельная строка про профиль клиента (строку про налоговый профиль и разбивку не меняет).
func printProfile(w io.Writer, rep demoenrich.Report) {
	state := "уже был"
	if rep.ClientProfileAdded {
		state = "добавлен"
	}
	_, _ = fmt.Fprintf(w, "Профиль клиента: %s.\n", state)
}

func printEnrich(w io.Writer, rep demoenrich.Report) {
	tax, split := "уже был", "уже есть"
	if rep.TaxProfileAdded {
		tax = "добавлен"
	}
	if rep.SplitAdded {
		split = "построена"
	}
	_, _ = fmt.Fprintf(w, "Налоговый профиль: %s. Разбивка по магазинам: %s (магазинов: %d).\n", tax, split, rep.Stores)
}

// printMargin — отдельная строка про выдуманную свёртку продаж с себестоимостью (валовая прибыль).
func printMargin(w io.Writer, rep demoenrich.Report) {
	if rep.MarginDays > 0 {
		_, _ = fmt.Fprintf(w, "Свёртка продаж с себестоимостью (валовая прибыль): добавлена (дней магазинов: %d).\n", rep.MarginDays)
	} else {
		_, _ = fmt.Fprintln(w, "Свёртка продаж с себестоимостью (валовая прибыль): уже есть.")
	}
}

// printBreakdown — отдельная строка про состав остатка (строку про налоговый профиль и разбивку не меняет).
func printBreakdown(w io.Writer, rep demoenrich.Report) {
	if rep.BreakdownRows > 0 {
		_, _ = fmt.Fprintf(w, "Состав остатка (счёт и деньги в пути): добавлен у %d дней.\n", rep.BreakdownRows)
	} else {
		_, _ = fmt.Fprintln(w, "Состав остатка (счёт и деньги в пути): уже есть.")
	}
}
