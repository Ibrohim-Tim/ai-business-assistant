package chat

import (
	"strings"
	"testing"

	"assistant-backend/internal/forecast"
)

// Когда прогноз ненадёжен, ответ про запас хода называет это теми же словами сервера, а числа предложения (месяцы проверки) проходят проверку чисел:
// ответ не отбрасывается.
func TestRunwayAnswerNamesAnUnreliableForecast(t *testing.T) {
	f := demoReports()
	f.backtest = &forecast.Backtest{Months: 1}
	a := ask(t, f, "На сколько хватит денег?", todayDate)
	if a.Status != AnswerOK {
		t.Fatalf("статус %s: %+v", a.Status, a)
	}
	want := "Прогноз на 30 дней: Прогноз ненадёжен: истории мало: прошлых месяцев для проверки 1 из 3."
	if !hasNote(a.Notes, want) {
		t.Fatalf("в заметках нет %q: %q", want, a.Notes)
	}
	// без проверки на прошлых месяцах вердикт обычный и слова «ненадёжен» нет
	g := demoReports()
	b := ask(t, g, "На сколько хватит денег?", todayDate)
	for _, n := range b.Notes {
		if strings.Contains(n, "ненадёжен") {
			t.Fatalf("лишнее «ненадёжен»: %q", n)
		}
	}
}

func hasNote(notes []string, want string) bool {
	for _, n := range notes {
		if n == want {
			return true
		}
	}
	return false
}
