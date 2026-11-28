package main

import (
	"bytes"
	"errors"
	"io"
	"os"
	"os/exec"
	"path/filepath"
	"regexp"
	"strings"
	"syscall"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
	"assistant-backend/internal/testutil"
)

var printedCode = regexp.MustCompile(`^[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}(-[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}){2}$`)

func TestIssueActivationCode(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "ООО «Тёплый Дом»", "")
	now := time.Date(2026, 11, 3, 10, 0, 0, 0, time.UTC)

	plain, expiresAt, err := issueActivationCode(db, c.ID, "директор", "", testutil.Pepper, now)
	if err != nil {
		t.Fatalf("issueActivationCode: %v", err)
	}
	if !printedCode.MatchString(plain) {
		t.Fatalf("формат печатаемого кода: %q", plain)
	}
	if want := now.Add(24 * time.Hour); !expiresAt.Equal(want) {
		t.Errorf("срок %v, ожидалось ровно сутки от now: %v", expiresAt, want)
	}

	var row models.ActivationCode
	if err := db.First(&row, "client_id = ?", c.ID).Error; err != nil {
		t.Fatal(err)
	}
	if row.Label != "директор" || row.UsedAt != nil || row.RevokedAt != nil || !row.ExpiresAt.Equal(expiresAt) {
		t.Errorf("запись кода: %+v", row)
	}
	// Хранится хэш нормализованного кода: ввод с дефисами и без, в любом регистре, даёт тот же хэш.
	want := security.Hash(strings.ReplaceAll(plain, "-", ""), testutil.Pepper)
	if row.CodeHash != want {
		t.Error("хэш в базе не равен HMAC от кода без дефисов")
	}
	for _, typed := range []string{plain, strings.ToLower(plain), strings.ReplaceAll(plain, "-", ""), " " + plain + " "} {
		if got := security.Hash(security.NormalizeActivationCode(typed), testutil.Pepper); got != row.CodeHash {
			t.Errorf("ввод %q даёт другой хэш", typed)
		}
	}
	if strings.Contains(row.CodeHash, plain) || strings.Contains(row.CodeHash, strings.ReplaceAll(plain, "-", "")) {
		t.Error("открытый код попал в базу")
	}
}

// Новый код не отзывает ни токены клиента, ни ранее выданные коды: у каждого человека свой код.
func TestIssueDoesNotRevokeAnything(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	other := testutil.CreateClient(t, db, "Другой клиент", "")
	now := time.Now()
	testutil.CreateToken(t, db, c.ID, now.Add(time.Hour), false)

	first, _, err := issueActivationCode(db, c.ID, "директор", "", testutil.Pepper, now)
	if err != nil {
		t.Fatal(err)
	}
	second, _, err := issueActivationCode(db, c.ID, "бухгалтер", "", testutil.Pepper, now)
	if err != nil {
		t.Fatal(err)
	}
	if first == second {
		t.Fatal("два кода совпали")
	}
	if _, _, err := issueActivationCode(db, other.ID, "директор", "", testutil.Pepper, now); err != nil {
		t.Fatal(err)
	}

	var active, tokens, otherActive int64
	db.Model(&models.ActivationCode{}).Where("client_id = ? AND used_at IS NULL AND revoked_at IS NULL", c.ID).Count(&active)
	db.Model(&models.AuthToken{}).Where("client_id = ? AND revoked_at IS NULL", c.ID).Count(&tokens)
	db.Model(&models.ActivationCode{}).Where("client_id = ?", other.ID).Count(&otherActive)
	if active != 2 || tokens != 1 || otherActive != 1 {
		t.Errorf("активных кодов %d (ожидалось 2), токенов %d (ожидался 1), у другого клиента кодов %d (ожидался 1)", active, tokens, otherActive)
	}
}

func TestFindClientByID(t *testing.T) {
	gdb := testutil.NewDB(t)
	a := testutil.CreateClient(t, gdb, "Клиент А", "торговля")
	b := testutil.CreateClient(t, gdb, "Клиент Б", "")
	got, err := findClient(gdb, b.ID)
	if err != nil || got.ID != b.ID || got.Name != "Клиент Б" {
		t.Fatalf("клиент по id: %+v, %v", got, err)
	}
	got, err = findClient(gdb, a.ID)
	if err != nil || got.ID != a.ID {
		t.Fatalf("клиент по id: %+v, %v", got, err)
	}
	if _, err := findClient(gdb, uuid.New()); !errors.Is(err, gorm.ErrRecordNotFound) {
		t.Errorf("неизвестный id: %v, ожидалась ErrRecordNotFound", err)
	}
	var n int64
	gdb.Model(&models.Client{}).Count(&n)
	if n != 2 {
		t.Errorf("поиск не должен создавать клиентов: их %d, ожидалось 2", n)
	}
}

// ---- вывод кода: никогда не в stdout, только в дескриптор

var testIssued = issued{
	ClientID:   "11111111-2222-3333-4444-555555555555",
	ClientName: "ООО Тест",
	Label:      "директор",
	ExpiresAt:  time.Date(2026, 11, 4, 10, 0, 0, 0, time.UTC),
	Code:       "ABCD-2345-WXYZ",
}

func TestWriteIssuedNeverPrintsTheCode(t *testing.T) {
	var out, sink bytes.Buffer
	if err := writeIssued(&out, &sink, testIssued); err != nil {
		t.Fatal(err)
	}
	text := out.String()
	if strings.Contains(text, testIssued.Code) || strings.Contains(text, strings.ReplaceAll(testIssued.Code, "-", "")) || strings.Contains(text, "code:") {
		t.Errorf("код попал в stdout:\n%s", text)
	}
	// остальное (не секрет) печатается: по client_id выставляется подписка
	for _, want := range []string{"client:     ООО Тест", "client_id:  " + testIssued.ClientID, "label:      директор", "действует до: 2026-11-04 10:00 UTC"} {
		if !strings.Contains(text, want) {
			t.Errorf("в выводе нет %q:\n%s", want, text)
		}
	}
	if got := sink.String(); got != testIssued.Code {
		t.Errorf("в дескриптор записано %q, ожидалось ровно код без перевода строки %q", got, testIssued.Code)
	}
}

func TestValidateCodeOutput(t *testing.T) {
	cases := []struct {
		name    string
		noPrint bool
		fd      int
		wantErr string
	}{
		{"по умолчанию: дескриптора нет, код некуда отдать", false, 0, "не указан --code-fd"},
		{"дескриптор 3", false, 3, ""},
		{"без печати, дескриптор 3", true, 3, ""},
		{"без печати, дескриптор 9", true, 9, ""},
		{"без печати и без дескриптора: код потерялся бы", true, 0, "нигде бы не появился"},
		{"дескриптор 1 (stdout)", false, 1, "3 или больше"},
		{"дескриптор 2 (stderr)", true, 2, "3 или больше"},
		{"отрицательный", false, -1, "3 или больше"},
	}
	for _, c := range cases {
		err := validateCodeOutput(c.noPrint, c.fd)
		switch {
		case c.wantErr == "" && err != nil:
			t.Errorf("%s: неожиданная ошибка %v", c.name, err)
		case c.wantErr != "" && (err == nil || !strings.Contains(err.Error(), c.wantErr)):
			t.Errorf("%s: ошибка %v, ожидалось с %q", c.name, err, c.wantErr)
		}
	}
}

func TestOpenCodeSinkWritesToTheDescriptor(t *testing.T) {
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	defer w.Close()
	// openCodeSink оборачивает номер в свой *os.File, а его финализатор закрывает номер: передаём копию дескриптора, чтобы
	// закрытие не задело ни канал теста, ни чужой дескриптор, получивший тот же номер позже (так подвисали соседние тесты с базой)
	dup, err := syscall.Dup(int(w.Fd()))
	if err != nil {
		t.Fatal(err)
	}
	sink, err := openCodeSink(dup)
	if err != nil {
		t.Fatal(err)
	}
	if _, err := io.WriteString(sink, "ABCD-2345-WXYZ"); err != nil {
		t.Fatal(err)
	}
	if err := sink.(*os.File).Close(); err != nil {
		t.Fatal(err)
	}
	w.Close()
	got, _ := io.ReadAll(r)
	if string(got) != "ABCD-2345-WXYZ" {
		t.Errorf("из дескриптора прочитано %q", got)
	}
}

func TestOpenCodeSinkRejectsClosedDescriptor(t *testing.T) {
	if _, err := openCodeSink(987); err == nil || !strings.Contains(err.Error(), "не открыт") {
		t.Errorf("закрытый дескриптор: %v", err)
	}
}

// Собранная команда: без --client и без --code-fd отказывает ещё до обращения к базе, ничего не печатает в stdout, а в сообщении
// об ошибке нет ни кода, ни значений.
func TestBinaryRejectsBeforeTouchingTheDatabase(t *testing.T) {
	bin := filepath.Join(t.TempDir(), "issuecode")
	if out, err := exec.Command("go", "build", "-o", bin, ".").CombinedOutput(); err != nil {
		t.Fatalf("сборка: %v\n%s", err, out)
	}
	cases := []struct {
		name string
		args []string
		want string
	}{
		{"нет --client", []string{"--label", "директор", "--code-fd", "3"}, "--client обязателен"},
		{"выбор по имени убран", []string{"--name", "Тест", "--label", "директор", "--code-fd", "3"}, "клиент выбирается только по --client"},
		{"нет --code-fd", []string{"--client", "11111111-2222-3333-4444-555555555555", "--label", "директор"}, "не указан --code-fd"},
		{"--no-print-code без --code-fd", []string{"--client", "11111111-2222-3333-4444-555555555555", "--label", "директор", "--no-print-code"}, "нигде бы не появился"},
		{"некорректное имя", []string{"--client", "11111111-2222-3333-4444-555555555555", "--label", "директор", "--code-fd", "3", "--first-name", "СекретноеИмя1"}, "некорректное имя"},
		{"пустое имя при явном флаге", []string{"--client", "11111111-2222-3333-4444-555555555555", "--label", "директор", "--code-fd", "3", "--first-name", "  "}, "некорректное имя"},
	}
	for _, c := range cases {
		cmd := exec.Command(bin, c.args...)
		cmd.Env = []string{"PATH=" + os.Getenv("PATH")} // без DATABASE_URL: до базы дело не дойдёт
		var stdout, stderr bytes.Buffer
		cmd.Stdout, cmd.Stderr = &stdout, &stderr
		err := cmd.Run()
		var exit *exec.ExitError
		if !errors.As(err, &exit) || exit.ExitCode() != 2 {
			t.Errorf("%s: ожидался код возврата 2, получено %v", c.name, err)
		}
		if stdout.Len() != 0 {
			t.Errorf("%s: в stdout что-то напечатано: %q", c.name, stdout.String())
		}
		if !strings.Contains(stderr.String(), c.want) {
			t.Errorf("%s: не то сообщение: %q", c.name, stderr.String())
		}
		if strings.Contains(stderr.String(), "СекретноеИмя") || strings.Contains(stdout.String(), "СекретноеИмя") {
			t.Errorf("%s: значение имени попало в вывод: %q", c.name, stderr.String())
		}
	}
}
