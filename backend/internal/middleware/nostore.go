package middleware

import "github.com/gin-gonic/gin"

// NoStore запрещает кэшировать ответ (в нём может быть токен). Заголовки ставятся до остальных обработчиков
// маршрута, поэтому есть у любого ответа, в том числе 429 и 500.
func NoStore() gin.HandlerFunc {
	return func(c *gin.Context) {
		c.Header("Cache-Control", "no-store")
		c.Header("Pragma", "no-cache")
		c.Next()
	}
}
