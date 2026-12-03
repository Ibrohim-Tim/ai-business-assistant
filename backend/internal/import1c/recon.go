package import1c

import (
	"bufio"
	"os"
	"regexp"
	"strconv"
	"strings"

	"assistant-backend/internal/models"
)

// Итоги сверки журнала проводок с отчётами 1С (backend/tools/import1c, отчёт сверки): сколько значений сверено и сколько расхождений,
// по группам отчётов, и сколько расхождений разобрано вручную (принятые исключения). Загрузчик передаёт их в таблицу сведений, «Качество
// данных» показывает.

// ReconPart — итог по одной группе отчётов.
type ReconPart struct{ Compared, Discrepancies int }

// ReconSummary — итоги сверки. Found ложно, если в файле нет ни одной строки сверки.
type ReconSummary struct {
	OSV     ReconPart // оборотно-сальдовая ведомость (в том числе по контрагентам счетов 60 и 62)
	Bank    ReconPart // выписки банка
	Reports ReconPart // карточка счёта 51, анализ счетов 90 и 44
	Manual  int       // расхождений разобрано вручную (принятые исключения)
	Found   bool
}

var (
	reconLineRE   = regexp.MustCompile(`^- С\d+[а-я]? .*\(журнал и ([^)]*)\): сравнено значений (\d+), расхождений (\d+)`)
	reconManualRE = regexp.MustCompile(`^## Принятые исключения \((\d+)\)`)
)

// ReadRecon читает итоги из отчёта сверки. Отчёт уже проверил CheckGate; здесь только числа, значения из файла наружу не идут.
func ReadRecon(path string) (ReconSummary, error) {
	f, err := os.Open(path)
	if err != nil {
		return ReconSummary{}, err
	}
	defer func() { _ = f.Close() }()
	var sum ReconSummary
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 1<<20), 16<<20)
	for sc.Scan() {
		line := sc.Text()
		if m := reconLineRE.FindStringSubmatch(line); m != nil {
			compared, _ := strconv.Atoi(m[2])
			gaps, _ := strconv.Atoi(m[3])
			part := &sum.Reports
			switch {
			case strings.Contains(m[1], "ОСВ"):
				part = &sum.OSV
			case strings.Contains(m[1], "выписк"):
				part = &sum.Bank
			}
			part.Compared += compared
			part.Discrepancies += gaps
			sum.Found = true
		}
		if m := reconManualRE.FindStringSubmatch(line); m != nil {
			sum.Manual, _ = strconv.Atoi(m[1])
		}
	}
	return sum, sc.Err()
}

// ReconFacts — сведения для таблицы качества данных: по группам, где что-то сверялось, и число разобранных вручную расхождений. Count
// у сведения это сколько значений сверено, AmountKopecks сколько расхождений; у ручной проверки Count это число разобранных.
func ReconFacts(s ReconSummary) []models.DataFact {
	if !s.Found {
		return nil
	}
	var out []models.DataFact
	for _, p := range []struct {
		key  string
		part ReconPart
	}{{models.FactReconOSV, s.OSV}, {models.FactReconBank, s.Bank}, {models.FactReconReports, s.Reports}} {
		if p.part.Compared > 0 {
			out = append(out, models.DataFact{Key: p.key, Count: p.part.Compared, AmountKopecks: int64(p.part.Discrepancies)})
		}
	}
	return append(out, models.DataFact{Key: models.FactReconManual, Count: s.Manual})
}
