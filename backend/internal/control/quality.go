package control

import (
	"context"
	"database/sql"
	"fmt"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

// CoverageItem — полоса покрытия: сколько записей из скольких имеют нужное свойство.
type CoverageItem struct {
	ID       string `json:"id"`
	Label    string `json:"label"`
	Count    int    `json:"count"`
	Total    int    `json:"total"`
	ShareBps int    `json:"share_bps"`
}

// Check — проверка данных: результат ok, issues или not_run (сверка не проводилась: для неё нет данных) и пояснение.
type Check struct {
	ID     string `json:"id"`
	Label  string `json:"label"`
	Result string `json:"result"`
	Detail string `json:"detail"`
}

// ManualProgress — сколько находок помечено проверенными из скольких.
type ManualProgress struct {
	Checked int `json:"checked"`
	Total   int `json:"total"`
}

// DataPeriod — период данных клиента.
type DataPeriod struct {
	From *reports.Date `json:"from"`
	To   *reports.Date `json:"to"`
}

// Quality — ответ GET /v1/control/quality. Всё, чего загрузчик не знает, отсутствует: нет сведения, нет и строки проверки.
type Quality struct {
	UpdatedAt *reports.Date  `json:"updated_at"`
	Source    string         `json:"source"`
	Period    DataPeriod     `json:"period"`
	Coverage  []CoverageItem `json:"coverage"`
	Checks    []Check        `json:"checks"`
	Manual    ManualProgress `json:"manual"`
}

func share(count, total int) int {
	if total == 0 {
		return 0
	}
	return (count*10_000 + total/2) / total
}

// loaderControlLabel — подпись проверки загрузчика; notRun — проверка, для которой нет данных: строка называет это прямо, а не молчит.
const (
	loaderControlLabel = "Сверка загрузчика с книгой проводок"
	notRunDetail       = "Сверка не проводилась: нет данных"
)

func notRun(id, label string) Check {
	return Check{ID: id, Label: label, Result: "not_run", Detail: notRunDetail}
}

// Quality считает экран «Качество данных».
func (s *Service) Quality(ctx context.Context, clientID uuid.UUID) (Quality, error) {
	out := Quality{Coverage: []CoverageItem{}, Checks: []Check{}}
	err := s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		asOf, all, err := compute(ctx, tx, clientID, s.Config)
		if err != nil {
			return err
		}
		if asOf != nil {
			out.Period.To = asOf
			var from sql.NullTime
			if err := tx.Raw(`SELECT MIN(date) FROM balance_snapshots WHERE client_id = ?`, clientID).Scan(&from).Error; err != nil {
				return err
			}
			if from.Valid {
				d := reports.NewDate(from.Time)
				out.Period.From = &d
			}
		}
		var facts []models.DataFact
		if err := tx.Where("client_id = ?", clientID).Find(&facts).Error; err != nil {
			return err
		}
		byKey := map[string]models.DataFact{}
		for _, f := range facts {
			byKey[f.Key] = f
		}
		out.Source = byKey[models.FactSource].Note
		if f, ok := byKey[models.FactLoadedAt]; ok {
			if t, err := time.Parse("2006-01-02", f.Note); err == nil {
				d := reports.NewDate(t)
				out.UpdatedAt = &d
			}
		}

		// покрытие
		var exp struct{ Total, Categorized int }
		if err := tx.Raw(`SELECT CAST(COUNT(*) AS int) AS total,
			CAST(COALESCE(SUM(CASE WHEN x.category <> ? AND x.category <> '' THEN 1 ELSE 0 END), 0) AS int) AS categorized
			FROM `+reports.EffectiveExpensesSQL+` x`, models.ExpenseNeedsReview, clientID).Scan(&exp).Error; err != nil {
			return err
		}
		add := func(id, label string, count, total int) {
			if total > 0 {
				out.Coverage = append(out.Coverage, CoverageItem{ID: id, Label: label, Count: count, Total: total, ShareBps: share(count, total)})
			}
		}
		add("expenses_categorized", "Расходы с категорией", exp.Categorized, exp.Total)
		var debts struct{ Total, Termed int }
		if err := tx.Raw(`SELECT CAST(COUNT(*) AS int) AS total,
			CAST(COALESCE(SUM(CASE WHEN due_date IS NOT NULL AND NOT term_assumed THEN 1 ELSE 0 END), 0) AS int) AS termed
			FROM (SELECT due_date, term_assumed FROM payables WHERE client_id = ? UNION ALL SELECT due_date, term_assumed FROM receivables WHERE client_id = ?) d`,
			clientID, clientID).Scan(&debts).Error; err != nil {
			return err
		}
		add("debts_with_term", "Долги со сроком оплаты по договору", debts.Termed, debts.Total)
		var dl struct{ Total, WithAmount int }
		if err := tx.Raw(`SELECT CAST(COUNT(*) AS int) AS total, CAST(COALESCE(SUM(CASE WHEN amount_kopecks IS NOT NULL THEN 1 ELSE 0 END), 0) AS int) AS with_amount
			FROM deadlines WHERE client_id = ?`, clientID).Scan(&dl).Error; err != nil {
			return err
		}
		add("deadlines_with_amount", "Налоговые сроки с суммой", dl.WithAmount, dl.Total)

		// проверки: только то, что загрузчик передал
		if f, ok := byKey[models.FactLoaderControl]; ok {
			c := Check{ID: models.FactLoaderControl, Label: loaderControlLabel, Result: "ok", Detail: fmt.Sprintf("Сверено значений: %d, расхождений: %d", f.Count, f.AmountKopecks)}
			if f.AmountKopecks > 0 {
				c.Result = "issues"
			}
			out.Checks = append(out.Checks, c)
		} else {
			out.Checks = append(out.Checks, notRun(models.FactLoaderControl, loaderControlLabel))
		}
		var gaps int64
		for _, k := range []struct{ key, label string }{
			{models.FactReconOSV, "Сверка с оборотной ведомостью"},
			{models.FactReconBank, "Сверка с выпиской банка"},
			{models.FactReconReports, "Сверка с карточкой банковского счёта и анализом выручки и расходов"},
		} {
			if f, ok := byKey[k.key]; !ok {
				out.Checks = append(out.Checks, notRun(k.key, k.label))
			} else {
				gaps += f.AmountKopecks
				c := Check{ID: k.key, Label: k.label, Result: "ok", Detail: fmt.Sprintf("Сверено значений: %d, расхождений: %d", f.Count, f.AmountKopecks)}
				if f.AmountKopecks > 0 {
					c.Result = "issues"
				}
				out.Checks = append(out.Checks, c)
			}
		}
		if f, ok := byKey[models.FactReconManual]; ok {
			c := Check{ID: models.FactReconManual, Label: "Расхождения разобраны вручную", Result: "ok", Detail: fmt.Sprintf("Разобрано %d из %d расхождений", f.Count, gaps)}
			if int64(f.Count) < gaps {
				c.Result = "issues"
			}
			out.Checks = append(out.Checks, c)
		}
		salesRows, err := salesChecks(ctx, tx, clientID)
		if err != nil {
			return err
		}
		out.Checks = append(out.Checks, salesRows...)
		registerRows, err := registerChecks(ctx, tx, clientID)
		if err != nil {
			return err
		}
		out.Checks = append(out.Checks, registerRows...)
		states, err := statesOf(tx, clientID)
		if err != nil {
			return err
		}
		out.Manual.Total = len(all)
		for _, f := range all {
			if states[f.Key] == StatusChecked {
				out.Manual.Checked++
			}
		}
		return nil
	}, readOnlySnapshot)
	return out, err
}
