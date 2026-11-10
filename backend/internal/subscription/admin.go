package subscription

import (
	"errors"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
)

// ClientSubscription — клиент и его дата «оплачено до» до и после изменения (для печати командой саппорта).
type ClientSubscription struct {
	ClientName string
	Before     *Date
	After      *Date
}

type clientRow struct {
	Name      string
	PaidUntil *time.Time
}

func dateOf(t *time.Time) *Date {
	if t == nil {
		return nil
	}
	d := DateOf(*t)
	return &d
}

// Get читает клиента и его paid_until. ErrClientNotFound — такого клиента нет.
func Get(db *gorm.DB, clientID uuid.UUID) (ClientSubscription, error) {
	var rows []clientRow
	if err := db.Raw("SELECT name, paid_until FROM clients WHERE id = ?", clientID).Scan(&rows).Error; err != nil {
		return ClientSubscription{}, err
	}
	if len(rows) != 1 {
		return ClientSubscription{}, ErrClientNotFound
	}
	d := dateOf(rows[0].PaidUntil)
	return ClientSubscription{ClientName: rows[0].Name, Before: d, After: d}, nil
}

// Set выставляет клиенту paid_until = until (nil очищает поле). Меняется только эта колонка этого клиента (и
// updated_at); чтение прежнего значения и запись идут в одной транзакции. ErrClientNotFound — клиента нет, ничего не
// изменено.
func Set(db *gorm.DB, clientID uuid.UUID, until *Date) (ClientSubscription, error) {
	var res ClientSubscription
	err := db.Transaction(func(tx *gorm.DB) error {
		var rows []clientRow
		if err := tx.Raw("SELECT name, paid_until FROM clients WHERE id = ? FOR NO KEY UPDATE", clientID).Scan(&rows).Error; err != nil {
			return err
		}
		if len(rows) != 1 {
			return ErrClientNotFound
		}
		var value any
		if until != nil {
			value = until.Time()
		}
		upd := tx.Exec("UPDATE clients SET paid_until = ?, updated_at = now() WHERE id = ?", value, clientID)
		if upd.Error != nil {
			return upd.Error
		}
		if upd.RowsAffected != 1 {
			return errors.New("запись клиента не обновлена")
		}
		res = ClientSubscription{ClientName: rows[0].Name, Before: dateOf(rows[0].PaidUntil), After: until}
		return nil
	})
	return res, err
}
