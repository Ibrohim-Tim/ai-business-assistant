#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Тесты охраны полноты сокращённого CLAUDE.md (scripts/check_claude_md.py): положительные контроли на выдуманных текстах и настоящий репозиторий."""
import contextlib
import io
import os
import shutil
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
import check_claude_md as cm  # noqa: E402

ROOT = os.path.dirname(HERE)
ENV = dict(os.environ, GIT_AUTHOR_NAME="t", GIT_AUTHOR_EMAIL="t@example.invalid", GIT_COMMITTER_NAME="t", GIT_COMMITTER_EMAIL="t@example.invalid")

OLD = "# Заголовок\n\n- правило А\n- правило Б длинное\n- правило В\n"


class Pure(unittest.TestCase):
    def test_everything_in_place(self):
        lost, unmentioned, moved = cm.check(OLD, "# Заголовок\n- правило А\n- коротко про Б (docs/dev/b.md)\n", {"b.md": "- правило Б длинное\n- правило В\n"}, ())
        self.assertEqual((lost, unmentioned, moved), ([], [], []))

    def test_a_dropped_line_is_found(self):
        lost, _, _ = cm.check(OLD, "# Заголовок\n- правило А\n(docs/dev/b.md)\n", {"b.md": "- правило Б длинное\n"}, ())
        self.assertEqual(lost, [(5, "- правило В")])

    def test_a_changed_line_is_not_the_same_line(self):
        lost, _, _ = cm.check(OLD, "# Заголовок\n- правило А\n- правило Б длинное.\n- правило В\n", {}, ())
        self.assertEqual([n for n, _ in lost], [4])

    def test_a_file_that_is_not_mentioned_is_found(self):
        _, unmentioned, _ = cm.check(OLD, OLD, {"b.md": "x", "README.md": "y"}, ())
        self.assertEqual(unmentioned, ["b.md"])

    def test_a_must_stay_line_moved_out_is_found(self):
        _, _, moved = cm.check(OLD, "# Заголовок\n- правило А\n(docs/dev/b.md)\n", {"b.md": "- правило Б длинное\n- правило В\n"}, (3, 4))
        self.assertEqual(moved, [(4, "- правило Б длинное")])


class CommandLine(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="check-claude-md-")
        self.addCleanup(shutil.rmtree, self.tmp, True)
        subprocess.run(["git", "init", "-q", "-b", "main"], cwd=self.tmp, check=True, env=ENV)
        self.put("CLAUDE.md", OLD)
        subprocess.run(["git", "add", "-A"], cwd=self.tmp, check=True, env=ENV)
        subprocess.run(["git", "commit", "-q", "-m", "base"], cwd=self.tmp, check=True, env=ENV)
        self.put("CLAUDE.md", "# Заголовок\n- правило А\n- см. docs/dev/b.md\n")
        self.put("docs/dev/b.md", "- правило Б длинное\n- правило В\n")

    def put(self, rel, text):
        path = os.path.join(self.tmp, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(text)

    def run_main(self, *args):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = cm.main(list(args), root=self.tmp)
        return code, out.getvalue(), err.getvalue()

    def test_ok(self):
        code, out, _ = self.run_main("--base", "HEAD")
        self.assertEqual(code, 0, out)
        self.assertIn("всё на месте", out)

    def test_removing_a_moved_line_fails_with_exit_1(self):
        self.put("docs/dev/b.md", "- правило Б длинное\n")
        code, _, err = self.run_main("--base", "HEAD")
        self.assertEqual(code, 1)
        self.assertIn("ПОТЕРЯНА строка 5", err)

    def test_unknown_revision_is_exit_2(self):
        self.assertEqual(self.run_main("--base", "no-such-rev")[0], 2)


class RealRepository(unittest.TestCase):
    def test_nothing_is_lost_in_the_real_claude_md(self):
        have = subprocess.run(["git", "cat-file", "-e", cm.DEFAULT_BASE + ":CLAUDE.md"], cwd=ROOT, capture_output=True)
        if have.returncode != 0:
            self.skipTest("в этом клоне нет ревизии %s (поверхностный клон): полная проверка идёт в ci_local и у владельца" % cm.DEFAULT_BASE)
        r = subprocess.run([sys.executable, os.path.join(HERE, "check_claude_md.py")], cwd=ROOT, capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_privacy_and_push_rules_are_in_claude_md_itself(self):
        with open(os.path.join(ROOT, "CLAUDE.md"), encoding="utf-8") as fh:
            text = fh.read()
        for phrase in (
            "Данные клиентов хранятся только в РФ (152-ФЗ)",
            "Секреты только через .env, в git не попадают.",
            "Данные одного клиента не должны быть доступны другому",
            "Телефон и почта клиентов и их сотрудников не хранятся",
            "В сообщениях коммитов и описаниях PR не добавлять строки атрибуции",
            "8. Один коммит без `Co-Authored-By` и `Claude-Session`; сообщение показать, ждать ОК, потом пуш.",
            "`docker compose config` без `--quiet` не запускать",
        ):
            self.assertIn(phrase, text)

    def test_claude_md_is_short(self):
        with open(os.path.join(ROOT, "CLAUDE.md"), encoding="utf-8") as fh:
            self.assertLess(len(fh.read().encode("utf-8")), 45000)


if __name__ == "__main__":
    unittest.main()
