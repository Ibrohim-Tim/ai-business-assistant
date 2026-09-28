package handlers

import (
	"errors"
	"log"
	"net/http"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"assistant-backend/internal/middleware"
	"assistant-backend/internal/models"
)

type MeHandler struct {
	DB *gorm.DB
}

type meResponse struct {
	Name     string `json:"name"`
	Industry string `json:"industry"`
}

// Me — GET /v1/me. Возвращает имя и сферу деятельности клиента текущего
// токена. client_id берётся только из контекста, заданного middleware.
func (h *MeHandler) Me(c *gin.Context) {
	clientID, ok := middleware.ClientIDFrom(c)
	if !ok {
		log.Printf("me: client id отсутствует в контексте")
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	var client models.Client
	if err := h.DB.First(&client, "id = ?", clientID).Error; err != nil {
		// Валидный токен без клиента невозможен (FK CASCADE) — это 500, не 404.
		if errors.Is(err, gorm.ErrRecordNotFound) {
			log.Printf("me: клиент %s не найден при валидном токене", clientID)
		} else {
			log.Printf("me: load client: %v", err)
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	c.JSON(http.StatusOK, meResponse{Name: client.Name, Industry: client.Industry})
}
