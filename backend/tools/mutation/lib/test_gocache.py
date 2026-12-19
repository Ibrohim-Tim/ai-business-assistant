# -*- coding: utf-8 -*-
"""Временный GOCACHE мутационных прогонов (gocache.sh, with_gocache.sh): создаётся на прогон, виден команде и удаляется в
конце при любом выходе; общий кэш не затрагивается; цепочки его подключают.

Запуск: python3 -m unittest discover -s backend/tools/mutation/lib -p 'test_*.py'
"""
import os
import re
import shutil
import signal
import subprocess
import tempfile
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS = os.path.dirname(HERE)
WRAPPER = os.path.join(TOOLS, 'with_gocache.sh')


def run(cmd, tmp, extra_env=None):
    env = dict(os.environ, TMPDIR=tmp)
    env.pop('MUTATION_KEEP_GOCACHE', None)
    env.pop('GOCACHE', None)
    env.update(extra_env or {})
    return subprocess.run(['sh', WRAPPER] + cmd, capture_output=True, text=True, env=env, timeout=30)


def caches(tmp):
    return [d for d in os.listdir(tmp) if d.startswith('mutation-gocache.')]


def restore_signals():
    """Тест запускают и из фона (nohup, ci_local в фоне): такой процесс получает SIGINT и SIGHUP игнорируемыми, а игнорируемое при старте
    шелл ловушкой не поймает. Проверяется сам wrapper, поэтому дочернему процессу возвращаются обычные действия."""
    for sig in (signal.SIGINT, signal.SIGHUP, signal.SIGTERM):
        signal.signal(sig, signal.SIG_DFL)


class TemporaryGoCache(unittest.TestCase):
    def setUp(self):
        self._tmp = tempfile.TemporaryDirectory()
        self.tmp = self._tmp.name
        self.addCleanup(self._tmp.cleanup)

    def test_command_sees_a_fresh_cache_inside_tmpdir_and_it_is_gone_after(self):
        r = run(['sh', '-c', 'echo "$GOCACHE"; test -d "$GOCACHE" && echo существует; touch "$GOCACHE/x"'], self.tmp)
        self.assertEqual(r.returncode, 0, r.stderr)
        path, state = r.stdout.splitlines()
        self.assertTrue(path.startswith(os.path.join(self.tmp, 'mutation-gocache.')), path)
        self.assertEqual(state, 'существует')
        self.assertEqual(caches(self.tmp), [], 'каталог кэша должен быть удалён вместе с содержимым')

    def test_cache_is_removed_when_the_command_fails_and_exit_code_is_kept(self):
        r = run(['sh', '-c', 'touch "$GOCACHE/x"; exit 7'], self.tmp)
        self.assertEqual(r.returncode, 7)
        self.assertEqual(caches(self.tmp), [])

    def test_every_run_gets_its_own_cache(self):
        seen = {run(['sh', '-c', 'echo "$GOCACHE"'], self.tmp).stdout.strip() for _ in range(3)}
        self.assertEqual(len(seen), 3)

    def test_go_uses_the_temporary_cache_not_the_shared_one(self):
        shared = subprocess.run(['go', 'env', 'GOCACHE'], capture_output=True, text=True).stdout.strip()
        r = run(['go', 'env', 'GOCACHE'], self.tmp)
        self.assertEqual(r.returncode, 0, r.stderr)
        inside = r.stdout.strip()
        self.assertNotEqual(inside, shared)
        self.assertTrue(inside.startswith(self.tmp), inside)

    def test_keep_flag_leaves_the_environment_alone_and_creates_nothing(self):
        r = run(['sh', '-c', 'echo "[${GOCACHE-нет}]"'], self.tmp, {'MUTATION_KEEP_GOCACHE': '1'})
        self.assertEqual(r.stdout.strip(), '[нет]')
        self.assertEqual(caches(self.tmp), [])

    def test_keep_flag_keeps_a_cache_the_caller_already_set(self):
        r = run(['sh', '-c', 'echo "$GOCACHE"'], self.tmp, {'MUTATION_KEEP_GOCACHE': '1', 'GOCACHE': '/var/empty/own'})
        self.assertEqual(r.stdout.strip(), '/var/empty/own')

    # Запас по времени только на ожидание (под параллельной нагрузкой шелл стартует и завершается секундами): сама проверка,
    # что после сигнала кэша нет, от запаса не зависит. Дочерний sleep дольше любого ожидания, чтобы он не успевал кончиться сам.
    WAIT_SECONDS = 60
    CHILD_SLEEP = 120

    def _signal_case(self, shell, sig):
        env = dict(os.environ, TMPDIR=self.tmp)
        env.pop('MUTATION_KEEP_GOCACHE', None)
        p = subprocess.Popen([shell, WRAPPER, 'sh', '-c', 'touch "$GOCACHE/x"; sleep %d' % self.CHILD_SLEEP], env=env,
                             stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, start_new_session=True, preexec_fn=restore_signals)
        for _ in range(self.WAIT_SECONDS * 20):
            if caches(self.tmp):
                break
            time.sleep(0.05)
        self.assertEqual(len(caches(self.tmp)), 1, '%s: кэш не создан' % shell)
        os.killpg(p.pid, sig)
        p.wait(timeout=self.WAIT_SECONDS)
        for _ in range(self.WAIT_SECONDS * 20):
            if not caches(self.tmp):
                break
            time.sleep(0.05)
        self.assertEqual(caches(self.tmp), [], '%s: после сигнала %s кэш остался' % (shell, sig))

    # bash сам выполняет ловушку EXIT при смертельном сигнале, dash — нет: явные ловушки нужны именно ему, поэтому сценарий
    # идёт под каждым доступным шеллом
    def test_cache_is_removed_on_termination_and_interrupt_under_every_shell(self):
        shells = [s for s in ('sh', 'bash', 'dash') if shutil.which(s)]
        self.assertIn('sh', shells)
        for shell in shells:
            for sig in (signal.SIGTERM, signal.SIGINT, signal.SIGHUP):
                self._signal_case(shell, sig)

    def test_unwritable_tmpdir_stops_the_run_instead_of_using_the_shared_cache(self):
        r = run(['sh', '-c', 'echo started'], os.path.join(self.tmp, 'нет-такого'))
        self.assertNotEqual(r.returncode, 0)
        self.assertNotIn('started', r.stdout)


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
