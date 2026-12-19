#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Тесты разбиения тестов Flutter по частям CI (scripts/flutter_shards.py, flutter_shards.json) и его подключения в ci.yml.

Запуск: python3 -m unittest discover -s scripts -p 'test_*.py'
Первая часть проверяет логику на временных деревьях, вторая — настоящий репозиторий: каждый тест app/test ровно в одной части, матрица
ci.yml равна конфигурации, итоговое задание ждёт обе Flutter-части.
"""
import contextlib
import io
import json
import os
import re
import shutil
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import flutter_shards as fs  # noqa: E402

ROOT = os.path.dirname(HERE)


def make_tree(files):
    root = tempfile.mkdtemp(prefix='shards-test-')
    for rel in files:
        path = os.path.join(root, 'app', rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w', encoding='utf-8') as f:
            f.write('// test\n')
    return root


def write_config(root, shards):
    path = os.path.join(root, 'shards.json')
    with open(path, 'w', encoding='utf-8') as f:
        json.dump({'shards': shards}, f)
    return path


def run_main(argv, root, config):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = fs.main(argv, root=root, config=config)
    return code, out.getvalue(), err.getvalue()


TREE = [
    'test/app/a_test.dart', 'test/app/sub/b_test.dart', 'test/app/helper.dart', 'test/core/c_test.dart',
    'test/features/x/ui/d_test.dart', 'test/features/y/e_test.dart', 'test/support/f.dart', 'integration_test/g_test.dart',
    'test/top_test.dart',
]


class Discovery(unittest.TestCase):
    def test_only_test_files_under_app_test_are_found(self):
        root = make_tree(TREE)
        self.addCleanup(shutil.rmtree, root, True)
        self.assertEqual(fs.test_files(root), [
            'test/app/a_test.dart', 'test/app/sub/b_test.dart', 'test/core/c_test.dart', 'test/features/x/ui/d_test.dart',
            'test/features/y/e_test.dart', 'test/top_test.dart'])

    def test_a_prefix_is_a_path_not_a_substring(self):
        self.assertTrue(fs.owns('test/app', 'test/app/a_test.dart'))
        self.assertTrue(fs.owns('test/app/', 'test/app/sub/b_test.dart'))
        self.assertTrue(fs.owns('test/top_test.dart', 'test/top_test.dart'))
        self.assertFalse(fs.owns('test/app', 'test/application/a_test.dart'))
        self.assertFalse(fs.owns('test/app', 'test/app_test.dart'))


class Partition(unittest.TestCase):
    def setUp(self):
        self.root = make_tree(TREE)
        self.addCleanup(shutil.rmtree, self.root, True)
        self.files = fs.test_files(self.root)
        self.shards = {'one': ['test/app'], 'two': ['test/features/x'], 'rest': ['*']}

    def test_rest_takes_everything_unnamed(self):
        self.assertEqual(fs.shard_files(self.shards, self.files, 'one'), ['test/app/a_test.dart', 'test/app/sub/b_test.dart'])
        self.assertEqual(fs.shard_files(self.shards, self.files, 'two'), ['test/features/x/ui/d_test.dart'])
        self.assertEqual(fs.shard_files(self.shards, self.files, 'rest'),
                         ['test/core/c_test.dart', 'test/features/y/e_test.dart', 'test/top_test.dart'])

    def test_a_new_directory_is_not_lost(self):
        os.makedirs(os.path.join(self.root, 'app', 'test', 'features', 'new'))
        with open(os.path.join(self.root, 'app', 'test', 'features', 'new', 'z_test.dart'), 'w') as f:
            f.write('//\n')
        files = fs.test_files(self.root)
        self.assertIn('test/features/new/z_test.dart', fs.shard_files(self.shards, files, 'rest'))
        self.assertEqual(fs.check(self.shards, files, self.root), [])

    def test_union_equals_the_set_and_nothing_repeats(self):
        union = []
        for name in self.shards:
            union += fs.shard_files(self.shards, self.files, name)
        self.assertEqual(sorted(union), self.files)
        self.assertEqual(len(union), len(set(union)))

    def test_good_partition_has_no_problems(self):
        self.assertEqual(fs.check(self.shards, self.files, self.root), [])

    def test_a_file_named_by_two_parts_is_reported(self):
        shards = dict(self.shards, two=['test/features/x', 'test/app/sub'])
        problems = fs.check(shards, self.files, self.root)
        self.assertTrue(any('test/app/sub/b_test.dart' in p and 'назван сразу в частях' in p for p in problems), problems)

    def test_a_stale_entry_is_reported(self):
        shards = dict(self.shards, two=['test/features/x', 'test/features/gone'])
        problems = fs.check(shards, self.files, self.root)
        self.assertTrue(any('test/features/gone' in p and 'устаревшая' in p for p in problems), problems)

    def test_an_entry_without_tests_is_reported(self):
        os.makedirs(os.path.join(self.root, 'app', 'test', 'empty'))
        shards = dict(self.shards, two=['test/features/x', 'test/empty'])
        problems = fs.check(shards, self.files, self.root)
        self.assertTrue(any('test/empty' in p and 'нет ни одного теста' in p for p in problems), problems)

    def test_an_empty_part_is_reported(self):
        shards = {'one': ['test/app', 'test/core', 'test/features', 'test/top_test.dart'], 'rest': ['*']}
        problems = fs.check(shards, self.files, self.root)
        self.assertTrue(any('часть rest пуста' in p for p in problems), problems)

    def test_no_tests_at_all_is_reported(self):
        problems = fs.check(self.shards, [], self.root)
        self.assertTrue(any('в app/test нет ни одного теста' in p for p in problems), problems)

    def test_unknown_part_is_an_error(self):
        with self.assertRaises(fs.ShardError):
            fs.shard_files(self.shards, self.files, 'nope')


class ConfigRules(unittest.TestCase):
    def load(self, shards):
        root = tempfile.mkdtemp(prefix='shards-cfg-')
        self.addCleanup(shutil.rmtree, root, True)
        return fs.load_config(write_config(root, shards))

    def rejects(self, shards, text):
        with self.assertRaises(fs.ShardError) as cm:
            self.load(shards)
        self.assertIn(text, str(cm.exception))

    def test_good_config(self):
        self.assertEqual(list(self.load({'a': ['test/x'], 'r': ['*']})), ['a', 'r'])

    def test_rejections(self):
        self.rejects({}, 'нет разбиения')
        self.rejects({'a': ['test/x']}, 'ровно одна часть')
        self.rejects({'a': ['*'], 'b': ['*']}, 'ровно одна часть')
        self.rejects({'a': ['*', 'test/x']}, 'не смешивается')
        self.rejects({'a b': ['test/x'], 'r': ['*']}, 'имя части')
        self.rejects({'a': [], 'r': ['*']}, 'непустым списком')
        self.rejects({'a': ['test/x', ''], 'r': ['*']}, 'непустым списком')

    def test_unreadable_config(self):
        with self.assertRaises(fs.ShardError):
            fs.load_config('/nonexistent/shards.json')


class CommandLine(unittest.TestCase):
    def setUp(self):
        self.root = make_tree(TREE)
        self.addCleanup(shutil.rmtree, self.root, True)
        self.config = write_config(self.root, {'one': ['test/app'], 'rest': ['*']})

    def test_names_and_files(self):
        self.assertEqual(run_main(['names'], self.root, self.config), (0, 'one rest\n', ''))
        code, out, _ = run_main(['files', 'one'], self.root, self.config)
        self.assertEqual((code, out), (0, 'test/app/a_test.dart\ntest/app/sub/b_test.dart\n'))

    def test_unknown_part_and_bad_usage_are_exit_2(self):
        self.assertEqual(run_main(['files', 'nope'], self.root, self.config)[0], 2)
        self.assertEqual(run_main([], self.root, self.config)[0], 2)
        self.assertEqual(run_main(['files'], self.root, self.config)[0], 2)

    def test_check_passes_and_prints_counts(self):
        code, out, _ = run_main(['check'], self.root, self.config)
        self.assertEqual(code, 0)
        self.assertIn('тестов 6', out)
        self.assertIn('one 2', out)

    def test_check_fails_on_a_stale_entry_with_exit_1(self):
        config = write_config(self.root, {'one': ['test/app', 'test/gone'], 'rest': ['*']})
        code, _, err = run_main(['check'], self.root, config)
        self.assertEqual(code, 1)
        self.assertIn('test/gone', err)

    def test_an_empty_part_is_not_printed_as_success(self):
        config = write_config(self.root, {'one': ['test/nothing'], 'rest': ['*']})
        self.assertEqual(run_main(['files', 'one'], self.root, config)[0], 2)


class RealRepository(unittest.TestCase):
    """Настоящий app/test и настоящая конфигурация."""

    def test_check_passes_on_the_real_tree(self):
        shards = fs.load_config()
        problems = fs.check(shards, fs.test_files(ROOT), ROOT)
        self.assertEqual(problems, [])

    def test_every_real_test_file_is_in_exactly_one_part(self):
        shards = fs.load_config()
        files = fs.test_files(ROOT)
        self.assertGreater(len(files), 200)
        got = fs.assign(shards, files)
        self.assertTrue(all(len(v) == 1 for v in got.values()))
        # независимый обход: тот же набор, что даёт find
        walked = []
        for dirpath, _, names in os.walk(os.path.join(ROOT, 'app', 'test')):
            walked += [os.path.relpath(os.path.join(dirpath, n), os.path.join(ROOT, 'app')) for n in names if n.endswith('_test.dart')]
        self.assertEqual(sorted(walked), files)

    def test_parts_are_balanced_enough(self):
        # запас на рост: ни одна часть не должна быть больше половины всех тестов (иначе разбиение перестало делить работу)
        shards = fs.load_config()
        files = fs.test_files(ROOT)
        sizes = [len(fs.shard_files(shards, files, n)) for n in shards]
        self.assertLess(max(sizes), len(files) * 0.6, sizes)
        self.assertGreater(min(sizes), 0)


class CiYml(unittest.TestCase):
    def text(self):
        with open(os.path.join(ROOT, '.github', 'workflows', 'ci.yml'), encoding='utf-8') as f:
            return f.read()

    def job(self, name):
        text = self.text()
        m = re.search(r'^  %s:\n(.*?)(?=^  [a-z][a-z-]*:\n|\Z)' % re.escape(name), text, re.S | re.M)
        self.assertIsNotNone(m, 'нет задания ' + name)
        return m.group(1)

    def test_matrix_equals_the_config(self):
        m = re.search(r'shard: \[([^\]]+)\]', self.job('flutter-test'))
        self.assertIsNotNone(m)
        self.assertEqual([x.strip() for x in m.group(1).split(',')], list(fs.load_config()))

    def test_one_failed_part_does_not_cancel_the_others(self):
        self.assertIn('fail-fast: false', self.job('flutter-test'))

    def test_test_step_takes_its_files_from_the_script_and_skips_pub(self):
        job = self.job('flutter-test')
        self.assertIn('scripts/flutter_shards.py files "${{ matrix.shard }}"', job)
        self.assertRegex(job, r'flutter test --no-pub \$files')
        self.assertNotRegex(job, r'run: flutter test\s*$')

    def test_analyze_job_runs_the_guard_and_analyze(self):
        job = self.job('flutter-analyze')
        self.assertRegex(job, r'(?m)^\s+run: flutter analyze\s*$')
        self.assertIn('python3 scripts/flutter_shards.py check', job)
        self.assertNotIn('flutter test', job)

    def test_result_job_requires_both_flutter_jobs(self):
        job = self.job('result')
        needs = re.search(r'needs: \[([^\]]+)\]', job).group(1)
        ids = [x.strip() for x in needs.split(',')]
        for need in ('flutter-analyze', 'flutter-test', 'go', 'secretscan', 'pytools', 'changes', 'scripts'):
            self.assertIn(need, ids)
        self.assertNotIn('flutter', ids, 'прежнего задания flutter больше нет')
        self.assertRegex(job, r'FLUTTER_ANALYZE: \$\{\{ needs\.flutter-analyze\.result \}\}')
        self.assertRegex(job, r'FLUTTER_TEST: \$\{\{ needs\.flutter-test\.result \}\}')
        loop = re.search(r'for r in ([^;]+); do', job).group(1)
        for var in ('$FLUTTER_ANALYZE', '$FLUTTER_TEST', '$GO', '$SECRETSCAN', '$PYTOOLS', '$CHANGES'):
            self.assertIn('"%s"' % var, loop)

    def test_every_needs_names_an_existing_job(self):
        text = self.text()
        ids = set(re.findall(r'^  ([a-z][a-z-]*):\n', text.split('\njobs:\n', 1)[1], re.M))
        for group in re.findall(r'needs: \[([^\]]+)\]', text):
            for need in group.split(','):
                self.assertIn(need.strip(), ids, need)
        for need in re.findall(r'^    needs: ([a-z-]+)$', text, re.M):
            self.assertIn(need, ids, need)

    def test_workflow_filter_still_starts_the_macos_job_for_scripts(self):
        # шаги охраны лежат в scripts/: правка конфигурации частей запускает и macOS-задание с тестами этого файла
        self.assertRegex('scripts/flutter_shards.json', re.search(r"pattern='([^']+)'", self.text()).group(1))


if __name__ == '__main__':
    unittest.main()
