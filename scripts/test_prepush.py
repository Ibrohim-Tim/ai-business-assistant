#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Тесты scripts/prepush на временных репозиториях (bare origin и клон), без сети и без настоящих секретов.

Запуск: python3 -m unittest discover -s scripts -p 'test_*.py'
Значения «секретов» выдуманные.
"""
import os
import shutil
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, 'prepush')
CONF = os.path.join(HERE, 'prepush.conf')

GIT_ENV = {
    'GIT_AUTHOR_NAME': 't', 'GIT_AUTHOR_EMAIL': 't@example.invalid',
    'GIT_COMMITTER_NAME': 't', 'GIT_COMMITTER_EMAIL': 't@example.invalid',
}


def run(cmd, cwd, env=None):
    e = dict(os.environ)
    e.update(GIT_ENV)
    e.update(env or {})
    return subprocess.run(cmd, cwd=cwd, env=e, capture_output=True, text=True)


def git(cwd, *args):
    r = run(['git'] + list(args), cwd)
    assert r.returncode == 0, (args, r.stderr)
    return r.stdout


class Repo(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='prepush-test-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.origin = os.path.join(self.tmp, 'origin.git')
        self.work = os.path.join(self.tmp, 'work')
        git(self.tmp, 'init', '--bare', '-b', 'main', self.origin)
        git(self.tmp, 'clone', '-q', self.origin, self.work)
        git(self.work, 'config', 'commit.gpgsign', 'false')
        self.write('README.md', 'x\n')
        self.commit('first')
        git(self.work, 'push', '-q', 'origin', 'main')

    def write(self, path, text='x\n'):
        full = os.path.join(self.work, path)
        os.makedirs(os.path.dirname(full), exist_ok=True)
        with open(full, 'w', encoding='utf-8') as f:
            f.write(text)

    def commit(self, msg, *paths):
        git(self.work, 'add', '-A')
        git(self.work, 'commit', '-q', '-m', msg)

    def prepush(self, *args, env=None):
        # шаги 7 (go test) и 8 (golangci-lint) в остальных тестах заменены на true; их собственные тесты — классы GoTests и Lint
        e = {'PREPUSH_REPO': self.work, 'PREPUSH_GOTEST': 'true', 'PREPUSH_LINT': 'true', 'TMPDIR': self.tmp}
        e.update(env or {})
        return run(['bash', SCRIPT] + list(args), self.work, e)

    def origin_head(self):
        return git(self.origin, 'rev-parse', 'main').strip()


class Clean(Repo):
    def test_clean_range_is_allowed(self):
        self.write('app/lib/a.dart')
        self.commit('добавил файл')
        before = self.origin_head()
        r = self.prepush()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn('МОЖНО ПУШИТЬ (1 коммитов)', r.stdout)
        self.assertEqual(self.origin_head(), before, 'скрипт ничего не пушит')

    def test_empty_range_says_nothing_to_push(self):
        r = self.prepush()
        self.assertEqual(r.returncode, 0)
        self.assertIn('НЕЧЕГО ПУШИТЬ', r.stdout)

    def test_unknown_argument(self):
        self.assertEqual(self.prepush('--force').returncode, 2)

    def test_help(self):
        r = self.prepush('--help')
        self.assertEqual(r.returncode, 0)
        self.assertIn('prepush', r.stdout)
        self.assertIn('8. golangci-lint run ./...', r.stdout)  # справка доходит до последнего шага
        self.assertIn('Совместимо с bash 3.2', r.stdout)
        self.assertNotIn('set -u', r.stdout)  # и не захватывает код


class Ancestor(Repo):
    def test_diverged_history_is_refused(self):
        other = os.path.join(self.tmp, 'other')
        git(self.tmp, 'clone', '-q', self.origin, other)
        git(other, 'config', 'commit.gpgsign', 'false')
        with open(os.path.join(other, 'o.txt'), 'w') as f:
            f.write('o\n')
        git(other, 'add', '-A')
        git(other, 'commit', '-q', '-m', 'чужой коммит')
        git(other, 'push', '-q', 'origin', 'main')
        self.write('mine.txt')
        self.commit('мой коммит')
        r = self.prepush()  # fetch подтягивает чужой коммит
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('не предок HEAD', r.stdout)
        self.assertIn('НЕЛЬЗЯ ПУШИТЬ', r.stdout)

    def test_no_fetch_does_not_see_the_remote_news(self):
        other = os.path.join(self.tmp, 'other')
        git(self.tmp, 'clone', '-q', self.origin, other)
        git(other, 'config', 'commit.gpgsign', 'false')
        with open(os.path.join(other, 'o.txt'), 'w') as f:
            f.write('o\n')
        git(other, 'add', '-A')
        git(other, 'commit', '-q', '-m', 'чужой')
        git(other, 'push', '-q', 'origin', 'main')
        self.write('mine.txt')
        self.commit('мой')
        r = self.prepush('--no-fetch')
        self.assertEqual(r.returncode, 0)
        self.assertIn('пропущен (--no-fetch)', r.stdout)


class Fetch(Repo):
    def test_fetch_failure_is_a_refusal(self):
        git(self.work, 'remote', 'set-url', 'origin', os.path.join(self.tmp, 'нет-такого.git'))
        self.write('a.txt')
        self.commit('c')
        r = self.prepush()
        self.assertEqual(r.returncode, 1)
        self.assertIn('git fetch не удался', r.stdout)

    def test_missing_base_ref(self):
        r = self.prepush('--no-fetch', env={'PREPUSH_BASE': 'origin/нет-ветки'})
        self.assertEqual(r.returncode, 1)
        self.assertIn('нет ссылки', r.stdout.split('НЕЛЬЗЯ ПУШИТЬ')[1], 'причина названа в итоге')
        self.assertNotIn('[2]', r.stdout, 'остальные проверки без базы не идут')


class ForbiddenFiles(Repo):
    BAD = [
        '.agents/notes.md', '.codex/cfg.toml', 'AGENTS.md', 'docs/ideas-validator-from-habr.md',
        'app/a.png', 'app/integration_test/goldens/01.png', 'backend/.env', 'app/.env.local',
        'app/integration_test/demo_client.env', 'run.log', 'data/book.xlsx', 'data/old.xls', 'raw/a.zip',
        'x/k.pem', 'a.txt.orig', 'a.bak', 'db.dump', 'ClientData/work/a.txt',
    ]
    GOOD = ['backend/.env.example', 'app/integration_test/demo_client.env.example', 'docs/AGENTS.md.txt',
            'app/lib/png_helper.dart', 'docs/design/log.md', 'app/lib/agents.dart']

    def test_each_forbidden_path_blocks(self):
        for path in self.BAD:
            with self.subTest(path=path):
                git(self.work, 'reset', '-q', '--hard', 'origin/main')
                git(self.work, 'clean', '-fdxq')
                self.write(path)
                self.commit('добавил ' + path)
                r = self.prepush('--no-fetch', env={'PREPUSH_SECRETSCAN': '/nonexistent'})
                self.assertEqual(r.returncode, 1, path)
                self.assertIn('запрещён: ' + path, r.stdout)

    def test_allowed_paths_pass(self):
        for path in self.GOOD:
            with self.subTest(path=path):
                git(self.work, 'reset', '-q', '--hard', 'origin/main')
                git(self.work, 'clean', '-fdxq')
                self.write(path)
                self.commit('добавил ' + path)
                r = self.prepush('--no-fetch')
                self.assertNotIn('запрещён:', r.stdout, path)
                self.assertEqual(r.returncode, 0, r.stdout)

    def test_deleting_a_forbidden_file_is_fine(self):
        self.write('old.log')
        self.commit('log')
        git(self.work, 'push', '-q', 'origin', 'main')
        os.remove(os.path.join(self.work, 'old.log'))
        self.commit('убрал журнал')
        r = self.prepush('--no-fetch')
        self.assertEqual(r.returncode, 0, r.stdout)

    def test_modified_and_renamed_forbidden_files_block(self):
        # запрещённый файл, который уже был в базе, правят или переименовывают в запрещённое имя: статус M и R, а не A
        self.write('old.log', 'one\n')
        self.write('plain.txt', 'p\n')
        self.commit('база')
        git(self.work, 'push', '-q', 'origin', 'main')
        self.write('old.log', 'two\n')
        self.commit('правка журнала')
        r = self.prepush('--no-fetch', env={'PREPUSH_SECRETSCAN': '/nonexistent'})
        self.assertIn('запрещён: old.log', r.stdout)
        git(self.work, 'reset', '-q', '--hard', 'origin/main')
        git(self.work, 'mv', 'plain.txt', 'renamed.log')
        self.commit('переименовал в журнал')
        r = self.prepush('--no-fetch', env={'PREPUSH_SECRETSCAN': '/nonexistent'})
        self.assertIn('запрещён: renamed.log', r.stdout)

    def test_missing_config_is_exit_2(self):
        r = self.prepush('--no-fetch', env={'PREPUSH_CONF': os.path.join(self.tmp, 'нет.conf')})
        self.assertEqual(r.returncode, 2, r.stdout + r.stderr)
        self.assertIn('нет файла настроек', r.stdout)
        self.assertNotIn('МОЖНО ПУШИТЬ', r.stdout)

    def test_stat_is_printed(self):
        self.write('app/lib/b.dart')
        self.commit('b')
        r = self.prepush('--no-fetch')
        self.assertIn('app/lib/b.dart', r.stdout)
        self.assertIn('1 file changed', r.stdout)

    def test_allow_line_in_config_overrides(self):
        conf = os.path.join(self.tmp, 'p.conf')
        with open(conf, 'w') as f:
            f.write('deny \\.png$\nallow ^goldens/ok\\.png$\n')
        self.write('goldens/ok.png')
        self.write('goldens/bad.png')
        self.commit('png')
        r = self.prepush('--no-fetch', env={'PREPUSH_CONF': conf})
        self.assertEqual(r.returncode, 1)
        self.assertIn('запрещён: goldens/bad.png', r.stdout)
        self.assertNotIn('запрещён: goldens/ok.png', r.stdout)

    def test_config_is_the_single_source_of_truth(self):
        conf = os.path.join(self.tmp, 'p.conf')
        with open(conf, 'w') as f:
            f.write('# только свой список\ndeny ^secret/\n')
        self.write('app/a.png')  # PNG в штатном списке, но не в этом
        self.write('secret/x')
        self.commit('c')
        r = self.prepush('--no-fetch', env={'PREPUSH_CONF': conf})
        self.assertIn('запрещён: secret/x', r.stdout)
        self.assertNotIn('запрещён: app/a.png', r.stdout)

    def test_real_config_lists_the_required_entries(self):
        with open(CONF, encoding='utf-8') as f:
            text = f.read()
        for needle in ['^\\.agents/', '^\\.codex/', '^AGENTS\\.md$', 'ideas-validator-from-habr', '\\.png$',
                       '\\.env', '\\.log$', 'xlsx', 'zip']:
            self.assertIn(needle, text, needle)


class Attribution(Repo):
    def test_each_attribution_line_blocks(self):
        for line in ['Co-Authored-By: Имя <n@example.invalid>', 'Claude-Session: abc', 'Generated with Claude Code',
                     'co-authored-by: lower <l@example.invalid>']:
            with self.subTest(line=line):
                git(self.work, 'reset', '-q', '--hard', 'origin/main')
                self.write('f.txt', line)
                git(self.work, 'add', '-A')
                git(self.work, 'commit', '-q', '-m', 'тема\n\nописание\n\n' + line)
                r = self.prepush('--no-fetch')
                self.assertEqual(r.returncode, 1, line)
                self.assertIn('строки атрибуции', r.stdout)

    def test_attribution_in_an_older_commit_of_the_range_blocks(self):
        self.write('a.txt')
        git(self.work, 'add', '-A')
        git(self.work, 'commit', '-q', '-m', 'старый\n\nCo-Authored-By: X <x@example.invalid>')
        old = git(self.work, 'rev-parse', '--short', 'HEAD').strip()
        self.write('b.txt')
        self.commit('чистый последний')
        r = self.prepush('--no-fetch')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn(old, r.stdout.split('строки атрибуции в сообщениях коммитов:')[-1])

    def test_only_the_offending_commit_is_named(self):
        self.write('a.txt')
        self.commit('чистый')
        self.write('b.txt')
        git(self.work, 'add', '-A')
        git(self.work, 'commit', '-q', '-m', 'грязный\n\nCo-Authored-By: X <x@example.invalid>')
        bad = git(self.work, 'rev-parse', '--short', 'HEAD').strip()
        good = git(self.work, 'rev-parse', '--short', 'HEAD~1').strip()
        r = self.prepush('--no-fetch')
        self.assertIn(bad, r.stdout.split('строки атрибуции в сообщениях коммитов:')[-1])
        self.assertNotIn(good, r.stdout.split('строки атрибуции в сообщениях коммитов:')[-1])


class Secretscan(Repo):
    def setUp(self):
        super().setUp()
        # выдуманный backend/.env в рабочем дереве (в git не попадает: игнорируется)
        self.write('.gitignore', 'backend/.env\n')
        self.commit('ignore')
        git(self.work, 'push', '-q', 'origin', 'main')
        self.write('backend/.env', 'AUTH_HASH_PEPPER=invented-pepper-value-123456\n')

    def test_secret_value_in_added_line_blocks(self):
        self.write('docs/note.md', 'случайно вставил invented-pepper-value-123456 в текст\n')
        self.commit('заметка')
        r = self.prepush('--no-fetch')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('secretscan: код 1', r.stdout)
        self.assertNotIn('invented-pepper-value-123456', r.stdout + r.stderr, 'значение не печатается')

    def test_clean_diff_with_env_present_passes(self):
        self.write('docs/note.md', 'ничего секретного\n')
        self.commit('заметка')
        r = self.prepush('--no-fetch')
        self.assertEqual(r.returncode, 0, r.stdout)

    def test_missing_scanner_is_a_refusal(self):
        self.write('docs/note.md')
        self.commit('c')
        r = self.prepush('--no-fetch', env={'PREPUSH_SECRETSCAN': '/nonexistent/scan.py'})
        self.assertEqual(r.returncode, 1)
        self.assertIn('нет secretscan', r.stdout)


class GoTests(Repo):
    """Шаг 7: весь набор go test перед пушем (хук коммита мог не дойти до конца, см. заголовок scripts/prepush)."""

    def backend_commit(self, name='a.go'):
        self.write('backend/internal/x/' + name, 'package x\n')
        self.commit('backend ' + name)

    def stamp(self):
        return os.path.join(self.work, '.git', 'prepush-gotest-ok')

    def test_red_tests_refuse_the_push(self):
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': 'echo "--- FAIL: Test$(echo Guard)"; echo FAIL; exit 1'})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('НЕЛЬЗЯ ПУШИТЬ', r.stdout)
        self.assertIn('--- FAIL: TestGuard', r.stdout)
        self.assertIn('go test: код 1', r.stdout)
        self.assertFalse(os.path.exists(self.stamp()), 'красный прогон не запоминается')

    def test_green_tests_allow_and_are_remembered_for_this_head(self):
        self.backend_commit()
        r = self.prepush('--no-fetch')
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('МОЖНО ПУШИТЬ', r.stdout)
        self.assertTrue(os.path.exists(self.stamp()))
        self.assertEqual([f for f in os.listdir(self.tmp) if f.startswith('prepush-gotest')], [], 'журнал успешного прогона убран')
        # второй вызов (push_all для второго адреса) тесты не повторяет: «false» не должен сработать
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': 'false'})
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('уже прошли на этом HEAD', r.stdout)

    def test_a_new_commit_invalidates_the_memory(self):
        self.backend_commit()
        self.assertEqual(self.prepush('--no-fetch').returncode, 0)
        self.backend_commit('b.go')
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': 'false'})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertNotIn('уже прошли', r.stdout)

    def test_uncommitted_backend_changes_invalidate_the_memory(self):
        self.backend_commit()
        self.assertEqual(self.prepush('--no-fetch').returncode, 0)
        self.write('backend/internal/x/dirty.go', 'package x\n')  # не закоммичен
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': 'false'})
        self.assertEqual(r.returncode, 1, r.stdout)

    def test_a_green_run_on_a_dirty_tree_is_not_remembered(self):
        self.backend_commit()
        self.write('backend/internal/x/dirty.go', 'package x\n')
        self.assertEqual(self.prepush('--no-fetch').returncode, 0)
        self.assertFalse(os.path.exists(self.stamp()))

    def test_backend_untouched_skips_the_step(self):
        self.write('app/lib/a.dart')
        self.commit('только app')
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': 'false'})
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('backend/ в диапазоне не менялся', r.stdout)

    def test_a_hung_step_is_killed_by_the_limit(self):
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': 'sleep 30', 'PREPUSH_GOTEST_LIMIT': '1'})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('не уложился в 1 с', r.stdout)

    def test_the_step_runs_in_backend_and_with_the_default_command_name(self):
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': 'test "$(basename "$PWD")" = backend'})
        self.assertEqual(r.returncode, 0, r.stdout)

    def test_the_failure_does_not_hide_other_reasons(self):
        self.backend_commit()
        self.write('.env')
        self.commit('добавил .env')
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': 'exit 1'})
        self.assertEqual(r.returncode, 1)
        self.assertIn('go test: код 1', r.stdout)
        self.assertIn('запрещённые файлы', r.stdout)

    def test_the_default_command_is_the_full_suite_as_in_ci(self):
        # без подмены: команда по умолчанию печатается, это весь набор и она слово в слово как в CI (параллельные пакеты, без -p 1)
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': ''})
        self.assertIn('запуск: go test ./... -count=1 -timeout 20m (лимит 1800 с', r.stdout)
        self.assertNotIn(' -p ', r.stdout.split('запуск: ', 1)[1].split('(лимит', 1)[0])

    def test_the_default_command_equals_the_go_test_line_of_ci(self):
        with open(os.path.join(os.path.dirname(HERE), '.github', 'workflows', 'ci.yml'), encoding='utf-8') as f:
            lines = [l.strip() for l in f if l.strip().startswith('run: go test ./...')]
        self.assertEqual(lines, ['run: go test ./... -count=1 -timeout 20m'])
        with open(SCRIPT, encoding='utf-8') as f:
            self.assertIn('${PREPUSH_GOTEST:-go test ./... -count=1 -timeout 20m}', f.read())

    def test_go_directories_are_added_to_the_path(self):
        self.backend_commit()
        bindir = os.path.join(self.tmp, 'gobin')
        os.makedirs(bindir)
        tool = os.path.join(bindir, 'fakego-xyz')
        with open(tool, 'w') as f:
            f.write('#!/bin/sh\nexit 0\n')
        os.chmod(tool, 0o755)
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': 'fakego-xyz', 'PREPUSH_GO_DIRS': bindir})
        self.assertEqual(r.returncode, 0, r.stdout)
        os.remove(self.stamp())  # иначе второй вызов пропустит шаг
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': 'fakego-xyz', 'PREPUSH_GO_DIRS': '/nonexistent-dir'})
        self.assertEqual(r.returncode, 1, r.stdout)  # без каталога команда не найдена: 127, а не молчаливый успех

    def test_missing_go_is_a_refusal_not_a_skip(self):
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': '', 'PREPUSH_GO': 'no-such-go-binary'})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('нет go в PATH', r.stdout)

    def test_a_range_that_deletes_backend_is_refused_not_skipped(self):
        self.backend_commit()
        git(self.work, 'push', '-q', 'origin', 'main')
        git(self.work, 'rm', '-q', '-r', 'backend')
        git(self.work, 'commit', '-q', '-m', 'убрал backend')
        r = self.prepush('--no-fetch')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('go test: нет каталога', r.stdout)


class Lint(Repo):
    """Шаг 8: golangci-lint перед пушем (хук коммита линтер не запускает)."""

    def backend_commit(self, name='a.go'):
        self.write('backend/internal/x/' + name, 'package x\n')
        self.commit('backend ' + name)

    def test_a_finding_refuses_the_push(self):
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_LINT': 'echo "x.go:3:1: Error return value is not checked (errcheck)"; exit 1'})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('НЕЛЬЗЯ ПУШИТЬ', r.stdout)
        self.assertIn('Error return value is not checked (errcheck)', r.stdout)
        self.assertIn('golangci-lint: код 1', r.stdout)

    def test_a_clean_run_allows_and_leaves_no_log(self):
        self.backend_commit()
        r = self.prepush('--no-fetch')
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('МОЖНО ПУШИТЬ', r.stdout)
        self.assertEqual([f for f in os.listdir(self.tmp) if f.startswith('prepush-lint')], [])

    def test_a_failed_run_keeps_its_log_and_names_it(self):
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_LINT': 'exit 3'})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('golangci-lint: код 3', r.stdout)
        self.assertIn('prepush-lint.', r.stdout)
        self.assertIn('(пустой вывод)', r.stdout)

    def test_only_the_first_lines_of_a_long_report_are_printed(self):
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_LINT': 'for i in $(seq 1 40); do echo "finding $i"; done; exit 1'})
        self.assertIn('finding 15', r.stdout)
        self.assertNotIn('finding 16', r.stdout)

    def test_backend_untouched_skips_the_step(self):
        self.write('app/lib/a.dart')
        self.commit('только app')
        r = self.prepush('--no-fetch', env={'PREPUSH_LINT': 'exit 1'})
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('golangci-lint run ./... (backend/)', r.stdout)
        self.assertEqual(r.stdout.count('backend/ в диапазоне не менялся'), 2)  # шаги 7 и 8

    def test_the_step_runs_in_backend(self):
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_LINT': 'test "$(basename "$PWD")" = backend'})
        self.assertEqual(r.returncode, 0, r.stdout)

    def test_a_hung_step_is_killed_by_the_limit(self):
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_LINT': 'sleep 30', 'PREPUSH_LINT_LIMIT': '1'})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('golangci-lint не уложился в 1 с', r.stdout)
        self.assertEqual([f for f in os.listdir(self.tmp) if f.startswith('prepush-lint')], [])

    def test_the_default_command_is_the_whole_module(self):
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_LINT': '', 'PREPUSH_LINT_BIN': 'sh'})
        self.assertIn('запуск: golangci-lint run ./... (лимит 600 с)', r.stdout)

    def test_missing_linter_is_a_refusal_not_a_skip(self):
        self.backend_commit()
        r = self.prepush('--no-fetch', env={'PREPUSH_LINT': '', 'PREPUSH_LINT_BIN': 'no-such-linter-binary'})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('нет линтера в PATH', r.stdout)

    def test_linter_directories_are_added_to_the_path(self):
        self.backend_commit()
        bindir = os.path.join(self.tmp, 'lintbin')
        os.makedirs(bindir)
        tool = os.path.join(bindir, 'fakelint-xyz')
        with open(tool, 'w') as f:
            f.write('#!/bin/sh\nexit 0\n')
        os.chmod(tool, 0o755)
        r = self.prepush('--no-fetch', env={'PREPUSH_LINT': 'fakelint-xyz', 'PREPUSH_LINT_DIRS': bindir})
        self.assertEqual(r.returncode, 0, r.stdout)
        r = self.prepush('--no-fetch', env={'PREPUSH_LINT': 'fakelint-xyz', 'PREPUSH_LINT_DIRS': '/nonexistent-dir'})
        self.assertEqual(r.returncode, 1, r.stdout)  # без каталога команда не найдена: 127

    def test_a_remembered_green_go_test_does_not_skip_the_linter(self):
        self.backend_commit()
        self.assertEqual(self.prepush('--no-fetch').returncode, 0)
        r = self.prepush('--no-fetch', env={'PREPUSH_GOTEST': 'false', 'PREPUSH_LINT': 'exit 1'})
        self.assertIn('уже прошли на этом HEAD', r.stdout)
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('golangci-lint: код 1', r.stdout)

    def test_the_failure_does_not_hide_other_reasons(self):
        self.backend_commit()
        self.write('.env')
        self.commit('добавил .env')
        r = self.prepush('--no-fetch', env={'PREPUSH_LINT': 'exit 1', 'PREPUSH_GOTEST': 'exit 1'})
        self.assertIn('golangci-lint: код 1', r.stdout)
        self.assertIn('go test: код 1', r.stdout)
        self.assertIn('запрещённые файлы', r.stdout)

    def test_a_range_that_deletes_backend_is_refused_not_skipped(self):
        self.backend_commit()
        git(self.work, 'push', '-q', 'origin', 'main')
        git(self.work, 'rm', '-q', '-r', 'backend')
        git(self.work, 'commit', '-q', '-m', 'убрал backend')
        r = self.prepush('--no-fetch')
        self.assertIn('golangci-lint: нет каталога', r.stdout)


class Reasons(Repo):
    def test_all_reasons_are_listed_together(self):
        self.write('app/a.png')
        git(self.work, 'add', '-A')
        git(self.work, 'commit', '-q', '-m', 'x\n\nGenerated with Tool')
        r = self.prepush('--no-fetch')
        tail = r.stdout.split('НЕЛЬЗЯ ПУШИТЬ')[1]
        self.assertIn('запрещённые файлы', tail)
        self.assertIn('строки атрибуции', tail)


if __name__ == '__main__':
    unittest.main()
