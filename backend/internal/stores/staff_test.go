package stores_test

import (
	"context"
	"strings"
	"testing"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/models"
	"assistant-backend/internal/reports"
	"assistant-backend/internal/stores"
	"assistant-backend/internal/testutil"
)

// Раздел «Сотрудники» зависит от штата, а не от магазинов (docs/design/core-coverage.md): три признака и заглушка. Данные выдуманные.

const (
	wantTitle   = "Данных о сотрудниках пока нет"
	wantTrading = "Продажи по сотрудникам не загружены. Когда они появятся, здесь будет выручка по каждому."
	wantNoTrade = "Когда они появятся, они будут здесь."
)

func staffService(db *gorm.DB) *stores.Service {
	return &stores.Service{DB: db, Reports: &reports.Service{DB: db}}
}

func staffOf(t *testing.T, db *gorm.DB, id uuid.UUID) stores.Staff {
	t.Helper()
	got, err := staffService(db).StaffOf(context.Background(), id)
	if err != nil {
		t.Fatal(err)
	}
	return got
}

func addSalary(t *testing.T, db *gorm.DB, clientID uuid.UUID, category, key string) models.Expense {
	t.Helper()
	e := models.Expense{ClientID: clientID, Date: day(2025, 3, 5), Category: category, AmountKopecks: rub(100), ExternalKey: key}
	if err := db.Create(&e).Error; err != nil {
		t.Fatal(err)
	}
	return e
}

func setStaff(t *testing.T, db *gorm.DB, id uuid.UUID, c clientprofile.StaffChange) {
	t.Helper()
	if _, err := clientprofile.Set(db, id, clientprofile.Change{Staff: &c}); err != nil {
		t.Fatal(err)
	}
}

func TestNoStaffSignsMeansNoStaff(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Без штата", "")
	addSalary(t, db, c.ID, "Аренда", "")
	if got := staffOf(t, db, c.ID); got.HasStaff || got.HasEmployees {
		t.Fatalf("без признаков: %+v", got)
	}
	dim, err := staffService(db).Dimensions(context.Background(), c.ID)
	if err != nil || dim.HasStaff || !strings.Contains(toJSON(t, dim), `"has_staff":false`) {
		t.Fatalf("справочник: %+v %v", dim, err)
	}
}

func TestPayrollInTheBooksIsAStaffSign(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Зарплата", "")
	addSalary(t, db, c.ID, "Зарплата", "")
	got := staffOf(t, db, c.ID)
	if !got.HasStaff || got.HasEmployees {
		t.Fatalf("зарплата в учёте: %+v", got)
	}
}

func TestPayrollSignReadsTheEffectiveCategory(t *testing.T) {
	db := testutil.NewDB(t)
	// загружено «Прочее», исправление пользователя сделало его зарплатой
	fixed := testutil.CreateClient(t, db, "Исправлено в зарплату", "")
	e := addSalary(t, db, fixed.ID, "Прочее", strings.Repeat("a", 64))
	if err := db.Create(&models.ExpenseFix{ClientID: fixed.ID, ExternalKey: e.ExternalKey, Category: "Зарплата"}).Error; err != nil {
		t.Fatal(err)
	}
	if !staffOf(t, db, fixed.ID).HasStaff {
		t.Fatal("исправление в «Зарплату» признак не включило")
	}
	// загружена «Зарплата», исправление увело платёж в «Аренду»: зарплаты в учёте больше нет
	moved := testutil.CreateClient(t, db, "Исправлено из зарплаты", "")
	e = addSalary(t, db, moved.ID, "Зарплата", strings.Repeat("b", 64))
	if err := db.Create(&models.ExpenseFix{ClientID: moved.ID, ExternalKey: e.ExternalKey, Category: "Аренда"}).Error; err != nil {
		t.Fatal(err)
	}
	if staffOf(t, db, moved.ID).HasStaff {
		t.Fatal("загруженная категория сильнее исправления")
	}
}

func TestProfileStaffMarkIsAStaffSign(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Отметка штата", "")
	if staffOf(t, db, c.ID).HasStaff {
		t.Fatal("без отметки")
	}
	setStaff(t, db, c.ID, clientprofile.StaffChange{Has: true})
	if got := staffOf(t, db, c.ID); !got.HasStaff || got.HasEmployees {
		t.Fatalf("отметка «штат есть»: %+v", got)
	}
	setStaff(t, db, c.ID, clientprofile.StaffChange{Has: false})
	if staffOf(t, db, c.ID).HasStaff {
		t.Fatal("отметка «нет» признаком не является")
	}
	setStaff(t, db, c.ID, clientprofile.StaffChange{Unknown: true})
	if staffOf(t, db, c.ID).HasStaff {
		t.Fatal("сброшенная отметка признаком не является")
	}
}

func TestMarkNoDoesNotHideStaffFoundInTheData(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Отметка нет, зарплата есть", "")
	setStaff(t, db, c.ID, clientprofile.StaffChange{Has: false})
	addSalary(t, db, c.ID, "Зарплата", "")
	if !staffOf(t, db, c.ID).HasStaff {
		t.Fatal("данные должны включать раздел при любой отметке")
	}
}

func TestEmployeesInTheBaseAreAStaffSign(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Сотрудники в базе")
	got, err := svc.StaffOf(context.Background(), c.ID)
	if err != nil || !got.HasStaff || !got.HasEmployees {
		t.Fatalf("сотрудники в базе: %+v %v", got, err)
	}
	dim, err := svc.Dimensions(context.Background(), c.ID)
	if err != nil || !dim.HasStaff || !strings.Contains(toJSON(t, dim), `"has_staff":true`) {
		t.Fatalf("справочник: %v", err)
	}
}

func TestOnlyEmployeesWithoutPayrollAreAStaffSign(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Только сотрудник", "")
	dept := models.Department{ClientID: c.ID, Code: "1", Kind: "store", Name: "Отдел", Origin: "invented"}
	if err := db.Create(&dept).Error; err != nil {
		t.Fatal(err)
	}
	emp := models.Employee{ClientID: c.ID, Name: "Иван Тестов", Position: "продавец-кассир", DepartmentID: dept.ID, HiredOn: day(2025, 1, 1), Origin: "invented"}
	if err := db.Create(&emp).Error; err != nil {
		t.Fatal(err)
	}
	if got := staffOf(t, db, c.ID); !got.HasStaff || !got.HasEmployees {
		t.Fatalf("сотрудник без зарплаты в учёте: %+v", got)
	}
}

func TestStaffSignsOfAnotherClientDoNotCount(t *testing.T) {
	db := testutil.NewDB(t)
	other, _, _ := build(t, db, "Чужой со штатом")
	setStaff(t, db, other.ID, clientprofile.StaffChange{Has: true})
	addSalary(t, db, other.ID, "Зарплата", "")
	c := testutil.CreateClient(t, db, "Свой без штата", "")
	if got := staffOf(t, db, c.ID); got.HasStaff || got.HasEmployees {
		t.Fatalf("чужие признаки учтены: %+v", got)
	}
}

func TestStaffDoesNotDependOnStores(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Услуги со штатом", "")
	kind := models.BusinessServices
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{BusinessKind: &kind, Staff: &clientprofile.StaffChange{Has: true}}); err != nil {
		t.Fatal(err)
	}
	dim, err := staffService(db).Dimensions(context.Background(), c.ID)
	if err != nil || dim.HasSplit || !dim.HasStaff {
		t.Fatalf("штат без магазинов: %+v %v", dim, err)
	}
}

func TestEmployeesPlaceholderTextDependsOnTrading(t *testing.T) {
	db := testutil.NewDB(t)
	svc := staffService(db)
	for _, tc := range []struct {
		kind, text string
	}{
		{"", wantTrading},
		{models.BusinessRetail, wantTrading},
		{models.BusinessWholesale, wantTrading},
		{models.BusinessCatering, wantTrading},
		{models.BusinessMixed, wantTrading},
		{models.BusinessServices, wantNoTrade},
		{models.BusinessMarketplace, wantNoTrade},
	} {
		c := testutil.CreateClient(t, db, "Заглушка "+tc.kind, "")
		if tc.kind != "" {
			kind := tc.kind
			if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{BusinessKind: &kind}); err != nil {
				t.Fatal(err)
			}
		}
		addSalary(t, db, c.ID, "Зарплата", "")
		rep, err := svc.Employees(context.Background(), c.ID, "", nil, "", "")
		if err != nil || rep.Placeholder == nil {
			t.Fatalf("%q: заглушки нет: %+v %v", tc.kind, rep, err)
		}
		if rep.Placeholder.Title != wantTitle || rep.Placeholder.Text != tc.text {
			t.Errorf("%q: заглушка %+v", tc.kind, *rep.Placeholder)
		}
		if rep.HasSplit || rep.AsOf != nil || rep.PayrollKopecks != 0 || len(rep.Employees) != 0 || len(rep.Departments) != 0 || rep.Message != "" {
			t.Errorf("%q: в заглушке не должно быть чисел и списков: %+v", tc.kind, rep)
		}
	}
}

func TestEmployeesPlaceholderJSONAndAbsenceWithData(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Заглушка в JSON", "")
	rep, err := staffService(db).Employees(context.Background(), c.ID, "", nil, "", "")
	raw := toJSON(t, rep)
	if err != nil || !strings.Contains(raw, `"placeholder":{"title":"`+wantTitle+`","text":"`+wantTrading+`"}`) {
		t.Fatalf("JSON заглушки: %s %v", raw, err)
	}
	full, svc, _ := build(t, db, "Со штатом")
	got, err := svc.Employees(context.Background(), full.ID, "", nil, "name", "2025-05")
	if err != nil || got.Placeholder != nil || !got.HasSplit || len(got.Employees) == 0 {
		t.Fatalf("с данными заглушки быть не должно: %+v %v", got, err)
	}
	if strings.Contains(toJSON(t, got), `"placeholder"`) {
		t.Fatal("поле placeholder не должно уходить при данных")
	}
}

func TestEmployeesWithDataButNobodyInTheMonthIsNotAPlaceholder(t *testing.T) {
	db := testutil.NewDB(t)
	c, svc, _ := build(t, db, "Пустой месяц")
	rep, err := svc.Employees(context.Background(), c.ID, "нет такого человека", nil, "name", "2025-05")
	if err != nil || rep.Placeholder != nil || len(rep.Employees) != 0 || !rep.HasSplit {
		t.Fatalf("поиск без совпадений это не отсутствие данных: %+v %v", rep, err)
	}
}
