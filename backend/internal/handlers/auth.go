package handlers

import (
	"log"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"assistant-backend/internal/middleware"
	"assistant-backend/internal/models"
)

// AuthHandler — маршруты авторизации: обмен кода активации на токен (Activate) и выход (Logout).
type AuthHandler struct {
	DB       *gorm.DB
	Pepper   string
	TokenTTL time.Duration // скользящий срок токена (AUTH_TOKEN_TTL_DAYS)

	// NewToken — подмена генератора токена для тестов; nil — security.GenerateAuthToken.
	// Из конфигурации не читается.
	NewToken func() (string, error)

	// ActivateTimeout — сколько обмен кода ждёт базу (в том числе блокировку клиента); 0 — 5 секунд.
	// Нужен тестам, из конфигурации не читается.
	ActivateTimeout time.Duration
}

// Logout — POST /v1/auth/logout. Отзывает только текущий токен; токены
// того же клиента на других устройствах продолжают работать.
func (h *AuthHandler) Logout(c *gin.Context) {
	tokenID, ok := middleware.TokenIDFrom(c)
	if !ok {
		log.Printf("auth: token id отсутствует в контексте")
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	err := h.DB.Model(&models.AuthToken{}).
		Where("id = ? AND revoked_at IS NULL", tokenID).
		Update("revoked_at", gorm.Expr("now()")).Error
	if err != nil {
		log.Printf("auth: revoke token: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	c.Status(http.StatusNoContent)
}
