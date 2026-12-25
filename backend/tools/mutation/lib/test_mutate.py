# -*- coding: utf-8 -*-
"""Тесты единого раннера мутаций (mutate.py) на выдуманных проектах во временных каталогах: ни Go-модуль, ни Flutter-приложение
репозитория не трогаются. Запуск: python3 -m unittest discover -s backend/tools/mutation/lib -p 'test_*.py'"""
import fcntl
import io
import json
import os
import shutil
import signal
import subprocess
import sys
import tempfile
import time
import unittest
from unittest import mock

HERE = os.path.dirname(os.path.abspath(__file__))
MUT = os.path.abspath(os.path.join(HERE, ".."))
sys.path.insert(0, MUT)
sys.path.insert(0, HERE)
import gocache  # noqa: E402
import mutate  # noqa: E402
import export_spec  # noqa: E402

# Окружение, которое не должно утекать из внешнего запуска в проверяемые команды.
CLEAN_ENV = {k: v for k, v in os.environ.items() if not k.startswith(("GO", "TEST_DATABASE", "CI_LOCAL"))}


def slurp(path):
    with open(path, encoding="utf-8") as fh:
        return fh.read()


def spit(path, body):
    with open(path, "w", encoding="utf-8") as fh:
        fh.write(body)


def git(cwd, *args):
    subprocess.run(["git", "-c", "user.name=t", "-c", "user.email=t@example.invalid", *args], cwd=cwd, check=True,
                   capture_output=True)


def make_repo(files, ignore=""):
    root = tempfile.mkdtemp(prefix="mutate-test-repo-")
    git(root, "init", "-q")
    if ignore:
        files = dict(files, **{".gitignore": ignore})
    for rel, body in files.items():
        path = os.path.join(root, rel)
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with open(path, "w", encoding="utf-8") as fh:
            fh.write(body)
    git(root, "add", "-A")
    git(root, "commit", "-q", "-m", "init")
    return root


def spec_of(root, **kw):
    spec = {"name": "demo", "title": "Демо", "lang": "python", "cwd": ".", "test": "python3 test_calc.py", "mutants": []}
    spec.update(kw)
    path = os.path.join(root, "spec.json")
    with open(path, "w", encoding="utf-8") as fh:
        json.dump(spec, fh, ensure_ascii=False)
    return path


def edit(old, new, count=1):
    return {"old": old, "new": new, "count": count}


def mutant(mid, file, old, new, **kw):
    m = {"id": mid, "title": "мутант " + mid, "file": file, "edits": [edit(old, new)]}
    m.update(kw)
    return m


PY_FILES = {
    "calc.py": "def add(a, b):\n    return a + b\n\n\ndef twice(a):\n    return add(a, a)\n",
    "test_calc.py": "from calc import add, twice\nassert add(2, 3) == 5\nassert twice(4) == 8\n",
}


class Collect:
    def __init__(self):
        self.lines = []

    def __call__(self, msg=""):
        self.lines.append(msg)

    @property
    def text(self):
        return "\n".join(self.lines)


def run(root, spec_path, only=None, **kw):
    spec = mutate.load_spec(spec_path)
    log = Collect()
    code, results = mutate.run_group(spec, root, only, log=log, **kw)
    return code, results, log


class TempCase(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.mkdtemp(prefix="mutate-test-tmp-")
        self.addCleanup(shutil.rmtree, self.tmp, ignore_errors=True)
        self.cache_dir = os.path.join(self.tmp, "gocache-of-the-test")
        patcher = mock.patch.dict(os.environ, {"MUTATION_GOCACHE_DIR": self.cache_dir})
        patcher.start()
        self.addCleanup(patcher.stop)
        self.repos = []

    def repo(self, files, **kw):
        root = make_repo(files, **kw)
        self.addCleanup(shutil.rmtree, root, ignore_errors=True)
        return root

    def leftovers(self):
        return [d for d in os.listdir(self.tmp) if d.startswith("mutate-")]


class SpecValidation(unittest.TestCase):
    def good(self):
        return {"name": "g", "lang": "go", "test": "go test ./...", "mutants": [
            {"id": "A1", "file": "x.go", "edits": [{"old": "a", "new": "b"}]}]}

    def fails(self, mutate_fn, text):
        raw = self.good()
        mutate_fn(raw)
        with self.assertRaises(mutate.SpecError) as cm:
            mutate.normalize_spec(raw)
        self.assertIn(text, str(cm.exception))

    def test_good_spec_gets_go_defaults(self):
        spec = mutate.normalize_spec(self.good())
        self.assertEqual(spec["build"], "go vet ./...")
        self.assertEqual(spec["kill"], "go")
        self.assertEqual(spec["mutants"][0]["edits"][0]["count"], 1)

    def test_presets_per_language(self):
        for lang, build, kill in (("dart", "dart analyze --no-fatal-warnings {file}", "exit"), ("bash", "bash -n {file}", "exit"),
                                  ("python", None, "exit"), ("generic", None, "exit")):
            raw = self.good()
            raw["lang"] = lang
            spec = mutate.normalize_spec(raw)
            self.assertEqual(spec["kill"], kill)
            if build:
                self.assertEqual(spec["build"], build)
        raw = self.good()
        raw["lang"] = "python"
        self.assertIn("ast.parse", mutate.normalize_spec(raw)["build"])

    def test_presets_say_what_is_copied_beyond_git(self):
        go = mutate.normalize_spec(self.good())
        self.assertEqual((go["link"], go["extra"]), (["backend/.env"], []))
        raw = self.good()
        raw["lang"] = "dart"
        dart = mutate.normalize_spec(raw)
        self.assertEqual(dart["link"], [])
        self.assertIn("app/.dart_tool/package_config.json", dart["extra"])
        self.assertNotIn("app/.dart_tool", dart["extra"])  # каталог целиком весит гигабайты
        raw["extra"], raw["link"] = ["x"], []
        own = mutate.normalize_spec(raw)
        self.assertEqual((own["extra"], own["link"]), (["x"], []))

    def test_rejections(self):
        self.fails(lambda r: r.update(lang="rust"), "неизвестный язык")
        self.fails(lambda r: r.pop("name"), "нет имени")
        self.fails(lambda r: r.update(test=" "), "нет команды тестов")
        self.fails(lambda r: r.update(mutants=[]), "нет мутантов")
        self.fails(lambda r: r.update(cwd="../x"), "cwd")
        self.fails(lambda r: r.update(cwd="/abs"), "cwd")
        self.fails(lambda r: r.update(kill="maybe"), "kill")
        self.fails(lambda r: r["mutants"][0].update(id="a b"), "id")
        self.fails(lambda r: r["mutants"][0].update(id=""), "id")
        self.fails(lambda r: r["mutants"].append(dict(r["mutants"][0])), "дважды")
        self.fails(lambda r: r["mutants"][0].update(file="../x.go"), "file")
        self.fails(lambda r: r["mutants"][0].update(file="/etc/x"), "file")
        self.fails(lambda r: r["mutants"][0].update(edits=[]), "нет правок")
        self.fails(lambda r: r["mutants"][0].update(edits=[{"old": "", "new": "b"}]), "old")
        self.fails(lambda r: r["mutants"][0].update(edits=[{"old": "a", "new": "a"}]), "ничего не меняет")
        self.fails(lambda r: r["mutants"][0].update(edits=[{"old": "a", "new": "b", "count": 0}]), "count")
        self.fails(lambda r: r["mutants"][0].update(equivalent="  "), "equivalent")

    def test_unreadable_file_is_a_spec_error(self):
        with self.assertRaises(mutate.SpecError):
            mutate.load_spec("/nonexistent/spec.json")


class Templates(unittest.TestCase):
    def test_count_is_checked_after_previous_edits(self):
        edits = [edit("a", "b"), edit("b", "c", 2)]
        self.assertEqual(mutate.apply_edits("a b", edits), "c c")
        with self.assertRaises(mutate.SpecError):
            mutate.apply_edits("a x", edits)  # после первой правки «b» один, а не два

    def test_wrong_count_is_reported_with_both_numbers(self):
        with self.assertRaises(mutate.SpecError) as cm:
            mutate.apply_edits("aa", [edit("a", "b")], "M1")
        self.assertIn("найден 2 раз, ожидалось 1", str(cm.exception))
        self.assertIn("M1", str(cm.exception))

    def test_all_occurrences_are_replaced_when_count_is_more_than_one(self):
        self.assertEqual(mutate.apply_edits("x x x", [edit("x", "y", 3)]), "y y y")


class RunPython(TempCase):
    def project(self):
        root = self.repo(PY_FILES)
        self.root = root
        return root

    def test_killed_survived_equivalent_and_invalid(self):
        root = self.project()
        path = spec_of(root, mutants=[
            mutant("K1", "calc.py", "a + b", "a - b"),
            mutant("E1", "calc.py", "a + b", "b + a", equivalent="сложение коммутативно"),
            mutant("S1", "calc.py", "return add(a, a)", "return add(a, a) + 0 * a"),
            mutant("I1", "calc.py", "a + b", "a +"),
        ])
        code, results, log = run(root, path, tmp_base=self.tmp)
        final = {r["id"]: r["final"] for r in results}
        self.assertEqual(final, {"K1": "убит", "E1": "эквивалент", "S1": "выжил", "I1": "не компилируется"})
        self.assertEqual(code, 1)  # S1 выжил без объяснения
        self.assertIn("ВЫЖИЛ — РАЗОБРАТЬ", log.text)
        self.assertIn("сложение коммутативно", log.text)

    def test_exit_zero_when_everything_is_killed_or_explained(self):
        root = self.project()
        path = spec_of(root, mutants=[mutant("K1", "calc.py", "a + b", "a - b"),
                                      mutant("E1", "calc.py", "a + b", "b + a", equivalent="коммутативность")])
        code, results, _ = run(root, path, tmp_base=self.tmp)
        self.assertEqual(code, 0)
        self.assertEqual([r["final"] for r in results], ["убит", "эквивалент"])

    def test_invalid_mutants_do_not_fail_the_run(self):
        root = self.project()
        path = spec_of(root, mutants=[mutant("I1", "calc.py", "a + b", "a +")])
        code, results, _ = run(root, path, tmp_base=self.tmp)
        self.assertEqual((code, results[0]["final"]), (0, "не компилируется"))

    def test_working_tree_is_never_touched_and_copy_is_removed(self):
        root = self.project()
        before = slurp(os.path.join(root, "calc.py"))
        path = spec_of(root, mutants=[mutant("K1", "calc.py", "a + b", "a - b")])
        run(root, path, tmp_base=self.tmp)
        self.assertEqual(slurp(os.path.join(root, "calc.py")), before)
        self.assertEqual(self.leftovers(), [])
        self.assertEqual(subprocess.run(["git", "status", "--short"], cwd=root, capture_output=True, text=True).stdout.strip(),
                         "?? spec.json")

    def test_signal_handlers_are_restored_after_the_run(self):
        root = self.project()
        path = spec_of(root, mutants=[mutant("K1", "calc.py", "a + b", "a - b")])
        before = (signal.getsignal(signal.SIGINT), signal.getsignal(signal.SIGTERM))
        run(root, path, tmp_base=self.tmp)
        self.assertEqual((signal.getsignal(signal.SIGINT), signal.getsignal(signal.SIGTERM)), before)

    def test_templates_of_mutants_outside_only_are_not_checked(self):
        root = self.project()
        path = spec_of(root, mutants=[mutant("K1", "calc.py", "a + b", "a - b"), mutant("K2", "calc.py", "нет такого", "x")])
        mutate.check_templates(mutate.load_spec(path), root, {"K1"})
        with self.assertRaises(mutate.SpecError):
            mutate.check_templates(mutate.load_spec(path), root, None)

    def test_keep_leaves_the_copy(self):
        root = self.project()
        path = spec_of(root, mutants=[mutant("K1", "calc.py", "a + b", "a - b")])
        run(root, path, tmp_base=self.tmp, keep=True)
        self.assertEqual(len(self.leftovers()), 1)

    def test_each_mutant_starts_from_the_original_text(self):
        root = self.project()
        # второй мутант опирается на исходный текст: если бы первый остался в файле, «a + b» не нашлось бы
        path = spec_of(root, mutants=[mutant("K1", "calc.py", "a + b", "a - b"), mutant("K2", "calc.py", "a + b", "a * b")])
        code, results, _ = run(root, path, tmp_base=self.tmp)
        self.assertEqual([r["final"] for r in results], ["убит", "убит"])

    def test_baseline_red_stops_before_any_mutant(self):
        root = self.repo(dict(PY_FILES, **{"test_calc.py": "raise SystemExit(1)\n"}))
        path = spec_of(root, mutants=[mutant("K1", "calc.py", "a + b", "a - b")])
        code, results, log = run(root, path, tmp_base=self.tmp)
        self.assertEqual((code, results), (1, []))
        self.assertIn("базовые тесты красные", log.text)

    def test_declared_equivalent_that_gets_killed_is_stale(self):
        root = self.project()
        path = spec_of(root, mutants=[mutant("E1", "calc.py", "a + b", "a - b", equivalent="ошибочная запись")])
        code, results, log = run(root, path, tmp_base=self.tmp)
        self.assertEqual(code, 1)
        self.assertTrue(results[0]["stale"])
        self.assertIn("ПЕРЕСМОТРЕТЬ", log.text)

    def test_a_mutated_file_is_restored_before_the_next_mutant_of_another_file(self):
        # K1 убит и оставил бы calc.py испорченным; U1 живёт в файле, который тесты не читают, и обязан выжить
        root = self.repo(dict(PY_FILES, **{"unused.py": "X = 1\n"}))
        self.root = root
        path = spec_of(root, mutants=[mutant("K1", "calc.py", "a + b", "a - b"), mutant("U1", "unused.py", "X = 1", "X = 2")])
        _, results, _ = run(root, path, tmp_base=self.tmp)
        self.assertEqual({r["id"]: r["final"] for r in results}, {"K1": "убит", "U1": "выжил"})

    def test_commands_run_without_python_bytecode(self):
        # мутант той же длины в ту же секунду иначе подхватил бы прежний .pyc: переменная обязана стоять у каждой команды
        root = self.project()
        path = spec_of(root, test='test "$PYTHONDONTWRITEBYTECODE" = 1 && python3 test_calc.py',
                       mutants=[mutant("K1", "calc.py", "a + b", "a - b")])
        with mock.patch.dict(os.environ):
            os.environ.pop("PYTHONDONTWRITEBYTECODE", None)  # переменную обязан поставить сам раннер, а не унаследовать
            code, results, log = run(root, path, tmp_base=self.tmp)
        self.assertEqual(code, 0, log.text)
        self.assertEqual([r["final"] for r in results], ["убит"])

    def test_a_command_that_writes_into_the_real_tree_is_an_error(self):
        # команда знает абсолютный путь и пишет мимо копии: рабочее дерево не должно измениться, иначе код 1 и сообщение
        root = self.project()
        cmd = "if grep -q 'a - b' calc.py; then echo '# written' >> %s/calc.py; exit 1; fi; python3 test_calc.py" % root
        path = spec_of(root, test=cmd, mutants=[mutant("K1", "calc.py", "a + b", "a - b")])
        code, results, log = run(root, path, tmp_base=self.tmp)
        self.assertEqual(code, 1)
        self.assertIn("файлы рабочего дерева изменились", log.text)
        self.assertEqual([r["final"] for r in results], ["убит"], 'мутант убит, но прогон всё равно ошибочный')

    def test_per_mutant_test_overrides_the_group_command(self):
        root = self.project()
        path = spec_of(root, test="true", mutants=[mutant("K1", "calc.py", "a + b", "a - b", test="python3 test_calc.py"),
                                                   mutant("S1", "calc.py", "a + b", "a - b")])
        code, results, _ = run(root, path, tmp_base=self.tmp)
        self.assertEqual({r["id"]: r["final"] for r in results}, {"K1": "убит", "S1": "выжил"})

    def test_only_runs_the_chosen_mutants(self):
        root = self.project()
        path = spec_of(root, mutants=[mutant("K1", "calc.py", "a + b", "a - b"), mutant("K2", "calc.py", "a + b", "a * b")])
        _, results, _ = run(root, path, only={"K2"}, tmp_base=self.tmp)
        self.assertEqual([r["id"] for r in results], ["K2"])

    def test_timeout_is_not_counted_as_killed(self):
        root = self.repo({"slow.py": "SLOW = False\n", "t.sh": "grep -q 'SLOW = True' slow.py && sleep 30; exit 0\n"})
        path = spec_of(root, test="bash t.sh", timeout=1, mutants=[mutant("T1", "slow.py", "SLOW = False", "SLOW = True")])
        t0 = time.time()
        code, results, _ = run(root, path, tmp_base=self.tmp)
        self.assertLess(time.time() - t0, 20)
        self.assertEqual((code, results[0]["final"]), (1, "таймаут"))

    def test_the_command_runs_in_cwd_of_the_spec(self):
        root = self.repo({"sub/calc.py": PY_FILES["calc.py"], "sub/test_calc.py": PY_FILES["test_calc.py"]})
        path = spec_of(root, cwd="sub", mutants=[mutant("K1", "sub/calc.py", "a + b", "a - b")])
        _, results, _ = run(root, path, tmp_base=self.tmp)
        self.assertEqual(results[0]["final"], "убит")


class PersistentGoCache(TempCase):
    """Прогон идёт с постоянным отдельным кэшем сборки Go ограниченного размера; общий кэш и окружение вызывающего не меняются."""

    PROBE = {"probe.py": "import os, sys\nwith open(sys.argv[1], 'w') as f:\n    f.write(os.environ.get('GOCACHE', ''))\n"}
    # каждый запуск тестов кладёт в кэш 30 КиБ (лимит в тестах ниже 21 КиБ): так видно, когда и сколько подрезано
    BULKY = {"probe.py": "import os, sys\nwith open(sys.argv[1], 'w') as f:\n    f.write(os.environ.get('GOCACHE', ''))\n"
                         "d = os.path.join(os.environ['GOCACHE'], 'ab')\nos.makedirs(d, exist_ok=True)\n"
                         "import time\nwith open(os.path.join(d, 'f%d' % (time.time() * 1000000)), 'wb') as f:\n    f.write(b'x' * 30000)\n"}
    TINY_LIMIT = "0.00002"  # ГиБ, около 21 КиБ

    def go(self, extra_env=None, probe=None, mutants=1, **kw):
        root = self.repo(dict(PY_FILES, **(probe or self.PROBE)))
        self.root = root
        seen = os.path.join(self.tmp, "seen.txt")
        spec_path = spec_of(root, test="python3 probe.py %s && python3 test_calc.py" % seen,
                            mutants=[mutant("K%d" % i, "calc.py", "a + b", "a - b") for i in range(1, mutants + 1)])
        env = dict(os.environ)
        env.pop("GOCACHE", None)
        env.pop("MUTATION_KEEP_GOCACHE", None)
        env.update(extra_env or {})
        with mock.patch.dict(os.environ, env, clear=True):
            code, results, log = run(root, spec_path, tmp_base=self.tmp, **kw)
            after = os.environ.get("GOCACHE")
        return code, results, log, slurp(seen) if os.path.exists(seen) else None, after

    def cache_files(self):
        return [os.path.join(d, n) for d, _, names in os.walk(self.cache_dir) for n in names if n != ".lock"]

    def trimmed_lines(self, log):
        return [l for l in log.lines if l.startswith("кэш сборки Go:") and "→" in l]

    def test_the_command_sees_the_persistent_cache_and_it_stays_after_the_run(self):
        code, results, log, seen, after = self.go()
        self.assertEqual(seen, self.cache_dir)
        self.assertTrue(os.path.isdir(self.cache_dir))
        self.assertEqual(oct(os.stat(self.cache_dir).st_mode & 0o777), "0o700")
        self.assertIsNone(after, "окружение вызывающего восстановлено")

    def test_the_cache_is_kept_between_runs(self):
        self.go(probe=self.BULKY)
        first = set(self.cache_files())
        self.go(probe=self.BULKY)
        self.assertTrue(first and first <= set(self.cache_files()), "второй прогон не стирает кэш первого")

    def test_the_cache_is_trimmed_to_the_limit_at_the_end(self):
        self.go(probe=self.BULKY, mutants=1, extra_env={"MUTATION_GOCACHE_MAX_GB": self.TINY_LIMIT})
        self.assertLessEqual(sum(os.path.getsize(f) for f in self.cache_files()), 21474)

    def test_the_cache_is_checked_every_few_mutants_not_only_at_the_end(self):
        with mock.patch.object(mutate, "TRIM_EVERY", 1):
            code, results, log, seen, after = self.go(probe=self.BULKY, mutants=3, extra_env={"MUTATION_GOCACHE_MAX_GB": self.TINY_LIMIT})
        self.assertEqual(len(self.trimmed_lines(log)), 3, log.text)
        position = [i for i, l in enumerate(log.lines) if "→" in l]
        last_result = max(i for i, l in enumerate(log.lines) if l.startswith(("УБИТ", "ВЫЖИЛ")))
        self.assertLess(position[0], last_result, "первая подрезка до последнего мутанта")

    def test_the_interval_counts_mutants_and_the_end_trim_still_runs(self):
        with mock.patch.object(mutate, "TRIM_EVERY", 2):
            code, results, log, seen, after = self.go(probe=self.BULKY, mutants=3, extra_env={"MUTATION_GOCACHE_MAX_GB": self.TINY_LIMIT})
        lines = [i for i, l in enumerate(log.lines) if "→" in l]
        self.assertEqual(len(lines), 2, log.text)
        done = [i for i, l in enumerate(log.lines) if l.startswith(("УБИТ", "ВЫЖИЛ"))]
        self.assertEqual(sum(1 for i in lines if i < done[-1]), 1, "в середине прогона одна подрезка, после второго мутанта")
        self.assertGreater(lines[0], done[1])
        self.assertLess(lines[0], done[2])

    def test_a_cache_under_the_limit_is_left_alone_and_nothing_is_logged(self):
        code, results, log, seen, after = self.go(probe=self.BULKY, extra_env={"MUTATION_GOCACHE_MAX_GB": "1"})
        self.assertEqual(self.trimmed_lines(log), [])
        self.assertGreaterEqual(len(self.cache_files()), 1)

    def test_a_cache_over_the_limit_is_trimmed_before_the_baseline_starts(self):
        os.makedirs(os.path.join(self.cache_dir, "ab"))
        for i in range(3):
            path = os.path.join(self.cache_dir, "ab", "old%d" % i)
            spit(path, "x" * 30000)
            os.utime(path, (1000 + i, 1000 + i))
        code, results, log, seen, after = self.go(extra_env={"MUTATION_GOCACHE_MAX_GB": self.TINY_LIMIT})
        first = [i for i, l in enumerate(log.lines) if "→" in l]
        start = [i for i, l in enumerate(log.lines) if l.startswith("копия рабочего дерева")]
        self.assertEqual(len(first), 1, log.text)
        self.assertLess(first[0], start[0], "подрезка до копии рабочего дерева и базового прогона")

    def test_a_failing_trim_is_reported_and_the_run_goes_on(self):
        with mock.patch.object(gocache.Guard, "trim", side_effect=OSError(5, "ошибка диска")):
            code, results, log, seen, after = self.go()
        self.assertEqual(code, 0)
        self.assertIn("подрезка не удалась", log.text)
        self.assertEqual([r["final"] for r in results], ["убит"])

    def test_the_trim_interval_does_not_break_a_run_with_the_keep_flag(self):
        with mock.patch.object(mutate, "TRIM_EVERY", 1):
            code, results, log, seen, after = self.go(mutants=2, extra_env={"MUTATION_KEEP_GOCACHE": "1"})
        self.assertEqual((code, len(results)), (0, 2))

    def test_the_cache_is_trimmed_when_the_run_stops_on_a_red_baseline(self):
        root = self.repo(dict(PY_FILES, **{"test_calc.py": "import os\nfrom pathlib import Path\nd = Path(os.environ['GOCACHE']) / 'cd'\n"
                                                              "d.mkdir(exist_ok=True)\n(d / 'big').write_bytes(b'x' * 30000)\nassert False\n"}))
        spec_path = spec_of(root, mutants=[mutant("K1", "calc.py", "a + b", "a - b")])
        env = {k: v for k, v in os.environ.items() if k not in ("GOCACHE", "MUTATION_KEEP_GOCACHE")}
        env["MUTATION_GOCACHE_MAX_GB"] = self.TINY_LIMIT
        with mock.patch.dict(os.environ, env, clear=True):
            code, results, log = run(root, spec_path, tmp_base=self.tmp)
        self.assertEqual(code, 1)
        self.assertEqual(self.cache_files(), [])

    def test_the_lock_is_released_after_the_run(self):
        self.go()
        with gocache.held(self.cache_dir, 1) as g:
            fd = os.open(os.path.join(self.cache_dir, ".lock"), os.O_RDWR)
            self.addCleanup(os.close, fd)
            g.close()
            fcntl.flock(fd, fcntl.LOCK_EX | fcntl.LOCK_NB)

    def test_another_run_using_the_cache_defers_the_trim_and_nothing_is_deleted(self):
        other = gocache.Guard(self.cache_dir, 10)
        self.addCleanup(other.close)
        code, results, log, seen, after = self.go(probe=self.BULKY, extra_env={"MUTATION_GOCACHE_MAX_GB": self.TINY_LIMIT})
        self.assertIn("подрезка пропущена", log.text)
        self.assertGreaterEqual(len(self.cache_files()), 1)

    def test_the_callers_cache_is_put_back(self):
        code, results, log, seen, after = self.go(extra_env={"GOCACHE": "/nonexistent/shared-cache"})
        self.assertEqual(after, "/nonexistent/shared-cache")
        self.assertEqual(seen, self.cache_dir)

    def test_the_keep_flag_leaves_the_environment_alone_and_creates_nothing(self):
        code, results, log, seen, after = self.go(extra_env={"MUTATION_KEEP_GOCACHE": "1", "GOCACHE": "/nonexistent/shared-cache"})
        self.assertEqual(seen, "/nonexistent/shared-cache")
        self.assertFalse(os.path.exists(self.cache_dir))

    def test_a_cache_dir_that_cannot_be_prepared_stops_the_run_instead_of_using_the_shared_cache(self):
        blocker = os.path.join(self.tmp, "file")
        spit(blocker, "x")
        code, results, log, seen, after = self.go(extra_env={"MUTATION_GOCACHE_DIR": os.path.join(blocker, "cache")})
        self.assertEqual((code, results, seen), (2, [], None))
        self.assertIn("не подготовлен", log.text)

    def test_a_wrong_limit_stops_the_run(self):
        code, results, log, seen, after = self.go(extra_env={"MUTATION_GOCACHE_MAX_GB": "много"})
        self.assertEqual((code, results, seen), (2, [], None))
        self.assertIn("MUTATION_GOCACHE_MAX_GB", log.text)


class Criteria(TempCase):
    def generic(self, test, kill):
        root = self.repo({"f.txt": "one\n"})
        path = spec_of(root, lang="generic", kill=kill, test="grep -q one f.txt || (%s)" % test,
                       mutants=[mutant("M1", "f.txt", "one", "two")])
        return run(root, path, tmp_base=self.tmp)

    def test_go_criterion_needs_a_fail_line(self):
        _, results, _ = self.generic("echo '--- FAIL: TestX (0.00s)'; exit 1", "go")
        self.assertEqual(results[0]["final"], "убит")
        self.assertEqual(results[0]["detail"], "--- FAIL: TestX (0.00s)")

    def test_go_criterion_accepts_a_panic_line(self):
        _, results, _ = self.generic("echo 'panic: boom'; exit 2", "go")
        self.assertEqual(results[0]["final"], "убит")

    def test_go_criterion_ignores_a_bare_nonzero_exit(self):
        _, results, _ = self.generic("echo 'build failed'; exit 1", "go")
        self.assertEqual(results[0]["final"], "выжил")

    def test_go_criterion_ignores_a_fail_line_with_exit_zero(self):
        _, results, _ = self.generic("echo '--- FAIL: TestX'; exit 0", "go")
        self.assertEqual(results[0]["final"], "выжил")

    def test_go_criterion_ignores_an_indented_fail_line(self):
        _, results, _ = self.generic("echo '    --- FAIL: TestX/sub'; exit 1", "go")
        self.assertEqual(results[0]["final"], "выжил")

    def test_exit_criterion_reports_the_first_failure_line_not_the_last(self):
        _, results, _ = self.generic("echo 'шум'; echo '❌ file.dart: проверка'; echo '... and 4 more'; exit 1", "exit")
        self.assertEqual(results[0]["detail"], "❌ file.dart: проверка")

    def test_exit_criterion_takes_any_nonzero_exit(self):
        _, results, _ = self.generic("echo 'bad'; exit 3", "exit")
        self.assertEqual((results[0]["final"], results[0]["detail"]), ("убит", "bad"))


class CopyLayout(TempCase):
    def test_untracked_files_are_copied_and_ignored_ones_are_not(self):
        root = self.repo({"a.txt": "a\n"}, ignore="secret.txt\nbuild/\n")
        for rel, body in (("new.txt", "n\n"), ("secret.txt", "s\n"), ("build/x.o", "o\n")):
            os.makedirs(os.path.dirname(os.path.join(root, rel)) or root, exist_ok=True)
            spit(os.path.join(root, rel), body)
        path = spec_of(root, lang="generic", test="test -f new.txt && test ! -e secret.txt && test ! -e build/x.o",
                       mutants=[mutant("M1", "a.txt", "a", "b")])
        code, results, log = run(root, path, tmp_base=self.tmp)
        self.assertNotIn("базовые тесты красные", log.text)
        self.assertEqual(results[0]["final"], "выжил")

    def test_link_and_extra(self):
        root = self.repo({"a.txt": "a\n"}, ignore="backend/.env\napp/.dart_tool/\n")
        os.makedirs(os.path.join(root, "backend"))
        spit(os.path.join(root, "backend", ".env"), "K=v\n")
        os.makedirs(os.path.join(root, "app", ".dart_tool"))
        spit(os.path.join(root, "app", ".dart_tool", "package_config.json"), "{}\n")
        spit(os.path.join(root, "app", ".dart_tool", "big.bin"), "x" * 10)
        path = spec_of(root, lang="generic", link=["backend/.env"], extra=["app/.dart_tool/package_config.json"],
                       test="test -L backend/.env && test -f app/.dart_tool/package_config.json && test ! -e app/.dart_tool/big.bin",
                       mutants=[mutant("M1", "a.txt", "a", "b")])
        code, results, log = run(root, path, tmp_base=self.tmp)
        self.assertNotIn("базовые тесты красные", log.text)

    def test_missing_link_source_is_skipped(self):
        root = self.repo({"a.txt": "a\n"})
        path = spec_of(root, lang="generic", link=["backend/.env"], test="true", mutants=[mutant("M1", "a.txt", "a", "b")])
        code, results, _ = run(root, path, tmp_base=self.tmp)
        self.assertEqual(results[0]["final"], "выжил")


class RunBash(TempCase):
    FILES = {"greet.sh": "#!/bin/bash\nname=\"$1\"\necho \"hello, $name\"\n",
             "test_greet.sh": "#!/bin/bash\n[ \"$(bash greet.sh bob)\" = 'hello, bob' ] || exit 1\n"}

    def test_bash_killed_and_syntax_error(self):
        root = self.repo(self.FILES)
        path = spec_of(root, lang="bash", test="bash test_greet.sh", mutants=[
            mutant("K1", "greet.sh", "hello, ", "bye, "),
            mutant("I1", "greet.sh", 'echo "hello, $name"', 'echo "hello, $name'),
        ])
        _, results, _ = run(root, path, tmp_base=self.tmp)
        self.assertEqual([r["final"] for r in results], ["убит", "не компилируется"])


@unittest.skipUnless(shutil.which("go"), "нет go")
class RunGo(TempCase):
    FILES = {
        "go.mod": "module demo\n\ngo 1.21\n",
        "calc.go": "package demo\n\nfunc Add(a, b int) int { return a + b }\n",
        "calc_test.go": "package demo\n\nimport \"testing\"\n\nfunc TestAdd(t *testing.T) {\n\tif Add(2, 3) != 5 {\n\t\tt.Fatal(\"bad\")\n\t}\n}\n",
    }

    def test_go_group(self):
        root = self.repo(self.FILES)
        path = spec_of(root, lang="go", test="go test ./... -count=1", mutants=[
            mutant("K1", "calc.go", "a + b", "a - b"),
            mutant("I1", "calc.go", "a + b", "a +"),
            mutant("E1", "calc.go", "a + b", "b + a", equivalent="коммутативность"),
        ])
        env = dict(os.environ)
        os.environ.update({"GOFLAGS": "-mod=mod", "GOPROXY": "off", "GOWORK": "off"})
        try:
            code, results, log = run(root, path, tmp_base=self.tmp)
        finally:
            os.environ.clear()
            os.environ.update(env)
        self.assertEqual([r["final"] for r in results], ["убит", "не компилируется", "эквивалент"], log.text)
        self.assertEqual(code, 0)
        self.assertIn("--- FAIL: TestAdd", log.text)


@unittest.skipUnless(shutil.which("dart"), "нет dart")
class RunDart(TempCase):
    FILES = {
        "lib/calc.dart": "int add(int a, int b) => a + b;\n",
        "test_calc.dart": "import 'lib/calc.dart';\n\nvoid main() {\n  assert(add(2, 3) == 5);\n}\n",
    }

    def test_dart_group(self):
        root = self.repo(self.FILES)
        path = spec_of(root, lang="dart", cwd=".", extra=[], test="dart --enable-asserts test_calc.dart", mutants=[
            mutant("K1", "lib/calc.dart", "a + b", "a - b"),
            mutant("I1", "lib/calc.dart", "a + b;", "a + ;"),
            mutant("E1", "lib/calc.dart", "a + b", "b + a", equivalent="коммутативность"),
        ])
        code, results, log = run(root, path, tmp_base=self.tmp)
        self.assertEqual([r["final"] for r in results], ["убит", "не компилируется", "эквивалент"], log.text)
        self.assertEqual(code, 0)


class RecordJournal(TempCase):
    def journal(self, text="# Журнал\n\nстарая запись.\n"):
        root = self.repo({"backend/tools/mutation/equivalents.md": text})
        return root

    def results(self, *finals):
        out = []
        for i, f in enumerate(finals):
            out.append({"id": "M%d" % (i + 1), "title": "т", "file": "f.go", "final": f, "equivalent": "причина %d" % (i + 1), "detail": ""})
        return out

    def spec(self):
        return mutate.normalize_spec({"name": "grp", "title": "Группа", "lang": "go", "test": "t", "mutants": [
            {"id": "M1", "file": "f.go", "edits": [{"old": "a", "new": "b"}]}]})

    def test_appends_a_section_with_counts_and_equivalent_reasons(self):
        root = self.journal()
        path = mutate.record(self.spec(), self.results("убит", "эквивалент", "не компилируется"), root, "2026-12-19")
        text = slurp(path)
        self.assertTrue(text.startswith("# Журнал\n\nстарая запись.\n"))
        self.assertIn("<!-- mutate:grp 2026-12-19 -->", text)
        self.assertIn("Go 3 (убито 1, не компилируются 1, эквивалентов 1)", text)
        self.assertIn("Эквиваленты (1): **M2** `f.go`: причина 2.", text)
        self.assertNotIn("Не разобраны", text)

    def test_unexplained_survivors_are_listed_and_never_called_equivalents(self):
        root = self.journal()
        results = self.results("убит", "выжил")
        results[1]["equivalent"] = None
        path = mutate.record(self.spec(), results, root, "2026-12-19")
        text = slurp(path)
        self.assertIn("выжило без объяснения 1", text)
        self.assertIn("Не разобраны (1): **M2**", text)
        self.assertNotIn("Эквиваленты (", text)

    def test_the_same_day_replaces_the_block_and_another_day_appends(self):
        root = self.journal()
        mutate.record(self.spec(), self.results("убит"), root, "2026-12-19")
        mutate.record(self.spec(), self.results("убит", "убит"), root, "2026-12-19")
        text = slurp(os.path.join(root, mutate.EQUIVALENTS_REL))
        self.assertEqual(text.count("<!-- mutate:grp 2026-12-19 -->"), 1)
        self.assertIn("Go 2 (убито 2)", text)
        self.assertNotIn("Go 1 (убито 1)", text)
        mutate.record(self.spec(), self.results("убит"), root, "2026-12-20")
        text = slurp(os.path.join(root, mutate.EQUIVALENTS_REL))
        self.assertEqual(text.count("<!-- mutate:grp"), 2)
        self.assertTrue(text.startswith("# Журнал\n\nстарая запись.\n"))

    def test_replacing_a_block_keeps_what_follows(self):
        root = self.journal()
        mutate.record(self.spec(), self.results("убит"), root, "2026-12-19")
        path = os.path.join(root, mutate.EQUIVALENTS_REL)
        with open(path, "a", encoding="utf-8") as fh:
            fh.write("\nпозднейшая запись.\n")
        mutate.record(self.spec(), self.results("убит", "убит"), root, "2026-12-19")
        text = slurp(path)
        self.assertIn("позднейшая запись.", text)
        self.assertIn("Go 2 (убито 2)", text)

    def test_missing_journal_is_a_spec_error(self):
        root = self.repo({"x": "x\n"})
        with self.assertRaises(mutate.SpecError):
            mutate.record(self.spec(), self.results("убит"), root, "2026-12-19")


class CommandLine(TempCase):
    def cli(self, *args, env=None):
        full = dict(CLEAN_ENV, TMPDIR=self.tmp)
        full.update(env or {})
        return subprocess.run([sys.executable, os.path.join(MUT, "mutate.py"), *args], capture_output=True, text=True, env=full,
                              timeout=120)

    def project(self, mutants):
        root = self.repo(PY_FILES)
        return root, spec_of(root, mutants=mutants)

    def test_dry_run_checks_templates_and_runs_nothing(self):
        root, path = self.project([mutant("K1", "calc.py", "a + b", "a - b")])
        out = self.cli(path, "--dry")
        self.assertEqual(out.returncode, 0, out.stderr)
        self.assertIn("шаблоны найдены: 1", out.stdout)
        self.assertEqual(self.leftovers(), [])

    def test_missing_template_is_exit_2_before_anything_runs(self):
        root, path = self.project([mutant("K1", "calc.py", "a + b", "a - b"), mutant("K2", "calc.py", "нет такого", "x")])
        out = self.cli(path)
        self.assertEqual(out.returncode, 2)
        self.assertIn("K2", out.stderr)
        self.assertEqual(self.leftovers(), [])
        self.assertNotIn("копия рабочего дерева", out.stdout)

    def test_missing_file_is_exit_2(self):
        root, path = self.project([mutant("K1", "nope.py", "a", "b")])
        self.assertEqual(self.cli(path).returncode, 2)

    def test_unknown_only_id_is_exit_2(self):
        root, path = self.project([mutant("K1", "calc.py", "a + b", "a - b")])
        out = self.cli(path, "--only", "K9")
        self.assertEqual(out.returncode, 2)
        self.assertIn("K9", out.stderr)

    def test_list_prints_ids(self):
        root, path = self.project([mutant("K1", "calc.py", "a + b", "a - b")])
        out = self.cli(path, "--list")
        self.assertEqual((out.returncode, out.stdout.strip()), (0, "K1 мутант K1"))

    def test_record_writes_the_journal_only_for_a_full_run(self):
        root = self.repo(dict(PY_FILES, **{"backend/tools/mutation/equivalents.md": "# Журнал\n"}))
        path = spec_of(root, mutants=[mutant("K1", "calc.py", "a + b", "a - b"), mutant("K2", "calc.py", "a + b", "a * b")])
        out = self.cli(path, "--only", "K1", "--record")
        self.assertIn("журнал не дописан", out.stdout)
        self.assertEqual(slurp(os.path.join(root, mutate.EQUIVALENTS_REL)), "# Журнал\n")
        out = self.cli(path, "--record")
        self.assertEqual(out.returncode, 0, out.stdout + out.stderr)
        self.assertIn("<!-- mutate:demo ", slurp(os.path.join(root, mutate.EQUIVALENTS_REL)))

    def test_ctrl_c_leaves_the_tree_clean_and_removes_the_copy(self):
        root = self.repo({"slow.py": "SLOW = False\n", "t.sh": "grep -q 'SLOW = True' slow.py && sleep 60; exit 0\n"})
        path = spec_of(root, test="bash t.sh", mutants=[mutant("T1", "slow.py", "SLOW = False", "SLOW = True")])
        env = dict(CLEAN_ENV, TMPDIR=self.tmp)
        proc = subprocess.Popen([sys.executable, os.path.join(MUT, "mutate.py"), path], stdout=subprocess.PIPE, text=True, env=env)
        deadline = time.time() + 30
        started = False
        while time.time() < deadline:
            if proc.stdout.readline().startswith("копия рабочего дерева"):
                started = True
                break
        self.assertTrue(started)
        time.sleep(2)  # мутант уже идёт: тест спит
        proc.send_signal(signal.SIGINT)
        out, _ = proc.communicate(timeout=30)
        self.assertEqual(proc.returncode, 130)
        self.assertIn("рабочее дерево не менялось", out)
        self.assertEqual(self.leftovers(), [])
        self.assertEqual(slurp(os.path.join(root, "slow.py")), "SLOW = False\n")


class GroupsAreInSync(unittest.TestCase):
    """Файл описания и группа-источник не расходятся: перенос не теряет и не меняет мутантов."""

    def exported(self, name, **kw):
        repo_root = os.path.abspath(os.path.join(MUT, "..", "..", ".."))
        ns = export_spec.load_group(name)
        return export_spec.build(ns, repo_root, kw.get("file"))

    def committed(self, name):
        with open(os.path.join(MUT, "specs", "%s.json" % name), encoding="utf-8") as fh:
            return json.load(fh)["mutants"]

    def test_listen_spec_equals_the_group(self):
        self.assertEqual(self.exported("listen"), self.committed("listen"))

    def test_tplonly_spec_equals_the_group(self):
        self.assertEqual(self.exported("tplonly", file="backend/internal/insights/text.go"), self.committed("tplonly"))

    def test_templates_of_committed_specs_are_found_in_the_tree(self):
        root = os.path.abspath(os.path.join(MUT, "..", "..", ".."))
        for name in ("listen", "tplonly"):
            mutate.check_templates(mutate.load_spec(os.path.join(MUT, "specs", "%s.json" % name)), root)

    def test_exporter_rejects_a_three_string_record_without_file(self):
        ns = {"M": [("T1 имя", "а", "б")]}
        with self.assertRaises(SystemExit):
            export_spec.build(ns, "/", None)


KV_DSN = "host=127.0.0.1 user=tester password=SYNTHETIC-pw dbname=shared_test port=5432 sslmode=disable"


class FakeAdmin:
    """Подмена администратора базы: запоминает SQL, ничего не запускает."""

    def __init__(self, fail_create=False, fail_drop=False):
        self.sql = []
        self.fail_create = fail_create
        self.fail_drop = fail_drop

    def __call__(self, sql):
        self.sql.append(sql)
        if self.fail_create and sql.startswith("CREATE"):
            return 1, "ERROR: нет прав"
        if self.fail_drop and sql.startswith("DROP"):
            return 1, "ERROR: база занята"
        return 0, ""


class IsolatedDatabase(TempCase):
    """Мутанты моделей меняют схему базы, в которую ходят тесты: такая группа ("isolated_db") гоняет их во временной базе, общая тестовая
    база не затрагивается ни в нормальном прогоне, ни при падении, ни при невозможности создать базу."""

    PROBE = {"calc.py": "def f():\n    return 1\n",
             "test_calc.py": "import os, sys\nfrom calc import f\nassert f() == 1\nopen(os.environ['PROBE_OUT'], 'a').write(os.environ.get('TEST_DATABASE_URL', '-') + '\\n')\n"}

    def setUp(self):
        super().setUp()
        self.out = os.path.join(self.tmp, "probe.txt")
        patches = [mock.patch.dict(os.environ, {"TEST_DATABASE_URL": KV_DSN, "PROBE_OUT": self.out}),
                   mock.patch.object(mutate, "db_admin", FakeAdmin())]
        self.admin = FakeAdmin()
        patches[1] = mock.patch.object(mutate, "db_admin", self.admin)
        for p_ in patches:
            p_.start()
            self.addCleanup(p_.stop)

    def run_spec(self, isolated, mutants=None, **kw):
        root = self.repo(self.PROBE)
        spec = spec_of(root, isolated_db=isolated, mutants=mutants or [mutant("M1", "calc.py", "return 1", "return 1  # безвредно")], **kw)
        return run(root, spec, tmp_base=self.tmp)

    def seen(self):
        with open(self.out, encoding="utf-8") as fh:
            return fh.read().splitlines()

    def test_dsn_rewriting_replaces_only_the_database_name(self):
        out = mutate.scratch_dsn(KV_DSN, "mut_00112233_test")
        self.assertEqual(out, KV_DSN.replace("dbname=shared_test", "dbname=mut_00112233_test"))
        url = mutate.scratch_dsn("postgres://u:p@127.0.0.1:5432/shared_test?sslmode=disable", "mut_00112233_test")
        self.assertEqual(url, "postgres://u:p@127.0.0.1:5432/mut_00112233_test?sslmode=disable")
        with self.assertRaises(mutate.SpecError):
            mutate.scratch_dsn("host=h user=u", "x_test")

    def test_tests_run_in_a_scratch_database_and_it_is_dropped(self):
        code, results, log = self.run_spec(True)
        self.assertEqual(code, 1, log.text)  # выживший мутант: код 1
        self.assertEqual([r["final"] for r in results], [mutate.SURVIVED])
        lines = self.seen()
        self.assertGreaterEqual(len(lines), 1)
        for dsn in lines:
            self.assertNotIn("dbname=shared_test", dsn)
            m = __import__("re").search(r"dbname=(mut_[0-9a-f]{8}_test)", dsn)
            self.assertIsNotNone(m, dsn)
        create = [q for q in self.admin.sql if q.startswith("CREATE")]
        drop = [q for q in self.admin.sql if q.startswith("DROP")]
        # проверка перед прогоном, базовый запуск и один мутант: у каждого запуска тестов своя свежая база, и каждая удалена
        self.assertEqual(len(create), 3)
        names = [q.split()[2] for q in create]
        self.assertEqual(len(set(names)), 3, "база должна быть новой на каждый запуск")
        self.assertEqual(drop, ["DROP DATABASE IF EXISTS %s WITH (FORCE)" % n for n in names])
        self.assertTrue(all(q.endswith("OWNER tester") for q in create), create)
        self.assertEqual(len(set(lines)), 2, "базовый запуск и мутант видят разные базы")

    def test_without_the_flag_the_shared_database_is_used_and_nothing_is_created(self):
        code, results, log = self.run_spec(False)
        self.assertEqual(code, 1, log.text)  # выживший мутант: код 1
        self.assertEqual(self.admin.sql, [])
        for dsn in self.seen():
            self.assertEqual(dsn, KV_DSN)

    def test_the_scratch_database_is_dropped_when_the_baseline_fails(self):
        root = self.repo({"calc.py": "def f():\n    return 1\n", "test_calc.py": "assert False\n"})
        spec = spec_of(root, isolated_db=True, mutants=[mutant("M1", "calc.py", "return 1", "return 2")])
        code, results, log = run(root, spec, tmp_base=self.tmp)
        self.assertEqual(code, 1)
        self.assertEqual(len([q for q in self.admin.sql if q.startswith("DROP")]), len([q for q in self.admin.sql if q.startswith("CREATE")]))

    def test_the_scratch_database_is_dropped_on_interrupt(self):
        root = self.repo(self.PROBE)
        spec = spec_of(root, isolated_db=True, mutants=[mutant("M1", "calc.py", "return 1", "return 2")])
        with mock.patch.object(mutate.Runner, "run_mutant", side_effect=KeyboardInterrupt):
            code, results, log = run(root, spec, tmp_base=self.tmp)
        self.assertEqual(code, 130)
        self.assertEqual(len([q for q in self.admin.sql if q.startswith("DROP")]), len([q for q in self.admin.sql if q.startswith("CREATE")]))

    def test_a_failed_creation_stops_the_run_and_never_falls_back_to_the_shared_database(self):
        self.admin.fail_create = True
        code, results, log = self.run_spec(True)
        self.assertEqual(code, 2)
        self.assertEqual(results, [])
        self.assertFalse(os.path.exists(self.out), "тесты не должны были запускаться")
        self.assertEqual([q for q in self.admin.sql if q.startswith("DROP")], [])
        self.assertIn("временная база не создана", log.text)

    def test_a_creation_failure_in_the_middle_aborts_and_never_counts_as_killed(self):
        calls = {"n": 0}
        original = self.admin.__call__

        def flaky(sql):
            if sql.startswith("CREATE"):
                calls["n"] += 1
                if calls["n"] == 3:  # проверка, базовый запуск, затем первый мутант
                    return 1, "ERROR: нет места"
            return original(sql)

        with mock.patch.object(mutate, "db_admin", flaky):
            code, results, log = self.run_spec(True)
        self.assertEqual(code, 2, log.text)
        self.assertEqual([r for r in results if r["final"] == mutate.KILLED], [])
        self.assertIn("временная база не создана", log.text)

    def test_a_failed_drop_is_reported_but_does_not_fail_the_run(self):
        self.admin.fail_drop = True
        code, results, log = self.run_spec(True)
        self.assertEqual(code, 1, log.text)  # выживший мутант: код 1
        self.assertIn("не удалена", log.text)

    def test_missing_test_database_url_stops_the_run(self):
        with mock.patch.dict(os.environ):
            os.environ.pop("TEST_DATABASE_URL")
            root = self.repo(self.PROBE)
            spec = spec_of(root, isolated_db=True, mutants=[mutant("M1", "calc.py", "return 1", "return 2")])
            code, results, log = run(root, spec, tmp_base=self.tmp)
        self.assertEqual(code, 2)
        self.assertEqual(self.admin.sql, [])

    def test_only_our_own_names_are_dropped(self):
        for bad in ("assistant", "assistant_test", "mut_zz_test", "mut_0011223344_test", "mut_00112233_test; DROP", "mut_00112233"):
            self.admin.sql.clear()
            self.assertFalse(mutate.drop_scratch_db(bad, lambda m: None, admin=self.admin), bad)
            self.assertEqual(self.admin.sql, [], bad)

    def test_the_owner_must_be_a_plain_identifier(self):
        evil = KV_DSN.replace("user=tester", "user=x;DROP")
        with mock.patch.dict(os.environ, {"TEST_DATABASE_URL": evil}):
            with self.assertRaises(mutate.SpecError):
                mutate.create_scratch_db("/nonexistent", lambda m: None, admin=self.admin)
        self.assertEqual(self.admin.sql, [])

    def test_every_committed_spec_that_mutates_models_runs_in_a_scratch_database(self):
        specs = os.path.join(MUT, "specs")
        touching = []
        for name in sorted(os.listdir(specs)):
            if not name.endswith(".json"):
                continue
            with open(os.path.join(specs, name), encoding="utf-8") as fh:
                raw = json.load(fh)
            if any("backend/internal/models/" in m.get("file", "") for m in raw.get("mutants", [])):
                touching.append((name, raw.get("isolated_db") is True))
        self.assertIn("real_client_identity.json", [n for n, _ in touching], "охрана ничего не проверяет")
        self.assertEqual([n for n, ok in touching if not ok], [], "группа с мутантами моделей без isolated_db")

    def test_every_committed_spec_that_can_leak_schemas_runs_in_a_scratch_database(self):
        """Мутант «схема не удаляется» (раннер эталонов) или сломанная миграция тестовой базы оставляют мусор в общей базе
        assistant_test: такие группы гоняются во временной базе. Так в ней осталось 13 схем golden_* (2026-12-25)."""
        leaky = ("backend/internal/golden/", "backend/cmd/golden/", "backend/internal/testutil/")
        specs = os.path.join(MUT, "specs")
        touching = []
        for name in sorted(os.listdir(specs)):
            if not name.endswith(".json"):
                continue
            with open(os.path.join(specs, name), encoding="utf-8") as fh:
                raw = json.load(fh)
            if any(m.get("file", "").startswith(leaky) for m in raw.get("mutants", [])):
                touching.append((name, raw.get("isolated_db") is True))
        self.assertTrue({"golden.json", "testutil_migrate.json"} <= {n for n, _ in touching}, "охрана ничего не проверяет")
        self.assertEqual([n for n, ok in touching if not ok], [], "группа без isolated_db")


if __name__ == "__main__":
    unittest.main()
