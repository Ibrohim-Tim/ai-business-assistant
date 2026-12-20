#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Сверка внутренних связей ответов API демо-клиента с разбивкой по магазинам (запускатель слоёв, `run_all.sh`).

Файлы лежат в каталоге из первого аргумента: facts_dimensions.json, facts_stores_overview.json, facts_stores_part.json,
facts_store_first.json, facts_employees.json, facts_tax_overview.json (ответы /v1/dimensions, /v1/stores/overview?range=year,
/v1/stores/overview?range=year&store_ids=<все, кроме последнего>, /v1/stores/store?id=<первый>&range=year, /v1/stores/employees,
/v1/tax/overview). Проверки идут до копейки и не зависят от экранов: если ответы не сходятся между собой, шаги слоя бессмысленны.
Печатаются только названия проверок и счётчики, значений (сумм, названий, имён) нет. Код выхода: 0 всё сходится, 1 есть расхождение,
2 нет файла или он не разобран.

  python3 demo_facts.py <каталог>
"""
import json
import os
import sys

NAMES = ('dimensions', 'stores_overview', 'stores_part', 'store_first', 'employees', 'tax_overview')


class Mismatch(Exception):
    pass


def need(cond, what):
    if not cond:
        raise Mismatch(what)


def load(directory):
    out = {}
    for n in NAMES:
        path = os.path.join(directory, 'facts_%s.json' % n)
        with open(path, encoding='utf-8') as f:
            out[n] = json.load(f)
    return out


def check(d):
    """-> список строк отчёта (без значений); Mismatch при расхождении."""
    dims = d['dimensions']
    need(dims.get('has_split') is True, 'у демо-клиента нет разбивки по магазинам (seeddemo --enrich)')
    stores = dims['stores']
    need(len(stores) >= 2, 'меньше двух магазинов: плашка выбора не нужна')
    ids = [s['id'] for s in stores]
    need(len(set(ids)) == len(ids), 'повтор магазина в справочнике')
    rep = ['магазинов в справочнике: %d' % len(stores)]

    ov = d['stores_overview']
    need(ov.get('has_split') is True and ov.get('filtered') is False, 'обзор без фильтра: has_split и filtered')
    rows = ov['stores']
    need([r['id'] for r in rows] == ids or sorted(r['id'] for r in rows) == sorted(ids), 'в обзоре не все магазины справочника')
    tot = ov['total']
    need(sum(r['revenue_kopecks'] for r in rows) == tot['revenue_kopecks'], 'сумма выручки магазинов не равна итогу')
    need(
        sum(r['expenses_kopecks'] for r in rows) + ov['shared_expenses_kopecks'] == tot['expenses_kopecks'],
        'расходы магазинов и склада с офисом не равны итогу',
    )
    need(tot['profit_kopecks'] == tot['revenue_kopecks'] - tot['expenses_kopecks'], 'прибыль итога не равна выручке минус расходам')
    for r in rows:
        need(r['profit_kopecks'] == r['revenue_kopecks'] - r['expenses_kopecks'], 'прибыль магазина не равна выручке минус расходам')
    rep.append('обзор: сумма магазинов равна итогу до копейки (выручка, расходы со складом и офисом, прибыль)')

    part = d['stores_part']
    need(part.get('filtered') is True, 'набор магазинов: filtered')
    part_ids = [r['id'] for r in part['stores']]
    need(sorted(part_ids) == sorted(ids[:-1]), 'набор без последнего магазина: в ответе не те магазины')
    need(part['shared_expenses_kopecks'] == 0, 'у набора магазинов не должно быть склада и офиса')
    need(sum(r['revenue_kopecks'] for r in part['stores']) == part['total']['revenue_kopecks'], 'сумма набора не равна его итогу')
    by_id = {r['id']: r for r in rows}
    for r in part['stores']:
        o = by_id[r['id']]
        need(
            all(r[k] == o[k] for k in ('revenue_kopecks', 'expenses_kopecks', 'profit_kopecks', 'employees')),
            'строка магазина в наборе отличается от строки в обзоре',
        )
    need(part['total']['revenue_kopecks'] < tot['revenue_kopecks'], 'выручка набора не меньше выручки всех магазинов')
    rep.append('набор без последнего: строки равны строкам обзора, итог набора меньше итога компании')

    card = d['store_first']
    need(card['store']['id'] == ids[0], 'карточка не первого магазина справочника')
    o = by_id[ids[0]]
    for k in ('revenue_kopecks', 'expenses_kopecks', 'profit_kopecks', 'employees'):
        need(card[k] == o[k], 'карточка магазина и строка обзора расходятся (%s)' % k)
    need(sum(c['amount_kopecks'] for c in card['categories']) == card['expenses_kopecks'], 'статьи расходов магазина не дают его расходов')
    rep.append('карточка: цифры равны строке обзора, статьи расходов дают расходы до копейки')

    emp = d['employees']
    need(emp.get('has_split') is True, 'сотрудники: has_split')
    need(sum(g['count'] for g in emp['departments']) == len(emp['employees']), 'сумма отделов не равна числу сотрудников')
    need(sum(g['payroll_kopecks'] for g in emp['departments']) == emp['payroll_kopecks'], 'сумма ФОТ отделов не равна ФОТ')
    need(sum(e['payroll_kopecks'] for e in emp['employees']) == emp['payroll_kopecks'], 'сумма ФОТ сотрудников не равна ФОТ')
    rep.append('сотрудников: %d, отделов: %d, суммы ФОТ сходятся до копейки' % (len(emp['employees']), len(emp['departments'])))

    tax = d['tax_overview']
    need(tax.get('as_of'), 'налоги: нет даты данных (нет налогового профиля?)')
    need(len(tax['quarters']) >= 1, 'налоги: нет периодов УСН')
    need(any(q['status'] != 'future' for q in tax['quarters']), 'налоги: все периоды в будущем')
    rep.append('налоги: периодов УСН %d' % len(tax['quarters']))
    return rep


def main(argv):
    if len(argv) != 2:
        print('demo_facts: нужен каталог', file=sys.stderr)
        return 2
    try:
        data = load(argv[1])
    except (OSError, ValueError, KeyError) as e:
        print('demo_facts: файлы фактов не разобраны (%s)' % type(e).__name__, file=sys.stderr)
        return 2
    try:
        for line in check(data):
            print('    ' + line)
    except Mismatch as e:
        print('    факты демо не сходятся: %s' % e)
        return 1
    except (KeyError, TypeError, IndexError) as e:
        print('    факты демо: неожиданная форма ответа (%s)' % type(e).__name__)
        return 1
    return 0


if __name__ == '__main__':
    sys.exit(main(sys.argv))
