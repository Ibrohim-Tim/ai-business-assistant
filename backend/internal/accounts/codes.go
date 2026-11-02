package accounts

import (
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
)

// CodeRow — действующий неиспользованный код активации для показа. Полей с хэшем нет намеренно.
type CodeRow struct {
	ID         uuid.UUID
	ClientName string
	Label      string
	CreatedAt  time.Time
	ExpiresAt  time.Time
}

// codeColumns — явный список колонок (без code_hash).
const codeColumns = `c.id, (SELECT name FROM clients WHERE id = c.client_id) AS client_name, c.label, c.created_at, c.expires_at`

// ListCodes — действующие неиспользованные коды (models.ActiveCodeSQL) клиента или всех клиентов.
func ListCodes(db *gorm.DB, clientID *uuid.UUID) ([]CodeRow, error) {
	q, args := "SELECT "+codeColumns+" FROM activation_codes c WHERE "+models.ActiveCodeSQL, []any(nil)
	if clientID != nil {
		q += " AND c.client_id = ?"
		args = append(args, *clientID)
	}
	q += " ORDER BY client_name, c.created_at DESC, c.id"
	var rows []CodeRow
	err := db.Raw(q, args...).Scan(&rows).Error
	return rows, err
}

// codeDetails — данные кода и его состояние для сообщения после отзыва.
type codeDetails struct {
	ID         uuid.UUID
	ClientName string
	Label      string
	CreatedAt  time.Time
	ExpiresAt  time.Time
	Used       bool
	Revoked    bool
}

func codeByID(db *gorm.DB, id uuid.UUID) (codeDetails, bool, error) {
	var rows []codeDetails
	err := db.Raw("SELECT "+codeColumns+", (c.used_at IS NOT NULL) AS used, (c.revoked_at IS NOT NULL) AS revoked FROM activation_codes c WHERE c.id = ?", id).
		Scan(&rows).Error
	if err != nil || len(rows) == 0 {
		return codeDetails{}, false, err
	}
	return rows[0], true, nil
}

// CodeOutcome — чем кончился отзыв кода.
type CodeOutcome int

const (
	CodeRevoked        CodeOutcome = iota // отозван сейчас
	CodeUsed                              // уже использован (отзывать нужно токен), записи нет
	CodeAlreadyRevoked                    // уже был отозван, записи нет
	CodeExpired                           // срок вышел, записи нет
	CodeNotFound                          // такого кода нет
)

// RevokeCode отзывает действующий неиспользованный код одним условным UPDATE ... RETURNING id. Если строк не
// вернулось, причина определяется отдельным чтением, записи при этом нет.
func RevokeCode(db *gorm.DB, id uuid.UUID) (CodeOutcome, CodeRow, error) {
	var revoked []uuid.UUID
	err := db.Raw("UPDATE activation_codes SET revoked_at = now(), updated_at = now() WHERE id = ? AND "+models.ActiveCodeSQL+" RETURNING id", id).
		Scan(&revoked).Error
	if err != nil {
		return 0, CodeRow{}, err
	}
	d, found, err := codeByID(db, id)
	if err != nil {
		return 0, CodeRow{}, err
	}
	row := CodeRow{ID: d.ID, ClientName: d.ClientName, Label: d.Label, CreatedAt: d.CreatedAt, ExpiresAt: d.ExpiresAt}
	switch {
	case len(revoked) == 1:
		return CodeRevoked, row, nil
	case !found:
		return CodeNotFound, CodeRow{}, nil
	case d.Used:
		return CodeUsed, row, nil
	case d.Revoked:
		return CodeAlreadyRevoked, row, nil
	default:
		return CodeExpired, row, nil
	}
}
