package router

import (
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"assistant-backend/internal/config"
	"assistant-backend/internal/handlers"
	"assistant-backend/internal/ratelimit"
)

const (
	authFailureLimitMax      = 10
	authFailureLimitWindow   = 15 * time.Minute
	authFailureLimitBlockFor = 15 * time.Minute
)

func New(db *gorm.DB, cfg config.Config) *gin.Engine {
	r := gin.Default()
	// Сервер пока без reverse proxy перед собой — не доверяем
	// X-Forwarded-For/X-Real-IP от кого попало.
	if err := r.SetTrustedProxies(nil); err != nil {
		panic(err)
	}

	r.GET("/health", func(c *gin.Context) {
		sqlDB, err := db.DB()
		if err != nil {
			c.JSON(http.StatusServiceUnavailable, gin.H{"status": "error", "db": "down"})
			return
		}
		if err := sqlDB.Ping(); err != nil {
			c.JSON(http.StatusServiceUnavailable, gin.H{"status": "error", "db": "down"})
			return
		}
		c.JSON(http.StatusOK, gin.H{"status": "ok", "db": "up"})
	})

	authHandler := &handlers.AuthHandler{
		DB:       db,
		Pepper:   cfg.AuthHashPepper,
		TokenTTL: cfg.AuthTokenTTL,
	}
	failureLimiter := ratelimit.NewFailureLimiter(authFailureLimitMax, authFailureLimitWindow, authFailureLimitBlockFor)

	v1 := r.Group("/v1")
	v1.POST("/auth/token", rateLimitAuthFailures(failureLimiter), authHandler.IssueToken)

	return r
}

// rateLimitAuthFailures считает только неудачи (401), не весь трафик —
// легитимный клиент с длинным TTL токена не словит лимит на обычном
// использовании.
func rateLimitAuthFailures(limiter *ratelimit.FailureLimiter) gin.HandlerFunc {
	return func(c *gin.Context) {
		ip := c.ClientIP()
		if limiter.IsBlocked(ip) {
			c.AbortWithStatusJSON(http.StatusTooManyRequests, gin.H{"error": "too_many_attempts"})
			return
		}
		c.Next()
		if c.Writer.Status() == http.StatusUnauthorized {
			limiter.RecordFailure(ip)
		}
	}
}
