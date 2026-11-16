package middleware

import "github.com/gin-gonic/gin"

// SecureHeaders ставит на любой ответ API Cache-Control: no-store и Pragma: no-cache (в ответе могут быть токен и
// финансовые данные клиента: ни браузер, ни прокси их не хранят) и X-Content-Type-Options: nosniff (клиент не
// угадывает тип содержимого). Регистрируется самым первым middleware роутера, до журнала и recover: заголовки уже
// лежат в ответе, когда цепочку прерывает отказ (401, 403, 429) или паника (500), и у 404 и 405, которые отдаёт сам gin.
// Это не заменяет собственные c.Header у отдельных обработчиков: они остаются защитой на случай, если middleware
// уберут или переставят.
func SecureHeaders() gin.HandlerFunc {
	return func(c *gin.Context) {
		h := c.Writer.Header()
		h.Set("Cache-Control", "no-store")
		h.Set("Pragma", "no-cache")
		h.Set("X-Content-Type-Options", "nosniff")
		c.Next()
	}
}
