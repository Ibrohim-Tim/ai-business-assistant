package router

import (
	"fmt"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"assistant-backend/internal/chatllm"
	"assistant-backend/internal/config"
	"assistant-backend/internal/consent"
	"assistant-backend/internal/control"
	"assistant-backend/internal/debts"
	"assistant-backend/internal/decisions"
	"assistant-backend/internal/handlers"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/llm"
	"assistant-backend/internal/middleware"
	"assistant-backend/internal/ratelimit"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/stores"
)

const (
	authFailureLimitMax      = 10
	authFailureLimitWindow   = 15 * time.Minute
	authFailureLimitBlockFor = 15 * time.Minute

	// Ассистент: 30 запросов в час на клиента на каждый маршрут; модель ждём не дольше пяти секунд.
	assistantRateLimitMax    = 30
	assistantRateLimitWindow = time.Hour
	// Чат: 60 запросов в час на клиента (решение владельца 2026-11-29), чипы считаются; к модели из них обращаются только свободные
	// вопросы (свой суточный лимит и бюджет токенов, настройки CHAT_LLM_*).
	chatRateLimitMax = 60

	// AssistantModelDeadline — сколько маршруты ассистента ждут модель; это самая долгая из заранее известных пауз внутри
	// запроса, от неё считается допустимое время ответа сервера (пакет server).
	AssistantModelDeadline = 5 * time.Second

	// ChatModelDeadlineMax — самый долгий допустимый общий срок вопроса чата с моделью (два вызова и чтение отчётов); он же верхний
	// предел CHAT_LLM_DEADLINE. Допустимое время ответа сервера считается от большего из двух (пакет server).
	ChatModelDeadlineMax = config.MaxChatLLMDeadline
)

func New(db *gorm.DB, cfg config.Config) *gin.Engine {
	return NewWithClock(db, cfg, time.Now)
}

// NewWithClock — New с заданным источником времени для проверки подписки (граница суток по Москве); в тестах
// время фиксируется.
func NewWithClock(db *gorm.DB, cfg config.Config, now func() time.Time) *gin.Engine {
	// gin.New вместо gin.Default: порядок middleware задан здесь явно. Заголовки безопасности стоят ПЕРВЫМИ, до журнала и
	// recover, чтобы были у любого ответа, в том числе у отказа и у 500 после паники.
	r := gin.New()
	r.Use(middleware.SecureHeaders(), gin.Logger(), gin.Recovery())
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
	// Обмен одноразового кода активации на токен. Лимит неудач (10 за 15 минут на IP, затем 429) считает
	// каждый 401, в том числе за неверный формат кода; 400 и 413 в счёт не идут. Cache-Control есть и у 429:
	// его ставит общий middleware SecureHeaders.
	failureLimiter := ratelimit.NewFailureLimiter(authFailureLimitMax, authFailureLimitWindow, authFailureLimitBlockFor)
	v1 := r.Group("/v1")
	v1.POST("/auth/activate", rateLimitAuthFailures(failureLimiter), authHandler.Activate)

	// Защищённые маршруты. Без rate limit на 401: токен 256-битный, перебор
	// бессмыслен, а лимит по IP ударил бы по клиентам за общим NAT.
	protected := v1.Group("", middleware.RequireAuth(db, cfg.AuthHashPepper, cfg.AuthTokenTTL))
	protected.POST("/auth/logout", authHandler.Logout)
	// /me и /auth/logout подпиской не закрыты: клиенту с истёкшей подпиской приложение показывает экран оплаты по
	// ответу /me (статус и реквизиты), а выйти из аккаунта можно всегда.
	protected.GET("/me", (&handlers.MeHandler{DB: db, Payment: cfg.Payment, Now: now}).Me)

	// Закрытие по подписке: только status = active. Стоит после RequireAuth (клиент из токена) и ДО лимитов запросов
	// ассистента, чтобы закрытые запросы не тратили квоту. Сбой чтения подписки закрывает доступ (503).
	requireSubscription := middleware.RequireSubscription(db, now)

	// Отчёты: подгруппа от protected, поэтому RequireAuth наследуется. Клиент
	// берётся только из контекста токена (см. handlers.serve).
	// «Долги» считают и карточку «Кто должен» на «Графиках»: корзины и суммы там и там из одного места.
	debtsService := &debts.Service{DB: db, SmallKopecks: cfg.Control.MinDebtKopecks}
	reportService := &reports.Service{DB: db, ForecastMultipliers: cfg.ForecastMultipliers, AgingByAge: debtsService.AgingChart}
	moneyHandler := handlers.MoneyHandler{Service: reportService}
	// «Деньги»: прогноз остатка и движение денег, за подпиской (замок на группе, как у отчётов).
	protected.Group("/forecast", requireSubscription).GET("", moneyHandler.Forecast)
	protected.Group("/money", requireSubscription).GET("/flow", moneyHandler.Flow)
	// Тестовая разбивка по магазинам, отделам и сотрудникам (только у клиента с такими данными, у остальных пустые списки).
	storesHandler := handlers.StoresHandler{Service: &stores.Service{DB: db, Reports: reportService}}
	protected.Group("/dimensions", requireSubscription).GET("", storesHandler.Dimensions)
	storesGroup := protected.Group("/stores", requireSubscription)
	storesGroup.GET("/overview", storesHandler.Overview)
	storesGroup.GET("/store", storesHandler.Store)
	storesGroup.GET("/employees", storesHandler.Employees)
	// «Налоги»: оценка УСН, расчёт по шагам и календарь; нет профиля клиента — 404 no_tax_profile.
	taxHandler := handlers.TaxHandler{Service: reportService}
	taxGroup := protected.Group("/tax", requireSubscription)
	taxGroup.GET("/overview", taxHandler.Overview)
	taxGroup.GET("/usn", taxHandler.Usn)
	taxGroup.GET("/calendar", taxHandler.Calendar)
	reportsHandler := &handlers.ReportsHandler{Service: reportService}
	reportsGroup := protected.Group("/reports", requireSubscription)
	reportsGroup.GET("/balance", reportsHandler.Balance)
	reportsGroup.GET("/receivables", reportsHandler.Receivables)
	reportsGroup.GET("/payables", reportsHandler.Payables)
	reportsGroup.GET("/deadlines", reportsHandler.Deadlines)
	reportsGroup.GET("/expenses", reportsHandler.Expenses)
	reportsGroup.GET("/expenses/overview", reportsHandler.ExpensesOverview)
	reportsGroup.GET("/expenses/category", reportsHandler.ExpensesCategory)
	reportsGroup.GET("/expenses/review", reportsHandler.ExpensesReview)
	reportsGroup.GET("/profit", reportsHandler.Profit)
	reportsGroup.GET("/withdrawals", reportsHandler.Withdrawals)

	// Решения пользователя (категория платежа): запись в отдельные таблицы, тот же замок подписки; клиент только из токена.
	decisionsHandler := &handlers.DecisionsHandler{Service: &decisions.Service{DB: db}}
	expensesGroup := protected.Group("/expenses", requireSubscription)
	expensesGroup.POST("/category", decisionsHandler.ExpenseCategory)

	// Контроль учёта: находки по таблицам клиента, статусы «проверено» и «скрыто», качество данных; за подпиской, клиент из токена.
	controlCfg := control.Config{MinDebtKopecks: cfg.Control.MinDebtKopecks}
	controlHandler := &handlers.ControlHandler{Control: &control.Service{DB: db, Config: controlCfg}, Decisions: &decisions.Service{DB: db, Control: controlCfg}}
	controlGroup := protected.Group("/control", requireSubscription)
	controlGroup.GET("/findings", controlHandler.Findings)
	controlGroup.GET("/finding", controlHandler.Finding)
	controlGroup.POST("/status", controlHandler.Status)
	controlGroup.GET("/quality", controlHandler.Quality)
	controlGroup.GET("/summary", controlHandler.Summary)
	// Реестр сообщений экранов (docs/design/messages.md): на закрытой группе за подпиской, как отчёты.
	messagesHandler := &handlers.MessagesHandler{Reports: reportService, Control: controlHandler.Control, StoreChecker: &reports.Service{DB: db}}
	protected.Group("/messages", requireSubscription).GET("", messagesHandler.Get)

	// «Долги»: список, карточка контрагента и срок оплаты контрагента (за подпиской, клиент из токена).
	debtsHandler := &handlers.DebtsHandler{Service: debtsService, DB: db}
	debtsGroup := protected.Group("/debts", requireSubscription)
	debtsGroup.GET("", debtsHandler.List)
	debtsGroup.GET("/counterparty", debtsHandler.Counterparty)
	debtsGroup.PUT("/term", debtsHandler.SetTerm)
	debtsGroup.DELETE("/term", debtsHandler.ClearTerm)

	// Настройки и выдача согласия требуют подписку. Состояние согласия и отзыв доступны по токену.
	consentSvc := &consent.Service{DB: db, Now: now}
	settingsHandler := &handlers.SettingsHandler{DB: db, Consent: consentSvc, RequireSubscription: requireSubscription}
	meGroup := protected.Group("/me")
	meGroup.PATCH("/settings", requireSubscription, settingsHandler.Patch)
	meGroup.GET("/consents", settingsHandler.Consents)
	meGroup.PUT("/consents/cloud_llm", settingsHandler.SetCloudConsent)

	// Графики: те же данные и тот же замок подписки, что у отчётов (за RequireAuth и requireSubscription). Лимитера нет:
	// как у отчётов, это чтения БД без модели (лимит 30 в час стоит только на маршрутах ассистента).
	chartsHandler := &handlers.ChartsHandler{Service: reportService}
	chartsGroup := protected.Group("/charts", requireSubscription)
	chartsGroup.GET("/series", chartsHandler.Series)

	// Ассистент. Формулировщик из конфигурации: без ключа его нет (nil), и карточки
	// строятся из шаблонов. Адрес и схему main проверил при старте, поэтому ошибка
	// здесь невозможна, а не «неверная настройка пользователя».
	formulator, err := llm.FromConfig(cfg.LLM)
	if err != nil {
		panic(fmt.Sprintf("router: настройка LLM: %v", err))
	}
	assistantHandler := &handlers.AssistantHandler{
		Reports:          &reports.Service{DB: db},
		HighlightSource:  &reports.Service{DB: db},
		StoreChecker:     &reports.Service{DB: db},
		WithdrawalSource: &reports.Service{DB: db},
		Narrator:         insights.NewConsentNarrator(formulator, consentSvc.Given),
		ModelDeadline:    AssistantModelDeadline,
	}
	// У каждого маршрута своя корзина квоты: исчерпанная у одного не блокирует другой.
	// Квота считается по клиенту из токена и хранится в памяти процесса: сервер
	// рассчитан на один экземпляр.
	insightLimiter := ratelimit.NewWindowLimiter(assistantRateLimitMax, assistantRateLimitWindow)
	askLimiter := ratelimit.NewWindowLimiter(assistantRateLimitMax, assistantRateLimitWindow)
	chatLimiter := ratelimit.NewWindowLimiter(chatRateLimitMax, assistantRateLimitWindow)
	assistantGroup := protected.Group("/assistant", requireSubscription)
	assistantGroup.GET("/daily-insight", middleware.RateLimitPerClient(insightLimiter), assistantHandler.DailyInsight)
	assistantGroup.POST("/ask", middleware.RateLimitPerClient(askLimiter), assistantHandler.Ask)
	// Чат: вопрос текстом или чип, ответ собирает код из отчётов; свободные вопросы разбирает модель (если она включена), своя корзина
	// квоты.
	chatHandler := &handlers.ChatHandler{Reports: reportService, Now: now, Model: newChatModel(db, cfg, now, consentSvc, reportService)}
	assistantGroup.POST("/chat", middleware.RateLimitPerClient(chatLimiter), chatHandler.Chat)
	// Плитки карточки «Обзора»: данные из тех же отчётов, модели нет. Своего лимитера нет (замок подписки и аутентификация как у
	// остальных маршрутов ассистента, квота 30 в час стоит только там, где вызывается модель).
	assistantGroup.GET("/highlights", assistantHandler.Highlights)

	return r
}

// rateLimitAuthFailures считает только неудачи (401), не весь трафик —
// легитимный клиент не словит лимит на обычном использовании.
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

// newChatModel собирает чат с моделью: нужен ключ модели, непустой суточный лимит клиента и непустой бюджет токенов. Без этого чат
// работает без модели. Режим данных (LLM_DATA_MODE) по умолчанию planner: результаты инструментов модели не уходят.
func newChatModel(db *gorm.DB, cfg config.Config, now func() time.Time, consentSvc *consent.Service, reportService *reports.Service) *chatllm.Service {
	client, err := llm.ClientFromConfig(cfg.LLM)
	if err != nil {
		panic(fmt.Sprintf("router: настройка LLM: %v", err))
	}
	if client == nil || cfg.ChatLLM.DailyLimit <= 0 || cfg.ChatLLM.BudgetTokens <= 0 {
		return nil
	}
	svc := chatllm.NewService(reportService, llm.ChatModel{C: client}, chatllm.Config{
		Mode:          cfg.LLM.DataMode,
		PlannerModel:  cfg.LLM.ModelFor(cfg.ChatLLM.PlannerModel),
		ComposerModel: cfg.LLM.ModelFor(cfg.ChatLLM.ComposerModel),
		Deadline:      cfg.ChatLLM.Deadline,
		DailyLimit:    cfg.ChatLLM.DailyLimit,
		BudgetTokens:  cfg.ChatLLM.BudgetTokens,
	}, consentSvc.Given)
	svc.Now = now
	// инструмент get_messages читает сработавшие сообщения реестра, допущенные в чат
	svc.WithMessages(handlers.ChatMessageSource{Reports: reportService})
	return svc
}
