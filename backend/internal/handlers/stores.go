package handlers

import (
	"context"
	"errors"
	"net/http"

	"github.com/gin-gonic/gin"
	"github.com/google/uuid"

	"assistant-backend/internal/reports"
	"assistant-backend/internal/stores"
)

// StoresHandler — тестовая разбивка по магазинам, отделам и сотрудникам (docs/design/stores.md). Клиент только из токена; чужой или
// неизвестный магазин — 404 unknown_store; у клиента без разбивки списки пустые.
type StoresHandler struct{ Service *stores.Service }

func storesError(err error) error {
	switch {
	case errors.Is(err, stores.ErrUnknownStore):
		return &requestError{status: http.StatusNotFound, code: "unknown_store"}
	case errors.Is(err, stores.ErrUnknownDept):
		return &requestError{status: http.StatusNotFound, code: "unknown_department"}
	case errors.Is(err, stores.ErrInvalidSort):
		return badRequest("invalid_sort")
	case errors.Is(err, reports.ErrInvalidRange):
		return badRequest("invalid_range")
	case errors.Is(err, reports.ErrInvalidPeriod):
		return badRequest("invalid_period")
	}
	return err
}

// optionalUUID разбирает необязательный параметр-идентификатор: пусто — nil, не uuid — 400 с кодом code.
func optionalUUID(raw, code string) (*uuid.UUID, error) {
	if raw == "" {
		return nil, nil
	}
	id, err := uuid.Parse(raw)
	if err != nil || id.String() != raw {
		return nil, badRequest(code)
	}
	return &id, nil
}

// Dimensions — GET /v1/dimensions.
func (h StoresHandler) Dimensions(c *gin.Context) {
	serve(c, "dimensions", func(ctx context.Context, id uuid.UUID) (stores.DimensionsReport, error) {
		r, err := h.Service.Dimensions(ctx, id)
		return r, storesError(err)
	})
}

// Overview — GET /v1/stores/overview?range=month|year|all&period=&store_ids=a,b (или прежний store_id=a).
func (h StoresHandler) Overview(c *gin.Context) {
	rng, period, storeOne, storeMany := c.Query("range"), c.Query("period"), c.Query("store_id"), c.Query("store_ids")
	serve(c, "stores_overview", func(ctx context.Context, id uuid.UUID) (stores.OverviewReport, error) {
		only, err := parseStoreSet(storeOne, storeMany)
		if err != nil {
			return stores.OverviewReport{}, err
		}
		r, err := h.Service.Overview(ctx, id, rng, period, only)
		return r, storesError(err)
	})
}

// Store — GET /v1/stores/store?id=&range=&period=.
func (h StoresHandler) Store(c *gin.Context) {
	idRaw, rng, period := c.Query("id"), c.Query("range"), c.Query("period")
	serve(c, "stores_store", func(ctx context.Context, id uuid.UUID) (stores.StoreReport, error) {
		storeID, err := optionalUUID(idRaw, "invalid_store")
		if err != nil || storeID == nil {
			return stores.StoreReport{}, badRequest("invalid_store")
		}
		r, err := h.Service.Store(ctx, id, *storeID, rng, period)
		return r, storesError(err)
	})
}

// Employees — GET /v1/stores/employees?q=&department_id=&sort=name|payroll|position&period=.
func (h StoresHandler) Employees(c *gin.Context) {
	q, deptRaw, sortBy, period := c.Query("q"), c.Query("department_id"), c.Query("sort"), c.Query("period")
	serve(c, "stores_employees", func(ctx context.Context, id uuid.UUID) (stores.EmployeesReport, error) {
		if len([]rune(q)) > 100 {
			return stores.EmployeesReport{}, badRequest("invalid_query")
		}
		dept, err := optionalUUID(deptRaw, "invalid_department")
		if err != nil {
			return stores.EmployeesReport{}, err
		}
		r, err := h.Service.Employees(ctx, id, q, dept, sortBy, period)
		return r, storesError(err)
	})
}
