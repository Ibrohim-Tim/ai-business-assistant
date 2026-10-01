package reports

import (
	"context"
	"database/sql"
	"encoding/json"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/models"
)

// Service считает отчёты клиента. Все методы принимают clientID из
// контекста аутентификации — никогда из параметров запроса — и фильтруют
// по нему каждый запрос.
type Service struct {
	DB *gorm.DB
}

// AsOf — «сегодня» отчётов: дата последнего снимка остатка клиента.
// ok == false, если снимков ещё нет (синхронизация не прошла).
//
// Balance этот метод НЕ использует: там as_of считается внутри того же
// запроса, что и окно истории, чтобы as_of и данные были из одного среза.
// Отдельный вызов AsOf перед запросом данных вернул бы гонку между ними.
func (s *Service) AsOf(ctx context.Context, clientID uuid.UUID) (asOf time.Time, ok bool, err error) {
	// MAX по пустому набору — NULL: сканируем в sql.NullTime, а не в
	// *time.Time (драйвер не умеет класть NULL в голый time.Time).
	var latest sql.NullTime
	err = s.DB.WithContext(ctx).
		Model(&models.BalanceSnapshot{}).
		Where("client_id = ?", clientID).
		Select("MAX(date)").
		Scan(&latest).Error
	if err != nil {
		return time.Time{}, false, err
	}
	if !latest.Valid {
		return time.Time{}, false, nil
	}
	return day(latest.Time), true, nil
}

// Date — календарная дата без времени; в JSON "2006-01-02", а не RFC3339.
type Date time.Time

func (d Date) MarshalJSON() ([]byte, error) {
	return json.Marshal(time.Time(d).Format("2006-01-02"))
}

// Time возвращает дату как time.Time (UTC-полночь).
func (d Date) Time() time.Time { return time.Time(d) }

func newDate(t time.Time) Date { return Date(day(t)) }

func datePtr(t time.Time) *Date {
	d := newDate(t)
	return &d
}
