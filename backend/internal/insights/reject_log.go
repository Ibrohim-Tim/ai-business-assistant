package insights

import (
	"context"
	"fmt"
	"log"
	"sort"
	"sync"
)

// knownRejections — закрытый список причин отказа проверки ответа модели (константы Rejection из llm.go). В журнал
// попадают только они, поэтому в строке не может оказаться ни текст ответа модели, ни вопрос, ни суммы, ни имена.
var knownRejections = map[Rejection]bool{
	RejectEmpty: true, RejectUnbalanced: true, RejectUnknownPlaceholder: true, RejectForbiddenChars: true,
	RejectDigits: true, RejectLatin: true, RejectNumeral: true, RejectDirection: true, RejectMissingAnchor: true,
	RejectForbiddenWord: true, RejectMissingPlaceholder: true, RejectTooLong: true, RejectStutter: true,
	RejectDoubledUnit: true, RejectAdvice: true,
}

// rejectOther — причина, которой нет в закрытом списке (недостижимо: ValidateOutput возвращает только Rejection из списка).
const rejectOther Rejection = "other"

type rejectLogKey struct{}

// RejectLog считает причины отказов проверки ответа модели за один запрос; в конце запроса Flush пишет их в журнал
// сервера. Живёт в контексте запроса, поэтому Narrator (общий на все запросы) счёт между запросами не смешивает.
type RejectLog struct {
	mu     sync.Mutex
	counts map[Rejection]int
}

// WithRejectLog возвращает контекст со счётчиком отказов и сам счётчик.
func WithRejectLog(ctx context.Context) (context.Context, *RejectLog) {
	l := &RejectLog{counts: map[Rejection]int{}}
	return context.WithValue(ctx, rejectLogKey{}, l), l
}

// recordRejection добавляет отказ в счётчик запроса; без счётчика в контексте ничего не делает.
func recordRejection(ctx context.Context, r Rejection) {
	l, ok := ctx.Value(rejectLogKey{}).(*RejectLog)
	if !ok {
		return
	}
	if !knownRejections[r] {
		r = rejectOther
	}
	l.mu.Lock()
	l.counts[r]++
	l.mu.Unlock()
}

// Lines — строки журнала `llm_reject reason=<ключ> count=<n>`, по одной на причину, в порядке названий.
func (l *RejectLog) Lines() []string {
	l.mu.Lock()
	defer l.mu.Unlock()
	reasons := make([]string, 0, len(l.counts))
	for r := range l.counts {
		reasons = append(reasons, string(r))
	}
	sort.Strings(reasons)
	lines := make([]string, 0, len(reasons))
	for _, r := range reasons {
		lines = append(lines, fmt.Sprintf("llm_reject reason=%s count=%d", r, l.counts[Rejection(r)]))
	}
	return lines
}

// Flush пишет строки в журнал сервера; без отказов ничего не пишет.
func (l *RejectLog) Flush() {
	for _, line := range l.Lines() {
		log.Print(line)
	}
}
