package handlers

import (
	"testing"

	"assistant-backend/internal/forecast"
)

func TestCashGapOfTheVerdict(t *testing.T) {
	if cashGapOf(nil) != nil {
		t.Error("нет вердикта: нет факта")
	}
	if cashGapOf(&forecast.Verdict{Kind: forecast.VerdictEnough, Text: "Денег хватает"}) != nil {
		t.Error("денег хватает: факта разрыва нет")
	}
	for _, kind := range []string{forecast.VerdictGap, forecast.VerdictGapCautious} {
		g := cashGapOf(&forecast.Verdict{Kind: kind, Text: "Текст вердикта", Amount: -2500})
		if g == nil || !g.Gap || g.Text != "Текст вердикта" || g.Sum != 2500 {
			t.Errorf("%s: %+v", kind, g)
		}
	}
}
