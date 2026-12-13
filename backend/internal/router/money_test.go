package router_test

import (
	"encoding/json"
	"net/http"
	"strings"
	"testing"

	"assistant-backend/internal/forecast"
	"assistant-backend/internal/testutil"
)

func TestMoneyContractAndLocalForecastAnswer(t *testing.T) {
	db := testutil.NewDB(t)
	_, token := seedDemo(t, db)
	r := subRouter(db, newClock(noon).now, nil)
	for _, path := range []string{"/v1/forecast?horizon=31", "/v1/forecast?horizon=030", "/v1/forecast?horizon=%2B30", "/v1/forecast?horizon=abc", "/v1/money/flow?period=week"} {
		if got := call(t, r, http.MethodGet, path, "", token); got.Code != 400 {
			t.Fatalf("%s: %d", path, got.Code)
		}
	}
	type response struct {
		Horizon    int                     `json:"horizon"`
		Disclaimer string                  `json:"disclaimer"`
		Title      string                  `json:"title"`
		Scenarios  []forecast.Scenario     `json:"scenarios"`
		Headline   *struct{ Value string } `json:"headline"`
		Source     string                  `json:"source"`
	}
	w := call(t, r, http.MethodGet, "/v1/forecast?horizon=60", "", token)
	var got response
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &got) != nil || got.Horizon != 60 ||
		len(got.Scenarios) != 3 || len(got.Scenarios[0].Series) != 61 || got.Disclaimer != forecast.Disclaimer {
		t.Fatalf("forecast contract: status %d", w.Code)
	}
	w = call(t, r, http.MethodPost, chatURL, `{"question":"Прогноз остатка на 60 дней"}`, token)
	got = response{}
	if w.Code != 200 || json.Unmarshal(w.Body.Bytes(), &got) != nil || got.Disclaimer != forecast.Disclaimer ||
		got.Source != "template" || !strings.Contains(got.Title, "60") || got.Headline == nil || !strings.HasPrefix(got.Headline.Value, "от ") {
		t.Fatalf("local forecast: status %d, %+v", w.Code, got)
	}
}
