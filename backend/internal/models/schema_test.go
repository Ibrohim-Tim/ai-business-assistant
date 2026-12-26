package models_test

import (
	"errors"
	"fmt"
	"reflect"
	"strings"
	"testing"
	"time"

	"github.com/google/uuid"
	"github.com/jackc/pgx/v5/pgconn"
	"gorm.io/gorm"

	appdb "assistant-backend/internal/db"
	"assistant-backend/internal/models"
	"assistant-backend/internal/testutil"
)

// Коды ошибок PostgreSQL, которые проверяют тесты схемы.
const (
	pgNotNull = "23502"
	pgForeign = "23503"
	pgUnique  = "23505"
	pgCheck   = "23514"
	pgTooLong = "22001"
	pgNone    = ""
)

func pgCode(err error) string {
	var pe *pgconn.PgError
	if errors.As(err, &pe) {
		return pe.Code
	}
	return pgNone
}

func wantCode(t *testing.T, err error, code string) {
	t.Helper()
	if err == nil {
		t.Fatalf("ошибки нет, ожидался код PostgreSQL %s", code)
	}
	if got := pgCode(err); got != code {
		t.Fatalf("код PostgreSQL %q, ожидался %q: %v", got, code, err)
	}
}

func newCode(clientID uuid.UUID, hash string) models.ActivationCode {
	return models.ActivationCode{ClientID: clientID, CodeHash: hash, Label: "директор", ExpiresAt: time.Now().Add(24 * time.Hour)}
}

func newToken(clientID uuid.UUID, hash string) models.AuthToken {
	now := time.Now().UTC().Truncate(time.Microsecond)
	return models.AuthToken{ClientID: clientID, TokenHash: hash, ExpiresAt: now.Add(time.Hour), AbsoluteExpiresAt: now.Add(365 * 24 * time.Hour)}
}

func TestAllModelsHasActivationCodeAndNoAccessCode(t *testing.T) {
	names := map[string]bool{}
	for _, m := range models.AllModels() {
		names[reflect.TypeOf(m).Elem().Name()] = true
	}
	if !names["ActivationCode"] {
		t.Error("в AllModels нет ActivationCode")
	}
	if names["AccessCode"] {
		t.Error("в AllModels остался AccessCode: Migrate снова создал бы таблицу access_codes")
	}
}

func TestMigrateIsIdempotent(t *testing.T) {
	db := testutil.NewDB(t)
	for i := 0; i < 2; i++ {
		if err := appdb.Migrate(db); err != nil {
			t.Fatalf("Migrate #%d: %v", i+1, err)
		}
	}
}

// Старого ограничения «один активный код на клиента» больше нет: кодов несколько, в том числе с одной меткой.
func TestSeveralActivationCodesPerClient(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	used, revoked := time.Now(), time.Now()
	codes := []models.ActivationCode{newCode(c.ID, "h1"), newCode(c.ID, "h2"), newCode(c.ID, "h3"), newCode(c.ID, "h4")}
	codes[2].UsedAt = &used
	codes[3].RevokedAt = &revoked
	for i := range codes {
		if err := db.Create(&codes[i]).Error; err != nil {
			t.Fatalf("код %d: %v", i+1, err)
		}
	}
	var n int64
	db.Model(&models.ActivationCode{}).Where("client_id = ?", c.ID).Count(&n)
	if n != 4 {
		t.Errorf("кодов %d, ожидалось 4", n)
	}
}

func TestUniqueHashes(t *testing.T) {
	db := testutil.NewDB(t)
	a := testutil.CreateClient(t, db, "A", "")
	b := testutil.CreateClient(t, db, "B", "")

	first := newCode(a.ID, "same")
	if err := db.Create(&first).Error; err != nil {
		t.Fatal(err)
	}
	same, other := newCode(a.ID, "same"), newCode(b.ID, "same")
	wantCode(t, db.Create(&same).Error, pgUnique)
	wantCode(t, db.Create(&other).Error, pgUnique)

	t1 := newToken(a.ID, "tok")
	if err := db.Create(&t1).Error; err != nil {
		t.Fatal(err)
	}
	t2 := newToken(b.ID, "tok")
	wantCode(t, db.Create(&t2).Error, pgUnique)
}

// Метка и название устройства: 64 символа (кириллица, 128 байт) проходят, 65 — нет; метка кода непустая.
func TestLabelBounds(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	l64, l65 := strings.Repeat("я", 64), strings.Repeat("я", 65)

	t.Run("метка кода", func(t *testing.T) {
		ok := newCode(c.ID, "ok64")
		ok.Label = l64
		if err := db.Create(&ok).Error; err != nil {
			t.Fatalf("64 символа: %v", err)
		}
		long := newCode(c.ID, "long")
		long.Label = l65
		wantCode(t, db.Create(&long).Error, pgTooLong)
		for name, label := range map[string]string{"пустая": "", "пробелы": "   ", "табуляции": "\t\t"} {
			bad := newCode(c.ID, "bad-"+name)
			bad.Label = label
			if err := db.Create(&bad).Error; err == nil || pgCode(err) != pgCheck {
				t.Errorf("метка %q: %v, ожидалась ошибка CHECK", name, err)
			}
		}
	})
	t.Run("метка токена", func(t *testing.T) {
		ok := newToken(c.ID, "t64")
		ok.Label = l64
		if err := db.Create(&ok).Error; err != nil {
			t.Fatalf("64 символа: %v", err)
		}
		long := newToken(c.ID, "t65")
		long.Label = l65
		wantCode(t, db.Create(&long).Error, pgTooLong)
	})
	t.Run("название устройства", func(t *testing.T) {
		ok := newToken(c.ID, "d64")
		ok.DeviceLabel = l64
		if err := db.Create(&ok).Error; err != nil {
			t.Fatalf("64 символа: %v", err)
		}
		long := newToken(c.ID, "d65")
		long.DeviceLabel = l65
		wantCode(t, db.Create(&long).Error, pgTooLong)
	})
}

// Новые поля токена по умолчанию: метки пустые, last_used_at не задан.
func TestTokenDefaults(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	tok := newToken(c.ID, "d")
	if err := db.Create(&tok).Error; err != nil {
		t.Fatal(err)
	}
	var got models.AuthToken
	if err := db.First(&got, "id = ?", tok.ID).Error; err != nil {
		t.Fatal(err)
	}
	if got.Label != "" || got.DeviceLabel != "" || got.LastUsedAt != nil || got.RevokedAt != nil {
		t.Errorf("значения по умолчанию: %+v", got)
	}
}

// NOT NULL проверяется сырым SQL: нулевой time.Time из GORM — не NULL.
func TestNotNullColumns(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	exec := func(q string, args ...any) error { return db.Exec(q, args...).Error }

	t.Run("activation_codes", func(t *testing.T) {
		base := "INSERT INTO activation_codes (id, client_id, code_hash, label, expires_at) VALUES (gen_random_uuid(), %s, %s, %s, %s)"
		build := func(cl, hash, label, exp string) string { return fmt.Sprintf(base, cl, hash, label, exp) }
		if err := exec(build("?", "'h-ok'", "'роль'", "now()"), c.ID); err != nil {
			t.Fatalf("контрольная вставка: %v", err)
		}
		wantCode(t, exec(build("NULL", "'h1'", "'роль'", "now()")), pgNotNull)
		wantCode(t, exec(build("?", "NULL", "'роль'", "now()"), c.ID), pgNotNull)
		wantCode(t, exec(build("?", "'h3'", "NULL", "now()"), c.ID), pgNotNull)
		wantCode(t, exec(build("?", "'h4'", "'роль'", "NULL"), c.ID), pgNotNull)
		// first_name: без значения пустая строка, NULL нельзя, длина 64 (в базе только предел столбца, проверка имени в коде)
		var stored string
		if err := db.Raw("SELECT first_name FROM activation_codes WHERE code_hash = 'h-ok'").Scan(&stored).Error; err != nil || stored != "" {
			t.Errorf("first_name по умолчанию: %q %v", stored, err)
		}
		withName := "INSERT INTO activation_codes (id, client_id, code_hash, label, first_name, expires_at) VALUES (gen_random_uuid(), ?, ?, 'роль', %s, now())"
		wantCode(t, exec(fmt.Sprintf(withName, "NULL"), c.ID, "h5"), pgNotNull)
		wantCode(t, exec(fmt.Sprintf(withName, "'"+strings.Repeat("я", 65)+"'"), c.ID, "h6"), pgTooLong)
		if err := exec(fmt.Sprintf(withName, "'"+strings.Repeat("я", 64)+"'"), c.ID, "h7"); err != nil {
			t.Errorf("64 символа в first_name: %v", err)
		}
	})
	t.Run("auth_tokens", func(t *testing.T) {
		base := "INSERT INTO auth_tokens (id, client_id, token_hash, label, device_label, expires_at, absolute_expires_at) VALUES (gen_random_uuid(), ?, %s, %s, %s, %s, %s)"
		ins := func(hash, label, device, exp, abs string) string {
			return fmt.Sprintf(base, hash, label, device, exp, abs)
		}
		if err := exec(ins("'ok'", "''", "''", "now()", "now()"), c.ID); err != nil {
			t.Fatalf("контрольная вставка: %v", err)
		}
		wantCode(t, exec(ins("'t1'", "NULL", "''", "now()", "now()"), c.ID), pgNotNull)
		wantCode(t, exec(ins("'t2'", "''", "NULL", "now()", "now()"), c.ID), pgNotNull)
		wantCode(t, exec(ins("'t3'", "''", "''", "NULL", "now()"), c.ID), pgNotNull)
		wantCode(t, exec(ins("'t4'", "''", "''", "now()", "NULL"), c.ID), pgNotNull)
	})
}

// Внешние ключи: неизвестный клиент отвергается, удаление клиента каскадно удаляет его коды и токены.
func TestForeignKeysAndCascade(t *testing.T) {
	db := testutil.NewDB(t)
	ghost := uuid.New()
	code, tok := newCode(ghost, "g1"), newToken(ghost, "g2")
	wantCode(t, db.Create(&code).Error, pgForeign)
	wantCode(t, db.Create(&tok).Error, pgForeign)

	c := testutil.CreateClient(t, db, "Клиент", "")
	other := testutil.CreateClient(t, db, "Другой", "")
	for _, owner := range []uuid.UUID{c.ID, other.ID} {
		code, tok := newCode(owner, "code-"+owner.String()), newToken(owner, "tok-"+owner.String())
		if err := db.Create(&code).Error; err != nil {
			t.Fatal(err)
		}
		if err := db.Create(&tok).Error; err != nil {
			t.Fatal(err)
		}
	}
	if err := db.Exec("DELETE FROM clients WHERE id = ?", c.ID).Error; err != nil {
		t.Fatal(err)
	}
	var codes, tokens, otherCodes, otherTokens int64
	db.Model(&models.ActivationCode{}).Where("client_id = ?", c.ID).Count(&codes)
	db.Model(&models.AuthToken{}).Where("client_id = ?", c.ID).Count(&tokens)
	db.Model(&models.ActivationCode{}).Where("client_id = ?", other.ID).Count(&otherCodes)
	db.Model(&models.AuthToken{}).Where("client_id = ?", other.ID).Count(&otherTokens)
	if codes != 0 || tokens != 0 {
		t.Errorf("после удаления клиента осталось кодов %d, токенов %d", codes, tokens)
	}
	if otherCodes != 1 || otherTokens != 1 {
		t.Errorf("каскад затронул чужого клиента: кодов %d, токенов %d", otherCodes, otherTokens)
	}
}

// Срок токена не позже потолка: равенство допустимо, на 1 мкс больше — нет.
func TestTokenExpiryNeverExceedsCeiling(t *testing.T) {
	db := testutil.NewDB(t)
	c := testutil.CreateClient(t, db, "Клиент", "")
	ceiling := time.Now().UTC().Truncate(time.Microsecond).Add(365 * 24 * time.Hour)

	cases := []struct {
		name    string
		expires time.Time
		ok      bool
	}{
		{"раньше потолка", ceiling.Add(-time.Hour), true},
		{"на 1 мкс раньше", ceiling.Add(-time.Microsecond), true},
		{"ровно потолок", ceiling, true},
		{"на 1 мкс позже", ceiling.Add(time.Microsecond), false},
		{"на сутки позже", ceiling.Add(24 * time.Hour), false},
	}
	for i, tc := range cases {
		t.Run(tc.name, func(t *testing.T) {
			tok := newToken(c.ID, "exp-"+string(rune('a'+i)))
			tok.ExpiresAt, tok.AbsoluteExpiresAt = tc.expires, ceiling
			err := db.Create(&tok).Error
			if tc.ok && err != nil {
				t.Fatalf("ожидалась успешная вставка: %v", err)
			}
			if !tc.ok {
				wantCode(t, err, pgCheck)
			}
		})
	}
}

type column struct {
	Name     string
	Nullable string
	Default  *string
	DataType string
	MaxLen   *int
}

func columns(t *testing.T, db *gorm.DB, table string) map[string]column {
	t.Helper()
	var rows []column
	err := db.Raw(`SELECT column_name AS name, is_nullable AS nullable, column_default AS "default",
			data_type AS data_type, character_maximum_length AS max_len
		FROM information_schema.columns WHERE table_schema = current_schema() AND table_name = ?`, table).Scan(&rows).Error
	if err != nil {
		t.Fatal(err)
	}
	out := map[string]column{}
	for _, r := range rows {
		out[r.Name] = r
	}
	return out
}

// Состав колонок: что обязательно, что допускает NULL, тип и длина, значения по умолчанию. Ожидания записаны
// здесь отдельно от тегов моделей: AutoMigrate не меняет тип и длину уже существующей колонки у старой базы.
func TestColumnDefinitions(t *testing.T) {
	db := testutil.NewDB(t)

	const (
		uuidT = "uuid"
		tsT   = "timestamp with time zone"
		varT  = "character varying"
	)
	type want struct {
		nullable bool
		dataType string
		maxLen   int // 0 — длина не задана (не varchar)
	}
	check := func(table string, spec map[string]want, defaults map[string]string) {
		cols := columns(t, db, table)
		if len(cols) != len(spec) {
			t.Errorf("%s: колонок %d, ожидалось %d", table, len(cols), len(spec))
		}
		for name, w := range spec {
			c, ok := cols[name]
			if !ok {
				t.Errorf("%s: нет колонки %s", table, name)
				continue
			}
			if got := c.Nullable == "YES"; got != w.nullable {
				t.Errorf("%s.%s: допускает NULL = %v, ожидалось %v", table, name, got, w.nullable)
			}
			if c.DataType != w.dataType {
				t.Errorf("%s.%s: тип %q, ожидался %q", table, name, c.DataType, w.dataType)
			}
			switch {
			case w.maxLen == 0 && c.MaxLen != nil:
				t.Errorf("%s.%s: задана длина %d, ожидалась не заданная", table, name, *c.MaxLen)
			case w.maxLen != 0 && (c.MaxLen == nil || *c.MaxLen != w.maxLen):
				t.Errorf("%s.%s: длина %v, ожидалась %d", table, name, c.MaxLen, w.maxLen)
			}
		}
		for name, d := range defaults {
			if c := cols[name]; c.Default == nil || !strings.Contains(*c.Default, d) {
				t.Errorf("%s.%s: значение по умолчанию %v, ожидалось %q", table, name, c.Default, d)
			}
		}
	}
	check("activation_codes", map[string]want{
		"id": {false, uuidT, 0}, "created_at": {true, tsT, 0}, "updated_at": {true, tsT, 0},
		"client_id": {false, uuidT, 0}, "code_hash": {false, varT, 64}, "label": {false, varT, 64},
		"first_name": {false, varT, 64},
		"expires_at": {false, tsT, 0}, "used_at": {true, tsT, 0}, "revoked_at": {true, tsT, 0},
	}, map[string]string{"first_name": "''"})
	check("auth_tokens", map[string]want{
		"id": {false, uuidT, 0}, "created_at": {true, tsT, 0}, "updated_at": {true, tsT, 0},
		"client_id": {false, uuidT, 0}, "token_hash": {false, varT, 64},
		"label": {false, varT, 64}, "device_label": {false, varT, 64},
		"expires_at": {false, tsT, 0}, "absolute_expires_at": {false, tsT, 0},
		"last_used_at": {true, tsT, 0}, "revoked_at": {true, tsT, 0},
	}, map[string]string{"label": "''", "device_label": "''"})
}

// CHECK-ограничения: точный набор и определения из pg_constraint. Поведенческие тесты выше могли бы пропустить
// устаревшее ограничение: AutoMigrate не обновляет уже существующее ограничение с тем же именем, поэтому в базе,
// созданной по старой версии модели, оно остаётся прежним. Ожидаемые строки записаны здесь отдельно от тегов
// моделей и в виде, в котором их возвращает PostgreSQL.
func TestCheckConstraintDefinitions(t *testing.T) {
	db := testutil.NewDB(t)

	want := map[string]string{
		"activation_codes.chk_activation_codes_label":                       "CHECK (((label)::text ~ '[^[:space:]]'::text))",
		"auth_tokens.chk_auth_tokens_expiry":                                "CHECK ((expires_at <= absolute_expires_at))",
		"clients.chk_clients_kind":                                          "CHECK (((kind)::text = ANY ((ARRAY['real'::character varying, 'demo'::character varying, 'pilot'::character varying])::text[])))",
		"db_identity.chk_db_identity_single":                                "CHECK ((id = 1))",
		"db_identity.chk_db_identity_role":                                  "CHECK (((role)::text = ANY ((ARRAY['dev'::character varying, 'pilot'::character varying, 'rehearsal'::character varying, 'prod'::character varying])::text[])))",
		"load_runs.chk_load_runs_sha":                                       "CHECK ((length((ledger_sha)::text) = 64))",
		"expense_category_settings.chk_expense_category_setting_deductible": "CHECK (((deductible)::text = ANY ((ARRAY['yes'::character varying, 'no'::character varying, 'ask'::character varying])::text[])))",
		"data_sources.chk_data_sources_role":                                "CHECK (((role)::text = 'sales'::text))",
		"data_sources.chk_data_sources_kind":                                "CHECK (((kind)::text = ANY ((ARRAY['item'::character varying, 'day'::character varying])::text[])))",
		"data_sources.chk_data_sources_layout":                              "CHECK (((layout)::text = ANY ((ARRAY['A'::character varying, 'B'::character varying])::text[])))",
		"data_sources.chk_data_sources_period":                              "CHECK ((last_day >= first_day))",
		"data_sources.chk_data_sources_sha":                                 "CHECK ((length((sha256)::text) = 64))",
		"data_sources.chk_data_sources_lines":                               "CHECK ((lines >= 1))",
		"data_sources.chk_data_sources_days":                                "CHECK ((days >= 1))",
		"data_sources.chk_data_sources_status":                              "CHECK (((status)::text = ANY ((ARRAY['loaded'::character varying, 'superseded'::character varying])::text[])))",
		"sales_daily.chk_sales_daily_lines":                                 "CHECK ((lines >= 1))",
		"sales_exclusions.chk_sales_exclusions_amount":                      "CHECK ((amount_kopecks >= 1))",
		"sales_exclusions.chk_sales_exclusions_state":                       "CHECK (((state)::text = ANY ((ARRAY['pending'::character varying, 'matched'::character varying, 'ambiguous'::character varying, 'missing'::character varying])::text[])))",
		"store_margin_days.chk_store_margin_lines":                          "CHECK ((lines >= 0))",
		"store_margin_days.chk_store_margin_loss_lines":                     "CHECK ((loss_lines >= 0))",
		"store_margin_days.chk_store_margin_no_cost_lines":                  "CHECK ((no_cost_lines >= 0))",
		"store_margin_days.chk_store_margin_suspect_lines":                  "CHECK ((suspect_lines >= 0))",
		"register_bindings.chk_register_bindings_key":                       "CHECK ((length((key_hash)::text) = 64))",
		"shift_sources.chk_shift_sources_key":                               "CHECK ((length((key_hash)::text) = 64))",
		"shift_sources.chk_shift_sources_period":                            "CHECK ((last_day >= first_day))",
		"shift_sources.chk_shift_sources_sha":                               "CHECK ((length((sha256)::text) = 64))",
		"shift_sources.chk_shift_sources_shifts":                            "CHECK ((shifts >= 1))",
		"shift_sources.chk_shift_sources_days":                              "CHECK ((days >= 1))",
		"shift_sources.chk_shift_sources_status":                            "CHECK (((status)::text = ANY ((ARRAY['loaded'::character varying, 'superseded'::character varying])::text[])))",
		"shift_daily.chk_shift_daily_key":                                   "CHECK ((length((key_hash)::text) = 64))",
		"shift_daily.chk_shift_daily_total":                                 "CHECK ((total_kopecks = (cash_kopecks + card_kopecks)))",
		"shift_daily.chk_shift_daily_receipts":                              "CHECK ((receipts >= 0))",
		"shift_daily.chk_shift_daily_shifts":                                "CHECK ((shifts >= 1))",
	}
	var rows []struct{ Tbl, Name, Def string }
	err := db.Raw(`SELECT c.conrelid::regclass::text AS tbl, c.conname AS name, pg_get_constraintdef(c.oid) AS def
		FROM pg_constraint c JOIN pg_namespace n ON n.oid = c.connamespace
		WHERE c.contype = 'c' AND n.nspname = current_schema()`).Scan(&rows).Error
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]string{}
	for _, r := range rows {
		got[r.Tbl+"."+r.Name] = r.Def
	}
	const hint = "Если ограничение устарело, снимите его вручную в тестовой базе (ALTER TABLE %s DROP CONSTRAINT %s) и " +
		"повторите тест: AutoMigrate создаст его заново по текущей модели."
	for key, def := range want {
		g, ok := got[key]
		table, name, _ := strings.Cut(key, ".")
		switch {
		case !ok:
			t.Errorf("нет ограничения %s. "+hint, key, table, name)
		case g != def:
			t.Errorf("ограничение %s: %s, ожидалось %s. "+hint, key, g, def, table, name)
		}
	}
	for key, def := range got {
		if _, ok := want[key]; !ok {
			t.Errorf("лишнее CHECK-ограничение %s: %s", key, def)
		}
	}
}

// Индексы: уникальный по хэшу и обычный по клиенту; частичного индекса «один активный код на клиента» нет.
func TestIndexes(t *testing.T) {
	db := testutil.NewDB(t)
	type idx struct{ Name, Def string }
	var rows []idx
	if err := db.Raw(`SELECT indexname AS name, indexdef AS def FROM pg_indexes
		WHERE schemaname = current_schema() AND tablename = 'activation_codes'`).Scan(&rows).Error; err != nil {
		t.Fatal(err)
	}
	var uniqueHash, byClient bool
	for _, r := range rows {
		if strings.Contains(r.Def, " WHERE ") {
			t.Errorf("частичный индекс %s: %s", r.Name, r.Def)
		}
		if strings.Contains(r.Def, "UNIQUE") && strings.Contains(r.Def, "(code_hash)") {
			uniqueHash = true
		}
		if !strings.Contains(r.Def, "UNIQUE") && strings.Contains(r.Def, "(client_id)") {
			byClient = true
		}
		if strings.Contains(r.Def, "UNIQUE") && strings.Contains(r.Def, "(client_id)") {
			t.Errorf("уникальность по клиенту: %s", r.Def)
		}
	}
	if !uniqueHash || !byClient {
		t.Errorf("уникальный индекс по code_hash: %v, обычный по client_id: %v; индексы: %+v", uniqueHash, byClient, rows)
	}

	var legacy int64
	db.Raw(`SELECT (SELECT count(*) FROM pg_indexes WHERE schemaname = current_schema() AND indexname = 'idx_access_code_active_client')
		+ (SELECT count(*) FROM pg_tables WHERE schemaname = current_schema() AND tablename = 'access_codes')`).Scan(&legacy)
	if legacy != 0 {
		t.Error("в тестовой базе осталась старая схема: access_codes или idx_access_code_active_client")
	}
}
