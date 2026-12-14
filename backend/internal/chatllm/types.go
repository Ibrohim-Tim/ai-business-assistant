// Package chatllm — чат «ИИ» со свободными вопросами: планировщик (модель выбирает инструменты только для чтения JSON-ом из закрытого
// списка), исполнитель (код считает по существующим отчётам), составитель (модель описывает результат) и проверка текста модели
// (каждое число, дата и имя обязаны следовать из результатов инструментов). Модель ничего не считает и ничего не меняет.
//
// Режимы данных (LLM_DATA_MODE): planner — модели уходят только вопрос и закрытый каталог, результаты инструментов не уходят;
// full — модель получает результаты инструментов с токенами вместо имён контрагентов. Текст вопроса и ответов в журнал не пишется.
package chatllm

import (
	"context"
	"encoding/json"
	"time"

	"github.com/google/uuid"

	"assistant-backend/internal/chat"
)

// Item — строка списка в блоке ответа: настоящее имя, готовые подробности и сумма.
type Item struct {
	Name   string `json:"name"`
	Detail string `json:"detail"`
	Amount string `json:"amount"`
}

// ChartBlock — график в ответе: данные ряда как у GET /v1/charts/series, подпись и текст для чтения вслух строит код.
type ChartBlock struct {
	Metric  string            `json:"metric"`
	Params  map[string]string `json:"params,omitempty"`
	Data    json.RawMessage   `json:"data"`
	Caption string            `json:"caption"`
	Spoken  string            `json:"spoken"`
}

// Block — блок ответа для экрана. Всё содержимое строит код: настоящие имена, суммы, даты.
type Block struct {
	Tool  string      `json:"tool,omitempty"`
	Type  string      `json:"type"` // headline, notes, items, chart
	Label string      `json:"label,omitempty"`
	Value string      `json:"value,omitempty"`
	Notes []string    `json:"notes,omitempty"`
	Items []Item      `json:"items,omitempty"`
	Chart *ChartBlock `json:"chart,omitempty"`
}

// Output — результат одного инструмента. Blocks видит пользователь (настоящие имена), Lines видит только модель в режиме full
// (те же тексты, имена контрагентов заменены токенами).
type Output struct {
	Tool        string
	Title       string
	Disclaimer  string
	Blocks      []Block
	Lines       []string
	AsOf        *time.Time
	DataLine    string
	Stale       bool
	Empty       bool   // данных нет или список пуст: Message объясняет
	Message     string // текст «данных нет», пустого списка или неизвестной статьи
	Suggestions []chat.Chip
}

// PeriodArg — период в аргументах инструмента: `period` (this_month, last_month) либо `month` (1–12) и необязательный `year`.
// Год принимается, только если его четыре цифры названы в вопросе или в контексте; иначе код берёт ближайший подходящий месяц.
type PeriodArg struct {
	Period string `json:"period,omitempty"`
	Month  int    `json:"month,omitempty"`
	Year   int    `json:"year,omitempty"`
}

// Args — аргументы инструментов; у каждого инструмента допустима своя часть (tools.go), остальные поля обязаны быть пустыми.
type Args struct {
	PeriodArg
	Horizon  int        `json:"horizon,omitempty"`
	Scenario string     `json:"scenario,omitempty"`
	Months   int        `json:"months,omitempty"`   // get_balance_series, get_cashflow, show_chart: 1–24
	Top      int        `json:"top,omitempty"`      // show_chart expenses_by_category: 1–10
	Category string     `json:"category,omitempty"` // get_expenses: название статьи из данных клиента
	Focus    string     `json:"focus,omitempty"`    // get_receivables: all|overdue; get_payables: all|overdue|due_week
	Metric   string     `json:"metric,omitempty"`   // compare_periods: expenses|income|profit; show_chart: метрика графика
	Bucket   string     `json:"bucket,omitempty"`   // show_chart receivables_debtors
	A        *PeriodArg `json:"a,omitempty"`        // compare_periods
	B        *PeriodArg `json:"b,omitempty"`        // compare_periods
}

// Call — вызов инструмента.
type Call struct {
	Tool string `json:"tool"`
	Args Args   `json:"args"`
}

// ChatMessage — сообщение реестра, допущенное в чат как факт (признак Chat записи): готовый текст сервера без имён контрагентов.
// Чат показывает его слово в слово; модель текст не переписывает, числа в её тексте проверяются по этим же строкам.
type ChatMessage struct {
	ID         string
	Importance string
	Text       string
}

// MessageSource отдаёт сработавшие сообщения клиента, допущенные в чат. Реализация живёт вне пакета (реестру нужны база и отчёты).
type MessageSource interface {
	ChatMessages(ctx context.Context, clientID uuid.UUID) ([]ChatMessage, error)
}
