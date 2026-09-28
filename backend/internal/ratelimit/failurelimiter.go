package ratelimit

import (
	"sync"
	"time"
)

// FailureLimiter — простой in-memory счётчик неудачных попыток по ключу
// (обычно IP). После max неудач за window блокирует ключ на blockFor.
// Фоновая горутина периодически чистит устаревшие записи, иначе карты
// растут неограниченно от ключей, зашедших один раз и не вернувшихся.
type FailureLimiter struct {
	mu       sync.Mutex
	attempts map[string][]time.Time
	blocked  map[string]time.Time
	max      int
	window   time.Duration
	blockFor time.Duration
}

func NewFailureLimiter(max int, window, blockFor time.Duration) *FailureLimiter {
	l := &FailureLimiter{
		attempts: make(map[string][]time.Time),
		blocked:  make(map[string]time.Time),
		max:      max,
		window:   window,
		blockFor: blockFor,
	}
	go l.cleanupLoop()
	return l
}

func (l *FailureLimiter) cleanupLoop() {
	ticker := time.NewTicker(l.window)
	defer ticker.Stop()
	for range ticker.C {
		l.cleanup()
	}
}

func (l *FailureLimiter) cleanup() {
	l.mu.Lock()
	defer l.mu.Unlock()

	now := time.Now()
	cutoff := now.Add(-l.window)

	for ip, times := range l.attempts {
		fresh := freshTimes(times, cutoff)
		if len(fresh) == 0 {
			delete(l.attempts, ip)
		} else {
			l.attempts[ip] = fresh
		}
	}
	for ip, until := range l.blocked {
		if now.After(until) {
			delete(l.blocked, ip)
		}
	}
}

func (l *FailureLimiter) IsBlocked(key string) bool {
	l.mu.Lock()
	defer l.mu.Unlock()

	until, ok := l.blocked[key]
	if !ok {
		return false
	}
	if time.Now().Before(until) {
		return true
	}
	delete(l.blocked, key)
	delete(l.attempts, key)
	return false
}

func (l *FailureLimiter) RecordFailure(key string) {
	l.mu.Lock()
	defer l.mu.Unlock()

	now := time.Now()
	cutoff := now.Add(-l.window)
	times := append(freshTimes(l.attempts[key], cutoff), now)

	if len(times) >= l.max {
		l.blocked[key] = now.Add(l.blockFor)
		delete(l.attempts, key)
		return
	}
	l.attempts[key] = times
}

func freshTimes(times []time.Time, cutoff time.Time) []time.Time {
	fresh := times[:0]
	for _, t := range times {
		if t.After(cutoff) {
			fresh = append(fresh, t)
		}
	}
	return fresh
}
