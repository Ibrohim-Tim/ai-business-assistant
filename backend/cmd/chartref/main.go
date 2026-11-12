// chartref — печатает в stdout эталонные значения графиков демо-клиента (JSON): остаток на конец месяца и доходы, расходы и
// прибыль по месяцам, посчитанные прямо по строкам генератора демо-датасета (internal/demodata), без базы, сервера и
// сети. Нужен `app/integration_test/run_all.sh`: ответ `/v1/charts/series` сверяется с этими числами. Ничего не пишет и не
// читает: ни .env, ни БД.
//
//	chartref [--months N]   (по умолчанию 6)
package main

import (
	"encoding/json"
	"flag"
	"fmt"
	"os"

	"assistant-backend/internal/demodata"
)

func main() {
	months := flag.Int("months", 6, "сколько последних месяцев (1–24)")
	flag.Parse()
	if *months < 1 || *months > 24 {
		fmt.Fprintln(os.Stderr, "chartref: --months от 1 до 24")
		os.Exit(2)
	}
	out, err := json.Marshal(demodata.ChartReferenceFor(demodata.Generate(), *months))
	if err != nil {
		fmt.Fprintln(os.Stderr, "chartref: не удалось собрать JSON")
		os.Exit(1)
	}
	fmt.Println(string(out))
}
