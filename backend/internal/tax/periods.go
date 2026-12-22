package tax

import (
	"errors"
	"sort"
	"strconv"
	"time"

	"assistant-backend/internal/models"
)

// ErrNoPeriods — у налогового профиля нет ни одного периода.
var ErrNoPeriods = errors.New("tax: у налогового профиля нет периодов")

// ErrDuplicateFrom — два периода начинаются с одной даты.
var ErrDuplicateFrom = errors.New("tax: два периода профиля с одной датой начала")

// Supports — режимы, по которым пакет считает налог: УСН «доходы минус расходы» и УСН «доходы». Остальные известные режимы расчёта не
// имеют, по ним ответа с цифрами нет вовсе.
func Supports(regime string) bool {
	return regime == models.TaxRegimeUSNIncomeExpense || regime == models.TaxRegimeUSNIncome
}

// ProfilePeriod — налоговые условия клиента с даты From (включительно) до начала следующего периода. Ставки хранятся в данных профиля,
// в коде их нет. VATPayer nil — статус плательщика НДС неизвестен.
type ProfilePeriod struct {
	From      time.Time
	Regime    string
	RateBps   int64
	MinTaxBps int64
	VATPayer  *bool
}

// Timeline — периоды профиля по возрастанию даты начала. Первый период действует и на даты до своего начала (до него условий нет, и
// «с начала учёта» означает именно его): пробелов на оси дат не бывает.
type Timeline []ProfilePeriod

// NewTimeline сортирует периоды по дате начала и отвергает пустой список и повтор даты.
func NewTimeline(ps []ProfilePeriod) (Timeline, error) {
	if len(ps) == 0 {
		return nil, ErrNoPeriods
	}
	out := append(Timeline(nil), ps...)
	sort.SliceStable(out, func(i, j int) bool { return out[i].From.Before(out[j].From) })
	for i := 1; i < len(out); i++ {
		if out[i].From.Equal(out[i-1].From) {
			return nil, ErrDuplicateFrom
		}
	}
	return out, nil
}

// At — период, действующий на дату d: последний с началом не позже d; до начала первого периода действует первый.
func (t Timeline) At(d time.Time) ProfilePeriod {
	cur := t[0]
	for _, p := range t[1:] {
		if p.From.After(d) {
			break
		}
		cur = p
	}
	return cur
}

// Segment — часть окна расчёта, на которой действует один период профиля; даты включительно.
type Segment struct {
	From, To time.Time
	ProfilePeriod
}

// Segments режет окно [from, to] по датам смены профиля. Окно без дней (to раньше from) даёт пустой список.
func (t Timeline) Segments(from, to time.Time) []Segment {
	if to.Before(from) {
		return nil
	}
	var out []Segment
	for i, p := range t {
		start := p.From
		if i == 0 || start.Before(from) {
			start = from
		}
		end := to
		if i+1 < len(t) {
			if dayBefore := t[i+1].From.AddDate(0, 0, -1); dayBefore.Before(end) {
				end = dayBefore
			}
		}
		if start.After(end) {
			continue
		}
		out = append(out, Segment{From: start, To: end, ProfilePeriod: p})
	}
	return out
}

// UnsupportedIn — на окне [from, to] есть отрезок с режимом, по которому расчёта нет.
func (t Timeline) UnsupportedIn(from, to time.Time) bool {
	for _, s := range t.Segments(from, to) {
		if !Supports(s.Regime) {
			return true
		}
	}
	return false
}

// ObjectChangeError — внутри календарного года объект налогообложения менялся: за один налоговый период (год) он один (НК РФ, ст. 346.14, п. 2).
type ObjectChangeError struct{ Year int }

func (e ObjectChangeError) Error() string {
	return "tax: объект налогообложения нельзя менять внутри года (" + strconv.Itoa(e.Year) + ")"
}

// CheckObjectPerYear отвечает ошибкой, если в каком-то календарном году, затронутом историей, действуют два разных объекта (УСН «доходы» и
// УСН «доходы минус расходы»). Другие режимы объектом не считаются: переход на режим без расчёта или с него это не смена объекта, а смена
// режима, и расчёт по такому году всё равно закрыт (Compute).
func CheckObjectPerYear(t Timeline) error {
	// первый период действует и до своего начала, поэтому один период конфликта не даёт, а годы до начала второго видят только первый
	if len(t) < 2 {
		return nil
	}
	for year := t[1].From.Year(); year <= t[len(t)-1].From.Year(); year++ {
		first := ""
		for _, s := range t.Segments(time.Date(year, time.January, 1, 0, 0, 0, 0, time.UTC), time.Date(year, time.December, 31, 0, 0, 0, 0, time.UTC)) {
			if !Supports(s.Regime) {
				continue
			}
			if first == "" {
				first = s.Regime
			} else if first != s.Regime {
				return ObjectChangeError{Year: year}
			}
		}
	}
	return nil
}
