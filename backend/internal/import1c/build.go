package import1c

import (
	"encoding/json"
	"fmt"
	"io"
	"os"
	"sort"
	"time"

	"assistant-backend/internal/models"
)

// Aliases — псевдонимы контрагентов («Поставщик 017», «Покупатель 003»). Ключ это NormName имени; таблица лежит вне репозитория (права 600)
// и стабильна между запусками: новые контрагенты получают следующие номера.
type Aliases struct {
	Payables    map[string]int `json:"payables"`
	Receivables map[string]int `json:"receivables"`
}

// NewAliases — пустая таблица.
func NewAliases() *Aliases {
	return &Aliases{Payables: map[string]int{}, Receivables: map[string]int{}}
}

// LoadAliases читает таблицу; нет файла это пустая таблица.
func LoadAliases(path string) (*Aliases, error) {
	b, err := os.ReadFile(path)
	if os.IsNotExist(err) {
		return NewAliases(), nil
	}
	if err != nil {
		return nil, fmt.Errorf("таблица псевдонимов не читается")
	}
	a := NewAliases()
	if err := json.Unmarshal(b, a); err != nil {
		return nil, fmt.Errorf("таблица псевдонимов повреждена")
	}
	if a.Payables == nil {
		a.Payables = map[string]int{}
	}
	if a.Receivables == nil {
		a.Receivables = map[string]int{}
	}
	return a, nil
}

// Save пишет таблицу с правами 600.
func (a *Aliases) Save(path string) error {
	b, err := json.MarshalIndent(a, "", " ")
	if err != nil {
		return err
	}
	tmp := path + ".tmp"
	if err := os.WriteFile(tmp, b, 0o600); err != nil {
		return fmt.Errorf("таблица псевдонимов не записана")
	}
	if err := os.Chmod(tmp, 0o600); err != nil {
		return err
	}
	return os.Rename(tmp, path)
}

// Assign выдаёт номера всем контрагентам результата в порядке их появления в книге (существующие не меняются).
func (a *Aliases) Assign(r *Result) {
	next := func(m map[string]int) int {
		mx := 0
		for _, v := range m {
			if v > mx {
				mx = v
			}
		}
		return mx + 1
	}
	for _, k := range r.Order60 {
		if _, ok := a.Payables[k]; !ok {
			a.Payables[k] = next(a.Payables)
		}
	}
	for _, k := range r.Order62 {
		if _, ok := a.Receivables[k]; !ok {
			a.Receivables[k] = next(a.Receivables)
		}
	}
}

// PayableName и ReceivableName — псевдоним контрагента; пустая строка, если номера нет (это ошибка вызывающего).
func (a *Aliases) PayableName(key string) string {
	return fmt.Sprintf("Поставщик %03d", a.Payables[key])
}
func (a *Aliases) ReceivableName(key string) string {
	return fmt.Sprintf("Покупатель %03d", a.Receivables[key])
}

// Rows — строки шести таблиц данных пилотного клиента (без client_id).
type Rows struct {
	Balances    []models.BalanceSnapshot
	Incomes     []models.Income
	Expenses    []models.Expense
	Receivables []models.Receivable
	Payables    []models.Payable
	// DebtHistory — остаток долга контрагента на конец месяца (динамика карточки «Долги»); при чтении из базы не заполняется.
	DebtHistory []models.DebtHistory
	Deadlines   []models.Deadline
	// Facts — сведения загрузчика для экрана «Контроль учёта» (docs/design/control.md); значение известно всегда, поэтому строка есть и при нуле.
	Facts []models.DataFact
	// Withdrawals — месячные суммы изъятий и прочих движений денег (docs/design/cash-withdrawals.md); нулевые месяцы строк не дают.
	Withdrawals []models.CashWithdrawal
}

// AsOf — as_of пилота: отсечка, сдвинутая на ShiftYears.
func AsOf(o Options) time.Time { return ShiftDate(o.Cutoff, o.ShiftYears) }

// BuildRows переводит результат движка в строки базы: даты сдвинуты на ShiftYears, потоки сложены по дню и категории, контрагенты псевдонимами.
func BuildRows(r *Result, al *Aliases) Rows {
	o := r.Opts
	var rows Rows
	// остаток по дням: два дня оригинала, попавшие на одну дату сдвига (28 и 29 февраля), дают одну строку, берётся последний (конец дня)
	for _, b := range r.Balances {
		d := ShiftDate(b.Date, o.ShiftYears)
		receipts, payments, cash, account, transit := b.Receipts, b.Payments, b.Cash50, b.Account51, b.Transit57
		snap := models.BalanceSnapshot{Date: d, BalanceKopecks: b.Money, AccountReceiptsKopecks: &receipts, AccountPaymentsKopecks: &payments, CashBalanceKopecks: &cash,
			AccountBalanceKopecks: &account, TransitBalanceKopecks: &transit}
		if n := len(rows.Balances); n > 0 && rows.Balances[n-1].Date.Equal(d) {
			receipts += *rows.Balances[n-1].AccountReceiptsKopecks
			payments += *rows.Balances[n-1].AccountPaymentsKopecks
			rows.Balances[n-1] = snap
			continue
		}
		rows.Balances = append(rows.Balances, snap)
	}
	type key struct {
		d   time.Time
		cat string
	}
	inc := map[key]int64{}
	incVAT := map[key]int64{}
	for _, f := range r.Flows {
		if f.Income {
			k := key{ShiftDate(f.Date, o.ShiftYears), f.Category}
			inc[k] += f.Amount
			incVAT[k] += f.VAT
		}
	}
	sortedKeys := func(m map[key]int64) []key {
		ks := make([]key, 0, len(m))
		for k, v := range m {
			if v != 0 {
				ks = append(ks, k)
			}
		}
		sort.Slice(ks, func(i, j int) bool {
			if !ks[i].d.Equal(ks[j].d) {
				return ks[i].d.Before(ks[j].d)
			}
			return ks[i].cat < ks[j].cat
		})
		return ks
	}
	for _, k := range sortedKeys(inc) {
		rows.Incomes = append(rows.Incomes, models.Income{Category: k.cat, AmountKopecks: inc[k], VATKopecks: incVAT[k], Date: k.d})
	}
	// расходы по одному платежу: сумма, категория, дата сдвинута, поставщик псевдонимом, вид документа, стабильный ключ платежа
	seen := map[string]int{}
	for _, f := range r.Flows {
		if f.Income || f.Amount == 0 {
			continue
		}
		n := seen[f.Ref.Base]
		seen[f.Ref.Base]++
		ex := models.Expense{Category: f.Category, AmountKopecks: f.Amount, Date: ShiftDate(f.Date, o.ShiftYears), DocKind: f.Ref.Doc, PayrollPart: f.PayrollPart}
		if f.Ref.Base != "" {
			ex.ExternalKey = ExpenseKey(f.Ref.Base, n)
		}
		if _, ok := al.Payables[f.Ref.CP]; ok && f.Ref.CP != "" {
			ex.Counterparty = al.PayableName(f.Ref.CP)
		}
		rows.Expenses = append(rows.Expenses, ex)
	}
	sort.SliceStable(rows.Expenses, func(i, j int) bool {
		a, b := rows.Expenses[i], rows.Expenses[j]
		if !a.Date.Equal(b.Date) {
			return a.Date.Before(b.Date)
		}
		if a.Category != b.Category {
			return a.Category < b.Category
		}
		return a.ExternalKey < b.ExternalKey
	})
	due := func(d time.Time) *time.Time {
		x := ShiftDate(d, o.ShiftYears).AddDate(0, 0, o.DebtTermDays)
		return &x
	}
	// срока оплаты в выгрузке нет: DocumentDate — дата документа, срок = дата документа + срок клиента (Recompute пересчитывает его при
	// записи в базу и при смене настройки), TermAssumed помечает такие долги
	doc := func(d time.Time) *time.Time { x := ShiftDate(d, o.ShiftYears); return &x }
	for _, it := range r.Receivables {
		rows.Receivables = append(rows.Receivables, models.Receivable{CounterpartyName: al.ReceivableName(it.Key), AmountKopecks: it.Amount, DueDate: due(it.Date), DocumentDate: doc(it.Date), TermAssumed: true})
	}
	for _, it := range r.Payables {
		rows.Payables = append(rows.Payables, models.Payable{CounterpartyName: al.PayableName(it.Key), AmountKopecks: it.Amount, DueDate: due(it.Date), DocumentDate: doc(it.Date), TermAssumed: true})
	}
	for _, h := range r.DebtHistory {
		side, name := models.DebtSideSupplier, al.PayableName(h.Key)
		if h.Income {
			side, name = models.DebtSideCustomer, al.ReceivableName(h.Key)
		}
		rows.DebtHistory = append(rows.DebtHistory, models.DebtHistory{Side: side, Counterparty: name, Month: ShiftDate(h.Month, o.ShiftYears), AmountKopecks: h.Amount})
	}
	rows.Deadlines = BuildDeadlines(AsOf(o), r.TaxCredit)
	rows.Withdrawals = BuildWithdrawals(r)
	rows.Facts = BuildFacts(r)
	return rows
}

// BuildWithdrawals считает по месяцам прирост кассы 50 (cash_not_booked: деньги ушли из остатка 51+57 в кассу) и прочие движения денег
// (other_movement: займы, взносы собственника, основные средства; влияние на 50+51+57). Месяц это месяц оригинала, год сдвинут на ShiftYears.
// Прирост кассы за месяц это Cash50 на последний день месяца в окне минус Cash50 на последний день предыдущего (для первого месяца минус
// Cash50 до окна). Нулевые суммы строк не дают: у клиента без изъятий таблица пуста.
func BuildWithdrawals(r *Result) []models.CashWithdrawal {
	o := r.Opts
	monthStart := func(d time.Time) time.Time { return Day(d.Year()+o.ShiftYears, d.Month(), 1) }
	cash := map[time.Time]int64{}
	prev := r.OpeningCash50
	var months []time.Time
	var cur time.Time
	for _, b := range r.Balances {
		m := monthStart(b.Date)
		if !m.Equal(cur) {
			months = append(months, m)
			cur = m
		}
		cash[m] = b.Cash50 // последний день месяца в окне перезаписывает предыдущие
	}
	for _, m := range months {
		c := cash[m]
		cash[m] = c - prev
		prev = c
	}
	other, transit := map[time.Time]int64{}, map[time.Time]int64{}
	for _, x := range r.Excluded {
		if x.Class == ExCardTransit {
			transit[monthStart(x.Date)] += x.Effect
			continue
		}
		other[monthStart(x.Date)] += x.Effect
	}
	var out []models.CashWithdrawal
	for _, m := range months {
		if v := cash[m]; v != 0 {
			out = append(out, models.CashWithdrawal{Month: m, Kind: models.WithdrawalCashNotBooked, AmountKopecks: v})
		}
		if v := other[m]; v != 0 {
			out = append(out, models.CashWithdrawal{Month: m, Kind: models.WithdrawalOtherMovement, AmountKopecks: v})
		}
		if v := transit[m]; v != 0 {
			out = append(out, models.CashWithdrawal{Month: m, Kind: models.WithdrawalCardTransit, AmountKopecks: v})
		}
	}
	return out
}

// BuildDeadlines строит сроки налогов и отчётности на шесть месяцев вперёд от as_of (окно налогового календаря) по календарю правил. Суммы: остаток соответствующего счёта 68 или 69 на
// отсечку (кредит), только если он определяется однозначно (положителен) и только у ближайшего срока этого вида; иначе пусто (решение В6).
func BuildDeadlines(asOf time.Time, taxCredit map[string]int64) []models.Deadline {
	type spec struct {
		title string
		month func(m time.Month) bool
		day   int
		acct  string
	}
	all := func(time.Month) bool { return true }
	specs := []spec{
		{"Уведомление об исчисленных налогах и взносах", all, 25, ""},
		{"Единый налоговый платёж", all, 28, "68.90"},
		{"Аванс по УСН", func(m time.Month) bool { return m == time.April || m == time.July || m == time.October }, 28, "68.12"},
		{"Налог по УСН за год и декларация", func(m time.Month) bool { return m == time.March }, 25, ""},
		{"6-НДФЛ и расчёт по страховым взносам", func(m time.Month) bool {
			return m == time.February || m == time.April || m == time.July || m == time.October
		}, 25, ""},
	}
	end := asOf.AddDate(0, 6, 0)
	var out []models.Deadline
	used := map[string]bool{}
	for d := Day(asOf.Year(), asOf.Month(), 1); !d.After(end); d = d.AddDate(0, 1, 0) {
		for _, sp := range specs {
			if !sp.month(d.Month()) {
				continue
			}
			due := NextWorkday(Day(d.Year(), d.Month(), sp.day))
			if due.Before(asOf) || due.After(end) {
				continue
			}
			dl := models.Deadline{Title: sp.title, DueDate: due}
			if sp.acct != "" && !used[sp.title] {
				used[sp.title] = true
				if v := taxCredit[sp.acct]; v > 0 {
					amount := v
					dl.AmountKopecks = &amount
				}
			}
			out = append(out, dl)
		}
	}
	sort.SliceStable(out, func(i, j int) bool {
		if !out[i].DueDate.Equal(out[j].DueDate) {
			return out[i].DueDate.Before(out[j].DueDate)
		}
		return out[i].Title < out[j].Title
	})
	return out
}

// WriteJSON — вспомогательная запись структуры (для отчётов и тестов).
func WriteJSON(w io.Writer, v any) error {
	enc := json.NewEncoder(w)
	enc.SetIndent("", " ")
	return enc.Encode(v)
}

// SourceNote — подпись источника данных на экране «Качество данных».
const SourceNote = "1С, выгрузка проводок"

// BuildFacts — сведения загрузчика, известные по книге: источник, дата загрузки (дата в UTC, её ставит вызывающий через WithLoadedAt), авансы
// поставщикам на отсечку и дубли проводок. Сверку загрузчика добавляет ControlFact после контроля.
func BuildFacts(r *Result) []models.DataFact {
	var advCount int
	var advSum int64
	for _, v := range r.AdvancePaid {
		if v > 0 {
			advCount++
			advSum += v
		}
	}
	return []models.DataFact{
		{Key: models.FactSource, Note: SourceNote},
		{Key: models.FactSupplierAdvances, Count: advCount, AmountKopecks: advSum},
		{Key: models.FactDuplicateEntries, Count: r.DuplicateEntries, AmountKopecks: r.DuplicateAmount},
	}
}

// WithLoadedAt добавляет сведение «когда загружено» (дата в Note, ГГГГ-ММ-ДД).
func WithLoadedAt(facts []models.DataFact, loadedAt time.Time) []models.DataFact {
	return append(facts, models.DataFact{Key: models.FactLoadedAt, Note: loadedAt.Format("2006-01-02")})
}

// ControlFact — итог сверки загрузчика (С6–С9): Count это сколько значений сравнено, AmountKopecks число расхождений.
func ControlFact(c ControlResult) models.DataFact {
	var compared int
	for _, n := range c.Compared {
		compared += n
	}
	return models.DataFact{Key: models.FactLoaderControl, Count: compared, AmountKopecks: int64(len(c.Findings))}
}
