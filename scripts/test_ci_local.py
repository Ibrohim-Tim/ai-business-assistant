#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Тесты scripts/ci_local на временном репозитории с поддельными go, gofmt, flutter, golangci-lint, swiftc (PATH из подделок).

Настоящие Go и Flutter не запускаются: проверяется выбор шагов, команды и их окружение, таблица, код выхода и то,
что значения из backend/.env не печатаются. Значения выдуманные. Запуск: python3 -m unittest discover -s scripts -p 'test_*.py'
"""
import os
import re
import shutil
import stat
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, 'ci_local')

GIT_ENV = {
    'GIT_AUTHOR_NAME': 't', 'GIT_AUTHOR_EMAIL': 't@example.invalid',
    'GIT_COMMITTER_NAME': 't', 'GIT_COMMITTER_EMAIL': 't@example.invalid',
}
DB_SECRET = 'postgres://assistant_test:invented-db-secret-7788@localhost:5432/assistant_test'

SHIM = r'''#!/bin/bash
# поддельный инструмент: пишет вызов в журнал и возвращает код из FAKE_<ИМЯ>_<ПОДКОМАНДА>_RC или FAKE_<ИМЯ>_RC
name="$(basename "$0")"
sub="${1:-}"
echo "$name $* | GOPROXY=${GOPROXY-unset} DB=$([ -n "${TEST_DATABASE_URL:-}" ] && echo set || echo unset)" >> "$FAKE_LOG"
up="$(echo "$name" | tr a-z- A-Z_)"; usub="$(echo "$sub" | tr a-z- A-Z_)"
v1="FAKE_${up}_${usub}_RC"; v2="FAKE_${up}_RC"
rc="${!v1:-${!v2:-0}}"
if [ "$name" = gofmt ] && [ -n "${FAKE_GOFMT_OUT:-}" ]; then echo "$FAKE_GOFMT_OUT"; fi
[ "$rc" = "0" ] || echo "ошибка поддельного $name $sub"
exit "$rc"
'''
OPENPYXL = '# поддельный openpyxl для проверки импорта\n'


def run(cmd, cwd, env=None):
    e = dict(os.environ)
    e.update(GIT_ENV)
    e.update(env or {})
    return subprocess.run(cmd, cwd=cwd, env=e, capture_output=True, text=True)


def git(cwd, *args):
    r = run(['git'] + list(args), cwd)
    assert r.returncode == 0, (args, r.stderr)
    return r.stdout


class Fake(unittest.TestCase):
    TOOLS = ['go', 'gofmt', 'flutter', 'golangci-lint', 'swiftc']

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='ci-local-test-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.origin = os.path.join(self.tmp, 'origin.git')
        self.work = os.path.join(self.tmp, 'work')
        self.bin = os.path.join(self.tmp, 'bin')
        self.home = os.path.join(self.tmp, 'home')
        self.pylib = os.path.join(self.tmp, 'pylib')
        self.log = os.path.join(self.tmp, 'calls.log')
        self.sysbin = os.path.join(self.tmp, 'sysbin')
        for d in (self.bin, self.home, self.pylib, self.sysbin):
            os.makedirs(d)
        # только нужные системные утилиты (настоящих swiftc, go и flutter в PATH быть не должно: «нет инструмента» проверяется честно)
        for tool in ['git', 'python3', 'bash', 'sh', 'sed', 'grep', 'sort', 'tr', 'wc', 'head', 'tail', 'cat', 'date', 'mktemp',
                     'rm', 'mkdir', 'chmod', 'dirname', 'basename', 'env', 'tee', 'ls', 'sleep', 'uname', 'xcrun', 'xcode-select']:
            for d in ('/usr/bin', '/bin'):
                src = os.path.join(d, tool)
                if os.path.exists(src):
                    os.symlink(src, os.path.join(self.sysbin, tool))
                    break
        open(self.log, 'w').close()
        for t in self.TOOLS:
            self.add_tool(t)
        with open(os.path.join(self.pylib, 'openpyxl.py'), 'w') as f:
            f.write(OPENPYXL)
        git(self.tmp, 'init', '--bare', '-b', 'main', self.origin)
        git(self.tmp, 'clone', '-q', self.origin, self.work)
        git(self.work, 'config', 'commit.gpgsign', 'false')
        passing = 'import unittest\nclass T(unittest.TestCase):\n    def test_ok(self):\n        pass\n'
        self.write('backend/go.mod', 'module x\n')
        self.write('backend/internal/a/a.go', 'package a\n')
        self.write('backend/internal/b/b.go', 'package b\n')
        self.write('app/lib/features/x/foo.dart', '// foo\n')
        self.write('app/test/features/x/foo_test.dart', '// test\n')
        self.write('app/ios/Runner/AppDelegate.swift', '// swift\n')
        self.write('app/integration_test/run_all.sh', '#!/usr/bin/env bash\necho hi\n')
        for d in ('app/integration_test/tools', 'app/tools', 'backend/tools/secretscan', 'backend/tools/asklive',
                  'backend/tools/mutation/lib', 'backend/tools/profile1c', 'backend/tools/import1c', 'backend/tools/storesales', 'scripts'):
            self.write(d + '/test_ok.py', passing)
        self.write('.gitignore', 'backend/.env\n')
        git(self.work, 'add', '-A')
        git(self.work, 'commit', '-q', '-m', 'first')
        git(self.work, 'push', '-q', 'origin', 'main')

    def add_tool(self, name):
        p = os.path.join(self.bin, name)
        with open(p, 'w') as f:
            f.write(SHIM)
        os.chmod(p, os.stat(p).st_mode | stat.S_IXUSR)

    def remove_tool(self, name):
        os.remove(os.path.join(self.bin, name))

    def write(self, path, text='x\n'):
        full = os.path.join(self.work, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, 'w', encoding='utf-8') as f:
            f.write(text)

    def commit(self, msg='c'):
        git(self.work, 'add', '-A')
        git(self.work, 'commit', '-q', '-m', msg)

    def ci(self, *args, env=None, db=True, xlsx=True):
        e = {
            'CI_LOCAL_REPO': self.work,
            'PATH': self.bin + ':' + self.sysbin,
            'HOME': self.home,
            'FAKE_LOG': self.log,
            'LANG': 'en_US.UTF-8',
        }
        if xlsx:
            e['PYTHONPATH'] = self.pylib
        if db:
            e['TEST_DATABASE_URL'] = DB_SECRET
        e.update(env or {})
        if not db:
            e.pop('TEST_DATABASE_URL', None)
        base = dict(os.environ)
        # герметично: ci_local сам запускает эти тесты (шаг «Python-тесты») и выставляет в окружение GOPROXY=off и строку базы
        for name in list(base):
            if name in ('TEST_DATABASE_URL', 'GOPROXY', 'GOFLAGS', 'GOCACHE', 'GONOSUMDB', 'GOSUMDB') or name.startswith('CI_LOCAL_'):
                base.pop(name)
        base.update(GIT_ENV)
        base.update(e)
        return subprocess.run(['bash', SCRIPT] + list(args), cwd=self.work, env=base, capture_output=True, text=True)

    def calls(self):
        with open(self.log, encoding='utf-8') as f:
            return f.read().splitlines()


class FullRun(Fake):
    def test_all_green(self):
        r = self.ci()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn('ВСЁ ЗЕЛЁНОЕ', r.stdout)
        calls = '\n'.join(self.calls())
        for needle in ['gofmt -l .', 'go vet ./...', 'go build ./...', 'golangci-lint run ./...', 'go test ./... -count=1',
                       'flutter pub get --offline', 'flutter analyze --no-pub', 'flutter test --no-pub', 'swiftc -parse']:
            self.assertIn(needle, calls, needle)
        for title in ['gofmt', 'go vet', 'go build', 'golangci-lint', 'go test', 'flutter analyze', 'flutter test',
                      'secretscan', 'лишние файлы', 'Python-тесты', 'bash -n', 'swiftc -parse']:
            self.assertIn(title, r.stdout, title)

    def test_no_network_by_default(self):
        self.ci()
        calls = self.calls()
        self.assertTrue(all('GOPROXY=off' in c for c in calls if c.startswith('go ')), calls)
        self.assertTrue(any(c.startswith('flutter pub get --offline') for c in calls))

    def test_online_drops_restrictions(self):
        self.ci('--online')
        calls = self.calls()
        self.assertTrue(any(c.startswith('flutter pub get |') for c in calls), calls)
        self.assertTrue(all('GOPROXY=unset' in c for c in calls if c.startswith('go ')), calls)

    def test_works_when_origin_is_unreachable(self):
        git(self.work, 'remote', 'set-url', 'origin', os.path.join(self.tmp, 'нет.git'))
        r = self.ci()
        self.assertEqual(r.returncode, 0, r.stdout)

    def test_never_fetches_or_pushes(self):
        before = git(self.origin, 'rev-parse', 'main')
        self.write('app/lib/x.dart')
        self.commit()
        self.ci()
        self.assertEqual(git(self.origin, 'rev-parse', 'main'), before)

    def test_list_does_not_run_anything(self):
        r = self.ci('--list')
        self.assertEqual(r.returncode, 0)
        self.assertEqual(self.calls(), [])

    def test_unknown_argument(self):
        self.assertEqual(self.ci('--push').returncode, 2)


class Failures(Fake):
    def test_vet_failure(self):
        r = self.ci(env={'FAKE_GO_VET_RC': '1'})
        self.assertEqual(r.returncode, 1)
        self.assertIn('УПАЛ', r.stdout)
        self.assertIn('ошибка поддельного go vet', r.stdout, 'хвост журнала показан')
        self.assertIn('ЕСТЬ ПАДЕНИЯ', r.stdout)

    def test_gofmt_output_fails(self):
        r = self.ci(env={'FAKE_GOFMT_OUT': 'internal/a/a.go'})
        self.assertEqual(r.returncode, 1)
        self.assertIn('не отформатированы', r.stdout)

    def test_flutter_test_failure(self):
        r = self.ci(env={'FAKE_FLUTTER_TEST_RC': '1'})
        self.assertEqual(r.returncode, 1)

    def test_analyze_failure(self):
        r = self.ci(env={'FAKE_FLUTTER_ANALYZE_RC': '1'})
        self.assertEqual(r.returncode, 1)

    def test_a_failure_does_not_stop_other_steps(self):
        self.ci(env={'FAKE_GO_BUILD_RC': '1'})
        self.assertTrue(any(c.startswith('flutter test') for c in self.calls()))

    def test_extra_file_in_diff(self):
        self.write('docs/run.log')
        self.commit()
        r = self.ci()
        self.assertEqual(r.returncode, 1)
        self.assertIn('docs/run.log', r.stdout)

    def test_secret_value_in_added_line(self):
        self.write('backend/.env', 'AUTH_HASH_PEPPER=invented-pepper-value-123456\n')
        self.write('docs/n.md', 'вставил invented-pepper-value-123456\n')
        self.commit()
        r = self.ci()
        self.assertEqual(r.returncode, 1)
        self.assertNotIn('invented-pepper-value-123456', r.stdout + r.stderr)

    def test_broken_shell_script(self):
        self.write('scripts/bad.sh', '#!/usr/bin/env bash\nif then fi (\n')
        self.commit()
        r = self.ci()
        self.assertEqual(r.returncode, 1)
        self.assertIn('bash -n: scripts/bad.sh', r.stdout)

    def test_failing_python_test(self):
        self.write('scripts/test_bad.py', 'import unittest\nclass T(unittest.TestCase):\n    def test_x(self):\n        self.fail("нарочно")\n')
        self.commit()
        r = self.ci()
        self.assertEqual(r.returncode, 1)

    def test_logs_kept_only_on_failure(self):
        r = self.ci(env={'FAKE_GO_VET_RC': '1'})
        path = r.stdout.split('Журналы шагов: ')[1].strip()
        self.addCleanup(shutil.rmtree, path, True)
        self.assertTrue(os.path.isdir(path))
        ok = self.ci()
        self.assertNotIn('Журналы шагов', ok.stdout)


class Skips(Fake):
    def assert_not_all_checked(self, r, needle):
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('пропущен', r.stdout)
        self.assertIn(needle, r.stdout)
        self.assertIn('НЕ ВСЁ ПРОВЕРЕНО', r.stdout)
        self.assertNotIn('ВСЁ ЗЕЛЁНОЕ', r.stdout)

    def test_no_database_url(self):
        r = self.ci(db=False)
        self.assert_not_all_checked(r, 'нет TEST_DATABASE_URL')
        self.assertFalse(any(c.startswith('go test') for c in self.calls()))

    def test_no_golangci_lint(self):
        self.remove_tool('golangci-lint')
        self.assert_not_all_checked(self.ci(), 'golangci-lint не установлен')

    def test_no_openpyxl(self):
        r = self.ci(xlsx=False)
        self.assert_not_all_checked(r, 'нет openpyxl')

    def test_no_swiftc(self):
        self.remove_tool('swiftc')
        self.assert_not_all_checked(self.ci(), 'нет swiftc')

    def test_no_go(self):
        self.remove_tool('go')
        self.assert_not_all_checked(self.ci(), 'нет go в PATH')

    def test_no_flutter(self):
        self.remove_tool('flutter')
        self.assert_not_all_checked(self.ci(), 'нет flutter в PATH')


class XlsxPython(Fake):
    """Шаг с openpyxl (profile1c, import1c, storesales): python берётся из CI_LOCAL_PYTHON_XLSX, затем из venv ~/.venvs/profile1c, затем из CI_LOCAL_PYTHON."""

    def wrapper(self, path, tag, with_openpyxl=True):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        marks = os.path.join(self.tmp, 'xlsx_python.log')
        env = 'PYTHONPATH=%s ' % self.pylib if with_openpyxl else ''
        with open(path, 'w') as f:
            f.write('#!/bin/sh\necho %s >> %s\nexec env %spython3 "$@"\n' % (tag, marks, env))
        os.chmod(path, 0o755)
        return marks

    def venv(self, **kw):
        return self.wrapper(os.path.join(self.home, '.venvs', 'profile1c', 'bin', 'python'), 'venv', **kw)

    def used(self, marks):
        with open(marks) as f:
            return set(f.read().split())

    def needs_openpyxl(self):
        """Тесты трёх каталогов сами импортируют openpyxl: запущенные не тем python, они упадут."""
        for d in ('profile1c', 'import1c', 'storesales'):
            self.write('backend/tools/%s/test_ok.py' % d,
                       'import unittest\nimport openpyxl\nclass T(unittest.TestCase):\n    def test_ok(self):\n        pass\n')
        self.commit('openpyxl')

    def test_the_tests_of_the_three_directories_run_under_the_chosen_python(self):
        self.needs_openpyxl()
        marks = self.venv()
        r = self.ci(xlsx=False)
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.used(marks), {'venv'})

    def test_the_profile1c_venv_is_used_when_the_default_python_has_no_openpyxl(self):
        marks = self.venv()
        r = self.ci(xlsx=False)
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertNotIn('пропущен', r.stdout)
        self.assertEqual(self.used(marks), {'venv'})

    def test_a_venv_without_openpyxl_is_not_taken_and_the_step_is_skipped(self):
        self.venv(with_openpyxl=False)
        r = self.ci(xlsx=False)
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('нет openpyxl', r.stdout)
        self.assertIn('НЕ ВСЁ ПРОВЕРЕНО', r.stdout)

    def test_the_explicit_python_wins_over_the_venv(self):
        marks = self.venv()
        self.wrapper(os.path.join(self.tmp, 'explicit', 'python'), 'explicit')
        r = self.ci(xlsx=False, env={'CI_LOCAL_PYTHON_XLSX': os.path.join(self.tmp, 'explicit', 'python')})
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.used(marks), {'explicit'})

    def test_the_default_python_is_the_last_resort(self):
        r = self.ci()
        self.assertEqual(r.returncode, 0, r.stdout)

    def test_without_any_python_with_openpyxl_the_step_is_skipped(self):
        r = self.ci(xlsx=False)
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('нет openpyxl', r.stdout)


class Database(Fake):
    def test_url_from_env_file_reaches_go_test_and_is_not_printed(self):
        self.write('backend/.env', 'TEST_DATABASE_URL="%s"\n' % DB_SECRET)
        r = self.ci(db=False)
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertTrue(any(c.startswith('go test') and 'DB=set' in c for c in self.calls()), self.calls())
        self.assertNotIn('invented-db-secret-7788', r.stdout + r.stderr)

    def test_url_from_environment(self):
        r = self.ci()
        self.assertNotIn('invented-db-secret-7788', r.stdout + r.stderr)
        self.assertTrue(any(c.startswith('go test') and 'DB=set' in c for c in self.calls()))

    def test_other_go_steps_do_not_get_the_url(self):
        self.ci()
        vet = [c for c in self.calls() if c.startswith('go vet')]
        self.assertTrue(vet and all('DB=unset' in c for c in vet), vet)


class Fast(Fake):
    def test_flutter_only_change(self):
        self.write('app/lib/features/x/foo.dart', '// changed\n')
        self.commit()
        r = self.ci('--fast')
        self.assertEqual(r.returncode, 0, r.stdout)
        calls = '\n'.join(self.calls())
        self.assertIn('flutter analyze', calls)
        self.assertIn('flutter test --no-pub test/features/x/foo_test.dart', calls)
        self.assertNotIn('go vet', calls)
        self.assertNotIn('swiftc', calls)
        self.assertIn('--fast', r.stdout)

    def test_go_change_tests_only_touched_packages(self):
        self.write('backend/internal/a/a.go', 'package a\n// changed\n')
        self.commit()
        r = self.ci('--fast')
        self.assertEqual(r.returncode, 0, r.stdout)
        calls = '\n'.join(self.calls())
        self.assertIn('go test ./internal/a -count=1', calls)
        self.assertNotIn('internal/b', calls)
        self.assertNotIn('flutter', calls)

    def test_go_mod_change_runs_everything(self):
        self.write('backend/go.mod', 'module x\n// changed\n')
        self.commit()
        self.ci('--fast')
        self.assertIn('go test ./... -count=1', '\n'.join(self.calls()))

    def test_changed_test_file_runs_itself(self):
        self.write('app/test/features/x/foo_test.dart', '// changed\n')
        self.commit()
        self.ci('--fast')
        self.assertIn('flutter test --no-pub test/features/x/foo_test.dart', '\n'.join(self.calls()))

    def test_lib_file_without_mirror_test(self):
        self.write('app/lib/features/y/new.dart')
        self.commit()
        r = self.ci('--fast')
        self.assertFalse(any(c.startswith('flutter test') for c in self.calls()))
        self.assertIn('нет тестов по затронутым файлам', r.stdout)

    def test_swift_change(self):
        self.write('app/ios/Runner/AppDelegate.swift', '// changed\n')
        self.commit()
        self.ci('--fast')
        self.assertTrue(any(c.startswith('swiftc -parse') for c in self.calls()))

    def test_script_change_runs_bash_and_python_only(self):
        self.write('scripts/new.sh', '#!/usr/bin/env bash\necho 1\n')
        self.commit()
        r = self.ci('--fast')
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.calls(), [], 'ни Go, ни Flutter не вызывались')

    def test_uncommitted_and_untracked_files_count(self):
        self.write('backend/internal/b/b.go', 'package b\n// не закоммичено\n')
        self.write('app/lib/features/z/untracked.dart')
        r = self.ci('--fast')
        calls = '\n'.join(self.calls())
        self.assertIn('go test ./internal/b', calls)
        self.assertIn('flutter analyze', calls)
        self.assertIn('затронуто файлов: 2', r.stdout)

    def test_staged_file_counts(self):
        self.write('backend/internal/a/a.go', 'package a\n// staged\n')
        git(self.work, 'add', '-A')
        self.ci('--fast')
        self.assertIn('go test ./internal/a', '\n'.join(self.calls()))

    def test_secretscan_and_extra_files_always_run(self):
        r = self.ci('--fast', '--list')
        self.assertRegex(r.stdout, r'идёт\s+secretscan')
        self.assertRegex(r.stdout, r'идёт\s+extrafiles')
        self.assertRegex(r.stdout, r'не затронуто\s+govet')

    def test_fast_notes_the_limits(self):
        self.write('app/lib/features/x/foo.dart', '// c\n')
        self.commit()
        r = self.ci('--fast')
        self.assertIn('полный прогон', r.stdout)


class FlutterShardsStep(Fake):
    """Охрана частей тестов Flutter (в CI она в задании flutter-analyze) есть и в ci_local."""

    def stub_python(self, fail_on):
        path = os.path.join(self.tmp, 'pystub')
        with open(path, 'w') as f:
            f.write('#!/bin/bash\ncase "$*" in *%s*) echo "ошибка охраны"; exit 1 ;; esac\nexec python3 "$@"\n' % fail_on)
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        return path

    def test_step_is_listed_and_runs_in_a_full_run(self):
        self.assertRegex(self.ci('--list').stdout, r'идёт\s+fshards')
        r = self.ci()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertRegex(r.stdout, r'части тестов Flutter \(охрана\)\s+ok')

    def test_a_failed_guard_fails_the_run(self):
        r = self.ci(env={'CI_LOCAL_PYTHON': self.stub_python('flutter_shards.py')})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertRegex(r.stdout, r'части тестов Flutter \(охрана\)\s+УПАЛ')
        self.assertIn('ошибка охраны', r.stdout)

    def test_fast_runs_the_guard_for_changed_tests_only(self):
        self.write('app/test/features/x/foo_test.dart', '// changed\n')
        self.commit()
        r = self.ci('--fast', '--list')
        self.assertRegex(r.stdout, r'идёт\s+fshards')
        git(self.work, 'reset', '-q', '--hard', 'origin/main')
        self.write('backend/internal/a/a.go', 'package a\n// c\n')
        self.commit()
        r = self.ci('--fast', '--list')
        self.assertRegex(r.stdout, r'не затронуто\s+fshards')


class CiYmlParity(unittest.TestCase):
    """ci_local обещает «те же проверки, что в CI»: каталоги python-тестов в нём и в задании «Скрипты» ci.yml совпадают, и правки
    в scripts/ запускают macOS-задание. Читаются настоящие файлы репозитория, не временный клон."""

    ROOT = os.path.dirname(HERE)

    def ci_yml(self):
        with open(os.path.join(self.ROOT, '.github', 'workflows', 'ci.yml'), encoding='utf-8') as f:
            return f.read()

    def test_unittest_directories_of_the_scripts_job_equal_those_of_ci_local(self):
        in_ci = set(re.findall(r"unittest discover -s (\S+) -p 'test_\*\.py'", self.ci_yml()))
        # профильные тесты (profile1c, import1c) идут в отдельном задании pytools и в ci_local отдельным шагом pyxlsx
        in_ci -= {'backend/tools/profile1c', 'backend/tools/import1c', 'backend/tools/storesales'}
        with open(SCRIPT, encoding='utf-8') as f:
            m = re.search(r'for d in (scripts [^;]+); do', f.read())
        self.assertIsNotNone(m)
        in_local = set(m.group(1).split())
        self.assertIn('scripts', in_ci, 'CI не запускает тесты scripts/')
        self.assertEqual(in_ci, in_local)

    def test_changes_in_scripts_start_the_macos_job(self):
        m = re.search(r"pattern='([^']+)'", self.ci_yml())
        self.assertIsNotNone(m)
        self.assertRegex('scripts/prepush', m.group(1))
        self.assertRegex('app/ios/Runner/AppDelegate.swift', m.group(1))
        self.assertNotRegex('backend/main.go', m.group(1))

    def test_bash_n_of_scripts_is_in_ci(self):
        text = self.ci_yml()
        self.assertIn('bash -n для scripts/', text)
        self.assertIn('for f in scripts/*', text)


if __name__ == '__main__':
    unittest.main()
