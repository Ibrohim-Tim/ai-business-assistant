package clientprofile_test

import (
	"errors"
	"testing"
	"time"

	"github.com/google/uuid"
	"gorm.io/gorm"

	"assistant-backend/internal/clientprofile"
	"assistant-backend/internal/models"
	"assistant-backend/internal/tax"
	"assistant-backend/internal/testutil"
)

func intp(v int) *int { return &v }

func date(y int, m time.Month, d int) time.Time { return time.Date(y, m, d, 0, 0, 0, 0, time.UTC) }

// Режим «доходы» ставку из кода не берёт: без явной ставки он не принимается, ничего не меняется.
func TestIncomeRegimeNeedsAnExplicitRate(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncome)}); !errors.Is(err, clientprofile.ErrRateRequired) {
		t.Fatalf("без ставки: %v", err)
	}
	var n int64
	db.Model(&models.TaxProfile{}).Where("client_id = ?", c.ID).Count(&n)
	if n != 0 {
		t.Fatal("отказ оставил строку профиля")
	}
	p, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncome), RateBps: intp(150)})
	if err != nil || p.TaxRegime != models.TaxRegimeUSNIncome {
		t.Fatalf("со ставкой: %+v %v", p, err)
	}
	var tp models.TaxProfile
	db.Where("client_id = ?", c.ID).First(&tp)
	if tp.RateBps != 150 || tp.MinTaxBps != 0 {
		t.Errorf("ставки: %d и %d, ожидались 150 и 0", tp.RateBps, tp.MinTaxBps)
	}
	// минимального налога у «доходов» нет
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncome), RateBps: intp(150), MinTaxBps: intp(100)}); err == nil {
		t.Error("минимальный налог у «доходов» принят")
	}
	// тот же режим: прежняя ставка остаётся
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncome)}); err != nil {
		t.Fatalf("повтор режима: %v", err)
	}
	db.Where("client_id = ?", c.ID).First(&tp)
	if tp.RateBps != 150 {
		t.Errorf("ставка затёрта: %d", tp.RateBps)
	}
	// только ставка, режим прежний
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{RateBps: intp(200)}); err != nil {
		t.Fatal(err)
	}
	db.Where("client_id = ?", c.ID).First(&tp)
	if tp.RateBps != 200 || tp.Regime != models.TaxRegimeUSNIncome {
		t.Errorf("только ставка: %+v", tp)
	}
	// из «доходов» в «доходы минус расходы» ставки нужно назвать обе, умолчаний нет
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncomeExpense)}); !errors.Is(err, clientprofile.ErrRateRequired) {
		t.Errorf("смена между поддерживаемыми без ставки: %v", err)
	}
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncomeExpense), RateBps: intp(1500)}); !errors.Is(err, clientprofile.ErrRateRequired) {
		t.Errorf("смена между поддерживаемыми с одной ставкой: %v", err)
	}
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncomeExpense), RateBps: intp(1500), MinTaxBps: intp(100)}); err != nil {
		t.Fatal(err)
	}
	db.Where("client_id = ?", c.ID).First(&tp)
	if tp.RateBps != 1500 || tp.MinTaxBps != 100 {
		t.Errorf("обе ставки: %+v", tp)
	}
	// режим без расчёта ставок не имеет и ставку не принимает
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeOSNO), RateBps: intp(5)}); err == nil {
		t.Error("ставка у ОСНО принята")
	}
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeOSNO)}); err != nil {
		t.Fatal(err)
	}
	db.Where("client_id = ?", c.ID).First(&tp)
	if tp.RateBps != 0 || tp.MinTaxBps != 0 {
		t.Errorf("у ОСНО ставки обнуляются: %+v", tp)
	}
}

func TestRatesOnlyWithoutProfileIsRefused(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{RateBps: intp(100)}); !errors.Is(err, clientprofile.ErrNoBaseProfile) {
		t.Errorf("ставка без профиля: %v", err)
	}
	for _, bad := range []int{-1, 10001} {
		if err := (clientprofile.Change{RateBps: intp(bad)}).Validate(); err == nil {
			t.Errorf("ставка %d принята", bad)
		}
		if err := (clientprofile.Change{MinTaxBps: intp(bad)}).Validate(); err == nil {
			t.Errorf("минимальный налог %d принят", bad)
		}
	}
	for _, ok := range []int{0, 10000} {
		if err := (clientprofile.Change{RateBps: intp(ok), MinTaxBps: intp(ok)}).Validate(); err != nil {
			t.Errorf("граничное значение %d отвергнуто: %v", ok, err)
		}
	}
}

func TestSetPeriodValidationAndStorage(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	good := clientprofile.PeriodChange{From: date(2027, time.January, 1), Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 1500, MinTaxBps: 100}
	if err := clientprofile.SetPeriod(db, c.ID, good); !errors.Is(err, clientprofile.ErrNoBaseProfile) {
		t.Fatalf("без налогового профиля: %v", err)
	}
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncome), RateBps: intp(100)}); err != nil {
		t.Fatal(err)
	}
	var inv clientprofile.ErrInvalid
	for name, bad := range map[string]clientprofile.PeriodChange{
		"дата до 2000":          {From: date(1999, time.December, 31), Regime: models.TaxRegimeUSNIncome, RateBps: 100},
		"нулевая дата":          {Regime: models.TaxRegimeUSNIncome, RateBps: 100},
		"режим не из списка":    {From: good.From, Regime: "usn"},
		"ставка меньше нуля":    {From: good.From, Regime: models.TaxRegimeUSNIncome, RateBps: -1},
		"ставка больше 100%":    {From: good.From, Regime: models.TaxRegimeUSNIncome, RateBps: 10001},
		"минимальный налог<0":   {From: good.From, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 1500, MinTaxBps: -1},
		"минимальный налог>100": {From: good.From, Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 1500, MinTaxBps: 10001},
		"минимум у «доходов»":   {From: good.From, Regime: models.TaxRegimeUSNIncome, RateBps: 100, MinTaxBps: 100},
		"ставка у ОСНО":         {From: good.From, Regime: models.TaxRegimeOSNO, RateBps: 100},
		"минимум у ОСНО":        {From: good.From, Regime: models.TaxRegimeOSNO, MinTaxBps: 100},
	} {
		if err := clientprofile.SetPeriod(db, c.ID, bad); !errors.As(err, &inv) {
			t.Errorf("%s: ждали ErrInvalid, получили %v", name, err)
		}
	}
	if rows, _ := clientprofile.ListPeriods(db, c.ID); len(rows) != 0 {
		t.Fatalf("отказы оставили строки: %d", len(rows))
	}
	if err := clientprofile.SetPeriod(db, c.ID, good); err != nil {
		t.Fatal(err)
	}
	// тот же день: период заменяется, а не дублируется; статус НДС: nil и «неизвестно» дают пусто
	again := good
	again.RateBps = 1000
	again.VAT = &clientprofile.VATChange{Payer: true}
	if err := clientprofile.SetPeriod(db, c.ID, again); err != nil {
		t.Fatal(err)
	}
	rows, err := clientprofile.ListPeriods(db, c.ID)
	if err != nil || len(rows) != 1 || rows[0].RateBps != 1000 || rows[0].VATPayer == nil || !*rows[0].VATPayer {
		t.Fatalf("повторная запись: %+v %v", rows, err)
	}
	again.VAT = &clientprofile.VATChange{Unknown: true}
	if err := clientprofile.SetPeriod(db, c.ID, again); err != nil {
		t.Fatal(err)
	}
	rows, _ = clientprofile.ListPeriods(db, c.ID)
	if rows[0].VATPayer != nil {
		t.Errorf("«неизвестно» должно дать пусто: %v", *rows[0].VATPayer)
	}
	again.VAT = &clientprofile.VATChange{}
	if err := clientprofile.SetPeriod(db, c.ID, again); err != nil {
		t.Fatal(err)
	}
	rows, _ = clientprofile.ListPeriods(db, c.ID)
	if rows[0].VATPayer == nil || *rows[0].VATPayer {
		t.Errorf("«не плательщик» потерян: %v", rows[0].VATPayer)
	}
	// чужой клиент
	other := testutil.CreateClient(t, db, "Клиент 2", "")
	if rows, _ := clientprofile.ListPeriods(db, other.ID); len(rows) != 0 {
		t.Error("период попал к другому клиенту")
	}
	// клиента нет
	if err := clientprofile.SetPeriod(db, uuid.UUID{1}, good); !errors.Is(err, clientprofile.ErrClientNotFound) {
		t.Errorf("неизвестный клиент: %v", err)
	}
}

func TestRemovePeriod(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	other := testutil.CreateClient(t, db, "Клиент 2", "")
	for _, id := range []uuid.UUID{c.ID, other.ID} {
		if _, err := clientprofile.Set(db, id, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncome), RateBps: intp(100)}); err != nil {
			t.Fatal(err)
		}
		if err := clientprofile.SetPeriod(db, id, clientprofile.PeriodChange{From: date(2027, time.January, 1), Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 1500, MinTaxBps: 100}); err != nil {
			t.Fatal(err)
		}
	}
	if err := clientprofile.RemovePeriod(db, c.ID, date(2027, time.January, 2)); !errors.Is(err, clientprofile.ErrPeriodNotFound) {
		t.Errorf("другая дата: %v", err)
	}
	if err := clientprofile.RemovePeriod(db, c.ID, date(2027, time.January, 1)); err != nil {
		t.Fatal(err)
	}
	if rows, _ := clientprofile.ListPeriods(db, c.ID); len(rows) != 0 {
		t.Error("период не убран")
	}
	if rows, _ := clientprofile.ListPeriods(db, other.ID); len(rows) != 1 {
		t.Error("убран период чужого клиента")
	}
}

// Правило источников: начальный период берёт статус НДС из профиля клиента, дальше свои строки; на дату действует последний период с началом не позже неё.
func TestTaxTimelineAndGetAt(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	if _, ok, err := clientprofile.TaxTimeline(db, c.ID); ok || err != nil {
		t.Fatalf("без профиля: ok=%v err=%v", ok, err)
	}
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncome), RateBps: intp(100), VAT: &clientprofile.VATChange{Payer: true}}); err != nil {
		t.Fatal(err)
	}
	if err := clientprofile.SetPeriod(db, c.ID, clientprofile.PeriodChange{From: date(2027, time.January, 1), Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 1500, MinTaxBps: 100, VAT: &clientprofile.VATChange{}}); err != nil {
		t.Fatal(err)
	}
	tl, ok, err := clientprofile.TaxTimeline(db, c.ID)
	if err != nil || !ok || len(tl) != 2 {
		t.Fatalf("история: %v %v %v", tl, ok, err)
	}
	if tl[0].Regime != models.TaxRegimeUSNIncome || tl[0].RateBps != 100 || tl[0].VATPayer == nil || !*tl[0].VATPayer {
		t.Errorf("начальный период: %+v", tl[0])
	}
	if tl[1].Regime != models.TaxRegimeUSNIncomeExpense || tl[1].RateBps != 1500 || tl[1].MinTaxBps != 100 || tl[1].VATPayer == nil || *tl[1].VATPayer {
		t.Errorf("период с даты: %+v", tl[1])
	}
	for _, c2 := range []struct {
		d       time.Time
		regime  string
		payer   bool
		payerOK bool
	}{
		{date(2026, time.December, 31), models.TaxRegimeUSNIncome, true, true},
		{date(2027, time.January, 1), models.TaxRegimeUSNIncomeExpense, false, true},
	} {
		p, err := clientprofile.GetAt(db, c.ID, c2.d)
		if err != nil {
			t.Fatal(err)
		}
		if p.TaxRegime != c2.regime || (p.VATPayer != nil) != c2.payerOK || (p.VATPayer != nil && *p.VATPayer != c2.payer) {
			t.Errorf("%s: %+v", c2.d.Format("2006-01-02"), p)
		}
	}
	// клиент без налогового профиля: налоговых полей нет
	other := testutil.CreateClient(t, db, "Клиент 2", "")
	p, err := clientprofile.GetAt(db, other.ID, date(2027, time.January, 1))
	if err != nil || p.TaxRegime != "" {
		t.Errorf("без профиля: %+v %v", p, err)
	}
}

func TestEffectiveDate(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	fallback := time.Date(2027, time.March, 5, 17, 30, 0, 0, time.UTC)
	got, err := clientprofile.EffectiveDate(db, c.ID, fallback)
	if err != nil || !got.Equal(date(2027, time.March, 5)) {
		t.Errorf("без снимков: %v %v", got, err)
	}
	for _, d := range []time.Time{date(2026, time.December, 10), date(2026, time.December, 14)} {
		if err := db.Create(&models.BalanceSnapshot{ClientID: c.ID, Date: d, BalanceKopecks: 1}).Error; err != nil {
			t.Fatal(err)
		}
	}
	got, err = clientprofile.EffectiveDate(db, c.ID, fallback)
	if err != nil || !got.Equal(date(2026, time.December, 14)) {
		t.Errorf("с снимками: %v %v", got, err)
	}
}

func objectErr(err error) bool {
	var oc tax.ObjectChangeError
	return errors.As(err, &oc)
}

func periodCount(t *testing.T, db *gorm.DB, id uuid.UUID) int64 {
	t.Helper()
	var n int64
	if err := db.Model(&models.TaxProfilePeriod{}).Where("client_id = ?", id).Count(&n).Error; err != nil {
		t.Fatal(err)
	}
	return n
}

func baseIncomeExpense(t *testing.T, db *gorm.DB, id uuid.UUID) {
	t.Helper()
	if _, err := clientprofile.Set(db, id, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncomeExpense)}); err != nil {
		t.Fatal(err)
	}
}

// Объект налогообложения один на год (НК РФ, ст. 346.14, п. 2): смена в середине года отвергается и ничего не оставляет в базе.
func TestSetPeriodRejectsAnObjectChangeInsideTheYear(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	baseIncomeExpense(t, db, c.ID)

	err := clientprofile.SetPeriod(db, c.ID, clientprofile.PeriodChange{From: date(2026, 7, 1), Regime: models.TaxRegimeUSNIncome, RateBps: 100})
	if !objectErr(err) {
		t.Fatalf("смена объекта с 1 июля: %v", err)
	}
	if periodCount(t, db, c.ID) != 0 {
		t.Error("отказ оставил период")
	}
	// с 1 января это новый налоговый период: можно
	if err := clientprofile.SetPeriod(db, c.ID, clientprofile.PeriodChange{From: date(2027, 1, 1), Regime: models.TaxRegimeUSNIncome, RateBps: 100}); err != nil {
		t.Fatalf("смена с 1 января: %v", err)
	}
	// ставка и НДС внутри года меняются свободно
	if err := clientprofile.SetPeriod(db, c.ID, clientprofile.PeriodChange{From: date(2027, 7, 1), Regime: models.TaxRegimeUSNIncome, RateBps: 300}); err != nil {
		t.Fatalf("смена ставки с 1 июля: %v", err)
	}
	// ещё одна смена объекта в 2027 году, теперь на «доходы минус расходы», отвергается, прежние периоды целы
	err = clientprofile.SetPeriod(db, c.ID, clientprofile.PeriodChange{From: date(2027, 10, 1), Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 500, MinTaxBps: 100})
	if !objectErr(err) || periodCount(t, db, c.ID) != 2 {
		t.Fatalf("возврат объекта внутри 2027: %v, периодов %d", err, periodCount(t, db, c.ID))
	}
	// режим без расчёта в середине года объектом не считается: это смена режима, по такому году расчёта нет
	if err := clientprofile.SetPeriod(db, c.ID, clientprofile.PeriodChange{From: date(2028, 5, 1), Regime: models.TaxRegimeOSNO}); err != nil {
		t.Fatalf("переход на режим без расчёта: %v", err)
	}
}

// Удаление периода с 1 января может оставить смену объекта в середине года: проверяется вся история, а не одна новая строка.
func TestRemovePeriodRejectsLeavingAnObjectChangeInsideTheYear(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	baseIncomeExpense(t, db, c.ID)
	for _, p := range []clientprofile.PeriodChange{
		{From: date(2027, 1, 1), Regime: models.TaxRegimeUSNIncome, RateBps: 100},
		{From: date(2027, 7, 1), Regime: models.TaxRegimeUSNIncome, RateBps: 300},
		{From: date(2028, 1, 1), Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 500, MinTaxBps: 100},
	} {
		if err := clientprofile.SetPeriod(db, c.ID, p); err != nil {
			t.Fatal(err)
		}
	}
	// убрав период 2027-01-01, оставим в 2027 году базовый «доходы минус расходы» и «доходы» с 1 июля
	if err := clientprofile.RemovePeriod(db, c.ID, date(2027, 1, 1)); !objectErr(err) {
		t.Fatalf("удаление: %v", err)
	}
	if periodCount(t, db, c.ID) != 3 {
		t.Errorf("отказ удалил период: осталось %d", periodCount(t, db, c.ID))
	}
	// удаление периода, после которого история остаётся допустимой, проходит
	if err := clientprofile.RemovePeriod(db, c.ID, date(2027, 7, 1)); err != nil {
		t.Fatalf("допустимое удаление: %v", err)
	}
}

// Базовый режим действует до первого периода: его смена на другой объект при периоде с 1 июля того же года — смена объекта внутри года.
func TestSetBaseRegimeBeforeAMidYearPeriodIsRejected(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	baseIncomeExpense(t, db, c.ID)
	if err := clientprofile.SetPeriod(db, c.ID, clientprofile.PeriodChange{From: date(2026, 7, 1), Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 600, MinTaxBps: 100}); err != nil {
		t.Fatal(err)
	}
	_, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncome), RateBps: intp(100)})
	if !objectErr(err) {
		t.Fatalf("смена базового режима: %v", err)
	}
	p, _ := clientprofile.Get(db, c.ID)
	if p.TaxRegime != models.TaxRegimeUSNIncomeExpense {
		t.Errorf("отказ оставил режим %q", p.TaxRegime)
	}
}

// Смена базового режима при существующих периодах: проверяется вся история.
func TestSetBaseRegimeRejectsAnObjectChangeInsideTheYear(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент 1", "")
	baseIncomeExpense(t, db, c.ID)
	if err := clientprofile.SetPeriod(db, c.ID, clientprofile.PeriodChange{From: date(2026, 1, 1), Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 600, MinTaxBps: 100}); err != nil {
		t.Fatal(err)
	}
	if err := clientprofile.SetPeriod(db, c.ID, clientprofile.PeriodChange{From: date(2026, 7, 1), Regime: models.TaxRegimeUSNIncomeExpense, RateBps: 700, MinTaxBps: 100}); err != nil {
		t.Fatal(err)
	}
	// база действует только до первого периода (до 1 января 2026), поэтому её смена на «доходы» год 2026 не затрагивает
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncome), RateBps: intp(100)}); err != nil {
		t.Fatalf("база до периодов: %v", err)
	}
	// без периода с 1 января база («доходы») действует до 1 июля 2026 и сталкивается с «доходы минус расходы» с 1 июля
	if err := clientprofile.RemovePeriod(db, c.ID, date(2026, 1, 1)); !objectErr(err) {
		t.Fatalf("удаление периода с 1 января: %v", err)
	}
	// а смена базы обратно на тот же объект, что и периоды, проходит
	if _, err := clientprofile.Set(db, c.ID, clientprofile.Change{TaxRegime: str(models.TaxRegimeUSNIncomeExpense), RateBps: intp(500), MinTaxBps: intp(100)}); err != nil {
		t.Fatalf("база того же объекта: %v", err)
	}
}
