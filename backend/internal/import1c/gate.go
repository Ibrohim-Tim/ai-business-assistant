package import1c

import (
	"bufio"
	"errors"
	"fmt"
	"os"
	"regexp"
	"strings"
)

var shaLineRE = regexp.MustCompile(`^Книга проводок: sha256 ([0-9a-f]{64})`)

// CheckGate читает отчёт сверки (backend/tools/import1c) и разрешает загрузку, только если: отчёт относится именно к этой книге (sha256),
// итог «сошлось», нет непринятых расхождений и несработавших исключений.
func CheckGate(reportPath, ledgerSHA string) error {
	f, err := os.Open(reportPath)
	if err != nil {
		return errors.New("нет отчёта сверки: сначала python3 backend/tools/import1c/import1c.py reconcile")
	}
	defer func() { _ = f.Close() }()
	var sha string
	var ok bool
	rejected, unused := 0, 0
	sc := bufio.NewScanner(f)
	sc.Buffer(make([]byte, 1<<20), 16<<20)
	for sc.Scan() {
		line := sc.Text()
		if m := shaLineRE.FindStringSubmatch(line); m != nil {
			sha = m[1]
		}
		switch {
		case strings.HasPrefix(line, "- [РАСХОЖДЕНИЕ]"):
			rejected++
		case strings.HasPrefix(line, "- [НЕ СРАБОТАЛО]"):
			unused++
		case strings.HasPrefix(line, "ИТОГ: сошлось"):
			ok = true
		}
	}
	switch {
	case sha == "":
		return errors.New("в отчёте сверки нет отпечатка книги проводок: отчёт устарел, повторите сверку")
	case sha != ledgerSHA:
		return errors.New("отчёт сверки относится к другой книге проводок: повторите разбор и сверку")
	case rejected > 0:
		return fmt.Errorf("загрузка запрещена: в отчёте сверки непринятых расхождений %d", rejected)
	case unused > 0:
		return fmt.Errorf("загрузка запрещена: в отчёте сверки несработавших исключений %d", unused)
	case !ok:
		return errors.New("загрузка запрещена: в отчёте сверки нет итога «сошлось»")
	}
	return nil
}
