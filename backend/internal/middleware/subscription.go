package middleware

import (
	"errors"
	"log"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/subscription"
)

// RequireSubscription пускает дальше только клиентов с активной подпиской (subscription.Active на сегодняшнюю дату по
// Москве). Ставится после RequireAuth: клиент берётся только из контекста токена.
//
//   - статус не active (истекла или не оформлена): 403 {"error":"subscription_inactive"}, обработчик не выполняется;
//   - подписку прочитать не удалось (сбой базы, клиента нет): 503 {"error":"subscription_unavailable"}: доступ
//     закрыт, а не открыт; в журнал идёт только фиксированный текст и SQLSTATE;
//   - у обоих ответов Cache-Control: no-store.
//
// На маршрутах, где стоит и лимит запросов (ассистент), RequireSubscription идёт ПЕРЕД лимитом: закрытый запрос не
// считается за использование квоты (ни как успех, ни как расход), поэтому после оплаты квота цела. now — источник
// времени; в бою time.Now, в тестах фиксированный.
func RequireSubscription(db *gorm.DB, now func() time.Time) gin.HandlerFunc {
	// Беззвучный логгер: ошибку базы логируем сами, без текста запроса.
	quiet := db.Session(&gorm.Session{Logger: db.Logger.LogMode(logger.Silent)})

	return func(c *gin.Context) {
		c.Header("Cache-Control", "no-store")
		c.Header("Pragma", "no-cache")

		// Недостижимо после RequireAuth; если маршрут по ошибке вне защищённой группы, закрываемся.
		clientID, ok := ClientIDFrom(c)
		if !ok || clientID == uuid.Nil {
			log.Printf("subscription: client id отсутствует в контексте (маршрут вне группы protected?)")
			c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
			return
		}

		info, err := subscription.Load(quiet.WithContext(c.Request.Context()), clientID, now())
		if err != nil {
			logSubscriptionError(err)
			c.AbortWithStatusJSON(http.StatusServiceUnavailable, gin.H{"error": "subscription_unavailable"})
			return
		}
		if info.Status != subscription.Active {
			c.AbortWithStatusJSON(http.StatusForbidden, gin.H{"error": "subscription_inactive"})
			return
		}
		c.Next()
	}
}

// logSubscriptionError пишет причину без текста ошибки базы (в нём могут быть значения запроса).
func logSubscriptionError(err error) {
	var pgErr *pgconn.PgError
	switch {
	case errors.Is(err, subscription.ErrClientNotFound):
		log.Printf("subscription: клиент токена не найден, доступ закрыт")
	case errors.As(err, &pgErr):
		log.Printf("subscription: не удалось прочитать подписку: ошибка базы данных, SQLSTATE %s, доступ закрыт", pgErr.Code)
	default:
		log.Printf("subscription: не удалось прочитать подписку: ошибка базы данных, доступ закрыт")
	}
}
