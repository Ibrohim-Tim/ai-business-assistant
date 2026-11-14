# -*- coding: utf-8 -*-
"""Тесты scan.py на СИНТЕТИЧЕСКИХ значениях (настоящие .env не используются). Запуск:
    python3 -m unittest discover -s backend/tools/secretscan -p 'test_scan.py' -v
"""
import io
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

SCAN = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'scan.py')
PW = 'synthetic-pass-123456'
KEY = 'synthetic-key-abcdef'
ENV = ('POSTGRES_PASSWORD=%s\nLLM_API_KEY=%s\nDB_USER=synthetic-user-name\nPORT=8080\nSHORT_TOKEN=abc\n'
       'LLM_PROJECT=synthetic-project-id\nHASH_SALT=synthetic-salt-value\nSIX_SECRET=abcdef\nFIVE_SECRET=ghijk\n'
       'DATABASE_URL=host=h user=u password=%s dbname=d\n') % (PW, KEY, PW)
VALUES = (PW, KEY, 'synthetic-project-id', 'synthetic-salt-value', 'abcdef', 'ghijk')


def sh(cwd, *a):
    return subprocess.run(list(a), cwd=cwd, capture_output=True, text=True)


def put(root, rel, text):
    p = os.path.join(root, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with io.open(p, 'w', encoding='utf-8') as f:
        f.write(text)


class ScanTest(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp(prefix='secretscan_')
        sh(self.root, 'git', 'init', '-q', '.')
        sh(self.root, 'git', 'config', 'user.email', 'x@example.com')
        sh(self.root, 'git', 'config', 'user.name', 'x')
        put(self.root, 'backend/.env', ENV)
        sh(self.root, 'git', 'commit', '--allow-empty', '-q', '-m', 'base')

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def scan(self, *args):
        r = subprocess.run([sys.executable, SCAN] + list(args), cwd=self.root, capture_output=True, text=True)
        for v in VALUES:
            self.assertNotIn(v, r.stdout + r.stderr, 'значение попало в вывод скана')
        return r.returncode, r.stdout

    def stage(self, rel, text, force=False):
        put(self.root, rel, text)
        sh(self.root, 'git', 'add', *(['-f'] if force else []), rel)

    def test_placeholders_are_clean(self):
        self.stage('backend/.env.example', 'POSTGRES_PASSWORD=CHANGE_ME\nDATABASE_URL=host=h user=u password=CHANGE_ME dbname=d\n')
        rc, out = self.scan()
        self.assertEqual(rc, 0, out)
        self.assertIn('находок нет', out)

    def test_secret_in_added_line_is_found(self):
        self.stage('backend/notes.txt', 'note: %s\n' % PW)
        rc, out = self.scan()
        self.assertEqual(rc, 1, out)
        self.assertIn('.env:POSTGRES_PASSWORD', out)
        self.assertIn('попаданий в добавленных строках: 1', out)

    def test_api_key_is_found(self):
        self.stage('backend/x.go', 'const k = "%s"\n' % KEY)
        rc, out = self.scan()
        self.assertEqual(rc, 1, out)
        self.assertIn('.env:LLM_API_KEY', out)

    def test_password_inside_dsn_is_found(self):
        self.stage('docs/a.md', 'dsn: host=h user=u password=%s dbname=d\n' % PW)
        rc, out = self.scan()
        self.assertEqual(rc, 1, out)
        self.assertIn('пароль в DSN', out)

    def test_real_value_in_env_example_is_found(self):
        self.stage('backend/.env.example', 'POSTGRES_PASSWORD=%s\n' % PW)
        rc, out = self.scan()
        self.assertEqual(rc, 1, out)
        self.assertIn('реальное значение в примере', out)

    def test_env_file_in_index_is_found(self):
        self.stage('backend/.env', ENV, force=True)
        rc, out = self.scan()
        self.assertEqual(rc, 1, out)
        self.assertIn('файл backend/.env', out)

    def test_project_and_salt_keys_are_scanned(self):
        for value, name in (('synthetic-project-id', 'LLM_PROJECT'), ('synthetic-salt-value', 'HASH_SALT')):
            sh(self.root, 'git', 'reset', '-q')
            self.stage('backend/z.txt', 'v: %s\n' % value)
            rc, out = self.scan()
            self.assertEqual(rc, 1, out)
            self.assertIn('.env:' + name, out)

    def test_value_length_boundary_is_six(self):
        self.stage('backend/b.txt', 'abcdef\n')           # ровно 6 знаков: ищется
        rc, out = self.scan()
        self.assertEqual(rc, 1, out)
        self.assertIn('.env:SIX_SECRET', out)
        sh(self.root, 'git', 'reset', '-q')
        self.stage('backend/c.txt', 'ghijk\n')            # 5 знаков: не ищется
        rc, out = self.scan()
        self.assertEqual(rc, 0, out)

    def test_removed_line_is_not_a_finding(self):
        put(self.root, 'backend/old.txt', 'x: %s\n' % PW)
        sh(self.root, 'git', 'add', 'backend/old.txt'); sh(self.root, 'git', 'commit', '-q', '-m', 'old')
        sh(self.root, 'git', 'rm', '-q', 'backend/old.txt')
        rc, out = self.scan()
        self.assertEqual(rc, 0, out)  # удаляемые строки не считаются: скан про то, что добавляется

    def test_non_secret_names_and_short_values_are_ignored(self):
        self.stage('backend/y.txt', 'synthetic-user-name abc 8080\n')
        rc, out = self.scan()
        self.assertEqual(rc, 0, out)

    def scan_file(self, text):
        put(self.root, 'run.log', text)
        return self.scan('--file', os.path.join(self.root, 'run.log'))

    def test_file_mode_clean_log(self):
        rc, out = self.scan_file('сервер слушает 0.0.0.0:8080\nGET /health 200\n')
        self.assertEqual(rc, 0, out)
        self.assertIn('ИТОГ СКАНА ФАЙЛА: находок нет', out)

    def test_file_mode_finds_env_value(self):
        rc, out = self.scan_file('строка %s в журнале\n' % KEY)
        self.assertEqual(rc, 1, out)
        self.assertIn('.env:LLM_API_KEY', out)

    def test_file_mode_finds_activation_code_shape(self):
        rc, out = self.scan_file('код ABCD-2345-WXYZ ввели\n')
        self.assertEqual(rc, 1, out)
        self.assertIn('коды активации', out)
        self.assertNotIn('ABCD-2345-WXYZ', out)

    def test_file_mode_ignores_lookalikes(self):
        # буквы, которых нет в алфавите кода (O, I, 0, 1), и слишком длинные цепочки кодом не считаются
        rc, out = self.scan_file('0O1I-0O1I-0O1I и ABCD-2345-WXYZ-9999\n')
        self.assertEqual(rc, 0, out)

    def test_file_mode_finds_token_shape_and_bearer(self):
        rc, out = self.scan_file('t=%s\n' % ('a' * 43))
        self.assertEqual(rc, 1, out)
        self.assertIn('токеноподобные', out)
        rc, out = self.scan_file('Authorization: Bearer xyz\n')
        self.assertEqual(rc, 1, out)
        self.assertIn('Authorization: Bearer', out)

    def test_file_mode_without_env_still_checks_shapes(self):
        os.remove(os.path.join(self.root, 'backend', '.env'))
        rc, out = self.scan_file('код ABCD-2345-WXYZ\n')
        self.assertEqual(rc, 1, out)
        self.assertIn('backend/.env не найден', out)

    def test_file_mode_needs_exactly_one_path(self):
        rc, _ = self.scan('--file')
        self.assertEqual(rc, 2)

    def test_range_mode(self):
        put(self.root, 'backend/leak.txt', '%s\n' % KEY)
        sh(self.root, 'git', 'add', 'backend/leak.txt'); sh(self.root, 'git', 'commit', '-q', '-m', 'leak')
        rc, out = self.scan('HEAD~1..HEAD')
        self.assertEqual(rc, 1, out)
        rc, out = self.scan()  # индекс пуст: чисто
        self.assertEqual(rc, 0, out)

    def test_no_env_file_skips_check(self):
        os.remove(os.path.join(self.root, 'backend', '.env'))
        self.stage('backend/notes.txt', 'note: %s\n' % PW)
        rc, out = self.scan()
        self.assertEqual(rc, 0, out)
        self.assertIn('проверка пропущена', out)

    def test_outside_git_repository_is_an_error(self):
        d = tempfile.mkdtemp(prefix='secretscan_nogit_')
        try:
            r = subprocess.run([sys.executable, SCAN], cwd=d, capture_output=True, text=True)
            self.assertEqual(r.returncode, 2)
        finally:
            shutil.rmtree(d, ignore_errors=True)


if __name__ == '__main__':
    unittest.main()
