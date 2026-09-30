package testutil

import (
	"fmt"
	"sync/atomic"
	"testing"
	"time"
)

// Интеграционные тесты разных пакетов делят одну тестовую базу, а NewDB
// очищает её. Без сериализации тест одного пакета теряет данные из-под ног
// из-за TRUNCATE в другом. Здесь несколько параллельных «тестов» берут
// NewDB одновременно: пока один держит базу, остальные должны ждать, то
// есть одновременно внутри критической секции не больше одного.
func TestNewDBSerializesIntegrationTests(t *testing.T) {
	const workers = 4
	var active, maxActive atomic.Int32

	t.Run("group", func(t *testing.T) {
		for i := 0; i < workers; i++ {
			t.Run(fmt.Sprintf("worker%d", i), func(t *testing.T) {
				t.Parallel()
				NewDB(t)

				n := active.Add(1)
				for {
					m := maxActive.Load()
					if n <= m || maxActive.CompareAndSwap(m, n) {
						break
					}
				}
				time.Sleep(200 * time.Millisecond) // «работа» теста с базой
				active.Add(-1)
			})
		}
	})

	if got := maxActive.Load(); got != 1 {
		t.Fatalf("одновременно работало до %d тестов с базой, ожидалось не больше 1", got)
	}
}
