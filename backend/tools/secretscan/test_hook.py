# -*- coding: utf-8 -*-
"""Тест встраивания скана в хук .claude/hooks/require-go-checks.sh на СИНТЕТИЧЕСКОМ проекте (настоящие .env не нужны).
Запуск: python3 -m unittest discover -s backend/tools/secretscan -p 'test_hook.py' -v
Хук запускается с CLAUDE_PROJECT_DIR на временный git-проект с минимальным Go-модулем."""
import io
import json
import os
import shutil
import subprocess
import tempfile
import unittest

HOOK = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', '..', '..', '.claude', 'hooks', 'require-go-checks.sh'))
PW = 'synthetic-pass-123456'
NEEDED = all(shutil.which(x) for x in ('go', 'perl', 'python3', 'bash'))


def sh(cwd, *a):
    return subprocess.run(list(a), cwd=cwd, capture_output=True, text=True)


def put(root, rel, text):
    p = os.path.join(root, rel)
    os.makedirs(os.path.dirname(p), exist_ok=True)
    with io.open(p, 'w', encoding='utf-8') as f:
        f.write(text)


@unittest.skipUnless(NEEDED, 'нужны go, perl, python3, bash')
class HookScanTest(unittest.TestCase):
    def setUp(self):
        self.root = tempfile.mkdtemp(prefix='hookscan_')
        sh(self.root, 'git', 'init', '-q', '.')
        sh(self.root, 'git', 'config', 'user.email', 'x@example.com')
        sh(self.root, 'git', 'config', 'user.name', 'x')
        put(self.root, 'backend/go.mod', 'module synthetic\n\ngo 1.21\n')
        put(self.root, 'backend/main.go', 'package main\n\nfunc main() {}\n')
        put(self.root, 'backend/.env', 'POSTGRES_PASSWORD=%s\n' % PW)
        sh(self.root, 'git', 'add', 'backend/go.mod', 'backend/main.go')
        sh(self.root, 'git', 'commit', '-q', '-m', 'base')

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def run_hook(self, command):
        env = dict(os.environ, CLAUDE_PROJECT_DIR=self.root)
        r = subprocess.run(['bash', HOOK], input=json.dumps({'tool_input': {'command': command}}), cwd=self.root,
                           env=env, capture_output=True, text=True, timeout=300)
        self.assertNotIn(PW, r.stdout + r.stderr, 'значение попало в вывод хука')
        return r

    def stage(self, rel, text):
        put(self.root, rel, text)
        sh(self.root, 'git', 'add', rel)

    def test_clean_commit_is_silent(self):
        self.stage('backend/readme.txt', 'ничего секретного\n')
        r = self.run_hook('git commit -m x')
        self.assertEqual((r.returncode, r.stdout.strip()), (0, ''), r.stderr)

    def test_secret_in_staged_diff_is_denied(self):
        self.stage('backend/notes.txt', 'dsn: %s\n' % PW)
        r = self.run_hook('git commit -m x')
        self.assertEqual(r.returncode, 0, r.stderr)
        d = json.loads(r.stdout)['hookSpecificOutput']
        self.assertEqual(d['permissionDecision'], 'deny')
        self.assertIn('найдены секреты', d['permissionDecisionReason'])
        self.assertIn('.env:POSTGRES_PASSWORD', d['permissionDecisionReason'])

    def test_non_commit_commands_are_not_scanned(self):
        self.stage('backend/notes.txt', 'dsn: %s\n' % PW)
        r = self.run_hook('git status')
        self.assertEqual((r.returncode, r.stdout.strip()), (0, ''), r.stderr)


    def hook_copy(self, scan_body=None):
        """Копия хука во временном проекте с подменённым scan.py (None: scan.py отсутствует)."""
        base = tempfile.mkdtemp(prefix='hookcopy_')
        self.addCleanup(shutil.rmtree, base, True)
        os.makedirs(os.path.join(base, '.claude', 'hooks'))
        shutil.copy(HOOK, os.path.join(base, '.claude', 'hooks', 'require-go-checks.sh'))
        if scan_body is not None:
            put(base, 'backend/tools/secretscan/scan.py', scan_body)
        return os.path.join(base, '.claude', 'hooks', 'require-go-checks.sh')

    def run_copy(self, hook):
        env = dict(os.environ, CLAUDE_PROJECT_DIR=self.root)
        return subprocess.run(['bash', hook], input=json.dumps({'tool_input': {'command': 'git commit -m x'}}), cwd=self.root,
                              env=env, capture_output=True, text=True, timeout=300)

    def test_scan_error_blocks_the_commit(self):
        r = self.run_copy(self.hook_copy('import sys\nsys.exit(2)\n'))
        self.assertEqual(r.returncode, 0, r.stderr)
        d = json.loads(r.stdout)['hookSpecificOutput']
        self.assertEqual(d['permissionDecision'], 'deny')
        self.assertIn('завершился с ошибкой (код 2)', d['permissionDecisionReason'])

    def test_missing_scan_script_blocks_the_commit(self):
        r = self.run_copy(self.hook_copy(None))
        self.assertEqual(r.returncode, 2, r.stdout)
        self.assertIn('не найден', r.stderr)

    def test_go_test_runs_packages_one_at_a_time(self):
        """Хук запускает `go test ./... -count=1 -p 1`: пакеты с базой делят одну тестовую базу и очередь на advisory-локе, при
        параллельном запуске ожидание лока входит в таймер каждого пакета. Подменный `go` пишет аргументы вызовов."""
        fake = tempfile.mkdtemp(prefix='fakego_')
        self.addCleanup(shutil.rmtree, fake, True)
        calls = os.path.join(fake, 'calls.txt')
        put(fake, 'go', '#!/bin/bash\necho "$*" >> %s\nexit 0\n' % calls)
        os.chmod(os.path.join(fake, 'go'), 0o755)
        env = dict(os.environ, CLAUDE_PROJECT_DIR=self.root, PATH=fake + os.pathsep + os.environ['PATH'])
        r = subprocess.run(['bash', HOOK], input=json.dumps({'tool_input': {'command': 'git commit -m x'}}), cwd=self.root,
                           env=env, capture_output=True, text=True, timeout=300)
        self.assertEqual((r.returncode, r.stdout.strip()), (0, ''), r.stderr)
        with io.open(calls, encoding='utf-8') as f:
            lines = f.read().splitlines()
        self.assertIn('test ./... -count=1 -p 1', lines)
        self.assertEqual([l for l in lines if l.startswith('test ')], ['test ./... -count=1 -p 1'])


if __name__ == '__main__':
    unittest.main()
