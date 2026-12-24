# -*- coding: utf-8 -*-
"""Слой 1, дополнение: третий выдуманный демо-клиент с продажами баз магазинов (sales_stores_test.dart, run_all.sh sales_layer,
preflight_env.py sales-id). Слои здесь не запускаются: проверяется текст скрипта и поведение разбора файла настроек."""
import io
import os
import re
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
IT = os.path.normpath(os.path.join(HERE, '..'))
sys.path.insert(0, HERE)
import preflight_env as pe  # noqa: E402


def read(path):
    with io.open(path, encoding='utf-8') as f:
        return f.read()


def code(path):
    return '\n'.join(l for l in read(path).splitlines() if not l.strip().startswith('#'))


ID = '7a2b0c52-1d1e-4c58-9a57-0d3a5b1c2e19'


class SalesId(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix='sales_id_')
        self.path = os.path.join(self.dir, 'demo_client.env')

    def write(self, text):
        with io.open(self.path, 'w', encoding='utf-8') as f:
            f.write(text)

    def test_no_file_and_no_line_mean_skip_not_error(self):
        self.assertEqual(pe.read_sales_id(os.path.join(self.dir, 'nope.env')), (pe.EXIT_OK, ''))
        self.write('DEMO_CLIENT_ID=%s\n' % ID)
        self.assertEqual(pe.read_sales_id(self.path), (pe.EXIT_OK, ''))
        self.write('DEMO_CLIENT_ID=%s\nDEMO_SALES_CLIENT_ID=\n' % ID)
        self.assertEqual(pe.read_sales_id(self.path), (pe.EXIT_OK, ''))

    def test_a_valid_id_is_returned_lowercase(self):
        self.write('DEMO_SALES_CLIENT_ID=%s\n' % ID.upper())
        self.assertEqual(pe.read_sales_id(self.path), (pe.EXIT_OK, ID))

    def test_a_broken_or_template_id_stops_the_run(self):
        for text in ('DEMO_SALES_CLIENT_ID=abc\n', 'DEMO_SALES_CLIENT_ID=%s\n' % ID.replace('-', ''),
                     'DEMO_SALES_CLIENT_ID=00000000-0000-0000-0000-000000000000\n'):
            self.write(text)
            code_, msg = pe.read_sales_id(self.path)
            self.assertEqual(code_, pe.EXIT_BAD_DEMO_ID, text)
            self.assertNotIn(ID, msg)

    def test_the_other_demo_lines_are_not_taken_for_the_sales_id(self):
        self.write('DEMO_CLIENT_ID=%s\nDEMO_INCOME_CLIENT_ID=%s\n' % (ID, ID))
        self.assertEqual(pe.read_sales_id(self.path)[1], '')
        self.write('DEMO_SALES_CLIENT_ID=%s\n' % ID)
        self.assertEqual(pe.read_income_id(self.path)[1], '')

    def test_main_prints_only_the_id_or_nothing(self):
        self.write('DEMO_SALES_CLIENT_ID=%s\n' % ID)
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(pe.main(['sales-id', self.path], out=out, err=err), pe.EXIT_OK)
        self.assertEqual((out.getvalue(), err.getvalue()), (ID + '\n', ''))
        out = io.StringIO()
        self.assertEqual(pe.main(['sales-id', os.path.join(self.dir, 'nope.env')], out=out, err=io.StringIO()), pe.EXIT_OK)
        self.assertEqual(out.getvalue(), '\n')

    def test_main_stops_with_code_5_and_no_value_on_a_broken_line(self):
        self.write('DEMO_SALES_CLIENT_ID=%s-x\n' % ID)
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(pe.main(['sales-id', self.path], out=out, err=err), pe.EXIT_BAD_DEMO_ID)
        self.assertEqual(out.getvalue(), '')
        self.assertNotIn(ID, err.getvalue())

    def test_the_example_file_has_the_line_commented_out(self):
        example = read(os.path.join(IT, 'demo_client.env.example'))
        self.assertRegex(example, r'(?m)^# DEMO_SALES_CLIENT_ID=')
        self.assertNotRegex(example, r'(?m)^DEMO_SALES_CLIENT_ID=')


class RunAllSalesLayer(unittest.TestCase):
    def setUp(self):
        self.sh = code(os.path.join(IT, 'run_all.sh'))
        self.dart = read(os.path.join(IT, 'sales_stores_test.dart'))

    def body(self):
        body = self.sh[self.sh.index('sales_layer() {'):]
        return body[:body.index('\ncleanup() {')]

    def test_the_id_must_differ_from_both_other_demo_clients(self):
        self.assertIn('[ "$SALES_CLIENT_ID" = "$DEMO_CLIENT_ID" ] || [ "$SALES_CLIENT_ID" = "$INCOME_CLIENT_ID" ]', self.sh)
        self.assertRegex(self.sh, r'SALES_CLIENT_ID="\$\(python3 "\$HERE/tools/preflight_env\.py" sales-id "\$DEMO_CLIENT_FILE"\)" \|\| exit \$\?')

    def test_without_the_id_the_step_is_skipped_visibly(self):
        self.assertRegex(self.body(), r'if \[ -z "\$SALES_CLIENT_ID" \]; then\n\s+echo "[^"]*пропущено[^"]*"\n\s+return 99')
        self.assertIn('ПРОПУЩЕНО, нет DEMO_SALES_CLIENT_ID', self.sh)

    def test_the_step_runs_the_sales_test_after_the_income_step(self):
        self.assertIn('run_drive e2e_sales sales_stores_test.dart sales "$T/code_sales" large', self.sh)
        income = self.sh.index('    income_layer; INC_RC=$?')
        call = self.sh.index('    sales_layer; SAL_RC=$?')
        self.assertLess(self.sh.index('    L1_PASS=1\n'), call, 'шаг идёт после проверки счётчиков слоя 1: его запросы в них не входят')
        self.assertLess(income, call)
        self.assertLess(call, self.sh.index('set_result 1 "прошёл"'))

    def test_layer_1_runs_the_sales_step_only_when_the_counters_passed(self):
        self.assertRegex(self.sh, r'if \[ "\$L1_PASS" = "1" \]; then\n\s+sales_layer; SAL_RC=\$\?')

    def test_a_failing_sales_step_fails_layer_1_and_a_skip_is_visible_in_the_summary(self):
        self.assertRegex(self.sh, r'\*\)\s+L1_PASS=0; L1_WHY="\$SALES_WHY" ;;')
        self.assertRegex(self.sh, r'99\) SALES_NOTE="; продажи баз магазинов: ПРОПУЩЕНО, нет DEMO_SALES_CLIENT_ID" ;;')
        self.assertIn('$INCOME_NOTE$SALES_NOTE"', self.sh)

    def test_the_references_are_fetched_with_the_clients_own_token_and_all_must_be_200(self):
        body = self.body()
        for url in ('/v1/stores/overview?range=year', '/v1/control/findings', '/v1/control/quality', '/v1/stores/store?id=$sid&range=year',
                    '/v1/control/finding?key=$fk'):
            self.assertIn(url, body)
        self.assertIn('-H @"$T/hdr_sales"', body)
        self.assertNotIn('-H @"$T/hdr"', body)
        self.assertIn('[ "$k1$k2$k3$k4" != "200200200200" ] || [ "$nf" = "0" ]', body)
        self.assertIn('/v1/auth/logout', body)

    def test_the_store_card_reference_is_a_store_with_data_until_in_sales_mode(self):
        body = self.body()
        self.assertIn('d.get("method") == "sales"', body)
        self.assertIn('if r.get("data_until")', body)

    def test_the_finding_key_is_url_encoded_and_the_number_of_findings_is_bounded(self):
        body = self.body()
        self.assertIn('urllib.parse.quote(f["key"], safe="")', body)
        self.assertIn('f["id"].startswith("sales_")][:6]', body)

    def test_the_host_serves_only_the_prepared_sales_files(self):
        self.assertIn('sales_overview|sales_store|sales_findings|sales_quality|sales_finding_[1-6]) ;;', self.sh)

    def test_the_subscription_is_set_only_for_the_client_issuecode_confirmed(self):
        self.assertIn('set_demo_subscription "$(msk_date +30d)" "$T/sales_client_id"', self.sh)
        self.assertIn('printf \'%s\\n\' "$printed" > "$T/sales_client_id"', self.sh)
        issue = self.sh[self.sh.index('issue_sales_code_to() {'):]
        issue = issue[:issue.index('\n}\n')]
        self.assertLess(issue.index('[ "$printed" = "$SALES_CLIENT_ID" ]'), issue.index('sales_client_id'))
        self.assertIn('--client "$SALES_CLIENT_ID"', issue)

    def test_tokens_and_codes_of_the_third_client_are_revoked_after_the_step_and_in_cleanup(self):
        body = self.body()
        self.assertIn('left="$(sales_revoke_new)"', body)
        self.assertIn('sales_take_snapshot', body)
        cleanup = self.sh[self.sh.index('\ncleanup() {'):]
        cleanup = cleanup[:cleanup.index('\ntrap cleanup EXIT')]
        self.assertIn('sales_new_token_ids', cleanup)
        self.assertIn('sales_new_code_ids', cleanup)
        self.assertIn('"$T/tokens" revoke "$sid2"', cleanup)

    def test_revoking_walks_the_new_ids_of_the_third_client_only(self):
        revoke = self.sh[self.sh.index('sales_revoke_new() {'):]
        revoke = revoke[:revoke.index('\n}\n')]
        self.assertIn('for id in $(sales_new_token_ids); do "$T/tokens" revoke "$id" >/dev/null 2>&1 && n=$((n + 1)); done', revoke)
        self.assertIn('for id in $(sales_new_code_ids); do "$T/tokens" revoke-code "$id" >/dev/null 2>&1; done', revoke)
        self.assertIn('echo "$n"', revoke)
        for name in ('sales_active_token_ids()', 'sales_unused_code_ids()'):
            line = self.sh[self.sh.index(name):].split('\n', 1)[0]
            self.assertIn('--client "$SALES_CLIENT_ID"', line, name)
        snapshot = self.sh[self.sh.index('sales_take_snapshot() {'):]
        snapshot = snapshot[:snapshot.index('\n}\n')]
        self.assertEqual(snapshot.count('--client "$SALES_CLIENT_ID"'), 2, 'снимок берёт токены и коды только третьего клиента')

    def test_a_token_left_after_logout_fails_the_step(self):
        self.assertRegex(self.sh, r'if \[ "\$left" != "0" \]; then\n\s+SALES_WHY="третий демо-клиент: после «Выйти» остались активные токены')

    def test_only_one_subscription_write_call_remains(self):
        self.assertEqual(len(re.findall(r'"\$T/subscription"\s+set', self.sh)), 1)

    def test_the_dart_test_loads_the_references_checks_the_mode_and_logs_out(self):
        self.assertIn('SalesFacts.load(e.host.call)', self.dart)
        self.assertRegex(self.dart, r'expect\(\s*facts\.overview\.salesBased,\s*isTrue')
        for step in ('walkSalesStores(facts)', 'walkSalesStoreCard(facts)', 'walkSalesControl(facts)'):
            self.assertIn(step, self.dart)
        self.assertIn('e.logoutIfLoggedIn()', self.dart)
        self.assertIn("layer: 'l1sales'", self.dart)
        self.assertIn('e.addSecret(code)', self.dart)

    def test_the_driver_reads_the_names_the_host_serves(self):
        driver = read(os.path.join(IT, 'support', 'sales_stores_checks.dart'))
        names = set(re.findall(r"facts (sales_[a-z_]+?)(?:_\$i)?'", driver))
        self.assertEqual(names, {'sales_findings', 'sales_overview', 'sales_store', 'sales_quality', 'sales_finding'})


if __name__ == '__main__':
    unittest.main()
