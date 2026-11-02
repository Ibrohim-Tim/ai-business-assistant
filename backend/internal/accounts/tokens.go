// Package accounts — служебные операции саппорта над токенами устройств и кодами активации (cmd/tokens).
// Только работа с базой: вывод — format.go. Хэши токенов и кодов нигде не читаются: запросы называют колонки явно.
package accounts

import (
	"errors"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
)

var (
	// ErrClientNotFound — клиента с таким id нет.
	ErrClientNotFound = errors.New("accounts: клиент не найден")
	// ErrConfirmMismatch — подтверждение не совпало с точным именем клиента; ничего не изменено.
	ErrConfirmMismatch = errors.New("accounts: подтверждение не совпадает с именем клиента")
)

// TokenRow — токен устройства для показа. Полей с хэшем нет намеренно.
type TokenRow struct {
	ID          uuid.UUID
	ClientName  string
	Label       string
	DeviceLabel string
	CreatedAt   time.Time
	LastUsedAt  *time.Time
	ExpiresAt   time.Time
	RevokedAt   *time.Time
	// Active считает база по models.ActiveTokenSQL (то же определение, что у входа и лимита устройств).
	Active bool
}

// Status — «активен», «отозван» или «истёк».
func (r TokenRow) Status() string {
	switch {
	case r.Active:
		return "активен"
	case r.RevokedAt != nil:
		return "отозван"
	default:
		return "истёк"
	}
}

// tokenColumns — явный список колонок (без token_hash). Условие активности подставляется из models.
const tokenColumns = `t.id, (SELECT name FROM clients WHERE id = t.client_id) AS client_name, t.label, t.device_label,
	t.created_at, t.last_used_at, t.expires_at, t.revoked_at, (` + models.ActiveTokenSQL + `) AS active`

// ListTokens — токены клиента (clientID != nil) или всех клиентов: по имени клиента, новые раньше.
func ListTokens(db *gorm.DB, clientID *uuid.UUID) ([]TokenRow, error) {
	q, args := "SELECT "+tokenColumns+" FROM auth_tokens t", []any(nil)
	if clientID != nil {
		q += " WHERE t.client_id = ?"
		args = append(args, *clientID)
	}
	q += " ORDER BY client_name, t.created_at DESC, t.id"
	var rows []TokenRow
	err := db.Raw(q, args...).Scan(&rows).Error
	return rows, err
}

func tokenByID(db *gorm.DB, id uuid.UUID) (TokenRow, bool, error) {
	var rows []TokenRow
	if err := db.Raw("SELECT "+tokenColumns+" FROM auth_tokens t WHERE t.id = ?", id).Scan(&rows).Error; err != nil {
		return TokenRow{}, false, err
	}
	if len(rows) == 0 {
		return TokenRow{}, false, nil
	}
	return rows[0], true, nil
}

// TokenOutcome — чем кончился отзыв одного токена.
type TokenOutcome int

const (
	TokenRevoked        TokenOutcome = iota // отозван сейчас
	TokenAlreadyRevoked                     // уже был отозван, записи нет
	TokenExpired                            // уже истёк, записи нет
	TokenNotFound                           // такого токена нет
)

// RevokeToken отзывает один активный токен одним условным UPDATE ... RETURNING id. Если строк не вернулось,
// причина определяется отдельным чтением, записи при этом нет. Возвращает данные токена для сообщения
// (для TokenNotFound пустые).
func RevokeToken(db *gorm.DB, id uuid.UUID) (TokenOutcome, TokenRow, error) {
	var revoked []uuid.UUID
	err := db.Raw("UPDATE auth_tokens SET revoked_at = now(), updated_at = now() WHERE id = ? AND "+models.ActiveTokenSQL+" RETURNING id", id).
		Scan(&revoked).Error
	if err != nil {
		return 0, TokenRow{}, err
	}
	row, found, err := tokenByID(db, id)
	if err != nil {
		return 0, TokenRow{}, err
	}
	switch {
	case len(revoked) == 1:
		return TokenRevoked, row, nil
	case !found:
		return TokenNotFound, TokenRow{}, nil
	case row.RevokedAt != nil:
		return TokenAlreadyRevoked, row, nil
	default:
		return TokenExpired, row, nil
	}
}

// RevokeAllPlan — что сделает отзыв всех токенов клиента.
type RevokeAllPlan struct {
	ClientName string
	Active     int64
}

// PlanRevokeAll считает активные токены клиента, ничего не меняя. ErrClientNotFound — клиента нет.
func PlanRevokeAll(db *gorm.DB, clientID uuid.UUID) (RevokeAllPlan, error) {
	var names []string
	if err := db.Raw("SELECT name FROM clients WHERE id = ?", clientID).Scan(&names).Error; err != nil {
		return RevokeAllPlan{}, err
	}
	if len(names) == 0 {
		return RevokeAllPlan{}, ErrClientNotFound
	}
	plan := RevokeAllPlan{ClientName: names[0]}
	err := db.Raw("SELECT count(*) FROM auth_tokens WHERE client_id = ? AND "+models.ActiveTokenSQL, clientID).Scan(&plan.Active).Error
	return plan, err
}

// RevokeAllResult — итог отзыва всех токенов клиента.
type RevokeAllResult struct {
	ClientName string
	Revoked    int64
}

// RevokeAllTokens отзывает все активные токены клиента, но только если confirmName точно (с учётом регистра и
// пробелов) равно имени клиента. В одной транзакции под блокировкой строки клиента (так же, как обмен кода):
// обмен либо успевает до отзыва и его токен отзывается, либо идёт после. ErrClientNotFound и ErrConfirmMismatch
// ничего не меняют. Уже отозванные и истёкшие токены не затрагиваются.
func RevokeAllTokens(db *gorm.DB, clientID uuid.UUID, confirmName string) (RevokeAllResult, error) {
	var res RevokeAllResult
	err := db.Transaction(func(tx *gorm.DB) error {
		var names []string
		if err := tx.Raw("SELECT name FROM clients WHERE id = ? FOR NO KEY UPDATE", clientID).Scan(&names).Error; err != nil {
			return err
		}
		if len(names) == 0 {
			return ErrClientNotFound
		}
		res.ClientName = names[0]
		if names[0] != confirmName {
			return ErrConfirmMismatch
		}
		r := tx.Exec("UPDATE auth_tokens SET revoked_at = now(), updated_at = now() WHERE client_id = ? AND "+models.ActiveTokenSQL, clientID)
		res.Revoked = r.RowsAffected
		return r.Error
	})
	return res, err
}
