// Package activation — обмен одноразового кода активации на токен устройства (POST /v1/auth/activate).
// Здесь только работа с базой в одной транзакции; разбор запроса, нормализация кода и ответы — в handlers.
package activation

import (
	"errors"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
)

// MaxActiveTokensPerClient — сколько активных (не отозванных и не просроченных) токенов может быть у клиента.
const MaxActiveTokensPerClient = 10

var (
	// ErrInvalidCode — код неизвестен, уже использован, просрочен или отозван (в том числе его успел
	// погасить параллельный запрос). Handler отвечает на это и на ErrDeviceLimit одним и тем же 401.
	ErrInvalidCode = errors.New("activation: код недействителен")
	// ErrDeviceLimit — у клиента уже MaxActiveTokensPerClient активных токенов. Код при этом не погашен.
	ErrDeviceLimit = errors.New("activation: лимит активных токенов клиента")
	// errBadLifetime — срок или потолок токена не положительны: ошибка конфигурации, а не пользователя.
	errBadLifetime = errors.New("activation: срок токена должен быть положительным")
)

// Input — что нужно обмену. Код и токен приходят уже в виде хэшей, метка устройства — нормализованной.
type Input struct {
	CodeHash    string        // security.Hash от нормализованного кода
	TokenHash   string        // security.Hash от открытого токена
	DeviceLabel string        // уже прошла models.NormalizeLabel (пустая допустима)
	TTL         time.Duration // скользящий срок токена от выдачи
	MaxLifetime time.Duration // потолок жизни токена от выдачи (365 дней)
}

// Result — выданный токен. ClientID заполнен и вместе с ErrDeviceLimit (чтобы handler записал в журнал,
// у какого клиента исчерпан лимит); остальные поля только при успехе.
//
// FirstName — имя из погашенного кода (пустое, если не указано): handler отдаёт его один раз в ответе на активацию. В токен оно не
// записывается, в журнал не идёт.
type Result struct {
	ClientID  uuid.UUID
	TokenID   uuid.UUID
	Label     string
	FirstName string
	ExpiresAt time.Time
}

// Exchange выполняет обмен внутри уже открытой транзакции tx; любая ошибка означает, что транзакцию нужно
// откатить. Тогда код остаётся не погашенным: погашение стоит после проверки лимита, а вместе с вставкой
// токена оно откатывается целиком.
//
// Время везде часы базы: now() фиксирован на начало транзакции, поэтому срок кода, used_at, created_at,
// expires_at и absolute_expires_at согласованы.
func Exchange(tx *gorm.DB, in Input) (Result, error) {
	var res Result
	if in.TTL <= 0 || in.MaxLifetime <= 0 {
		return res, errBadLifetime
	}

	// 1. Чей это код. Без блокировки: неизвестный код не должен занимать очередь клиента.
	var owners []uuid.UUID
	if err := tx.Table("activation_codes").Where("code_hash = ?", in.CodeHash).Pluck("client_id", &owners).Error; err != nil {
		return res, err
	}
	if len(owners) == 0 {
		return res, ErrInvalidCode
	}
	clientID := owners[0]

	// 2. Блокировка клиента: обмены одного клиента идут по очереди, иначе лимит активных токенов можно
	// превысить параллельными обменами разных кодов. NO KEY UPDATE, а не UPDATE: внешние ключи других
	// таблиц клиента (FOR KEY SHARE) такую блокировку не ждут.
	var locked []uuid.UUID
	if err := tx.Raw("SELECT id FROM clients WHERE id = ? FOR NO KEY UPDATE", clientID).Scan(&locked).Error; err != nil {
		return res, err
	}
	if len(locked) == 0 {
		return res, ErrInvalidCode
	}
	res.ClientID = clientID

	// 3. Лимит устройств, до погашения кода. «Активный» — то же определение, что в RequireAuth.
	var active int64
	if err := tx.Raw("SELECT count(*) FROM auth_tokens WHERE client_id = ? AND "+models.ActiveTokenSQL, clientID).Scan(&active).Error; err != nil {
		return res, err
	}
	if active >= MaxActiveTokensPerClient {
		return res, ErrDeviceLimit
	}

	// 4. Погашение: условное обновление (models.ActiveCodeSQL), срок кода сравнивается часами базы (граница строгая).
	var redeemed []struct {
		Label     string
		FirstName string
	}
	if err := tx.Raw(`UPDATE activation_codes SET used_at = now(), updated_at = now()
		WHERE code_hash = ? AND client_id = ? AND `+models.ActiveCodeSQL+`
		RETURNING label, first_name`, in.CodeHash, clientID).Scan(&redeemed).Error; err != nil {
		return res, err
	}
	if len(redeemed) == 0 {
		return res, ErrInvalidCode
	}
	res.Label, res.FirstName = redeemed[0].Label, redeemed[0].FirstName

	// 5. Токен: срок скользящий, но не позже потолка (CHECK в базе держит то же условие).
	var created []struct {
		ID        uuid.UUID
		ExpiresAt time.Time
	}
	ttl, maxLife := in.TTL.Seconds(), in.MaxLifetime.Seconds()
	if err := tx.Raw(`INSERT INTO auth_tokens
			(id, created_at, updated_at, client_id, token_hash, label, device_label, expires_at, absolute_expires_at)
		VALUES (gen_random_uuid(), now(), now(), ?, ?, ?, ?,
			LEAST(now() + make_interval(secs => ?), now() + make_interval(secs => ?)),
			now() + make_interval(secs => ?))
		RETURNING id, expires_at`,
		clientID, in.TokenHash, res.Label, in.DeviceLabel, ttl, maxLife, maxLife).Scan(&created).Error; err != nil {
		return res, err
	}
	if len(created) != 1 {
		return res, errors.New("activation: токен не создан")
	}
	res.TokenID, res.ExpiresAt = created[0].ID, created[0].ExpiresAt
	return res, nil
}
