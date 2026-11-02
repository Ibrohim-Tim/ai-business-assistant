package accounts

import (
	"fmt"
	"io"
	"strings"
	"text/tabwriter"
	"time"
	"unicode"
)

// Sanitize готовит значение из базы к печати в терминал: всё, что не печатается (управляющие символы, перевод
// строки и табуляция, невидимые символы форматирования вроде U+202E и U+200B, нестандартные пробелы),
// заменяется на «·»; пустое значение — «—».
func Sanitize(s string) string {
	var b strings.Builder
	for _, r := range s {
		if unicode.IsPrint(r) {
			b.WriteRune(r)
		} else {
			b.WriteRune('·')
		}
	}
	out := strings.TrimSpace(b.String())
	if out == "" {
		return "—"
	}
	return out
}

// FormatTime печатает момент в UTC с точностью до минуты; все заголовки со временем помечены UTC.
func FormatTime(t time.Time) string { return t.UTC().Format("2006-01-02 15:04") }

func formatTimePtr(t *time.Time) string {
	if t == nil {
		return "—"
	}
	return FormatTime(*t)
}

func newTable(w io.Writer) *tabwriter.Writer { return tabwriter.NewWriter(w, 0, 0, 2, ' ', 0) }

// PrintTokens печатает таблицу токенов; withClient добавляет столбец клиента (список по всем клиентам).
func PrintTokens(w io.Writer, rows []TokenRow, withClient bool) {
	if len(rows) == 0 {
		fmt.Fprintln(w, "Токенов нет.")
		return
	}
	t := newTable(w)
	header := []string{"ID"}
	if withClient {
		header = append(header, "КЛИЕНТ")
	}
	header = append(header, "РОЛЬ", "УСТРОЙСТВО", "СОЗДАН (UTC)", "ПОСЛЕДНЕЕ ИСПОЛЬЗОВАНИЕ (UTC, точность до суток)", "СРОК ДО (UTC)", "СТАТУС")
	fmt.Fprintln(t, strings.Join(header, "\t"))
	for _, r := range rows {
		cells := []string{r.ID.String()}
		if withClient {
			cells = append(cells, Sanitize(r.ClientName))
		}
		cells = append(cells, Sanitize(r.Label), Sanitize(r.DeviceLabel), FormatTime(r.CreatedAt), formatTimePtr(r.LastUsedAt),
			FormatTime(r.ExpiresAt), r.Status())
		fmt.Fprintln(t, strings.Join(cells, "\t"))
	}
	t.Flush()
}

// PrintCodes печатает таблицу действующих неиспользованных кодов.
func PrintCodes(w io.Writer, rows []CodeRow, withClient bool) {
	if len(rows) == 0 {
		fmt.Fprintln(w, "Действующих неиспользованных кодов нет.")
		return
	}
	t := newTable(w)
	header := []string{"ID"}
	if withClient {
		header = append(header, "КЛИЕНТ")
	}
	header = append(header, "РОЛЬ", "СОЗДАН (UTC)", "ДЕЙСТВУЕТ ДО (UTC)")
	fmt.Fprintln(t, strings.Join(header, "\t"))
	for _, r := range rows {
		cells := []string{r.ID.String()}
		if withClient {
			cells = append(cells, Sanitize(r.ClientName))
		}
		cells = append(cells, Sanitize(r.Label), FormatTime(r.CreatedAt), FormatTime(r.ExpiresAt))
		fmt.Fprintln(t, strings.Join(cells, "\t"))
	}
	t.Flush()
}

func describeToken(r TokenRow) string {
	return fmt.Sprintf("id=%s, клиент %q, роль %q, устройство %q", r.ID, Sanitize(r.ClientName), Sanitize(r.Label), Sanitize(r.DeviceLabel))
}

// PrintTokenRevocation печатает итог отзыва одного токена.
func PrintTokenRevocation(w io.Writer, o TokenOutcome, r TokenRow) {
	switch o {
	case TokenRevoked:
		fmt.Fprintf(w, "Токен отозван: %s.\n", describeToken(r))
	case TokenAlreadyRevoked:
		fmt.Fprintf(w, "Токен уже отозван (%s UTC): %s. Ничего не изменено.\n", formatTimePtr(r.RevokedAt), describeToken(r))
	case TokenExpired:
		fmt.Fprintf(w, "Токен уже истёк (срок до %s UTC): %s. Ничего не изменено.\n", FormatTime(r.ExpiresAt), describeToken(r))
	default:
		fmt.Fprintln(w, "Токен с таким id не найден. Ничего не изменено.")
	}
}

func describeCode(r CodeRow) string {
	return fmt.Sprintf("id=%s, клиент %q, роль %q", r.ID, Sanitize(r.ClientName), Sanitize(r.Label))
}

// PrintCodeRevocation печатает итог отзыва кода.
func PrintCodeRevocation(w io.Writer, o CodeOutcome, r CodeRow) {
	switch o {
	case CodeRevoked:
		fmt.Fprintf(w, "Код отозван: %s, действовал до %s UTC.\n", describeCode(r), FormatTime(r.ExpiresAt))
	case CodeUsed:
		fmt.Fprintf(w, "Код уже использован: %s. Отзывайте токен (tokens list, tokens revoke <id>). Ничего не изменено.\n", describeCode(r))
	case CodeAlreadyRevoked:
		fmt.Fprintf(w, "Код уже отозван: %s. Ничего не изменено.\n", describeCode(r))
	case CodeExpired:
		fmt.Fprintf(w, "Код уже истёк (срок до %s UTC): %s. Ничего не изменено.\n", FormatTime(r.ExpiresAt), describeCode(r))
	default:
		fmt.Fprintln(w, "Код с таким id не найден. Ничего не изменено.")
	}
}

// PrintRevokeAllPlan печатает, что будет отозвано, и как подтвердить.
func PrintRevokeAllPlan(w io.Writer, p RevokeAllPlan) {
	fmt.Fprintf(w, "Клиент %q: активных токенов %d.\n", Sanitize(p.ClientName), p.Active)
	fmt.Fprintln(w, "Для отзыва всех добавьте --confirm-name с точным именем клиента (регистр и пробелы значимы).")
}
