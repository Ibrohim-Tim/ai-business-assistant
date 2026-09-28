package handlers

import (
	"log"
	"net/http"
	"strings"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"assistant-backend/internal/middleware"
	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
)

type AuthHandler struct {
	DB       *gorm.DB
	Pepper   string
	TokenTTL time.Duration
}

type tokenRequest struct {
	Code string `json:"code" binding:"required"`
}

type tokenResponse struct {
	Token     string    `json:"token"`
	ClientID  string    `json:"client_id"`
	ExpiresAt time.Time `json:"expires_at"`
}

// IssueToken — POST /v1/auth/token. Проверяет код доступа, выдаёт новый
// bearer-токен для клиента. Может вызываться многократно с одним кодом
// (например с разных устройств) — каждый вызов создаёт новую строку
// AuthToken, а не переиспользует существующую.
func (h *AuthHandler) IssueToken(c *gin.Context) {
	var req tokenRequest
	if err := c.ShouldBindJSON(&req); err != nil {
		c.JSON(http.StatusBadRequest, gin.H{"error": "invalid_request"})
		return
	}

	code := strings.ToUpper(strings.TrimSpace(req.Code))
	codeHash := security.Hash(code, h.Pepper)

	var accessCode models.AccessCode
	err := h.DB.Where("code_hash = ? AND revoked_at IS NULL", codeHash).First(&accessCode).Error
	if err != nil {
		if err == gorm.ErrRecordNotFound {
			// Одинаковое сообщение для "не существует" и "отозван" —
			// не раскрываем причину отказа.
			c.JSON(http.StatusUnauthorized, gin.H{"error": "invalid_code"})
			return
		}
		log.Printf("auth: lookup access code: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	plainToken, err := security.GenerateAuthToken()
	if err != nil {
		log.Printf("auth: generate token: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	expiresAt := time.Now().Add(h.TokenTTL)
	authToken := models.AuthToken{
		ClientID:  accessCode.ClientID,
		TokenHash: security.Hash(plainToken, h.Pepper),
		ExpiresAt: expiresAt,
	}
	if err := h.DB.Create(&authToken).Error; err != nil {
		log.Printf("auth: create token: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	c.JSON(http.StatusOK, tokenResponse{
		Token:     plainToken,
		ClientID:  accessCode.ClientID.String(),
		ExpiresAt: expiresAt,
	})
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
