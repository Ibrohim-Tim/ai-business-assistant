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

// AuthHandler — маршруты авторизации. Pepper и TokenTTL нужны обмену кода активации на токен
// (POST /v1/auth/activate, следующий этап); пока им пользуется только Logout через DB.
type AuthHandler struct {
	DB       *gorm.DB
	Pepper   string
	TokenTTL time.Duration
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
