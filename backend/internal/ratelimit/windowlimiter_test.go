package ratelimit

import (
	"fmt"
	"testing"
	"time"
)

// fakeClock — подставные часы теста.
type fakeClock struct{ t time.Time }

func (c *fakeClock) now() time.Time          { return c.t }
func (c *fakeClock) advance(d time.Duration) { c.t = c.t.Add(d) }

func newWindowTestLimiter(max int, window time.Duration) (*WindowLimiter, *fakeClock) {
	clock := &fakeClock{t: time.Date(2026, time.October, 10, 12, 0, 0, 0, time.UTC)}
	l := NewWindowLimiter(max, window)
	l.now = clock.now
	return l, clock
}

func TestWindowLimiterAllowsUpToMax(t *testing.T) {
	l, _ := newWindowTestLimiter(3, time.Hour)
	for i := 1; i <= 3; i++ {
		if ok, _ := l.Allow("a"); !ok {
			t.Fatalf("запрос %d из 3 отклонён", i)
		}
	}
	ok, retry := l.Allow("a")
	if ok || retry != time.Hour {
		t.Errorf("четвёртый запрос: allowed=%v retry=%v, ожидался отказ и час до освобождения", ok, retry)
	}
}

// Окно скользящее, а не по часам: место освобождается ровно через window после
// самого раннего запроса.
func TestWindowLimiterSlides(t *testing.T) {
	l, clock := newWindowTestLimiter(2, time.Hour)
	l.Allow("a")                    // 12:00
	clock.advance(20 * time.Minute) //
	l.Allow("a")                    // 12:20
	clock.advance(10 * time.Minute)

	ok, retry := l.Allow("a") // 12:30: окно занято, ближайшее место в 13:00
	if ok || retry != 30*time.Minute {
		t.Fatalf("в 12:30: allowed=%v retry=%v, ожидался отказ и 30 минут", ok, retry)
	}
	clock.advance(30*time.Minute - time.Nanosecond)
	if ok, _ := l.Allow("a"); ok {
		t.Error("за наносекунду до освобождения запрос разрешён")
	}
	clock.advance(time.Nanosecond)
	if ok, _ := l.Allow("a"); !ok {
		t.Error("ровно через окно после самого раннего запроса место должно освободиться")
	}
	// Освободилось одно место, а не два: второй запрос в квоте 12:20 ещё держится.
	if ok, _ := l.Allow("a"); ok {
		t.Error("освободилось больше мест, чем ушло из окна")
	}
}

// Отказ в квоту не идёт: сколько бы раз клиент ни стучался, место освободится в
// то же время, а не позже.
func TestWindowLimiterDeniedRequestsDoNotCount(t *testing.T) {
	l, clock := newWindowTestLimiter(1, time.Hour)
	l.Allow("a")
	for i := 0; i < 5; i++ {
		clock.advance(10 * time.Minute)
		if ok, _ := l.Allow("a"); ok {
			t.Fatalf("повтор %d разрешён раньше времени", i)
		}
	}
	clock.advance(10 * time.Minute) // всего час с первого запроса
	if ok, _ := l.Allow("a"); !ok {
		t.Error("повторные отказы отодвинули освобождение квоты")
	}
}

func TestWindowLimiterKeysAreIndependent(t *testing.T) {
	l, _ := newWindowTestLimiter(1, time.Hour)
	if ok, _ := l.Allow("a"); !ok {
		t.Fatal("первый ключ отклонён")
	}
	if ok, _ := l.Allow("b"); !ok {
		t.Error("квота второго ключа занята первым")
	}
	if ok, _ := l.Allow("a"); ok {
		t.Error("квота первого ключа должна быть исчерпана")
	}
}

// Простаивающие ключи выбрасываются, карта не растёт неограниченно.
func TestWindowLimiterSweepsIdleKeys(t *testing.T) {
	l, clock := newWindowTestLimiter(1, time.Minute)
	for i := 0; i < sweepThreshold; i++ {
		l.Allow(fmt.Sprintf("k%d", i))
	}
	clock.advance(2 * time.Minute) // все записи вышли из окна
	l.Allow("fresh")               // лишний ключ превышает порог и запускает чистку

	l.mu.Lock()
	size := len(l.hits)
	l.mu.Unlock()
	if size != 1 {
		t.Errorf("после чистки в карте %d ключей, ожидался один", size)
	}
}

func TestNewWindowLimiterRejectsBadParameters(t *testing.T) {
	for name, f := range map[string]func(){
		"max 0":    func() { NewWindowLimiter(0, time.Hour) },
		"window 0": func() { NewWindowLimiter(1, 0) },
		"minus":    func() { NewWindowLimiter(-1, time.Hour) },
	} {
		func() {
			defer func() {
				if recover() == nil {
					t.Errorf("%s: паники не было", name)
				}
			}()
			f()
		}()
	}
}
