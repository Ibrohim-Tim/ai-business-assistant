// Package import1c — Go-часть импорта тестовых данных 1С (docs/import-1c.md): читает нормализованную книгу проводок (ledger.jsonl, её пишет
// backend/tools/import1c), считает из неё показатели приложения (остаток по дням, доходы и расходы кассовым методом, долги по FIFO, сроки),
// пишет их в отдельную пилотную базу и сверяет базу с книгой независимым пересчётом.
//
// Набор неполный: прибыль и расходы не отражают реальный бизнес; набор нужен для проверки механики приложения.
//
// Пакет не знает ни одного реального названия: контрагенты в базу уходят только псевдонимами, названия контрагентов и ФИО не пишутся ни в
// отчёты, ни в журнал.
package import1c

import (
	"bufio"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"os"
	"regexp"
	"strings"
	"time"
)

// Классы счёта в книге (поле dt_kind и kt_kind).
const (
	KindBalance    = "balance"
	KindOffBalance = "offbalance"
	KindOpening    = "opening"
	KindEmpty      = "empty"
	KindUnparsed   = "unparsed"
)

// Entry — одна проводка книги. Поля и их имена совпадают с ledger.jsonl.
type Entry struct {
	Seq    int        `json:"seq"`
	N      *string    `json:"n"`
	Date   string     `json:"date"`
	Doc    *string    `json:"doc"`
	Dt     *string    `json:"dt"`
	Kt     *string    `json:"kt"`
	DtKind string     `json:"dt_kind"`
	KtKind string     `json:"kt_kind"`
	Amount *int64     `json:"amount"`
	SubDt  *string    `json:"sub_dt"`
	SubKt  *string    `json:"sub_kt"`
	SDt    [3]*string `json:"s_dt"`
	SKt    [3]*string `json:"s_kt"`
	QtyDt  *string    `json:"qty_dt"`
	QtyKt  *string    `json:"qty_kt"`
	Note   *string    `json:"note"`

	Day time.Time `json:"-"` // дата проводки (без времени, UTC), заполняет ReadLedger
}

var accountRE = regexp.MustCompile(`^(\d{2})(?:\.|$)`)

// FirstLevel — счёт первого уровня («62.Р» это «62»); пусто для забалансовых, 000 и пустых сторон.
func FirstLevel(code *string, kind string) string {
	if code == nil || kind != KindBalance {
		return ""
	}
	if m := accountRE.FindStringSubmatch(*code); m != nil {
		return m[1]
	}
	return ""
}

// DtAcc и KtAcc — счета первого уровня сторон проводки.
func (e Entry) DtAcc() string { return FirstLevel(e.Dt, e.DtKind) }
func (e Entry) KtAcc() string { return FirstLevel(e.Kt, e.KtKind) }

// DtCode и KtCode — полный код счёта («60.01») или пустая строка.
func (e Entry) DtCode() string { return deref(e.Dt) }
func (e Entry) KtCode() string { return deref(e.Kt) }

// Amt — сумма в копейках, 0 у строки без суммы.
func (e Entry) Amt() int64 {
	if e.Amount == nil {
		return 0
	}
	return *e.Amount
}

func deref(s *string) string {
	if s == nil {
		return ""
	}
	return *s
}

// Sub возвращает i-е субконто стороны ("d" или "k") или пустую строку.
func (e Entry) Sub(side byte, i int) string {
	if side == 'd' {
		return deref(e.SDt[i])
	}
	return deref(e.SKt[i])
}

// NormName — ключ имени контрагента или статьи: без кавычек, пробелов и регистра, ё как е.
func NormName(s string) string {
	var b strings.Builder
	for _, r := range strings.ToLower(s) {
		switch r {
		case '«', '»', '“', '”', '"', '\'', ' ', '\t', '\n', '\u00a0', '\u202f':
			continue
		case 'ё':
			r = 'е'
		}
		b.WriteRune(r)
	}
	return b.String()
}

// ReadLedger читает книгу проводок и возвращает её sha256 (по байтам файла).
func ReadLedger(path string) ([]Entry, string, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, "", fmt.Errorf("книга проводок не открывается")
	}
	defer func() { _ = f.Close() }()
	h := sha256.New()
	entries, err := ParseLedger(io.TeeReader(f, h))
	if err != nil {
		return nil, "", err
	}
	return entries, hex.EncodeToString(h.Sum(nil)), nil
}

// ParseLedger читает JSON-строки книги. Ошибка называет номер строки, но не показывает её содержимое.
func ParseLedger(r io.Reader) ([]Entry, error) {
	sc := bufio.NewScanner(r)
	sc.Buffer(make([]byte, 1<<20), 16<<20)
	var out []Entry
	line := 0
	for sc.Scan() {
		line++
		if strings.TrimSpace(sc.Text()) == "" {
			continue
		}
		var e Entry
		if err := json.Unmarshal(sc.Bytes(), &e); err != nil {
			return nil, fmt.Errorf("книга проводок: строка %d не разобрана", line)
		}
		d, err := time.Parse("2006-01-02", e.Date)
		if err != nil {
			return nil, fmt.Errorf("книга проводок: строка %d: неверная дата", line)
		}
		e.Day = d
		switch e.DtKind {
		case KindBalance, KindOffBalance, KindOpening, KindEmpty:
		default:
			return nil, fmt.Errorf("книга проводок: строка %d: класс счёта Дт %q не допускается", line, e.DtKind)
		}
		switch e.KtKind {
		case KindBalance, KindOffBalance, KindOpening, KindEmpty:
		default:
			return nil, fmt.Errorf("книга проводок: строка %d: класс счёта Кт %q не допускается", line, e.KtKind)
		}
		out = append(out, e)
	}
	if err := sc.Err(); err != nil {
		return nil, fmt.Errorf("книга проводок: чтение прервано")
	}
	return out, nil
}
