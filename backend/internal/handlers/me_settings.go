package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"io"
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/consent"
	"assistant-backend/internal/debts"
	"assistant-backend/internal/models"
)

// maxSettingsBody — тело записи настроек и согласия: несколько полей.
const maxSettingsBody = 2 << 10

// SettingsHandler — настройки клиента, общие для всех его устройств (срок оплаты по умолчанию) и согласие на облако. Клиент только из токена.
type SettingsHandler struct {
	DB                  *gorm.DB
	Consent             cloudConsents
	RequireSubscription gin.HandlerFunc
}

type cloudConsents interface {
	Cloud(context.Context, uuid.UUID) (consent.State, error)
	SetCloud(context.Context, uuid.UUID, bool, string) error
}

// ClientSettings — настройки клиента в ответах.
type ClientSettings struct {
	PaymentTermSuppliersDays int `json:"payment_term_suppliers_days"`
	PaymentTermCustomersDays int `json:"payment_term_customers_days"`
}

func settingsOf(c models.Client) ClientSettings {
	return ClientSettings{PaymentTermSuppliersDays: c.PaymentTermSuppliersDays, PaymentTermCustomersDays: c.PaymentTermCustomersDays}
}

type settingsPatch struct {
	Suppliers *int `json:"payment_term_suppliers_days"`
	Customers *int `json:"payment_term_customers_days"`
}

// strictBody разбирает тело строго: один объект, только известные поля, не больше limit байт, после объекта ничего (даже лишней
// закрывающей скобки: её `dec.More()` не замечает, поэтому конец проверяется чтением следующего токена). Любая неисправность это
// 400 invalid_request без подробностей. Общий для всех маршрутов с телом.
func strictBody(c *gin.Context, limit int64, dst any) error {
	dec := json.NewDecoder(http.MaxBytesReader(c.Writer, c.Request.Body, limit))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return badRequest("invalid_request")
	}
	if _, err := dec.Token(); !errors.Is(err, io.EOF) {
		return badRequest("invalid_request")
	}
	return nil
}

// Patch — PATCH /v1/me/settings, тело с одним или обоими полями срока оплаты (0…365 дней). Неизвестные поля, пустое тело и значения вне границ
// 400; ответ все настройки клиента. Импорт данных настройки не затрагивает.
func (h *SettingsHandler) Patch(c *gin.Context) {
	var in settingsPatch
	bodyErr := strictBody(c, maxSettingsBody, &in)
	serve(c, "me_settings", func(ctx context.Context, id uuid.UUID) (ClientSettings, error) {
		if bodyErr != nil || (in.Suppliers == nil && in.Customers == nil) {
			return ClientSettings{}, badRequest("invalid_request")
		}
		upd := map[string]any{}
		for col, v := range map[string]*int{"payment_term_suppliers_days": in.Suppliers, "payment_term_customers_days": in.Customers} {
			if v == nil {
				continue
			}
			if *v < models.MinPaymentTermDays || *v > models.MaxPaymentTermDays {
				return ClientSettings{}, badRequest("invalid_term")
			}
			upd[col] = *v
		}
		// новый срок клиента сразу меняет возраст и просрочку долгов: пересчёт в той же транзакции
		if err := h.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
			if err := tx.Model(&models.Client{}).Where("id = ?", id).Updates(upd).Error; err != nil {
				return err
			}
			return debts.Recompute(tx, id)
		}); err != nil {
			return ClientSettings{}, err
		}
		var cl models.Client
		if err := h.DB.WithContext(ctx).First(&cl, "id = ?", id).Error; err != nil {
			return ClientSettings{}, err
		}
		return settingsOf(cl), nil
	})
}

// Consents — GET /v1/me/consents: состояние согласия на облако и версия действующего текста.
func (h *SettingsHandler) Consents(c *gin.Context) {
	serve(c, "me_consents", func(ctx context.Context, id uuid.UUID) (map[string]consent.State, error) {
		st, err := h.Consent.Cloud(ctx, id)
		return map[string]consent.State{models.ConsentCloudLLM: st}, err
	})
}

type consentBody struct {
	Given       *bool  `json:"given"`
	TextVersion string `json:"text_version"`
}

// SetCloudConsent — PUT /v1/me/consents/cloud_llm, тело {"given":bool,"text_version":"…"}; при даче версия обязана совпасть с действующей
// (иначе 409 version_mismatch). Выдача требует активную подписку, отзыв доступен по токену.
func (h *SettingsHandler) SetCloudConsent(c *gin.Context) {
	var in consentBody
	bodyErr := strictBody(c, maxSettingsBody, &in)
	if bodyErr == nil && in.Given != nil && *in.Given {
		h.RequireSubscription(c)
		if c.IsAborted() {
			return
		}
	}
	serve(c, "me_consent_put", func(ctx context.Context, id uuid.UUID) (consent.State, error) {
		if bodyErr != nil || in.Given == nil {
			return consent.State{}, badRequest("invalid_request")
		}
		if err := h.Consent.SetCloud(ctx, id, *in.Given, in.TextVersion); err != nil {
			if errors.Is(err, consent.ErrVersionMismatch) {
				return consent.State{}, &requestError{status: http.StatusConflict, code: "version_mismatch"}
			}
			return consent.State{}, err
		}
		return h.Consent.Cloud(ctx, id)
	})
}
