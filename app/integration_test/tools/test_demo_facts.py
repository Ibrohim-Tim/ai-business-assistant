#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Тесты demo_facts.py на выдуманных ответах API: сходящиеся данные проходят, каждое расхождение даёт отказ без значений в выводе."""
import copy
import json
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, 'demo_facts.py')
sys.path.insert(0, HERE)
import demo_facts as F  # noqa: E402


def store(i):
    return {'id': 'id-%d' % i, 'code': 'S%d' % i, 'name': 'Магазин-%d' % i, 'address': 'адрес', 'area_m2': 100,
            'opened_on': '2025-01-01', 'closed_on': None, 'origin': 'test'}


def row(i, rev, exp, emp):
    r = store(i)
    r.update({'revenue_kopecks': rev, 'expenses_kopecks': exp, 'profit_kopecks': rev - exp, 'employees': emp})
    return r


def base():
    rows = [row(1, 1000, 600, 3), row(2, 2000, 1200, 4), row(3, 3000, 1500, 5)]
    shared = 250

    def total(rs, sh):
        rev = sum(r['revenue_kopecks'] for r in rs)
        exp = sum(r['expenses_kopecks'] for r in rs) + sh
        return {'revenue_kopecks': rev, 'expenses_kopecks': exp, 'profit_kopecks': rev - exp}

    return {
        'dimensions': {'has_split': True, 'stores': [store(1), store(2), store(3)], 'departments': []},
        'stores_overview': {'has_split': True, 'filtered': False, 'stores': rows, 'shared_expenses_kopecks': shared, 'total': total(rows, shared)},
        'stores_part': {'has_split': True, 'filtered': True, 'stores': copy.deepcopy(rows[:2]), 'shared_expenses_kopecks': 0, 'total': total(rows[:2], 0)},
        'store_first': {'store': store(1), 'revenue_kopecks': 1000, 'expenses_kopecks': 600, 'profit_kopecks': 400, 'employees': 3,
                        'categories': [{'category': 'a', 'amount_kopecks': 400}, {'category': 'b', 'amount_kopecks': 200}]},
        'employees': {'has_split': True, 'payroll_kopecks': 300,
                      'departments': [{'department_id': 'd1', 'count': 2, 'payroll_kopecks': 200}, {'department_id': 'd2', 'count': 1, 'payroll_kopecks': 100}],
                      'employees': [{'payroll_kopecks': 100}, {'payroll_kopecks': 100}, {'payroll_kopecks': 100}]},
        'tax_overview': {'as_of': '2026-12-14', 'quarters': [{'key': 'q1', 'status': 'closed'}, {'key': 'year', 'status': 'future'}]},
    }


class Check(unittest.TestCase):
    def test_consistent_data_passes(self):
        rep = F.check(base())
        self.assertGreaterEqual(len(rep), 6)

    def expect_mismatch(self, mutate, text):
        d = copy.deepcopy(base())
        mutate(d)
        with self.assertRaises(F.Mismatch) as cm:
            F.check(d)
        self.assertIn(text, str(cm.exception))

    def test_each_break_is_found(self):
        cases = [
            (lambda d: d['dimensions'].update(has_split=False), 'нет разбивки'),
            (lambda d: d['dimensions'].update(stores=[store(1)]), 'меньше двух'),
            (lambda d: d['dimensions']['stores'].append(store(1)), 'повтор'),
            (lambda d: d['stores_overview']['total'].update(revenue_kopecks=1), 'выручки магазинов'),
            (lambda d: d['stores_overview'].update(shared_expenses_kopecks=1), 'склада с офисом'),
            (lambda d: d['stores_overview']['total'].update(profit_kopecks=1), 'прибыль итога'),
            (lambda d: d['stores_overview']['stores'][0].update(profit_kopecks=1), 'прибыль магазина'),
            (lambda d: d['stores_overview'].update(filtered=True), 'filtered'),
            (lambda d: d['stores_overview'].update(has_split=False), 'filtered'),
            (lambda d: d['stores_part'].update(filtered=False), 'filtered'),
            (lambda d: d['stores_part']['stores'].pop(), 'не те магазины'),
            (lambda d: d['stores_part'].update(shared_expenses_kopecks=1), 'склада и офиса'),
            (lambda d: d['stores_part']['stores'][0].update(employees=99), 'отличается от строки'),
            (lambda d: d['stores_part']['total'].update(revenue_kopecks=1), 'сумма набора'),
            (lambda d: d['store_first']['store'].update(id='other'), 'не первого'),
            (lambda d: d['store_first'].update(revenue_kopecks=1), 'расходятся'),
            (lambda d: d['store_first'].update(employees=99), 'расходятся (employees)'),
            (lambda d: d['store_first']['categories'].pop(), 'статьи расходов'),
            (lambda d: d['store_first']['categories'].append({'category': 'c', 'amount_kopecks': 5}), 'статьи расходов'),
            (lambda d: d['employees'].update(has_split=False), 'has_split'),
            (lambda d: d['employees']['departments'][0].update(count=5), 'числу сотрудников'),
            (lambda d: d['employees']['departments'][0].update(count=0), 'числу сотрудников'),
            (lambda d: d['employees']['departments'][0].update(payroll_kopecks=1), 'ФОТ отделов'),
            (lambda d: d['employees']['departments'][0].update(payroll_kopecks=999), 'ФОТ отделов'),
            (lambda d: d['employees']['employees'][0].update(payroll_kopecks=1), 'ФОТ сотрудников'),
            (lambda d: d['employees']['employees'][0].update(payroll_kopecks=999), 'ФОТ сотрудников'),
            (lambda d: d['tax_overview'].update(as_of=None), 'нет даты данных'),
            (lambda d: d['tax_overview'].update(quarters=[]), 'нет периодов'),
            (lambda d: d['tax_overview']['quarters'][0].update(status='future'), 'все периоды в будущем'),
        ]
        for mutate, text in cases:
            with self.subTest(text=text):
                self.expect_mismatch(mutate, text)

    def test_part_total_equal_to_the_company_total_is_found(self):
        # у снятого магазина нет выручки: набор «без последнего» равен «всем магазинам», выбор ничего не менял (сумма строк и итогов сходится)
        d = base()
        last = d['stores_overview']['stores'][2]
        last.update(revenue_kopecks=0, expenses_kopecks=0, profit_kopecks=0)
        tot = d['stores_overview']['total']
        tot.update(revenue_kopecks=3000, expenses_kopecks=2050, profit_kopecks=950)
        with self.assertRaises(F.Mismatch) as cm:
            F.check(d)
        self.assertIn('не меньше', str(cm.exception))

    def test_overview_without_a_dimensions_store_is_found_even_when_the_sums_agree(self):
        d = base()
        ov = d['stores_overview']
        ov['stores'].pop()                   # в обзоре нет третьего магазина справочника, суммы пересчитаны
        ov['total'] = {'revenue_kopecks': 3000, 'expenses_kopecks': 1800 + 250, 'profit_kopecks': 3000 - 2050}
        with self.assertRaises(F.Mismatch) as cm:
            F.check(d)
        self.assertIn('не все магазины', str(cm.exception))


class Cli(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='demo-facts-')
        self.addCleanup(shutil.rmtree, self.tmp, True)

    def write(self, data):
        for n, v in data.items():
            with open(os.path.join(self.tmp, 'facts_%s.json' % n), 'w', encoding='utf-8') as f:
                json.dump(v, f)

    def run_cli(self, *args):
        return subprocess.run([sys.executable, SCRIPT] + list(args), capture_output=True, text=True)

    def test_ok_prints_counters_without_values(self):
        self.write(base())
        r = self.run_cli(self.tmp)
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn('магазинов в справочнике: 3', r.stdout)
        for value in ('Магазин-1', '6000', '1000'):
            self.assertNotIn(value, r.stdout)

    def test_mismatch_exits_1_and_names_the_check_only(self):
        d = base()
        d['stores_overview']['total']['revenue_kopecks'] = 123456789
        self.write(d)
        r = self.run_cli(self.tmp)
        self.assertEqual(r.returncode, 1)
        self.assertIn('не сходятся', r.stdout)
        self.assertNotIn('123456789', r.stdout)
        self.assertNotIn('Магазин-', r.stdout)
        self.assertNotIn('Магазин-', r.stderr)

    def test_missing_file_is_exit_2(self):
        self.write(base())
        os.remove(os.path.join(self.tmp, 'facts_employees.json'))
        self.assertEqual(self.run_cli(self.tmp).returncode, 2)

    def test_broken_json_is_exit_2(self):
        self.write(base())
        with open(os.path.join(self.tmp, 'facts_tax_overview.json'), 'w') as f:
            f.write('{')
        self.assertEqual(self.run_cli(self.tmp).returncode, 2)

    def test_unexpected_shape_is_exit_1(self):
        d = base()
        del d['stores_overview']['total']
        self.write(d)
        self.assertEqual(self.run_cli(self.tmp).returncode, 1)

    def test_no_argument_is_exit_2(self):
        self.assertEqual(self.run_cli().returncode, 2)


if __name__ == '__main__':
    unittest.main()
