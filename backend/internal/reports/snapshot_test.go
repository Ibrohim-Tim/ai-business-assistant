package reports

import (
	"context"
	"database/sql"
	"errors"
	"testing"

	"gorm.io/gorm"

	"assistant-backend/internal/testutil"
)

// readSnapshot открывает read-only транзакцию REPEATABLE READ, и именно в ней выполняется fn:
// PostgreSQL сам говорит об уровне изоляции и режиме транзакции, в которой идут запросы fn.
func TestReadSnapshotRunsInRepeatableReadReadOnlyTransaction(t *testing.T) {
	db := testutil.NewDB(t)
	s := &Service{DB: db}

	got, err := readSnapshot(context.Background(), s, func(tx *Service) ([2]string, error) {
		var iso, readOnly string
		if err := tx.DB.Raw("SHOW transaction_isolation").Scan(&iso).Error; err != nil {
			return [2]string{}, err
		}
		if err := tx.DB.Raw("SHOW transaction_read_only").Scan(&readOnly).Error; err != nil {
			return [2]string{}, err
		}
		return [2]string{iso, readOnly}, nil
	})
	if err != nil {
		t.Fatal(err)
	}
	if got[0] != "repeatable read" || got[1] != "on" {
		t.Errorf("внутри readSnapshot: transaction_isolation = %q, transaction_read_only = %q; ожидались %q и %q",
			got[0], got[1], "repeatable read", "on")
	}

	// Контроль: вне readSnapshot та же база работает иначе, значит, тест различает режимы.
	var iso, readOnly string
	db.Raw("SHOW transaction_isolation").Scan(&iso)
	db.Raw("SHOW transaction_read_only").Scan(&readOnly)
	if iso == "repeatable read" || readOnly == "on" {
		t.Errorf("вне readSnapshot: transaction_isolation = %q, transaction_read_only = %q; тест не отличал бы режимы", iso, readOnly)
	}
}

// При ошибке fn наружу уходит нулевое значение, а не то, что fn успел вернуть вместе с ошибкой.
func TestReadSnapshotReturnsZeroValueOnError(t *testing.T) {
	db := testutil.NewDB(t)
	s := &Service{DB: db}
	boom := errors.New("fn failed")

	got, err := readSnapshot(context.Background(), s, func(*Service) (int, error) { return 42, boom })
	if !errors.Is(err, boom) {
		t.Errorf("ошибка %v, ожидалась исходная", err)
	}
	if got != 0 {
		t.Errorf("при ошибке получено %d, ожидалось нулевое значение 0", got)
	}

	rep, err := readSnapshot(context.Background(), s, func(*Service) (ExpensesReport, error) {
		return ExpensesReport{TotalKopecks: new(int64)}, boom
	})
	if !errors.Is(err, boom) || rep.TotalKopecks != nil {
		t.Errorf("отчёт при ошибке: %+v, %v; ожидались пустой отчёт и исходная ошибка", rep, err)
	}
}

// Expenses и Profit читают всё через транзакцию readSnapshot. GORM-callback на запросы (Query, Row, Raw)
// смотрит, через что идёт запрос: внутри транзакции Statement.ConnPool это *sql.Tx, вне неё пул (*sql.DB).
// Raw(...).Scan и Model(...).Scan идут через Rows, то есть через Row-callback.
func TestExpensesAndProfitQueryOnlyThroughTheTransaction(t *testing.T) {
	db, clientID, _ := seedDemo(t)

	var inTx, viaPool int
	record := func(g *gorm.DB) {
		if _, ok := g.Statement.ConnPool.(*sql.Tx); ok {
			inTx++
		} else {
			viaPool++
		}
	}
	const name = "test:conn_pool"
	for kind, register := range map[string]func(string, func(*gorm.DB)) error{
		"query": db.Callback().Query().Register,
		"row":   db.Callback().Row().Register,
		"raw":   db.Callback().Raw().Register,
	} {
		if err := register(name, record); err != nil {
			t.Fatalf("callback %s: %v", kind, err)
		}
	}
	// Callback живёт в gorm.DB этого теста (testutil.NewDB создаёт его заново), снимать его не нужно.

	ctx := context.Background()
	s := &Service{DB: db}

	// Контроль: запрос вне транзакции callback видит как запрос через пул, иначе тест ничего бы не доказывал.
	if _, _, err := s.AsOf(ctx, clientID); err != nil {
		t.Fatal(err)
	}
	if viaPool == 0 {
		t.Fatal("callback не отличает запрос через пул от запроса в транзакции")
	}

	for label, call := range map[string]func() error{
		"Expenses": func() error { _, err := s.Expenses(ctx, clientID, "this_month"); return err },
		"Profit":   func() error { _, err := s.Profit(ctx, clientID, "this_month"); return err },
	} {
		inTx, viaPool = 0, 0
		if err := call(); err != nil {
			t.Fatalf("%s: %v", label, err)
		}
		if viaPool != 0 {
			t.Errorf("%s: %d запросов прошли мимо транзакции (через пул)", label, viaPool)
		}
		if inTx == 0 {
			t.Errorf("%s: ни одного запроса внутри транзакции", label)
		}
	}
}
