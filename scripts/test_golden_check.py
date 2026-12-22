#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Тесты охраны эталонов (scripts/golden_check.py) и её подключения в prepush, ci_local и ci.yml.

Запуск: python3 -m unittest discover -s scripts -p 'test_*.py'
Данные только выдуманные. Первая часть работает на временных каталогах, вторая на временных git-репозиториях, третья читает настоящий репозиторий.
"""
import contextlib
import hashlib
import io
import os
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import golden_check as gc  # noqa: E402

ROOT = os.path.dirname(HERE)
REASON = "принято: расчёт уточнён бухгалтером"


def write(path, text):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text)


def read(path):
    with open(path, encoding="utf-8") as f:
        return f.read()


def run(argv):
    out, err = io.StringIO(), io.StringIO()
    with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
        code = gc.main(argv)
    return code, out.getvalue(), err.getvalue()


def quiet(argv):
    with contextlib.redirect_stdout(io.StringIO()):
        return gc.main(argv)


def git(cwd, *args):
    return subprocess.run(["git", *args], cwd=cwd, capture_output=True, text=True, check=True).stdout


class Base(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="golden-test-")
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.root = os.path.join(self.tmp, "scenarios")
        write(os.path.join(self.root, "a", "scenario.json"), '{"id":"a"}\n')
        write(os.path.join(self.root, "a", "expected.json"), '{"checks":[{"expected":100}]}\n')
        write(os.path.join(self.root, "b", "scenario.json"), '{"id":"b"}\n')

    def update(self, reason=REASON, date="2026-12-22"):
        return run(["update", "--root", self.root, "--reason", reason, "--date", date])

    def check(self, *extra):
        return run(["check", "--root", self.root, *extra])

    def initial(self):
        code, _, _ = self.update("первый набор эталонов для проверки охраны")
        self.assertEqual(code, 0)


class CheckAndUpdate(Base):
    def test_no_manifest_fails(self):
        code, out, _ = self.check()
        self.assertEqual(code, 1)
        self.assertIn(gc.MANIFEST, out)

    def test_first_update_creates_manifest_and_journal_and_check_passes(self):
        self.initial()
        self.assertEqual(self.check()[0], 0)
        manifest = read(os.path.join(self.root, gc.MANIFEST))
        self.assertEqual(len(manifest.strip().split("\n")), 3)
        with open(os.path.join(self.root, "a", "expected.json"), "rb") as f:
            want = hashlib.sha256(f.read()).hexdigest()
        self.assertIn("%s  a/expected.json" % want, manifest)
        journal = read(os.path.join(self.root, gc.CHANGES))
        self.assertIn("## 2026-12-22", journal)
        self.assertIn("первый набор эталонов", journal)
        self.assertIn("добавлен a/expected.json", journal)

    def test_changed_file_is_refused_until_update_with_a_reason(self):
        self.initial()
        write(os.path.join(self.root, "a", "expected.json"), '{"checks":[{"expected":101}]}\n')
        code, out, _ = self.check()
        self.assertEqual(code, 1)
        self.assertIn("a/expected.json", out)
        self.assertNotIn("101", out)  # значения файлов не печатаются
        self.assertEqual(self.update()[0], 0)
        self.assertEqual(self.check()[0], 0)
        journal = read(os.path.join(self.root, gc.CHANGES))
        self.assertIn("изменён a/expected.json", journal)
        self.assertRegex(journal, r"\([0-9a-f]{8} → [0-9a-f]{8}\)")
        self.assertIn(REASON, journal)
        self.assertEqual(journal.count("## "), 2)

    def test_added_and_deleted_files_are_found(self):
        self.initial()
        write(os.path.join(self.root, "b", "extra.json"), "{}\n")
        os.remove(os.path.join(self.root, "a", "expected.json"))
        code, out, _ = self.check()
        self.assertEqual(code, 1)
        self.assertIn("не внесён в манифест: b/extra.json", out)
        self.assertIn("удалён: a/expected.json", out)
        self.assertEqual(self.update()[0], 0)
        journal = read(os.path.join(self.root, gc.CHANGES))
        self.assertIn("добавлен b/extra.json", journal)
        self.assertIn("удалён a/expected.json", journal)

    def test_a_short_or_empty_reason_changes_nothing(self):
        self.initial()
        write(os.path.join(self.root, "a", "expected.json"), "{}\n")
        before = (read(os.path.join(self.root, gc.MANIFEST)), read(os.path.join(self.root, gc.CHANGES)))
        for reason in ["", "   ", "коротко", "x" * (gc.MIN_REASON - 1), " " * 30]:
            code, _, err = self.update(reason)
            self.assertEqual(code, 2, repr(reason))
            self.assertIn("причина обязательна", err)
        self.assertEqual(before, (read(os.path.join(self.root, gc.MANIFEST)), read(os.path.join(self.root, gc.CHANGES))))
        self.assertEqual(self.check()[0], 1)
        self.assertEqual(self.update("x" * gc.MIN_REASON)[0], 0)  # ровно минимальная длина проходит

    def test_manifest_edited_by_hand_without_the_journal_is_refused(self):
        self.initial()
        p = os.path.join(self.root, "a", "expected.json")
        write(p, '{"checks":[{"expected":999}]}\n')
        new = gc.scan(self.root)
        write(os.path.join(self.root, gc.MANIFEST), gc.render(new))  # файл и манифест подогнаны вручную
        code, out, _ = self.check()
        self.assertEqual(code, 1)
        self.assertIn("не относится к текущему манифесту", out)

    def test_journal_entry_without_a_reason_or_missing_journal_is_refused(self):
        self.initial()
        j = os.path.join(self.root, gc.CHANGES)
        text = read(j)
        write(j, re.sub(r"^- Причина: .*\n", "", text, flags=re.M))
        code, out, _ = self.check()
        self.assertEqual(code, 1)
        self.assertIn("нет причины", out)
        os.remove(j)
        code, out, _ = self.check()
        self.assertEqual(code, 1)
        self.assertIn("нет ни одной записи", out)

    def test_update_without_changes_adds_no_entry(self):
        self.initial()
        before = read(os.path.join(self.root, gc.CHANGES))
        code, out, _ = self.update()
        self.assertEqual(code, 0)
        self.assertIn("ничего не изменилось", out)
        self.assertEqual(before, read(os.path.join(self.root, gc.CHANGES)))

    def test_update_after_a_hand_edited_manifest_repairs_the_journal(self):
        self.initial()
        write(os.path.join(self.root, gc.MANIFEST), "")
        self.assertEqual(self.check()[0], 1)
        self.assertEqual(self.update()[0], 0)
        self.assertEqual(self.check()[0], 0)

    def test_noise_files_are_ignored_and_bad_manifest_line_is_reported(self):
        self.initial()
        write(os.path.join(self.root, ".DS_Store"), "x")
        write(os.path.join(self.root, "a", ".DS_Store"), "x")
        self.assertEqual(self.check()[0], 0)
        write(os.path.join(self.root, gc.MANIFEST), "не строка манифеста\n")
        code, out, _ = self.check()
        self.assertEqual(code, 1)
        self.assertIn("не разобрана", out)

    def test_a_short_hash_in_the_manifest_is_not_a_manifest_line(self):
        self.initial()
        write(os.path.join(self.root, gc.MANIFEST), "abc123  a/expected.json\n")
        code, out, _ = self.check()
        self.assertEqual(code, 1)
        self.assertIn("не разобрана", out)

    def test_an_entry_without_the_manifest_digest_is_refused(self):
        self.initial()
        j = os.path.join(self.root, gc.CHANGES)
        write(j, re.sub(r"^- Манифест: .*\n", "", read(j), flags=re.M))
        code, out, _ = self.check()
        self.assertEqual(code, 1)
        self.assertIn("не относится к текущему манифесту", out)

    def test_a_journal_with_a_header_only_has_no_entries(self):
        self.initial()
        write(os.path.join(self.root, gc.CHANGES), "# Журнал изменений эталонных сценариев\n\nпока пусто\n")
        code, out, _ = self.check()
        self.assertEqual(code, 1)
        self.assertIn("нет ни одной записи", out)

    def test_the_journal_digest_is_of_the_manifest_file_not_of_its_meaning(self):
        self.initial()
        p = os.path.join(self.root, gc.MANIFEST)
        write(p, read(p) + "\n")  # тот же смысл, другой файл
        code, out, _ = self.check()
        self.assertEqual(code, 1)
        self.assertIn("не относится к текущему манифесту", out)

    def test_update_restores_a_deleted_journal_even_when_the_manifest_is_current(self):
        self.initial()
        os.remove(os.path.join(self.root, gc.CHANGES))
        self.assertEqual(self.check()[0], 1)
        code, _, _ = self.update()
        self.assertEqual(code, 0)
        self.assertEqual(self.check()[0], 0)
        self.assertIn("только журнал", read(os.path.join(self.root, gc.CHANGES)))

    def test_update_without_a_date_uses_today(self):
        write(os.path.join(self.root, "c", "scenario.json"), "{}\n")
        code, _, _ = run(["update", "--root", self.root, "--reason", REASON])
        self.assertEqual(code, 0)
        self.assertIn("## " + __import__("datetime").date.today().isoformat(), read(os.path.join(self.root, gc.CHANGES)))

    def test_range_outside_a_git_repository_is_a_start_error(self):
        self.initial()
        self.assertEqual(self.check("--range", "a..b")[0], 2)

    def test_missing_root_and_empty_root_are_start_errors(self):
        self.assertEqual(run(["check", "--root", os.path.join(self.tmp, "nope")])[0], 2)
        empty = os.path.join(self.tmp, "empty")
        os.makedirs(empty)
        self.assertEqual(run(["update", "--root", empty, "--reason", REASON])[0], 2)

    def test_separate_files_with_equal_content_are_tracked_separately(self):
        write(os.path.join(self.root, "b", "copy.json"), '{"id":"b"}\n')
        self.initial()
        os.remove(os.path.join(self.root, "b", "copy.json"))
        self.assertEqual(self.check()[0], 1)


class RangeCheck(Base):
    """check --range: правка файлов эталонов в диапазоне должна идти вместе с манифестом и журналом."""

    def setUp(self):
        super().setUp()
        self.repo = os.path.join(self.tmp, "repo")
        os.makedirs(os.path.join(self.repo, "backend", "internal", "golden"))
        shutil.move(self.root, os.path.join(self.repo, "backend", "internal", "golden", "scenarios"))
        self.root = os.path.join(self.repo, "backend", "internal", "golden", "scenarios")
        git(self.repo, "init", "-q", "-b", "main")
        git(self.repo, "config", "user.email", "t@example.com")
        git(self.repo, "config", "user.name", "t")
        self.initial()
        write(os.path.join(self.repo, "other.txt"), "x\n")
        self.commit("base")
        git(self.repo, "branch", "base")

    def commit(self, msg):
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "-m", msg)

    def rng(self):
        return self.check("--range", "base..HEAD")

    def test_unrelated_change_and_empty_range_pass(self):
        self.assertEqual(self.rng()[0], 0)
        write(os.path.join(self.repo, "other.txt"), "y\n")
        self.commit("unrelated")
        self.assertEqual(self.rng()[0], 0)

    def test_scenario_change_with_manifest_and_journal_passes(self):
        write(os.path.join(self.root, "a", "expected.json"), "{}\n")
        self.update()
        self.commit("explicit update")
        self.assertEqual(self.rng()[0], 0)

    def test_scenario_change_without_the_journal_in_the_range_is_refused(self):
        p = os.path.join(self.root, "a", "expected.json")
        write(p, "{}\n")
        write(os.path.join(self.root, gc.MANIFEST), gc.render(gc.scan(self.root)))  # манифест подогнан, журнал не тронут
        self.commit("sneaky")
        code, out, _ = self.rng()
        self.assertEqual(code, 1)
        self.assertIn("а CHANGES.md нет", out)

    def test_scenario_change_without_the_manifest_in_the_range_is_refused(self):
        write(os.path.join(self.root, "a", "expected.json"), "{}\n")
        write(os.path.join(self.root, gc.CHANGES), read(os.path.join(self.root, gc.CHANGES)) + "\n")
        self.commit("no manifest")
        code, out, _ = self.rng()
        self.assertEqual(code, 1)
        self.assertIn("а MANIFEST.sha256 нет", out)

    def test_journal_only_change_passes_the_range_but_not_the_content_check(self):
        write(os.path.join(self.root, gc.CHANGES), read(os.path.join(self.root, gc.CHANGES)) + "\nпримечание\n")
        self.commit("journal note")
        self.assertEqual(self.rng()[0], 0)

    def test_bad_range_is_a_start_error(self):
        self.assertEqual(self.check("--range", "no-such-ref..HEAD")[0], 2)


class Prepush(unittest.TestCase):
    """prepush шаг 6 на временном репозитории с каталогом эталонов."""

    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="golden-prepush-")
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.repo = os.path.join(self.tmp, "repo")
        os.makedirs(self.repo)
        git(self.repo, "init", "-q", "-b", "main")
        git(self.repo, "config", "user.email", "t@example.com")
        git(self.repo, "config", "user.name", "t")
        write(os.path.join(self.repo, "readme.txt"), "x\n")
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "-m", "init")
        git(self.repo, "branch", "base")
        self.root = os.path.join(self.repo, "backend", "internal", "golden", "scenarios")
        write(os.path.join(self.root, "a", "scenario.json"), "{}\n")
        self.assertEqual(quiet(["update", "--root", self.root, "--reason", "первый набор для проверки prepush"]), 0)
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "-m", "scenarios")

    def prepush(self, extra_env=None):
        env = dict(os.environ, PREPUSH_REPO=self.repo, PREPUSH_BASE="base", PREPUSH_SECRETSCAN="/nonexistent")
        env.update(extra_env or {})
        return subprocess.run(["bash", os.path.join(HERE, "prepush"), "--no-fetch"], capture_output=True, text=True, env=env)

    def step6(self, r):
        return r.stdout.split("[6]")[1] if "[6]" in r.stdout else ""

    def test_clean_range_passes_step_six(self):
        r = self.prepush()
        self.assertIn("манифест и журнал сходятся", self.step6(r))
        self.assertNotIn("эталоны: код", r.stdout)

    def test_a_sneaky_edit_blocks_the_push(self):
        write(os.path.join(self.root, "a", "scenario.json"), '{"changed":1}\n')
        write(os.path.join(self.root, gc.MANIFEST), gc.render(gc.scan(self.root)))
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "-m", "edit")
        r = self.prepush()
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn("эталоны: код 1", r.stdout)
        self.assertIn("НЕЛЬЗЯ ПУШИТЬ", r.stdout)

    def test_an_explicit_update_passes(self):
        write(os.path.join(self.root, "a", "scenario.json"), '{"changed":1}\n')
        quiet(["update", "--root", self.root, "--reason", "принято явно, причина записана"])
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "-m", "edit")
        self.assertNotIn("эталоны: код", self.prepush().stdout)

    def test_repo_without_scenarios_skips_the_step(self):
        shutil.rmtree(os.path.join(self.repo, "backend"))
        git(self.repo, "add", "-A")
        git(self.repo, "commit", "-q", "-m", "drop")
        self.assertIn("пропущено", self.step6(self.prepush()))

    def test_missing_checker_blocks_the_push(self):
        r = self.prepush({"PREPUSH_GOLDEN": "/nonexistent/golden_check.py"})
        self.assertEqual(r.returncode, 1, r.stdout)
        self.assertIn("эталоны не проверены", r.stdout)


class RealRepository(unittest.TestCase):
    def test_real_scenarios_are_protected_and_consistent(self):
        code, out, err = run(["check"])
        self.assertEqual(code, 0, out + err)

    def test_checker_is_wired_into_ci_prepush_and_ci_local(self):
        ci = read(os.path.join(ROOT, ".github", "workflows", "ci.yml"))
        job = ci.split("flutter-analyze:")[1].split("flutter-test:")[0]
        self.assertIn("python3 scripts/golden_check.py check", job)
        self.assertTrue('golden_check.py" check' in read(os.path.join(HERE, "ci_local")), "ci_local не вызывает охрану эталонов")
        prepush = read(os.path.join(HERE, "prepush"))
        self.assertTrue("golden_check.py" in prepush and "--range" in prepush, "prepush не вызывает охрану эталонов по диапазону")

    def test_every_scenario_file_is_listed_in_the_manifest(self):
        listed = gc.read_manifest(gc.DEFAULT_ROOT)
        self.assertEqual(sorted(listed), sorted(gc.scan(gc.DEFAULT_ROOT)))
        self.assertTrue(any(p.endswith("/expected.json") for p in listed))


if __name__ == "__main__":
    unittest.main()
