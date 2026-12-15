package handlers

import (
	"context"
	"net/http"
	"net/http/httptest"
	"testing"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"
)

const (
	idA = "aaaaaaaa-1111-4111-8111-bbbbbbbbbbbb"
	idB = "bbbbbbbb-2222-4222-8222-cccccccccccc"
	idC = "cccccccc-3333-4333-8333-dddddddddddd"
)

func TestParseStoreSet(t *testing.T) {
	ok := []struct {
		one, many string
		want      int
	}{
		{"", "", 0},
		{idA, "", 1},
		{"", idA, 1},
		{"", idA + "," + idB, 2},
		{"", idA + "," + idB + "," + idC, 3},
	}
	for _, c := range ok {
		got, err := parseStoreSet(c.one, c.many)
		if err != nil || len(got) != c.want {
			t.Errorf("%q/%q: %v, %v", c.one, c.many, got, err)
		}
	}
	// порядок как в запросе
	got, _ := parseStoreSet("", idB+","+idA)
	if got[0].String() != idB || got[1].String() != idA {
		t.Errorf("порядок: %v", got)
	}
	bad := []struct{ one, many string }{
		{idA, idB},             // оба параметра сразу
		{"", idA + "," + idA},  // повтор
		{"", idA + ","},        // пустой элемент в конце
		{"", "," + idA},        // пустой элемент в начале
		{"", idA + ",," + idB}, // пустой элемент внутри
		{"abc", ""},            // не uuid
		{"", idA + ",abc"},     // не uuid в наборе
		{"", "AAAAAAAA-1111-4111-8111-BBBBBBBBBBBB"}, // не канонический вид
		{"", "{" + idA + "}"},                        // скобки
	}
	for _, c := range bad {
		if _, err := parseStoreSet(c.one, c.many); err == nil {
			t.Errorf("%q/%q принято", c.one, c.many)
		}
	}
	// ровно maxStoreSet принимается, на один больше нет
	var list []string
	for i := 0; i < maxStoreSet+1; i++ {
		list = append(list, uuid.New().String())
	}
	join := func(p []string) string {
		s := ""
		for i, x := range p {
			if i > 0 {
				s += ","
			}
			s += x
		}
		return s
	}
	if got, err := parseStoreSet("", join(list[:maxStoreSet])); err != nil || len(got) != maxStoreSet {
		t.Errorf("%d магазинов: %v", maxStoreSet, err)
	}
	if _, err := parseStoreSet("", join(list)); err == nil {
		t.Errorf("%d магазинов приняты", maxStoreSet+1)
	}
}

type fakeStores struct{ ids []uuid.UUID }

func (f fakeStores) ClientStoreIDs(context.Context, uuid.UUID) ([]uuid.UUID, error) {
	return f.ids, nil
}

// Набор из части магазинов сужает контекст, полный набор и пустой нет, чужой магазин даёт 404 unknown_store.
func TestScopeStoreSets(t *testing.T) {
	a, b, c := uuid.MustParse(idA), uuid.MustParse(idB), uuid.MustParse(idC)
	checker := fakeStores{ids: []uuid.UUID{a, b, c}}
	base := context.Background()
	for _, tc := range []struct {
		name      string
		one, many string
		narrowed  bool
		code      int
	}{
		{"пусто", "", "", false, 0},
		{"один из трёх", "", idA, true, 0},
		{"два из трёх", "", idA + "," + idC, true, 0},
		{"один параметр store_id", idB, "", true, 0},
		{"все три в другом порядке", "", idC + "," + idA + "," + idB, false, 0},
		{"чужой", "", idA + "," + uuid.New().String(), false, 404},
		{"оба параметра", idA, idB, false, 400},
	} {
		ctx, err := scopeStore(base, checker, uuid.New(), tc.one, tc.many)
		if tc.code != 0 {
			re, ok := err.(*requestError)
			if !ok || re.status != tc.code {
				t.Errorf("%s: %v", tc.name, err)
			}
			continue
		}
		if err != nil {
			t.Errorf("%s: %v", tc.name, err)
			continue
		}
		if (ctx != base) != tc.narrowed {
			t.Errorf("%s: контекст сужен %v, ждали %v", tc.name, ctx != base, tc.narrowed)
		}
	}
	// у клиента один магазин: набор из него это все магазины, фильтра нет
	single := fakeStores{ids: []uuid.UUID{a}}
	if ctx, err := scopeStore(base, single, uuid.New(), "", idA); err != nil || ctx != base {
		t.Errorf("единственный магазин: %v", err)
	}
	// у клиента магазинов нет: любой магазин чужой
	if _, err := scopeStore(base, fakeStores{}, uuid.New(), "", idA); err == nil {
		t.Error("магазин при пустом списке принят")
	}
}

// storeParams читает оба параметра магазина из запроса: прежний store_id и набор store_ids (общий для шести маршрутов).
func TestStoreParams(t *testing.T) {
	gin.SetMode(gin.TestMode)
	read := func(query string) (string, string) {
		c, _ := gin.CreateTestContext(httptest.NewRecorder())
		c.Request = httptest.NewRequest(http.MethodGet, "/?"+query, nil)
		return storeParams(c)
	}
	if one, many := read(""); one != "" || many != "" {
		t.Fatalf("без параметров: %q, %q", one, many)
	}
	if one, many := read("store_id=a"); one != "a" || many != "" {
		t.Fatalf("store_id: %q, %q", one, many)
	}
	if one, many := read("store_ids=a,b"); one != "" || many != "a,b" {
		t.Fatalf("store_ids: %q, %q", one, many)
	}
	if one, many := read("store_id=a&store_ids=b"); one != "a" || many != "b" {
		t.Fatalf("оба: %q, %q", one, many)
	}
}
