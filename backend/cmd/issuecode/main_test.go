package main

import (
	"regexp"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/models"
	"assistant-backend/internal/security"
	"assistant-backend/internal/testutil"
)

var printedCode = regexp.MustCompile(`^[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}(-[23456789ABCDEFGHJKLMNPQRSTUVWXYZ]{4}){2}$`)

func TestIssueActivationCode(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "ООО «Тёплый Дом»", "")
	now := time.Date(2026, 11, 3, 10, 0, 0, 0, time.UTC)

	plain, expiresAt, err := issueActivationCode(db, c.ID, "директор", testutil.Pepper, now)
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

	first, _, err := issueActivationCode(db, c.ID, "директор", testutil.Pepper, now)
	if err != nil {
		t.Fatal(err)
	}
	second, _, err := issueActivationCode(db, c.ID, "бухгалтер", testutil.Pepper, now)
	if err != nil {
		t.Fatal(err)
	}
	if first == second {
		t.Fatal("два кода совпали")
	}
	if _, _, err := issueActivationCode(db, other.ID, "директор", testutil.Pepper, now); err != nil {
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

func TestFindOrCreateClient(t *testing.T) {
	db := testutil.NewDB(t)
	a, err := findOrCreateClient(db, "Новый клиент", "торговля")
	if err != nil {
		t.Fatal(err)
	}
	b, err := findOrCreateClient(db, "Новый клиент", "другая сфера")
	if err != nil {
		t.Fatal(err)
	}
	if a.ID != b.ID || b.Industry != "торговля" {
		t.Errorf("повторный вызов создал другого клиента или изменил сферу: %+v, %+v", a, b)
	}
}
