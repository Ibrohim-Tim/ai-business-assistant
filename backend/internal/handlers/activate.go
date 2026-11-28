package handlers

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/activation"
	"assistant-backend/internal/config"
	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
)

// maxActivateBodyBytes — предел тела запроса обмена: код и название устройства занимают считанные байты.
const maxActivateBodyBytes = 1024

// defaultActivateTimeout — сколько обмен ждёт базу (запросы и очередь на блокировку клиента), если
// AuthHandler.ActivateTimeout не задан.
const defaultActivateTimeout = 5 * time.Second

// activateResponse — тело успешной активации. first_name есть, только если саппорт указал имя при выдаче кода (пустое имя
// в ответ не попадает вовсе); это единственное место, где имя отдаётся, и отдаётся оно один раз: код одноразовый, имя хранится
// на коде, а не на токене.
type activateResponse struct {
	Token     string    `json:"token"`
	ClientID  string    `json:"client_id"`
	ExpiresAt time.Time `json:"expires_at"`
	FirstName string    `json:"first_name,omitempty"`
}

// Activate — POST /v1/auth/activate. Обменивает одноразовый код активации на токен устройства.
//
// Ответы: 200 токен; 401 invalid_code на любую причину отказа кода (неизвестный, использован, просрочен,
// отозван, лимит активных токенов, неверный формат); 400 invalid_request для неразобранного запроса; 413
// request_too_large; 429 даёт лимитер неудач в роутере; 500 при сбое БД (код при этом не погашен).
//
// Код приходит только в теле. Он, токен, их хэши, имя из кода и тексты ошибок БД не попадают в журнал: GORM-логгер на
// этом маршруте беззвучный, а ошибка БД записывается только кодом SQLSTATE.
func (h *AuthHandler) Activate(c *gin.Context) {
	if c.Request.ContentLength > maxActivateBodyBytes {
		c.JSON(http.StatusRequestEntityTooLarge, gin.H{"error": "request_too_large"})
		return
	}
	body, err := io.ReadAll(http.MaxBytesReader(c.Writer, c.Request.Body, maxActivateBodyBytes))
	if err != nil {
		var tooLarge *http.MaxBytesError
		if errors.As(err, &tooLarge) {
			c.JSON(http.StatusRequestEntityTooLarge, gin.H{"error": "request_too_large"})
			return
		}
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid_request"})
		return
	}

	code, deviceLabel, ok := parseActivateBody(body)
	if !ok {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid_request"})
		return
	}

	// Код, какого генератор выдать не мог, отвергается без базы. Это тоже 401 и тоже идёт в счёт неудач.
	normalized := security.NormalizeActivationCode(code)
	if !security.IsValidActivationCode(normalized) {
		c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid_code"})
		return
	}

	newToken := h.NewToken
	if newToken == nil {
		newToken = security.GenerateAuthToken
	}
	plainToken, err := newToken()
	if err != nil {
		log.Printf("auth: активация: не удалось сгенерировать токен")
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	// Беззвучная сессия: иначе GORM при ошибке печатает SQL со значениями (хэши кода и токена).
	quiet := h.DB.Session(&gorm.Session{Logger: h.DB.Logger.LogMode(logger.Silent)})
	timeout := h.ActivateTimeout
	if timeout <= 0 {
		timeout = defaultActivateTimeout
	}
	// Контекст запроса с таймаутом: ожидание блокировки клиента не длится дольше timeout, а отключение клиента
	// прерывает обмен; транзакция при этом откатывается, и код остаётся не погашенным.
	ctx, cancel := context.WithTimeout(c.Request.Context(), timeout)
	defer cancel()
	var res activation.Result
	err = quiet.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var exchangeErr error
		res, exchangeErr = activation.Exchange(tx, activation.Input{
			CodeHash:    security.Hash(normalized, h.Pepper),
			TokenHash:   security.Hash(plainToken, h.Pepper),
			DeviceLabel: deviceLabel,
			TTL:         h.TokenTTL,
			MaxLifetime: config.MaxAuthTokenLifetimeDays * 24 * time.Hour,
		})
		return exchangeErr
	})

	switch {
	case err == nil:
		log.Printf("auth: активация: client_id=%s token_id=%s метка=%q", res.ClientID, res.TokenID, res.Label)
		c.JSON(http.StatusOK, activateResponse{Token: plainToken, ClientID: res.ClientID.String(), ExpiresAt: res.ExpiresAt, FirstName: res.FirstName})
	case errors.Is(err, activation.ErrInvalidCode):
		c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid_code"})
	case errors.Is(err, activation.ErrDeviceLimit):
		log.Printf("auth: активация отклонена: у клиента исчерпан лимит активных токенов, client_id=%s", res.ClientID)
		c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid_code"})
	case errors.Is(err, context.DeadlineExceeded) || errors.Is(err, context.Canceled):
		log.Printf("auth: активация: превышено время ожидания базы или запрос прерван")
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
	default:
		// Текст ошибки БД не печатаем: PostgreSQL вставляет в него значения ключей (в том числе хэши).
		var pgErr *pgconn.PgError
		if errors.As(err, &pgErr) {
			log.Printf("auth: активация: ошибка базы данных, SQLSTATE %s", pgErr.Code)
		} else {
			log.Printf("auth: активация: ошибка базы данных")
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
	}
}

// parseActivateBody разбирает тело: JSON-объект с полем code (строка). Лишние поля игнорируются. Название
// устройства необязательно: если оно не строка или не проходит models.NormalizeLabel, оно считается пустым и
// на активацию не влияет. ok=false — запрос неразобран (400).
func parseActivateBody(body []byte) (code, deviceLabel string, ok bool) {
	var raw struct {
		Code        json.RawMessage `json:"code"`
		DeviceLabel json.RawMessage `json:"device_label"`
	}
	dec := json.NewDecoder(bytes.NewReader(body))
	if err := dec.Decode(&raw); err != nil {
		return "", "", false
	}
	if _, err := dec.Token(); !errors.Is(err, io.EOF) { // после объекта ничего, кроме пробелов
		return "", "", false
	}
	if len(raw.Code) == 0 || string(raw.Code) == "null" || json.Unmarshal(raw.Code, &code) != nil {
		return "", "", false
	}

	var label string
	if len(raw.DeviceLabel) > 0 && json.Unmarshal(raw.DeviceLabel, &label) == nil {
		if normalized, err := models.NormalizeLabel(label, true); err == nil {
			deviceLabel = normalized
		}
	}
	return code, deviceLabel, true
}
