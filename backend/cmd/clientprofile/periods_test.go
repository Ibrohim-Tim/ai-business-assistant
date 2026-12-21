package main

import (
	"strings"
	"testing"

	"assistant-backend/internal/models"
)

// «Доходы» без ставки команда не принимает: умолчания в коде нет; со ставкой принимает, и она хранится как задана.
func TestSetIncomeRegimeNeedsRate(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "Клиент 1")
	code, _, errOut, _ := exec(t, gdb, "set", "--client", c.ID.String(), "--tax-regime", "usn_income")
	if code != 1 || !strings.Contains(errOut, "ставку нужно задать явно") || !strings.Contains(errOut, "Ничего не изменено") {
		t.Fatalf("без ставки: код %d, ошибки %q", code, errOut)
	}
	var n int64
	gdb.Model(&models.TaxProfile{}).Count(&n)
	if n != 0 {
		t.Fatalf("отказ оставил профиль: %d", n)
	}
	code, out, errOut, _ := exec(t, gdb, "set", "--client", c.ID.String(), "--tax-regime", "usn_income", "--rate-bps", "150")
	if code != 0 || errOut != "" || !strings.Contains(out, "Налоговый режим: usn_income") {
		t.Fatalf("со ставкой: код %d, ошибки %q\n%s", code, errOut, out)
	}
	var tp models.TaxProfile
	gdb.Where("client_id = ?", c.ID).First(&tp)
	if tp.RateBps != 150 || tp.MinTaxBps != 0 {
		t.Errorf("ставки в базе: %d и %d", tp.RateBps, tp.MinTaxBps)
	}
	code, _, errOut, _ = exec(t, gdb, "set", "--client", c.ID.String(), "--tax-regime", "usn_income", "--rate-bps", "150", "--min-tax-bps", "100")
	if code != 1 || !strings.Contains(errOut, "Отказ") {
		t.Errorf("минимальный налог у «доходов»: код %d, ошибки %q", code, errOut)
	}
}

func TestPeriodSetShowRemove(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "Клиент 1")
	id := c.ID.String()
	// без налогового профиля периоды не пишутся
	code, _, errOut, _ := exec(t, gdb, "period-set", "--client", id, "--from", "2027-01-01", "--tax-regime", "usn_income_expense", "--rate-bps", "1500", "--min-tax-bps", "100")
	if code != 1 || !strings.Contains(errOut, "сначала задайте режим") {
		t.Fatalf("без профиля: код %d, ошибки %q", code, errOut)
	}
	if code, _, errOut, _ := exec(t, gdb, "set", "--client", id, "--tax-regime", "usn_income", "--rate-bps", "100"); code != 0 {
		t.Fatalf("set: %d %q", code, errOut)
	}
	code, out, errOut, _ := exec(t, gdb, "period-set", "--client", id, "--from", "2027-01-01", "--tax-regime", "usn_income_expense", "--rate-bps", "1500", "--min-tax-bps", "100", "--vat", "payer")
	if code != 0 || errOut != "" {
		t.Fatalf("period-set: код %d, ошибки %q", code, errOut)
	}
	if !strings.Contains(out, "С 2027-01-01: режим usn_income_expense, ставка 1500 б.п., минимальный налог 100 б.п., НДС: плательщик") {
		t.Errorf("строка периода не напечатана:\n%s", out)
	}
	_, out, _, _ = exec(t, gdb, "show", "--client", id)
	if !strings.Contains(out, "С 2027-01-01") || !strings.Contains(out, "Налоговый режим: usn_income\n") {
		t.Errorf("show:\n%s", out)
	}
	// удаление: нет такой даты — отказ, есть — убирается
	code, _, errOut, _ = exec(t, gdb, "period-remove", "--client", id, "--from", "2027-01-02")
	if code != 1 || !strings.Contains(errOut, "периода с такой датой нет") {
		t.Errorf("remove чужой даты: код %d, ошибки %q", code, errOut)
	}
	code, out, _, _ = exec(t, gdb, "period-remove", "--client", id, "--from", "2027-01-01")
	if code != 0 || strings.Contains(out, "С 2027-01-01") {
		t.Errorf("remove: код %d\n%s", code, out)
	}
}

func TestPeriodUsageErrors(t *testing.T) {
	gdb := newDB(t)
	c := mkClient(t, gdb, "Клиент 1").ID.String()
	cases := []struct {
		args []string
		want string
	}{
		{[]string{"period-set", "--client", c, "--tax-regime", "usn_income", "--rate-bps", "100"}, "--from обязателен"},
		{[]string{"period-set", "--client", c, "--from", "01.01.2027", "--tax-regime", "usn_income", "--rate-bps", "100"}, "ГГГГ-ММ-ДД"},
		{[]string{"period-set", "--client", c, "--from", "2027-01-01", "--rate-bps", "100"}, "--tax-regime обязателен"},
		{[]string{"period-set", "--client", c, "--from", "2027-01-01", "--tax-regime", "usn_income"}, "--rate-bps обязателен"},
		{[]string{"period-set", "--client", c, "--from", "2027-01-01", "--tax-regime", "usn_income_expense", "--rate-bps", "1500"}, "--min-tax-bps обязателен"},
		{[]string{"period-set", "--client", c, "--from", "2027-01-01", "--tax-regime", "usn_income", "--rate-bps", "100", "--min-tax-bps", "100"}, "недопустимое значение"},
		{[]string{"period-set", "--client", c, "--from", "2027-01-01", "--tax-regime", "osno", "--rate-bps", "100"}, "недопустимое значение"},
		{[]string{"period-set", "--client", c, "--from", "2027-01-01", "--tax-regime", "usn_income", "--rate-bps", "100", "--vat", "maybe"}, "--vat"},
		{[]string{"period-set", "--client", c, "--from", "1999-01-01", "--tax-regime", "usn_income", "--rate-bps", "100"}, "недопустимое значение"},
		{[]string{"period-remove", "--client", c}, "--from обязателен"},
	}
	for _, tc := range cases {
		code, _, errOut, dbCalls := exec(t, gdb, tc.args...)
		if code != 2 || !strings.Contains(errOut, tc.want) || dbCalls != 0 {
			t.Errorf("%v: код %d, база открыта %d раз, ошибки %q (ждали %q)", tc.args, code, dbCalls, errOut, tc.want)
		}
	}
	// режим без расчёта ставок не требует
	if code, _, errOut, _ := exec(t, gdb, "set", "--client", c, "--tax-regime", "usn_income", "--rate-bps", "100"); code != 0 {
		t.Fatalf("set: %d %q", code, errOut)
	}
	if code, _, errOut, _ := exec(t, gdb, "period-set", "--client", c, "--from", "2027-01-01", "--tax-regime", "osno"); code != 0 {
		t.Errorf("ОСНО без ставок: код %d, ошибки %q", code, errOut)
	}
}
