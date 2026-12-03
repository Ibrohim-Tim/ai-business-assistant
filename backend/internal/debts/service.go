package debts

import (
	"context"
	"slices"
	"sort"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

// Возрастные корзины: возраст счёта (дни от даты документа до as_of), границы включительно сверху.
const (
	Bucket0to30    = "0_30"
	Bucket31to60   = "31_60"
	Bucket61to90   = "61_90"
	Bucket91to180  = "91_180"
	Bucket181to365 = "181_365"
	Bucket365Plus  = "365_plus"
	BucketNoDate   = "no_date" // ни даты документа, ни срока: возраст посчитать нельзя
)

// BucketKeys — порядок корзин в ответе.
var BucketKeys = []string{Bucket0to30, Bucket31to60, Bucket61to90, Bucket91to180, Bucket181to365, Bucket365Plus, BucketNoDate}

// Сортировки и фильтры списка.
const (
	SortAmount = "amount"
	SortAge    = "age"
	SortName   = "name"

	FilterAll     = "all"
	FilterOverdue = "overdue"
	FilterOver30  = "over30"
	FilterLarge   = "large"
)

// LargeKopecks — «крупный» долг: от 100 тыс. ₽.
const LargeKopecks int64 = 10_000_000

const (
	defaultLimit = 10
	maxLimit     = 100
)

// Service — «Долги» клиента. SmallKopecks — порог «мелкого» долга (фильтр «не показывать до 1 000 ₽»).
type Service struct {
	DB           *gorm.DB
	SmallKopecks int64
}

// Params — параметры списка. Пустые значения берут умолчания (Normalize).
type Params struct {
	Side         string // models.DebtSideCustomer | DebtSideSupplier
	Sort         string
	Filter       string
	HideSmall    bool
	HideAdvances bool
	Query        string
	Limit        int
	Offset       int
	// Bucket — оставить контрагентов, у которых есть счета этой возрастной корзины (BucketKeys); пусто — без отбора.
	Bucket string
}

// Normalize подставляет умолчания и проверяет значения; false — значение неверное.
func (p *Params) Normalize() bool {
	if p.Sort == "" {
		p.Sort = SortAmount
	}
	if p.Filter == "" {
		p.Filter = FilterAll
	}
	if p.Limit == 0 {
		p.Limit = defaultLimit
	}
	switch p.Side {
	case models.DebtSideCustomer, models.DebtSideSupplier:
	default:
		return false
	}
	switch p.Sort {
	case SortAmount, SortAge, SortName:
	default:
		return false
	}
	switch p.Filter {
	case FilterAll, FilterOverdue, FilterOver30, FilterLarge:
	default:
		return false
	}
	if p.Bucket != "" && !slices.Contains(BucketKeys, p.Bucket) {
		return false
	}
	return p.Limit >= 1 && p.Limit <= maxLimit && p.Offset >= 0 && len([]rune(p.Query)) <= 100
}

// Bucket — корзина возраста в ответе.
type Bucket struct {
	Key           string `json:"key"`
	AmountKopecks int64  `json:"amount_kopecks"`
	Count         int    `json:"count"`
	ShareBps      int    `json:"share_bps"`
}

// Item — контрагент в списке.
type Item struct {
	Counterparty  string `json:"counterparty"`
	AmountKopecks int64  `json:"amount_kopecks"`
	// Overdue — срок прошёл хотя бы у одного счёта; DaysOverdue — у самого просроченного.
	Overdue     bool `json:"overdue"`
	DaysOverdue int  `json:"days_overdue"`
	// OldestAgeDays — возраст самого старого счёта; nil, если возраст неизвестен.
	OldestAgeDays       *int  `json:"oldest_age_days"`
	OldestAmountKopecks int64 `json:"oldest_amount_kopecks"`
	// TermDays — срок оплаты в днях; nil у долга со сроком из данных (TermSource contract).
	TermDays   *int   `json:"term_days"`
	TermSource string `json:"term_source"`
	// BucketKopecks — сумма счетов контрагента в корзине Params.Bucket; nil без отбора по корзине.
	BucketKopecks *int64 `json:"bucket_kopecks"`
}

// Assumed — сколько контрагентов считаются по сроку клиента (срок не из договора и не задан вручную) и какой это срок.
type Assumed struct {
	Count    int `json:"count"`
	TermDays int `json:"term_days"`
}

// Overview — ответ экрана «Долги».
type Overview struct {
	AsOf         *reports.Date `json:"as_of"`
	Side         string        `json:"side"`
	TotalKopecks int64         `json:"total_kopecks"`
	// CounterpartyCount и Overdue* считаются по всем должникам стороны, а не по отфильтрованным.
	CounterpartyCount int      `json:"counterparty_count"`
	OverdueKopecks    int64    `json:"overdue_kopecks"`
	OverdueCount      int      `json:"overdue_count"`
	Buckets           []Bucket `json:"buckets"`
	Items             []Item   `json:"items"`
	// MoreCount — сколько подходящих контрагентов не поместилось в Items.
	MoreCount int `json:"more_count"`
	// MatchedCount — сколько контрагентов подошло под фильтры и поиск.
	MatchedCount int      `json:"matched_count"`
	Assumed      *Assumed `json:"assumed"`
	// Advances — переплаты (отрицательный остаток): в сумму долга не входят; nil при HideAdvances или без переплат.
	Advances *Advances `json:"advances"`
	// TermDays — срок клиента по умолчанию для этой стороны.
	TermDays int `json:"term_days"`
}

// Advances — переплаты контрагентам стороны.
type Advances struct {
	AmountKopecks int64 `json:"amount_kopecks"`
	Count         int   `json:"count"`
}

type row struct {
	name     string
	amount   int64
	due      *time.Time
	doc      *time.Time
	assumed  bool
	age      *int
	ageGuess bool
	overdue  int // дней просрочки; 0 — нет
}

type group struct {
	name   string
	amount int64
	rows   []row
}

// terms — срок клиента по умолчанию для обеих сторон и ручные сроки контрагентов.
type terms struct {
	client    map[string]int            // side -> дней
	overrides map[string]map[string]int // side -> контрагент -> дней
}

func (t terms) days(side, name string) (int, string) {
	if d, ok := t.overrides[side][name]; ok {
		return d, SourceCounterparty
	}
	return t.client[side], SourceClient
}

func (s *Service) loadTerms(ctx context.Context, tx *gorm.DB, clientID uuid.UUID) (terms, error) {
	var c models.Client
	if err := tx.WithContext(ctx).First(&c, "id = ?", clientID).Error; err != nil {
		return terms{}, err
	}
	t := terms{
		client: map[string]int{
			models.DebtSideSupplier: c.PaymentTermSuppliersDays,
			models.DebtSideCustomer: c.PaymentTermCustomersDays,
		},
		overrides: map[string]map[string]int{models.DebtSideSupplier: {}, models.DebtSideCustomer: {}},
	}
	var rows []models.DebtTerm
	if err := tx.WithContext(ctx).Where("client_id = ?", clientID).Find(&rows).Error; err != nil {
		return terms{}, err
	}
	for _, r := range rows {
		if t.overrides[r.Side] != nil {
			t.overrides[r.Side][r.Counterparty] = r.Days
		}
	}
	return t, nil
}

// loadRows читает долги стороны и считает возраст и просрочку. Возраст — от даты документа; без неё у долга со сроком из данных
// возраст предположительный: as_of − (срок − срок клиента). Нет as_of (нет снимков) — возраст и просрочка неизвестны.
func (s *Service) loadRows(ctx context.Context, tx *gorm.DB, clientID uuid.UUID, side string, asOf time.Time, hasAsOf bool, clientTerm int) ([]row, error) {
	table, err := tableOf(side)
	if err != nil {
		return nil, err
	}
	var raw []struct {
		Name        string     `gorm:"column:counterparty_name"`
		Amount      int64      `gorm:"column:amount_kopecks"`
		Due         *time.Time `gorm:"column:due_date"`
		Doc         *time.Time `gorm:"column:document_date"`
		TermAssumed bool       `gorm:"column:term_assumed"`
	}
	if err := tx.WithContext(ctx).Table(table).Select("counterparty_name, amount_kopecks, due_date, document_date, term_assumed").
		Where("client_id = ?", clientID).Order("counterparty_name, document_date, due_date, amount_kopecks").Scan(&raw).Error; err != nil {
		return nil, err
	}
	out := make([]row, 0, len(raw))
	for _, r := range raw {
		x := row{name: r.Name, amount: r.Amount, due: r.Due, doc: r.Doc, assumed: r.TermAssumed}
		if hasAsOf {
			switch {
			case r.Doc != nil:
				a := max(reports.DaysBetween(*r.Doc, asOf), 0)
				x.age = &a
			case r.Due != nil:
				a := max(reports.DaysBetween(r.Due.AddDate(0, 0, -clientTerm), asOf), 0)
				x.age, x.ageGuess = &a, true
			}
			if r.Due != nil && asOf.After(*r.Due) {
				x.overdue = reports.DaysBetween(*r.Due, asOf)
			}
		}
		out = append(out, x)
	}
	return out, nil
}

func bucketOf(age *int) string {
	if age == nil {
		return BucketNoDate
	}
	switch a := *age; {
	case a <= 30:
		return Bucket0to30
	case a <= 60:
		return Bucket31to60
	case a <= 90:
		return Bucket61to90
	case a <= 180:
		return Bucket91to180
	case a <= 365:
		return Bucket181to365
	default:
		return Bucket365Plus
	}
}

func shareBps(part, total int64) int {
	if total <= 0 {
		return 0
	}
	return int((part*10_000 + total/2) / total)
}

// snapshot выполняет fn в read-only транзакции с единым срезом данных.
func (s *Service) snapshot(ctx context.Context, fn func(tx *gorm.DB) error) error {
	return s.DB.WithContext(ctx).Transaction(fn)
}

// Overview считает экран «Долги»: суммы и корзины по всем должникам стороны, список по фильтрам.
func (s *Service) Overview(ctx context.Context, clientID uuid.UUID, p Params) (Overview, error) {
	var out Overview
	err := s.snapshot(ctx, func(tx *gorm.DB) error {
		rs := &reports.Service{DB: tx}
		asOf, hasAsOf, err := rs.AsOf(ctx, clientID)
		if err != nil {
			return err
		}
		t, err := s.loadTerms(ctx, tx, clientID)
		if err != nil {
			return err
		}
		rows, err := s.loadRows(ctx, tx, clientID, p.Side, asOf, hasAsOf, t.client[p.Side])
		if err != nil {
			return err
		}
		out = s.build(rows, t, p, asOf, hasAsOf)
		return nil
	})
	return out, err
}

func (s *Service) build(rows []row, t terms, p Params, asOf time.Time, hasAsOf bool) Overview {
	out := Overview{Side: p.Side, Buckets: []Bucket{}, Items: []Item{}, TermDays: t.client[p.Side]}
	if hasAsOf {
		out.AsOf = ptrDate(asOf)
	}
	var order []string
	byName := map[string]*group{}
	for _, r := range rows {
		g, ok := byName[r.name]
		if !ok {
			g = &group{name: r.name}
			byName[r.name] = g
			order = append(order, r.name)
		}
		g.amount += r.amount
		g.rows = append(g.rows, r)
	}

	bucketSum := map[string]int64{}
	bucketCount := map[string]int{}
	var items []Item
	var advSum int64
	advCount := 0
	assumedCount := 0
	for _, name := range order {
		g := byName[name]
		if g.amount < 0 {
			advSum += g.amount
			advCount++
			continue
		}
		if g.amount == 0 {
			continue
		}
		days, source := t.days(p.Side, name)
		item := Item{Counterparty: name, AmountKopecks: g.amount, TermDays: &days, TermSource: source}
		hasAssumed := false
		var inBucket int64
		for _, r := range g.rows {
			if r.amount > 0 {
				b := bucketOf(r.age)
				bucketSum[b] += r.amount
				if b == p.Bucket {
					inBucket += r.amount
				}
				if r.age != nil && (item.OldestAgeDays == nil || *r.age > *item.OldestAgeDays) {
					a := *r.age
					item.OldestAgeDays, item.OldestAmountKopecks = &a, r.amount
				}
				if r.overdue > 0 {
					item.Overdue = true
					item.DaysOverdue = max(item.DaysOverdue, r.overdue)
				}
			}
			if r.assumed {
				hasAssumed = true
			}
		}
		if !hasAssumed && source == SourceClient {
			item.TermSource, item.TermDays = SourceContract, nil
		}
		if source == SourceClient && hasAssumed {
			assumedCount++
		}
		if p.Bucket != "" {
			item.BucketKopecks = &inBucket
		}
		out.TotalKopecks += g.amount
		out.CounterpartyCount++
		if item.Overdue {
			out.OverdueCount++
			for _, r := range g.rows {
				if r.amount > 0 && r.overdue > 0 {
					out.OverdueKopecks += r.amount
				}
			}
		}
		items = append(items, item)
	}
	for _, r := range rows {
		if r.amount > 0 {
			bucketCount[bucketOf(r.age)]++
		}
	}
	for _, k := range BucketKeys {
		if k == BucketNoDate && bucketCount[k] == 0 {
			continue
		}
		out.Buckets = append(out.Buckets, Bucket{Key: k, AmountKopecks: bucketSum[k], Count: bucketCount[k], ShareBps: shareBps(bucketSum[k], out.TotalKopecks)})
	}
	if assumedCount > 0 {
		out.Assumed = &Assumed{Count: assumedCount, TermDays: t.client[p.Side]}
	}
	if !p.HideAdvances && advCount > 0 {
		out.Advances = &Advances{AmountKopecks: -advSum, Count: advCount}
	}

	query := strings.ToLower(strings.TrimSpace(p.Query))
	var matched []Item
	for _, it := range items {
		if query != "" && !strings.Contains(strings.ToLower(it.Counterparty), query) {
			continue
		}
		if p.HideSmall && it.AmountKopecks < s.SmallKopecks {
			continue
		}
		if p.Bucket != "" && *it.BucketKopecks == 0 {
			continue
		}
		switch p.Filter {
		case FilterOverdue:
			if !it.Overdue {
				continue
			}
		case FilterOver30:
			if it.OldestAgeDays == nil || *it.OldestAgeDays <= 30 {
				continue
			}
		case FilterLarge:
			if it.AmountKopecks < LargeKopecks {
				continue
			}
		}
		matched = append(matched, it)
	}
	sortItems(matched, p.Sort)
	out.MatchedCount = len(matched)
	if p.Offset < len(matched) {
		end := min(p.Offset+p.Limit, len(matched))
		out.Items = matched[p.Offset:end]
		out.MoreCount = len(matched) - end
	}
	return out
}

func sortItems(items []Item, by string) {
	age := func(i Item) int {
		if i.OldestAgeDays == nil {
			return -1
		}
		return *i.OldestAgeDays
	}
	sort.SliceStable(items, func(a, b int) bool {
		x, y := items[a], items[b]
		switch by {
		case SortAge:
			if age(x) != age(y) {
				return age(x) > age(y)
			}
			if x.AmountKopecks != y.AmountKopecks {
				return x.AmountKopecks > y.AmountKopecks
			}
		case SortAmount:
			if x.AmountKopecks != y.AmountKopecks {
				return x.AmountKopecks > y.AmountKopecks
			}
		}
		return x.Counterparty < y.Counterparty
	})
}

func ptrDate(t time.Time) *reports.Date {
	d := reports.NewDate(t)
	return &d
}

func sortStable[T any](x []T, less func(a, b T) bool) {
	sort.SliceStable(x, func(i, j int) bool { return less(x[i], x[j]) })
}
