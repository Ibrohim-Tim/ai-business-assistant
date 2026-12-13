package reports

import (
	"context"
	"time"

	"github.com/google/uuid"
)

// PeriodWindow — окно диапазона (месяц, год, всё время) по тем же правилам, что у экрана «Расходы»: ключ, подпись, границы и признак неполного периода.
type PeriodWindow struct {
	Key     string
	Label   string
	From    time.Time
	To      time.Time
	Partial bool
	AsOf    time.Time
}

// PeriodWindow строит окно для сервисов, которым нужны те же правила периода и опорная дата `as_of` (магазины). ok == false, если у клиента нет данных.
func (s *Service) PeriodWindow(ctx context.Context, clientID uuid.UUID, rng, raw string) (w PeriodWindow, ok bool, err error) {
	asOf, has, err := s.AsOf(ctx, clientID)
	if err != nil || !has {
		return PeriodWindow{}, false, err
	}
	cur, _, err := s.windowFor(ctx, clientID, rng, raw, asOf)
	if err != nil {
		return PeriodWindow{}, false, err
	}
	return PeriodWindow{Key: cur.Key, Label: cur.Label, From: cur.From, To: cur.To, Partial: cur.Partial, AsOf: asOf}, true, nil
}
