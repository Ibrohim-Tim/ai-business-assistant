# -*- coding: utf-8 -*-
"""Тест встраивания скана в хук .claude/hooks/require-go-checks.sh на СИНТЕТИЧЕСКОМ проекте (настоящие .env не нужны).
Запуск: python3 -m unittest discover -s backend/tools/secretscan -p 'test_hook.py' -v
Хук запускается с CLAUDE_PROJECT_DIR на временный git-проект с минимальным Go-модулем."""
import io
import json
import os
import re
import shutil
import stat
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
        # Журналы упавших шагов хука идут во временный каталог, а не в ~/.cache настоящей машины.
        self.logdir = os.path.join(tempfile.mkdtemp(prefix='hooklogs_'), 'failures')
        self.addCleanup(shutil.rmtree, os.path.dirname(self.logdir), True)

    def tearDown(self):
        shutil.rmtree(self.root, ignore_errors=True)

    def run_hook(self, command):
        env = dict(os.environ, CLAUDE_PROJECT_DIR=self.root, HOOK_FAIL_LOG_DIR=self.logdir)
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
        env = dict(os.environ, CLAUDE_PROJECT_DIR=self.root, HOOK_FAIL_LOG_DIR=self.logdir)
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
        env = dict(os.environ, CLAUDE_PROJECT_DIR=self.root, HOOK_FAIL_LOG_DIR=self.logdir, PATH=fake + os.pathsep + os.environ['PATH'])
        r = subprocess.run(['bash', HOOK], input=json.dumps({'tool_input': {'command': 'git commit -m x'}}), cwd=self.root,
                           env=env, capture_output=True, text=True, timeout=300)
        self.assertEqual((r.returncode, r.stdout.strip()), (0, ''), r.stderr)
        with io.open(calls, encoding='utf-8') as f:
            lines = f.read().splitlines()
        self.assertIn('test ./... -count=1 -p 1', lines)
        self.assertEqual([l for l in lines if l.startswith('test ')], ['test ./... -count=1 -p 1'])


    # ---- журнал упавшего шага --------------------------------------------------------------------------------------
    def run_with_fake_go(self, script, extra_env=None):
        """Хук с подменным `go`: script — тело bash-скрипта (аргументы go пишутся в $@)."""
        fake = tempfile.mkdtemp(prefix='fakego_')
        self.addCleanup(shutil.rmtree, fake, True)
        put(fake, 'go', '#!/bin/bash\n' + script)
        os.chmod(os.path.join(fake, 'go'), 0o755)
        env = dict(os.environ, CLAUDE_PROJECT_DIR=self.root, HOOK_FAIL_LOG_DIR=self.logdir,
                   PATH=fake + os.pathsep + os.environ['PATH'])
        env.update(extra_env or {})
        return subprocess.run(['bash', HOOK], input=json.dumps({'tool_input': {'command': 'git commit -m x'}}), cwd=self.root,
                              env=env, capture_output=True, text=True, timeout=300)

    FAILING_TEST_STEP = 'if [ "$1" = test ]; then for i in $(seq 1 100); do echo "строка-журнала-$i"; done; exit 1; fi\nexit 0\n'

    def saved_logs(self):
        if not os.path.isdir(self.logdir):
            return []
        return sorted(f for f in os.listdir(self.logdir) if f.endswith('.log'))

    def test_failed_step_saves_the_full_log_outside_the_repo(self):
        r = self.run_with_fake_go(self.FAILING_TEST_STEP)
        self.assertEqual(r.returncode, 0, r.stderr)
        d = json.loads(r.stdout)['hookSpecificOutput']
        self.assertEqual(d['permissionDecision'], 'deny')
        logs = self.saved_logs()
        self.assertEqual(len(logs), 1, logs)
        path = os.path.join(self.logdir, logs[0])
        self.assertIn(path, d['permissionDecisionReason'])
        with io.open(path, encoding='utf-8') as f:
            text = f.read()
        self.assertEqual(text.splitlines(), ['строка-журнала-%d' % i for i in range(1, 101)])
        self.assertFalse(os.path.realpath(path).startswith(os.path.realpath(self.root)))

    def test_saved_log_and_dir_are_private(self):
        self.run_with_fake_go(self.FAILING_TEST_STEP)
        self.assertEqual(stat.S_IMODE(os.stat(self.logdir).st_mode), 0o700)
        path = os.path.join(self.logdir, self.saved_logs()[0])
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)

    def test_hook_output_does_not_carry_the_saved_log(self):
        """В вывод хука идёт прежний хвост (последние 60 строк) и путь; начало журнала (строки 1–40) там не появляется."""
        r = self.run_with_fake_go(self.FAILING_TEST_STEP)
        out = r.stdout + r.stderr
        self.assertIn('строка-журнала-100', out)
        self.assertNotIn('строка-журнала-1\\n', out)
        self.assertNotIn('строка-журнала-39', out)

    def test_only_the_last_five_logs_are_kept(self):
        os.makedirs(self.logdir, mode=0o700)
        old = []
        for i in range(7):
            name = '2000010%d-000000-1.log' % (i + 1)
            path = os.path.join(self.logdir, name)
            put(self.logdir, name, 'старый %d\n' % i)
            os.utime(path, (1000 + i, 1000 + i))
            old.append(name)
        other = os.path.join(self.logdir, 'notes.txt')
        put(self.logdir, 'notes.txt', 'чужой файл\n')
        os.utime(other, (1, 1))
        self.run_with_fake_go(self.FAILING_TEST_STEP)
        logs = self.saved_logs()
        self.assertEqual(len(logs), 5, logs)
        self.assertEqual([n for n in logs if n in old], old[-4:])
        self.assertEqual([n for n in logs if n not in old and n.endswith('.log')].__len__(), 1)
        self.assertTrue(os.path.exists(other), 'чужие файлы каталога не трогаем')

    def test_a_pass_saves_nothing(self):
        r = self.run_with_fake_go('exit 0\n')
        self.assertEqual((r.returncode, r.stdout.strip()), (0, ''), r.stderr)
        self.assertEqual(self.saved_logs(), [])
        self.assertFalse(os.path.exists(self.logdir))

    def test_unwritable_log_dir_does_not_break_the_denial(self):
        blocker = os.path.join(os.path.dirname(self.logdir), 'file')
        put(os.path.dirname(self.logdir), 'file', 'не каталог\n')
        r = self.run_with_fake_go(self.FAILING_TEST_STEP, {'HOOK_FAIL_LOG_DIR': os.path.join(blocker, 'sub')})
        self.assertEqual(r.returncode, 0, r.stderr)
        d = json.loads(r.stdout)['hookSpecificOutput']
        self.assertEqual(d['permissionDecision'], 'deny')
        self.assertNotIn('Полный журнал', d['permissionDecisionReason'])

    def test_default_dir_is_under_home_when_not_overridden(self):
        home = tempfile.mkdtemp(prefix='hookhome_')
        self.addCleanup(shutil.rmtree, home, True)
        env = {'HOME': home}
        fake = tempfile.mkdtemp(prefix='fakego_')
        self.addCleanup(shutil.rmtree, fake, True)
        put(fake, 'go', '#!/bin/bash\n' + self.FAILING_TEST_STEP)
        os.chmod(os.path.join(fake, 'go'), 0o755)
        full = dict(os.environ, CLAUDE_PROJECT_DIR=self.root, HOME=home, PATH=fake + os.pathsep + os.environ['PATH'])
        full.pop('HOOK_FAIL_LOG_DIR', None)
        r = subprocess.run(['bash', HOOK], input=json.dumps({'tool_input': {'command': 'git commit -m x'}}), cwd=self.root,
                           env=full, capture_output=True, text=True, timeout=300)
        self.assertEqual(r.returncode, 0, r.stderr)
        default = os.path.join(home, '.cache', 'ai-assistant', 'hook-failures')
        self.assertEqual(len([f for f in os.listdir(default) if f.endswith('.log')]), 1)
        self.assertEqual(stat.S_IMODE(os.stat(default).st_mode), 0o700)

    def test_failed_scan_step_is_saved_too(self):
        r = self.run_copy(self.hook_copy('import sys\nprint("scan-marker")\nsys.exit(2)\n'))
        self.assertEqual(r.returncode, 0, r.stderr)
        logs = self.saved_logs()
        self.assertEqual(len(logs), 1, logs)
        with io.open(os.path.join(self.logdir, logs[0]), encoding='utf-8') as f:
            self.assertIn('scan-marker', f.read())


SETTINGS = os.path.join(os.path.dirname(HOOK), '..', 'settings.json')


class HookTimeBudgetTest(unittest.TestCase):
    """Хук, превысивший свой таймаут в settings.json, коммит НЕ блокирует (проверено 2026-12-23: коммиты шли ровно 480 с и проходили
    при красном тесте, потому что полный go test перестал укладываться в 480 с, а лимит шага стоял 600 с). Поэтому сумма лимитов шагов
    хука обязана быть меньше таймаута хука с запасом."""
    MARGIN = 60

    def hook_timeout(self):
        with io.open(SETTINGS, encoding='utf-8') as f:
            cfg = json.load(f)
        found = [h['timeout'] for g in cfg['hooks']['PreToolUse'] for h in g['hooks'] if h['command'].endswith('require-go-checks.sh')]
        self.assertEqual(len(found), 1, 'ровно одна запись хука в settings.json')
        return found[0]

    def step_limits(self):
        with io.open(HOOK, encoding='utf-8') as f:
            text = f.read()
        limits = [int(x) for x in re.findall(r'with_timeout (\d+)\b', text)]
        limits += [int(x) for x in re.findall(r'run_step "[^"]*" (\d+)\b', text)]
        return limits

    def test_the_step_limits_are_found(self):
        # положительный контроль: скан, gofmt, build, vet и test, пять лимитов
        self.assertGreaterEqual(len(self.step_limits()), 5)

    def test_all_steps_fit_into_the_hook_timeout_with_a_margin(self):
        total, timeout = sum(self.step_limits()), self.hook_timeout()
        self.assertLessEqual(total + self.MARGIN, timeout, 'сумма лимитов шагов %d с, таймаут хука %d с' % (total, timeout))

    def test_the_go_test_step_alone_fits_the_current_suite_with_room(self):
        # полный go test сейчас идёт около 10 минут (сумма пакетов 625 с на 2026-12-23): лимит шага не ниже 15 минут
        with io.open(HOOK, encoding='utf-8') as f:
            m = re.search(r'run_step "go test [^"]*" (\d+)\b', f.read())
        self.assertIsNotNone(m)
        self.assertGreaterEqual(int(m.group(1)), 900)


if __name__ == '__main__':
    unittest.main()
