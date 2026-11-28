package main

import (
	"bytes"
	"errors"
	"log"
	"strings"
	"testing"

	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Выдуманные имена: настоящих имён клиентов в тестах нет.
const secretName = "Секретоимя"

const demoClientArg = "11111111-2222-3333-4444-555555555555"

func baseArgs(extra ...string) []string {
	return append([]string{"--client", demoClientArg, "--label", "директор", "--code-fd", "3"}, extra...)
}

// parseArgs: имя нормализуется; без флага имени нет; пустое при явном флаге и некорректное — usageError без значения.
func TestParseArgsFirstName(t *testing.T) {
	t.Run("без флага имя не указано", func(t *testing.T) {
		opts, err := parseArgs(baseArgs())
		if err != nil || opts.firstName != "" {
			t.Fatalf("%+v %v", opts, err)
		}
	})
	t.Run("с флагом имя нормализуется", func(t *testing.T) {
		opts, err := parseArgs(baseArgs("--first-name", "  алексей  "))
		if err != nil || opts.firstName != "Алексей" {
			t.Fatalf("%q %v", opts.firstName, err)
		}
	})
	t.Run("форма --first-name=значение", func(t *testing.T) {
		opts, err := parseArgs(baseArgs("--first-name=Анна-Мария"))
		if err != nil || opts.firstName != "Анна-Мария" {
			t.Fatalf("%q %v", opts.firstName, err)
		}
	})
	bad := map[string]string{
		"пусто":          "",
		"пробелы":        "   ",
		"цифры":          secretName + "1",
		"html":           "<" + secretName + ">",
		"41 символ":      strings.Repeat("я", 41),
		"bidi":           secretName + "\u202e",
		"zero-width":     secretName[:4] + "\u200b" + secretName[4:],
		"табуляция":      secretName[:4] + "\t" + secretName[4:],
		"слэш":           secretName + "/x",
		"управляющий":    secretName[:4] + "\x01" + secretName[4:],
		"не UTF-8":       secretName + "\xff",
		"фамилия цифрой": secretName + " 2",
	}
	for name, value := range bad {
		t.Run("некорректное: "+name, func(t *testing.T) {
			_, err := parseArgs(baseArgs("--first-name", value))
			var ue usageError
			if !errors.As(err, &ue) {
				t.Fatalf("ожидалась usageError, получено %v", err)
			}
			if err.Error() != "некорректное имя" {
				t.Errorf("сообщение %q", err.Error())
			}
			if value != "" && len(strings.TrimSpace(value)) > 3 && strings.Contains(err.Error(), strings.TrimSpace(value)) {
				t.Error("значение имени в сообщении")
			}
		})
	}
}

// Некорректное имя: код возврата 2, ни базы, ни дескриптора, в выводе нет значения имени. Без базы: до неё дело не доходит.
func TestRunInvalidFirstNameIsUsageErrorWithoutTheValue(t *testing.T) {
	for _, value := range []string{secretName + "1", "", "   ", "<" + secretName + ">", strings.Repeat("я", 41), secretName + "\u202e"} {
		h := &harness{}
		var logs bytes.Buffer
		old := log.Writer()
		log.SetOutput(&logs)
		code := h.run(baseArgs("--first-name", value)...)
		log.SetOutput(old)
		if code != 2 {
			t.Errorf("%q: код возврата %d, ожидался 2", value, code)
		}
		if h.connects != 0 {
			t.Errorf("%q: к базе обращались", value)
		}
		if h.sink.Len() != 0 {
			t.Errorf("%q: в дескриптор записано: %q", value, h.sink.String())
		}
		if !strings.Contains(h.stderr.String(), "некорректное имя") {
			t.Errorf("%q: сообщение: %q", value, h.stderr.String())
		}
		for name, text := range map[string]string{"stdout": h.stdout.String(), "stderr": h.stderr.String(), "журнал": logs.String()} {
			if strings.Contains(text, secretName) || (strings.TrimSpace(value) != "" && strings.Contains(text, strings.TrimSpace(value))) {
				t.Errorf("%q: значение имени попало в %s: %q", value, name, text)
			}
		}
	}
}

// Справка описывает флаг и говорит, что имя не печатается.
func TestUsageMentionsFirstName(t *testing.T) {
	for _, want := range []string{"--first-name", "без фамилии", "нигде не печатается"} {
		if !strings.Contains(usage, want) {
			t.Errorf("в справке нет %q", want)
		}
	}
}

// ---- с базой (testutil.NewDB): запускает владелец при прогоне слоёв ----

func nameOf(t *testing.T, h *harness) string {
	t.Helper()
	var rows []models.ActivationCode
	if err := h.gdb.Find(&rows).Error; err != nil || len(rows) != 1 {
		t.Fatalf("записи кодов: %d %v", len(rows), err)
	}
	return rows[0].FirstName
}

func TestRunWithFirstNameStoresItOnTheCodeAndPrintsNothing(t *testing.T) {
	h := newHarness(t)
	demo := testutil.CreateClient(t, h.gdb, demoName, "")
	var logs bytes.Buffer
	old := log.Writer()
	log.SetOutput(&logs)
	defer log.SetOutput(old)

	if code := h.run("--client", demo.ID.String(), "--label", "директор", "--code-fd", "3", "--first-name", " алексей "); code != 0 {
		t.Fatalf("код возврата %d, stderr: %s", code, h.stderr.String())
	}
	if got := nameOf(t, h); got != "Алексей" {
		t.Errorf("в базе имя %q, ожидалось нормализованное «Алексей»", got)
	}
	for name, text := range map[string]string{"stdout": h.stdout.String(), "stderr": h.stderr.String(), "дескриптор": h.sink.String(), "журнал": logs.String()} {
		if strings.Contains(text, "Алексей") || strings.Contains(text, "алексей") {
			t.Errorf("имя попало в %s: %q", name, text)
		}
	}
	if !printedCode.MatchString(h.sink.String()) {
		t.Errorf("в дескриптор записан не код: %q", h.sink.String())
	}
}

func TestRunWithoutFirstNameLeavesItEmpty(t *testing.T) {
	h := newHarness(t)
	demo := testutil.CreateClient(t, h.gdb, demoName, "")
	if code := h.run("--client", demo.ID.String(), "--label", "директор", "--code-fd", "3"); code != 0 {
		t.Fatalf("код возврата %d, stderr: %s", code, h.stderr.String())
	}
	if got := nameOf(t, h); got != "" {
		t.Errorf("в базе имя %q, ожидалась пустая строка", got)
	}
}

func TestRunInvalidFirstNameIssuesNothingInTheDatabase(t *testing.T) {
	h := newHarness(t)
	demo := testutil.CreateClient(t, h.gdb, demoName, "")
	before := h.clients(t)
	if code := h.run("--client", demo.ID.String(), "--label", "директор", "--code-fd", "3", "--first-name", "Иван1"); code != 2 {
		t.Fatalf("код возврата %d, ожидался 2", code)
	}
	h.requireNothingIssued(t, before)
	if strings.Contains(h.stdout.String()+h.stderr.String(), "Иван1") {
		t.Error("значение имени в выводе")
	}
}
