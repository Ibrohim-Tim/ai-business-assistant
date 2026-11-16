package main

import (
	"bytes"
	"errors"
	"io"
	"regexp"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Выдуманные значения: настоящих паролей и кодов в тестах нет.
const (
	synthPassword = "SYNTHETIC-pass-7d21e"
	demoName      = "ООО «Тёплый Дом» (демо)"
)

var fixedNow = func() time.Time { return time.Date(2026, 11, 16, 9, 0, 0, 0, time.UTC) }

var anyCode = regexp.MustCompile(`[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}-[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}-[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}`)

// harness собирает запуск run на тестовой базе: считает обращения к базе и подставляет буфер вместо дескриптора.
type harness struct {
	gdb      *gorm.DB
	connects int
	sink     bytes.Buffer
	sinkFD   int
	stdout   bytes.Buffer
	stderr   bytes.Buffer
}

func newHarness(t *testing.T) *harness {
	return &harness{gdb: testutil.NewDB(t)}
}

func (h *harness) run(args ...string) int {
	connect := func() (connection, error) {
		h.connects++
		return connection{DB: h.gdb, Pepper: testutil.Pepper, Target: db.Target{Host: "127.0.0.1", Port: 5432, Database: "assistant_test"}}, nil
	}
	open := func(fd int) (io.Writer, error) {
		h.sinkFD = fd
		return &h.sink, nil
	}
	return run(args, &h.stdout, &h.stderr, connect, fixedNow, open)
}

func (h *harness) codes(t *testing.T) int64 {
	t.Helper()
	var n int64
	if err := h.gdb.Model(&models.ActivationCode{}).Count(&n).Error; err != nil {
		t.Fatal(err)
	}
	return n
}

func (h *harness) clients(t *testing.T) int64 {
	t.Helper()
	var n int64
	if err := h.gdb.Model(&models.Client{}).Count(&n).Error; err != nil {
		t.Fatal(err)
	}
	return n
}

// requireNothingIssued: отказ не выдаёт код, не создаёт клиентов, ничего не пишет в дескриптор и не печатает код нигде.
func (h *harness) requireNothingIssued(t *testing.T, clientsBefore int64) {
	t.Helper()
	if n := h.codes(t); n != 0 {
		t.Errorf("при отказе выдано кодов: %d", n)
	}
	if n := h.clients(t); n != clientsBefore {
		t.Errorf("клиентов стало %d, было %d: команда не должна создавать клиентов", n, clientsBefore)
	}
	if h.sink.Len() != 0 {
		t.Errorf("в дескриптор что-то записано: %q", h.sink.String())
	}
	if anyCode.MatchString(h.stdout.String()) || anyCode.MatchString(h.stderr.String()) {
		t.Error("в выводе что-то похожее на код")
	}
}

func TestRunDemoClientByIDIssuesTheCodeOnlyIntoTheDescriptor(t *testing.T) {
	h := newHarness(t)
	other := testutil.CreateClient(t, h.gdb, "Чужой клиент", "")
	demo := testutil.CreateClient(t, h.gdb, demoName, "розница")

	if code := h.run("--client", demo.ID.String(), "--label", "директор", "--code-fd", "3"); code != 0 {
		t.Fatalf("код возврата %d, stderr: %s", code, h.stderr.String())
	}
	if h.sinkFD != 3 {
		t.Errorf("открыт дескриптор %d, ожидался 3", h.sinkFD)
	}
	issuedCode := h.sink.String()
	if !printedCode.MatchString(issuedCode) {
		t.Fatalf("в дескриптор записан не код: %q", issuedCode)
	}
	// код нигде больше не появляется: ни в stdout, ни в stderr (по умолчанию и вообще)
	for name, text := range map[string]string{"stdout": h.stdout.String(), "stderr": h.stderr.String()} {
		if strings.Contains(text, issuedCode) || strings.Contains(text, strings.ReplaceAll(issuedCode, "-", "")) || anyCode.MatchString(text) || strings.Contains(text, "code:") {
			t.Errorf("код попал в %s:\n%s", name, text)
		}
	}
	for _, want := range []string{"client_id:  " + demo.ID.String(), "label:      директор", "Работаю на: база \"assistant_test\""} {
		if !strings.Contains(h.stdout.String(), want) {
			t.Errorf("в stdout нет %q:\n%s", want, h.stdout.String())
		}
	}
	// код записан именно демо-клиенту, чужому — ничего
	var rows []models.ActivationCode
	if err := h.gdb.Find(&rows).Error; err != nil {
		t.Fatal(err)
	}
	if len(rows) != 1 || rows[0].ClientID != demo.ID || rows[0].Label != "директор" {
		t.Fatalf("записи кодов: %+v", rows)
	}
	var otherCodes int64
	h.gdb.Model(&models.ActivationCode{}).Where("client_id = ?", other.ID).Count(&otherCodes)
	if otherCodes != 0 {
		t.Errorf("чужому клиенту записано кодов: %d", otherCodes)
	}
	if want := fixedNow().Add(24 * time.Hour); !rows[0].ExpiresAt.Equal(want) {
		t.Errorf("срок %v, ожидалось %v", rows[0].ExpiresAt, want)
	}
}

func TestRunWithoutClientIsRefusedBeforeTheDatabase(t *testing.T) {
	h := newHarness(t)
	testutil.CreateClient(t, h.gdb, demoName, "")
	before := h.clients(t)
	for _, args := range [][]string{
		{"--label", "директор", "--code-fd", "3"},
		{"--client", "", "--label", "директор", "--code-fd", "3"},
		{"--client", "   ", "--label", "директор", "--code-fd", "3"},
	} {
		h = &harness{gdb: h.gdb}
		if code := h.run(args...); code != 2 {
			t.Errorf("%v: код возврата %d, ожидался 2", args, code)
		}
		if !strings.Contains(h.stderr.String(), "--client обязателен") || !strings.Contains(h.stderr.String(), "по умолчанию не выбирается") {
			t.Errorf("%v: сообщение: %q", args, h.stderr.String())
		}
		if h.connects != 0 {
			t.Errorf("%v: к базе обращались %d раз, ожидалось 0", args, h.connects)
		}
		h.requireNothingIssued(t, before)
	}
}

func TestRunUnknownClientIssuesNothing(t *testing.T) {
	h := newHarness(t)
	testutil.CreateClient(t, h.gdb, demoName, "")
	before := h.clients(t)
	if code := h.run("--client", uuid.New().String(), "--label", "директор", "--code-fd", "3"); code != 1 {
		t.Fatalf("код возврата %d, ожидался 1", code)
	}
	if !strings.Contains(h.stderr.String(), "клиент с таким id не найден") || !strings.Contains(h.stderr.String(), "Код не выдан") {
		t.Errorf("сообщение: %q", h.stderr.String())
	}
	h.requireNothingIssued(t, before)
	// нулевой UUID тоже «не найден», а не «первый попавшийся»
	h2 := &harness{gdb: h.gdb}
	if code := h2.run("--client", uuid.Nil.String(), "--label", "директор", "--code-fd", "3"); code != 1 {
		t.Errorf("нулевой id: код возврата %d, ожидался 1", code)
	}
	h2.requireNothingIssued(t, before)
}

func TestRunBadClientIDForms(t *testing.T) {
	base := newHarness(t)
	demo := testutil.CreateClient(t, base.gdb, demoName, "")
	id := demo.ID.String()
	for name, raw := range map[string]string{
		"не UUID":                   "demo",
		"имя вместо id":             demoName,
		"короткий":                  id[:35],
		"без дефисов":               strings.ReplaceAll(id, "-", ""),
		"в фигурных скобках":        "{" + id + "}",
		"с префиксом urn":           "urn:uuid:" + id,
		"лишний знак":               id + "0",
		"подстановка через запятую": id + "," + uuid.New().String(),
	} {
		h := &harness{gdb: base.gdb}
		if code := h.run("--client", raw, "--label", "директор", "--code-fd", "3"); code != 2 {
			t.Errorf("%s: код возврата %d, ожидался 2", name, code)
		}
		if !strings.Contains(h.stderr.String(), "--client должен быть UUID") {
			t.Errorf("%s: сообщение %q", name, h.stderr.String())
		}
		if h.connects != 0 {
			t.Errorf("%s: к базе обращались", name)
		}
		h.requireNothingIssued(t, 1)
	}
}

func TestRunExtraArgumentsAndRemovedFlags(t *testing.T) {
	base := newHarness(t)
	demo := testutil.CreateClient(t, base.gdb, demoName, "")
	good := []string{"--client", demo.ID.String(), "--label", "директор", "--code-fd", "3"}
	cases := []struct {
		name string
		args []string
		want string
	}{
		{"лишний аргумент", append(append([]string{}, good...), "ещё"), "лишние аргументы"},
		{"лишний аргумент в начале", append([]string{"ещё"}, good...), "лишние аргументы"},
		{"выбор по имени", append(append([]string{}, good...), "--name", demoName), "клиент выбирается только по --client"},
		{"создание клиента (--industry)", append(append([]string{}, good...), "--industry", "розница"), "клиентов команда не создаёт"},
		{"неизвестный параметр", append(append([]string{}, good...), "--all"), "неизвестный параметр --all"},
		{"нет роли", []string{"--client", demo.ID.String(), "--code-fd", "3"}, "--label"},
		{"роль из невидимых знаков", []string{"--client", demo.ID.String(), "--label", "\u200b", "--code-fd", "3"}, "--label"},
	}
	for _, c := range cases {
		h := &harness{gdb: base.gdb}
		if code := h.run(c.args...); code != 2 {
			t.Errorf("%s: код возврата %d, ожидался 2", c.name, code)
		}
		if !strings.Contains(h.stderr.String(), c.want) {
			t.Errorf("%s: сообщение %q, ожидалось с %q", c.name, h.stderr.String(), c.want)
		}
		if h.connects != 0 {
			t.Errorf("%s: к базе обращались", c.name)
		}
		h.requireNothingIssued(t, 1)
	}
}

func TestRunCodeIsNotPrintedByDefault(t *testing.T) {
	h := newHarness(t)
	demo := testutil.CreateClient(t, h.gdb, demoName, "")
	// без --code-fd код некуда отдать: он не выдаётся и не печатается
	for _, args := range [][]string{
		{"--client", demo.ID.String(), "--label", "директор"},
		{"--client", demo.ID.String(), "--label", "директор", "--no-print-code"},
		{"--client", demo.ID.String(), "--label", "директор", "--code-fd", "1"},
		{"--client", demo.ID.String(), "--label", "директор", "--code-fd", "2"},
		{"--client", demo.ID.String(), "--label", "директор", "--code-fd", "-3"},
	} {
		x := &harness{gdb: h.gdb}
		if code := x.run(args...); code != 2 {
			t.Errorf("%v: код возврата %d, ожидался 2", args, code)
		}
		if x.connects != 0 {
			t.Errorf("%v: к базе обращались", args)
		}
		x.requireNothingIssued(t, 1)
	}
}

func TestRunUnusableDescriptorIssuesNothing(t *testing.T) {
	h := newHarness(t)
	demo := testutil.CreateClient(t, h.gdb, demoName, "")
	var stdout, stderr bytes.Buffer
	connects := 0
	code := run([]string{"--client", demo.ID.String(), "--label", "директор", "--code-fd", "9"}, &stdout, &stderr,
		func() (connection, error) { connects++; return connection{DB: h.gdb, Pepper: testutil.Pepper}, nil },
		fixedNow,
		func(int) (io.Writer, error) {
			return nil, errors.New("--code-fd: дескриптор 9 не открыт")
		})
	if code != 2 || !strings.Contains(stderr.String(), "не открыт") {
		t.Errorf("код %d, stderr %q", code, stderr.String())
	}
	if connects != 0 || h.codes(t) != 0 {
		t.Errorf("при закрытом дескрипторе код не должен выдаваться: обращений к базе %d, кодов %d", connects, h.codes(t))
	}
}

func TestRunConnectionErrorsDoNotLeakSecrets(t *testing.T) {
	var stdout, stderr bytes.Buffer
	var sink bytes.Buffer
	code := run([]string{"--client", uuid.New().String(), "--label", "директор", "--code-fd", "3"}, &stdout, &stderr,
		func() (connection, error) {
			// не safeError: печататься может только общий текст
			return connection{}, errors.New("host=db.example.test password=" + synthPassword)
		},
		fixedNow,
		func(int) (io.Writer, error) { return &sink, nil })
	if code != 1 {
		t.Fatalf("код возврата %d, ожидался 1", code)
	}
	if strings.Contains(stderr.String(), synthPassword) || strings.Contains(stdout.String(), synthPassword) || strings.Contains(stderr.String(), "db.example.test") {
		t.Errorf("в выводе значения из строки подключения: %q", stderr.String())
	}
	if sink.Len() != 0 {
		t.Error("код записан без подключения к базе")
	}
	// safeError печатается как есть
	stderr.Reset()
	run([]string{"--client", uuid.New().String(), "--label", "директор", "--code-fd", "3"}, &stdout, &stderr,
		func() (connection, error) {
			return connection{}, safeError("не удалось подключиться к базе (база \"x\")")
		},
		fixedNow, func(int) (io.Writer, error) { return &sink, nil })
	if !strings.Contains(stderr.String(), "не удалось подключиться к базе") {
		t.Errorf("safeError не напечатан: %q", stderr.String())
	}
}

func TestRunHelp(t *testing.T) {
	var stdout, stderr bytes.Buffer
	code := run([]string{"-h"}, &stdout, &stderr, nil, fixedNow, nil)
	if code != 0 || !strings.Contains(stdout.String(), "--client <uuid клиента>") || stderr.Len() != 0 {
		t.Errorf("справка: код %d, stdout %q, stderr %q", code, stdout.String(), stderr.String())
	}
}

func TestRunPrintsTheClientNameWithoutControlCharacters(t *testing.T) {
	h := newHarness(t)
	c := testutil.CreateClient(t, h.gdb, "Клиент\u202eЭВИЛ\nвторая строка", "")
	if code := h.run("--client", c.ID.String(), "--label", "директор", "--code-fd", "3"); code != 0 {
		t.Fatalf("код %d: %s", code, h.stderr.String())
	}
	out := h.stdout.String()
	if strings.ContainsRune(out, '\u202e') || strings.Contains(out, "ЭВИЛ\nвторая") {
		t.Errorf("в имени клиента остались управляющие символы:\n%q", out)
	}
}
