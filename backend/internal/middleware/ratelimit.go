package middleware

import (
	"log"
	"math"
	"net/http"
	"strconv"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/ratelimit"
)

// RateLimitPerClient ограничивает частоту запросов клиента, взятого из токена, а
// не по IP: клиенты за общим NAT не мешают друг другу, а один клиент не обходит
// квоту сменой адреса. Ставится после RequireAuth. Считает ВСЕ
// аутентифицированные запросы, в том числе закончившиеся ошибкой (лимит
// защищает нагрузку на БД и модель, а не число успехов); отказ 429 в квоту не
// идёт. Квота хранится в памяти процесса, поэтому сервер рассчитан на один
// экземпляр.
func RateLimitPerClient(l *ratelimit.WindowLimiter) gin.HandlerFunc {
	return func(c *gin.Context) {
		c.Header("Cache-Control", "no-store")

		// Недостижимо после RequireAuth; если маршрут по ошибке вне защищённой
		// группы, закрываемся 500, а не пропускаем без лимита.
		clientID, ok := ClientIDFrom(c)
		if !ok || clientID == uuid.Nil {
			log.Printf("rate limit: client id отсутствует в контексте (маршрут вне группы protected?)")
			c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
			return
		}

		allowed, retryAfter := l.Allow(clientID.String())
		if allowed {
			c.Next()
			return
		}
		// Отказ возможен только пока ближайшее место ещё занято, значит retryAfter
		// строго положителен, а после округления вверх это не меньше секунды.
		c.Header("Retry-After", strconv.Itoa(int(math.Ceil(retryAfter.Seconds()))))
		c.AbortWithStatusJSON(http.StatusTooManyRequests, gin.H{"error": "rate_limited"})
	}
}
