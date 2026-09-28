package middleware

import (
	"errors"
	"log"
	"net/http"
	"strings"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
)

const (
	ctxClientID = "auth.client_id"
	ctxTokenID  = "auth.token_id"
)

// RequireAuth проверяет Authorization: Bearer <token> и кладёт в контекст
// ClientID и TokenID. Любая причина отказа (нет заголовка, кривой формат,
// неизвестный, просроченный или отозванный токен) даёт один и тот же 401 —
// не раскрываем, что именно не так. Ошибка БД — 500, а не 401: клиент не
// должен разлогиниваться из-за сбоя сервера.
func RequireAuth(db *gorm.DB, pepper string) gin.HandlerFunc {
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

		tokenHash := security.Hash(token, pepper)

		var authToken models.AuthToken
		err := quiet.
			Where("token_hash = ? AND revoked_at IS NULL AND expires_at > now()", tokenHash).
			First(&authToken).Error
		if err != nil {
			if errors.Is(err, gorm.ErrRecordNotFound) {
				abortUnauthorized(c)
				return
			}
			log.Printf("auth: lookup token: %v", err)
			c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
			return
		}

		c.Set(ctxClientID, authToken.ClientID)
		c.Set(ctxTokenID, authToken.ID)
		c.Next()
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
