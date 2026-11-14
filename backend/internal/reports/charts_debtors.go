package reports

import (
	"context"
	"errors"
	"sort"
	"strings"
	"unicode"
	"unicode/utf8"

	"github.com/google/uuid"
)

// Список должников одной корзины (`GET /v1/charts/series?metric=receivables_debtors&bucket=<корзина>`): экран «Кто должен» → строка
// корзины → список. Те же правила, что у остальных рядов графиков: «сегодня» — as_of, деньги целыми копейками, весь ответ в одной
// read-only транзакции REPEATABLE READ, клиент только из токена, тексты собирает код из фактов (charts_text.go).

// Параметры списка.
const (
	// ChartReceivablesDebtors — значение `metric`.
	ChartReceivablesDebtors = "receivables_debtors"

	// DebtorsTop — сколько должников показывается строками; остальные одной записью `more`.
	DebtorsTop = 20
	// DebtorNameMaxRunes — наибольшая длина имени контрагента в ответе (в знаках, не в байтах).
	DebtorNameMaxRunes = 80
	// NoCounterpartyName — имя, когда после чистки от имени ничего не осталось.
	NoCounterpartyName = "Без названия"
)

// ErrInvalidBucket — bucket не одна из шести корзин возраста дебиторки.
var ErrInvalidBucket = errors.New("invalid bucket")

// ValidAgingBucket сообщает, известна ли корзина.
func ValidAgingBucket(key string) bool {
	for _, k := range agingBucketOrder {
		if k == key {
			return true
		}
	}
	return false
}

// DebtorRow — должник в корзине: все его долги этой корзины сложены. Срок — самый ранний срок среди них, просрочка — наибольшая
// (это один и тот же долг); у корзины «срок не указан» оба null, у корзины «возраст не определён» (as_of неизвестен) срок есть,
// просрочки нет.
type DebtorRow struct {
	Name          string `json:"name"`
	AmountKopecks int64  `json:"amount_kopecks"`
	DueDate       *Date  `json:"due_date"`
	DaysOverdue   *int   `json:"days_overdue"`
}

// DebtorsMore — должники, не вошедшие в первые DebtorsTop: сколько их и на какую сумму.
type DebtorsMore struct {
	Count         int   `json:"count"`
	AmountKopecks int64 `json:"amount_kopecks"`
}

// DebtorsChart — список должников одной корзины. TotalKopecks равен сумме корзины в ряду `receivables_aging` (и сумме строк плюс
// `more`) до копейки: оба ряда считаются из одного отчёта о дебиторке в одном срезе БД. DebtsCount — число долгов (строк
// дебиторки) в корзине, как `count` корзины в ряду `receivables_aging`; DebtorsCount — число должников (контрагентов).
type DebtorsChart struct {
	Metric       string       `json:"metric"`
	AsOf         *Date        `json:"as_of"`
	Bucket       string       `json:"bucket"`
	TotalKopecks int64        `json:"total_kopecks"`
	DebtsCount   int          `json:"debts_count"`
	DebtorsCount int          `json:"debtors_count"`
	Items        []DebtorRow  `json:"items"`
	More         *DebtorsMore `json:"more"`
	SummaryText  string       `json:"summary_text"`
	SpeechText   string       `json:"speech_text"`
}

// ChartReceivablesDebtorsSeries строит список должников корзины bucket на as_of. Неизвестная корзина — ErrInvalidBucket.
func (s *Service) ChartReceivablesDebtorsSeries(ctx context.Context, clientID uuid.UUID, bucket string) (DebtorsChart, error) {
	if !ValidAgingBucket(bucket) {
		return DebtorsChart{}, ErrInvalidBucket
	}
	return readSnapshot(ctx, s, func(tx *Service) (DebtorsChart, error) {
		report, err := tx.Receivables(ctx, clientID)
		if err != nil {
			return DebtorsChart{}, err
		}
		return debtorsChartFrom(report, bucket), nil
	})
}

// cleanCounterpartyName приводит имя контрагента к виду для показа: управляющие знаки и невидимые знаки формата (нулевой ширины,
// направления письма) убираются, любые пробелы (в том числе неразрывные и переводы строк) схлопываются в один обычный, края
// обрезаются. Длину не трогает: по полному очищенному имени должники группируются, обрезка до DebtorNameMaxRunes только для показа.
// Пустое имя называется NoCounterpartyName.
func cleanCounterpartyName(raw string) string {
	var b strings.Builder
	pendingSpace := false
	for _, r := range raw {
		switch {
		case unicode.IsSpace(r):
			pendingSpace = b.Len() > 0
		case unicode.IsControl(r), unicode.Is(unicode.Cf, r), r == utf8.RuneError:
			// невидимое: пропускается, пробела не создаёт
		default:
			if pendingSpace {
				b.WriteByte(' ')
				pendingSpace = false
			}
			b.WriteRune(r)
		}
	}
	if b.Len() == 0 {
		return NoCounterpartyName
	}
	return b.String()
}

// truncateRunes обрезает имя до max знаков и убирает пробел на новом краю.
func truncateRunes(s string, max int) string {
	if utf8.RuneCountInString(s) <= max {
		return s
	}
	r := []rune(s)
	return strings.TrimRight(string(r[:max]), " ")
}

type debtorAgg struct {
	name   string
	amount int64
	due    *Date
	days   *int
}

func debtorsChartFrom(report ReceivablesReport, bucket string) DebtorsChart {
	chart := DebtorsChart{Metric: ChartReceivablesDebtors, AsOf: report.AsOf, Bucket: bucket, Items: []DebtorRow{}}

	byName := map[string]*debtorAgg{}
	var order []string
	for _, it := range report.Items {
		if it.Bucket != bucket {
			continue
		}
		chart.TotalKopecks += it.AmountKopecks
		chart.DebtsCount++
		name := cleanCounterpartyName(it.Counterparty)
		agg, ok := byName[name]
		if !ok {
			agg = &debtorAgg{name: name}
			byName[name] = agg
			order = append(order, name)
		}
		agg.amount += it.AmountKopecks
		if it.DueDate != nil && (agg.due == nil || it.DueDate.Time().Before(agg.due.Time())) {
			agg.due = it.DueDate
		}
		if it.DaysOverdue != nil && (agg.days == nil || *it.DaysOverdue > *agg.days) {
			days := *it.DaysOverdue
			agg.days = &days
		}
	}
	chart.DebtorsCount = len(order)

	rows := make([]*debtorAgg, 0, len(order))
	for _, name := range order {
		rows = append(rows, byName[name])
	}
	days := func(a *debtorAgg) int {
		if a.days == nil {
			return -1
		}
		return *a.days
	}
	sort.SliceStable(rows, func(i, j int) bool {
		a, b := rows[i], rows[j]
		if a.amount != b.amount {
			return a.amount > b.amount
		}
		if da, db := days(a), days(b); da != db {
			return da > db
		}
		return a.name < b.name
	})

	for i, a := range rows {
		if i >= DebtorsTop {
			if chart.More == nil {
				chart.More = &DebtorsMore{}
			}
			chart.More.Count++
			chart.More.AmountKopecks += a.amount
			continue
		}
		chart.Items = append(chart.Items, DebtorRow{
			Name: truncateRunes(a.name, DebtorNameMaxRunes), AmountKopecks: a.amount, DueDate: a.due, DaysOverdue: a.days,
		})
	}
	chart.SummaryText, chart.SpeechText = debtorsChartTexts(chart)
	return chart
}
