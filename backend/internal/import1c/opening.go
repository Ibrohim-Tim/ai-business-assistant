package import1c

import (
	"bytes"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"time"
)

// Opening — начальные остатки денежных счетов на первый день окна (из оборотно-сальдовой ведомости клиента): касса 50, расчётный счёт 51 и деньги в
// пути 57. Нужны клиенту, чья книга проводок начинается с первого дня года без проводок по счёту 000 (остатки на начало в журнал не попадают).
// Остаток приложения 51+57 и касса 50 стартуют с этих значений, а не с нуля. Файл вне репозитория: `{"version":1,"date":"ГГГГ-ММ-ДД","balances":{"50":копейки,...}}`.
type Opening struct {
	Date                         time.Time
	Cash50, Account51, Transit57 int64
	SHA                          string // sha256 файла: загрузка с другим файлом это новая загрузка
}

// Money — начальный остаток приложения: расчётный счёт плюс деньги в пути.
func (o *Opening) Money() int64 { return o.Account51 + o.Transit57 }

// ErrOpening — начальные остатки не прошли проверку (текст без значений).
var ErrOpening = errors.New("начальные остатки заданы неверно")

// ReadOpening читает и проверяет файл начальных остатков: версия 1, дата, только счета 50, 51 и 57, суммы в копейках не меньше нуля.
func ReadOpening(path string) (*Opening, error) {
	raw, err := os.ReadFile(path)
	if err != nil {
		return nil, fmt.Errorf("%w: файл не открывается", ErrOpening)
	}
	var f struct {
		Version  int              `json:"version"`
		Date     string           `json:"date"`
		Balances map[string]int64 `json:"balances"`
	}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&f); err != nil {
		return nil, fmt.Errorf("%w: файл не разобран", ErrOpening)
	}
	if f.Version != 1 {
		return nil, fmt.Errorf("%w: версия файла должна быть 1", ErrOpening)
	}
	d, err := time.Parse("2006-01-02", f.Date)
	if err != nil {
		return nil, fmt.Errorf("%w: нужна дата ГГГГ-ММ-ДД", ErrOpening)
	}
	o := &Opening{Date: d}
	for acc, v := range f.Balances {
		if v < 0 {
			return nil, fmt.Errorf("%w: сальдо счёта %s отрицательное", ErrOpening, acc)
		}
		switch acc {
		case "50":
			o.Cash50 = v
		case "51":
			o.Account51 = v
		case "57":
			o.Transit57 = v
		default:
			return nil, fmt.Errorf("%w: счёт %s не поддерживается (только 50, 51 и 57)", ErrOpening, acc)
		}
	}
	sum := sha256.Sum256(raw)
	o.SHA = hex.EncodeToString(sum[:])
	return o, nil
}

// CombineSHA — отпечаток «правила клиента плюс начальные остатки» для записи загрузки: без начальных остатков равен отпечатку правил, поэтому
// загрузки клиентов без файла остатков не меняются.
func CombineSHA(rules string, o *Opening) string {
	if o == nil {
		return rules
	}
	sum := sha256.Sum256([]byte(rules + "|opening:" + o.SHA))
	return hex.EncodeToString(sum[:])
}
