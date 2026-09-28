package ratelimit

import (
	"testing"
	"time"
)

// newTestLimiter строит FailureLimiter без фоновой горутины очистки —
// в юнит-тестах чистим детерминированно через cleanup() напрямую.
func newTestLimiter(max int, window, blockFor time.Duration) *FailureLimiter {
	return &FailureLimiter{
		attempts: make(map[string][]time.Time),
		blocked:  make(map[string]time.Time),
		max:      max,
		window:   window,
		blockFor: blockFor,
	}
}

func TestRecordFailureBlocksAfterMax(t *testing.T) {
	l := newTestLimiter(3, time.Minute, time.Minute)
	ip := "1.2.3.4"

	for i := 0; i < 3; i++ {
		l.RecordFailure(ip)
	}

	if !l.IsBlocked(ip) {
		t.Fatal("ожидался блок IP после достижения max неудач")
	}
}

func TestOldFailuresNotCounted(t *testing.T) {
	l := newTestLimiter(3, 10*time.Millisecond, time.Minute)
	ip := "1.2.3.4"

	l.RecordFailure(ip)
	l.RecordFailure(ip)
	time.Sleep(20 * time.Millisecond) // обе записи старше window
	l.RecordFailure(ip)               // только эта попытка должна засчитаться

	if l.IsBlocked(ip) {
		t.Fatal("IP не должен быть заблокирован — устаревшие попытки не считаются")
	}

	l.mu.Lock()
	got := len(l.attempts[ip])
	l.mu.Unlock()

	if got != 1 {
		t.Fatalf("ожидалась 1 свежая попытка, получено %d", got)
	}
}

func TestCleanupTrimsStaleWithoutDuplicates(t *testing.T) {
	l := newTestLimiter(10, 50*time.Millisecond, time.Minute)
	ip := "5.6.7.8"
	now := time.Now()

	l.mu.Lock()
	l.attempts[ip] = []time.Time{
		now.Add(-100 * time.Millisecond), // устарела
		now.Add(-90 * time.Millisecond),  // устарела
		now,                              // свежая
	}
	l.mu.Unlock()

	l.cleanup()

	l.mu.Lock()
	got := append([]time.Time(nil), l.attempts[ip]...)
	l.mu.Unlock()

	if len(got) != 1 {
		t.Fatalf("ожидалась 1 запись после cleanup без дублей, получено %d: %v", len(got), got)
	}
	if !got[0].Equal(now) {
		t.Fatalf("ожидалась оставшаяся метка %v, получено %v", now, got[0])
	}
}
