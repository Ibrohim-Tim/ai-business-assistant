package demodata

import (
	"crypto/sha256"
	"encoding/hex"
	"fmt"
	"regexp"
	"testing"
)

// Демо-расходам добавлены ключи платежей. Дата, статья, сумма и описание остались прежними: отпечаток снят до добавления ключей. Если тест
// упал, изменились данные демо (отчёты, ответы чата и эталонные кадры слоя 4 сдвинутся), а не ключи.
const demoExpensesFingerprint = "d5ebd3b0266cd4cc28ab269916871ed5a9f5d95a9a1c755e665631e23aee0aba"

func TestDemoExpensesAreUnchangedByKeys(t *testing.T) {
	h := sha256.New()
	ds := Generate()
	for _, e := range ds.Expenses {
		_, _ = fmt.Fprintf(h, "%s|%s|%d|%s\n", e.Date.Format("2006-01-02"), e.Category, e.AmountKopecks, e.Description)
	}
	if got := hex.EncodeToString(h.Sum(nil)); got != demoExpensesFingerprint || len(ds.Expenses) != 508 {
		t.Errorf("демо-расходы изменились: отпечаток %s, строк %d (ожидалось %s и 508)", got, len(ds.Expenses), demoExpensesFingerprint)
	}
}

func TestDemoExpenseKeysAreUniqueStableAndFree(t *testing.T) {
	hex64 := regexp.MustCompile(`^[0-9a-f]{64}$`)
	a, b := Generate(), Generate()
	seen := map[string]bool{}
	for i, e := range a.Expenses {
		if !hex64.MatchString(e.ExternalKey) || seen[e.ExternalKey] {
			t.Fatalf("расход %d: ключ %q пуст, не 64 знака или повторяется", i, e.ExternalKey)
		}
		seen[e.ExternalKey] = true
		if e.ExternalKey != b.Expenses[i].ExternalKey {
			t.Fatalf("расход %d: ключ меняется между запусками", i)
		}
		if e.Counterparty != "" || e.DocKind != "" {
			t.Errorf("расход %d: у демо нет поставщика и вида документа: %+v", i, e)
		}
	}
}

// Одинаковые по дате, статье и сумме расходы получают разные ключи по порядковому номеру.
func TestAssignExpenseKeysSeparatesIdenticalExpenses(t *testing.T) {
	ds := Generate()
	es := append(ds.Expenses[:0:0], ds.Expenses[0], ds.Expenses[0], ds.Expenses[0])
	assignExpenseKeys(es)
	if es[0].ExternalKey == es[1].ExternalKey || es[1].ExternalKey == es[2].ExternalKey || es[0].ExternalKey == es[2].ExternalKey {
		t.Errorf("ключи одинаковых расходов совпали: %v", []string{es[0].ExternalKey, es[1].ExternalKey, es[2].ExternalKey})
	}
}
