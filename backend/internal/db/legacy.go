package db

import (
	"fmt"

	"gorm.io/gorm"
)

// ВРЕМЕННО: перенос со старой схемы входа (AccessCode, токены без скользящего срока) на коды активации.
// После миграции рабочей dev-базы удалить этот файл, его тест, cmd/migratelegacy и вызов PrepareLegacy
// в testutil.NewDB.
//
// Migrate эту очистку сам не делает: обычный запуск сервера, seeddemo или issuecode ничего не стирает.
// На непустой старой таблице токенов Migrate падает с ошибкой PostgreSQL (новая колонка NOT NULL), это
// ожидаемо: сначала PrepareLegacy.

// LegacyReport — что найдено в старой схеме (имена и счётчики, содержимое строк не читается).
type LegacyReport struct {
	// AccessCodesTable — есть таблица access_codes (её удалит PrepareLegacy).
	AccessCodesTable bool
	AccessCodes      int64
	// LegacyTokensTable — таблица auth_tokens старого вида (без колонки absolute_expires_at);
	// её строки удалит PrepareLegacy.
	LegacyTokensTable bool
	LegacyTokens      int64
}

// Empty — удалять нечего: нет таблицы access_codes и нет строк токенов старого вида. Пустая таблица
// auth_tokens старой формы — не повод что-то делать: колонки ей добавит Migrate.
func (r LegacyReport) Empty() bool { return !r.AccessCodesTable && r.LegacyTokens == 0 }

// InspectLegacy только читает: ничего не меняет (сухой прогон).
func InspectLegacy(gdb *gorm.DB) (LegacyReport, error) {
	var r LegacyReport
	var has bool
	if err := gdb.Raw("SELECT to_regclass('access_codes') IS NOT NULL").Scan(&has).Error; err != nil {
		return r, fmt.Errorf("поиск access_codes: %w", err)
	}
	r.AccessCodesTable = has
	if has {
		if err := gdb.Raw("SELECT count(*) FROM access_codes").Scan(&r.AccessCodes).Error; err != nil {
			return r, fmt.Errorf("подсчёт access_codes: %w", err)
		}
	}

	if err := gdb.Raw("SELECT to_regclass('auth_tokens') IS NOT NULL").Scan(&has).Error; err != nil {
		return r, fmt.Errorf("поиск auth_tokens: %w", err)
	}
	if !has {
		return r, nil
	}
	var migrated bool
	if err := gdb.Raw(`SELECT EXISTS (SELECT 1 FROM information_schema.columns
		WHERE table_schema = current_schema() AND table_name = 'auth_tokens' AND column_name = 'absolute_expires_at')`).
		Scan(&migrated).Error; err != nil {
		return r, fmt.Errorf("поиск колонки absolute_expires_at: %w", err)
	}
	if migrated {
		return r, nil
	}
	r.LegacyTokensTable = true
	if err := gdb.Raw("SELECT count(*) FROM auth_tokens").Scan(&r.LegacyTokens).Error; err != nil {
		return r, fmt.Errorf("подсчёт auth_tokens: %w", err)
	}
	return r, nil
}

// PrepareLegacy приводит базу к состоянию, в котором Migrate накатывает новую схему: удаляет строки
// токенов старого вида и таблицу access_codes (индекс idx_access_code_active_client уходит вместе с
// ней). Одна транзакция: при сбое откатывается всё. Идемпотентна; токены новой схемы не трогает.
// Возвращает то, что было найдено до изменений.
func PrepareLegacy(gdb *gorm.DB) (LegacyReport, error) {
	var report LegacyReport
	err := gdb.Transaction(func(tx *gorm.DB) error {
		var err error
		if report, err = InspectLegacy(tx); err != nil {
			return err
		}
		// Токены удаляются раньше таблицы: сбой DROP откатывает и удаление.
		if report.LegacyTokensTable {
			if err := tx.Exec("DELETE FROM auth_tokens").Error; err != nil {
				return fmt.Errorf("удаление старых токенов: %w", err)
			}
		}
		if report.AccessCodesTable {
			if err := tx.Exec("DROP TABLE access_codes").Error; err != nil {
				return fmt.Errorf("удаление access_codes: %w", err)
			}
		}
		return nil
	})
	return report, err
}
