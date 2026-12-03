package control

import (
	"database/sql"
	"errors"
)

// ErrNotFound — находки с таким ключом у клиента нет.
var ErrNotFound = errors.New("control: находка не найдена")

var readOnlySnapshot = &sql.TxOptions{Isolation: sql.LevelRepeatableRead, ReadOnly: true}
