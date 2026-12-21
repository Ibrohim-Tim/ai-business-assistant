package reports_test

import (
	"context"
	"encoding/json"
	"testing"

	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/testutil"
)

func i64(v int64) *int64 { return &v }

// Состав остатка последнего снимка: расчётный счёт и деньги в пути только вместе и только если их сумма равна остатку; касса отдельно и в
// остаток не входит; нулевые части не отдаются; главная цифра остатка не меняется.
func TestBalanceChartBreakdown(t *testing.T) {
	asOf := dayOf(2026, 12, 14)
	cases := []struct {
		name                               string
		balance                            int64
		account, transit, cash             *int64
		wantAccount, wantTransit, wantCash *int64
		wantWithCash                       *int64
	}{
		{name: "состава нет", balance: 1000},
		{name: "счёт и в пути сходятся", balance: 1000, account: i64(700), transit: i64(300), wantAccount: i64(700), wantTransit: i64(300)},
		{name: "не сходятся на копейку", balance: 1000, account: i64(700), transit: i64(301)},
		{name: "не сходятся в другую сторону", balance: 1000, account: i64(699), transit: i64(300)},
		{name: "в пути ноль: нечего показывать", balance: 1000, account: i64(1000), transit: i64(0)},
		{name: "только счёт", balance: 1000, account: i64(1000)},
		{name: "только в пути", balance: 1000, transit: i64(300)},
		{name: "касса", balance: 1000, cash: i64(500), wantCash: i64(500), wantWithCash: i64(1500)},
		{name: "касса отрицательная", balance: 1000, cash: i64(-200), wantCash: i64(-200), wantWithCash: i64(800)},
		{name: "касса ноль", balance: 1000, cash: i64(0)},
		{name: "всё вместе", balance: 1000, account: i64(600), transit: i64(400), cash: i64(250),
			wantAccount: i64(600), wantTransit: i64(400), wantCash: i64(250), wantWithCash: i64(1250)},
	}
	for _, c := range cases {
		t.Run(c.name, func(t *testing.T) {
			db := testutil.NewDB(t)
			svc := &reports.Service{DB: db}
			cl := testutil.CreateClient(t, db, "Клиент", "")
			// более ранний снимок с другими значениями не должен влиять
			if err := db.Create(&models.BalanceSnapshot{ClientID: cl.ID, Date: asOf.AddDate(0, 0, -1), BalanceKopecks: 50,
				AccountBalanceKopecks: i64(10), TransitBalanceKopecks: i64(40), CashBalanceKopecks: i64(9999)}).Error; err != nil {
				t.Fatal(err)
			}
			if err := db.Create(&models.BalanceSnapshot{ClientID: cl.ID, Date: asOf, BalanceKopecks: c.balance,
				AccountBalanceKopecks: c.account, TransitBalanceKopecks: c.transit, CashBalanceKopecks: c.cash}).Error; err != nil {
				t.Fatal(err)
			}
			chart, err := svc.ChartBalanceSeries(context.Background(), cl.ID, "", 6)
			if err != nil {
				t.Fatal(err)
			}
			if chart.BalanceKopecks == nil || *chart.BalanceKopecks != c.balance {
				t.Fatalf("главная цифра остатка изменилась: %v", chart.BalanceKopecks)
			}
			wantNil := c.wantAccount == nil && c.wantTransit == nil && c.wantCash == nil
			if wantNil != (chart.Breakdown == nil) {
				t.Fatalf("состав: %+v, ожидался nil=%v", chart.Breakdown, wantNil)
			}
			if chart.Breakdown == nil {
				raw, _ := json.Marshal(chart)
				var m map[string]any
				_ = json.Unmarshal(raw, &m)
				if _, has := m["breakdown"]; has {
					t.Error("ключ breakdown есть в ответе без состава")
				}
				return
			}
			eq := func(name string, got, want *int64) {
				if (got == nil) != (want == nil) || (got != nil && *got != *want) {
					t.Errorf("%s: %v, ожидалось %v", name, got, want)
				}
			}
			b := chart.Breakdown
			eq("счёт", b.AccountKopecks, c.wantAccount)
			eq("в пути", b.TransitKopecks, c.wantTransit)
			eq("касса", b.CashKopecks, c.wantCash)
			eq("с кассой", b.WithCashKopecks, c.wantWithCash)
		})
	}
}

// Состав чужого клиента в ответ не попадает.
func TestBalanceChartBreakdownIsPerClient(t *testing.T) {
	db := testutil.NewDB(t)
	svc := &reports.Service{DB: db}
	mine := testutil.CreateClient(t, db, "Мой", "")
	other := testutil.CreateClient(t, db, "Чужой", "")
	d := dayOf(2026, 12, 14)
	for _, s := range []models.BalanceSnapshot{
		{ClientID: mine.ID, Date: d, BalanceKopecks: 1000},
		{ClientID: other.ID, Date: d.AddDate(0, 0, 1), BalanceKopecks: 5000, CashBalanceKopecks: i64(777)},
	} {
		if err := db.Create(&s).Error; err != nil {
			t.Fatal(err)
		}
	}
	chart, err := svc.ChartBalanceSeries(context.Background(), mine.ID, "", 6)
	if err != nil {
		t.Fatal(err)
	}
	if chart.Breakdown != nil {
		t.Errorf("состав чужого клиента: %+v", chart.Breakdown)
	}
}
