# -*- coding: utf-8 -*-
"""Слой 1, дополнение: «Налоги» второго выдуманного демо-клиента на УСН «доходы» (income_tax_test.dart, run_all.sh income_layer,
preflight_env.py income-id). Слои здесь не запускаются: проверяется текст скрипта и поведение разбора файла настроек."""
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


ID = '6f1f0a52-7c1e-4c58-9a57-0d3a5b1c2e19'


class IncomeId(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp(prefix='income_id_')
        self.path = os.path.join(self.dir, 'demo_client.env')

    def write(self, text):
        with io.open(self.path, 'w', encoding='utf-8') as f:
            f.write(text)

    def test_no_file_and_no_line_mean_skip_not_error(self):
        self.assertEqual(pe.read_income_id(os.path.join(self.dir, 'nope.env')), (pe.EXIT_OK, ''))
        self.write('DEMO_CLIENT_ID=%s\n' % ID)
        self.assertEqual(pe.read_income_id(self.path), (pe.EXIT_OK, ''))
        self.write('DEMO_CLIENT_ID=%s\nDEMO_INCOME_CLIENT_ID=\n' % ID)
        self.assertEqual(pe.read_income_id(self.path), (pe.EXIT_OK, ''))

    def test_a_valid_id_is_returned_lowercase(self):
        self.write('DEMO_INCOME_CLIENT_ID=%s\n' % ID.upper())
        self.assertEqual(pe.read_income_id(self.path), (pe.EXIT_OK, ID))

    def test_a_broken_or_template_id_stops_the_run(self):
        for text in ('DEMO_INCOME_CLIENT_ID=abc\n', 'DEMO_INCOME_CLIENT_ID=%s\n' % ID.replace('-', ''),
                     'DEMO_INCOME_CLIENT_ID=00000000-0000-0000-0000-000000000000\n'):
            self.write(text)
            code_, msg = pe.read_income_id(self.path)
            self.assertEqual(code_, pe.EXIT_BAD_DEMO_ID, text)
            self.assertNotIn(ID, msg)

    def test_the_demo_id_line_is_not_taken_for_the_income_id(self):
        self.write('DEMO_CLIENT_ID=%s\n' % ID)
        self.assertEqual(pe.read_income_id(self.path)[1], '')

    def test_main_prints_only_the_id_or_nothing(self):
        self.write('DEMO_INCOME_CLIENT_ID=%s\n' % ID)
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(pe.main(['income-id', self.path], out=out, err=err), pe.EXIT_OK)
        self.assertEqual((out.getvalue(), err.getvalue()), (ID + '\n', ''))
        out = io.StringIO()
        self.assertEqual(pe.main(['income-id', os.path.join(self.dir, 'nope.env')], out=out, err=io.StringIO()), pe.EXIT_OK)
        self.assertEqual(out.getvalue(), '\n')

    def test_the_example_file_has_the_line_commented_out(self):
        example = read(os.path.join(IT, 'demo_client.env.example'))
        self.assertRegex(example, r'(?m)^# DEMO_INCOME_CLIENT_ID=')
        self.assertNotRegex(example, r'(?m)^DEMO_INCOME_CLIENT_ID=')


class RunAllIncomeLayer(unittest.TestCase):
    def setUp(self):
        self.sh = code(os.path.join(IT, 'run_all.sh'))
        self.dart = read(os.path.join(IT, 'income_tax_test.dart'))

    def test_the_id_must_differ_from_the_first_demo_client(self):
        self.assertIn('[ "$INCOME_CLIENT_ID" = "$DEMO_CLIENT_ID" ]', self.sh)
        self.assertRegex(self.sh, r'INCOME_CLIENT_ID="\$\(python3 "\$HERE/tools/preflight_env\.py" income-id "\$DEMO_CLIENT_FILE"\)" \|\| exit \$\?')

    def test_without_the_id_the_step_is_skipped_visibly(self):
        body = self.sh[self.sh.index('income_layer() {'):]
        body = body[:body.index('\ncleanup() {')]
        self.assertRegex(body, r'if \[ -z "\$INCOME_CLIENT_ID" \]; then\n\s+echo "[^"]*пропущено[^"]*"\n\s+return 99')
        self.assertIn('ПРОПУЩЕНО, нет DEMO_INCOME_CLIENT_ID', self.sh)

    def test_the_step_runs_the_income_test_after_the_layer_1_counters(self):
        self.assertIn('run_drive e2e_income income_tax_test.dart income "$T/code_income" large', self.sh)
        counters = self.sh.index('    L1_PASS=1\n')
        call = self.sh.index('    income_layer; INC_RC=$?')
        self.assertLess(counters, call, 'шаг идёт после проверки счётчиков слоя 1: его запросы в них не входят')
        self.assertLess(call, self.sh.index('set_result 1 "прошёл"'))

    def test_a_failing_income_step_fails_layer_1(self):
        self.assertRegex(self.sh, r'\*\)\s+L1_PASS=0; L1_WHY="\$INCOME_WHY" ;;')
        self.assertRegex(self.sh, r'0\)\s+INCOME_NOTE="; «Налоги» на УСН «доходы» \(второй демо-клиент\) прошли"')

    def test_layer_1_runs_the_income_step_only_when_the_counters_passed(self):
        self.assertRegex(self.sh, r'if \[ "\$L1_PASS" = "1" \]; then\n\s+income_layer; INC_RC=\$\?')

    def test_the_reference_is_fetched_with_its_own_token_and_checked(self):
        self.assertIn('-o "$T/facts_tax_income.json"', self.sh)
        self.assertIn('"$BASE/v1/tax/overview")"', self.sh)
        self.assertIn('d["profile"]["regime"] == "usn_income" and d["profile"]["min_tax_bps"] == 0', self.sh)
        self.assertIn('/v1/auth/logout', self.sh[self.sh.index('income_layer() {'):])

    def test_the_subscription_is_set_only_for_the_client_issuecode_confirmed(self):
        self.assertIn('set_demo_subscription "$(msk_date +30d)" "$T/income_client_id"', self.sh)
        self.assertIn('printf \'%s\\n\' "$printed" > "$T/income_client_id"', self.sh)
        issue = self.sh[self.sh.index('issue_income_code_to() {'):]
        issue = issue[:issue.index('\n}\n')]
        self.assertLess(issue.index('[ "$printed" = "$INCOME_CLIENT_ID" ]'), issue.index('income_client_id'))

    def test_tokens_and_codes_of_the_second_client_are_revoked_after_the_step_and_in_cleanup(self):
        body = self.sh[self.sh.index('income_layer() {'):]
        body = body[:body.index('\ncleanup() {')]
        self.assertIn('left="$(income_revoke_new)"', body)
        self.assertIn('income_take_snapshot', body)
        cleanup = self.sh[self.sh.index('\ncleanup() {'):]
        cleanup = cleanup[:cleanup.index('\ntrap cleanup EXIT')]
        self.assertIn('income_new_token_ids', cleanup)
        self.assertIn('income_new_code_ids', cleanup)
        self.assertIn('"$T/tokens" revoke "$iid"', cleanup)

    def test_the_reference_answer_must_be_200_and_revoking_walks_the_new_ids(self):
        body = self.sh[self.sh.index('income_layer() {'):]
        body = body[:body.index('\ncleanup() {')]
        self.assertRegex(body, r'if \[ "\$k" != "200" \]; then INCOME_WHY="[^"]*"; echo "    \$INCOME_WHY"; return 1; fi')
        revoke = self.sh[self.sh.index('income_revoke_new() {'):]
        revoke = revoke[:revoke.index('\n}\n')]
        self.assertIn('for id in $(income_new_token_ids); do "$T/tokens" revoke "$id" >/dev/null 2>&1 && n=$((n + 1)); done', revoke)
        self.assertIn('for id in $(income_new_code_ids); do "$T/tokens" revoke-code "$id" >/dev/null 2>&1; done', revoke)
        self.assertIn('echo "$n"', revoke)

    def test_a_token_left_after_logout_fails_the_step(self):
        self.assertRegex(self.sh, r'if \[ "\$left" != "0" \]; then\n\s+INCOME_WHY="второй демо-клиент: после «Выйти» остались активные токены')

    def test_the_host_serves_the_prepared_file_only(self):
        self.assertRegex(self.sh, r'dimensions\|stores_overview\|stores_part\|store_first\|employees\|tax_overview\|tax_income\) ;;')

    def test_the_dart_test_reads_the_reference_checks_the_regime_and_logs_out(self):
        self.assertIn("e.host.call('facts tax_income')", self.dart)
        self.assertRegex(self.dart, r'expect\(\s*tax\.incomeOnly,\s*isTrue')
        self.assertIn('walkTaxOf(tax)', self.dart)
        self.assertIn('e.logoutIfLoggedIn()', self.dart)
        self.assertIn("layer: 'l1income'", self.dart)
        self.assertIn('e.addSecret(code)', self.dart)

    def test_only_one_subscription_write_call_remains(self):
        self.assertEqual(len(re.findall(r'"\$T/subscription"\s+set', self.sh)), 1)


if __name__ == '__main__':
    unittest.main()
