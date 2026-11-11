# -*- coding: utf-8 -*-
import os, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
ROUTER = B + '/internal/router/router.go'
SUB = B + '/internal/subscription/subscription.go'
ADMIN = B + '/internal/subscription/admin.go'
MW = B + '/internal/middleware/subscription.go'
ME = B + '/internal/handlers/me.go'
CMD = B + '/cmd/subscription/main.go'

# Подписка клиента (бэкенд, ТЗ «Биллинг»): правило статуса и чтение даты (internal/subscription), замок
# middleware.RequireSubscription, его место в router.go (какие маршруты закрыты, порядок с лимитом, что остаётся
# открытым), поля subscription и payment в GET /v1/me, запись даты командой cmd/subscription.
#
# Формат: (файл, "номер имя", [(было, стало[, число_вхождений])], [пакеты_тестов]). На каждого мутанта идёт
# `go vet ./...`, затем `go test <пакеты> -count=1 -p 1 -timeout 300s` БЕЗ -race (тесты ходят в базу, под -race прогон
# в несколько раз дольше, а на то, поймана ли правка, режим не влияет). Пакеты мутанта: файл правки плюс всё, что на
# него опирается. Номера присваиваются по порядку, порядок менять нельзя (журнал эквивалентов ссылается на них).
P_ROUTER = ['./internal/router']
P_MW = ['./internal/middleware', './internal/router']
P_SUB = ['./internal/subscription', './internal/middleware', './internal/router', './cmd/subscription']
P_ADMIN = ['./internal/subscription', './cmd/subscription']
P_ME = ['./internal/handlers', './internal/router']
P_CMD = ['./cmd/subscription']

M = []


def x(f, name, pairs, pkgs):
    M.append((f, name, pairs, pkgs))


# --- A. какие маршруты закрыты замком (router.go)
for i, r in enumerate(['balance', 'receivables', 'payables', 'deadlines', 'expenses', 'profit'], 1):
    x(ROUTER, 'SB%d маршрут %s вне замка' % (i, r), [('reportsGroup.GET("/%s"' % r, 'protected.GET("/reports/%s"' % r)], P_ROUTER)
x(ROUTER, 'SB7 daily-insight вне замка', [('assistantGroup.GET("/daily-insight"', 'protected.GET("/assistant/daily-insight"')], P_ROUTER)
x(ROUTER, 'SB8 ask вне замка', [('assistantGroup.POST("/ask"', 'protected.POST("/assistant/ask"')], P_ROUTER)
x(ROUTER, 'SB9 вся группа отчётов без замка', [('reportsGroup := protected.Group("/reports", requireSubscription)', 'reportsGroup := protected.Group("/reports")')], P_ROUTER)
x(ROUTER, 'SB10 вся группа ассистента без замка', [('assistantGroup := protected.Group("/assistant", requireSubscription)', 'assistantGroup := protected.Group("/assistant")')], P_ROUTER)
# --- B. граница дня окончания и сравнение дат (subscription.go)
x(SUB, 'SB11 в день окончания уже закрыто', [('if paidUntil.Before(today) {', 'if !today.Before(*paidUntil) {')], P_SUB)
x(SUB, 'SB12 открыто ещё и на следующий день', [('if paidUntil.Before(today) {', 'if paidUntil.AddDays(1).Before(today) {')], P_SUB)
x(SUB, 'SB13 Before: нестрогое сравнение', [('return d.key() < other.key()', 'return d.key() <= other.key()')], P_SUB)
x(SUB, 'SB14 Before: ключ без месяца', [('int(d.Month)*100', '0')], P_SUB)
x(SUB, 'SB15 Before: неверный вес года', [('d.Year*10000', 'd.Year*100')], P_SUB)
x(SUB, 'SB16 Before: ключ без дня', [('+ d.Day }', '}')], P_SUB)
# --- C. сбой чтения подписки закрывает доступ (middleware/subscription.go, subscription.go)
x(MW, 'SB17 ошибка базы пропускает дальше', [('c.AbortWithStatusJSON(http.StatusServiceUnavailable, gin.H{"error": "subscription_unavailable"})\n\t\t\treturn', 'c.Next()\n\t\t\treturn')], P_MW)
x(MW, 'SB18 ошибка базы даёт 500 вместо 503', [('http.StatusServiceUnavailable', 'http.StatusInternalServerError')], P_MW)
x(SUB, 'SB19 клиент не найден считается активным', [('if len(rows) != 1 {\n\t\treturn Info{}, ErrClientNotFound\n\t}\n\treturn InfoOf', 'if len(rows) != 1 {\n\t\treturn Info{Status: Active}, nil\n\t}\n\treturn InfoOf')], P_SUB)
x(MW, 'SB20 тело 503 другое', [('gin.H{"error": "subscription_unavailable"}', 'gin.H{"error": "unavailable"}')], P_MW)
x(MW, 'SB21 нет client id: пропускается дальше', [('if !ok || clientID == uuid.Nil {', 'if (!ok || clientID == uuid.Nil) && false {')], P_MW)
x(MW, 'SB22 нулевой client id не отвергается', [('if !ok || clientID == uuid.Nil {', 'if !ok || (clientID == uuid.Nil && false) {')], P_MW)
# --- D. что остаётся открытым при неактивной подписке (router.go)
x(ROUTER, 'SB23 /me за замком', [('protected.GET("/me", (&handlers', 'protected.GET("/me", middleware.RequireSubscription(db, now), (&handlers')], P_ROUTER)
x(ROUTER, 'SB24 logout за замком', [('protected.POST("/auth/logout", authHandler.Logout)', 'protected.POST("/auth/logout", middleware.RequireSubscription(db, now), authHandler.Logout)')], P_ROUTER)
# --- E. московская граница суток (subscription.go)
for i, z in enumerate(['UTC', 'Asia/Yekaterinburg', 'Europe/Kaliningrad'], 25):
    x(SUB, 'SB%d зона %s' % (i, z), [('const ZoneName = "Europe/Moscow"', 'const ZoneName = "%s"' % z)], P_SUB)
x(SUB, 'SB28 «сегодня» без перевода в Москву', [('return DateOf(now.In(moscow))', 'return DateOf(now)')], P_SUB)
# --- F. порядок замка и лимита ассистента (router.go)
x(ROUTER, 'SB29 замок после лимита ассистента', [
    ('assistantGroup := protected.Group("/assistant", requireSubscription)', 'assistantGroup := protected.Group("/assistant")'),
    ('assistantGroup.GET("/daily-insight", middleware.RateLimitPerClient(insightLimiter), ', 'assistantGroup.GET("/daily-insight", middleware.RateLimitPerClient(insightLimiter), requireSubscription, '),
    ('assistantGroup.POST("/ask", middleware.RateLimitPerClient(askLimiter), ', 'assistantGroup.POST("/ask", middleware.RateLimitPerClient(askLimiter), requireSubscription, '),
], P_ROUTER)
# --- G. статусы и ответ замка
x(SUB, 'SB30 «не оформлена» считается активной', [('if paidUntil == nil {\n\t\treturn None', 'if paidUntil == nil {\n\t\treturn Active')], P_SUB)
x(SUB, 'SB31 истёкшая считается «не оформлена»', [('return Expired\n\t}\n\treturn Active', 'return None\n\t}\n\treturn Active')], P_SUB)
x(MW, 'SB32 нет Cache-Control: no-store', [('\t\tc.Header("Cache-Control", "no-store")\n', '')], P_MW)
x(MW, 'SB33 нет Pragma: no-cache', [('\t\tc.Header("Pragma", "no-cache")\n', '')], P_MW)
x(MW, 'SB34 403 заменён на 402', [('http.StatusForbidden', 'http.StatusPaymentRequired')], P_MW)
x(MW, 'SB35 тело 403 другое', [('gin.H{"error": "subscription_inactive"}', 'gin.H{"error": "inactive"}')], P_MW)
x(MW, 'SB36 истёкшая пропускается (закрыта только «не оформлена»)', [('if info.Status != subscription.Active {', 'if info.Status == subscription.None {')], P_MW)
x(MW, 'SB37 «не оформлена» пропускается (закрыта только истёкшая)', [('if info.Status != subscription.Active {', 'if info.Status == subscription.Expired {')], P_MW)
x(MW, 'SB38 время замка — не поданные часы', [('subscription.Load(quiet.WithContext(c.Request.Context()), clientID, now())', 'subscription.Load(quiet.WithContext(c.Request.Context()), clientID, time.Now())')], P_MW)
x(MW, 'SB39 текст ошибки базы в журнал', [('log.Printf("subscription: не удалось прочитать подписку: ошибка базы данных, доступ закрыт")', 'log.Printf("subscription: не удалось прочитать подписку: %v", err)')], P_MW)
x(MW, 'SB40 SQLSTATE в журнале заменён текстом ошибки', [('ошибка базы данных, SQLSTATE %s, доступ закрыт", pgErr.Code)', 'ошибка базы данных: %v, доступ закрыт", pgErr)')], P_MW)
# --- H. /me (handlers/me.go)
x(ME, 'SB41 paid_until всегда null', [('paidUntil = &s', '_ = s')], P_ME)
x(ME, 'SB42 sbp_phone без omitempty', [('`json:"sbp_phone,omitempty"`', '`json:"sbp_phone"`')], P_ME)
x(ME, 'SB43 amount_rub без omitempty', [('`json:"amount_rub,omitempty"`', '`json:"amount_rub"`')], P_ME)
x(ME, 'SB44 support_contact без omitempty', [('`json:"support_contact,omitempty"`', '`json:"support_contact"`')], P_ME)
x(ME, 'SB45 реквизиты пишутся в журнал', [('\tnow := time.Now\n', '\tlog.Printf("me: payment %+v %s %s", h.Payment, h.Payment.SBPPhone, h.Payment.SupportContact)\n\tnow := time.Now\n')], P_ME)
x(ME, 'SB46 лишнее поле в /me', [('\tName         string         `json:"name"`', '\tName         string         `json:"name"`\n\tClientID     string         `json:"client_id"`')], P_ME)
x(ME, 'SB47 industry пропадает из /me', [('`json:"industry"`', '`json:"-"`')], P_ME)
x(ME, 'SB48 статус /me — всегда active', [('Subscription: meSubscription{Status: info.Status, PaidUntil: paidUntil}', 'Subscription: meSubscription{Status: subscription.Active, PaidUntil: paidUntil}')], P_ME)
x(ME, 'SB49 /me считает статус по часам хоста, не по поданным', [('info := subscription.InfoOf(client.PaidUntil, now())', '_ = now\n\tinfo := subscription.InfoOf(client.PaidUntil, time.Now())')], P_ME)
x(ME, 'SB50 сумма оплаты не отдаётся', [('AmountRub:      h.Payment.AmountRub,\n', '')], P_ME)
x(ME, 'SB51 контакт поддержки не отдаётся', [('SupportContact: h.Payment.SupportContact,\n', '')], P_ME)
x(ME, 'SB52 номер СБП не отдаётся', [('SBPPhone:       h.Payment.SBPPhone,\n', '')], P_ME)
x(SUB, 'SB53 дата paid_until в /me теряется (InfoOf без даты)', [('return Info{Status: StatusOf(d, Today(now)), PaidUntil: d}', 'return Info{Status: StatusOf(d, Today(now))}')], P_SUB)
# --- I. запись даты (subscription/admin.go)
x(ADMIN, 'SB54 set без привязки к клиенту (всем клиентам)', [('"UPDATE clients SET paid_until = ?, updated_at = now() WHERE id = ?", value, clientID)', '"UPDATE clients SET paid_until = ?, updated_at = now() WHERE ? = ?", value, clientID, clientID)')], P_ADMIN)
x(ADMIN, 'SB55 set пишет дату со сдвигом на день', [('value = until.Time()', 'value = until.AddDays(1).Time()')], P_ADMIN)
x(ADMIN, 'SB56 Set не отвергает отсутствующего клиента', [('if len(rows) != 1 {\n\t\t\treturn ErrClientNotFound\n\t\t}', 'if len(rows) != 1 {\n\t\t\treturn nil\n\t\t}')], P_ADMIN)
x(ADMIN, 'SB57 Set: прежнее значение не читается', [('Before: dateOf(rows[0].PaidUntil), After: until}', 'Before: nil, After: until}')], P_ADMIN)
x(ADMIN, 'SB58 clear не очищает (пишется сегодняшнее значение)', [('if until != nil {\n\t\t\tvalue = until.Time()\n\t\t}', 'value = until.Time()')], P_ADMIN)
x(ADMIN, 'SB59 Set не проверяет число изменённых строк', [('if upd.RowsAffected != 1 {', 'if false {')], P_ADMIN)
x(ADMIN, 'SB60 Get не отвергает отсутствующего клиента', [('if len(rows) != 1 {\n\t\treturn ClientSubscription{}, ErrClientNotFound\n\t}\n\td := dateOf', 'if len(rows) == 0 {\n\t\treturn ClientSubscription{}, ErrClientNotFound\n\t}\n\td := dateOf')], P_ADMIN)
x(ADMIN, 'SB61 запись без блокировки строки клиента', [(' FOR NO KEY UPDATE"', '"')], P_ADMIN)
# --- J. разбор даты и формат (subscription.go)
x(SUB, 'SB62 ParseDate принимает дату без нулей', [('time.Parse("2006-01-02", s)', 'time.Parse("2006-1-2", s)')], P_SUB)
x(SUB, 'SB63 String без нулей в месяце и дне', [('"%04d-%02d-%02d"', '"%04d-%d-%d"')], P_SUB)
x(SUB, 'SB64 Time() не в UTC', [('time.Date(d.Year, d.Month, d.Day, 0, 0, 0, 0, time.UTC)', 'time.Date(d.Year, d.Month, d.Day, 0, 0, 0, 0, moscow)')], P_SUB)
x(SUB, 'SB65 AddDays идёт в обратную сторону', [('d.Time().AddDate(0, 0, n)', 'd.Time().AddDate(0, 0, -n)')], P_SUB)
# --- K. команда cmd/subscription (main.go)
x(CMD, 'SB66 не-UUID клиента принимается как нулевой', [('return command{}, usageError("--client должен быть UUID клиента")', 'id = uuid.Nil')], P_CMD)
x(CMD, 'SB67 --client не обязателен', [('if client == "" {', 'if false {')], P_CMD)
x(CMD, 'SB68 set без --until разрешён', [('if until == "" {', 'if false {')], P_CMD)
x(CMD, 'SB69 лишние аргументы игнорируются', [('if len(fs.Args()) != 0 {', 'if false {')], P_CMD)
x(CMD, 'SB70 неверное использование даёт код 1', [('fmt.Fprintf(errOut, "Ошибка: %v\\n\\n%s", err, usage)\n\t\treturn 2', 'fmt.Fprintf(errOut, "Ошибка: %v\\n\\n%s", err, usage)\n\t\treturn 1')], P_CMD)
x(CMD, 'SB71 справка даёт код 2', [('fmt.Fprint(out, usage)\n\t\treturn 0', 'fmt.Fprint(out, usage)\n\t\treturn 2')], P_CMD)
x(CMD, 'SB72 клиент не найден даёт код 0', [('fmt.Fprintln(errOut, "Клиент с таким id не найден. Ничего не изменено.")\n\t\treturn 1, nil', 'fmt.Fprintln(errOut, "Клиент с таким id не найден. Ничего не изменено.")\n\t\treturn 0, nil')], P_CMD)
x(CMD, 'SB73 предупреждение печатается и при активной подписке', [('if status != subscription.Active {', 'if status == subscription.Active {')], P_CMD)
x(CMD, 'SB74 имя клиента печатается без очистки', [('accounts.Sanitize(res.ClientName)', 'accounts.Sanitize("")+res.ClientName')], P_CMD)
x(CMD, 'SB75 «Было» печатается и для show', [('if cmd.name != "show" {', 'if true {')], P_CMD)
x(CMD, 'SB76 статус считается по часам хоста', [('today := subscription.Today(now)', 'today := subscription.Today(time.Now())')], P_CMD)
x(CMD, 'SB77 ошибка базы печатается с текстом', [('fmt.Fprintln(w, "Ошибка базы данных.")', 'fmt.Fprintln(w, "Ошибка базы данных:", err)')], P_CMD)
x(CMD, 'SB78 ошибка базы (код с кодом SQLSTATE) без кода', [('fmt.Fprintf(w, "Ошибка базы данных, SQLSTATE %s.\\n", pgErr.Code)', 'fmt.Fprintf(w, "Ошибка базы данных, SQLSTATE %s.\\n", pgErr)')], P_CMD)
x(CMD, 'SB79 старая схема не распознаётся', [('(pgErr.Code == "42P01" || pgErr.Code == "42703")', '(pgErr.Code == "42P01")')], P_CMD)
x(CMD, 'SB80 сбой базы даёт код 0', [('reportDBError(errOut, err)\n\t\treturn 1', 'reportDBError(errOut, err)\n\t\treturn 0')], P_CMD)
x(CMD, 'SB81 сбой подключения даёт код 2', [('fmt.Fprintln(errOut, "Ошибка: не удалось подключиться к базе")\n\t\t}\n\t\treturn 1', 'fmt.Fprintln(errOut, "Ошибка: не удалось подключиться к базе")\n\t\t}\n\t\treturn 2')], P_CMD)
x(CMD, 'SB82 clear пишет не nil', [('res, err = subscription.Set(gdb, cmd.client, nil)', 'res, err = subscription.Set(gdb, cmd.client, cmd.until)')], P_CMD)
x(CMD, 'SB83 safeError выводится и для чужих ошибок', [('if errors.As(err, &safe) {', 'if true {')], P_CMD)
x(CMD, 'SB84 дата разбирается без проверки (ошибка проглочена)', [('return command{}, usageError("--until: " + err.Error())', 'd = subscription.Date{}')], P_CMD)
M = [m for m in M if m]


def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def test_cmd(pkgs):
    return ['go', 'test'] + pkgs + ['-count=1', '-p', '1', '-timeout', '300s']


def main():
    allpk = sorted({p for m in M for p in m[3]})
    base = run(test_cmd(allpk))
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    files = sorted({m[0] for m in M})
    orig = {f: open(f, encoding='utf-8').read() for f in files}
    for f in files:
        shutil.copy(f, f + '.orig')
    try:
        for fname, name, pairs, pkgs in M:
            if len(sys.argv) > 1 and not name.startswith(tuple(sys.argv[1:])):
                continue
            text, bad = orig[fname], None
            for p in pairs:
                old, new = p[0], p[1]
                want = p[2] if len(p) > 2 else 1
                if text.count(old) != want:
                    bad = 'шаблон найден %d раз' % text.count(old)
                    break
                text = text.replace(old, new)
            if bad:
                print('ШАБЛОН НЕ НАЙДЕН   %s (%s)' % (name, bad), flush=True)
                continue
            open(fname, 'w', encoding='utf-8').write(text)
            try:
                if run(['go', 'vet', './...']).returncode != 0:
                    print('НЕ КОМПИЛИРУЕТСЯ   %s' % name, flush=True)
                    continue
                out = run(test_cmd(pkgs))
                body = out.stdout + out.stderr
                first = next((l for l in body.splitlines() if l.startswith('--- FAIL') or l.startswith('panic')), '')
                print(('ПОЙМАНА            ' if out.returncode != 0 and first else 'НЕ ПОЙМАНА         ') + name + ': ' + first, flush=True)
            finally:
                open(fname, 'w', encoding='utf-8').write(orig[fname])
    finally:
        for f in files:
            shutil.copy(f + '.orig', f)
            os.remove(f + '.orig')
    ok = all(open(f, encoding='utf-8').read() == t for f, t in orig.items())
    print('файлы восстановлены' if ok else 'ОШИБКА: файлы отличаются', flush=True)


main()
