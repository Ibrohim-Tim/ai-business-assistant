package stores

import (
	"context"

	"github.com/google/uuid"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
)

// salaryCategory — категория расходов «Зарплата» (та же строка, что в загрузчиках и в правилах категорий).
const salaryCategory = "Зарплата"

// Staff — что известно о штате клиента. HasStaff решает, виден ли раздел «Сотрудники»: достаточно любого из трёх признаков (в базе есть
// сотрудники; в учёте есть расходы на зарплату, считая исправления и правила; в профиле клиента отмечен штат). Раздел не зависит от
// магазинов: у бизнеса без магазинов штат тоже бывает. Отметка «нет» в профиле признаком не является и данные не перекрывает.
type Staff struct {
	HasStaff     bool
	HasEmployees bool
	// Trading — бизнес торгует (магазины применимы): заглушка раздела говорит о продажах по сотрудникам только у него.
	Trading bool
}

// StaffOf читает признаки штата клиента; запросы дешёвые (по одной строке), порядок от самого дешёвого.
func (s *Service) StaffOf(ctx context.Context, clientID uuid.UUID) (Staff, error) {
	db := s.DB.WithContext(ctx)
	prof, err := clientprofile.Get(db, clientID)
	if err != nil {
		return Staff{}, err
	}
	out := Staff{Trading: clientprofile.StoresApplicable(prof.BusinessKind)}
	var n int64
	if err := db.Model(&models.Employee{}).Where("client_id = ?", clientID).Limit(1).Count(&n).Error; err != nil {
		return Staff{}, err
	}
	out.HasEmployees = n > 0
	out.HasStaff = out.HasEmployees || (prof.HasStaff != nil && *prof.HasStaff)
	if out.HasStaff {
		return out, nil
	}
	var payroll bool
	if err := db.Raw(`SELECT EXISTS (SELECT 1 FROM `+reports.EffectiveExpensesSQL+` x WHERE x.category = ?)`, clientID, salaryCategory).Scan(&payroll).Error; err != nil {
		return Staff{}, err
	}
	out.HasStaff = payroll
	return out, nil
}

// Заглушка раздела «Сотрудники», когда данных по сотрудникам нет. Текст пишет сервер (приложение ничего не дописывает).
const (
	noEmployeesTitle        = "Данных о сотрудниках пока нет"
	noEmployeesTextTrading  = "Продажи по сотрудникам не загружены. Когда они появятся, здесь будет выручка по каждому."
	noEmployeesTextNoTrades = "Когда они появятся, они будут здесь."
)

// Placeholder — заглушка вместо пустого раздела: заголовок и текст; без нулей, пустых графиков и выдуманных значений.
type Placeholder struct {
	Title string `json:"title"`
	Text  string `json:"text"`
}

func noEmployeesPlaceholder(trading bool) *Placeholder {
	text := noEmployeesTextNoTrades
	if trading {
		text = noEmployeesTextTrading
	}
	return &Placeholder{Title: noEmployeesTitle, Text: text}
}
