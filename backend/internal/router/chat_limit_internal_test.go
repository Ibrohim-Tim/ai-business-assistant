package router

import (
	"testing"
	"time"
)

// Лимит чата — 60 запросов в час на клиента (решение владельца 2026-11-29), лимит /ask и daily-insight прежний, 30.
func TestChatRateLimitSettings(t *testing.T) {
	if chatRateLimitMax != 60 || assistantRateLimitMax != 30 || assistantRateLimitWindow != time.Hour {
		t.Errorf("лимиты: чат %d, ассистент %d за %v; ждали 60, 30 за час", chatRateLimitMax, assistantRateLimitMax, assistantRateLimitWindow)
	}
}
