package import1c

import (
	"os"
	"path/filepath"
	"testing"

	"assistant-backend/internal/models"
)

// Отчёт сверки выдуманный: числа и названия групп как в настоящем формате, без данных клиента.
const reconSample = `# Сверка журнала проводок с отчётами 1С

Книга проводок: sha256 0000000000000000000000000000000000000000000000000000000000000000, строк 10

- С1 остатки и обороты по счетам (журнал и ОСВ): сравнено значений 216, расхождений 25
- С2а счёт 51 по месяцам (журнал и карточка 51): сравнено значений 48, расхождений 0
- С2б счёт 51 по месяцам (журнал и выписки): сравнено значений 48, расхождений 3
- С3 счёт 90 по корр. счетам (журнал и анализ 90): сравнено значений 34, расхождений 1
- С5 счета 60 и 62 по контрагентам (журнал и ОСВ 60, 62; контрагенты псевдонимами): сравнено значений 1740, расхождений 6

## Принятые исключения (34)
- [ИСКЛЮЧЕНИЕ] С1 | 41 | 2023 | начало | 3261.00 ₽ | причина: выдуманная
ИТОГ: сошлось
`

func writeRecon(t *testing.T, text string) string {
	t.Helper()
	p := filepath.Join(t.TempDir(), "recon.md")
	if err := os.WriteFile(p, []byte(text), 0o600); err != nil {
		t.Fatal(err)
	}
	return p
}

func TestReadReconGroupsReportsAndCountsManualReview(t *testing.T) {
	s, err := ReadRecon(writeRecon(t, reconSample))
	if err != nil {
		t.Fatal(err)
	}
	if s.OSV != (ReconPart{1956, 31}) || s.Bank != (ReconPart{48, 3}) || s.Reports != (ReconPart{82, 1}) || s.Manual != 34 || !s.Found {
		t.Errorf("итоги: %+v", s)
	}
	facts := map[string]models.DataFact{}
	for _, f := range ReconFacts(s) {
		facts[f.Key] = f
	}
	if f := facts[models.FactReconOSV]; f.Count != 1956 || f.AmountKopecks != 31 {
		t.Errorf("ОСВ: %+v", f)
	}
	if f := facts[models.FactReconBank]; f.Count != 48 || f.AmountKopecks != 3 {
		t.Errorf("выписки: %+v", f)
	}
	if f := facts[models.FactReconReports]; f.Count != 82 || f.AmountKopecks != 1 {
		t.Errorf("карточка и анализ: %+v", f)
	}
	if f := facts[models.FactReconManual]; f.Count != 34 {
		t.Errorf("вручную: %+v", f)
	}
	if len(facts) != 4 {
		t.Errorf("сведений %d", len(facts))
	}
}

func TestReconWithoutLinesGivesNoFactsAndMissingFileIsAnError(t *testing.T) {
	s, err := ReadRecon(writeRecon(t, "# пусто\n"))
	if err != nil || s.Found || len(ReconFacts(s)) != 0 {
		t.Errorf("пустой отчёт: %+v %v", s, err)
	}
	if _, err := ReadRecon(filepath.Join(t.TempDir(), "нет.md")); err == nil {
		t.Error("нет файла: ожидалась ошибка")
	}
	// группа без сверенных значений сведения не даёт
	s, _ = ReadRecon(writeRecon(t, "- С2б счёт 51 (журнал и выписки): сравнено значений 0, расхождений 0\n- С1 x (журнал и ОСВ): сравнено значений 5, расхождений 0\n"))
	got := ReconFacts(s)
	if len(got) != 2 || got[0].Key != models.FactReconOSV || got[1].Key != models.FactReconManual {
		t.Errorf("сведения: %+v", got)
	}
}
