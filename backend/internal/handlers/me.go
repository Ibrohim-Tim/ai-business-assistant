package handlers

import (
	"errors"
	"log"
	"net/http"
	"time"

	"github.com/gin-gonic/gin"
	"gorm.io/gorm"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/config"
	"assistant-backend/internal/middleware"
	"assistant-backend/internal/models"
	"assistant-backend/internal/subscription"
)

type MeHandler struct {
	DB *gorm.DB
	// Payment — реквизиты оплаты из настроек сервера; отдаются только заданные поля.
	Payment config.PaymentConfig
	// Now — источник времени для статуса подписки; пусто — time.Now.
	Now func() time.Time
}

type meResponse struct {
	Name         string         `json:"name"`
	Industry     string         `json:"industry"`
	Subscription meSubscription `json:"subscription"`
	Payment      mePayment      `json:"payment"`
	Settings     ClientSettings `json:"settings"`
	// TaxProfile — налоговый профиль клиента; null, если его нет или режим не поддерживается расчётом (тогда приложение не показывает блок
	// «Налоги»: правило видимости одно, решает сервер).
	TaxProfile *meTaxProfile `json:"tax_profile"`
	// ClientProfile — профиль клиента на нашей стороне (вид бизнеса, налоговый режим, плательщик НДС, метод учёта); null, если профиль не
	// задан. Пользователь его не меняет.
	ClientProfile *meClientProfile `json:"client_profile"`
}

// meClientProfile — профиль клиента: пустая строка означает «не задано», vat_payer null — «неизвестно».
type meClientProfile struct {
	BusinessKind     string `json:"business_kind"`
	TaxRegime        string `json:"tax_regime"`
	VATPayer         *bool  `json:"vat_payer"`
	AccountingMethod string `json:"accounting_method"`
}

type meTaxProfile struct {
	Regime    string `json:"regime"`
	RateBps   int    `json:"rate_bps"`
	MinTaxBps int    `json:"min_tax_bps"`
}

// meSubscription — статус подписки и дата «оплачено до» (YYYY-MM-DD, null, если подписка не оформлялась).
type meSubscription struct {
	Status    subscription.Status `json:"status"`
	PaidUntil *string             `json:"paid_until"`
}

// mePayment — реквизиты оплаты; незаданное поле в ответ не попадает (объект бывает пустым).
type mePayment struct {
	SBPPhone       string `json:"sbp_phone,omitempty"`
	AmountRub      int    `json:"amount_rub,omitempty"`
	SupportContact string `json:"support_contact,omitempty"`
}

// Me — GET /v1/me. Возвращает имя и сферу деятельности клиента текущего токена, статус его подписки
// (active, expired, none) с датой «оплачено до» и реквизиты оплаты из настроек. Подпиской не закрыт: по нему
// приложение узнаёт, что показывать вместо отчётов. client_id берётся только из контекста, заданного middleware.
func (h *MeHandler) Me(c *gin.Context) {
	clientID, ok := middleware.ClientIDFrom(c)
	if !ok {
		log.Printf("me: client id отсутствует в контексте")
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	var client models.Client
	if err := h.DB.First(&client, "id = ?", clientID).Error; err != nil {
		// Валидный токен без клиента невозможен (FK CASCADE) — это 500, не 404.
		if errors.Is(err, gorm.ErrRecordNotFound) {
			log.Printf("me: клиент %s не найден при валидном токене", clientID)
		} else {
			log.Printf("me: load client: %v", err)
		}
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}

	now := time.Now
	if h.Now != nil {
		now = h.Now
	}
	info := subscription.InfoOf(client.PaidUntil, now())
	var paidUntil *string
	if info.PaidUntil != nil {
		s := info.PaidUntil.String()
		paidUntil = &s
	}
	// Налоговые условия на дату данных клиента (ту же, что «сегодня» отчётов): профиль с историей «с даты», режим без расчёта скрывает блок.
	date, err := clientprofile.EffectiveDate(h.DB, clientID, now())
	if err != nil {
		log.Printf("me: load data date: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}
	var taxProfile *meTaxProfile
	tl, hasTax, err := clientprofile.TaxTimeline(h.DB, clientID)
	if err != nil {
		log.Printf("me: load tax profile: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}
	if hasTax {
		if cur := tl.At(date); clientprofile.SupportedTaxRegime(cur.Regime) {
			taxProfile = &meTaxProfile{Regime: cur.Regime, RateBps: int(cur.RateBps), MinTaxBps: int(cur.MinTaxBps)}
		}
	}
	var clientProf *meClientProfile
	cp, err := clientprofile.GetAt(h.DB, clientID, date)
	if err != nil {
		log.Printf("me: load client profile: %v", err)
		c.JSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})
		return
	}
	if cp.HasRow || cp.TaxRegime != "" {
		clientProf = &meClientProfile{BusinessKind: cp.BusinessKind, TaxRegime: cp.TaxRegime, VATPayer: cp.VATPayer, AccountingMethod: cp.AccountingMethod}
	}
	c.JSON(http.StatusOK, meResponse{
		TaxProfile:    taxProfile,
		ClientProfile: clientProf,
		Name:          client.Name,
		Industry:      client.Industry,
		Subscription:  meSubscription{Status: info.Status, PaidUntil: paidUntil},
		Settings:      settingsOf(client),
		Payment: mePayment{
			SBPPhone:       h.Payment.SBPPhone,
			AmountRub:      h.Payment.AmountRub,
			SupportContact: h.Payment.SupportContact,
		},
	})
}
