package middleware

import (
	"context"
	"errors"
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
)

const (
	ctxClientID = "auth.client_id"
	ctxTokenID  = "auth.token_id"
)

// extendTimeout — сколько RequireAuth ждёт продления срока токена. Продление необязательно для ответа, поэтому
// заблокированная строка токена не должна задерживать запрос. Переменная, а не константа, чтобы тест мог
// её уменьшить.
var extendTimeout = 2 * time.Second

// RequireAuth проверяет Authorization: Bearer <token> и кладёт в контекст
// ClientID и TokenID. Любая причина отказа (нет заголовка, кривой формат,
// неизвестный, просроченный или отозванный токен) даёт один и тот же 401 —
// не раскрываем, что именно не так. Ошибка БД — 500, а не 401: клиент не
// должен разлогиниваться из-за сбоя сервера.
//
// Срок токена скользящий: при использовании он продлевается на ttl, но не позже absolute_expires_at, и не
// чаще раза в сутки (см. extendToken). Сбой или таймаут продления запрос не отменяет: токен уже признан
// действительным, в журнал пишется только фиксированный текст и SQLSTATE. ttl <= 0 отключает продление.
func RequireAuth(db *gorm.DB, pepper string, ttl time.Duration) gin.HandlerFunc {
	// Silent-логгер на запрос токена: "not found" здесь — штатный отказ, а
	// GORM иначе пишет в лог каждый 401 вместе с SQL и хэшем токена. Реальные
	// ошибки БД логируем сами ниже.
	quiet := db.Session(&gorm.Session{Logger: db.Logger.LogMode(logger.Silent)})

	return func(c *gin.Context) {
		token, ok := bearerToken(c.GetHeader("Authorization"))
		if !ok {
			abortUnauthorized(c)
			return
		}

		authToken, err := findActiveToken(quiet, security.Hash(token, pepper))
		if err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				abortUnauthorized(c)
				return
			}
			log.Printf("auth: lookup token: %v", err)
			c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
			return
		}

		extend(c.Request.Context(), quiet, authToken.ID, ttl)

		c.Set(ctxClientID, authToken.ClientID)
		c.Set(ctxTokenID, authToken.ID)
		c.Next()
	}
}

// findActiveToken ищет активный токен по хэшу (определение «активный» — models.ActiveTokenSQL, то же, что
// считает лимит устройств при обмене кода). gorm.ErrRecordNotFound — токена нет или он не активен.
func findActiveToken(db *gorm.DB, tokenHash string) (models.AuthToken, error) {
	var authToken models.AuthToken
	err := db.Where("token_hash = ? AND "+models.ActiveTokenSQL, tokenHash).First(&authToken).Error
	return authToken, err
}

// extendToken продлевает срок активного токена одним условным UPDATE: expires_at = LEAST(now() + ttl,
// absolute_expires_at), last_used_at = now(). Условие «не чаще раза в сутки» — last_used_at пуст или не
// новее суток (граница включительно), поэтому last_used_at точен до суток; при параллельных запросах
// запись выполнит ровно один, остальные перечитают условие и затронут 0 строк. Время везде часы базы.
// Возвращает, была ли запись. ttl <= 0 — ничего не делает.
func extendToken(ctx context.Context, db *gorm.DB, id uuid.UUID, ttl time.Duration) (bool, error) {
	if ttl <= 0 {
		return false, nil
	}
	res := db.WithContext(ctx).Exec(`UPDATE auth_tokens
		SET last_used_at = now(), updated_at = now(),
			expires_at = LEAST(now() + make_interval(secs => ?), absolute_expires_at)
		WHERE id = ? AND `+models.ActiveTokenSQL+`
			AND (last_used_at IS NULL OR last_used_at <= now() - interval '1 day')`, ttl.Seconds(), id)
	return res.RowsAffected > 0, res.Error
}

// extend вызывает extendToken с ограничением по времени и глушит ошибку: продление не должно давать 401.
func extend(parent context.Context, db *gorm.DB, id uuid.UUID, ttl time.Duration) {
	ctx, cancel := context.WithTimeout(parent, extendTimeout)
	defer cancel()
	if _, err := extendToken(ctx, db, id, ttl); err != nil {
		// Текст ошибки БД не печатаем: в нём могут быть значения запроса.
		var pgErr *pgconn.PgError
		switch {
		case errors.Is(err, context.DeadlineExceeded) || errors.Is(err, context.Canceled):
			log.Printf("auth: продление токена: превышено время ожидания базы, срок не продлён")
		case errors.As(err, &pgErr):
			log.Printf("auth: продление токена: ошибка базы данных, SQLSTATE %s, срок не продлён", pgErr.Code)
		default:
			log.Printf("auth: продление токена: ошибка базы данных, срок не продлён")
		}
	}
}

// ClientIDFrom возвращает клиента, аутентифицированного RequireAuth.
// Единственный допустимый источник client_id в защищённых обработчиках —
// никогда не брать его из параметров запроса.
func ClientIDFrom(c *gin.Context) (uuid.UUID, bool) {
	id, ok := c.Get(ctxClientID)
	if !ok {
		return uuid.Nil, false
	}
	clientID, ok := id.(uuid.UUID)
	return clientID, ok
}

// TokenIDFrom возвращает ID текущего токена (для logout).
func TokenIDFrom(c *gin.Context) (uuid.UUID, bool) {
	id, ok := c.Get(ctxTokenID)
	if !ok {
		return uuid.Nil, false
	}
	tokenID, ok := id.(uuid.UUID)
	return tokenID, ok
}

func abortUnauthorized(c *gin.Context) {
	c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": "unauthorized"})
}

func bearerToken(header string) (string, bool) {
	scheme, token, found := strings.Cut(header, " ")
	if !found || !strings.EqualFold(scheme, "Bearer") {
		return "", false
	}
	token = strings.TrimSpace(token)
	if token == "" {
		return "", false
	}
	return token, true
}
