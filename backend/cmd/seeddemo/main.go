// seeddemo — CLI, который записывает в базу синтетический демо-датасет
// виртуального клиента (см. internal/demodata и ТЗ, порядок разработки,
// шаг 3). Пишет в базу из DATABASE_URL, а не в тестовую.
//
// Без --reset команда не трогает клиента, у которого уже есть данные, и
// явно отказывается. С --reset данные демо-клиента пересоздаются (вместе с разбивкой по магазинам); коды
// активации и токены при этом не сбрасываются. С --enrich у существующего демо-клиента добавляется недостающее (налоговый профиль,
// магазины с долями продаж и расходов), ничего не удаляется и не дублируется, повторный запуск ничего не меняет (internal/demoenrich).
// С --sales-client создаётся (или дополняется) третий выдуманный демо-клиент: розница из двух магазинов с продажами из баз, закрытым месяцем и
// намеренными расхождениями с учётом для экранов «Магазины», «Контроль» и «Качество данных»; остальных клиентов команда не касается, повтор ничего не меняет.
// С --income-client создаётся (или дополняется) второй выдуманный демо-клиент на УСН «доходы» (экран «Налоги» без расходов и минимального
// налога); первого демо-клиента команда не касается, повтор ничего не меняет.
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
	incomeClient := flag.Bool("income-client", false, "создать или дополнить второго выдуманного демо-клиента на УСН «доходы» (первого не трогает)")
	salesClient := flag.Bool("sales-client", false, "создать или дополнить третьего выдуманного демо-клиента: розница из двух магазинов с продажами баз (первых двух не трогает)")
	allowRemote := flag.Bool("allow-remote", false, "разрешить запись в базу на нелокальном хосте")
	flag.Parse()
	if err := checkModes(*reset, *enrich, *incomeClient, *salesClient); err != nil {
		log.Fatal(err)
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

	if *salesClient {
		rep, err := demoenrich.SeedSalesClient(gormDB)
		if err != nil {
			log.Fatalf("третий демо-клиент: %v", err)
		}
		printSalesClient(os.Stdout, rep)
		return
	}

	if *incomeClient {
		rep, err := demoenrich.SeedIncomeClient(gormDB)
		if err != nil {
			log.Fatalf("второй демо-клиент: %v", err)
		}
		printIncomeClient(os.Stdout, rep)
		return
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

// checkModes — какие режимы запуска несовместимы: --reset сам пересоздаёт данные вместе с разбивкой, а клиентские режимы работают только со своим демо-клиентом.
func checkModes(reset, enrich, incomeClient, salesClient bool) error {
	if enrich && reset {
		return errors.New("--enrich и --reset вместе не используются: --reset сам пересоздаёт данные вместе с разбивкой")
	}
	if incomeClient && (enrich || reset) {
		return errors.New("--income-client не сочетается с --enrich и --reset: он работает только со вторым демо-клиентом")
	}
	if salesClient && (enrich || reset || incomeClient) {
		return errors.New("--sales-client не сочетается с --enrich, --reset и --income-client: он работает только с третьим демо-клиентом")
	}
	return nil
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

// printIncomeClient — что сделано со вторым демо-клиентом (id не печатается: его узнают командой из app/README.md, «Выдача кода активации»).
func printIncomeClient(w io.Writer, rep demoenrich.IncomeReport) {
	word := func(added bool, yes string) string {
		if added {
			return yes
		}
		return "уже был"
	}
	_, _ = fmt.Fprintf(w, "Второй демо-клиент %q (УСН «доходы», %d,%d%%).\n", demodata.IncomeClientName, demodata.IncomeRateBps/100, demodata.IncomeRateBps%100)
	_, _ = fmt.Fprintf(w, "Данные: %s.\n", word(rep.Seeded, "записаны"))
	_, _ = fmt.Fprintf(w, "Налоговый профиль: %s.\n", word(rep.TaxProfileAdded, "добавлен"))
	_, _ = fmt.Fprintf(w, "Профиль клиента: %s.\n", word(rep.ClientProfileAdded, "добавлен"))
}

// printSalesClient — что сделано с третьим демо-клиентом (id не печатается: его узнают командой из app/README.md, «Выдача кода активации»).
func printSalesClient(w io.Writer, rep demoenrich.SalesReport) {
	word := func(added bool, yes string) string {
		if added {
			return yes
		}
		return "уже был"
	}
	_, _ = fmt.Fprintf(w, "Третий демо-клиент %q (розница, два магазина из баз).\n", demoenrich.SalesClientName)
	_, _ = fmt.Fprintf(w, "Данные: %s.\n", word(rep.Seeded, "записаны"))
	_, _ = fmt.Fprintf(w, "Профиль клиента: %s.\n", word(rep.ProfileAdded, "добавлен"))
	if rep.StoresAdded {
		_, _ = fmt.Fprintf(w, "Магазины и продажи баз: записаны, дней продаж %d.\n", rep.Days)
	} else {
		_, _ = fmt.Fprintln(w, "Магазины и продажи баз: уже были.")
	}
}
