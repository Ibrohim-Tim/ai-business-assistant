// Package server собирает http.Server с явными таймаутами и запускает его с аккуратным завершением.
package server

import (
	"context"
	"errors"
	"fmt"
	"log"
	"net"
	"net/http"
	"time"

	"assistant-backend/internal/config"
	"assistant-backend/internal/router"
)

// Таймауты http.Server. Все заданы явно: нулевое значение у net/http означает «без ограничения», и один медленный
// клиент мог бы держать соединение сколько угодно.
const (
	// ReadHeaderTimeout — сколько клиент может присылать строку запроса и заголовки (защита от «медленных заголовков»).
	ReadHeaderTimeout = 5 * time.Second
	// ReadTimeout — заголовки и тело целиком. Тела маленькие (код активации и вопрос ассистента не больше 1 КиБ), а клиент
	// на мобильной сети может быть медленным, поэтому запас втрое больше, чем на заголовки.
	ReadTimeout = 15 * time.Second
	// WriteTimeout — от конца чтения заголовков до конца записи ответа; больше самого долгого допустимого ответа
	// (LongestResponse), но не бесконечный.
	WriteTimeout = 30 * time.Second
	// IdleTimeout — сколько живёт keep-alive соединение без запросов.
	IdleTimeout = 60 * time.Second
	// MaxHeaderBytes — предел заголовков запроса (у net/http по умолчанию 1 МиБ). Токен 256 бит в base64 и обычные
	// заголовки занимают меньше килобайта; 16 КиБ с запасом.
	MaxHeaderBytes = 16 << 10

	// ShutdownTimeout — сколько после SIGINT/SIGTERM дорабатываются начатые запросы; затем соединения закрываются
	// принудительно. Скрипты прогонов после SIGTERM ждут дольше (см. app/integration_test: проверяет питон-тест).
	ShutdownTimeout = 10 * time.Second

	// readAllowance — запас на всё, что в запросе кроме ожидания модели: проверка токена и его продление (до 2 с),
	// чтение отчётов из базы и запись ответа.
	readAllowance = 10 * time.Second
)

// LongestResponse — самый долгий ответ, который сервер считает допустимым: самое долгое ожидание модели (карточки и /ask ждут
// AssistantModelDeadline, чат с моделью до config.MaxChatLLMDeadline) плюс запас на остальное.
// WriteTimeout обязан быть больше (его проверяет тест): иначе ответ, которому модель ещё не отказала, обрывался бы.
func LongestResponse() time.Duration {
	wait := max(router.AssistantModelDeadline, config.MaxChatLLMDeadline)
	return wait + readAllowance
}

// New — http.Server для обработчика h на адресе addr, со всеми таймаутами и пределом заголовков. BaseContext не
// задаётся: контекст запроса не привязан к сигналу остановки, поэтому начатые запросы дорабатывают.
func New(h http.Handler, addr string) *http.Server {
	return &http.Server{
		Addr:              addr,
		Handler:           h,
		ReadHeaderTimeout: ReadHeaderTimeout,
		ReadTimeout:       ReadTimeout,
		WriteTimeout:      WriteTimeout,
		IdleTimeout:       IdleTimeout,
		MaxHeaderBytes:    MaxHeaderBytes,
	}
}

// ErrShutdownTimeout — начатые запросы не завершились за отведённое время, соединения закрыты принудительно.
var ErrShutdownTimeout = errors.New("время на завершение вышло, оставшиеся соединения закрыты принудительно")

// Serve обслуживает srv на ln до отмены ctx, затем завершает работу: новые соединения не принимаются, начатые запросы
// дорабатывают не дольше timeout, потом принудительное закрытие (результат — ErrShutdownTimeout). В любом случае после
// остановки сервера вызываются closers по порядку (например, закрытие соединений с базой): запрос, ещё идущий после
// принудительного закрытия, не должен держать их открытыми. Ошибки closers добавляются к результату.
// nil — остановка штатная.
func Serve(ctx context.Context, srv *http.Server, ln net.Listener, timeout time.Duration, closers ...func() error) error {
	serveErr := make(chan error, 1)
	go func() { serveErr <- srv.Serve(ln) }()

	var result error
	select {
	case err := <-serveErr:
		// Сервер остановился сам (не по сигналу): ошибка приёма соединений.
		result = fmt.Errorf("сервер остановился: %w", err)
	case <-ctx.Done():
		log.Print("получен сигнал остановки: новые запросы не принимаются, начатые дорабатывают")
		shutdownCtx, cancel := context.WithTimeout(context.Background(), timeout)
		err := srv.Shutdown(shutdownCtx)
		cancel()
		if err != nil {
			_ = srv.Close()
			result = ErrShutdownTimeout
		}
		// srv.Serve возвращается сразу после Shutdown или Close; его результат (ErrServerClosed) не нужен, ждать его не надо.
	}

	for _, closeFn := range closers {
		if err := closeFn(); err != nil {
			result = errors.Join(result, fmt.Errorf("закрытие ресурса: %w", err))
		}
	}
	return result
}
