package main

import (
	"os"
	"regexp"
	"strings"
	"testing"
)

// main тестом не запустить (он слушает порт и подключается к базе), поэтому проводку проверяет разбор исходника:
// остановка по SIGINT и SIGTERM, Serve с ограничением по времени и закрытием базы, ненулевой код при ошибке, выход
// через os.Exit(run()), чтобы отложенные вызовы выполнялись (log.Fatal выходит мимо них). Поведение самих Serve и New
// проверяют тесты пакета internal/server.
func TestMainWiringOfGracefulShutdown(t *testing.T) {
	b, err := os.ReadFile("main.go")
	if err != nil {
		t.Fatal(err)
	}
	src := string(b)

	for _, want := range []string{
		"signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)",
		"server.New(r, cfg.Addr())",
		"server.Serve(ctx, srv, ln, server.ShutdownTimeout, closeDB)",
		"sqlDB.Close()",
		"os.Exit(run())",
	} {
		if !strings.Contains(src, want) {
			t.Errorf("в main.go нет %q", want)
		}
	}
	// Ошибка Serve (в том числе ErrShutdownTimeout) даёт ненулевой код возврата.
	if !regexp.MustCompile(`(?s)err := server\.Serve\(.*?\); err != nil \{[^}]*return 1`).MatchString(src) {
		t.Error("ошибка server.Serve не приводит к return 1")
	}
	// Штатная остановка возвращает 0 в конце run.
	if !strings.Contains(src, "return 0\n}") {
		t.Error("штатная остановка не возвращает 0")
	}
	for _, banned := range []string{`log\.Fatal(f|ln)?\(`, `r\.Run\(`, `os\.Exit\(\d`} {
		if regexp.MustCompile(banned).MatchString(src) {
			t.Errorf("в main.go есть вызов %s: выход мимо отложенных вызовов и закрытия базы либо сервер без таймаутов", banned)
		}
	}
}
