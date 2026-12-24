package loadclient_test

import (
	"testing"
	"time"

	"assistant-backend/internal/loadclient"
	"assistant-backend/internal/storesales"
)

func sl(d int, rev int64) storesales.Line {
	return storesales.Line{Day: jday(d), QtyMilli: 1000, RevenueKopecks: rev, CostKopecks: rev / 2, HasCost: true}
}

func doc(d int, kop int64) loadclient.LedgerDoc {
	return loadclient.LedgerDoc{Day: jday(d), AmountKopecks: kop}
}

func TestSuggestFindsLinesWithAMatchingDocumentWithinADay(t *testing.T) {
	lines := []storesales.Line{sl(5, 6_000_000), sl(8, 6_000_000), sl(9, 6_000_001), sl(12, 6_000_000), sl(14, 4_999_999), sl(14, 100)}
	docs := []loadclient.LedgerDoc{doc(5, 6_000_000), doc(9, 6_000_000), doc(14, 4_999_999), doc(20, 6_000_000)}
	got := loadclient.SuggestExclusions(lines, docs, loadclient.DefaultWholesaleMinKopecks, nil)
	// день 5: тот же день; день 8: документа 9-го числа нет (его берёт строка с другой суммой не может); день 12 и 14: нет документа / ниже порога
	if len(got) != 2 || !got[0].Day.Equal(jday(5)) || !got[0].DocDay.Equal(jday(5)) || !got[1].Day.Equal(jday(8)) || !got[1].DocDay.Equal(jday(9)) {
		t.Fatalf("кандидаты: %+v", got)
	}
}

func TestSuggestOneDocumentServesOneLineAndPrefersTheSameDay(t *testing.T) {
	lines := []storesales.Line{sl(5, 6_000_000), sl(6, 6_000_000)}
	got := loadclient.SuggestExclusions(lines, []loadclient.LedgerDoc{doc(6, 6_000_000)}, 1, nil)
	if len(got) != 1 || !got[0].Day.Equal(jday(5)) {
		t.Fatalf("единственный документ достаётся первой по дням строке: %+v", got)
	}
	got = loadclient.SuggestExclusions(lines, []loadclient.LedgerDoc{doc(5, 6_000_000), doc(6, 6_000_000)}, 1, nil)
	if len(got) != 2 || !got[0].DocDay.Equal(jday(5)) || !got[1].DocDay.Equal(jday(6)) {
		t.Fatalf("два документа двум строкам по своим дням: %+v", got)
	}
	got = loadclient.SuggestExclusions([]storesales.Line{sl(6, 6_000_000)}, []loadclient.LedgerDoc{doc(5, 6_000_000), doc(6, 6_000_000)}, 1, nil)
	if len(got) != 1 || !got[0].DocDay.Equal(jday(6)) {
		t.Fatalf("документ того же дня предпочитается: %+v", got)
	}
}

func TestSuggestWindowAndThresholdBoundaries(t *testing.T) {
	line := []storesales.Line{sl(10, 5_000_000)}
	if got := loadclient.SuggestExclusions(line, []loadclient.LedgerDoc{doc(11, 5_000_000)}, 5_000_000, nil); len(got) != 1 {
		t.Errorf("сутки вперёд и порог ровно по сумме: %+v", got)
	}
	if got := loadclient.SuggestExclusions(line, []loadclient.LedgerDoc{doc(9, 5_000_000)}, 5_000_000, nil); len(got) != 1 {
		t.Errorf("сутки назад: %+v", got)
	}
	if got := loadclient.SuggestExclusions(line, []loadclient.LedgerDoc{doc(12, 5_000_000)}, 5_000_000, nil); len(got) != 0 {
		t.Errorf("двое суток это уже не то: %+v", got)
	}
	if got := loadclient.SuggestExclusions(line, []loadclient.LedgerDoc{doc(10, 5_000_000)}, 5_000_001, nil); len(got) != 0 {
		t.Errorf("ниже порога: %+v", got)
	}
	if got := loadclient.SuggestExclusions(line, []loadclient.LedgerDoc{doc(10, 5_000_001)}, 5_000_000, nil); len(got) != 0 {
		t.Errorf("сумма до копейки: %+v", got)
	}
	if got := loadclient.SuggestExclusions(line, []loadclient.LedgerDoc{doc(10, 5_000_000)}, 0, nil); len(got) != 1 {
		t.Errorf("порог не меньше копейки, строка проходит: %+v", got)
	}
}

func TestSuggestSkipsKnownRecordsAndMarksAmbiguousPlaces(t *testing.T) {
	lines := []storesales.Line{sl(5, 6_000_000), sl(5, 6_000_000), sl(7, 7_000_000)}
	docs := []loadclient.LedgerDoc{doc(5, 6_000_000), doc(5, 6_000_000), doc(7, 7_000_000)}
	got := loadclient.SuggestExclusions(lines, docs, 1, nil)
	if len(got) != 2 || got[0].SameDayLines != 2 || got[1].SameDayLines != 1 {
		t.Fatalf("две одинаковые строки дня это одно неоднозначное место: %+v", got)
	}
	known := []loadclient.SalesExclusionRule{{Day: jday(7), AmountKopecks: 7_000_000}}
	got = loadclient.SuggestExclusions(lines, docs, 1, known)
	if len(got) != 1 || !got[0].Day.Equal(jday(5)) {
		t.Fatalf("запись, уже стоящая в списке, не предлагается: %+v", got)
	}
	if len(loadclient.SuggestExclusions(nil, docs, 1, nil)) != 0 || len(loadclient.SuggestExclusions(lines, nil, 1, nil)) != 0 {
		t.Error("без строк или без документов кандидатов нет")
	}
}

func TestSuggestDoesNotChangeItsInput(t *testing.T) {
	lines := []storesales.Line{sl(9, 6_000_000), sl(5, 6_000_000)}
	docs := []loadclient.LedgerDoc{doc(5, 6_000_000), doc(9, 6_000_000)}
	_ = loadclient.SuggestExclusions(lines, docs, 1, nil)
	if !lines[0].Day.Equal(jday(9)) || !lines[1].Day.Equal(jday(5)) {
		t.Error("входной список строк не должен переупорядочиваться")
	}
	if !docs[0].Day.Equal(time.Date(2026, 3, 5, 0, 0, 0, 0, time.UTC)) {
		t.Error("документы не меняются")
	}
}
