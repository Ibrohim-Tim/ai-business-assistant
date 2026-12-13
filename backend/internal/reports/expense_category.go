package reports

import "assistant-backend/internal/models"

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
