package reports

import (
	"context"
	"sort"
	"strings"

	"github.com/google/uuid"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/models"
)

// Эффективная категория расхода (docs/design/expenses.md). Загрузчик пишет в expenses категорию, которую смог определить; решения пользователя
// лежат в отдельных таблицах, которые загрузчик не трогает: expense_fixes (категория одного платежа по ключу платежа) и expense_rules
// («запомнить для поставщика»: действует только на платежи без категории). Читают расходы всегда через этот подзапрос: так отчёт «расходы»,
// ряды графиков, правила «Обзора» и чат видят одни и те же категории, а перезагрузка импорта решений не стирает.
//
// Единственный параметр подзапроса — id клиента. Соединения не размножают строки: у исправления уникальна пара (клиент, ключ платежа), у
// правила пара (клиент, поставщик).
const EffectiveExpensesSQL = `(
	SELECT e.id, e.date, e.amount_kopecks, e.counterparty, e.doc_kind, e.external_key, e.payroll_part,
	       COALESCE(f.category,
	                CASE WHEN r.category IS NOT NULL AND (e.category = '` + models.ExpenseNeedsReview + `' OR e.category = '') THEN r.category END,
	                e.category) AS category,
	       e.category AS loaded_category
	FROM expenses e
	LEFT JOIN expense_fixes f ON f.client_id = e.client_id AND e.external_key <> '' AND f.external_key = e.external_key
	LEFT JOIN expense_rules r ON r.client_id = e.client_id AND e.counterparty <> '' AND r.counterparty = e.counterparty
	WHERE e.client_id = ?
)`

type storeScopeKey struct{}

// WithStores сужает отчёты до набора магазинов тестовой разбивки (docs/design/stores.md): суммы берутся из долей `income_allocations` и
// `expense_allocations` выбранных магазинов (сумма долей выбранных), категории те же эффективные. Пустой набор значит «все магазины»:
// контекст не меняется и всё читается как раньше, побайтно прежними запросами. Магазины должны принадлежать клиенту: проверку делает
// вызывающий (`ClientStoreIDs`); полный набор магазинов клиента вызывающий заменяет пустым (склад и офис без магазина остаются только в
// ответе «Все магазины»).
func WithStores(ctx context.Context, ids []uuid.UUID) context.Context {
	if len(ids) == 0 {
		return ctx
	}
	set := append([]uuid.UUID(nil), ids...)
	sort.Slice(set, func(i, j int) bool { return set[i].String() < set[j].String() })
	return context.WithValue(ctx, storeScopeKey{}, set)
}

// WithStore сужает отчёты до одного магазина (набор из одного).
func WithStore(ctx context.Context, id uuid.UUID) context.Context {
	return WithStores(ctx, []uuid.UUID{id})
}

// WithoutStore снимает магазины с контекста: часть отчётов (баланс, долги, налоговые сроки, запас хода) не делится по магазинам и
// всегда считается по компании, даже когда выбраны магазины.
func WithoutStore(ctx context.Context) context.Context {
	return context.WithValue(ctx, storeScopeKey{}, nil)
}

// HasStore сообщает, сужен ли контекст до магазинов.
func HasStore(ctx context.Context) bool {
	_, ok := storesFrom(ctx)
	return ok
}

func storesFrom(ctx context.Context) ([]uuid.UUID, bool) {
	ids, ok := ctx.Value(storeScopeKey{}).([]uuid.UUID)
	return ids, ok && len(ids) > 0
}

// storeList — список идентификаторов для `IN (...)`: в запрос попадают только шестнадцатеричные цифры и дефисы (uuid.UUID).
func storeList(ids []uuid.UUID) string {
	parts := make([]string, len(ids))
	for i, id := range ids {
		parts[i] = "'" + id.String() + "'"
	}
	return strings.Join(parts, ",")
}

// incomeTable — откуда читать доходы: таблица клиента как есть или, когда выбраны магазины, доли строк дохода этих магазинов (сумма по
// выбранным) с теми же колонками (client_id, date, amount_kopecks).
func incomeTable(ctx context.Context) string {
	ids, ok := storesFrom(ctx)
	if !ok {
		return "incomes"
	}
	return `(SELECT i.client_id, i.date, a.amount AS amount_kopecks FROM incomes i
		JOIN (SELECT income_id, SUM(amount_kopecks) AS amount FROM income_allocations WHERE store_id IN (` + storeList(ids) + `) GROUP BY income_id) a ON a.income_id = i.id) AS incomes_by_store`
}

// expenseTable — то же для расходов: доли строк расхода выбранных магазинов (без склада и офиса, у них магазина нет).
func expenseTable(ctx context.Context) string {
	ids, ok := storesFrom(ctx)
	if !ok {
		return "expenses"
	}
	return `(SELECT x.client_id, x.date, a.amount AS amount_kopecks FROM expenses x
		JOIN (SELECT expense_id, SUM(amount_kopecks) AS amount FROM expense_allocations WHERE store_id IN (` + storeList(ids) + `) GROUP BY expense_id) a ON a.expense_id = x.id) AS expenses_by_store`
}

// effectiveSQL — подзапрос расходов клиента с учётом магазинов из контекста; параметр один, id клиента, как у EffectiveExpensesSQL.
func effectiveSQL(ctx context.Context) string {
	ids, ok := storesFrom(ctx)
	if !ok {
		return EffectiveExpensesSQL
	}
	return `(SELECT x.id, x.date, a.amount AS amount_kopecks, x.counterparty, x.doc_kind, x.external_key, x.payroll_part, x.category, x.loaded_category
	FROM ` + EffectiveExpensesSQL + ` x
	JOIN (SELECT expense_id, SUM(amount_kopecks) AS amount FROM expense_allocations WHERE store_id IN (` + storeList(ids) + `) GROUP BY expense_id) a ON a.expense_id = x.id)`
}

// StoreExists сообщает, есть ли у клиента такой магазин.
func (s *Service) StoreExists(ctx context.Context, clientID, storeID uuid.UUID) (bool, error) {
	if on, err := clientprofile.StoresEnabled(s.DB.WithContext(ctx), clientID); err != nil || !on {
		return false, err
	}
	var n int64
	err := s.DB.WithContext(ctx).Model(&models.Store{}).Where("client_id = ? AND id = ?", clientID, storeID).Count(&n).Error
	return n > 0, err
}

// ClientStoreIDs возвращает идентификаторы всех магазинов клиента (проверка набора и распознавание полного набора).
func (s *Service) ClientStoreIDs(ctx context.Context, clientID uuid.UUID) ([]uuid.UUID, error) {
	var ids []uuid.UUID
	if on, err := clientprofile.StoresEnabled(s.DB.WithContext(ctx), clientID); err != nil || !on {
		return ids, err
	}
	err := s.DB.WithContext(ctx).Model(&models.Store{}).Where("client_id = ?", clientID).Pluck("id", &ids).Error
	return ids, err
}
