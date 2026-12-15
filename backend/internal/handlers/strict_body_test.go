package handlers

import (
	"errors"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"

	"github.com/gin-gonic/gin"
)

func decodeWith(t *testing.T, body string, limit int64) (struct {
	A string `json:"a"`
}, error) {
	t.Helper()
	gin.SetMode(gin.TestMode)
	w := httptest.NewRecorder()
	c, _ := gin.CreateTestContext(w)
	c.Request = httptest.NewRequest(http.MethodPost, "/", strings.NewReader(body))
	var dst struct {
		A string `json:"a"`
	}
	err := strictBody(c, limit, &dst)
	return dst, err
}

// strictBody — единственный разбор тела: все маршруты с телом (чат, /ask, настройки, срок контрагента, статус находки, статья расхода)
// отвергают одно и то же одним кодом invalid_request.
func TestStrictBody(t *testing.T) {
	cases := []struct {
		name  string
		body  string
		limit int64
		ok    bool
	}{
		{"объект", `{"a":"x"}`, 100, true},
		{"пробелы после объекта", "{\"a\":\"x\"}  \n", 100, true},
		{"пустое тело", ``, 100, false},
		{"неизвестное поле", `{"a":"x","b":1}`, 100, false},
		{"второй объект", `{"a":"x"}{"a":"y"}`, 100, false},
		{"лишний текст", `{"a":"x"} x`, 100, false},
		{"лишняя закрывающая скобка", `{"a":"x"}}`, 100, false},
		{"лишняя квадратная скобка", `{"a":"x"}]`, 100, false},
		{"не объект", `["a"]`, 100, false},
		{"тип поля", `{"a":1}`, 100, false},
		{"длиннее предела", `{"a":"` + strings.Repeat("x", 200) + `"}`, 50, false},
		{"ровно в пределе", `{"a":"xx"}`, 10, true},
	}
	for _, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			got, err := decodeWith(t, tc.body, tc.limit)
			if tc.ok {
				if err != nil || got.A != "x" && got.A != "xx" {
					t.Fatalf("ждали успех, получили %+v, %v", got, err)
				}
				return
			}
			var re *requestError
			if !errors.As(err, &re) || re.status != http.StatusBadRequest || re.code != "invalid_request" {
				t.Fatalf("ждали 400 invalid_request, получили %v", err)
			}
		})
	}
}
