// Package golden — раннер эталонных сценариев (docs/design/golden-clients.md).
//
// Сценарий — каталог в scenarios/: scenario.json (вымышленный клиент, налоговая история, окно загрузки), книга проводок в формате загрузчика
// (ledger.jsonl и recon_report.md) и expected.json (ожидаемые числа с пометкой, посчитаны ли они независимо от кода продукта). Раннер создаёт
// клиента в изолированной базе, загружает книгу тем же ядром, что cmd/loadclient (import1c.ReadLedger, Run, BuildRows, Control и
// loadclient.Run), берёт числа из тех же отчётов, что приложение (reports.Service), и сравнивает с ожидаемыми до копейки.
//
// Защита: файлы сценария должны совпадать с MANIFEST.sha256 (его меняет только scripts/golden_check.py update --reason …), иначе раннер
// не запускает сценарий. Заготовки (status stub) чисел не имеют и ничего не сравнивают.
package golden

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"path/filepath"
	"regexp"
	"sort"
	"strconv"
	"strings"
	"text/tabwriter"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/import1c"
	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

// Статусы сценария.
const (
	StatusFull = "full" // есть книга и ожидаемые числа
	StatusStub = "stub" // заготовка: правила и входные данные описаны словами, чисел нет
)

// ManifestName — файл отпечатков в каталоге сценариев.
const ManifestName = "MANIFEST.sha256"

// Ошибки раннера.
var (
	ErrManifest   = errors.New("golden: файл сценария не совпадает с манифестом (меняйте эталоны только через scripts/golden_check.py update --reason …)")
	ErrBadDB      = errors.New("golden: база для эталонов не подходит")
	ErrNoChecks   = errors.New("golden: у сценария full нет ни одной проверки")
	ErrStubChecks = errors.New("golden: у заготовки не должно быть проверок и книги")
)

// ClientSpec — вымышленный клиент сценария.
type ClientSpec struct {
	Name         string `json:"name"`
	BusinessKind string `json:"business_kind"`
	Accounting   string `json:"accounting"`
	VAT          string `json:"vat"` // payer, not_payer или unknown
}

// PeriodSpec — налоговые условия с даты (первый период действует «с начала учёта»).
type PeriodSpec struct {
	From      string `json:"from"`
	Regime    string `json:"regime"`
	RateBps   int    `json:"rate_bps"`
	MinTaxBps int    `json:"min_tax_bps"`
	VAT       string `json:"vat"` // payer, not_payer или unknown (по умолчанию как у клиента)
}

// LoadSpec — параметры загрузки книги; пустые значения берутся как у cmd/loadclient.
type LoadSpec struct {
	WindowStart  string `json:"window_start"`
	Cutoff       string `json:"cutoff"`
	DebtTermDays int    `json:"debt_term_days"`
}

// Scenario — описание сценария из scenario.json.
type Scenario struct {
	ID          string `json:"id"`
	Title       string `json:"title"`
	Status      string `json:"status"`
	Description string `json:"description"`
	// Future — функции нет в продукте: сценарий описывает будущее поведение и не запускается.
	Future     bool         `json:"future"`
	Client     ClientSpec   `json:"client"`
	TaxPeriods []PeriodSpec `json:"tax_periods"`
	Load       LoadSpec     `json:"load"`

	Dir string `json:"-"`
}

// Check — одна ожидаемая величина.
type Check struct {
	ID       string         `json:"id"`
	Report   string         `json:"report"`
	Params   map[string]any `json:"params"`
	Field    string         `json:"field"`
	Expected int64          `json:"expected"`
	Basis    string         `json:"basis"`
}

// Expected — файл expected.json.
type Expected struct {
	Scenario    string  `json:"scenario"`
	Independent bool    `json:"independent"`
	Note        string  `json:"note"`
	Checks      []Check `json:"checks"`
}

// Row — строка итоговой таблицы.
type Row struct {
	Scenario string
	Check    string
	Field    string
	Expected int64
	Got      int64
	OK       bool
	Err      string
	// Independent — ожидаемые числа сценария посчитаны независимо от кода продукта.
	Independent bool
}

// Load читает scenario.json из каталога сценария и проверяет форму.
func Load(dir string) (Scenario, error) {
	var sc Scenario
	b, err := os.ReadFile(filepath.Join(dir, "scenario.json"))
	if err != nil {
		return sc, fmt.Errorf("golden: нет scenario.json в %s", filepath.Base(dir))
	}
	if err := strictJSON(b, &sc); err != nil {
		return sc, fmt.Errorf("golden: scenario.json (%s): %v", filepath.Base(dir), err)
	}
	sc.Dir = dir
	if sc.ID == "" || sc.ID != filepath.Base(dir) {
		return sc, fmt.Errorf("golden: id сценария %q не совпадает с именем каталога %q", sc.ID, filepath.Base(dir))
	}
	switch sc.Status {
	case StatusFull:
		if sc.Client.Name == "" || len(sc.TaxPeriods) == 0 {
			return sc, fmt.Errorf("golden: сценарий %s: нужны клиент и налоговые периоды", sc.ID)
		}
	case StatusStub:
	default:
		return sc, fmt.Errorf("golden: сценарий %s: статус %q (нужен full или stub)", sc.ID, sc.Status)
	}
	return sc, nil
}

func strictJSON(b []byte, v any) error {
	dec := json.NewDecoder(strings.NewReader(string(b)))
	dec.DisallowUnknownFields()
	if err := dec.Decode(v); err != nil {
		return err
	}
	if _, err := dec.Token(); err != io.EOF {
		return errors.New("лишние данные после JSON")
	}
	return nil
}

// List возвращает идентификаторы сценариев каталога root по алфавиту.
func List(root string) ([]string, error) {
	ents, err := os.ReadDir(root)
	if err != nil {
		return nil, err
	}
	var ids []string
	for _, e := range ents {
		if e.IsDir() {
			if _, err := os.Stat(filepath.Join(root, e.Name(), "scenario.json")); err == nil {
				ids = append(ids, e.Name())
			}
		}
	}
	sort.Strings(ids)
	return ids, nil
}

// ReadManifest читает MANIFEST.sha256: относительный путь (с «/») → sha256.
func ReadManifest(root string) (map[string]string, error) {
	b, err := os.ReadFile(filepath.Join(root, ManifestName))
	if err != nil {
		return nil, fmt.Errorf("golden: нет %s", ManifestName)
	}
	out := map[string]string{}
	for _, line := range strings.Split(string(b), "\n") {
		if line == "" {
			continue
		}
		sum, path, ok := strings.Cut(line, "  ")
		if !ok || len(sum) != 64 || path == "" {
			return nil, fmt.Errorf("golden: строка манифеста не разобрана")
		}
		out[path] = sum
	}
	return out, nil
}

// VerifyScenario сверяет каждый файл каталога сценария с манифестом: файл должен быть в манифесте с тем же sha256, а файлы манифеста этого
// сценария должны существовать.
func VerifyScenario(root, id string) error {
	listed, err := ReadManifest(root)
	if err != nil {
		return err
	}
	dir := filepath.Join(root, id)
	seen := map[string]bool{}
	err = filepath.WalkDir(dir, func(path string, d os.DirEntry, werr error) error {
		if werr != nil || d.IsDir() || d.Name() == ".DS_Store" {
			return werr
		}
		rel, _ := filepath.Rel(root, path)
		rel = filepath.ToSlash(rel)
		seen[rel] = true
		b, rerr := os.ReadFile(path)
		if rerr != nil {
			return rerr
		}
		sum := sha256.Sum256(b)
		if listed[rel] != hex.EncodeToString(sum[:]) {
			return fmt.Errorf("%w: %s", ErrManifest, rel)
		}
		return nil
	})
	if err != nil {
		return err
	}
	for p := range listed {
		if strings.HasPrefix(p, id+"/") && !seen[p] {
			return fmt.Errorf("%w: файл удалён: %s", ErrManifest, p)
		}
	}
	return nil
}

// LoadExpected читает expected.json сценария full.
func LoadExpected(sc Scenario) (Expected, error) {
	var ex Expected
	b, err := os.ReadFile(filepath.Join(sc.Dir, "expected.json"))
	if err != nil {
		return ex, fmt.Errorf("golden: нет expected.json у сценария %s", sc.ID)
	}
	if err := strictJSON(b, &ex); err != nil {
		return ex, fmt.Errorf("golden: expected.json (%s): %v", sc.ID, err)
	}
	if ex.Scenario != sc.ID {
		return ex, fmt.Errorf("golden: expected.json относится к сценарию %q, а не %q", ex.Scenario, sc.ID)
	}
	if len(ex.Checks) == 0 {
		return ex, ErrNoChecks
	}
	seen := map[string]bool{}
	for _, c := range ex.Checks {
		if c.ID == "" || c.Report == "" || c.Field == "" || seen[c.ID] {
			return ex, fmt.Errorf("golden: проверка %q: нужны уникальные id, report и field", c.ID)
		}
		seen[c.ID] = true
	}
	return ex, nil
}

// controlFn — контроль по базе после записи; подменяется только тестами, чтобы получить расхождение.
var controlFn = import1c.Control

// Run выполняет сценарий в базе db: создаёт клиента, загружает книгу и сравнивает числа. Заготовка возвращает пустой список. Перед запуском
// файлы сценария сверяются с манифестом каталога root.
func Run(ctx context.Context, db *gorm.DB, root string, sc Scenario) ([]Row, error) {
	if err := VerifyScenario(root, sc.ID); err != nil {
		return nil, err
	}
	if sc.Status == StatusStub {
		for _, f := range []string{"expected.json", "ledger.jsonl", "recon_report.md"} {
			if _, err := os.Stat(filepath.Join(sc.Dir, f)); err == nil {
				return nil, ErrStubChecks
			}
		}
		return nil, nil
	}
	ex, err := LoadExpected(sc)
	if err != nil {
		return nil, err
	}
	clientID, err := createClient(db, sc)
	if err != nil {
		return nil, err
	}
	if err := loadBook(db, clientID, sc); err != nil {
		return nil, err
	}
	svc := &reports.Service{DB: db}
	cache := map[string]map[string]any{}
	rows := make([]Row, 0, len(ex.Checks))
	for _, c := range ex.Checks {
		r := Row{Scenario: sc.ID, Check: c.ID, Field: c.Field, Expected: c.Expected, Independent: ex.Independent}
		key := c.Report + "|" + fmt.Sprint(sortedParams(c.Params))
		doc, ok := cache[key]
		if !ok {
			doc, err = report(ctx, svc, clientID, c.Report, c.Params)
			if err != nil {
				r.Err = err.Error()
				rows = append(rows, r)
				continue
			}
			cache[key] = doc
		}
		got, err := pick(doc, c.Field)
		if err != nil {
			r.Err = err.Error()
		} else {
			r.Got, r.OK = got, got == c.Expected
		}
		rows = append(rows, r)
	}
	return rows, nil
}

func sortedParams(p map[string]any) []string {
	out := make([]string, 0, len(p))
	for k, v := range p {
		out = append(out, fmt.Sprintf("%s=%v", k, v))
	}
	sort.Strings(out)
	return out
}

func createClient(db *gorm.DB, sc Scenario) (id uuid.UUID, err error) {
	vat := func(s string) (*clientprofile.VATChange, error) {
		switch s {
		case "payer":
			return &clientprofile.VATChange{Payer: true}, nil
		case "not_payer":
			return &clientprofile.VATChange{}, nil
		case "unknown", "":
			return &clientprofile.VATChange{Unknown: true}, nil
		}
		return nil, fmt.Errorf("golden: НДС %q (payer, not_payer или unknown)", s)
	}
	first := sc.TaxPeriods[0]
	vc, err := vat(firstNonEmpty(first.VAT, sc.Client.VAT))
	if err != nil {
		return id, err
	}
	rate, minTax := first.RateBps, first.MinTaxBps
	change := clientprofile.Change{BusinessKind: &sc.Client.BusinessKind, TaxRegime: &first.Regime, VAT: vc, AccountingMethod: &sc.Client.Accounting,
		RateBps: &rate, MinTaxBps: &minTax}
	err = db.Transaction(func(tx *gorm.DB) error {
		cl := models.Client{Name: sc.Client.Name, Industry: "вымышленный эталон", Kind: models.ClientKindReal}
		if err := tx.Create(&cl).Error; err != nil {
			return err
		}
		id = cl.ID
		if _, err := clientprofile.Set(tx, cl.ID, change); err != nil {
			return err
		}
		for _, p := range sc.TaxPeriods[1:] {
			from, err := time.Parse("2006-01-02", p.From)
			if err != nil {
				return fmt.Errorf("golden: дата периода %q: нужна ГГГГ-ММ-ДД", p.From)
			}
			pv, err := vat(firstNonEmpty(p.VAT, sc.Client.VAT))
			if err != nil {
				return err
			}
			if err := clientprofile.SetPeriod(tx, cl.ID, clientprofile.PeriodChange{From: from, Regime: p.Regime, RateBps: p.RateBps, MinTaxBps: p.MinTaxBps, VAT: pv}); err != nil {
				return err
			}
		}
		return nil
	})
	return id, err
}

func firstNonEmpty(a, b string) string {
	if a != "" {
		return a
	}
	return b
}

// loadBook загружает книгу сценария теми же шагами, что cmd/loadclient load (без сдвига дат и без разбивки по магазинам).
func loadBook(db *gorm.DB, clientID uuid.UUID, sc Scenario) error {
	entries, sha, err := import1c.ReadLedger(filepath.Join(sc.Dir, "ledger.jsonl"))
	if err != nil {
		return err
	}
	if len(entries) == 0 {
		return errors.New("golden: в книге нет проводок")
	}
	if err := import1c.CheckGate(filepath.Join(sc.Dir, "recon_report.md"), sha); err != nil {
		return err
	}
	first, last := entries[0].Day, entries[0].Day
	for _, e := range entries {
		if e.Day.Before(first) {
			first = e.Day
		}
		if e.Day.After(last) {
			last = e.Day
		}
	}
	term := sc.Load.DebtTermDays
	if term == 0 {
		term = 14
	}
	opts := import1c.Options{ShiftYears: 0, DebtTermDays: term, WindowStart: import1c.Day(first.Year(), 1, 1), Cutoff: last}
	if sc.Load.WindowStart != "" {
		d, err := time.Parse("2006-01-02", sc.Load.WindowStart)
		if err != nil {
			return errors.New("golden: window_start: нужна дата ГГГГ-ММ-ДД")
		}
		opts.WindowStart = d
	}
	if sc.Load.Cutoff != "" {
		d, err := time.Parse("2006-01-02", sc.Load.Cutoff)
		if err != nil {
			return errors.New("golden: cutoff: нужна дата ГГГГ-ММ-ДД")
		}
		opts.Cutoff = d
	}
	res, err := import1c.Run(entries, opts)
	if err != nil {
		return err
	}
	al := import1c.NewAliases()
	al.Assign(res)
	rows := import1c.BuildRows(res, al)
	rows.Facts = import1c.WithLoadedAt(rows.Facts, opts.Cutoff)
	rows.Facts = append(rows.Facts, import1c.ControlFact(import1c.Control(entries, opts, res, al, rows)))
	var control import1c.ControlResult
	_, err = loadclient.Run(db, loadclient.Input{
		ClientID: clientID, Rows: rows, LedgerSHA: sha, Cutoff: opts.Cutoff,
		Verify: func(tx *gorm.DB, stored import1c.Rows) error {
			control = controlFn(entries, opts, res, al, stored)
			if len(control.Findings) > 0 {
				return import1c.ErrControlFailed
			}
			return nil
		},
	})
	if err != nil && errors.Is(err, import1c.ErrControlFailed) {
		return fmt.Errorf("golden: контроль после загрузки нашёл расхождений: %d", len(control.Findings))
	}
	return err
}

// report вызывает отчёт приложения и возвращает его JSON как дерево значений.
func report(ctx context.Context, svc *reports.Service, id uuid.UUID, name string, params map[string]any) (map[string]any, error) {
	period, _ := params["period"].(string)
	year := 0
	if v, ok := params["year"].(float64); ok {
		year = int(v)
	}
	var v any
	var err error
	switch name {
	case "tax_usn":
		v, err = svc.TaxUsn(ctx, id, period, year)
	case "tax_overview":
		v, err = svc.TaxOverview(ctx, id)
	default:
		return nil, fmt.Errorf("golden: неизвестный отчёт %q", name)
	}
	if err != nil {
		return nil, fmt.Errorf("отчёт %s: %v", name, err)
	}
	b, err := json.Marshal(v)
	if err != nil {
		return nil, err
	}
	var doc map[string]any
	if err := json.Unmarshal(b, &doc); err != nil {
		return nil, err
	}
	return doc, nil
}

var indexRE = regexp.MustCompile(`^\d+$`)

// pick достаёт целое по пути вида «year_estimate_kopecks» или «quarters.3.tax_kopecks»; булево даёт 0 или 1.
func pick(doc map[string]any, path string) (int64, error) {
	var cur any = doc
	for _, part := range strings.Split(path, ".") {
		switch x := cur.(type) {
		case map[string]any:
			v, ok := x[part]
			if !ok {
				return 0, fmt.Errorf("в отчёте нет поля %q", path)
			}
			cur = v
		case []any:
			if !indexRE.MatchString(part) {
				return 0, fmt.Errorf("путь %q: ожидался номер элемента", path)
			}
			i, _ := strconv.Atoi(part)
			if i >= len(x) {
				return 0, fmt.Errorf("путь %q: нет элемента %d", path, i)
			}
			cur = x[i]
		default:
			return 0, fmt.Errorf("путь %q выходит за пределы значения", path)
		}
	}
	switch v := cur.(type) {
	case float64:
		if v != float64(int64(v)) {
			return 0, fmt.Errorf("поле %q не целое", path)
		}
		return int64(v), nil
	case bool:
		if v {
			return 1, nil
		}
		return 0, nil
	}
	return 0, fmt.Errorf("поле %q не число", path)
}

// Table печатает таблицу «сценарий / проверка / поле / ожидалось / получено» и возвращает число расхождений.
func Table(w io.Writer, rows []Row) int {
	tw := tabwriter.NewWriter(w, 0, 4, 2, ' ', 0)
	_, _ = fmt.Fprintln(tw, "сценарий\tпроверка\tполе\tожидалось\tполучено\tитог\tпроверено независимо")
	bad := 0
	for _, r := range rows {
		verdict := "совпало"
		got := strconv.FormatInt(r.Got, 10)
		switch {
		case r.Err != "":
			verdict, got = "ОШИБКА: "+r.Err, "-"
			bad++
		case !r.OK:
			verdict = "РАСХОЖДЕНИЕ"
			bad++
		}
		ind := "не проверено независимо"
		if r.Independent {
			ind = "да"
		}
		_, _ = fmt.Fprintf(tw, "%s\t%s\t%s\t%d\t%s\t%s\t%s\n", r.Scenario, r.Check, r.Field, r.Expected, got, verdict, ind)
	}
	_ = tw.Flush()
	return bad
}
