// issuecode — CLI для ручного онбординга: создаёт клиента (если его ещё нет) и выдаёт одноразовый
// код активации на одного человека в его компании. Код действует 24 часа; в базу пишется только хэш
// нормализованного кода, сам код печатается в stdout один раз и больше нигде не сохраняется.
//
// Код другого человека, ранее выданные коды и токены клиента команда не трогает.
package main

import (
	"errors"
	"flag"
	"fmt"
	"io"
	"log"
	"os"
	"strings"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/config"
	"assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
)

// activationCodeTTL — срок действия кода активации.
const activationCodeTTL = 24 * time.Hour

func main() {
	name := flag.String("name", "", "имя клиента (обязательно)")
	industry := flag.String("industry", "", "сфера деятельности клиента")
	label := flag.String("label", "", "роль человека, которому выдаётся код, например «директор» (обязательно, до 64 символов, без ФИО)")
	noPrintCode := flag.Bool("no-print-code", false, "не печатать код в stdout (нужен --code-fd: иначе выданный код нигде не появится)")
	codeFD := flag.Int("code-fd", 0, "номер открытого файлового дескриптора (3 и больше), в который записывается код без перевода строки; stdout при этом по-прежнему печатает код, если не указан --no-print-code")
	flag.Parse()

	if err := validateCodeOutput(*noPrintCode, *codeFD); err != nil {
		log.Fatalf("%v", err)
	}

	trimmedName := strings.TrimSpace(*name)
	if trimmedName == "" {
		log.Fatal("--name обязателен")
	}
	roleLabel, err := models.NormalizeLabel(*label, false)
	if err != nil {
		log.Fatalf("--label: %v", err)
	}

	cfg, err := config.Load()
	if err != nil {
		log.Fatalf("конфигурация: %v", err)
	}

	gormDB, err := db.Connect(cfg.DatabaseDSN)
	if err != nil {
		log.Fatalf("не удалось подключиться к базе: %v", err)
	}
	if err := db.Migrate(gormDB); err != nil {
		log.Fatalf("не удалось выполнить миграции: %v", err)
	}

	client, err := findOrCreateClient(gormDB, trimmedName, *industry)
	if err != nil {
		log.Fatalf("клиент: %v", err)
	}

	plainCode, expiresAt, err := issueActivationCode(gormDB, client.ID, roleLabel, cfg.AuthHashPepper, time.Now())
	if err != nil {
		log.Fatalf("выдача кода: %v", err)
	}

	var sink io.Writer
	if *codeFD != 0 {
		sink, err = openCodeSink(*codeFD)
		if err != nil {
			// код уже выдан, но взять его некуда: его хэш остаётся в базе и истечёт через сутки; это не утечка
			log.Fatalf("%v", err)
		}
	}
	if err := writeIssued(os.Stdout, sink, issued{
		ClientID: client.ID.String(), Label: roleLabel, ExpiresAt: expiresAt, Code: plainCode,
	}, !*noPrintCode); err != nil {
		log.Fatalf("вывод кода: %v", err)
	}
}

// issued — результат выдачи для вывода.
type issued struct {
	ClientID  string
	Label     string
	ExpiresAt time.Time
	Code      string
}

// validateCodeOutput проверяет флаги вывода кода до обращения к базе: без печати код должен уйти хотя бы в дескриптор, а сам
// дескриптор — не 0, 1 и 2 (там stdin, stdout и stderr: код попал бы на экран или в журнал).
func validateCodeOutput(noPrint bool, fd int) error {
	if fd < 0 || (fd > 0 && fd < 3) {
		return fmt.Errorf("--code-fd: нужен дескриптор 3 или больше, получено %d (0, 1 и 2 — stdin, stdout, stderr)", fd)
	}
	if noPrint && fd == 0 {
		return errors.New("--no-print-code без --code-fd: выданный код нигде бы не появился")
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

// writeIssued печатает результат выдачи. Код в stdout попадает только при printCode; в sink (если он задан) код записывается
// без перевода строки и больше нигде не появляется. При printCode == false в stdout только client_id, label и срок.
func writeIssued(stdout, sink io.Writer, r issued, printCode bool) error {
	if printCode {
		fmt.Fprintln(stdout, "Код активации выдан. Он одноразовый и нигде не хранится в открытом виде — передайте его человеку лично или на видеозвонке и не оставляйте в логах/тикетах.")
	} else {
		fmt.Fprintln(stdout, "Код активации выдан. Он одноразовый, в вывод не печатается и нигде не хранится в открытом виде.")
	}
	fmt.Fprintf(stdout, "client_id:  %s\n", r.ClientID)
	fmt.Fprintf(stdout, "label:      %s\n", r.Label)
	fmt.Fprintf(stdout, "действует до: %s\n", r.ExpiresAt.Format("2006-01-02 15:04 MST"))
	if printCode {
		fmt.Fprintf(stdout, "code:       %s\n", r.Code)
	}
	if sink != nil {
		if _, err := io.WriteString(sink, r.Code); err != nil {
			return err
		}
	}
	return nil
}

// issueActivationCode создаёт код активации клиента: хэш нормализованного кода и срок activationCodeTTL от now.
// Возвращает открытый код (с дефисами) и момент истечения. Других кодов и токенов клиента не трогает.
func issueActivationCode(gormDB *gorm.DB, clientID uuid.UUID, label, pepper string, now time.Time) (string, time.Time, error) {
	plainCode, err := security.GenerateActivationCode()
	if err != nil {
		return "", time.Time{}, fmt.Errorf("генерация кода: %w", err)
	}
	code := models.ActivationCode{
		ClientID:  clientID,
		CodeHash:  security.Hash(security.NormalizeActivationCode(plainCode), pepper),
		Label:     label,
		ExpiresAt: now.Add(activationCodeTTL),
	}
	if err := gormDB.Create(&code).Error; err != nil {
		return "", time.Time{}, err
	}
	return plainCode, code.ExpiresAt, nil
}

func findOrCreateClient(gormDB *gorm.DB, name, industry string) (models.Client, error) {
	var client models.Client
	// Silent-логгер на этот запрос: "not found" здесь — ожидаемый штатный
	// исход ("клиента ещё нет, создаём"), а не ошибка, которую стоит видеть в логе.
	quiet := gormDB.Session(&gorm.Session{Logger: gormDB.Logger.LogMode(logger.Silent)})
	err := quiet.Where("name = ?", name).First(&client).Error
	if err == nil {
		return client, nil
	}
	if !errors.Is(err, gorm.ErrRecordNotFound) {
		return models.Client{}, err
	}

	client = models.Client{Name: name, Industry: industry}
	if err := gormDB.Create(&client).Error; err != nil {
		return models.Client{}, err
	}
	return client, nil
}
