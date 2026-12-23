package main

import (
	"bytes"
	"strings"
	"testing"

	"assistant-backend/internal/demoenrich"
)

func TestPrintEnrich(t *testing.T) {
	for name, tc := range map[string]struct {
		rep  demoenrich.Report
		want string
	}{
		"всё добавлено":   {demoenrich.Report{TaxProfileAdded: true, SplitAdded: true, Stores: 4}, "Налоговый профиль: добавлен. Разбивка по магазинам: построена (магазинов: 4).\n"},
		"всё уже было":    {demoenrich.Report{Stores: 4}, "Налоговый профиль: уже был. Разбивка по магазинам: уже есть (магазинов: 4).\n"},
		"только профиль":  {demoenrich.Report{TaxProfileAdded: true, Stores: 3}, "Налоговый профиль: добавлен. Разбивка по магазинам: уже есть (магазинов: 3).\n"},
		"только разбивка": {demoenrich.Report{SplitAdded: true, Stores: 4}, "Налоговый профиль: уже был. Разбивка по магазинам: построена (магазинов: 4).\n"},
	} {
		var b bytes.Buffer
		printEnrich(&b, tc.rep)
		if b.String() != tc.want {
			t.Errorf("%s: %q, ожидалось %q", name, b.String(), tc.want)
		}
		if strings.Contains(b.String(), "ООО") {
			t.Errorf("%s: в строке название клиента", name)
		}
	}
}

func TestPrintProfile(t *testing.T) {
	for name, tc := range map[string]struct {
		rep  demoenrich.Report
		want string
	}{
		"добавлен": {demoenrich.Report{ClientProfileAdded: true}, "Профиль клиента: добавлен.\n"},
		"уже был":  {demoenrich.Report{}, "Профиль клиента: уже был.\n"},
	} {
		var b bytes.Buffer
		printProfile(&b, tc.rep)
		if b.String() != tc.want {
			t.Errorf("%s: %q, ожидалось %q", name, b.String(), tc.want)
		}
	}
}

func TestPrintMargin(t *testing.T) {
	var b strings.Builder
	printMargin(&b, demoenrich.Report{MarginDays: 1200})
	if got := b.String(); got != "Свёртка продаж с себестоимостью (валовая прибыль): добавлена (дней магазинов: 1200).\n" {
		t.Errorf("добавлено: %q", got)
	}
	b.Reset()
	printMargin(&b, demoenrich.Report{})
	if got := b.String(); got != "Свёртка продаж с себестоимостью (валовая прибыль): уже есть.\n" {
		t.Errorf("уже есть: %q", got)
	}
}

func TestPrintBreakdown(t *testing.T) {
	var b strings.Builder
	printBreakdown(&b, demoenrich.Report{BreakdownRows: 365})
	if got := b.String(); got != "Состав остатка (счёт и деньги в пути): добавлен у 365 дней.\n" {
		t.Errorf("добавлено: %q", got)
	}
	b.Reset()
	printBreakdown(&b, demoenrich.Report{})
	if got := b.String(); got != "Состав остатка (счёт и деньги в пути): уже есть.\n" {
		t.Errorf("уже есть: %q", got)
	}
}
