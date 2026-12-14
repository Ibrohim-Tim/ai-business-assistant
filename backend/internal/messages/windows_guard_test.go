package messages_test

import (
	"os"
	"strings"
	"testing"

	"assistant-backend/internal/control"
	"assistant-backend/internal/forecast"
	"assistant-backend/internal/reports"
)

// Окна расчёта (28 дней, три месяца) названы в нескольких текстах словами и цифрами. Это постоянные расчёта сервера, одинаковые для
// всех клиентов, а не данные клиента, поэтому тексты оставлены как есть. Тест связывает каждый такой текст с константой: смена окна
// без правки текста роняет его и называет места.
func TestWindowsNamedInTextsMatchTheConstants(t *testing.T) {
	if forecast.ReceiptDays != 28 || forecast.RegularMonths != 3 || reports.RunwayMonths != 3 || control.WindowMonths != 3 ||
		reports.WithdrawalsWindowMonths != 3 || forecast.OverdueSpreadDays != 14 {
		t.Fatalf("окно расчёта изменилось (28/3/3/3/3/14): поправьте тексты из списка ниже и этот тест: %d %d %d %d %d %d",
			forecast.ReceiptDays, forecast.RegularMonths, reports.RunwayMonths, control.WindowMonths, reports.WithdrawalsWindowMonths, forecast.OverdueSpreadDays)
	}
	places := []struct {
		file, text, constant string
	}{
		{"../forecast/forecast.go", "последние 28 дней", "ReceiptDays"},
		{"../forecast/forecast.go", "нет трёх полных месяцев данных", "RegularMonths"},
		{"../forecast/forecast.go", "за три полных месяца", "RegularMonths"},
		{"../insights/text.go", "средние поступления за 28 дней", "ReceiptDays"},
		{"../insights/text.go", "по среднему за три месяца", "RegularMonths"},
		{"../insights/text.go", "за последние 3 месяца", "RunwayMonths"},
		{"../chat/answer_runway.go", "три завершённых месяца подряд", "RunwayMonths"},
		{"../chat/answer_runway.go", "за три последних месяца", "RunwayMonths"},
		{"../control/findings.go", "Прирост кассы за 3 месяца", "WindowMonths"},
		{"../control/findings.go", "три последних завершённых месяца", "WindowMonths"},
		{"../reports/withdrawals.go", `за 3\u00a0месяца`, "WithdrawalsWindowMonths"},
		{"../../../app/lib/features/money/ui/money_screen.dart", "среднему за 3 месяца", "RegularMonths"},
		{"../../../app/lib/features/money/ui/money_screen.dart", "среднему за 4 недели", "ReceiptDays"},
		{"../../../app/lib/features/money/ui/money_screen.dart", "поступлениях за 28 дней", "ReceiptDays"},
		{"../../../app/lib/features/money/ui/forecast_screen.dart", "последние 28 дней", "ReceiptDays"},
	}
	if _, err := os.Stat("../../../app/lib"); err != nil {
		t.Skip("рядом нет каталога app (копия backend без приложения, например для мутаций)")
	}
	for _, p := range places {
		b, err := os.ReadFile(p.file)
		if err != nil {
			t.Errorf("%s: %v", p.file, err)
			continue
		}
		if !strings.Contains(string(b), p.text) {
			t.Errorf("%s: нет текста %q: значение окна %s в тексте и в константе должны меняться вместе", p.file, p.text, p.constant)
		}
	}
}
