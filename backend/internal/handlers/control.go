package handlers

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/control"
	"assistant-backend/internal/decisions"
)

// maxControlBody — тело записи статуса: ключ находки и статус.
const maxControlBody = 2 << 10

// ControlHandler — экран «Контроль учёта»: список находок, одна находка, статус, качество данных и счётчик для «Обзора». Клиент только из токена.
type ControlHandler struct {
	Control   *control.Service
	Decisions *decisions.Service
}

// Findings — GET /v1/control/findings (необязательный include=resolved добавляет скрытые и проверенные).
func (h *ControlHandler) Findings(c *gin.Context) {
	include := c.Query("include")
	serve(c, "control_findings", func(ctx context.Context, id uuid.UUID) (control.List, error) {
		if include != "" && include != "resolved" {
			return control.List{}, badRequest("invalid_include")
		}
		return h.Control.Findings(ctx, id, include == "resolved")
	})
}

// Finding — GET /v1/control/finding?key=… (находка целиком: факты, график, вопрос). Неизвестный ключ 404 not_found.
func (h *ControlHandler) Finding(c *gin.Context) {
	key := c.Query("key")
	serve(c, "control_finding", func(ctx context.Context, id uuid.UUID) (control.Finding, error) {
		if key == "" || len(key) > 160 {
			return control.Finding{}, badRequest("invalid_key")
		}
		f, err := h.Control.Finding(ctx, id, key)
		if errors.Is(err, control.ErrNotFound) {
			return control.Finding{}, &requestError{status: http.StatusNotFound, code: "not_found"}
		}
		return f, err
	})
}

type statusRequest struct {
	Key    string `json:"key"`
	Status string `json:"status"`
}

// Status — POST /v1/control/status, тело {"key","status"}: checked, hidden или open. Строгий разбор; чужой и неизвестный ключ 404.
func (h *ControlHandler) Status(c *gin.Context) {
	dec := json.NewDecoder(http.MaxBytesReader(c.Writer, c.Request.Body, maxControlBody))
	dec.DisallowUnknownFields()
	serve(c, "control_status", func(ctx context.Context, id uuid.UUID) (map[string]string, error) {
		var req statusRequest
		if err := dec.Decode(&req); err != nil || dec.More() || req.Key == "" || len(req.Key) > 160 {
			return nil, badRequest("invalid_request")
		}
		switch err := h.Decisions.SetFindingStatus(ctx, id, req.Key, req.Status); {
		case errors.Is(err, decisions.ErrInvalidStatus):
			return nil, badRequest("invalid_status")
		case errors.Is(err, decisions.ErrNotFound):
			return nil, &requestError{status: http.StatusNotFound, code: "not_found"}
		case err != nil:
			return nil, err
		}
		return map[string]string{"status": req.Status}, nil
	})
}

// Quality — GET /v1/control/quality.
func (h *ControlHandler) Quality(c *gin.Context) {
	serve(c, "control_quality", func(ctx context.Context, id uuid.UUID) (control.Quality, error) {
		return h.Control.Quality(ctx, id)
	})
}

// Summary — GET /v1/control/summary: число открытых важных находок для карточки «Обзора».
func (h *ControlHandler) Summary(c *gin.Context) {
	serve(c, "control_summary", func(ctx context.Context, id uuid.UUID) (map[string]int, error) {
		n, err := h.Control.Summary(ctx, id)
		return map[string]int{"important_count": n}, err
	})
}
