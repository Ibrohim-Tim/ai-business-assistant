package reports

import (
	"context"
	"database/sql"
	"encoding/json"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/forecast"
	"assistant-backend/internal/models"
)

// Service считает отчёты клиента. Все методы принимают clientID из
// контекста аутентификации — никогда из параметров запроса — и фильтруют
// по нему каждый запрос.
type Service struct {
	DB                  *gorm.DB
	ForecastMultipliers forecast.Multipliers
	// AgingByAge — подсчёт карточки «Кто должен» по корзинам возраста счетов («Долги»); пакет долгов сам зависит от отчётов, поэтому
	// подключается снаружи (роутер). Без него карточка считается по корзинам просрочки отчёта о дебиторке.
	AgingByAge func(ctx context.Context, clientID uuid.UUID) (AgingChart, error)
}

// readSnapshot выполняет fn в read-only транзакции REPEATABLE READ: все запросы fn (as_of, первый день
// данных, суммы) видят один снимок БД, даже если синхронизация запишет данные посередине. fn получает
// Service, привязанный к транзакции.
func readSnapshot[T any](ctx context.Context, s *Service, fn func(*Service) (T, error)) (T, error) {
	var out T
	err := s.DB.WithContext(ctx).Transaction(func(tx *gorm.DB) error {
		var err error
		snapshot := *s
		snapshot.DB = tx
		out, err = fn(&snapshot)
		return err
	}, &sql.TxOptions{Isolation: sql.LevelRepeatableRead, ReadOnly: true})
	if err != nil {
		var zero T
		return zero, err
	}
	return out, nil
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

// DataFrom — первый день данных клиента: дата самого раннего снимка остатка. Раньше этой даты данных
// нет, поэтому сумма за период, начавшийся раньше, неполна, а сравнение с ним ничего не доказывает.
// Операции (доходы, расходы) с более ранней датой её не сдвигают. ok == false, если снимков ещё нет.
func (s *Service) DataFrom(ctx context.Context, clientID uuid.UUID) (dataFrom time.Time, ok bool, err error) {
	var earliest sql.NullTime
	err = s.DB.WithContext(ctx).
		Model(&models.BalanceSnapshot{}).
		Where("client_id = ?", clientID).
		Select("MIN(date)").
		Scan(&earliest).Error
	if err != nil {
		return time.Time{}, false, err
	}
	if !earliest.Valid {
		return time.Time{}, false, nil
	}
	return day(earliest.Time), true, nil
}

// Date — календарная дата без времени; в JSON "2006-01-02", а не RFC3339.
type Date time.Time

func (d Date) MarshalJSON() ([]byte, error) {
	return json.Marshal(time.Time(d).Format("2006-01-02"))
}

// Time возвращает дату как time.Time (UTC-полночь).
func (d Date) Time() time.Time { return time.Time(d) }

func newDate(t time.Time) Date { return Date(day(t)) }

// NewDate — дата без времени для ответов других пакетов (контроль учёта).
func NewDate(t time.Time) Date { return newDate(t) }

func datePtr(t time.Time) *Date {
	d := newDate(t)
	return &d
}
