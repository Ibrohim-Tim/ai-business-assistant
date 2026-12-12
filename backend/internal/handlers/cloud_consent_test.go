package handlers

import (
	"context"
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"time"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/consent"
	"assistant-backend/internal/insights"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

type overdueReports struct{ *chatFake }

func (r overdueReports) Receivables(ctx context.Context, id uuid.UUID) (reports.ReceivablesReport, error) {
	_, err := r.chatFake.Receivables(ctx, id)
	days := 62
	return reports.ReceivablesReport{
		AsOf: chatDate(2026, time.September, 29), TotalKopecks: 64_000_000,
		Items: []reports.ReceivableItem{{
			Counterparty:  "Синтетический дебитор",
			DueDate:       chatDate(2026, time.July, 29),
			AmountKopecks: 64_000_000,
			DaysOverdue:   &days,
		}},
	}, err
}

func TestAssistantConsentBeforeCachedPhrasing(t *testing.T) {
	for _, endpoint := range []string{insightPath, askPath} {
		t.Run(endpoint, func(t *testing.T) {
			var allowed, failAtProvider bool
			var checks int
			model := &fakeModel{out: "{counterparty} давно не платит: {days}, {amount}."}
			narrator := insights.NewConsentNarrator(model, func(_ context.Context, id uuid.UUID) (bool, error) {
				checks++
				if failAtProvider && checks == 2 {
					return true, errors.New("сбой чтения")
				}
				return allowed && id == chatClientA, nil
			})
			r := assistantEngine(&AssistantHandler{Reports: overdueReports{newChatFake()}, Narrator: narrator})
			reply := func(id uuid.UUID) (source, text string) {
				t.Helper()
				if endpoint == insightPath {
					got := decodeInsight(t, getInsight(r, id))
					return got.Source, got.Main
				}
				got := decodeAsk(t, postAsk(r, id, `{"report":"receivables"}`))
				return got.Source, got.Findings[0].Text
			}
			expect := func(id uuid.UUID, source, textPart string, count int) {
				t.Helper()
				got, text := reply(id)
				if got != source || !strings.Contains(text, textPart) || model.callCount() != count {
					t.Fatalf("источник %q, текст %q, вызовов %d; ожидались %q, %q, %d", got, text, model.callCount(), source, textPart, count)
				}
			}
			expect(chatClientA, "template", "просрочено", 0)
			allowed, failAtProvider, checks = true, true, 0
			expect(chatClientA, "template", "просрочено", 0)
			failAtProvider = false
			expect(chatClientA, "llm", "давно не платит", 1)
			expect(chatClientA, "llm", "давно не платит", 1)
			expect(chatClientB, "template", "просрочено", 1)
			allowed = false
			expect(chatClientA, "template", "просрочено", 1)
		})
	}
}

type consentMemory struct {
	given  bool
	writes int
}

func (m *consentMemory) Cloud(context.Context, uuid.UUID) (consent.State, error) {
	return consent.State{Given: m.given}, nil
}

func (m *consentMemory) SetCloud(_ context.Context, _ uuid.UUID, given bool, _ string) error {
	m.given = given
	m.writes++
	return nil
}

func TestCloudConsentHandlerSubscriptionAppliesOnlyToGrant(t *testing.T) {
	gin.SetMode(gin.TestMode)
	cloud := &consentMemory{given: true}
	var subscriptionChecks int
	h := &SettingsHandler{Consent: cloud, RequireSubscription: func(c *gin.Context) {
		subscriptionChecks++
		c.AbortWithStatusJSON(http.StatusForbidden, gin.H{"error": "subscription_inactive"})
	}}
	r := gin.New()
	r.Use(func(c *gin.Context) { c.Set(clientIDContextKey, chatClientA) })
	r.GET("/consents", h.Consents)
	r.PUT("/consents/cloud_llm", h.SetCloudConsent)
	call := func(method, path, body string, status int) string {
		t.Helper()
		w := httptest.NewRecorder()
		r.ServeHTTP(w, httptest.NewRequest(method, path, strings.NewReader(body)))
		if w.Code != status {
			t.Fatalf("%s %s: статус %d, ожидался %d: %s", method, path, w.Code, status, w.Body.String())
		}
		return w.Body.String()
	}
	got := call(http.MethodGet, "/consents", "", http.StatusOK)
	if !strings.Contains(got, models.ConsentCloudLLM) || !strings.Contains(got, `"given":true`) {
		t.Fatalf("состояние согласия: %s", got)
	}
	call(http.MethodPut, "/consents/cloud_llm", `{"given":true}`, http.StatusForbidden)
	call(http.MethodPut, "/consents/cloud_llm", `{"given":false}`, http.StatusOK)
	if cloud.given || cloud.writes != 1 || subscriptionChecks != 1 {
		t.Fatalf("согласие %t, записей %d, проверок подписки %d", cloud.given, cloud.writes, subscriptionChecks)
	}
}
