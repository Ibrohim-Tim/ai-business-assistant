#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Тесты scripts/push_all на временных репозиториях: два bare-адреса (origin, gitlab) и рабочий клон, без сети.

Запуск: python3 -m unittest discover -s scripts -p 'test_*.py'
Значения «секретов» и записи «стоп-листов» выдуманные.
"""
import os
import shutil
import stat
import subprocess
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, 'push_all')
CONF = os.path.join(HERE, 'prepush.conf')

GIT_ENV = {
    'GIT_AUTHOR_NAME': 't', 'GIT_AUTHOR_EMAIL': 't@example.invalid',
    'GIT_COMMITTER_NAME': 't', 'GIT_COMMITTER_EMAIL': 't@example.invalid',
}
FAKE_SECRET = 'zq-fake-secret-value-8841'
FAKE_STOP = 'qwertyuiopasdf'


def run(cmd, cwd, env=None):
    e = dict(os.environ)
    e.update(GIT_ENV)
    e.update(env or {})
    return subprocess.run(cmd, cwd=cwd, env=e, capture_output=True, text=True)


def git(cwd, *args):
    r = run(['git'] + list(args), cwd)
    assert r.returncode == 0, (args, r.stderr)
    return r.stdout


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix='pushall-test-')
        self.addCleanup(shutil.rmtree, self.tmp, True)
        self.log = os.path.join(self.tmp, 'order.log')
        self.remotes = {}
        for name in ('origin', 'gitlab'):
            path = os.path.join(self.tmp, name + '.git')
            git(self.tmp, 'init', '--bare', '-q', '-b', 'main', path)
            self.remotes[name] = path
            self.hook(name, 'echo %s >> %s\n' % (name, self.log))
        self.work = os.path.join(self.tmp, 'work')
        git(self.tmp, 'init', '-q', '-b', 'main', self.work)
        git(self.work, 'config', 'commit.gpgsign', 'false')
        for name, path in self.remotes.items():
            git(self.work, 'remote', 'add', name, path)
        self.env_file = os.path.join(self.tmp, 'fake.env')
        self.put(self.env_file, 'API_SECRET_KEY=%s\n' % FAKE_SECRET)
        self.stop = os.path.join(self.tmp, 'stop_exact.txt')
        self.put(self.stop, FAKE_STOP + '\n')
        self.exc = os.path.join(self.tmp, 'exceptions.conf')
        self.put(self.exc, '# пусто\n')
        self.home = os.path.join(self.tmp, 'home')  # пустой HOME: настоящие стоп-листы не находятся
        os.makedirs(self.home)
        self.first = self.commit({'README.md': 'x\n'}, 'first')

    def hook(self, remote, body, ok=True):
        path = os.path.join(self.remotes[remote], 'hooks', 'pre-receive')
        self.put(path, '#!/bin/sh\n%s%s\n' % (body, 'exit 0' if ok else 'exit 1'))
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)

    def put(self, path, text):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, 'w', encoding='utf-8') as f:
            f.write(text)

    def commit(self, files, msg):
        for path, text in files.items():
            self.put(os.path.join(self.work, path), text)
        git(self.work, 'add', '-A')
        git(self.work, 'commit', '-q', '--allow-empty', '-m', msg)
        return git(self.work, 'rev-parse', 'HEAD').strip()

    def seed(self, *names):
        for n in names:
            git(self.work, 'push', '-q', n, 'main')

    def push_all(self, *args, env=None):
        e = {'PUSH_ALL_REPO': self.work, 'PUSH_ALL_ENV': self.env_file, 'PUSH_ALL_STOPLISTS': self.stop,
             'PUSH_ALL_STOPLISTS_INFO': '', 'PUSH_ALL_EXCEPTIONS': self.exc, 'PREPUSH_CONF': CONF, 'HOME': self.home}
        e.update(env or {})
        return run(['bash', SCRIPT] + list(args), self.work, e)

    def head(self, remote):
        r = run(['git', 'rev-parse', 'refs/heads/main'], self.remotes[remote])
        return r.stdout.strip() if r.returncode == 0 else ''

    def order(self):
        if not os.path.exists(self.log):
            return []
        with open(self.log, encoding='utf-8') as f:
            return f.read().split()

    def local(self):
        return git(self.work, 'rev-parse', 'main').strip()


class Normal(Base):
    def setUp(self):
        super().setUp()
        self.seed('origin', 'gitlab')
        open(self.log, 'w').close()

    def test_pushes_origin_first_then_gitlab(self):
        sha = self.commit({'a.txt': 'x\n'}, 'новый')
        r = self.push_all()
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self.head('origin'), sha)
        self.assertEqual(self.head('gitlab'), sha)
        self.assertEqual(self.order(), ['origin', 'gitlab'])
        self.assertIn('origin: отправлен', r.stdout)
        self.assertIn('gitlab: отправлен', r.stdout)
        self.assertNotIn('ПРЕДУПРЕЖДЕНИЕ', r.stdout)

    def test_nothing_to_push(self):
        r = self.push_all()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('origin: уже на HEAD', r.stdout)
        self.assertEqual(self.order(), [])

    def test_check_sends_nothing(self):
        self.commit({'a.txt': 'x\n'}, 'новый')
        before = (self.head('origin'), self.head('gitlab'))
        r = self.push_all('--check')
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertIn('ничего не отправлялось', r.stdout)
        self.assertEqual((self.head('origin'), self.head('gitlab')), before)

    def test_only_gitlab_leaves_origin_alone(self):
        sha = self.commit({'a.txt': 'x\n'}, 'новый')
        before = self.head('origin')
        r = self.push_all('--only', 'gitlab')
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.head('gitlab'), sha)
        self.assertEqual(self.head('origin'), before)

    def test_unknown_only_and_unknown_argument(self):
        self.assertEqual(self.push_all('--only', 'nowhere').returncode, 2)
        self.assertEqual(self.push_all('--force').returncode, 2)
        self.assertEqual(self.push_all('--only').returncode, 2)

    def test_full_history_requires_only(self):
        r = self.push_all('--full-history')
        self.assertEqual(r.returncode, 2)
        self.assertIn('требует --only', r.stdout)

    def test_not_on_main_is_refused(self):
        git(self.work, 'checkout', '-q', '-b', 'topic')
        self.commit({'a.txt': 'x\n'}, 'на ветке')
        r = self.push_all()
        self.assertEqual(r.returncode, 1)
        self.assertEqual(self.order(), [])

    def test_script_has_no_force_option(self):
        with open(SCRIPT, encoding='utf-8') as f:
            text = f.read()
        for bad in ('--force', '--mirror', '--delete', ':refs/', '+refs'):
            self.assertNotIn(bad, text)
        for line in text.splitlines():
            if 'git push' in line and not line.lstrip().startswith('#'):
                self.assertNotRegex(line, r'(^|\s)-[a-zA-Z]*f', line)
                self.assertNotRegex(line, r'\s\+', line)

    def test_tags_are_not_pushed_in_the_normal_mode(self):
        self.commit({'a.txt': 'x\n'}, 'новый')
        git(self.work, 'tag', 'v1')
        self.assertEqual(self.push_all().returncode, 0)
        self.assertEqual(git(self.remotes['gitlab'], 'tag').strip(), '')


class PerRemoteRange(Base):
    def setUp(self):
        super().setUp()
        self.seed('origin', 'gitlab')
        open(self.log, 'w').close()

    def test_a_forbidden_file_that_only_gitlab_lacks_blocks_everything(self):
        """origin уже получил коммит с PNG в обход скрипта: его диапазон пуст от находки, диапазон gitlab нет."""
        self.commit({'img/a.png': 'png\n'}, 'картинка')
        self.seed('origin')
        open(self.log, 'w').close()
        sha = self.commit({'b.txt': 'x\n'}, 'чистый')
        r = self.push_all()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('img/a.png', r.stdout)
        self.assertIn('gitlab/main..HEAD', r.stdout.replace('база gitlab/main', 'gitlab/main..HEAD'))
        self.assertNotEqual(self.head('origin'), sha, 'находка по gitlab останавливает и пуш origin')
        self.assertEqual(self.order(), [])

    def test_empty_origin_range_does_not_hide_a_nonempty_gitlab_range(self):
        sha = self.commit({'a.txt': 'x\n'}, 'новый')
        self.seed('origin')
        open(self.log, 'w').close()
        r = self.push_all()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.head('gitlab'), sha)
        self.assertEqual(self.order(), ['gitlab'])
        self.assertIn('origin: уже на HEAD', r.stdout)

    def test_diverged_gitlab_blocks_and_nothing_is_sent(self):
        other = os.path.join(self.tmp, 'other')
        git(self.tmp, 'clone', '-q', self.remotes['gitlab'], other)
        git(other, 'config', 'commit.gpgsign', 'false')
        self.put(os.path.join(other, 'o.txt'), 'o\n')
        git(other, 'add', '-A')
        git(other, 'commit', '-q', '-m', 'чужой')
        git(other, 'push', '-q', 'origin', 'main')
        sha = self.commit({'mine.txt': 'x\n'}, 'мой')
        open(self.log, 'w').close()
        r = self.push_all()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('не предок HEAD', r.stdout)
        self.assertNotEqual(self.head('origin'), sha)
        self.assertEqual(self.order(), [])

    def recreate_gitlab(self):
        shutil.rmtree(self.remotes['gitlab'])
        git(self.tmp, 'init', '--bare', '-q', '-b', 'main', self.remotes['gitlab'])

    def test_empty_gitlab_in_normal_mode_points_to_full_history(self):
        self.recreate_gitlab()
        git(self.work, 'update-ref', '-d', 'refs/remotes/gitlab/main')
        self.commit({'a.txt': 'x\n'}, 'новый')
        r = self.push_all()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('--full-history --only gitlab', r.stdout)

    def test_stale_tracking_ref_of_a_recreated_gitlab_does_not_pass(self):
        """Адрес пересоздали, а локальная gitlab/main осталась: диапазон от неё ничего не доказывает."""
        self.recreate_gitlab()
        self.commit({'a.txt': 'x\n'}, 'новый')
        before = self.head('origin')
        r = self.push_all()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('на gitlab нет main', r.stdout)
        self.assertEqual(self.head('origin'), before)
        self.assertEqual(self.order(), [])

    def test_tracking_ref_that_fetch_did_not_update_does_not_pass(self):
        """Свой refspec: fetch gitlab/main не обновляет, а на адресе main уже другой; диапазон от старой ссылки ничего не доказывает."""
        other = os.path.join(self.tmp, 'other')
        git(self.tmp, 'clone', '-q', self.remotes['gitlab'], other)
        git(other, 'config', 'commit.gpgsign', 'false')
        self.put(os.path.join(other, 'o.txt'), 'o\n')
        git(other, 'add', '-A')
        git(other, 'commit', '-q', '-m', 'чужой')
        git(other, 'push', '-q', 'origin', 'main')
        git(self.work, 'config', 'remote.gitlab.fetch', '+refs/heads/main:refs/remotes/gitlab/другое-имя')
        sha = self.commit({'mine.txt': 'x\n'}, 'мой')
        open(self.log, 'w').close()
        r = self.push_all()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('не совпал с адресом', r.stdout)
        self.assertNotEqual(self.head('origin'), sha)
        self.assertEqual(self.order(), [])

    def test_missing_primary_remote_is_an_error(self):
        sha = self.commit({'a.txt': 'x\n'}, 'новый')
        git(self.work, 'remote', 'remove', 'origin')
        r = self.push_all()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('нет remote origin', r.stdout)
        self.assertNotEqual(self.head('gitlab'), sha, 'без основного адреса запасной тоже не обновляется')

    def test_no_fetch_skips_the_staleness_check(self):
        self.commit({'a.txt': 'x\n'}, 'новый')
        r = self.push_all('--no-fetch', '--check')
        self.assertEqual(r.returncode, 0, r.stdout)


class Availability(Base):
    def setUp(self):
        super().setUp()
        self.seed('origin', 'gitlab')
        open(self.log, 'w').close()

    def break_remote(self, name):
        git(self.work, 'remote', 'set-url', name, os.path.join(self.tmp, 'нет-такого-%s.git' % name))

    def test_gitlab_unreachable_is_a_loud_warning_not_an_error(self):
        sha = self.commit({'a.txt': 'x\n'}, 'новый')
        self.break_remote('gitlab')
        r = self.push_all()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.head('origin'), sha)
        self.assertIn('ПРЕДУПРЕЖДЕНИЕ: gitlab недоступен', r.stdout)
        self.assertIn('gitlab НЕ будет обновлён', r.stdout)
        self.assertIn('не обновлены: gitlab', r.stdout)
        self.assertIn('gitlab: НЕДОСТУПЕН, не обновлён', r.stdout)

    def test_origin_unreachable_is_an_error_and_gitlab_is_not_touched(self):
        sha = self.commit({'a.txt': 'x\n'}, 'новый')
        self.break_remote('origin')
        r = self.push_all()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertNotEqual(self.head('gitlab'), sha)
        self.assertIn('Ничего не отправлено', r.stdout)

    def test_only_gitlab_unreachable_is_a_failure(self):
        self.commit({'a.txt': 'x\n'}, 'новый')
        self.break_remote('gitlab')
        r = self.push_all('--only', 'gitlab')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('все выбранные адреса недоступны', r.stdout)

    def test_gitlab_not_configured_is_a_warning(self):
        sha = self.commit({'a.txt': 'x\n'}, 'новый')
        git(self.work, 'remote', 'remove', 'gitlab')
        r = self.push_all()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.head('origin'), sha)
        self.assertIn('remote gitlab не настроен', r.stdout)
        self.assertIn('не обновлены: gitlab', r.stdout)

    def test_gitlab_push_failure_after_origin_is_a_warning(self):
        sha = self.commit({'a.txt': 'x\n'}, 'новый')
        self.hook('gitlab', 'echo gitlab >> %s\n' % self.log, ok=False)
        r = self.push_all()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.head('origin'), sha)
        self.assertNotEqual(self.head('gitlab'), sha)
        self.assertIn('пуш в gitlab не удался', r.stdout)
        self.assertIn('не обновлены: gitlab', r.stdout)

    def test_remote_that_does_not_show_the_pushed_main_is_a_warning(self):
        """Пуш прошёл, но адрес после него показывает другой main (хук откатил ветку): это не «отправлен»."""
        sha = self.commit({'a.txt': 'x\n'}, 'новый')
        path = os.path.join(self.remotes['gitlab'], 'hooks', 'post-receive')
        self.put(path, '#!/bin/sh\ngit update-ref refs/heads/main %s\n' % self.first)
        os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
        r = self.push_all()
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.head('origin'), sha)
        self.assertIn('пуш в gitlab не удался', r.stdout)
        self.assertNotIn('gitlab: отправлен', r.stdout)

    def test_origin_push_failure_stops_before_gitlab(self):
        sha = self.commit({'a.txt': 'x\n'}, 'новый')
        self.hook('origin', 'echo origin >> %s\n' % self.log, ok=False)
        r = self.push_all()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertEqual(self.order(), ['origin'])
        self.assertNotEqual(self.head('gitlab'), sha)


class FullHistory(Base):
    def setUp(self):
        super().setUp()
        self.seed('origin')
        open(self.log, 'w').close()

    def test_first_send_into_an_empty_remote(self):
        self.commit({'a.txt': 'x\n'}, 'второй')
        git(self.work, 'tag', 'v1')
        r = self.push_all('--full-history', '--only', 'gitlab')
        self.assertEqual(r.returncode, 0, r.stdout + r.stderr)
        self.assertEqual(self.head('gitlab'), self.local())
        self.assertIn('v1', git(self.remotes['gitlab'], 'tag'))
        self.assertIn('находок нет', r.stdout)
        self.assertNotIn('origin', self.order(), 'origin не тронут')
        self.assertIn('gitlab', self.order())

    def test_a_commit_reachable_only_from_a_tag_is_checked(self):
        git(self.work, 'checkout', '-q', '-b', 'side')
        self.commit({'t.png': 'png\n'}, 'на ветке')
        git(self.work, 'tag', 'v1')
        git(self.work, 'checkout', '-q', 'main')
        git(self.work, 'branch', '-D', 'side')
        r = self.push_all('--full-history', '--only', 'gitlab')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('t.png', r.stdout)
        self.assertEqual(self.head('gitlab'), '')

    def test_check_sends_nothing(self):
        r = self.push_all('--full-history', '--only', 'gitlab', '--check')
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.head('gitlab'), '')

    def test_nonempty_remote_is_refused(self):
        self.seed('gitlab')
        r = self.push_all('--full-history', '--only', 'gitlab')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('не пуст', r.stdout)

    def test_known_finding_passes_by_exception(self):
        bad = self.commit({'img/a.png': 'png\n'}, 'картинка')
        self.put(self.exc, 'file %s img/a.png\n' % bad)
        r = self.push_all('--full-history', '--only', 'gitlab')
        self.assertEqual(r.returncode, 0, r.stdout)
        self.assertEqual(self.head('gitlab'), self.local())

    def test_new_commit_with_the_same_path_is_not_covered(self):
        old = self.commit({'img/a.png': 'png\n'}, 'старая картинка')
        self.put(self.exc, 'file %s img/a.png\n' % old)
        self.commit({'img/a.png': 'png2\n'}, 'новая картинка')
        r = self.push_all('--full-history', '--only', 'gitlab')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertEqual(self.head('gitlab'), '')

    def test_new_finding_blocks_even_when_old_ones_are_listed(self):
        old = self.commit({'img/a.png': 'png\n'}, 'картинка')
        self.put(self.exc, 'file %s img/a.png\n' % old)
        self.commit({'.env': 'K=v\n'}, 'новая находка')
        r = self.push_all('--full-history', '--only', 'gitlab')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('запрещённые файлы', r.stdout)
        self.assertEqual(self.head('gitlab'), '')

    def test_attribution_in_a_new_commit_blocks(self):
        self.commit({}, 'сообщение\n\nCo-Authored-By: x')
        r = self.push_all('--full-history', '--only', 'gitlab')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('строки атрибуции', r.stdout)

    def test_stoplist_hit_blocks(self):
        self.commit({'a.txt': 'тут %s\n' % FAKE_STOP}, 'c')
        r = self.push_all('--full-history', '--only', 'gitlab')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertNotIn(FAKE_STOP, r.stdout + r.stderr)
        self.assertEqual(self.head('gitlab'), '')

    def test_secret_in_history_blocks_and_value_is_not_printed(self):
        self.commit({'a.txt': FAKE_SECRET + '\n'}, 'c')
        r = self.push_all('--full-history', '--only', 'gitlab')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertNotIn(FAKE_SECRET, r.stdout + r.stderr)

    def test_without_stoplists_it_refuses(self):
        r = self.push_all('--full-history', '--only', 'gitlab', env={'PUSH_ALL_STOPLISTS': ''})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('не задан ни один блокирующий стоп-лист', r.stdout)
        self.assertEqual(self.head('gitlab'), '')

    def test_default_stoplists_are_found_under_home(self):
        d = os.path.join(self.home, 'ClientData', 'work', 'c1')
        self.put(os.path.join(d, 'stoplist_exact.txt'), FAKE_STOP + '\n')
        self.put(os.path.join(d, 'stoplist_noms.txt'), 'another-fake-entry-long\n')
        self.put(os.path.join(d, 'stoplist_tokens.txt'), 'token-fake-entry\n')
        self.commit({'a.txt': FAKE_STOP + '\n'}, 'c')
        r = self.push_all('--full-history', '--only', 'gitlab', env={'PUSH_ALL_STOPLISTS': ''})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('stoplist_exact.txt', r.stdout)
        self.assertIn('stoplist_noms.txt', r.stdout)
        self.assertIn('stoplist_tokens.txt, информационный', r.stdout)

    def test_missing_env_refuses(self):
        r = self.push_all('--full-history', '--only', 'gitlab', env={'PUSH_ALL_ENV': os.path.join(self.tmp, 'нет.env')})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertEqual(self.head('gitlab'), '')

    def test_unreachable_empty_remote_is_a_failure(self):
        git(self.work, 'remote', 'set-url', 'gitlab', os.path.join(self.tmp, 'нет-такого.git'))
        r = self.push_all('--full-history', '--only', 'gitlab')
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn('все выбранные адреса недоступны', r.stdout)


if __name__ == '__main__':
    unittest.main()
