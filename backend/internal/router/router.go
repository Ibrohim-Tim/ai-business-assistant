package router

import (
	"fmt"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"assistant-backend/internal/config"
	"assistant-backend/internal/handlers"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/llm"
	"assistant-backend/internal/middleware"
	"assistant-backend/internal/ratelimit"
	"assistant-backend/internal/reports"
)

const (
	authFailureLimitMax      = 10
	authFailureLimitWindow   = 15 * time.Minute
	authFailureLimitBlockFor = 15 * time.Minute

	// Ассистент: 30 запросов в час на клиента на каждый маршрут; модель ждём не дольше пяти секунд.
	assistantRateLimitMax    = 30
	assistantRateLimitWindow = time.Hour
	assistantModelDeadline   = 5 * time.Second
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
	// Обмен кода активации на токен (POST /v1/auth/activate) появится на следующем этапе и подключится
	// так же, как раньше был подключён /auth/token:
	//
	//	failureLimiter := ratelimit.NewFailureLimiter(authFailureLimitMax, authFailureLimitWindow, authFailureLimitBlockFor)
	//	v1.POST("/auth/activate", rateLimitAuthFailures(failureLimiter), authHandler.Activate)
	//
	// Константы лимита неудач и rateLimitAuthFailures ниже сохранены для него.
	v1 := r.Group("/v1")

	// Защищённые маршруты. Без rate limit на 401: токен 256-битный, перебор
	// бессмыслен, а лимит по IP ударил бы по клиентам за общим NAT.
	protected := v1.Group("", middleware.RequireAuth(db, cfg.AuthHashPepper))
	protected.POST("/auth/logout", authHandler.Logout)
	protected.GET("/me", (&handlers.MeHandler{DB: db}).Me)

	// Отчёты: подгруппа от protected, поэтому RequireAuth наследуется. Клиент
	// берётся только из контекста токена (см. handlers.serve).
	reportsHandler := &handlers.ReportsHandler{Service: &reports.Service{DB: db}}
	reportsGroup := protected.Group("/reports")
	reportsGroup.GET("/balance", reportsHandler.Balance)
	reportsGroup.GET("/receivables", reportsHandler.Receivables)
	reportsGroup.GET("/payables", reportsHandler.Payables)
	reportsGroup.GET("/deadlines", reportsHandler.Deadlines)
	reportsGroup.GET("/expenses", reportsHandler.Expenses)
	reportsGroup.GET("/profit", reportsHandler.Profit)

	// Ассистент. Формулировщик из конфигурации: без ключа его нет (nil), и карточки
	// строятся из шаблонов. Адрес и схему main проверил при старте, поэтому ошибка
	// здесь невозможна, а не «неверная настройка пользователя».
	formulator, err := llm.FromConfig(cfg.LLM)
	if err != nil {
		panic(fmt.Sprintf("router: настройка LLM: %v", err))
	}
	assistantHandler := &handlers.AssistantHandler{
		Reports:       &reports.Service{DB: db},
		Narrator:      insights.NewNarrator(formulator),
		ModelDeadline: assistantModelDeadline,
	}
	// У каждого маршрута своя корзина квоты: исчерпанная у одного не блокирует другой.
	// Квота считается по клиенту из токена и хранится в памяти процесса: сервер
	// рассчитан на один экземпляр.
	insightLimiter := ratelimit.NewWindowLimiter(assistantRateLimitMax, assistantRateLimitWindow)
	askLimiter := ratelimit.NewWindowLimiter(assistantRateLimitMax, assistantRateLimitWindow)
	assistantGroup := protected.Group("/assistant")
	assistantGroup.GET("/daily-insight", middleware.RateLimitPerClient(insightLimiter), assistantHandler.DailyInsight)
	assistantGroup.POST("/ask", middleware.RateLimitPerClient(askLimiter), assistantHandler.Ask)

	return r
}

// rateLimitAuthFailures считает только неудачи (401), не весь трафик —
// легитимный клиент не словит лимит на обычном использовании. Нужен обмену кода
// активации; до его появления используется только в тестах.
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
