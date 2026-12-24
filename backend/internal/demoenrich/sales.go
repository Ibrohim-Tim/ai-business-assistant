package demoenrich

import (
	"crypto/sha256"
	"encoding/hex"
	"errors"
	"fmt"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/demodata"
	"assistant-backend/internal/margin"
	"assistant-backend/internal/models"
)

// Третий выдуманный демо-клиент: розница из двух магазинов «из баз» (origin = source) с продажами по дням и закрытым месяцем в журнале загрузки. Он нужен
// слою 1 симулятора: экраны «Магазины» и «Магазин» в режиме продаж, находки «Контроля» по сверке продаж с учётом и «Качество данных» по источникам
// (docs/design/store-sales-loader.md, разделы 8 и 10). Посев: `seeddemo --sales-client`; первых двух демо-клиентов и настоящих команда не касается.
const (
	SalesClientName     = "ООО «Север-Торг» (демо, продажи баз)"
	SalesClientIndustry = "Розничная торговля"
	// SalesClosedThrough — последний закрытый месяц клиента: сверка идёт по месяцам до него включительно.
	SalesClosedThrough = "2026-08"
)

// SalesStoreA и SalesStoreB — выдуманные магазины. Продажи магазина Б кончаются SalesStoreBLastDay (раньше конца данных учёта): отсюда «Данные до …», находка
// «База магазина отстаёт» и строка «Качества данных» с замечанием.
var (
	SalesStoreAName    = "Магазин А"
	SalesStoreBName    = "Магазин Б"
	SalesStoreBLastDay = time.Date(2026, time.September, 10, 0, 0, 0, 0, time.UTC)
	// SalesMonthImportant и SalesMonthAttention — месяцы, где продажи магазина А намеренно расходятся с учётом: плюс 2% («Важно», разница больше 10 000 ₽) и минус 0,3% («Внимание», разница от 1 000 до 10 000 ₽).
	SalesMonthImportant = "2026-07"
	SalesMonthAttention = "2026-06"
)

const (
	salesShareAPct    = 60     // доля выручки месяца у магазина А, остальное у магазина Б
	salesImportantBps = 10_200 // магазин А в месяце «Важно»: плюс 2%, то есть около 1,2% выручки месяца, больше 10 000 ₽
	salesAttentionBps = 9_970  // магазин А в месяце «Внимание»: минус 0,3%, то есть около 0,2% выручки месяца, от 1 000 до 10 000 ₽
)

// SalesReport — что сделано при посеве третьего демо-клиента.
type SalesReport struct {
	// Seeded — датасет записан сейчас (false: данные у клиента уже были).
	Seeded bool
	// ProfileAdded — профиль клиента добавлен (false: уже был).
	ProfileAdded bool
	// StoresAdded — магазины источника с продажами записаны сейчас (false: уже были, ничего не менялось).
	StoresAdded bool
	// Days — число записанных дней продаж по обоим магазинам.
	Days int
}

// SeedSalesClient создаёт третьего демо-клиента или дополняет существующего. Повтор ничего не меняет: данные не перезаписываются, магазины и продажи
// пишутся один раз, профиль ON CONFLICT DO NOTHING. Настоящий клиент с таким именем отвергается.
func SeedSalesClient(db *gorm.DB) (SalesReport, error) {
	var rep SalesReport
	_, err := demodata.SeedAs(db, SalesClientName, SalesClientIndustry, demodata.Generate(), false)
	switch {
	case err == nil:
		rep.Seeded = true
	case errors.Is(err, demodata.ErrDataExists):
	default:
		return rep, fmt.Errorf("данные третьего демо-клиента: %w", err)
	}
	err = db.Transaction(func(tx *gorm.DB) error {
		var found []models.Client
		if err := tx.Where("name = ?", SalesClientName).Limit(1).Find(&found).Error; err != nil {
			return err
		}
		if len(found) == 0 {
			return ErrNoDemo
		}
		if found[0].Kind == models.ClientKindReal {
			return demodata.ErrNotDemoClient
		}
		vat := false
		added, err := clientprofile.Seed(tx, found[0].ID, models.BusinessRetail, &vat, models.AccountingCash)
		if err != nil {
			return fmt.Errorf("профиль клиента: %w", err)
		}
		rep.ProfileAdded = added
		var have int64
		if err := tx.Model(&models.Store{}).Where("client_id = ?", found[0].ID).Count(&have).Error; err != nil {
			return err
		}
		if have > 0 {
			return nil
		}
		days, err := addSalesStores(tx, found[0].ID)
		if err != nil {
			return err
		}
		rep.StoresAdded, rep.Days = true, days
		return nil
	})
	return rep, err
}

// monthKey — «ГГГГ-ММ» дня.
func monthKey(t time.Time) string { return t.Format("2006-01") }

// addSalesStores пишет два магазина источника, по источнику на каждый, продажи по дням (на каждый день месяца без пропусков) и свёртку маржи, затем строку
// журнала загрузки с закрытым месяцем. Выручка месяца делится между магазинами 60 на 40 и по дням поровну (остаток в первый день), поэтому в обычные месяцы
// продажи равны доходам учёта до копейки; в двух месяцах магазин А завышен или занижен намеренно (находки «Контроля»).
func addSalesStores(tx *gorm.DB, clientID uuid.UUID) (int, error) {
	var rows []struct {
		Date   time.Time
		Amount int64
	}
	if err := tx.Raw(`SELECT date, CAST(SUM(amount_kopecks) AS bigint) AS amount FROM incomes WHERE client_id = ? GROUP BY date`, clientID).Scan(&rows).Error; err != nil {
		return 0, err
	}
	if len(rows) == 0 {
		return 0, errors.New("у демо-клиента нет доходов: продажи магазинов не из чего строить")
	}
	monthTotal := map[string]int64{}
	var first, last time.Time
	for _, r := range rows {
		d := time.Date(r.Date.Year(), r.Date.Month(), r.Date.Day(), 0, 0, 0, 0, time.UTC)
		monthTotal[monthKey(d)] += r.Amount
		if first.IsZero() || d.Before(first) {
			first = d
		}
		if d.After(last) {
			last = d
		}
	}
	start := time.Date(first.Year(), first.Month(), 1, 0, 0, 0, 0, time.UTC)
	th := margin.Default()
	type spec struct {
		code, name string
		share      int64
		lastDay    time.Time
	}
	specs := []spec{{"A", SalesStoreAName, salesShareAPct, last}, {"B", SalesStoreBName, 100 - salesShareAPct, SalesStoreBLastDay}}
	total := 0
	for idx, sp := range specs {
		store := models.Store{ClientID: clientID, Code: sp.code, Name: sp.name, OpenedOn: start, Origin: models.OriginSource}
		if err := tx.Create(&store).Error; err != nil {
			return 0, err
		}
		type dayRow struct {
			day     time.Time
			revenue int64
		}
		var days []dayRow
		for m := start; !m.After(sp.lastDay); m = m.AddDate(0, 1, 0) {
			key := monthKey(m)
			share := monthTotal[key] * sp.share / 100
			if sp.code == "B" {
				share = monthTotal[key] - monthTotal[key]*salesShareAPct/100 // остаток до копейки у Б
			}
			if sp.code == "A" {
				switch key {
				case SalesMonthImportant:
					share = share * salesImportantBps / 10_000
				case SalesMonthAttention:
					share = share * salesAttentionBps / 10_000
				}
			}
			monthDays := time.Date(m.Year(), m.Month()+1, 0, 0, 0, 0, 0, time.UTC).Day()
			end := m.AddDate(0, 0, monthDays-1)
			if end.After(last) { // последний месяц данных неполный: продажи идут до последнего дня учёта
				end = last
			}
			dlast := end
			if sp.lastDay.Before(end) {
				dlast = sp.lastDay // Б в последнем месяце: доля месяца раскладывается на меньшее число дней
			}
			n := int(dlast.Sub(m).Hours()/24) + 1
			if n <= 0 {
				continue
			}
			per, rest := share/int64(n), share%int64(n)
			for i := 0; i < n; i++ {
				r := per
				if i == 0 {
					r += rest
				}
				days = append(days, dayRow{day: m.AddDate(0, 0, i), revenue: r})
			}
		}
		if len(days) == 0 {
			continue
		}
		sum := sha256.Sum256([]byte("demo-sales-source-" + sp.code))
		src := models.DataSource{ClientID: clientID, StoreID: store.ID, Role: "sales", Kind: "item", Layout: "A", FirstDay: days[0].day, LastDay: days[len(days)-1].day,
			SHA256: hex.EncodeToString(sum[:]), Lines: len(days), Days: len(days), Status: models.SourceStatusLoaded}
		if err := tx.Create(&src).Error; err != nil {
			return 0, err
		}
		sales := make([]models.SalesDaily, 0, len(days))
		margins := make([]models.StoreMarginDay, 0, len(days))
		lines := 0
		for _, d := range days {
			day := th.Aggregate(demoLines(idx, sp.code, d.day, d.revenue))
			sales = append(sales, models.SalesDaily{ClientID: clientID, StoreID: store.ID, SourceID: src.ID, Day: d.day, RevenueKopecks: d.revenue,
				CostKopecks: day.CostKopecks + day.CostSuspectKopecks, QtyMilli: int64(day.Lines) * 1000, Lines: day.Lines})
			sid := src.ID
			margins = append(margins, models.StoreMarginDay{ClientID: clientID, StoreID: store.ID, Date: d.day, Lines: day.Lines,
				RevenueCostedKopecks: day.RevenueCostedKopecks, CostKopecks: day.CostKopecks, RevenueNoCostKopecks: day.RevenueNoCostKopecks,
				RevenueSuspectKopecks: day.RevenueSuspectKopecks, CostSuspectKopecks: day.CostSuspectKopecks, LossLines: day.LossLines, LossKopecks: day.LossKopecks,
				SuspectLines: day.SuspectLines, NoCostLines: day.NoCostLines, Origin: models.OriginSource, SourceID: &sid})
			lines += day.Lines
		}
		if err := tx.CreateInBatches(sales, 500).Error; err != nil {
			return 0, err
		}
		if err := tx.CreateInBatches(margins, 500).Error; err != nil {
			return 0, err
		}
		if err := tx.Model(&src).Update("lines", lines).Error; err != nil {
			return 0, err
		}
		total += len(days)
	}
	sum := sha256.Sum256([]byte("demo-sales-ledger"))
	run := models.LoadRun{ClientID: clientID, LedgerSHA: hex.EncodeToString(sum[:]), Cutoff: last, Summary: "демо: продажи магазинов", ClosedThrough: SalesClosedThrough}
	if err := tx.Create(&run).Error; err != nil {
		return 0, err
	}
	return total, nil
}
