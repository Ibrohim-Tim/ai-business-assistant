#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Тесты scripts/history_check.py на временных репозиториях. Значения «секретов» и записи «стоп-листов» выдуманные.

Запуск: python3 -m unittest discover -s scripts -p 'test_*.py'
"""
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, 'history_check.py')
CONF = os.path.join(HERE, 'prepush.conf')
EXC_REAL = os.path.join(HERE, 'history_exceptions.conf')
sys.path.insert(0, HERE)
import history_check as H  # noqa: E402

GIT_ENV = {
    'GIT_AUTHOR_NAME': 't', 'GIT_AUTHOR_EMAIL': 't@example.invalid',
    'GIT_COMMITTER_NAME': 't', 'GIT_COMMITTER_EMAIL': 't@example.invalid',
}
FAKE_SECRET = 'zq-fake-secret-value-8841'
FAKE_STOP = 'qwertyuiopasdf'  # выдуманная запись стоп-листа


def run(cmd, cwd, env=None):
    e = dict(os.environ)
    e.update(GIT_ENV)
    e.update(env or {})
    return subprocess.run(cmd, cwd=cwd, env=e, capture_output=True, text=True)


def git(cwd, *args):
    r = run(['git'] + list(args), cwd)
    assert r.returncode == 0, (args, r.stderr)
    return r.stdout


class Hist(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='histcheck-test-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.work = os.path.join(self.tmp, 'work')
        git(self.tmp, 'init', '-q', '-b', 'main', self.work)
        git(self.work, 'config', 'commit.gpgsign', 'false')
        self.env = os.path.join(self.tmp, 'fake.env')
        self.put(self.env, 'API_SECRET_KEY=%s\nNAME=plain\n' % FAKE_SECRET)
        self.stop = os.path.join(self.tmp, 'stop_exact.txt')
        self.put(self.stop, '%s\nshort\nмногословная запись теста\n' % FAKE_STOP)
        self.info = os.path.join(self.tmp, 'stop_info.txt')
        self.put(self.info, 'informational-entry-xyz\n')
        self.exc = os.path.join(self.tmp, 'exceptions.conf')
        self.put(self.exc, '# пусто\n')
        self.first = self.commit({'README.md': 'x\n'}, 'first')

    def put(self, path, text):
        with open(path, 'w', encoding='utf-8') as f:
            f.write(text)

    def commit(self, files, msg, delete=()):
        for path, text in files.items():
            full = os.path.join(self.work, path)
            os.makedirs(os.path.dirname(full), exist_ok=True)
            self.put(full, text)
        for path in delete:
            os.remove(os.path.join(self.work, path))
        git(self.work, 'add', '-A')
        git(self.work, 'commit', '-q', '--allow-empty', '-m', msg)
        return git(self.work, 'rev-parse', 'HEAD').strip()

    def check(self, *extra, refs=('main',), stop=True, info=False, exc=True, env=True):
        cmd = [sys.executable, SCRIPT, '--repo', self.work, '--conf', CONF]
        for r in refs:
            cmd += ['--ref', r]
        if env:
            cmd += ['--env', self.env]
        if stop:
            cmd += ['--stoplist', self.stop]
        if info:
            cmd += ['--stoplist-info', self.info]
        if exc:
            cmd += ['--exceptions', self.exc]
        return run(cmd + list(extra), self.work)

    def write_exc(self, *lines):
        self.put(self.exc, '\n'.join(lines) + '\n')


class Clean(Hist):
    def test_clean_history_passes(self):
        self.commit({'a.txt': 'hello\n'}, 'второй')
        r = self.check()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertIn('находок нет', r.stdout)
        self.assertIn('коммитов 2', r.stdout)


class Files(Hist):
    def test_forbidden_file_in_old_commit_blocks(self):
        bad = self.commit({'img/a.png': 'png\n'}, 'картинка')
        self.commit({'b.txt': 'x\n'}, 'после')
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('запрещён: %s img/a.png' % bad[:7], r.stdout)

    def test_file_deleted_later_still_blocks(self):
        self.commit({'.env': 'k=v\n'}, 'добавил')
        self.commit({}, 'убрал', delete=['.env'])
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('запрещённые файлы', r.stdout)

    def test_non_ascii_path_is_matched_unquoted(self):
        bad = self.commit({'картинки/карта.png': 'png\n'}, 'кириллица')
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('запрещён: %s картинки/карта.png' % bad[:7], r.stdout)

    def test_allow_rule_lets_env_example_through(self):
        self.commit({'backend/.env.example': 'K=placeholder\n'}, 'пример')
        self.assertEqual(self.check().returncode, 0)

    def test_exception_for_the_exact_commit_and_path_passes(self):
        bad = self.commit({'img/a.png': 'png\n'}, 'картинка')
        self.write_exc('file %s img/a.png' % bad)
        r = self.check()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('по исключениям: 1, блокирующих: 0', r.stdout)

    def test_exception_does_not_cover_a_new_commit_with_the_same_path(self):
        old = self.commit({'img/a.png': 'png\n'}, 'старая картинка')
        self.write_exc('file %s img/a.png' % old)
        self.assertEqual(self.check().returncode, 0)
        new = self.commit({'img/a.png': 'png2\n'}, 'новая картинка')
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('запрещён: %s img/a.png' % new[:7], r.stdout)
        self.assertNotIn('запрещён: %s' % old[:7], r.stdout)

    def test_exception_for_another_path_does_not_cover(self):
        bad = self.commit({'img/a.png': 'png\n', 'img/b.png': 'png\n'}, 'две картинки')
        self.write_exc('file %s img/a.png' % bad)
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('img/b.png', r.stdout)
        self.assertNotIn('img/a.png', r.stdout.split('запрещён:')[1] if 'запрещён:' in r.stdout else '')

    def test_exception_never_covers_other_kinds(self):
        bad = self.commit({'img/a.png': 'png\n'}, 'картинка', )
        self.write_exc('file %s img/a.png' % bad)
        self.commit({'c.txt': FAKE_SECRET + '\n'}, 'секрет')
        self.assertEqual(self.check().returncode, 1, 'исключение по файлу не гасит находку по секрету')

    def test_file_added_only_by_a_merge_commit_is_seen(self):
        git(self.work, 'checkout', '-q', '-b', 'side')
        self.commit({'s.txt': 's\n'}, 'на ветке')
        git(self.work, 'checkout', '-q', 'main')
        self.commit({'m.txt': 'm\n'}, 'на main')
        git(self.work, 'merge', '--no-commit', '--no-ff', 'side')
        self.put(os.path.join(self.work, 'merged.png'), 'png\n')
        git(self.work, 'add', '-A')
        git(self.work, 'commit', '-q', '-m', 'merge')
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('merged.png', r.stdout)

    def test_secret_added_only_by_a_merge_commit_is_seen(self):
        git(self.work, 'checkout', '-q', '-b', 'side')
        self.commit({'s.txt': 's\n'}, 'на ветке')
        git(self.work, 'checkout', '-q', 'main')
        self.commit({'m.txt': 'm\n'}, 'на main')
        git(self.work, 'merge', '--no-commit', '--no-ff', 'side')
        self.put(os.path.join(self.work, 'merged.txt'), 'token=%s\n' % FAKE_SECRET)
        git(self.work, 'add', '-A')
        git(self.work, 'commit', '-q', '-m', 'merge')
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('.env:API_SECRET_KEY', r.stdout)

    def test_commit_reachable_only_from_a_tag_needs_the_tags_flag(self):
        git(self.work, 'checkout', '-q', '-b', 'side')
        self.commit({'t.png': 'png\n'}, 'на ветке')
        git(self.work, 'tag', 'v1')
        git(self.work, 'checkout', '-q', 'main')
        git(self.work, 'branch', '-D', 'side')
        self.assertEqual(self.check().returncode, 0, 'без тегов этого коммита нет в проверяемой истории')
        r = self.check('--tags')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('t.png', r.stdout)


class Attribution(Hist):
    def test_attribution_in_old_message_blocks(self):
        bad = self.commit({'a.txt': 'x\n'}, 'сделал\n\nCo-Authored-By: Someone <a@example.invalid>')
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('атрибуция: %s' % bad[:7], r.stdout)

    def test_each_marker_blocks(self):
        for marker in ('Claude-Session: 1', 'Generated with tool', 'co-authored-by: x'):
            with self.subTest(marker=marker):
                self.commit({}, 'msg\n\n' + marker)
                self.assertEqual(self.check().returncode, 1)
                git(self.work, 'reset', '-q', '--hard', 'HEAD~1')

    def test_exception_by_hash_passes_but_not_for_a_new_commit(self):
        old = self.commit({}, 'старый\n\nCo-Authored-By: x')
        self.write_exc('attr %s' % old)
        self.assertEqual(self.check().returncode, 0)
        new = self.commit({}, 'новый\n\nCo-Authored-By: x')
        r = self.check()
        self.assertEqual(r.returncode, 1)
        self.assertIn('атрибуция: %s' % new[:7], r.stdout)


class Secrets(Hist):
    def test_secret_added_and_removed_is_still_found(self):
        bad = self.commit({'a.txt': 'token=%s\n' % FAKE_SECRET}, 'случайно')
        self.commit({'a.txt': 'token=\n'}, 'убрал')
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('.env:API_SECRET_KEY в коммите %s' % bad[:7], r.stdout)

    def test_value_is_never_printed(self):
        self.commit({'a.txt': FAKE_SECRET + '\n'}, 'секрет')
        r = self.check()
        self.assertNotIn(FAKE_SECRET, r.stdout + r.stderr)

    def test_missing_env_is_a_refusal(self):
        r = self.check(env=False)
        self.assertEqual(r.returncode, 2, r.stdout)
        self.assertIn('нет значений .env', r.stderr)

    def test_env_without_secret_keys_is_a_refusal(self):
        self.put(self.env, 'NAME=plain\n')
        self.assertEqual(self.check().returncode, 2)


class Stoplist(Hist):
    def test_entry_in_added_line_blocks_and_value_is_not_printed(self):
        self.commit({'a.txt': 'hello %s world\n' % FAKE_STOP}, 'c')
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('запись #0 найдена в коммитах', r.stdout)
        self.assertNotIn(FAKE_STOP, r.stdout + r.stderr)

    def test_entry_in_commit_message_blocks(self):
        self.commit({}, 'про %s' % FAKE_STOP.upper())
        self.assertEqual(self.check().returncode, 1)

    def test_entry_in_a_path_blocks(self):
        self.commit({'dir/%s.txt' % FAKE_STOP: 'x\n'}, 'c')
        self.assertEqual(self.check().returncode, 1)

    def test_entry_written_in_mixed_case_is_found_in_any_case(self):
        self.put(self.stop, 'MixedCaseEntryXyz\n')
        self.commit({'a.txt': 'тут mixedcaseentryxyz лежит\n'}, 'c')
        self.assertEqual(self.check().returncode, 1)

    def test_multiword_entry_blocks(self):
        self.commit({'a.txt': 'тут Многословная ЗАПИСЬ теста есть\n'}, 'c')
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('запись #2', r.stdout)

    def test_short_entry_matches_only_a_whole_word(self):
        self.commit({'a.txt': 'shortage and shortest\n'}, 'c')
        self.assertEqual(self.check().returncode, 0, 'подстрока внутри обычного слова не считается')
        self.commit({'b.txt': 'a SHORT word\n'}, 'c2')
        r = self.check()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('запись #1', r.stdout)

    def test_long_entry_matches_as_a_substring(self):
        self.commit({'a.txt': 'x%sy\n' % FAKE_STOP}, 'c')
        self.assertEqual(self.check().returncode, 1)

    def test_info_list_counts_but_does_not_block(self):
        self.commit({'a.txt': 'informational-entry-xyz\n'}, 'c')
        r = self.check(info=True)
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('информационный] записей 1, найдено 1', r.stdout)

    def test_no_blocking_list_is_a_refusal(self):
        r = self.check(stop=False)
        self.assertEqual(r.returncode, 2, r.stdout)
        self.assertIn('не задан ни один блокирующий стоп-лист', r.stderr)

    def test_empty_list_is_a_refusal(self):
        self.put(self.stop, '\n\n')
        r = self.check()
        self.assertEqual(r.returncode, 2)
        self.assertIn('стоп-лист пуст', r.stderr)

    def test_missing_list_file_is_a_refusal(self):
        os.remove(self.stop)
        self.assertEqual(self.check().returncode, 2)

    def test_self_control_finds_its_own_probe(self):
        entries = ['abc', 'долгая запись для пробы']
        H.self_control(entries, 'x')
        self.assertEqual(H.entry_hits(entries, 'до abc после'), [0])
        self.assertEqual(H.entry_hits(['abc'], 'abcd'), [], 'короткая запись только целым словом')
        self.assertEqual(H.entry_hits(['abcdef'], 'xabcdefx'), [0], 'длинная запись подстрокой')


class Guards(Hist):
    def test_broken_matcher_is_detected_by_the_probe(self):
        original = H.entry_hits
        H.entry_hits = lambda entries, text: []
        self.addCleanup(setattr, H, 'entry_hits', original)
        with self.assertRaises(H.Usage):
            H.self_control(['abc'], 'x')

    def test_value_in_the_report_suppresses_the_output(self):
        original = H.check
        H.check = lambda *a, **k: (['x'], [FAKE_SECRET]) if a[-1](FAKE_SECRET) is None else None
        self.addCleanup(setattr, H, 'check', original)
        import contextlib
        import io
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            rc = H.main(['--repo', self.work, '--ref', 'main'])
        self.assertEqual(rc, 2)
        self.assertNotIn(FAKE_SECRET, out.getvalue())
        self.assertIn('внутренняя ошибка', err.getvalue())

    def test_conf_without_deny_rules_is_a_usage_error(self):
        empty = os.path.join(self.tmp, 'empty.conf')
        self.put(empty, '# нет правил\n')
        r = run([sys.executable, SCRIPT, '--repo', self.work, '--ref', 'main', '--conf', empty, '--env', self.env,
                 '--stoplist', self.stop, '--exceptions', self.exc], self.work)
        self.assertEqual(r.returncode, 2)
        self.assertIn('нет правил deny', r.stderr)


class Config(Hist):
    def test_bad_exception_line_is_a_usage_error(self):
        for line in ('file zzz path', 'attr', 'what %s' % ('a' * 40), 'file %s' % ('a' * 40)):
            with self.subTest(line=line):
                self.write_exc(line)
                r = self.check()
                self.assertEqual(r.returncode, 2, r.stdout)
                self.assertIn('строка исключений не разобрана', r.stderr)

    def test_missing_exceptions_file_is_a_usage_error(self):
        os.remove(self.exc)
        self.assertEqual(self.check().returncode, 2)

    def test_no_refs_is_a_usage_error(self):
        self.assertEqual(self.check(refs=()).returncode, 2)

    def test_unknown_ref_is_a_usage_error(self):
        self.assertEqual(self.check(refs=('нет-такой-ветки',)).returncode, 2)


class RealExceptionsFile(unittest.TestCase):
    """Настоящий список исключений: формат, уникальность, привязка к полным хэшам."""

    def test_parses_and_has_only_full_hashes(self):
        files, attrs = H.load_exceptions(EXC_REAL)
        self.assertGreater(len(files), 0)
        self.assertGreater(len(attrs), 0)
        for h, p in files:
            self.assertRegex(h, r'^[0-9a-f]{40}$')
            self.assertFalse(p.startswith('/'))

    def test_every_listed_path_is_forbidden_by_the_rules(self):
        deny, allow = H.load_conf(CONF)
        files, _ = H.load_exceptions(EXC_REAL)
        for _, p in files:
            self.assertTrue(any(r.search(p) for r in deny) and not any(r.search(p) for r in allow), 'лишнее исключение: %s' % p)

    def test_attribution_pattern_matches_prepush(self):
        with open(os.path.join(HERE, 'prepush'), encoding='utf-8') as f:
            m = re.search(r"ATTRIBUTION='([^']+)'", f.read())
        self.assertEqual(m.group(1), H.ATTRIBUTION.pattern)

    def test_exceptions_contain_no_secret_or_stoplist_kinds(self):
        with open(EXC_REAL, encoding='utf-8') as f:
            kinds = {l.split()[0] for l in f if l.strip() and not l.startswith('#')}
        self.assertEqual(kinds, {'file', 'attr'})


if __name__ == '__main__':
    unittest.main()
