// issuecode — CLI для ручного онбординга: выдаёт одноразовый код активации на одного человека в компании УЖЕ СУЩЕСТВУЮЩЕГО
// клиента. Клиент выбирается только явным id (--client <uuid>): без значения по умолчанию, без «первого попавшегося», без выбора
// по имени и без создания клиента. Код действует 24 часа; в базу пишется только хэш нормализованного кода. Код НИГДЕ не печатается
// (ни в stdout, ни в stderr): он записывается только в открытый дескриптор --code-fd, откуда его берёт тот, кто запустил команду.
//
// Код другого человека, ранее выданные коды и токены клиента команда не трогает.
//
// Коды возврата: 0 — код выдан, 1 — ошибка или отказ (нет клиента, база недоступна), 2 — неверное использование.
package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"os"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/accounts"
	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
)

// activationCodeTTL — срок действия кода активации.
const activationCodeTTL = 24 * time.Hour

const usage = `Использование: issuecode --client <uuid клиента> --label <роль> --code-fd <N> [--first-name <имя>]

  --client <uuid>    id клиента (обязательно); выбор по имени и создание клиента убраны
  --label <роль>     роль человека, которому выдаётся код, например «директор» (до 64 символов, без ФИО)
  --first-name <имя> необязательно: имя человека для приветствия в приложении (только имя, без фамилии; 1–40 символов: буквы,
                     пробел, дефис, апостроф). Без флага имя не указано. Имя хранится на коде, приложению отдаётся один раз при
                     активации и нигде не печатается
  --code-fd <N>      номер открытого файлового дескриптора (3 и больше), в который записывается код без перевода строки;
                     код больше нигде не печатается (в shell: --code-fd 3 3>файл-или-подстановка)
  --no-print-code    оставлен для совместимости со скриптами: код в stdout не печатается и без него

Коды возврата: 0 — код выдан, 1 — ошибка или отказ, 2 — неверное использование.
`

// safeError — ошибка подключения, текст которой заведомо не содержит секретов; run печатает только такие.
type safeError string

func (e safeError) Error() string { return string(e) }

// connection — открытая база, секрет-«перец» хэширования кодов и описание базы для печати.
type connection struct {
	DB     *gorm.DB
	Pepper string
	Target db.Target
}

// connectFunc открывает базу. Её ошибки выводятся, только если это safeError.
type connectFunc func() (connection, error)

func main() {
	os.Exit(run(os.Args[1:], os.Stdout, os.Stderr, connectFromConfig, time.Now, openCodeSink))
}

func connectFromConfig() (connection, error) {
	cfg, err := config.Load()
	if err != nil {
		return connection{}, safeError("конфигурация: " + err.Error())
	}
	target, err := db.TargetOf(cfg.DatabaseDSN)
	if err != nil {
		return connection{}, safeError(db.ErrParseDSN.Error())
	}
	gormDB, err := db.Connect(cfg.DatabaseDSN)
	if err != nil {
		// Текст ошибки драйвера не печатаем: в нём адрес и пользователь подключения.
		return connection{}, safeError("не удалось подключиться к базе (" + target.String() + ")")
	}
	if err := db.Migrate(gormDB); err != nil {
		return connection{}, safeError("не удалось выполнить миграции (" + target.String() + ")")
	}
	return connection{DB: gormDB, Pepper: cfg.AuthHashPepper, Target: target}, nil
}

// options — разобранные аргументы.
type options struct {
	client    uuid.UUID
	label     string
	firstName string // пусто — имя не указано (флага не было)
	fd        int
}

type usageError string

func (e usageError) Error() string { return string(e) }

// parseArgs разбирает командную строку до любого обращения к базе; usageError — неверное использование, flag.ErrHelp — справка.
func parseArgs(args []string) (options, error) {
	fs := flag.NewFlagSet("issuecode", flag.ContinueOnError)
	fs.SetOutput(io.Discard)
	client := fs.String("client", "", "")
	label := fs.String("label", "", "")
	firstName := fs.String("first-name", "", "")
	noPrintCode := fs.Bool("no-print-code", false, "")
	codeFD := fs.Int("code-fd", 0, "")
	if err := fs.Parse(args); err != nil {
		if errors.Is(err, flag.ErrHelp) {
			return options{}, flag.ErrHelp
		}
		if name, ok := undefinedFlag(err); ok {
			if name == "name" || name == "industry" {
				return options{}, usageError("параметр --" + name + " убран: клиент выбирается только по --client <uuid>, клиентов команда не создаёт")
			}
			return options{}, usageError("неизвестный параметр --" + name)
		}
		return options{}, usageError(err.Error())
	}
	if len(fs.Args()) != 0 {
		return options{}, usageError("лишние аргументы")
	}
	id, err := parseClientID(*client)
	if err != nil {
		return options{}, err
	}
	roleLabel, err := models.NormalizeLabel(*label, false)
	if err != nil {
		return options{}, usageError("--label: " + err.Error())
	}
	// Имя: флаг указан явно (в том числе пустым) — значит оно проверяется, пустое при этом ошибка. Сообщение без значения имени.
	given := false
	fs.Visit(func(f *flag.Flag) { given = given || f.Name == "first-name" })
	var name string
	if given {
		normalized, nameErr := models.NormalizeFirstName(*firstName)
		if nameErr != nil {
			return options{}, usageError("некорректное имя")
		}
		name = normalized
	}
	if err := validateCodeOutput(*noPrintCode, *codeFD); err != nil {
		return options{}, usageError(err.Error())
	}
	return options{client: id, label: roleLabel, firstName: name, fd: *codeFD}, nil
}

// undefinedFlag вытаскивает имя из ошибки пакета flag «flag provided but not defined: -name».
func undefinedFlag(err error) (string, bool) {
	const marker = "flag provided but not defined: -"
	msg := err.Error()
	i := strings.Index(msg, marker)
	if i < 0 {
		return "", false
	}
	return strings.TrimLeft(msg[i+len(marker):], "-"), true
}

// parseClientID разбирает id клиента: только обычная запись UUID (36 знаков), без фигурных скобок, префикса urn: и записи без дефисов.
func parseClientID(raw string) (uuid.UUID, error) {
	raw = strings.TrimSpace(raw)
	if raw == "" {
		return uuid.Nil, usageError("--client обязателен: укажите id клиента (uuid), клиент по умолчанию не выбирается")
	}
	if len(raw) != 36 {
		return uuid.Nil, usageError("--client должен быть UUID клиента в виде xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx")
	}
	id, err := uuid.Parse(raw)
	if err != nil {
		return uuid.Nil, usageError("--client должен быть UUID клиента в виде xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx")
	}
	return id, nil
}

// validateCodeOutput проверяет флаги вывода кода до обращения к базе: код выводится только в дескриптор, поэтому он обязателен;
// сам дескриптор — не 0, 1 и 2 (там stdin, stdout и stderr: код попал бы на экран или в журнал).
func validateCodeOutput(noPrint bool, fd int) error {
	if fd < 0 || (fd > 0 && fd < 3) {
		return fmt.Errorf("--code-fd: нужен дескриптор 3 или больше, получено %d (0, 1 и 2 — stdin, stdout, stderr)", fd)
	}
	if fd == 0 {
		if noPrint {
			return errors.New("--no-print-code без --code-fd: выданный код нигде бы не появился")
		}
		return errors.New("не указан --code-fd: код нигде не печатается, а только записывается в дескриптор (3 или больше), без него код некуда было бы отдать")
	}
	return nil
}

// openCodeSink открывает дескриптор для записи кода и проверяет, что он действительно открыт у процесса.
func openCodeSink(fd int) (io.Writer, error) {
	f := os.NewFile(uintptr(fd), "code")
	if f == nil {
		return nil, fmt.Errorf("--code-fd: дескриптор %d недоступен", fd)
	}
	if _, err := f.Stat(); err != nil {
		return nil, fmt.Errorf("--code-fd: дескриптор %d не открыт", fd)
	}
	return f, nil
}

// run выполняет команду и возвращает код возврата. База открывается только для верно набранной команды; код выдаётся только
// существующему клиенту, выбранному по id.
func run(args []string, stdout, stderr io.Writer, connect connectFunc, now func() time.Time, openSink func(int) (io.Writer, error)) int {
	opts, err := parseArgs(args)
	if errors.Is(err, flag.ErrHelp) {
		fmt.Fprint(stdout, usage)
		return 0
	}
	if err != nil {
		fmt.Fprintf(stderr, "Ошибка: %v\n\n%s", err, usage)
		return 2
	}
	// Дескриптор проверяется ДО выдачи: код, который некуда записать, не выдаётся совсем.
	sink, err := openSink(opts.fd)
	if err != nil {
		fmt.Fprintf(stderr, "Ошибка: %v\n", err)
		return 2
	}

	conn, err := connect()
	if err != nil {
		var safe safeError
		if errors.As(err, &safe) {
			fmt.Fprintf(stderr, "Ошибка: %s\n", safe)
		} else {
			fmt.Fprintln(stderr, "Ошибка: не удалось подключиться к базе")
		}
		return 1
	}
	fmt.Fprintf(stdout, "Работаю на: %s\n", conn.Target)

	client, err := findClient(conn.DB, opts.client)
	if errors.Is(err, gorm.ErrRecordNotFound) {
		fmt.Fprintln(stderr, "Ошибка: клиент с таким id не найден. Код не выдан, ничего не изменено.")
		return 1
	}
	if err != nil {
		// Текст ошибки базы не печатаем: в нём могут быть значения запроса.
		fmt.Fprintln(stderr, "Ошибка: не удалось прочитать клиента из базы. Код не выдан.")
		return 1
	}

	plainCode, expiresAt, err := issueActivationCode(conn.DB, client.ID, opts.label, opts.firstName, conn.Pepper, now())
	if err != nil {
		fmt.Fprintln(stderr, "Ошибка: не удалось выдать код (запись в базу не удалась). Код не выдан.")
		return 1
	}
	if err := writeIssued(stdout, sink, issued{
		ClientID: client.ID.String(), ClientName: client.Name, Label: opts.label, ExpiresAt: expiresAt, Code: plainCode,
	}); err != nil {
		// код уже выдан, но записать его не удалось: его хэш остаётся в базе и истечёт через сутки; это не утечка
		fmt.Fprintln(stderr, "Ошибка: код выдан, но записать его в дескриптор не удалось; он истечёт сам через сутки, выдайте новый.")
		return 1
	}
	return 0
}

// issued — результат выдачи для вывода.
type issued struct {
	ClientID   string
	ClientName string
	Label      string
	ExpiresAt  time.Time
	Code       string
}

// writeIssued печатает результат выдачи БЕЗ кода: в stdout только client_id, имя клиента, label и срок. Сам код записывается в
// sink без перевода строки и больше нигде не появляется.
func writeIssued(stdout, sink io.Writer, r issued) error {
	fmt.Fprintln(stdout, "Код активации выдан. Он одноразовый, в вывод не печатается и нигде не хранится в открытом виде.")
	fmt.Fprintf(stdout, "client:     %s\n", accounts.Sanitize(r.ClientName))
	fmt.Fprintf(stdout, "client_id:  %s\n", r.ClientID)
	fmt.Fprintf(stdout, "label:      %s\n", r.Label)
	fmt.Fprintf(stdout, "действует до: %s\n", r.ExpiresAt.Format("2006-01-02 15:04 MST"))
	_, err := io.WriteString(sink, r.Code)
	return err
}

// issueActivationCode создаёт код активации клиента: хэш нормализованного кода и срок activationCodeTTL от now.
// Возвращает открытый код (с дефисами) и момент истечения. firstName уже нормализован (пустой — имя не указано). Других кодов и
// токенов клиента не трогает.
func issueActivationCode(gormDB *gorm.DB, clientID uuid.UUID, label, firstName, pepper string, now time.Time) (string, time.Time, error) {
	plainCode, err := security.GenerateActivationCode()
	if err != nil {
		return "", time.Time{}, fmt.Errorf("генерация кода: %w", err)
	}
	code := models.ActivationCode{
		ClientID:  clientID,
		CodeHash:  security.Hash(security.NormalizeActivationCode(plainCode), pepper),
		Label:     label,
		FirstName: firstName,
		ExpiresAt: now.Add(activationCodeTTL),
	}
	if err := gormDB.Create(&code).Error; err != nil {
		return "", time.Time{}, err
	}
	return plainCode, code.ExpiresAt, nil
}

// findClient читает клиента по id. Не найден — gorm.ErrRecordNotFound. Клиентов команда не создаёт.
func findClient(gormDB *gorm.DB, id uuid.UUID) (models.Client, error) {
	var client models.Client
	// Silent-логгер: «не найден» — ожидаемый отказ, а не ошибка для журнала.
	quiet := gormDB.Session(&gorm.Session{Logger: gormDB.Logger.LogMode(logger.Silent)})
	err := quiet.Where("id = ?", id).First(&client).Error
	return client, err
}
