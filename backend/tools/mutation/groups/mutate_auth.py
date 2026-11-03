# -*- coding: utf-8 -*-
# Группа auth: вход по коду активации (шаг 6). Файлы: activation/exchange.go, middleware/auth.go, handlers/activate.go,
# handlers/auth.go (Logout), accounts/*.go, cmd/tokens/main.go, security/tokens.go, models (label.go, ActiveTokenSQL,
# ActiveCodeSQL), config.go (потолок TTL), cmd/issuecode/main.go.
#
# Формат мутанта: (файл, "имя", [(было, стало[, число_вхождений])], [пакеты_тестов], [имена_тестов_для_-run]).
# Первый проход: go test -race -failfast -run '^(имена)$' по пакетам. Выжившие перепрогоняются на полных пакетах:
#   AUTH_FULL=1 python3 lib/only_names.py auth AU10 AU30 ...
# Мутанты «убрать условие» делаются как (условие OR true), чтобы число ? в SQL не менялось.
import io, os, re, shutil, subprocess, sys, time

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/

F_EX = B + '/internal/activation/exchange.go'
F_AUTH = B + '/internal/middleware/auth.go'
F_ACT = B + '/internal/handlers/activate.go'
F_LOGOUT = B + '/internal/handlers/auth.go'
F_TOK = B + '/internal/accounts/tokens.go'
F_COD = B + '/internal/accounts/codes.go'
F_FMT = B + '/internal/accounts/format.go'
F_CMD = B + '/cmd/tokens/main.go'
F_SEC = B + '/internal/security/tokens.go'
F_LBL = B + '/internal/models/label.go'
F_ATM = B + '/internal/models/auth_token.go'
F_ACM = B + '/internal/models/activation_code.go'
F_CFG = B + '/internal/config/config.go'
F_ISS = B + '/cmd/issuecode/main.go'

ACT, MW, RT, ACC = './internal/activation', './internal/middleware', './internal/router', './internal/accounts'
SEC, MOD, CFG, TOK, ISS = './internal/security', './internal/models', './internal/config', './cmd/tokens', './cmd/issuecode'

M = []


def x(name, f, old, new, pkgs, runs, count=1):
    M.append((f, name, [(old, new, count)], pkgs, runs))


def xs(name, f, pairs, pkgs, runs):
    M.append((f, name, pairs, pkgs, runs))


# ---------------------------------------------------------------- activation/exchange.go
EX = ['TestExchangeIssuesTokenWithDatabaseClock']
x('AU1 лимит активных токенов 10 -> 11', F_EX, 'const MaxActiveTokensPerClient = 10', 'const MaxActiveTokensPerClient = 11',
  [ACT, RT], ['TestExchangeDeviceLimit', 'TestActivateDeviceLimit'])
x('AU2 лимит активных токенов 10 -> 9', F_EX, 'const MaxActiveTokensPerClient = 10', 'const MaxActiveTokensPerClient = 9',
  [ACT], ['TestExchangeDeviceLimit'])
x('AU3 TTL <= 0 -> < 0', F_EX, 'if in.TTL <= 0 || in.MaxLifetime <= 0 {', 'if in.TTL < 0 || in.MaxLifetime <= 0 {',
  [ACT], ['TestExchangeLifetimeCeiling'])
x('AU4 проверка срока: || -> &&', F_EX, 'if in.TTL <= 0 || in.MaxLifetime <= 0 {', 'if in.TTL <= 0 && in.MaxLifetime <= 0 {',
  [ACT], ['TestExchangeLifetimeCeiling'])
x('AU5 MaxLifetime <= 0 -> < 0', F_EX, 'if in.TTL <= 0 || in.MaxLifetime <= 0 {', 'if in.TTL <= 0 || in.MaxLifetime < 0 {',
  [ACT], ['TestExchangeLifetimeCeiling'])
x('AU6 неизвестный код: len(owners)==0 -> ==1', F_EX, 'if len(owners) == 0 {', 'if len(owners) == 1 {',
  [ACT], ['TestExchangeRefusesUnusableCodes', 'TestExchangeIssuesTokenWithDatabaseClock'])
x('AU7 без блокировки клиента', F_EX, '"SELECT id FROM clients WHERE id = ? FOR NO KEY UPDATE"', '"SELECT id FROM clients WHERE id = ?"',
  [ACT], ['TestExchangeDifferentCodesInParallelRespectLimit'])
x('AU8 FOR NO KEY UPDATE -> FOR UPDATE', F_EX, '"SELECT id FROM clients WHERE id = ? FOR NO KEY UPDATE"', '"SELECT id FROM clients WHERE id = ? FOR UPDATE"',
  [ACT], ['TestExchangeLockIsPerClientAndLeavesForeignKeysFree'])
x('AU9 лимит: >= -> >', F_EX, 'if active >= MaxActiveTokensPerClient {', 'if active > MaxActiveTokensPerClient {',
  [ACT], ['TestExchangeDeviceLimit'])
x('AU10 лимит: >= -> ==', F_EX, 'if active >= MaxActiveTokensPerClient {', 'if active == MaxActiveTokensPerClient {',
  [ACT, MW], ['TestExchangeDeviceLimit', 'TestExchangeDeviceLimitHoldsAboveTheLimit', 'TestActiveTokenDefinitionAgreesBetweenAuthAndExchangeLimit'])
x('AU11 отказ по лимиту: ErrDeviceLimit -> ErrInvalidCode', F_EX, 'return res, ErrDeviceLimit', 'return res, ErrInvalidCode',
  [ACT, RT], ['TestExchangeDeviceLimit', 'TestActivateLogsContainNoSecrets'])
x('AU12 погашение: len(labels)==0 -> ==1', F_EX, 'if len(labels) == 0 {', 'if len(labels) == 1 {',
  [ACT], ['TestExchangeIssuesTokenWithDatabaseClock', 'TestExchangeRefusesUnusableCodes'])
x('AU13 метка кода не берётся из RETURNING', F_EX, 'res.Label = labels[0]', '_ = labels[0]',
  [ACT], EX)
x('AU14 LEAST -> GREATEST', F_EX, 'LEAST(now() + make_interval(secs => ?), now() + make_interval(secs => ?))',
  'GREATEST(now() + make_interval(secs => ?), now() + make_interval(secs => ?))', [ACT], ['TestExchangeLifetimeCeiling'])
x('AU15 LEAST: второй аргумент ttl вместо потолка', F_EX, ', ttl, maxLife, maxLife)', ', ttl, ttl, maxLife)',
  [ACT], ['TestExchangeLifetimeCeiling'])
x('AU16 потолок absolute_expires_at = now()+ttl', F_EX, ', ttl, maxLife, maxLife)', ', ttl, maxLife, ttl)',
  [ACT], EX)
x('AU17 device_label не сохраняется', F_EX, 'res.Label, in.DeviceLabel, ttl,', 'res.Label, "", ttl,', [ACT], EX)
x('AU18 метка роли токена не сохраняется', F_EX, 'clientID, in.TokenHash, res.Label,', 'clientID, in.TokenHash, "",', [ACT], EX)
x('AU19 len(created) != 1 -> != 2', F_EX, 'if len(created) != 1 {', 'if len(created) != 2 {', [ACT], EX)
x('AU20 len(locked)==0 -> <0 (ожидаем эквивалент)', F_EX, 'if len(locked) == 0 {', 'if len(locked) < 0 {',
  [ACT, RT], ['TestExchangeRefusesUnusableCodes', 'TestActivateRefusalsLookTheSame'])
x('AU21 UPDATE кода: client_id = ? OR true (ожидаем эквивалент)', F_EX, 'WHERE code_hash = ? AND client_id = ? AND `+models.ActiveCodeSQL',
  'WHERE code_hash = ? AND (client_id = ? OR true) AND `+models.ActiveCodeSQL', [ACT],
  ['TestExchangeRefusesUnusableCodes', 'TestExchangeIssuesTokenWithDatabaseClock'])

# ---------------------------------------------------------------- models: общие условия
x('AU22 ActiveTokenSQL: expires_at > -> >=', F_ATM, 'const ActiveTokenSQL = "revoked_at IS NULL AND expires_at > now()"',
  'const ActiveTokenSQL = "revoked_at IS NULL AND expires_at >= now()"', [MW, ACC],
  ['TestFindActiveTokenBoundaries', 'TestActiveTokenDefinitionAgreesBetweenAuthAndExchangeLimit', 'TestListTokensStatusesAndBoundaries',
   'TestExtendTokenNeverRevivesInactiveTokens', 'TestRevokeToken'])
x('AU23 ActiveTokenSQL: revoked_at IS NULL OR true', F_ATM, 'const ActiveTokenSQL = "revoked_at IS NULL AND expires_at > now()"',
  'const ActiveTokenSQL = "(revoked_at IS NULL OR true) AND expires_at > now()"', [MW, ACC],
  ['TestFindActiveTokenBoundaries', 'TestListTokensStatusesAndBoundaries', 'TestExtendTokenNeverRevivesInactiveTokens'])
x('AU24 ActiveTokenSQL: expires_at > now() OR true', F_ATM, 'const ActiveTokenSQL = "revoked_at IS NULL AND expires_at > now()"',
  'const ActiveTokenSQL = "revoked_at IS NULL AND (expires_at > now() OR true)"', [MW, ACC],
  ['TestFindActiveTokenBoundaries', 'TestListTokensStatusesAndBoundaries', 'TestExtendTokenNeverRevivesInactiveTokens'])
x('AU25 ActiveCodeSQL: expires_at > -> >=', F_ACM, 'const ActiveCodeSQL = "used_at IS NULL AND revoked_at IS NULL AND expires_at > now()"',
  'const ActiveCodeSQL = "used_at IS NULL AND revoked_at IS NULL AND expires_at >= now()"', [ACT, ACC],
  ['TestExchangeCodeExpiryBoundary', 'TestListCodesOnlyActive', 'TestRevokeCodeOutcomes'])
x('AU26 ActiveCodeSQL: used_at IS NULL OR true', F_ACM, 'const ActiveCodeSQL = "used_at IS NULL AND revoked_at IS NULL AND expires_at > now()"',
  'const ActiveCodeSQL = "(used_at IS NULL OR true) AND revoked_at IS NULL AND expires_at > now()"', [ACT, RT, ACC],
  ['TestExchangeRefusesUnusableCodes', 'TestActivateCodeCanBeUsedOnlyOnce', 'TestListCodesOnlyActive', 'TestRevokeCodeOutcomes'])
x('AU27 ActiveCodeSQL: revoked_at IS NULL OR true', F_ACM, 'const ActiveCodeSQL = "used_at IS NULL AND revoked_at IS NULL AND expires_at > now()"',
  'const ActiveCodeSQL = "used_at IS NULL AND (revoked_at IS NULL OR true) AND expires_at > now()"', [ACT, ACC],
  ['TestExchangeRefusesUnusableCodes', 'TestRevokedCodeCannotBeExchanged', 'TestListCodesOnlyActive', 'TestRevokeCodeOutcomes'])
x('AU28 ActiveCodeSQL: expires_at > now() OR true', F_ACM, 'const ActiveCodeSQL = "used_at IS NULL AND revoked_at IS NULL AND expires_at > now()"',
  'const ActiveCodeSQL = "used_at IS NULL AND revoked_at IS NULL AND (expires_at > now() OR true)"', [ACT, ACC],
  ['TestExchangeRefusesUnusableCodes', 'TestListCodesOnlyActive', 'TestRevokeCodeOutcomes'])

# ---------------------------------------------------------------- middleware/auth.go
x('AU29 extendTimeout = 0', F_AUTH, 'var extendTimeout = 2 * time.Second', 'var extendTimeout = 0 * time.Second',
  [RT], ['TestSlidingTokenIsExtendedOnUse'])
x('AU30 extendTimeout 2 с -> 20 с (значение не наблюдается)', F_AUTH, 'var extendTimeout = 2 * time.Second', 'var extendTimeout = 20 * time.Second',
  [MW, RT], ['TestRequireAuthDoesNotWaitLongerThanExtendTimeout', 'TestSlidingTokenIsExtendedOnUse'])
x('AU31 пустой заголовок не отвергается сразу', F_AUTH,
  'token, ok := bearerToken(c.GetHeader("Authorization"))\n\t\tif !ok {', 'token, ok := bearerToken(c.GetHeader("Authorization"))\n\t\tif !ok && false {',
  [RT, MW], ['TestMe_RejectedTokens', 'TestLogout_WithoutTokenIsUnauthorized', 'TestRequireAuthRejectsMalformedHeadersWithoutTouchingTheDatabase'])
x('AU32 ErrRecordNotFound инвертирован', F_AUTH, 'if errors.Is(err, gorm.ErrRecordNotFound) {', 'if !errors.Is(err, gorm.ErrRecordNotFound) {',
  [RT], ['TestMe_RejectedTokens', 'TestMe_ValidToken'])
x('AU33 нет вызова extend', F_AUTH, '\t\textend(c.Request.Context(), quiet, authToken.ID, ttl)\n\n', '', [RT], ['TestSlidingTokenIsExtendedOnUse'])
x('AU34 extendToken: ttl <= 0 -> < 0', F_AUTH, 'if ttl <= 0 {', 'if ttl < 0 {', [MW], ['TestExtendTokenWithoutTTLDoesNothing'])
x('AU35 extendToken: LEAST -> GREATEST', F_AUTH, 'expires_at = LEAST(now() + make_interval(secs => ?), absolute_expires_at)',
  'expires_at = GREATEST(now() + make_interval(secs => ?), absolute_expires_at)', [MW], ['TestExtendTokenCeiling'])
x('AU36 extendToken: без потолка', F_AUTH, 'expires_at = LEAST(now() + make_interval(secs => ?), absolute_expires_at)',
  'expires_at = now() + make_interval(secs => ?)', [MW], ['TestExtendTokenCeiling'])
x('AU37 extendToken: нет last_used_at', F_AUTH, 'SET last_used_at = now(), updated_at = now(),', 'SET updated_at = now(),', [MW], ['TestExtendTokenFirstUse'])
x('AU38 extendToken: нет updated_at', F_AUTH, 'SET last_used_at = now(), updated_at = now(),', 'SET last_used_at = now(),', [MW], ['TestExtendTokenFirstUse', 'TestExtendTokenDayBoundary'])
x('AU39 extendToken: <= -> < у границы суток', F_AUTH, 'last_used_at <= now() - interval \'1 day\'', 'last_used_at < now() - interval \'1 day\'',
  [MW], ['TestExtendTokenDayBoundary'])
x('AU40 extendToken: сутки -> час', F_AUTH, 'last_used_at <= now() - interval \'1 day\'', 'last_used_at <= now() - interval \'1 hour\'',
  [MW], ['TestExtendTokenDayBoundary'])
x('AU41 extendToken: без last_used_at IS NULL OR', F_AUTH, '(last_used_at IS NULL OR last_used_at <=', '(last_used_at <=',
  [MW], ['TestExtendTokenFirstUse', 'TestExtendTokenDayBoundary'])
x('AU42 extendToken: IS NULL AND вместо OR', F_AUTH, '(last_used_at IS NULL OR last_used_at <=', '(last_used_at IS NULL AND last_used_at <=',
  [MW], ['TestExtendTokenFirstUse', 'TestExtendTokenDayBoundary'])
x('AU43 extendToken: RowsAffected > 0 -> >= 0', F_AUTH, 'return res.RowsAffected > 0, res.Error', 'return res.RowsAffected >= 0, res.Error',
  [MW], ['TestExtendTokenDayBoundary', 'TestExtendTokenParallelWritesOnce', 'TestExtendTokenNeverRevivesInactiveTokens'])
x('AU44 extend: контекст не от запроса', F_AUTH, 'ctx, cancel := context.WithTimeout(parent, extendTimeout)',
  'ctx, cancel := context.WithTimeout(context.Background(), extendTimeout)', [MW, RT],
  ['TestRequireAuthSurvivesExtensionFailure', 'TestRequireAuthDoesNotWaitLongerThanExtendTimeout', 'TestSlidingTokenIsExtendedOnUse'])
x('AU45 extend: нет ветки Deadline/Canceled', F_AUTH, 'case errors.Is(err, context.DeadlineExceeded) || errors.Is(err, context.Canceled):', 'case false:',
  [MW], ['TestRequireAuthDoesNotWaitLongerThanExtendTimeout'])
x('AU46 extend: в журнале нет SQLSTATE', F_AUTH,
  'log.Printf("auth: продление токена: ошибка базы данных, SQLSTATE %s, срок не продлён", pgErr.Code)',
  'log.Printf("auth: продление токена: ошибка базы данных, срок не продлён")', [MW], ['TestRequireAuthSurvivesExtensionFailure'])
x('AU47 схема Bearer: EqualFold -> ==', F_AUTH, '!strings.EqualFold(scheme, "Bearer")', 'scheme != "Bearer"',
  [RT], ['TestMe_BearerSchemeCaseInsensitive'])
x('AU48 bearerToken: без TrimSpace', F_AUTH, 'token = strings.TrimSpace(token)', '_ = strings.TrimSpace(token)',
  [RT, MW], ['TestMe_RejectedTokens', 'TestMe_ValidToken', 'TestMe_BearerSchemeCaseInsensitive', 'TestRequireAuthAcceptsExtraWhitespaceAroundTheToken'])
x('AU49 findActiveToken без ActiveTokenSQL', F_AUTH, 'db.Where("token_hash = ? AND "+models.ActiveTokenSQL, tokenHash)', 'db.Where("token_hash = ?", tokenHash)',
  [MW, RT], ['TestFindActiveTokenBoundaries', 'TestMe_RejectedTokens'])
x('AU50 нет c.Set(ctxClientID)', F_AUTH, '\t\tc.Set(ctxClientID, authToken.ClientID)\n', '', [RT], ['TestMe_ValidToken', 'TestMe_TokenOfOtherClientDoesNotExposeFirstClientData'])
x('AU51 bearerToken: без !found (ожидаем эквивалент)', F_AUTH, 'if !found || !strings.EqualFold(scheme, "Bearer") {',
  'if _ = found; !strings.EqualFold(scheme, "Bearer") {', [RT], ['TestMe_RejectedTokens', 'TestMe_BearerSchemeCaseInsensitive'])
x('AU52 bearerToken: пустой токен не отвергается', F_AUTH, 'if token == "" {', 'if false {',
  [RT, MW], ['TestMe_RejectedTokens', 'TestRequireAuthRejectsMalformedHeadersWithoutTouchingTheDatabase'])

# ---------------------------------------------------------------- handlers/activate.go
BODY = ['TestActivateBodySizeLimit']
x('AU53 предел тела 1024 -> 1025', F_ACT, 'const maxActivateBodyBytes = 1024', 'const maxActivateBodyBytes = 1025', [RT], BODY)
x('AU54 предел тела 1024 -> 1023', F_ACT, 'const maxActivateBodyBytes = 1024', 'const maxActivateBodyBytes = 1023', [RT], BODY)
x('AU55 ContentLength > -> >=', F_ACT, 'if c.Request.ContentLength > maxActivateBodyBytes {', 'if c.Request.ContentLength >= maxActivateBodyBytes {', [RT], BODY)
x('AU56 нет раннего выхода по ContentLength (ожидаем эквивалент)', F_ACT, 'if c.Request.ContentLength > maxActivateBodyBytes {', 'if false {', [RT], BODY)
x('AU57 MaxBytesReader с большим пределом', F_ACT, 'http.MaxBytesReader(c.Writer, c.Request.Body, maxActivateBodyBytes)',
  'http.MaxBytesReader(c.Writer, c.Request.Body, 1<<20)', [RT], BODY)
x('AU58 MaxBytesError даёт 400 вместо 413', F_ACT,
  'if errors.As(err, &tooLarge) {\n\t\t\tc.JSON(http.StatusRequestEntityTooLarge,', 'if errors.As(err, &tooLarge) {\n\t\t\tc.JSON(http.StatusBadRequest,', [RT], BODY)
x('AU59 неразобранное тело не даёт 400', F_ACT, 'code, deviceLabel, ok := parseActivateBody(body)\n\tif !ok {',
  'code, deviceLabel, ok := parseActivateBody(body)\n\tif !ok && false {', [RT], ['TestActivateMalformedRequests'])
x('AU60 нет проверки формата кода', F_ACT, 'if !security.IsValidActivationCode(normalized) {', 'if false {',
  [RT], ['TestActivateBadFormatNeverTouchesTheDatabase'])
x('AU61 таймаут по умолчанию 5 с -> 50 мс', F_ACT, 'const defaultActivateTimeout = 5 * time.Second', 'const defaultActivateTimeout = 50 * time.Millisecond',
  [RT], ['TestActivateDefaultTimeoutIsLongEnough'])
x('AU62 таймаут по умолчанию 5 с -> 30 с (значение не наблюдается)', F_ACT, 'const defaultActivateTimeout = 5 * time.Second',
  'const defaultActivateTimeout = 30 * time.Second', [RT], ['TestActivateDefaultTimeoutIsLongEnough', 'TestActivateTimesOutWhileWaitingForTheClientLock'])
xs('AU63 транзакция без контекста с таймаутом', F_ACT,
   [('err = quiet.WithContext(ctx).Transaction(', 'err = quiet.WithContext(context.Background()).Transaction('), ('defer cancel()\n', 'defer cancel()\n\t_ = ctx\n')],
   [RT], ['TestActivateTimesOutWhileWaitingForTheClientLock'])
x('AU64 потолок токена 365 -> 180 суток', F_ACT, 'config.MaxAuthTokenLifetimeDays * 24 * time.Hour', 'config.MaxAuthTokenLifetimeDays * 12 * time.Hour',
  [RT], ['TestActivateSuccessAndIssuedTokenWorks'])
x('AU65 хэш токена от нормализованного кода', F_ACT, 'security.Hash(plainToken, h.Pepper)', 'security.Hash(normalized, h.Pepper)',
  [RT], ['TestActivateSuccessAndIssuedTokenWorks'])
x('AU66 хэш кода от токена', F_ACT, 'security.Hash(normalized, h.Pepper)', 'security.Hash(plainToken, h.Pepper)',
  [RT], ['TestActivateSuccessAndIssuedTokenWorks', 'TestActivateCodeCanBeUsedOnlyOnce'])
x('AU67 ErrInvalidCode даёт 400', F_ACT, 'case errors.Is(err, activation.ErrInvalidCode):\n\t\tc.JSON(http.StatusUnauthorized,',
  'case errors.Is(err, activation.ErrInvalidCode):\n\t\tc.JSON(http.StatusBadRequest,', [RT], ['TestActivateRefusalsLookTheSame', 'TestActivateCodeCanBeUsedOnlyOnce'])
x('AU68 отказ по лимиту даёт 429', F_ACT, 'res.ClientID)\n\t\tc.JSON(http.StatusUnauthorized,', 'res.ClientID)\n\t\tc.JSON(http.StatusTooManyRequests,',
  [RT], ['TestActivateDeviceLimit', 'TestActivateRefusalsLookTheSame'])
x('AU69 нет записи в журнал при лимите', F_ACT,
  'log.Printf("auth: активация отклонена: у клиента исчерпан лимит активных токенов, client_id=%s", res.ClientID)', '_ = res.ClientID',
  [RT], ['TestActivateLogsContainNoSecrets'])
x('AU70 таймаут обмена даёт 401', F_ACT,
  'log.Printf("auth: активация: превышено время ожидания базы или запрос прерван")\n\t\tc.JSON(http.StatusInternalServerError,',
  'log.Printf("auth: активация: превышено время ожидания базы или запрос прерван")\n\t\tc.JSON(http.StatusUnauthorized,',
  [RT], ['TestActivateTimesOutWhileWaitingForTheClientLock'])
x('AU71 в журнале нет SQLSTATE', F_ACT, 'log.Printf("auth: активация: ошибка базы данных, SQLSTATE %s", pgErr.Code)',
  'log.Printf("auth: активация: ошибка базы данных")', [RT], ['TestActivateDuplicateTokenHashNeverLeaksIntoLogs'])
x('AU72 обмен не на беззвучной сессии GORM', F_ACT, 'LogMode(logger.Silent)', 'LogMode(logger.Info)',
  [RT], ['TestActivateDuplicateTokenHashNeverLeaksIntoLogs', 'TestActivateDatabaseFailureLeavesCodeUsable', 'TestActivateLogsContainNoSecrets'])
x('AU73 тело: нет проверки хвоста после объекта', F_ACT, 'if _, err := dec.Token(); !errors.Is(err, io.EOF) {',
  'if _, err := dec.Token(); false && !errors.Is(err, io.EOF) {', [RT], ['TestActivateMalformedRequests'])
x('AU74 code: null не отвергается', F_ACT, 'string(raw.Code) == "null" || ', '', [RT], ['TestActivateMalformedRequests'])
x('AU75 device_label: err == nil -> err != nil', F_ACT, 'if normalized, err := models.NormalizeLabel(label, true); err == nil {',
  'if normalized, err := models.NormalizeLabel(label, true); err != nil {', [RT], ['TestActivateDeviceLabel'])
x('AU76 генератор токена: nil -> не nil', F_ACT, 'if newToken == nil {', 'if newToken != nil {', [RT], ['TestActivateSuccessAndIssuedTokenWorks'])
x('AU77 code: нет len(raw.Code)==0 (ожидаем эквивалент)', F_ACT, 'len(raw.Code) == 0 || ', '', [RT], ['TestActivateMalformedRequests'])
x('AU78 NormalizeLabel(label, false) (ожидаем эквивалент)', F_ACT, 'models.NormalizeLabel(label, true)', 'models.NormalizeLabel(label, false)',
  [RT], ['TestActivateDeviceLabel'])
x('AU161 хэш кода с пустым pepper', F_ACT, 'security.Hash(normalized, h.Pepper)', 'security.Hash(normalized, "")',
  [RT], ['TestActivateSuccessAndIssuedTokenWorks', 'TestActivateCodeCanBeUsedOnlyOnce'])
x('AU162 хэш токена с пустым pepper', F_ACT, 'security.Hash(plainToken, h.Pepper)', 'security.Hash(plainToken, "")',
  [RT], ['TestActivateSuccessAndIssuedTokenWorks'])

# ---------------------------------------------------------------- handlers/auth.go (Logout)
LO = ['TestLogout_RevokesOnlyCurrentToken']
x('AU79 Logout: id = ? OR true', F_LOGOUT, 'Where("id = ? AND revoked_at IS NULL", tokenID)', 'Where("(id = ? OR true) AND revoked_at IS NULL", tokenID)', [RT], LO)
x('AU80 Logout: revoked_at = NULL', F_LOGOUT, 'Update("revoked_at", gorm.Expr("now()"))', 'Update("revoked_at", nil)', [RT], LO)
x('AU81 Logout: 204 -> 200', F_LOGOUT, 'c.Status(http.StatusNoContent)', 'c.Status(http.StatusOK)', [RT], LO)
x('AU82 Logout: revoked_at IS NULL OR true (ожидаем эквивалент)', F_LOGOUT, 'Where("id = ? AND revoked_at IS NULL", tokenID)',
  'Where("id = ? AND (revoked_at IS NULL OR true)", tokenID)', [RT], LO)

# ---------------------------------------------------------------- accounts/tokens.go
LT = ['TestListTokensStatusesAndBoundaries']
RT_ = ['TestRevokeToken']
RA = ['TestRevokeAllTokensNeedsTheExactName']
x('AU83 Status: нет ветки активен', F_TOK, 'case r.Active:', 'case false:', [ACC], LT)
x('AU84 Status: RevokedAt != nil -> == nil', F_TOK, 'case r.RevokedAt != nil:\n\t\treturn "отозван"', 'case r.RevokedAt == nil:\n\t\treturn "отозван"', [ACC], LT)
x('AU85 active = true в списке', F_TOK, '` + models.ActiveTokenSQL + `', 'true', [ACC], LT)
x('AU86 фильтр списка по t.id', F_TOK, 'q += " WHERE t.client_id = ?"', 'q += " WHERE t.id = ?"', [ACC], ['TestListTokensFilterAndOrder'])
x('AU87 порядок списка без имени клиента', F_TOK, 'ORDER BY client_name, t.created_at DESC, t.id', 'ORDER BY t.created_at DESC, t.id', [ACC], ['TestListTokensFilterAndOrder'])
x('AU88 порядок списка: created_at ASC', F_TOK, 't.created_at DESC', 't.created_at ASC', [ACC], ['TestListTokensFilterAndOrder'])
x('AU89 отзыв токена: ActiveTokenSQL OR true', F_TOK, 'WHERE id = ? AND "+models.ActiveTokenSQL+" RETURNING id"',
  'WHERE id = ? AND ("+models.ActiveTokenSQL+" OR true) RETURNING id"', [ACC], RT_)
x('AU90 отзыв токена: id = ? OR true', F_TOK, 'WHERE id = ? AND "+models.ActiveTokenSQL+" RETURNING id"',
  'WHERE (id = ? OR true) AND "+models.ActiveTokenSQL+" RETURNING id"', [ACC], RT_)
x('AU91 отзыв токена: len(revoked)==1 -> ==0', F_TOK, 'case len(revoked) == 1:\n\t\treturn TokenRevoked', 'case len(revoked) == 0:\n\t\treturn TokenRevoked', [ACC], RT_)
x('AU92 отзыв токена: !found -> found', F_TOK, 'case !found:\n\t\treturn TokenNotFound', 'case found:\n\t\treturn TokenNotFound', [ACC], RT_)
x('AU93 отзыв токена: RevokedAt != nil -> == nil', F_TOK, 'case row.RevokedAt != nil:', 'case row.RevokedAt == nil:', [ACC], RT_)
x('AU94 план отзыва: ActiveTokenSQL OR true', F_TOK, 'AND "+models.ActiveTokenSQL, clientID).Scan(&plan.Active)',
  'AND ("+models.ActiveTokenSQL+" OR true)", clientID).Scan(&plan.Active)', [ACC], RA)
x('AU95 план отзыва: клиент не найден -> nil', F_TOK, 'return RevokeAllPlan{}, ErrClientNotFound', 'return RevokeAllPlan{}, nil', [ACC], ['TestRevokeAllTokensEdgeCases'])
x('AU96 отзыв всех: без блокировки клиента', F_TOK, 'SELECT name FROM clients WHERE id = ? FOR NO KEY UPDATE', 'SELECT name FROM clients WHERE id = ?', [ACC], RA + ['TestRevokeAllTokensWaitsForAnExchangeInProgress'])
x('AU97 отзыв всех: имя сравнивается по длине', F_TOK, 'if names[0] != confirmName {', 'if len(names[0]) != len(confirmName) {', [ACC], RA)
x('AU98 отзыв всех: != -> ==', F_TOK, 'if names[0] != confirmName {', 'if names[0] == confirmName {', [ACC], RA + ['TestRevokeAllTokensEdgeCases'])
x('AU99 отзыв всех: client_id = ? OR true', F_TOK, 'updated_at = now() WHERE client_id = ? AND "+models.ActiveTokenSQL, clientID)',
  'updated_at = now() WHERE (client_id = ? OR true) AND "+models.ActiveTokenSQL, clientID)', [ACC], RA)
x('AU100 отзыв всех: ActiveTokenSQL OR true', F_TOK, 'updated_at = now() WHERE client_id = ? AND "+models.ActiveTokenSQL, clientID)',
  'updated_at = now() WHERE client_id = ? AND ("+models.ActiveTokenSQL+" OR true)", clientID)', [ACC], RA)
x('AU101 отзыв всех: счётчик отозванных = 0', F_TOK, 'res.Revoked = r.RowsAffected', 'res.Revoked = 0', [ACC], RA)

# ---------------------------------------------------------------- accounts/codes.go
x('AU102 список кодов: ActiveCodeSQL OR true', F_COD, 'FROM activation_codes c WHERE "+models.ActiveCodeSQL, []any(nil)',
  'FROM activation_codes c WHERE ("+models.ActiveCodeSQL+" OR true)", []any(nil)', [ACC], ['TestListCodesOnlyActive'])
x('AU103 список кодов: c.client_id = ? OR true', F_COD, 'q += " AND c.client_id = ?"', 'q += " AND (c.client_id = ? OR true)"', [ACC], ['TestListCodesFilterByClient'])
x('AU104 список кодов: created_at ASC', F_COD, 'c.created_at DESC', 'c.created_at ASC', [ACC], ['TestListCodesOnlyActive', 'TestListCodesFilterByClient', 'TestListCodesShowsNewestFirst'])
x('AU105 отзыв кода: ActiveCodeSQL OR true', F_COD, 'WHERE id = ? AND "+models.ActiveCodeSQL+" RETURNING id"',
  'WHERE id = ? AND ("+models.ActiveCodeSQL+" OR true) RETURNING id"', [ACC], ['TestRevokeCodeOutcomes'])
x('AU106 отзыв кода: len(revoked)==1 -> ==0', F_COD, 'case len(revoked) == 1:\n\t\treturn CodeRevoked', 'case len(revoked) == 0:\n\t\treturn CodeRevoked', [ACC], ['TestRevokeCodeOutcomes'])
x('AU107 отзыв кода: d.Used -> d.Revoked', F_COD, 'case d.Used:', 'case d.Revoked:', [ACC], ['TestRevokeCodeOutcomes'])
x('AU108 отзыв кода: порядок d.Used и d.Revoked (ожидаем эквивалент)', F_COD,
  'case d.Used:\n\t\treturn CodeUsed, row, nil\n\tcase d.Revoked:\n\t\treturn CodeAlreadyRevoked, row, nil',
  'case d.Revoked:\n\t\treturn CodeAlreadyRevoked, row, nil\n\tcase d.Used:\n\t\treturn CodeUsed, row, nil', [ACC], ['TestRevokeCodeOutcomes'])

# ---------------------------------------------------------------- accounts/format.go
x('AU109 Sanitize: !IsControl вместо IsPrint', F_FMT, 'if unicode.IsPrint(r) {', 'if !unicode.IsControl(r) {', [ACC], ['TestSanitize', 'TestPrintTokensLayout'])
x('AU110 Sanitize: без TrimSpace', F_FMT, 'out := strings.TrimSpace(b.String())', 'out := b.String()', [ACC], ['TestSanitize'])
x('AU111 FormatTime: без UTC', F_FMT, 't.UTC().Format(', 't.Format(', [ACC], ['TestFormatTimeIsUTC'])
x('AU112 FormatTime: формат с секундами', F_FMT, '"2006-01-02 15:04"', '"2006-01-02 15:04:05"', [ACC], ['TestFormatTimeIsUTC', 'TestPrintTokensLayout', 'TestPrintRevocationMessages'])
x('AU113 заголовок без «точность до суток»', F_FMT, '"ПОСЛЕДНЕЕ ИСПОЛЬЗОВАНИЕ (UTC, точность до суток)"', '"ПОСЛЕДНЕЕ ИСПОЛЬЗОВАНИЕ (UTC)"', [ACC], ['TestPrintTokensLayout'])
x('AU114 столбец клиента: withClient инвертирован', F_FMT, 'if withClient {\n\t\theader = append(header, "КЛИЕНТ")',
  'if !withClient {\n\t\theader = append(header, "КЛИЕНТ")', [ACC], ['TestPrintTokensLayout', 'TestPrintCodesLayout'], count=2)

# ---------------------------------------------------------------- cmd/tokens/main.go
x('AU115 needID: revoke с --all вместо без --all', F_CMD, 'needID := cmd.name == "revoke-code" || (cmd.name == "revoke" && !cmd.all)',
  'needID := cmd.name == "revoke-code" || (cmd.name == "revoke" && cmd.all)', [TOK], ['TestUsageErrorsExitWith2AndDoNotOpenTheDatabase', 'TestRevokeTokenExitCodes'])
x('AU116 revoke --all без --client не отвергается', F_CMD, 'case cmd.all && cmd.client == nil:', 'case false:', [TOK], ['TestUsageErrorsExitWith2AndDoNotOpenTheDatabase'])
x('AU117 --confirm-name без --all не отвергается', F_CMD, 'case !cmd.all && (cmd.client != nil || cmd.confirm != ""):', 'case !cmd.all && (cmd.client != nil):',
  [TOK], ['TestUsageErrorsExitWith2AndDoNotOpenTheDatabase'])
x('AU118 справка: код 0 -> 2', F_CMD, 'fmt.Fprint(out, usage)\n\t\treturn 0', 'fmt.Fprint(out, usage)\n\t\treturn 2', [TOK], ['TestHelpExitsWith0'])
x('AU119 неверное использование: код 2 -> 1', F_CMD, 'err, usage)\n\t\treturn 2', 'err, usage)\n\t\treturn 1', [TOK], ['TestUsageErrorsExitWith2AndDoNotOpenTheDatabase'])
x('AU120 сбой подключения: код 1 -> 0', F_CMD, 'не удалось подключиться к базе")\n\t\t}\n\t\treturn 1', 'не удалось подключиться к базе")\n\t\t}\n\t\treturn 0',
  [TOK], ['TestDatabaseFailures', 'TestConnectFromConfigNeverPrintsCredentials'])
x('AU121 нет строки «Работаю на»', F_CMD, 'fmt.Fprintf(out, "Работаю на: %s\\n", target)', '_ = target', [TOK], ['TestListAndCodesPrintTheDatabaseAndRows'])
x('AU122 журнал GORM не беззвучный (запросы tokens не содержат секретов)', F_CMD, 'logger.Default.LogMode(logger.Silent)', 'logger.Default.LogMode(logger.Info)',
  [TOK], ['TestNoSecretsInAnyOutput', 'TestDatabaseFailures'])
x('AU123 сбой БД: код 1 -> 0', F_CMD, 'reportDBError(errOut, err)\n\t\treturn 1', 'reportDBError(errOut, err)\n\t\treturn 0', [TOK], ['TestDatabaseFailures'])
x('AU124 revoke: «не найден» даёт код 0', F_CMD, 'if outcome == accounts.TokenNotFound {\n\t\t\treturn 1, nil', 'if outcome == accounts.TokenNotFound {\n\t\t\treturn 0, nil',
  [TOK], ['TestRevokeTokenExitCodes'])
x('AU125 revoke-code: использованный даёт код 0', F_CMD, 'if outcome == accounts.CodeNotFound || outcome == accounts.CodeUsed {', 'if outcome == accounts.CodeNotFound {',
  [TOK], ['TestRevokeCodeExitCodes'])
x('AU126 revoke --all без подтверждения проходит дальше', F_CMD, 'if cmd.confirm == "" {', 'if false {', [TOK], ['TestRevokeAllNeedsTheExactClientName'])
x('AU127 revoke --all: несовпадение имени даёт код 0', F_CMD, 'регистр и пробелы значимы). Ничего не изменено.")\n\t\treturn 1, nil',
  'регистр и пробелы значимы). Ничего не изменено.")\n\t\treturn 0, nil', [TOK], ['TestRevokeAllNeedsTheExactClientName'])
x('AU128 revoke --all: в сообщении 0 вместо числа', F_CMD, 'res.Revoked, accounts.Sanitize(res.ClientName))', '0, accounts.Sanitize(res.ClientName))',
  [TOK], ['TestRevokeAllNeedsTheExactClientName'])
x('AU129 нет ветки «схема устарела»', F_CMD, 'case errors.As(err, &pgErr) && (pgErr.Code == "42P01" || pgErr.Code == "42703"):', 'case false:',
  [TOK], ['TestDatabaseFailures'])
x('AU130 operationTimeout 30 с -> 300 с (ожидаем эквивалент)', F_CMD, 'const operationTimeout = 30 * time.Second', 'const operationTimeout = 300 * time.Second',
  [TOK], ['TestRevokeAllNeedsTheExactClientName', 'TestDatabaseFailures'])

# ---------------------------------------------------------------- security/tokens.go
CODEFMT = ['TestGenerateActivationCodeFormat', 'TestIsValidActivationCode']
NORM = ['TestNormalizeActivationCode', 'TestNormalizeActivationCodeUppercasesOnlyASCII']
x('AU131 алфавит без Z', F_SEC, 'const codeAlphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXYZ"', 'const codeAlphabet = "23456789ABCDEFGHJKLMNPQRSTUVWXY"', [SEC], CODEFMT)
x('AU132 групп 3 -> 2', F_SEC, 'const groups = 3', 'const groups = 2', [SEC], CODEFMT)
x('AU133 длина группы 4 -> 5', F_SEC, 'const groupLen = 4', 'const groupLen = 5', [SEC], CODEFMT)
x('AU134 нормализация: дефис не убирается', F_SEC, "if r == '-' || unicode.IsSpace(r) {", 'if unicode.IsSpace(r) {', [SEC], NORM)
x('AU135 нормализация: только ASCII-пробелы', F_SEC, "if r == '-' || unicode.IsSpace(r) {", "if r == '-' || (unicode.IsSpace(r) && r < 128) {", [SEC], NORM)
x('AU136 нормализация: r > a вместо >=', F_SEC, "if r >= 'a' && r <= 'z' {", "if r > 'a' && r <= 'z' {", [SEC], NORM)
x('AU137 нормализация: r < z вместо <=', F_SEC, "if r >= 'a' && r <= 'z' {", "if r >= 'a' && r < 'z' {", [SEC], NORM)
x('AU138 нормализация: += вместо -=', F_SEC, "r -= 'a' - 'A'", "r += 'a' - 'A'", [SEC], NORM)
x('AU139 проверка формата: != 12 -> < 12', F_SEC, 'if len(normalized) != 12 {', 'if len(normalized) < 12 {', [SEC], ['TestIsValidActivationCode'])
x('AU140 проверка формата: < 0 -> <= 0', F_SEC, 'if strings.IndexByte(codeAlphabet, normalized[i]) < 0 {', 'if strings.IndexByte(codeAlphabet, normalized[i]) <= 0 {',
  [SEC], ['TestIsValidActivationCode'])
x('AU141 токен 32 -> 31 байт', F_SEC, 'buf := make([]byte, 32)', 'buf := make([]byte, 31)', [SEC], ['TestGenerateAuthToken'])
x('AU142 HMAC: ключ и значение местами', F_SEC, 'mac := hmac.New(sha256.New, []byte(pepper))\n\tmac.Write([]byte(value))',
  'mac := hmac.New(sha256.New, []byte(value))\n\tmac.Write([]byte(pepper))', [SEC], ['TestHash'])

# ---------------------------------------------------------------- models/label.go
LBL = ['TestNormalizeLabel']
x('AU143 MaxLabelLength 64 -> 63', F_LBL, 'const MaxLabelLength = 64', 'const MaxLabelLength = 63', [MOD], LBL)
x('AU144 MaxLabelLength 64 -> 65', F_LBL, 'const MaxLabelLength = 64', 'const MaxLabelLength = 65', [MOD], LBL)
x('AU145 без TrimSpace', F_LBL, 'label := strings.TrimSpace(raw)', 'label := raw + strings.TrimSpace("")', [MOD], LBL)
x('AU146 без проверки UTF-8', F_LBL, 'if !utf8.ValidString(label) {', 'if false {', [MOD], LBL)
x('AU147 пустая метка: && -> ||', F_LBL, 'if label == "" && !allowEmpty {', 'if label == "" || !allowEmpty {', [MOD], LBL)
x('AU148 длина: > -> >=', F_LBL, 'if utf8.RuneCountInString(label) > MaxLabelLength {', 'if utf8.RuneCountInString(label) >= MaxLabelLength {', [MOD], LBL)
x('AU149 длина в байтах вместо символов', F_LBL, 'if utf8.RuneCountInString(label) > MaxLabelLength {', 'if len(label) > MaxLabelLength {', [MOD], LBL)
x('AU150 печатные символы: IsControl вместо !IsPrint', F_LBL, 'if !unicode.IsPrint(r) {', 'if unicode.IsControl(r) {', [MOD], LBL)

# ---------------------------------------------------------------- config.go, issuecode
x('AU151 потолок TTL: > -> >=', F_CFG, 'if parsed > MaxAuthTokenLifetimeDays {', 'if parsed >= MaxAuthTokenLifetimeDays {', [CFG], ['TestAuthTokenTTLDays'])
x('AU152 потолок 365 -> 366', F_CFG, 'const MaxAuthTokenLifetimeDays = 365', 'const MaxAuthTokenLifetimeDays = 366', [CFG], ['TestAuthTokenTTLDays'])
x('AU153 срок кода 24 -> 48 ч', F_ISS, 'const activationCodeTTL = 24 * time.Hour', 'const activationCodeTTL = 48 * time.Hour', [ISS], ['TestIssueActivationCode'])
x('AU154 хэш кода без нормализации', F_ISS, 'security.Hash(security.NormalizeActivationCode(plainCode), pepper)', 'security.Hash(plainCode, pepper)',
  [ISS], ['TestIssueActivationCode'])

# ---------------------------------------------------------------- добавлено после согласования плана
x('AU155 нет c.Set(ctxTokenID)', F_AUTH, '\t\tc.Set(ctxTokenID, authToken.ID)\n', '', [RT], ['TestLogout_RevokesOnlyCurrentToken'])
x('AU156 abortUnauthorized: 401 -> 403', F_AUTH, 'c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": "unauthorized"})',
  'c.AbortWithStatusJSON(http.StatusForbidden, gin.H{"error": "unauthorized"})', [RT], ['TestMe_RejectedTokens', 'TestLogout_WithoutTokenIsUnauthorized'])
x('AU157 сбой БД в RequireAuth: 500 -> 401', F_AUTH, 'c.AbortWithStatusJSON(http.StatusInternalServerError, gin.H{"error": "internal_error"})',
  'c.AbortWithStatusJSON(http.StatusUnauthorized, gin.H{"error": "internal_error"})', [RT], ['TestMe_DatabaseErrorIsInternalError'])
x('AU158 extendToken: id = ? OR true', F_AUTH, 'WHERE id = ? AND `+models.ActiveTokenSQL+`', 'WHERE (id = ? OR true) AND `+models.ActiveTokenSQL+`',
  [MW, RT], ['TestExtendTokenFirstUse', 'TestExtendTokenDayBoundary', 'TestExtendTokenParallelWritesOnce', 'TestExtendTokenTouchesOnlyItsOwnToken', 'TestSlidingTokenIsNotWrittenMoreThanOncePerDay'])
x('AU159 нет res.ClientID = clientID', F_EX, 'res.ClientID = clientID', '_ = clientID', [ACT], ['TestExchangeDeviceLimit', 'TestExchangeIssuesTokenWithDatabaseClock'])
x('AU160 владелец кода: code_hash = ? OR true', F_EX, 'Where("code_hash = ?", in.CodeHash).Pluck(', 'Where("(code_hash = ? OR true)", in.CodeHash).Pluck(',
  [ACT, RT], ['TestExchangeLimitIsPerClient', 'TestExchangeRefusesUnusableCodes', 'TestActivateTokenBelongsToTheCodesClient', 'TestActivateRefusalsLookTheSame'])


FULL = os.environ.get('AUTH_FULL') == '1'
BASE_PKGS = [ACT, MW, RT, ACC, SEC, MOD, CFG, TOK, ISS, './internal/handlers', './internal/testutil', './internal/db']


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def test_cmd(pkgs, runs):
    cmd = ['go', 'test', '-race', '-count=1', '-timeout', '300s', '-p', '1', '-failfast']
    if runs and not FULL:
        cmd += ['-run', '^(' + '|'.join(runs) + ')$']
    return cmd + pkgs


def main():
    base = run(['go', 'test', '-race', '-count=1', '-timeout', '600s', '-p', '1'] + BASE_PKGS)
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    files = sorted({m[0] for m in M})
    orig = {f: open(f, encoding='utf-8').read() for f in files}
    for f in files:
        shutil.copy(f, f + '.orig')
    try:
        for fname, name, pairs, pkgs, runs in M:
            if len(sys.argv) > 1 and not name.startswith(tuple(sys.argv[1:])):
                continue
            text, bad = orig[fname], None
            for pair in pairs:
                old, new = pair[0], pair[1]
                want = pair[2] if len(pair) > 2 else 1
                if text.count(old) != want:
                    bad = 'шаблон найден %d раз (ожидалось %d)' % (text.count(old), want)
                    break
                text = text.replace(old, new)
            if bad:
                print('ШАБЛОН НЕ НАЙДЕН   %s (%s)' % (name, bad), flush=True)
                continue
            open(fname, 'w', encoding='utf-8').write(text)
            started = time.time()
            try:
                vet = run(['go', 'vet', './...'])
                if vet.returncode != 0:
                    why = next((l.strip() for l in (vet.stdout + vet.stderr).splitlines() if '.go:' in l), '')
                    print('НЕ КОМПИЛИРУЕТСЯ   %s: %s' % (name, why), flush=True)
                    continue
                out = run(test_cmd(pkgs, runs))
                body = out.stdout + out.stderr
                first = next((l for l in body.splitlines() if l.startswith('--- FAIL') or l.startswith('panic')), '')
                took = ' [%d с]' % (time.time() - started)
                if out.returncode != 0 and not first and '[build failed]' in body:
                    print('НЕ КОМПИЛИРУЕТСЯ   %s (сборка тестов)%s' % (name, took), flush=True)
                else:
                    print(('ПОЙМАНА            ' if out.returncode != 0 and first else 'НЕ ПОЙМАНА         ') + name + ': ' + first + took, flush=True)
            finally:
                open(fname, 'w', encoding='utf-8').write(orig[fname])
    finally:
        for f in files:
            shutil.copy(f + '.orig', f)
            os.remove(f + '.orig')
    ok = all(open(f, encoding='utf-8').read() == t for f, t in orig.items())
    print('файлы восстановлены' if ok else 'ОШИБКА: файлы отличаются', flush=True)


main()
