# -*- coding: utf-8 -*-
"""Проверки first_name.py: правила имени те же, что у backend (NormalizeFirstName); значение нигде не печатается, кроме stdout при
успехе. Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "first_name.py")
sys.path.insert(0, HERE)
import first_name  # noqa: E402

# Те же случаи, что в backend/internal/models/first_name_test.go (выдуманные имена).
VALID = [
    ("Алексей", "Алексей"),
    ("Анна-Мария", "Анна-Мария"),
    ("О'Нил", "О'Нил"),
    ("О\u2019Нил", "О\u2019Нил"),
    ("Zoë", "Zoë"),
    ("Мухаммад", "Мухаммад"),
    (" Иван  ", "Иван"),
    ("Анна   Мария", "Анна Мария"),
    ("иван", "Иван"),
    ("zoë", "Zoë"),
    ("李", "李"),
    ("Jose\u0301", "Jose\u0301"),
    ("Я", "Я"),
    ("я" * 40, "Я" + "я" * 39),
    ("Анна" + " " * 50 + "Мария", "Анна Мария"),
]
INVALID = [
    "", "   ", "123", "Иван1", "Иван\U0001f600", "\U0001f600", "Иван\u202e", "\u202aИван", "Ив\u2066ан", "Ив\u2069ан",
    "Ив\u200bан", "Ив\u200dан", "Иван\u200b", "\ufeffИван", "Ив\x01ан", "Ив\tан", "Ив\nан", "Ив\u00a0ан", "<script>",
    "Иван&", 'Ив"ан', "Иван/Петр", "Иван\\Петр", "Иван, Петр", "Иван.", "Иван$", "-Иван", "'Иван", "-", "\u0301Иван",
    "Ив\u3164ан", "Ив\ufe0fан", "Ив\u034fан", "Ив\ufffdан", "я" * 41,
]


class Normalize(unittest.TestCase):
    def test_valid_table(self):
        for raw, want in VALID:
            self.assertEqual(first_name.normalize_first_name(raw), want, repr(raw))

    def test_invalid_table(self):
        for raw in INVALID:
            self.assertIsNone(first_name.normalize_first_name(raw), repr(raw))

    def test_length_is_in_characters_not_bytes(self):
        self.assertIsNotNone(first_name.normalize_first_name("я" * 40))  # 80 байт
        self.assertIsNone(first_name.normalize_first_name("я" * 41))

    def test_result_is_idempotent(self):
        for raw in (" иван  ", "анна-мария", "Zoë"):
            once = first_name.normalize_first_name(raw)
            self.assertEqual(first_name.normalize_first_name(once), once)


class Cli(unittest.TestCase):
    def env_file(self, *lines):
        d = tempfile.mkdtemp(prefix="first_name_cli_")
        self.addCleanup(__import__("shutil").rmtree, d, True)
        path = os.path.join(d, "demo_client.env")
        with open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        return path

    def run_cli(self, path):
        return subprocess.run([sys.executable, SCRIPT, "get", path], capture_output=True, text=True, timeout=30)

    def test_valid_name_is_printed_normalized_and_nothing_else(self):
        r = self.run_cli(self.env_file("DEMO_CLIENT_ID=x", "DEMO_FIRST_NAME=  алексей "))
        self.assertEqual((r.returncode, r.stdout, r.stderr), (0, "Алексей", ""))

    def test_quoted_values_are_unquoted_like_godotenv(self):
        for raw in ('"Алексей"', "'Алексей'"):
            r = self.run_cli(self.env_file("DEMO_FIRST_NAME=" + raw))
            self.assertEqual((r.returncode, r.stdout), (0, "Алексей"), raw)

    def test_not_set_prints_nothing_and_returns_1(self):
        for lines in ([], ["DEMO_CLIENT_ID=x"], ["# DEMO_FIRST_NAME=Имя"], ["DEMO_FIRST_NAME="], ["DEMO_FIRST_NAME=   "]):
            r = self.run_cli(self.env_file(*lines))
            self.assertEqual((r.returncode, r.stdout, r.stderr), (1, "", ""), lines)

    def test_missing_file_means_not_set(self):
        r = self.run_cli("/nonexistent/demo_client.env")
        self.assertEqual((r.returncode, r.stdout), (1, ""))

    def test_bad_name_returns_6_with_a_message_without_the_value(self):
        for raw in ("Секретное1", "<Секретное>", "Секретное; rm -rf /", "Секретное$(id)", "я" * 41):
            r = self.run_cli(self.env_file("DEMO_FIRST_NAME=" + raw))
            self.assertEqual(r.returncode, 6, raw)
            self.assertEqual(r.stdout, "")
            self.assertIn("DEMO_FIRST_NAME", r.stderr)
            self.assertNotIn("Секретное", r.stderr)
            self.assertNotIn(raw, r.stderr)

    def test_usage(self):
        r = subprocess.run([sys.executable, SCRIPT], capture_output=True, text=True, timeout=30)
        self.assertEqual(r.returncode, 2)


if __name__ == "__main__":
    unittest.main()
