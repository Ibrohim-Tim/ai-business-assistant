package clientprofile_test

import (
	"bytes"
	"errors"
	"log"
	"testing"

	"github.com/google/uuid"
	"gorm.io/gorm"
	"gorm.io/gorm/logger"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

func str(s string) *string { return &s }

func TestSupportedTaxRegime(t *testing.T) {
	cases := map[string]bool{
		"usn_income_expense": true,
		"usn_income":         true, // с блока 3a «доходы» считаются по ставке из профиля
		"osno":               false,
		"patent":             false,
		"npd":                false,
		"":                   false,
		"USN_INCOME_EXPENSE": false,
	}
	for regime, want := range cases {
		if got := clientprofile.SupportedTaxRegime(regime); got != want {
			t.Errorf("SupportedTaxRegime(%q) = %v, want %v", regime, got, want)
		}
	}
}

func TestStoresApplicable(t *testing.T) {
	cases := map[string]bool{
		"retail": true, "wholesale": true, "catering": true, "mixed": true,
		"services": false, "marketplace": false,
		"": true, // вид не задан: прежнее поведение, всё применимо
	}
	for kind, want := range cases {
		if got := clientprofile.StoresApplicable(kind); got != want {
			t.Errorf("StoresApplicable(%q) = %v, want %v", kind, got, want)
		}
	}
}

func TestChangeValidate(t *testing.T) {
	bad := []clientprofile.Change{
		{BusinessKind: str("shop")},
		{BusinessKind: str("")},
		{TaxRegime: str("usn")},
		{TaxRegime: str("")},
		{AccountingMethod: str("mixed")},
		{AccountingMethod: str("")},
	}
	for i, c := range bad {
		var inv clientprofile.ErrInvalid
		if err := c.Validate(); !errors.As(err, &inv) {
			t.Errorf("случай %d: ждали ErrInvalid, получили %v", i, err)
		}
	}
	good := clientprofile.Change{BusinessKind: str("services"), TaxRegime: str("osno"), AccountingMethod: str("accrual"), VAT: &clientprofile.VATChange{Payer: true}}
	if err := good.Validate(); err != nil {
		t.Errorf("верное изменение отвергнуто: %v", err)
	}
	if err := (clientprofile.Change{}).Validate(); err != nil {
		t.Errorf("пустое изменение отвергнуто: %v", err)
	}
}

func TestGetWithoutProfile(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "тест")
	p, err := clientprofile.Get(db, c.ID)
	if err != nil {
		t.Fatal(err)
	}
	if p.HasRow || p.BusinessKind != "" || p.TaxRegime != "" || p.VATPayer != nil || p.AccountingMethod != "" {
		t.Errorf("ждали пустой профиль, получили %+v", p)
	}
	if on, err := clientprofile.StoresEnabled(db, c.ID); err != nil || !on {
		t.Errorf("без профиля магазины применимы: %v, %v", on, err)
	}
}

func TestSetCreatesProfileAndKeepsOtherFields(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "тест")
	p, err := clientprofile.Set(db, c.ID, clientprofile.Change{BusinessKind: str("services"), VAT: &clientprofile.VATChange{Payer: true}})
	if err != nil {
		t.Fatal(err)
	}
	if !p.HasRow || p.BusinessKind != "services" || p.VATPayer == nil || !*p.VATPayer || p.AccountingMethod != "" || p.TaxRegime != "" {
		t.Fatalf("после первого set: %+v", p)
	}
	// второй set меняет только названное
	p, err = clientprofile.Set(db, c.ID, clientprofile.Change{AccountingMethod: str("accrual")})
	if err != nil {
		t.Fatal(err)
	}
	if p.BusinessKind != "services" || p.VATPayer == nil || !*p.VATPayer || p.AccountingMethod != "accrual" {
		t.Fatalf("второй set затёр прежнее: %+v", p)
	}
	// неизвестно сбрасывает флаг
	p, err = clientprofile.Set(db, c.ID, clientprofile.Change{VAT: &clientprofile.VATChange{Unknown: true}})
	if err != nil {
		t.Fatal(err)
	}
	if p.VATPayer != nil {
		t.Errorf("vat unknown: ждали nil, получили %v", *p.VATPayer)
	}
	// не плательщик: false, а не nil
	p, err = clientprofile.Set(db, c.ID, clientprofile.Change{VAT: &clientprofile.VATChange{}})
	if err != nil {
		t.Fatal(err)
	}
	if p.VATPayer == nil || *p.VATPayer {
		t.Errorf("vat not_payer: ждали false, получили %v", p.VATPayer)
	}
	var n int64
	db.Model(&models.ClientProfile{}).Where("client_id = ?", c.ID).Count(&n)
	if n != 1 {
		t.Errorf("строк профиля %d, ждали 1", n)
	}
}

func TestSetTaxRegimeWritesTaxProfile(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "тест")
	// неподдерживаемый режим: строка с нулевыми ставками
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str("osno")}); err != nil {
		t.Fatal(err)
	}
	var tp models.TaxProfile
	if err := db.Where("client_id = ?", c.ID).First(&tp).Error; err != nil {
		t.Fatal(err)
	}
	if tp.Regime != "osno" || tp.RateBps != 0 || tp.MinTaxBps != 0 {
		t.Errorf("osno: %+v", tp)
	}
	// переход на поддерживаемый: ставки по умолчанию
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str("usn_income_expense")}); err != nil {
		t.Fatal(err)
	}
	db.Where("client_id = ?", c.ID).First(&tp)
	if tp.Regime != "usn_income_expense" || tp.RateBps != models.DefaultTaxRateBps || tp.MinTaxBps != models.DefaultMinTaxBps {
		t.Errorf("usn: %+v", tp)
	}
	// заданные ставки поддерживаемого режима повторный set не трогает
	db.Model(&models.TaxProfile{}).Where("client_id = ?", c.ID).Updates(map[string]any{"rate_bps": 1500, "min_tax_bps": 100})
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str("usn_income_expense")}); err != nil {
		t.Fatal(err)
	}
	db.Where("client_id = ?", c.ID).First(&tp)
	if tp.RateBps != 1500 {
		t.Errorf("ставка затёрта: %+v", tp)
	}
	// уход на неподдерживаемый обнуляет ставки, строка одна
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str("patent")}); err != nil {
		t.Fatal(err)
	}
	db.Where("client_id = ?", c.ID).First(&tp)
	if tp.Regime != "patent" || tp.RateBps != 0 {
		t.Errorf("patent: %+v", tp)
	}
	var n int64
	db.Model(&models.TaxProfile{}).Where("client_id = ?", c.ID).Count(&n)
	if n != 1 {
		t.Errorf("налоговых профилей %d, ждали 1", n)
	}
	// режим без остальных полей не создаёт строку профиля клиента
	db.Model(&models.ClientProfile{}).Where("client_id = ?", c.ID).Count(&n)
	if n != 0 {
		t.Errorf("строка профиля клиента создана без нужды: %d", n)
	}
	// get соединяет режим и поля
	p, _ := clientprofile.Get(db, c.ID)
	if p.TaxRegime != "patent" || p.HasRow {
		t.Errorf("get: %+v", p)
	}
}

func TestSetErrors(t *testing.T) {
	db := testutil.NewDB(t)
	if _, err := clientprofile.Set(db, uuid.New(), clientprofile.Change{BusinessKind: str("retail")}); !errors.Is(err, clientprofile.ErrClientNotFound) {
		t.Errorf("неизвестный клиент: %v", err)
	}
	c := testutil.CreateClient(t, db, "Клиент 1", "тест")
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{BusinessKind: str("shop")}); err == nil {
		t.Error("неверный вид бизнеса принят")
	}
	var n int64
	db.Model(&models.ClientProfile{}).Where("client_id = ?", c.ID).Count(&n)
	if n != 0 {
		t.Errorf("после отказа в базе строка: %d", n)
	}
}

func TestSetIsAtomic(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "тест")
	// неверный режим отвергается до записи: вид бизнеса тоже не записан
	_, err := clientprofile.Set(db, c.ID, clientprofile.Change{BusinessKind: str("retail"), TaxRegime: str("bogus")})
	if err == nil {
		t.Fatal("ждали отказ")
	}
	var n int64
	db.Model(&models.ClientProfile{}).Where("client_id = ?", c.ID).Count(&n)
	if n != 0 {
		t.Errorf("частичная запись: %d", n)
	}
}

func TestStoresEnabledByKind(t *testing.T) {
	db := testutil.NewDB(t)
	cases := map[string]bool{"retail": true, "mixed": true, "services": false, "marketplace": false}
	for kind, want := range cases {
		c := testutil.CreateClient(t, db, "Клиент "+kind, "тест")
		if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{BusinessKind: str(kind)}); err != nil {
			t.Fatal(err)
		}
		if got, err := clientprofile.StoresEnabled(db, c.ID); err != nil || got != want {
			t.Errorf("%s: StoresEnabled = %v, %v; want %v", kind, got, err, want)
		}
	}
}

func TestSeedDoesNotOverwrite(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "тест")
	f := false
	added, err := clientprofile.Seed(db, c.ID, "retail", &f, "cash")
	if err != nil || !added {
		t.Fatalf("первый Seed: %v, %v", added, err)
	}
	// владелец потом задал другой вид; повторный Seed его не затирает
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{BusinessKind: str("services")}); err != nil {
		t.Fatal(err)
	}
	added, err = clientprofile.Seed(db, c.ID, "retail", &f, "cash")
	if err != nil || added {
		t.Fatalf("второй Seed: %v, %v", added, err)
	}
	p, _ := clientprofile.Get(db, c.ID)
	if p.BusinessKind != "services" {
		t.Errorf("Seed затёр профиль: %+v", p)
	}
	if _, err := clientprofile.Seed(db, c.ID, "shop", nil, "cash"); err == nil {
		t.Error("Seed принял неверный вид бизнеса")
	}
}

// quietLog считает строки журнала gorm: «record not found» для штатного «строки нет» это шум, который скрывает настоящие ошибки.
func quietLog(db *gorm.DB) (*gorm.DB, *bytes.Buffer) {
	var buf bytes.Buffer
	l := logger.New(log.New(&buf, "", 0), logger.Config{LogLevel: logger.Error, IgnoreRecordNotFoundError: false})
	return db.Session(&gorm.Session{Logger: l}), &buf
}

// Нет ни профиля клиента, ни налогового профиля: те же значения, что и раньше, и ни одной строки в журнале базы.
func TestMissingRowsGiveTheSameResultWithoutLogNoise(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	qdb, buf := quietLog(db)

	p, err := clientprofile.Get(qdb, c.ID)
	if err != nil || p != (clientprofile.Profile{}) {
		t.Fatalf("Get без строк: %+v %v", p, err)
	}
	if on, err := clientprofile.StoresEnabled(qdb, c.ID); err != nil || !on {
		t.Fatalf("StoresEnabled без строки: %v %v", on, err)
	}
	// Set без строк создаёт обе (налоговую через setRegime)
	if _, err := clientprofile.Set(qdb, c.ID, clientprofile.Change{TaxRegime: str("usn_income_expense")}); err != nil {
		t.Fatal(err)
	}
	p, err = clientprofile.Get(qdb, c.ID)
	if err != nil || p.TaxRegime != "usn_income_expense" {
		t.Fatalf("после Set: %+v %v", p, err)
	}
	if buf.Len() != 0 {
		t.Errorf("в журнале базы шум:\n%s", buf.String())
	}
}

func TestSetStaffMarkKeepsOtherFieldsAndResets(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "тест")
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{BusinessKind: str("retail"), VAT: &clientprofile.VATChange{Payer: true}}); err != nil {
		t.Fatal(err)
	}
	p, err := clientprofile.Set(db, c.ID, clientprofile.Change{Staff: &clientprofile.StaffChange{Has: true}})
	if err != nil || p.HasStaff == nil || !*p.HasStaff || p.BusinessKind != "retail" || p.VATPayer == nil || !*p.VATPayer {
		t.Fatalf("отметка «есть»: %+v %v", p, err)
	}
	p, err = clientprofile.Set(db, c.ID, clientprofile.Change{Staff: &clientprofile.StaffChange{}})
	if err != nil || p.HasStaff == nil || *p.HasStaff {
		t.Fatalf("отметка «нет» это false, а не nil: %+v %v", p, err)
	}
	p, err = clientprofile.Set(db, c.ID, clientprofile.Change{Staff: &clientprofile.StaffChange{Unknown: true}})
	if err != nil || p.HasStaff != nil || p.BusinessKind != "retail" {
		t.Fatalf("сброс: %+v %v", p, err)
	}
	// только отметка у клиента без строки профиля создаёт строку
	d := testutil.CreateClient(t, db, "Клиент 2", "тест")
	p, err = clientprofile.Set(db, d.ID, clientprofile.Change{Staff: &clientprofile.StaffChange{Has: true}})
	if err != nil || !p.HasRow || p.HasStaff == nil || !*p.HasStaff {
		t.Fatalf("только отметка: %+v %v", p, err)
	}
}
