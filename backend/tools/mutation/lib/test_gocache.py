# -*- coding: utf-8 -*-
"""Постоянный кэш сборки Go для мутаций (gocache.py, gocache.sh, with_gocache.sh): отдельный каталог вне репозитория с правами 700,
размер ограничен подрезкой самых старых файлов, прогон держит замок, общий кэш сборки не затрагивается; цепочки его подключают.

Запуск: python3 -m unittest discover -s backend/tools/mutation/lib -p 'test_*.py'
"""
import fcntl
import os
import re
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
sys.path.insert(0, TOOLS)
import gocache  # noqa: E402

WRAPPER = os.path.join(TOOLS, 'with_gocache.sh')
CLI = os.path.join(TOOLS, 'gocache.py')
KIB = 1024
TINY_LIMIT = '0.00002'  # ГиБ, около 21 КиБ


def clean_env(**extra):
    env = dict(os.environ)
    for name in ('MUTATION_KEEP_GOCACHE', 'GOCACHE', 'MUTATION_GOCACHE_DIR', 'MUTATION_GOCACHE_MAX_GB'):
        env.pop(name, None)
    env.update(extra)
    return env


def fill(directory, count, size=KIB, start=1000):
    """count файлов по size байт; i-й имеет время изменения start + i (меньшее номер — старее)."""
    os.makedirs(os.path.join(directory, 'ab'), exist_ok=True)
    paths = []
    for i in range(count):
        path = os.path.join(directory, 'ab', 'f%03d' % i)
        with open(path, 'wb') as fh:
            fh.write(b'x' * size)
        os.utime(path, (start + i, start + i))
        paths.append(path)
    return paths


def restore_signals():
    """Тест запускают и из фона (nohup, ci_local в фоне): такой процесс получает SIGINT и SIGHUP игнорируемыми, а игнорируемое при старте
    шелл ловушкой не поймает. Проверяется сам wrapper, поэтому дочернему процессу возвращаются обычные действия."""
    for sig in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM):
        signal.signal(sig, signal.SIG_DFL)


class Base(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = self._tmp.name
        self.addCleanup(self._tmp.cleanup)
        self.dir = os.path.join(self.tmp, 'cache')


class Settings(Base):
    def test_default_directory_is_outside_the_repository_under_the_users_cache(self):
        self.assertEqual(gocache.cache_dir({}), os.path.join(os.path.expanduser('~'), '.cache', 'ai-assistant', 'mutation-gocache'))

    def test_directory_can_be_set_and_tilde_is_expanded(self):
        self.assertEqual(gocache.cache_dir({'MUTATION_GOCACHE_DIR': '/var/x/y'}), '/var/x/y')
        self.assertEqual(gocache.cache_dir({'MUTATION_GOCACHE_DIR': '~/z'}), os.path.join(os.path.expanduser('~'), 'z'))

    def test_default_limit_is_five_gib_and_can_be_fractional(self):
        self.assertEqual(gocache.max_bytes({}), 5 * 1024 ** 3)
        self.assertEqual(gocache.max_bytes({'MUTATION_GOCACHE_MAX_GB': ''}), 5 * 1024 ** 3)
        self.assertEqual(gocache.max_bytes({'MUTATION_GOCACHE_MAX_GB': '0.5'}), 512 * 1024 ** 2)
        self.assertEqual(gocache.max_bytes({'MUTATION_GOCACHE_MAX_GB': '12'}), 12 * 1024 ** 3)

    def test_a_wrong_limit_is_refused_instead_of_silently_replaced(self):
        for bad in ('много', '0', '-1', 'nan', 'inf', '1,5'):
            with self.assertRaises(gocache.CacheError, msg=bad):
                gocache.max_bytes({'MUTATION_GOCACHE_MAX_GB': bad})


class SettingsMore(Base):
    def test_an_empty_directory_variable_means_the_default(self):
        self.assertEqual(gocache.cache_dir({'MUTATION_GOCACHE_DIR': ''}), gocache.cache_dir({}))


class Prepare(Base):
    def test_a_directory_of_another_user_is_refused(self):
        os.makedirs(self.dir, mode=0o700)
        with mock.patch.object(gocache.os, 'getuid', return_value=os.getuid() + 1):
            with self.assertRaises(gocache.CacheError):
                gocache.prepare(self.dir)

    def test_a_strict_umask_does_not_leave_a_directory_without_rights(self):
        old = os.umask(0o277)
        self.addCleanup(os.umask, old)
        gocache.prepare(self.dir)
        self.assertEqual(os.stat(self.dir).st_mode & 0o777, 0o700)

    def test_creates_the_directory_with_owner_only_rights(self):
        gocache.prepare(os.path.join(self.dir, 'nested'))
        self.assertEqual(os.stat(os.path.join(self.dir, 'nested')).st_mode & 0o777, 0o700)

    def test_open_rights_are_tightened_and_content_is_kept(self):
        os.makedirs(self.dir, mode=0o755)
        os.chmod(self.dir, 0o755)
        fill(self.dir, 1)
        gocache.prepare(self.dir)
        self.assertEqual(os.stat(self.dir).st_mode & 0o777, 0o700)
        self.assertEqual(len(os.listdir(os.path.join(self.dir, 'ab'))), 1)

    def test_a_file_in_place_of_the_directory_is_refused(self):
        with open(self.dir, 'w') as fh:
            fh.write('x')
        with self.assertRaises(gocache.CacheError):
            gocache.prepare(self.dir)

    def test_a_symlink_in_place_of_the_directory_is_refused(self):
        target = os.path.join(self.tmp, 'target')
        os.makedirs(target)
        os.symlink(target, self.dir)
        with self.assertRaises(gocache.CacheError):
            gocache.prepare(self.dir)

    def test_a_directory_that_cannot_be_created_is_refused(self):
        blocker = os.path.join(self.tmp, 'file')
        with open(blocker, 'w') as fh:
            fh.write('x')
        with self.assertRaises(gocache.CacheError):
            gocache.prepare(os.path.join(blocker, 'cache'))


class Trim(Base):
    def test_a_cache_within_the_limit_is_not_touched(self):
        paths = fill(self.dir, 10)
        self.assertEqual(gocache.trim_unlocked(self.dir, 10 * KIB), (10 * KIB, 10 * KIB))
        self.assertTrue(all(os.path.exists(p) for p in paths))

    def test_oldest_files_go_first_down_to_three_quarters_of_the_limit(self):
        paths = fill(self.dir, 20)  # 20 КиБ при лимите 16 КиБ: цель 12 КиБ
        before, after = gocache.trim_unlocked(self.dir, 16 * KIB)
        self.assertEqual((before, after), (20 * KIB, 12 * KIB))
        self.assertEqual([os.path.exists(p) for p in paths], [False] * 8 + [True] * 12)

    def test_a_file_touched_later_survives_older_ones(self):
        paths = fill(self.dir, 20)
        os.utime(paths[0], (5000, 5000))
        gocache.trim_unlocked(self.dir, 16 * KIB)
        self.assertTrue(os.path.exists(paths[0]))
        self.assertFalse(os.path.exists(paths[1]))

    def test_the_lock_file_is_neither_counted_nor_removed(self):
        fill(self.dir, 20)
        lock = os.path.join(self.dir, '.lock')
        with open(lock, 'wb') as fh:
            fh.write(b'y' * 50 * KIB)
        os.utime(lock, (1, 1))
        self.assertEqual(gocache.size(self.dir), 20 * KIB)
        gocache.trim_unlocked(self.dir, 16 * KIB)
        self.assertTrue(os.path.exists(lock))

    def test_empty_subdirectories_are_removed_but_the_root_stays(self):
        fill(self.dir, 20)
        os.makedirs(os.path.join(self.dir, 'cd', 'deeper'))
        fill(os.path.join(self.dir, 'cd'), 1, start=1)
        gocache.trim_unlocked(self.dir, 1 * KIB)
        self.assertTrue(os.path.isdir(self.dir))
        self.assertFalse(os.path.exists(os.path.join(self.dir, 'cd', 'deeper')))
        self.assertFalse(os.path.exists(os.path.join(self.dir, 'ab')))

    def test_symlinks_are_not_followed_or_counted(self):
        outside = os.path.join(self.tmp, 'outside')
        os.makedirs(outside)
        keep = fill(outside, 1, size=100 * KIB)[0]
        fill(self.dir, 20)
        os.symlink(outside, os.path.join(self.dir, 'link'))
        self.assertEqual(gocache.size(self.dir), 20 * KIB)
        gocache.trim_unlocked(self.dir, 16 * KIB)
        self.assertTrue(os.path.exists(keep))


class TrimMore(Base):
    def test_a_failed_removal_is_skipped_and_the_trim_goes_on(self):
        paths = fill(self.dir, 20)
        real = os.remove

        def remove(path):
            if path == paths[0]:
                raise PermissionError('нельзя')
            real(path)

        with mock.patch.object(gocache.os, 'remove', remove):
            before, after = gocache.trim_unlocked(self.dir, 16 * KIB)
        self.assertTrue(os.path.exists(paths[0]))
        self.assertFalse(os.path.exists(paths[1]))
        self.assertEqual(after, 12 * KIB)

    def test_a_nested_file_with_the_lock_name_is_an_ordinary_file(self):
        fill(self.dir, 1)
        nested = os.path.join(self.dir, 'ab', '.lock')
        with open(nested, 'wb') as fh:
            fh.write(b'z' * KIB)
        self.assertEqual(gocache.size(self.dir), 2 * KIB)


class GuardLock(Base):
    def test_a_cache_exactly_at_the_limit_is_not_trimmed(self):
        paths = fill(self.dir, 20)
        guard = gocache.Guard(self.dir, 20 * KIB)
        self.addCleanup(guard.close)
        self.assertEqual(guard.trim(), (20 * KIB, 20 * KIB))
        self.assertTrue(all(os.path.exists(p) for p in paths))

    def test_the_lock_file_is_private(self):
        gocache.Guard(self.dir, KIB).close()
        self.assertEqual(os.stat(os.path.join(self.dir, '.lock')).st_mode & 0o777, 0o600)

    def test_a_trim_is_skipped_while_another_run_holds_the_cache(self):
        paths = fill(self.dir, 20)
        first = gocache.Guard(self.dir, 16 * KIB)
        second = gocache.Guard(self.dir, 16 * KIB)
        self.addCleanup(first.close)
        self.addCleanup(second.close)
        self.assertIsNone(first.trim())
        self.assertTrue(all(os.path.exists(p) for p in paths))

    def test_the_trim_runs_when_it_is_the_only_user_and_the_shared_lock_comes_back(self):
        paths = fill(self.dir, 20)
        guard = gocache.Guard(self.dir, 16 * KIB)
        self.addCleanup(guard.close)
        self.assertEqual(guard.trim(), (20 * KIB, 12 * KIB))
        self.assertEqual([os.path.exists(p) for p in paths], [False] * 8 + [True] * 12)
        other = os.open(os.path.join(self.dir, '.lock'), os.O_RDWR)
        self.addCleanup(os.close, other)
        with self.assertRaises(OSError):
            fcntl.flock(other, fcntl.LOCK_EX | fcntl.LOCK_NB)  # общий замок возвращён: исключительный чужому не даётся
        fcntl.flock(other, fcntl.LOCK_SH | fcntl.LOCK_NB)

    def test_a_skipped_trim_leaves_the_shared_lock_in_place(self):
        fill(self.dir, 20)
        first = gocache.Guard(self.dir, 16 * KIB)
        second = gocache.Guard(self.dir, 16 * KIB)
        self.addCleanup(second.close)
        first.trim()
        first.close()
        other = os.open(os.path.join(self.dir, '.lock'), os.O_RDWR)
        self.addCleanup(os.close, other)
        with self.assertRaises(OSError):
            fcntl.flock(other, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_close_releases_the_lock_and_is_repeatable(self):
        guard = gocache.Guard(self.dir, KIB)
        guard.close()
        guard.close()
        self.assertIsNone(guard.trim())
        other = os.open(os.path.join(self.dir, '.lock'), os.O_RDWR)
        self.addCleanup(os.close, other)
        fcntl.flock(other, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_the_context_manager_closes_the_guard(self):
        with gocache.held(self.dir, KIB) as guard:
            self.assertIsNotNone(guard.fd)
        self.assertIsNone(guard.fd)


class CommandLine(Base):
    def cli(self, *args, **env):
        return subprocess.run([sys.executable, CLI] + list(args), capture_output=True, text=True,
                              env=clean_env(**dict({'MUTATION_GOCACHE_DIR': self.dir}, **env)), timeout=60)

    def test_path_prepares_the_directory_and_prints_it(self):
        r = self.cli('path')
        self.assertEqual((r.returncode, r.stdout.strip()), (0, self.dir))
        self.assertEqual(os.stat(self.dir).st_mode & 0o777, 0o700)

    def test_path_refuses_a_wrong_limit_and_prints_nothing(self):
        r = self.cli('path', MUTATION_GOCACHE_MAX_GB='0')
        self.assertEqual((r.returncode, r.stdout), (2, ''))
        self.assertIn('MUTATION_GOCACHE_MAX_GB', r.stderr)

    def test_trim_reports_before_and_after_in_mib(self):
        fill(self.dir, 3, size=1024 * KIB)
        r = self.cli('trim', MUTATION_GOCACHE_MAX_GB='0.001')  # ~1 МиБ
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertRegex(r.stdout, r'кэш мутаций: 3 МиБ → 0 МиБ \(лимит 1 МиБ\)')

    def test_trim_says_when_another_run_holds_the_cache(self):
        fill(self.dir, 3, size=1024 * KIB)
        other = gocache.Guard(self.dir, 1)
        self.addCleanup(other.close)
        r = self.cli('trim', MUTATION_GOCACHE_MAX_GB='0.001')
        self.assertIn('подрезка пропущена', r.stdout)
        self.assertEqual(len(os.listdir(os.path.join(self.dir, 'ab'))), 3)

    def test_size_prints_mib(self):
        fill(self.dir, 2, size=1024 * KIB)
        self.assertEqual(self.cli('size').stdout.strip(), '2')

    def test_unknown_command_is_refused(self):
        r = self.cli('clean')
        self.assertEqual(r.returncode, 2)


def wrapper(cmd, env):
    return subprocess.run(['sh', WRAPPER] + cmd, capture_output=True, text=True, env=env, timeout=60)


class Wrapper(Base):
    def env(self, **extra):
        return clean_env(**dict({'MUTATION_GOCACHE_DIR': self.dir}, **extra))

    def test_command_sees_the_persistent_cache_and_it_stays(self):
        r = wrapper(['sh', '-c', 'echo "$GOCACHE"; touch "$GOCACHE/x"'], self.env())
        self.assertEqual((r.returncode, r.stdout.strip()), (0, self.dir), r.stderr)
        self.assertTrue(os.path.exists(os.path.join(self.dir, 'x')))
        self.assertEqual(os.stat(self.dir).st_mode & 0o777, 0o700)

    def test_cache_is_trimmed_when_the_command_ends_and_exit_code_is_kept(self):
        r = wrapper(['sh', '-c', 'python3 -c "import sys; sys.path.insert(0, %r); import lib.test_gocache as t; t.fill(sys.argv[1], 30)" "$GOCACHE"; exit 7' % TOOLS],
                    self.env(MUTATION_GOCACHE_MAX_GB=TINY_LIMIT))
        self.assertEqual(r.returncode, 7, r.stderr)
        self.assertLessEqual(gocache.size(self.dir), 21474)
        self.assertGreater(gocache.size(self.dir), 0)

    def test_go_uses_the_mutation_cache_not_the_shared_one(self):
        shared = subprocess.run(['go', 'env', 'GOCACHE'], capture_output=True, text=True, env=clean_env()).stdout.strip()
        r = wrapper(['go', 'env', 'GOCACHE'], self.env())
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(r.stdout.strip(), self.dir)
        self.assertNotEqual(self.dir, shared)

    def test_keep_flag_leaves_the_environment_alone_and_creates_nothing(self):
        r = wrapper(['sh', '-c', 'echo "[${GOCACHE-нет}]"'], self.env(MUTATION_KEEP_GOCACHE='1'))
        self.assertEqual(r.stdout.strip(), '[нет]')
        self.assertFalse(os.path.exists(self.dir))

    def test_keep_flag_keeps_a_cache_the_caller_already_set(self):
        r = wrapper(['sh', '-c', 'echo "$GOCACHE"'], self.env(MUTATION_KEEP_GOCACHE='1', GOCACHE='/var/empty/own'))
        self.assertEqual(r.stdout.strip(), '/var/empty/own')

    def test_unusable_directory_stops_the_run_instead_of_using_the_shared_cache(self):
        blocker = os.path.join(self.tmp, 'file')
        with open(blocker, 'w') as fh:
            fh.write('x')
        r = wrapper(['sh', '-c', 'echo started'], self.env(MUTATION_GOCACHE_DIR=os.path.join(blocker, 'cache')))
        self.assertNotEqual(r.returncode, 0)
        self.assertNotIn('started', r.stdout)

    def test_wrong_limit_stops_the_run(self):
        r = wrapper(['sh', '-c', 'echo started'], self.env(MUTATION_GOCACHE_MAX_GB='-5'))
        self.assertNotEqual(r.returncode, 0)
        self.assertNotIn('started', r.stdout)

    # Запас по времени только на ожидание (под параллельной нагрузкой шелл стартует и завершается секундами): сама проверка,
    # что после сигнала кэш на месте и подрезан, от запаса не зависит. Дочерний sleep дольше любого ожидания, чтобы он не успевал кончиться сам.
    WAIT_SECONDS = 60
    CHILD_SLEEP = 120

    def _signal_case(self, shell, sig):
        shutil.rmtree(self.dir, ignore_errors=True)
        env = self.env(MUTATION_GOCACHE_MAX_GB=TINY_LIMIT)
        # Сигнал посылается, только когда наполнение кончилось и дочерний шелл уже в sleep (метка): bash, получив SIGINT при работающем
        # python, который сам разобрал сигнал и вышел обычным кодом, считает, что прерывать скрипт не хотели, и идёт дальше (так тест
        # висел раз в десятки запусков).
        mark = os.path.join(self.tmp, 'filled')
        if os.path.exists(mark):
            os.remove(mark)
        child = 'python3 -c "import sys; sys.path.insert(0, %r); import lib.test_gocache as t; t.fill(sys.argv[1], 30)" "$GOCACHE" && touch %s; sleep %d' % (TOOLS, mark, self.CHILD_SLEEP)
        p = subprocess.Popen([shell, WRAPPER, 'sh', '-c', child], env=env, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                             start_new_session=True, preexec_fn=restore_signals)
        for _ in range(self.WAIT_SECONDS * 20):
            if os.path.exists(mark):
                break
            time.sleep(0.05)
        time.sleep(0.2)  # дочерний шелл успевает дойти до sleep
        self.assertTrue(os.path.exists(mark), '%s: наполнение не закончилось' % shell)
        self.assertGreaterEqual(gocache.size(self.dir), 30 * KIB, '%s: кэш не наполнен' % shell)
        os.killpg(p.pid, sig)
        p.wait(timeout=self.WAIT_SECONDS)
        for _ in range(self.WAIT_SECONDS * 20):
            if gocache.size(self.dir) <= 21474:
                break
            time.sleep(0.05)
        self.assertTrue(os.path.isdir(self.dir), '%s: после сигнала %s кэш удалён целиком' % (shell, sig))
        self.assertLessEqual(gocache.size(self.dir), 21474, '%s: после сигнала %s кэш не подрезан' % (shell, sig))

    # bash сам выполняет ловушку EXIT при смертельном сигнале, dash — нет: явные ловушки нужны именно ему, поэтому сценарий
    # идёт под каждым доступным шеллом
    def test_cache_is_trimmed_on_termination_and_interrupt_under_every_shell(self):
        shells = [s for s in ('sh', 'bash', 'dash') if shutil.which(s)]
        self.assertIn('sh', shells)
        for shell in shells:
            for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
                self._signal_case(shell, sig)


class ChainsUseIt(unittest.TestCase):
    def test_both_chains_source_gocache_sh_before_running_groups(self):
        for name in ('run.sh', 'run_subset.sh'):
            text = open(os.path.join(TOOLS, 'chains', name), encoding='utf-8').read()
            m = re.search(r'^\. "\$HERE/gocache\.sh"', text, re.M)
            self.assertIsNotNone(m, name)
            self.assertLess(m.start(), text.index('python3 '), name)

    def test_helper_is_sourced_not_executed_by_wrapper(self):
        text = open(WRAPPER, encoding='utf-8').read()
        self.assertIn('. "$HERE/gocache.sh"', text)


if __name__ == '__main__':
    unittest.main()
