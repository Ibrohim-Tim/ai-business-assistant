# -*- coding: utf-8 -*-
import io, os, re, shutil, subprocess, sys

B = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..'))  # backend/
TEXT = B + '/internal/insights/text.go'
ASK = B + '/internal/insights/ask.go'
T_ALL = ['./internal/insights', './internal/handlers', './internal/router']

M = []


def x(name, old, new, f=None, count=1):
    M.append((f or TEXT, name, [(old, new, count)], T_ALL))


UP = 'tpl = "Расходы по статье {category} выросли на {change}: {amount} против {previous} месяцем ранее."\n\t\tanchors = [][]string{previousMonthAnchors}'
DOWN = 'tpl = "Расходы по статье {category} снизились на {change}: {amount} против {previous} месяцем ранее."\n\t\tanchors = [][]string{previousMonthAnchors}'
PART = 'за весь прошлый месяц ({previous})."\n\t\t// Рост в неполном месяце сравнивается с ВЕСЬ'
PARTANCH = 'anchors = [][]string{{"весь", "полн"}}'
VAR = 'var previousMonthAnchors = []string{"ранее", "назад", "прошл", "предыдущ"}'
GONE = 'templateOnly := facts.Gone'   # начальное значение признака в categoryPhrase
PARTUP = '\t\ttemplateOnly = true\n'        # признак у роста в неполном месяце
FLAG = '\n\t\ttemplateOnly = true'          # дописывается в другую ветку switch

# --- якорь базы сравнения у роста и снижения ---
x('R1 у роста нет якоря базы', UP, UP.replace('anchors = [][]string{previousMonthAnchors}', 'anchors = nil'))
x('R2 у снижения нет якоря базы', DOWN, DOWN.replace('anchors = [][]string{previousMonthAnchors}', 'anchors = nil'))
x('R3 основа «ранее» искажена', VAR, VAR.replace('"ранее"', '"ранее_"'))
x('R4 основа «назад» искажена', VAR, VAR.replace('"назад"', '"назад_"'))
x('R5 основа «прошл» искажена', VAR, VAR.replace('"прошл"', '"прошл_"'))
x('R6 основа «предыдущ» искажена', VAR, VAR.replace('"предыдущ"', '"предыдущ_"'))
x('R7 у роста вместо базы «весь/полн»', UP, UP.replace('[][]string{previousMonthAnchors}', '[][]string{{"весь", "полн"}}'))
x('R8 якорь базы и у скачка', 'case f.Tier == TierSpike:\n\t\ttpl = "Расходы по статье {category} резко выросли: {amount} против {previous} месяцем ранее."', 'case f.Tier == TierSpike:\n\t\ttpl = "Расходы по статье {category} резко выросли: {amount} против {previous} месяцем ранее."\n\t\tanchors = [][]string{previousMonthAnchors}')

# --- «весь/полн» у роста в неполном месяце (перенесено из expenses.go: S7–S12) ---
x('R9 у неполного роста нет якоря «весь/полн»', PARTANCH, 'anchors = nil')
x('R10 у неполного роста только «весь»', PARTANCH, 'anchors = [][]string{{"весь"}}')
x('R11 у неполного роста только «полн»', PARTANCH, 'anchors = [][]string{{"полн"}}')
x('R12 «весь/полн» и у новой статьи', 'case facts.New:\n\t\ttpl = "Появилась новая статья расходов {category}: {amount}."', 'case facts.New:\n\t\ttpl = "Появилась новая статья расходов {category}: {amount}."\n\t\tanchors = [][]string{{"весь", "полн"}}')
x('R13 «весь/полн» и у исчезнувшей статьи', 'case facts.Gone:\n\t\ttpl = "Расходы по статье {category} прекратились: месяцем ранее было {previous}."', 'case facts.Gone:\n\t\ttpl = "Расходы по статье {category} прекратились: месяцем ранее было {previous}."\n\t\tanchors = [][]string{{"весь", "полн"}}')
x('R14 «весь/полн» и у скачка в целом месяце', 'case f.Tier == TierSpike:\n\t\ttpl = "Расходы по статье {category} резко выросли: {amount} против {previous} месяцем ранее."', 'case f.Tier == TierSpike:\n\t\ttpl = "Расходы по статье {category} резко выросли: {amount} против {previous} месяцем ранее."\n\t\tanchors = [][]string{{"весь", "полн"}}')

# --- TemplateOnly исчезнувшей статьи (перенесено: S13–S15); после правки 2026-10-31 признак держит переменная
# templateOnly: начальное значение facts.Gone, у роста в неполном месяце ставится true в своей ветке ---
x('R15 исчезнувшая статья через модель', GONE, 'templateOnly := false')
x('R16 любая статья только по шаблону', GONE, 'templateOnly := true')
x('R17 новая статья только по шаблону', GONE, 'templateOnly := facts.Gone || facts.New')
x('R18 скачок только по шаблону', GONE, 'templateOnly := facts.Gone || f.Tier == TierSpike')
# Отличие от кода: любой неполный месяц, а не только рост (скачок, снижение, новая в неполном).
x('R19 любой неполный месяц только по шаблону', GONE, 'templateOnly := facts.Gone || facts.Partial')

# --- запас хода «меньше суток» ---
LT = 'это критически мало.", Values: map[string]string{}, Meaning: m, TemplateOnly: true}'
x('R20 «меньше суток» через модель', LT, 'это критически мало.", Values: map[string]string{}, Meaning: m}')
ZB = 'Values: map[string]string{}, Meaning: m}\n\tcase facts.Days == 0:'
x('R21 «нулевой остаток» только по шаблону', ZB, 'Values: map[string]string{}, Meaning: m, TemplateOnly: true}\n\tcase facts.Days == 0:')
x('R22 запас с днями (critical) только по шаблону', 'TemplateOnly: !critical,', 'TemplateOnly: true,')
x('R23 запас с днями (warning) через модель', 'TemplateOnly: !critical,', 'TemplateOnly: false,')

# --- кредиторка ---
OD = 'Forbidden: payablesAffirmedForbidden,\n\t\t// Только по шаблону: замер 2026-10-15 принял 20 из 20, но в каждом ответе модель дописала\n\t\t// «Требуется срочное урегулирование…» — совет, которого нет в шаблоне, а валидатор его не видит.\n\t\tTemplateOnly: true,'
x('R24 просрочено через модель', OD, 'Forbidden: payablesAffirmedForbidden,', f=ASK)
x('R25 срок в неделю только по шаблону', 'Anchors:   [][]string{{"недел", "ближайш"}, {"платеж", "оплат", "заплат", "выплат"}, payeeAnchors},', 'Anchors:   [][]string{{"недел", "ближайш"}, {"платеж", "оплат", "заплат", "выплат"}, payeeAnchors},\n\t\tTemplateOnly: true,', f=ASK)
# --- признак AllowNoMore у исчезнувшей статьи ---
AN = 'AllowNoMore:  facts.Gone,'
x('R26 признак AllowNoMore снят', AN, 'AllowNoMore:  false,')
x('R27 признак AllowNoMore у всех статей', AN, 'AllowNoMore:  true,')
x('R28 признак AllowNoMore у всех, кроме исчезнувшей', AN, 'AllowNoMore:  !facts.Gone,')
x('R29 признак AllowNoMore и у новой статьи', AN, 'AllowNoMore:  facts.Gone || facts.New,')

# --- TemplateOnly у роста статьи в неполном месяце (2026-10-31, «по полной статье») ---
x('R30 у роста в неполном месяце флаг снят', PARTUP, '\t\ttemplateOnly = false\n')
x('R31 флаг и у роста в целом месяце', UP, UP + FLAG)
x('R32 флаг и у скачка в неполном месяце', 'anchors = [][]string{{"полн"}}', 'anchors = [][]string{{"полн"}}' + FLAG)
x('R33 флаг и у снижения', DOWN, DOWN + FLAG)
x('R34 флаг у роста в неполном месяце только у аренды', PARTUP, '\t\ttemplateOnly = facts.Kind == format.KindRent\n')



def run(cmd):
    return subprocess.run(cmd, cwd=B, capture_output=True, text=True)


def main():
    base = run(['go', 'test'] + T_ALL + ['-race', '-count=1', '-timeout', '300s'])
    if base.returncode != 0:
        print('базовые тесты красные: мутации не запускались', flush=True)
        print('\n'.join(l for l in (base.stdout + base.stderr).splitlines() if l.startswith(('--- FAIL', 'FAIL', 'panic'))), flush=True)
        sys.exit(1)
    files = sorted({m[0] for m in M})
    orig = {f: open(f, encoding='utf-8').read() for f in files}
    for f in files:
        shutil.copy(f, f + '.orig')
    try:
        for fname, name, pairs, tests in M:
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
            try:
                vet = run(['go', 'vet', './...'])
                if vet.returncode != 0:
                    why = next((l.strip() for l in (vet.stdout + vet.stderr).splitlines() if '.go:' in l), '')
                    print('НЕ КОМПИЛИРУЕТСЯ   %s: %s' % (name, why), flush=True)
                    continue
                out = run(['go', 'test'] + tests + ['-race', '-count=1', '-timeout', '300s'])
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
