package ratelimit

import (
	"sync"
	"time"
)

// sweepThreshold — при скольки ключах Allow заодно выбрасывает устаревшие записи.
// Без этого карта росла бы от клиентов, один раз обратившихся и не вернувшихся.
const sweepThreshold = 10_000

// WindowLimiter — скользящее окно: не больше max запросов за window на ключ.
// В отличие от счётчика по фиксированным часам, не пропускает двойную квоту на
// стыке часов. Хранит метки времени в памяти процесса, поэтому рассчитан на один
// экземпляр сервера: при нескольких экземплярах квота у каждого была бы своя.
//
// Запрос, получивший отказ, в квоту не записывается: его повтор не отодвигает
// момент, когда квота освободится.
type WindowLimiter struct {
	mu     sync.Mutex
	max    int
	window time.Duration
	now    func() time.Time // подменяется в тестах
	hits   map[string][]time.Time
}

// NewWindowLimiter создаёт лимитер; max и window должны быть положительными.
func NewWindowLimiter(max int, window time.Duration) *WindowLimiter {
	if max <= 0 || window <= 0 {
		panic("ratelimit: max и window должны быть положительными")
	}
	return &WindowLimiter{max: max, window: window, now: time.Now, hits: make(map[string][]time.Time)}
}

// Allow записывает запрос и разрешает его, если за последнее окно было меньше max
// запросов. При отказе возвращает, через сколько освободится ближайшее место.
func (l *WindowLimiter) Allow(key string) (allowed bool, retryAfter time.Duration) {
	l.mu.Lock()
	defer l.mu.Unlock()

	now := l.now()
	times := freshTimes(l.hits[key], now.Add(-l.window))
	if len(times) >= l.max {
		l.hits[key] = times
		return false, times[0].Add(l.window).Sub(now)
	}
	l.hits[key] = append(times, now)

	if len(l.hits) > sweepThreshold {
		l.sweep(now)
	}
	return true, 0
}

// sweep выбрасывает ключи без запросов в пределах окна. Вызывается под блокировкой.
func (l *WindowLimiter) sweep(now time.Time) {
	cutoff := now.Add(-l.window)
	for key, times := range l.hits {
		if fresh := freshTimes(times, cutoff); len(fresh) == 0 {
			delete(l.hits, key)
		} else {
			l.hits[key] = fresh
		}
	}
}
