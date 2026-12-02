package chatllm

import (
	"sync"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/subscription"
)

// Лимиты обращений к модели. Хранятся в памяти процесса (сервер рассчитан на один экземпляр); сутки считаются по Москве.

func moscowDay(t time.Time) string { return subscription.Today(t).Time().Format("2006-01-02") }

// Limits — вопросов с моделью на клиента в сутки.
type Limits struct {
	mu     sync.Mutex
	max    int
	day    string
	counts map[uuid.UUID]int
}

// NewLimits создаёт счётчик: max вопросов в сутки на клиента; 0 — модель клиентам не доступна.
func NewLimits(max int) *Limits { return &Limits{max: max, counts: map[uuid.UUID]int{}} }

// Allow записывает ещё один вопрос клиента и сообщает, укладывается ли он в суточный лимит. Отклонённый вопрос не считается.
func (l *Limits) Allow(id uuid.UUID, now time.Time) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if d := moscowDay(now); d != l.day {
		l.day, l.counts = d, map[uuid.UUID]int{}
	}
	if l.counts[id] >= l.max {
		return false
	}
	l.counts[id]++
	return true
}

// Budget — общий суточный потолок токенов на процесс.
type Budget struct {
	mu    sync.Mutex
	limit int64
	day   string
	used  int64
}

// NewBudget создаёт потолок: limit токенов в сутки; 0 — обращений к модели нет.
func NewBudget(limit int64) *Budget { return &Budget{limit: limit} }

func (b *Budget) roll(now time.Time) {
	if d := moscowDay(now); d != b.day {
		b.day, b.used = d, 0
	}
}

// Left — остаток токенов на сегодня.
func (b *Budget) Left(now time.Time) int64 {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.roll(now)
	return max(b.limit-b.used, 0)
}

// Spend записывает израсходованные токены.
func (b *Budget) Spend(now time.Time, tokens int) {
	b.mu.Lock()
	defer b.mu.Unlock()
	b.roll(now)
	b.used += int64(max(tokens, 0))
}
