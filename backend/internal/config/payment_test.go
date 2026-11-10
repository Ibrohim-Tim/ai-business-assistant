package config

import (
	"fmt"
	"strings"
	"testing"
)

// Реквизиты оплаты читаются из PAYMENT_SBP_PHONE, PAYMENT_AMOUNT_RUB, PAYMENT_SUPPORT_CONTACT; незаданное — пусто.
func TestPaymentFromEnvironment(t *testing.T) {
	setEnv(t, nil)
	t.Setenv("PAYMENT_SBP_PHONE", "  +7 900 000-00-00 ")
	t.Setenv("PAYMENT_AMOUNT_RUB", " 15000 ")
	t.Setenv("PAYMENT_SUPPORT_CONTACT", "@support_example")
	cfg, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	want := PaymentConfig{SBPPhone: "+7 900 000-00-00", AmountRub: 15000, SupportContact: "@support_example"}
	if cfg.Payment != want {
		t.Errorf("Payment = %+v, ожидалось %+v", cfg.Payment, want)
	}
}

func TestPaymentUnsetIsEmpty(t *testing.T) {
	setEnv(t, nil)
	t.Setenv("PAYMENT_SBP_PHONE", "")
	t.Setenv("PAYMENT_AMOUNT_RUB", "")
	t.Setenv("PAYMENT_SUPPORT_CONTACT", "")
	cfg, err := Load()
	if err != nil {
		t.Fatal(err)
	}
	if cfg.Payment != (PaymentConfig{}) {
		t.Errorf("Payment = %+v, ожидалось пусто", cfg.Payment)
	}
}

func TestPaymentAmountMustBePositiveInteger(t *testing.T) {
	for _, bad := range []string{"0", "-100", "15000.50", "много", "1e4"} {
		setEnv(t, nil)
		t.Setenv("PAYMENT_AMOUNT_RUB", bad)
		_, err := Load()
		if err == nil {
			t.Errorf("PAYMENT_AMOUNT_RUB=%q: ожидалась ошибка", bad)
			continue
		}
		if strings.Contains(err.Error(), bad) {
			t.Errorf("текст ошибки содержит значение %q: %v", bad, err)
		}
	}
}

// Реквизиты не печатаются ни через %v, ни через %+v, ни через %#v.
func TestPaymentConfigDoesNotPrintValues(t *testing.T) {
	p := PaymentConfig{SBPPhone: "+7 999 111-22-33", AmountRub: 424242, SupportContact: "@secret_support"}
	for _, out := range []string{fmt.Sprint(p), fmt.Sprintf("%+v", p), fmt.Sprintf("%#v", p), fmt.Sprint(&p)} {
		for _, secret := range []string{"999", "424242", "secret_support"} {
			if strings.Contains(out, secret) {
				t.Errorf("печать %q содержит реквизит %q", out, secret)
			}
		}
	}
}
