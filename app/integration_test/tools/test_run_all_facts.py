#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Охрана сбора фактов демо в run_all.sh (команда хоста `facts`, файлы для tools/demo_facts.py, имена в Dart и Python совпадают)."""
import os
import re
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
IT = os.path.dirname(HERE)
RUN_ALL = os.path.join(IT, 'run_all.sh')
CHECKS = os.path.join(IT, 'support', 'stores_tax_checks.dart')
sys_path = os.path.join(HERE, 'demo_facts.py')


def read(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


class Facts(unittest.TestCase):
    def setUp(self):
        self.sh = read(RUN_ALL)
        self.dart = read(CHECKS)

    def dart_names(self):
        m = re.search(r"static const names = \[(.*?)\];", self.dart, re.S)
        self.assertIsNotNone(m)
        return re.findall(r"'([a-z_]+)'", m.group(1))

    def test_names_are_the_same_in_dart_python_and_the_host_command(self):
        import demo_facts
        names = self.dart_names()
        self.assertEqual(sorted(names), sorted(demo_facts.NAMES))
        m = re.search(r"    facts\)\n.*?case \"\$a1\" in\n\s+([a-z_|]+\)) ;;", self.sh, re.S)
        self.assertIsNotNone(m, 'в хосте нет команды facts')
        # хост отдаёт ещё один файл: «Налоги» второго демо-клиента (УСН «доходы»), его читает только income_tax_test.dart
        self.assertEqual(sorted(m.group(1).rstrip(')').split('|')), sorted(names + ['tax_income']))

    def test_every_name_has_a_fetch_into_its_file(self):
        for n in self.dart_names():
            self.assertIn('-o "$T/facts_%s.json"' % n, self.sh, n)

    def test_fetch_urls_match_the_app_requests(self):
        for url in ('/v1/dimensions"', '/v1/stores/overview?range=year"', '/v1/stores/overview?range=year&store_ids=$fpart"',
                    '/v1/stores/store?id=$ffirst&range=year"', '/v1/stores/employees?sort=name"', '/v1/tax/overview"'):
            self.assertIn('$BASE' + url, self.sh, url)

    def test_checker_runs_and_failure_stops_the_layer(self):
        self.assertRegex(self.sh, r'python3 -I "\$HERE/tools/demo_facts\.py" "\$T" \|\| \{ rm -f "\$T/hdr"; return 1; \}')

    def test_non_200_answers_stop_the_layer(self):
        self.assertIn('"$fk2$fk3$fk4$fk5$fk6" != "200200200200200"', self.sh)

    def test_host_command_returns_only_the_prepared_file(self):
        m = re.search(r"    facts\)\n(.*?)\n    debt_requests\)", self.sh, re.S)
        body = m.group(1)
        self.assertNotIn('curl', body, 'во время слоя команда не ходит на сервер')
        self.assertIn('tr -d', body)
        self.assertIn('fail: недопустимое имя', body)

    def test_the_layer_requires_the_plate(self):
        flow = read(os.path.join(IT, 'app_flow_test.dart'))
        self.assertIn('walkStorePlate(expectPresent: true)', flow)
        self.assertNotIn('walkStorePlate(expectPresent: false)', flow)
        for step in ('walkStores(', 'walkStoresFilter(', 'walkStoreCard(', 'walkEmployees(', 'walkTax(', 'walkTaxIgnoresStoreSelection('):
            self.assertIn('storesTax.' + step, flow, step)


if __name__ == '__main__':
    import sys
    sys.path.insert(0, HERE)
    unittest.main()
