package server_test

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"sync/atomic"
	"testing"
	"time"

	"assistant-backend/internal/config"
	"assistant-backend/internal/router"
	"assistant-backend/internal/server"
)

// Настройки http.Server. Значения записаны здесь отдельно от кода (спецификация, а не копия констант).
func TestNewSetsEveryTimeout(t *testing.T) {
	h := http.NewServeMux()
	srv := server.New(h, "127.0.0.1:8080")

	if srv.Addr != "127.0.0.1:8080" || srv.Handler != http.Handler(h) {
		t.Errorf("адрес %q или обработчик не переданы", srv.Addr)
	}
	if srv.BaseContext != nil {
		t.Error("BaseContext задан: контекст запроса привязан к чему-то, и начатые запросы могут отмениться при остановке")
	}
	spec := []struct {
		name      string
		got, want time.Duration
	}{
		{"ReadHeaderTimeout", srv.ReadHeaderTimeout, 5 * time.Second},
		{"ReadTimeout", srv.ReadTimeout, 15 * time.Second},
		{"WriteTimeout", srv.WriteTimeout, 30 * time.Second},
		{"IdleTimeout", srv.IdleTimeout, 60 * time.Second},
	}
	for _, s := range spec {
		if s.got == 0 {
			t.Errorf("%s равен нулю (без ограничения)", s.name)
		}
		if s.got != s.want {
			t.Errorf("%s = %v, по спецификации %v", s.name, s.got, s.want)
		}
	}
	if srv.MaxHeaderBytes != 16<<10 {
		t.Errorf("MaxHeaderBytes = %d, по спецификации %d", srv.MaxHeaderBytes, 16<<10)
	}
}

// Соотношения между значениями: заголовки входят в чтение, ответ можно записать позже, чем клиент ответил, но
// ответ самого долгого допустимого запроса успевает уйти, а значения не бесконечные.
func TestTimeoutRelations(t *testing.T) {
	srv := server.New(http.NewServeMux(), ":0")
	if srv.ReadHeaderTimeout > srv.ReadTimeout {
		t.Errorf("ReadHeaderTimeout %v больше ReadTimeout %v", srv.ReadHeaderTimeout, srv.ReadTimeout)
	}
	longest := server.LongestResponse()
	if longest != 25*time.Second {
		t.Errorf("самый долгий ответ %v, по спецификации 25 с (чат с моделью до 15 с и 10 с на токен, отчёты и запись ответа)", longest)
	}
	if longest < router.AssistantModelDeadline+10*time.Second {
		t.Errorf("самый долгий ответ %v короче ожидания модели карточек %v и запаса", longest, router.AssistantModelDeadline)
	}
	if longest < config.MaxChatLLMDeadline+10*time.Second {
		t.Errorf("самый долгий ответ %v короче срока чата с моделью %v и запаса", longest, config.MaxChatLLMDeadline)
	}
	if srv.WriteTimeout <= longest {
		t.Errorf("WriteTimeout %v не больше самого долгого ответа %v: ответ с моделью успевал бы не всегда", srv.WriteTimeout, longest)
	}
	for name, d := range map[string]time.Duration{
		"WriteTimeout": srv.WriteTimeout, "ReadTimeout": srv.ReadTimeout, "IdleTimeout": srv.IdleTimeout,
	} {
		if d > 5*time.Minute {
			t.Errorf("%s = %v: слишком велик, по сути без ограничения", name, d)
		}
	}
	if srv.MaxHeaderBytes <= 0 || srv.MaxHeaderBytes > 64<<10 {
		t.Errorf("MaxHeaderBytes = %d вне разумных пределов (0, 64 КиБ]", srv.MaxHeaderBytes)
	}
	// Время завершения: достаточно, чтобы закончился самый долгий запрос, но скрипты ждут конечное время (проверяет питон-тест).
	if server.ShutdownTimeout < 10*time.Second || server.ShutdownTimeout > 15*time.Second {
		t.Errorf("ShutdownTimeout = %v, по спецификации 10–15 с", server.ShutdownTimeout)
	}
}

// --- завершение ---

// start запускает Serve на loopback-порту (в тесте — localhost, не внешняя сеть) и возвращает адрес, функцию «сигнал»
// и канал результата Serve.
func start(t *testing.T, h http.Handler, timeout time.Duration, closers ...func() error) (addr string, signal func(), result <-chan error) {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatalf("listen: %v", err)
	}
	ctx, cancel := context.WithCancel(context.Background())
	t.Cleanup(cancel)
	res := make(chan error, 1)
	srv := server.New(h, ln.Addr().String())
	go func() { res <- server.Serve(ctx, srv, ln, timeout, closers...) }()
	return ln.Addr().String(), cancel, res
}

func waitErr(t *testing.T, ch <-chan error, within time.Duration) error {
	t.Helper()
	select {
	case err := <-ch:
		return err
	case <-time.After(within):
		t.Fatalf("Serve не вернулся за %v", within)
		return nil
	}
}

type answer struct {
	status int
	body   string
	err    error
}

func get(addr string) <-chan answer {
	out := make(chan answer, 1)
	go func() {
		client := &http.Client{Timeout: 10 * time.Second, Transport: &http.Transport{DisableKeepAlives: true}}
		resp, err := client.Get("http://" + addr + "/")
		if err != nil {
			out <- answer{err: err}
			return
		}
		defer resp.Body.Close()
		b, _ := io.ReadAll(resp.Body)
		out <- answer{status: resp.StatusCode, body: string(b)}
	}()
	return out
}

// refused — пока сервер завершается, новое соединение не принимается (порт закрыт).
func refused(addr string) bool {
	deadline := time.Now().Add(3 * time.Second)
	for time.Now().Before(deadline) {
		c, err := net.DialTimeout("tcp", addr, 200*time.Millisecond)
		if err != nil {
			return true
		}
		_ = c.Close()
		time.Sleep(10 * time.Millisecond)
	}
	return false
}

// Запрос, начатый до сигнала, дорабатывает и получает ответ; новый после сигнала не принимается; закрытие ресурсов
// идёт после того, как запрос закончился; результат — nil. Контекст идущего запроса сигналом не отменяется.
func TestShutdownFinishesStartedRequestAndRefusesNew(t *testing.T) {
	started := make(chan struct{})
	release := make(chan struct{})
	var ctxErrAtEnd atomic.Value
	handlerDone := make(chan struct{})
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		close(started)
		<-release
		ctxErrAtEnd.Store(r.Context().Err() == nil)
		_, _ = io.WriteString(w, "доделан")
		close(handlerDone)
	})
	var closedAfterHandler atomic.Bool
	closer := func() error {
		select {
		case <-handlerDone:
			closedAfterHandler.Store(true)
		default:
		}
		return nil
	}

	addr, signal, result := start(t, h, 5*time.Second, closer)
	reply := get(addr)
	<-started
	signal()
	if !refused(addr) {
		t.Fatal("после сигнала новое соединение всё ещё принимается")
	}
	select {
	case err := <-result:
		t.Fatalf("Serve вернулся (%v), пока запрос не закончен", err)
	case <-time.After(150 * time.Millisecond):
	}
	close(release)

	a := <-reply
	if a.err != nil || a.status != http.StatusOK || a.body != "доделан" {
		t.Fatalf("начатый запрос не доработал: %+v", a)
	}
	if err := waitErr(t, result, 5*time.Second); err != nil {
		t.Fatalf("штатная остановка вернула ошибку: %v", err)
	}
	if v, _ := ctxErrAtEnd.Load().(bool); !v {
		t.Error("контекст идущего запроса был отменён сигналом остановки")
	}
	if !closedAfterHandler.Load() {
		t.Error("закрытие ресурсов вызвано до завершения запроса (или не вызвано)")
	}
}

// Время вышло: запрос не закончился, соединения закрываются принудительно, результат — ErrShutdownTimeout, ресурсы
// закрыты, а Serve вернулся примерно через заданное время, а не позже.
func TestShutdownForcesCloseAfterTimeout(t *testing.T) {
	started := make(chan struct{})
	release := make(chan struct{})
	t.Cleanup(func() { close(release) })
	h := http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
		close(started)
		<-release
	})
	var closed atomic.Int32
	addr, signal, result := start(t, h, 300*time.Millisecond, func() error { closed.Add(1); return nil })

	reply := get(addr)
	<-started
	begun := time.Now()
	signal()

	err := waitErr(t, result, 5*time.Second)
	took := time.Since(begun)
	if !errors.Is(err, server.ErrShutdownTimeout) {
		t.Fatalf("ошибка %v, ожидалась ErrShutdownTimeout", err)
	}
	if took < 250*time.Millisecond || took > 3*time.Second {
		t.Errorf("остановка заняла %v при ожидании 300 мс: не ждала или ждала слишком долго", took)
	}
	// Соединение закрыто принудительно: клиент узнаёт об этом сразу, а не по своему таймауту (10 с).
	select {
	case a := <-reply:
		if a.err == nil {
			t.Errorf("запрос получил ответ %+v: соединение должно было закрыться принудительно", a)
		}
	case <-time.After(3 * time.Second):
		t.Error("соединение не закрыто принудительно: клиент всё ещё ждёт")
	}
	if closed.Load() != 1 {
		t.Errorf("закрытие ресурсов вызвано %d раз, ожидался 1", closed.Load())
	}
}

// Закрытие ресурсов идёт всегда и по порядку; ошибка закрытия попадает в результат, остальные закрытия всё равно
// выполняются.
func TestShutdownRunsAllClosersAndReportsTheirErrors(t *testing.T) {
	var order []int
	boom := errors.New("закрытие не удалось")
	addr, signal, result := start(t, http.NotFoundHandler(), time.Second,
		func() error { order = append(order, 1); return boom },
		func() error { order = append(order, 2); return nil },
	)
	_ = addr
	signal()
	err := waitErr(t, result, 5*time.Second)
	if !errors.Is(err, boom) {
		t.Fatalf("ошибка %v не содержит ошибку закрытия", err)
	}
	if len(order) != 2 || order[0] != 1 || order[1] != 2 {
		t.Errorf("порядок или число закрытий: %v", order)
	}
}

// Сервер остановился не по сигналу (слушатель закрыт): Serve возвращает ошибку, а ресурсы всё равно закрыты.
func TestServeErrorStillClosesResources(t *testing.T) {
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	_ = ln.Close()
	var closed atomic.Bool
	srv := server.New(http.NotFoundHandler(), "127.0.0.1:0")
	got := server.Serve(context.Background(), srv, ln, time.Second, func() error { closed.Store(true); return nil })
	if got == nil {
		t.Fatal("закрытый слушатель не дал ошибки")
	}
	if !closed.Load() {
		t.Error("ресурсы не закрыты после ошибки Serve")
	}
}
