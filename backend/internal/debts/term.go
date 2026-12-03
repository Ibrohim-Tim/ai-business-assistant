// Package debts считает экран «Долги»: возраст и просрочку по сроку контрагента или клиента, возрастные корзины, список, карточку и
// срок оплаты. Деньги и даты считает только этот код (модель их не видит); клиент всегда из токена вызывающего.
package debts

import (
	"errors"
	"fmt"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
)

// MaxTermDays — предел срока оплаты, дней (и у клиента, и у контрагента).
const MaxTermDays = 365

// Источники срока оплаты в ответах.
const (
	SourceCounterparty = "counterparty" // задан для этого контрагента
	SourceClient       = "client"       // срок клиента по умолчанию (настройка)
	SourceContract     = "contract"     // срок известен из данных и не пересчитывается
)

// ErrBadTerm — срок вне 0…MaxTermDays.
var ErrBadTerm = errors.New("debts: срок оплаты вне 0…365")

// tableOf — таблица долгов стороны.
func tableOf(side string) (string, error) {
	switch side {
	case models.DebtSideCustomer:
		return "receivables", nil
	case models.DebtSideSupplier:
		return "payables", nil
	}
	return "", fmt.Errorf("debts: неизвестная сторона %q", side)
}

// Recompute пересчитывает срок оплаты ({DocumentDate + срок}) у долгов клиента, чей срок взят по умолчанию (TermAssumed): срок
// контрагента, если он задан, иначе срок клиента своей стороны. Долги со сроком из данных (TermAssumed ложь) и без даты документа не
// трогаются. Вызывается в той же транзакции, что смена срока, и загрузчиком после записи данных: так остальные отчёты (просрочка,
// «кассовый разрыв», календарь платежей) сразу читают новый срок, а ручной срок и настройка переживают перезагрузку данных.
func Recompute(tx *gorm.DB, clientID uuid.UUID) error {
	for _, side := range []struct{ side, table, clientCol string }{
		{models.DebtSideSupplier, "payables", "payment_term_suppliers_days"},
		{models.DebtSideCustomer, "receivables", "payment_term_customers_days"},
	} {
		// имена таблицы и колонки — только из этого списка констант, не из запроса
		q := fmt.Sprintf(`UPDATE %[1]s SET due_date = (document_date + CAST(COALESCE(
				(SELECT t.days FROM debt_terms t WHERE t.client_id = %[1]s.client_id AND t.side = ? AND t.counterparty = %[1]s.counterparty_name),
				(SELECT c.%[2]s FROM clients c WHERE c.id = %[1]s.client_id)) AS int))
			WHERE client_id = ? AND term_assumed AND document_date IS NOT NULL`, side.table, side.clientCol)
		if err := tx.Exec(q, side.side, clientID).Error; err != nil {
			return err
		}
	}
	return nil
}

// SetTerm задаёт срок оплаты для контрагента (создаёт или заменяет) и пересчитывает сроки клиента. Контрагент обязан быть в долгах
// клиента (gorm.ErrRecordNotFound иначе). Всё в одной транзакции.
func SetTerm(db *gorm.DB, clientID uuid.UUID, side, counterparty string, days int) error {
	if days < 0 || days > MaxTermDays {
		return ErrBadTerm
	}
	table, err := tableOf(side)
	if err != nil {
		return err
	}
	return db.Transaction(func(tx *gorm.DB) error {
		if err := mustExist(tx, table, clientID, counterparty); err != nil {
			return err
		}
		row := models.DebtTerm{ClientID: clientID, Side: side, Counterparty: counterparty, Days: days}
		if err := tx.Where("client_id = ? AND side = ? AND counterparty = ?", clientID, side, counterparty).
			Assign(map[string]any{"days": days}).FirstOrCreate(&row).Error; err != nil {
			return err
		}
		return Recompute(tx, clientID)
	})
}

// ClearTerm снимает срок контрагента (возврат к сроку клиента) и пересчитывает сроки. Снять можно у существующего контрагента; когда
// срока контрагента нет, ничего не меняется.
func ClearTerm(db *gorm.DB, clientID uuid.UUID, side, counterparty string) error {
	table, err := tableOf(side)
	if err != nil {
		return err
	}
	return db.Transaction(func(tx *gorm.DB) error {
		if err := mustExist(tx, table, clientID, counterparty); err != nil {
			return err
		}
		if err := tx.Where("client_id = ? AND side = ? AND counterparty = ?", clientID, side, counterparty).Delete(&models.DebtTerm{}).Error; err != nil {
			return err
		}
		return Recompute(tx, clientID)
	})
}

func mustExist(tx *gorm.DB, table string, clientID uuid.UUID, counterparty string) error {
	var n int64
	if err := tx.Table(table).Where("client_id = ? AND counterparty_name = ?", clientID, counterparty).Count(&n).Error; err != nil {
		return err
	}
	if n == 0 {
		return gorm.ErrRecordNotFound
	}
	return nil
}
