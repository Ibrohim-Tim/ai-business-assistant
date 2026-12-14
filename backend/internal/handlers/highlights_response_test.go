package handlers

import (
	"encoding/json"
	"reflect"
	"strings"
	"testing"
	"time"

	"assistant-backend/internal/insights"
	"assistant-backend/internal/reports"
)

// Тело ответа плиток: список всегда [], as_of null без плиток, ключ trend только когда тренд есть, набор полей закрыт.

func marshalHighlights(t *testing.T, h insights.Highlights) map[string]any {
	t.Helper()
	b, err := json.Marshal(highlightsResponseOf(h))
	if err != nil {
		t.Fatal(err)
	}
	var out map[string]any
	if err := json.Unmarshal(b, &out); err != nil {
		t.Fatal(err)
	}
	return out
}

func TestHighlightsResponseEmptyListIsNotNull(t *testing.T) {
	for name, h := range map[string]insights.Highlights{"пусто": {}, "пустой не nil": {Tiles: []insights.Tile{}}} {
		raw, _ := json.Marshal(highlightsResponseOf(h))
		if got := string(raw); got != `{"as_of":null,"tiles":[]}` {
			t.Errorf("%s: %s", name, got)
		}
	}
}

func TestHighlightsResponseFieldsAndTrend(t *testing.T) {
	asOf := reports.Date(time.Date(2026, 9, 29, 0, 0, 0, 0, time.UTC))
	h := insights.Highlights{AsOf: &asOf, Tiles: []insights.Tile{
		{ID: insights.TileBalance, Value: "1,24 млн ₽", Caption: "на счёте", Tone: insights.ToneTileNeutral, Target: insights.TargetBalance,
			Trend: &insights.Trend{Direction: insights.TrendUp, Text: "+8% за 30 дн."}, AsOf: time.Now()},
		{ID: insights.TileNextDeadline, Value: "завтра", Caption: "Налог", Tone: insights.ToneTileAttention, Target: insights.TargetDeadlines},
	}}
	got := marshalHighlights(t, h)
	if got["as_of"] != "2026-09-29" {
		t.Errorf("as_of %v", got["as_of"])
	}
	tiles := got["tiles"].([]any)
	if len(tiles) != 2 {
		t.Fatalf("плиток %d", len(tiles))
	}
	first, second := tiles[0].(map[string]any), tiles[1].(map[string]any)
	wantKeys := func(m map[string]any, keys ...string) {
		t.Helper()
		var have []string
		for k := range m {
			have = append(have, k)
		}
		want := map[string]bool{}
		for _, k := range keys {
			want[k] = true
		}
		if len(have) != len(want) {
			t.Errorf("ключи %v, ожидались %v", have, keys)
		}
		for _, k := range have {
			if !want[k] {
				t.Errorf("лишний ключ %q в %v", k, m)
			}
		}
	}
	wantKeys(first, "id", "value", "caption", "trend", "tone", "target", "scope")
	wantKeys(second, "id", "value", "caption", "tone", "target", "scope") // тренда нет: ключа нет совсем
	if !reflect.DeepEqual(first["trend"], map[string]any{"direction": "up", "text": "+8% за 30 дн."}) {
		t.Errorf("trend: %v", first["trend"])
	}
	if first["id"] != "balance" || first["tone"] != "neutral" || first["target"] != "balance" || second["tone"] != "attention" || second["target"] != "deadlines" {
		t.Errorf("поля: %v %v", first, second)
	}
	// даты и сумм отдельными полями нет: as_of плитки (AsOf) в ответ не идёт
	raw, _ := json.Marshal(highlightsResponseOf(h))
	if strings.Contains(string(raw), "T00:00") || strings.Contains(string(raw), "AsOf") {
		t.Errorf("служебное поле в ответе: %s", raw)
	}
}
