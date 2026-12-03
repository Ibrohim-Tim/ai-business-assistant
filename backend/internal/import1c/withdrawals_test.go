package import1c

import (
	"testing"
	"time"

	"assistant-backend/internal/models"
)

// Ожидания посчитаны вручную по проводкам world(): касса 50 растёт на 300 ₽ в январе (проводка 10 января) и на 10 ₽ в апреле (2 апреля),
// заём 66 на 900 ₽ в марте это прочее движение денег. Даты сдвинуты на два года.

type wkey struct {
	month time.Time
	kind  string
}

func withdrawalMap(ws []models.CashWithdrawal) map[wkey]int64 {
	m := map[wkey]int64{}
	for _, w := range ws {
		m[wkey{w.Month, w.Kind}] += w.AmountKopecks
	}
	return m
}

func TestWithdrawalsOfTheSyntheticWorld(t *testing.T) {
	_, _, _, rows := newWorld(t)
	want := map[wkey]int64{
		{Day(2025, 1, 1), models.WithdrawalCashNotBooked}: rub(300),
		{Day(2025, 4, 1), models.WithdrawalCashNotBooked}: rub(10),
		{Day(2025, 3, 1), models.WithdrawalOtherMovement}: rub(900),
	}
	got := withdrawalMap(rows.Withdrawals)
	if len(got) != len(want) || len(rows.Withdrawals) != len(want) {
		t.Fatalf("строк %d, ожидалось %d: %v", len(rows.Withdrawals), len(want), rows.Withdrawals)
	}
	for k, v := range want {
		if got[k] != v {
			t.Errorf("%s %s: %d, ожидалось %d", k.month.Format("2006-01"), k.kind, got[k], v)
		}
	}
}

func TestOpeningCashIsNotCountedAsFirstMonthWithdrawal(t *testing.T) {
	o := testOpts
	o.Cutoff = Day(2023, 4, 30)
	es := append(book(ent{date: "2022-12-15", dt: "50.01", kt: "000", kop: rub(700)}), world()...)
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	rows := BuildRows(r, al)
	if got := withdrawalMap(rows.Withdrawals)[wkey{Day(2025, 1, 1), models.WithdrawalCashNotBooked}]; got != rub(300) {
		t.Errorf("январь: %d, ожидалось 30000 (касса до окна 700 ₽ не считается)", got)
	}
}

func TestCashPaidInToTheBankGivesNegativeMonth(t *testing.T) {
	o := testOpts
	o.Cutoff = Day(2023, 4, 30)
	es := append(world(), book(ent{date: "2023-04-10", dt: "51", kt: "50.01", kop: rub(120)})...)
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	rows := BuildRows(r, al)
	if got := withdrawalMap(rows.Withdrawals)[wkey{Day(2025, 4, 1), models.WithdrawalCashNotBooked}]; got != rub(10)-rub(120) {
		t.Errorf("апрель: %d, ожидалось −11000 (внесено в кассу 120 ₽, поступило 10 ₽)", got)
	}
	if c := Control(es, o, r, al, rows); len(c.Findings) != 0 {
		t.Errorf("контроль нашёл расхождения: %v", c.Findings)
	}
}

func TestControlCoversWithdrawals(t *testing.T) {
	o, r, al, rows := newWorld(t)
	c := Control(world(), o, r, al, rows)
	if c.Compared["С9 сходимость остатка, дохода, расхода и изъятий"] == 0 {
		t.Fatal("С9 ничего не сравнила")
	}
	mut := map[string]func(rows *Rows){
		"подмена суммы изъятия": func(rows *Rows) { rows.Withdrawals[aprilCash(rows)].AmountKopecks++ },
		"потеря месяца изъятия": func(rows *Rows) {
			i := aprilCash(rows)
			rows.Withdrawals = append(rows.Withdrawals[:i], rows.Withdrawals[i+1:]...)
		},
		"потеря прочего движения": func(rows *Rows) { rows.Withdrawals = dropKind(rows.Withdrawals, models.WithdrawalOtherMovement) },
		"обратный знак изъятия": func(rows *Rows) {
			i := aprilCash(rows)
			rows.Withdrawals[i].AmountKopecks = -rows.Withdrawals[i].AmountKopecks
		},
		"изъятие в другом месяце": func(rows *Rows) {
			i := aprilCash(rows)
			rows.Withdrawals[i].Month = rows.Withdrawals[i].Month.AddDate(0, -1, 0)
		},
		"прирост кассы как расход": func(rows *Rows) { rows.Withdrawals = dropKind(rows.Withdrawals, models.WithdrawalCashNotBooked) },
	}
	for name, f := range mut {
		t.Run(name, func(t *testing.T) {
			o, r, al, rows := newWorld(t)
			f(&rows)
			if c := Control(world(), o, r, al, rows); !controlHas(c, "С9") {
				t.Errorf("не поймано: %v", c.Findings)
			}
		})
	}
}

// aprilCash — индекс строки прироста кассы за апрель (январь первый месяц окна, С9 его не проверяет).
func aprilCash(rows *Rows) int {
	for i, w := range rows.Withdrawals {
		if w.Kind == models.WithdrawalCashNotBooked && w.Month.Equal(Day(2025, 4, 1)) {
			return i
		}
	}
	panic("нет строки кассы за апрель")
}

func dropKind(ws []models.CashWithdrawal, kind string) []models.CashWithdrawal {
	var out []models.CashWithdrawal
	for _, w := range ws {
		if w.Kind != kind {
			out = append(out, w)
		}
	}
	return out
}

func TestNoWithdrawalsWithoutCashOrMovements(t *testing.T) {
	o := testOpts
	o.Cutoff = Day(2023, 2, 28)
	es := book(
		ent{date: "2022-12-31", dt: "51", kt: "000", kop: rub(5000)},
		ent{date: "2023-01-15", dt: "62.Р", kt: "90.01.1", kop: rub(150), sd: [3]string{"Розничный покупатель"}, sk: [3]string{"Розничная торговля"}},
		ent{date: "2023-01-16", dt: "51", kt: "62.Р", kop: rub(150), sk: [3]string{"Розничный покупатель"}},
	)
	r := mustRun(t, es, o)
	al := NewAliases()
	al.Assign(r)
	if rows := BuildRows(r, al); len(rows.Withdrawals) != 0 {
		t.Errorf("строки изъятий у клиента без кассы и прочих движений: %v", rows.Withdrawals)
	}
}
