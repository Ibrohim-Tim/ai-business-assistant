"""Проверки run_all.sh по теме симулятора: слой 5 идёт в светлой теме и ещё раз в тёмной (`xcrun simctl ui <id> appearance dark`),
светлая тема возвращается в конце и при прерывании, остальное (файлы симулятора, другие слои) не затрагивается.

Скрипт не запускается: проверяется его текст и синтаксис (`bash -n`).

Запуск: python3 -m unittest discover -s app/integration_test/tools -p 'test_*.py'
"""
import os
import re
import subprocess
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "run_all.sh")


def script_text():
    with open(SCRIPT, encoding="utf-8") as f:
        return f.read()


def code_lines(text):
    """Строки без целиком закомментированных."""
    return "\n".join(l for l in text.splitlines() if not l.strip().startswith("#"))


def function_body(text, name):
    """Тело функции bash от `name() {` до закрывающей скобки в начале строки."""
    m = re.search(r"^%s\(\) \{\n(.*?)^\}" % re.escape(name), text, re.S | re.M)
    assert m, "функция %s не найдена" % name
    return m.group(1)


class AppearanceInRunAll(unittest.TestCase):
    def test_syntax_is_valid(self):
        r = subprocess.run(["bash", "-n", SCRIPT], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr)

    def test_dark_is_set_by_one_command_in_the_layer_function_only(self):
        text = code_lines(script_text())
        sets = re.findall(r'xcrun simctl ui "\$SIM_ID" appearance dark', text)
        self.assertEqual(len(sets), 1, sets)
        self.assertIn('appearance dark', function_body(text, "run_simple_layer"))

    def test_appearance_goes_only_through_simctl_ui_not_through_simulator_files(self):
        text = code_lines(script_text())
        commands = [l for l in text.splitlines() if "simctl" in l and "appearance" in l]
        self.assertGreaterEqual(len(commands), 4, commands)
        for line in commands:
            self.assertIn('xcrun simctl ui "$SIM_ID" appearance', line, line)
        # ни правки plist, ни defaults write, ни прямой записи в каталог симулятора для темы
        self.assertNotRegex(text, r"(?i)defaults\s+write[^\n]*(AppleInterfaceStyle|appearance)")
        self.assertNotRegex(text, r"(?i)(AppleInterfaceStyle|userInterfaceStyle)")
        self.assertNotRegex(text, r"CoreSimulator/Devices[^\n]*appearance")

    def test_dark_pass_runs_only_layer_five_and_after_its_light_pass(self):
        text = code_lines(script_text())
        light = text.index('run_simple_layer 5 "доступность (области нажатия, подписи, контраст)" a11y a11y_test.dart\n')
        dark = text.index('run_simple_layer 5 "доступность (области нажатия, подписи, контраст)" a11y_dark a11y_test.dart dark')
        self.assertLess(light, dark)
        # проход в тёмной теме один, и только при выбранном слое 5
        self.assertEqual(len(re.findall(r"a11y_dark", text.replace("a11y_dark) echo l5dark", ""))), 1)
        line = text[text.rfind("\n", 0, dark) + 1 : text.find("\n", dark)]
        self.assertTrue(line.startswith('[ "$WANT5" = "1" ] &&'), line)
        # другие слои темы не меняют
        for name in ("errors_test.dart", "native_test.dart"):
            call = [l for l in text.splitlines() if name in l and "run_simple_layer" in l]
            self.assertEqual(len(call), 1)
            self.assertNotIn("dark", call[0])
        self.assertLess(dark, text.index('say "Проверки после прогонов"'))

    def test_light_is_set_before_the_layers_and_restored_by_cleanup(self):
        text = code_lines(script_text())
        # основной ход скрипта начинается после определения очистки и ловушек
        main = text[text.index("trap cleanup EXIT"):]
        touched = main.index("APPEARANCE_TOUCHED=1")
        first_light = main.index('xcrun simctl ui "$SIM_ID" appearance light')
        first_dark = main.index("appearance dark")
        first_layer = main.index('say "Слой 1: сквозной')
        self.assertLess(touched, first_light)
        self.assertLess(first_light, first_layer)
        self.assertLess(first_layer, first_dark)
        cleanup = function_body(text, "cleanup")
        self.assertIn("appearance light", cleanup)
        self.assertIn("APPEARANCE_TOUCHED", cleanup)

    def test_cleanup_is_trapped_on_exit_and_on_interrupt(self):
        text = code_lines(script_text())
        self.assertIn("trap cleanup EXIT", text)
        self.assertRegex(text, r"trap 'exit 130' INT TERM")

    def test_the_marker_is_set_before_the_first_change(self):
        main = code_lines(script_text())
        main = main[main.index("trap cleanup EXIT"):]
        self.assertLess(main.index("APPEARANCE_TOUCHED=1"), main.index("appearance light"))
        self.assertLess(main.index("APPEARANCE_TOUCHED=1"), main.index("appearance dark"))

    def test_light_is_restored_right_after_the_dark_pass_and_on_failure_to_switch(self):
        body = function_body(code_lines(script_text()), "run_simple_layer")
        # после run_drive тёмного прохода светлая ставится сразу
        after = body[body.index('run_drive "$3" "$4" a "-" large'):]
        self.assertIn('appearance light', after.split("show_progress")[0])
        # если симулятор не перешёл в dark, возвращается light и проход не запускается
        before = body[: body.index('run_drive "$3" "$4" a "-" large')]
        self.assertIn('appearance light', before)
        self.assertIn("return", before)

    def test_dark_is_checked_by_reading_the_setting_back(self):
        body = function_body(code_lines(script_text()), "run_simple_layer")
        self.assertRegex(body, r'\[ "\$\(xcrun simctl ui "\$SIM_ID" appearance 2>/dev/null\)" != "dark" \]')

    def test_layer_result_is_common_to_both_passes(self):
        body = function_body(code_lines(script_text()), "run_simple_layer")
        self.assertIn('prev_st="$ST5"', body)
        self.assertIn('"светлая и тёмная темы: $ok_text"', body)
        self.assertIn("тёмная тема: ", body)

    def test_layer_label_of_the_dark_pass_keeps_its_logs_apart(self):
        text = code_lines(script_text())
        self.assertIn("a11y_dark) echo l5dark", text)

    def test_header_describes_both_passes(self):
        head = script_text().split("set -u")[0]
        self.assertIn("appearance dark", head)
        self.assertIn("_dark", head)


def function_text(text, name):
    """Функция bash целиком: `name() {` … `}`."""
    return "%s() {\n%s}\n" % (name, function_body(text, name))


def run_layer_five(light_rc, dark_rc, switch="ok"):
    """Прогоняет настоящие `set_result` и `run_simple_layer` из скрипта с заглушками вместо симулятора, сервера и flutter drive.

    switch: ok (тема переключается), fail (команда симулятора завершается с ошибкой), silent (команда «успешна», но тема не меняется).
    Возвращает (ST5, RS5, тема в конце, журнал вызовов). Сам run_all.sh не запускается, симулятора и сети нет.
    """
    text = script_text()
    script = """
set -u
LAUNCH_LAYER=0
T=/nonexistent
REPO=/nonexistent
SIM_ID=SIM
ST5="не выбран"; RS5=""
APPEAR=light
LOG="$(mktemp)"
say() { :; }
revoke_new_tokens() { echo 0; }
stop_server() { :; }
start_server() { return 0; }
show_progress() { :; }
show_failure() { :; }
drive_reason() { echo "причина кода $2"; }
xcrun() {
  echo "xcrun $*" >> "$LOG"
  if [ "$1" = simctl ] && [ "$2" = ui ] && [ "$4" = appearance ]; then
    if [ -z "${5:-}" ]; then echo "$APPEAR"; return 0; fi
    case "SWITCH:$5" in
      fail:dark) return 1 ;;
      silent:dark) return 0 ;;
    esac
    APPEAR="$5"
  fi
  return 0
}
run_drive() {
  echo "run_drive $1 appearance=$APPEAR" >> "$LOG"
  if [ "$1" = a11y ]; then return LIGHT_RC; else return DARK_RC; fi
}
""".replace("SWITCH", switch).replace("LIGHT_RC", str(light_rc)).replace("DARK_RC", str(dark_rc))
    script += function_text(text, "set_result") + function_text(text, "run_simple_layer")
    script += """
run_simple_layer 5 "доступность" a11y a11y_test.dart
run_simple_layer 5 "доступность" a11y_dark a11y_test.dart dark
echo "ST5=$ST5"
echo "RS5=$RS5"
echo "APPEAR_END=$APPEAR"
cat "$LOG"
rm -f "$LOG"
"""
    r = subprocess.run(["bash", "-c", script], capture_output=True, text=True, timeout=30)
    assert r.returncode == 0, r.stderr
    out = r.stdout
    st = re.search(r"^ST5=(.*)$", out, re.M).group(1)
    rs = re.search(r"^RS5=(.*)$", out, re.M).group(1)
    end = re.search(r"^APPEAR_END=(.*)$", out, re.M).group(1)
    return st, rs, end, out


class LayerFiveLogic(unittest.TestCase):
    """Логика двух проходов слоя 5 на настоящем коде функции (заглушки вместо симулятора)."""

    def test_both_passes_pass_the_layer_passes_and_each_pass_runs_in_its_theme(self):
        st, rs, end, out = run_layer_five(0, 0)
        self.assertEqual(st, "прошёл", out)
        self.assertIn("светлая и тёмная темы", rs)
        self.assertIn("run_drive a11y appearance=light", out)
        self.assertIn("run_drive a11y_dark appearance=dark", out)
        self.assertEqual(end, "light", "после тёмного прохода тема снова светлая")

    def test_dark_pass_fails_the_layer_fails_and_light_is_restored(self):
        st, rs, end, out = run_layer_five(0, 1)
        self.assertEqual(st, "УПАЛ", out)
        self.assertIn("тёмная тема", rs)
        self.assertEqual(end, "light")

    def test_light_pass_fails_the_layer_fails_even_if_dark_passes(self):
        st, rs, end, out = run_layer_five(1, 0)
        self.assertEqual(st, "УПАЛ", out)
        self.assertIn("run_drive a11y_dark appearance=dark", out, "тёмный проход идёт и после упавшего светлого")
        self.assertEqual(end, "light")

    def test_both_fail_the_layer_fails_and_keeps_both_reasons(self):
        st, rs, end, out = run_layer_five(1, 1)
        self.assertEqual(st, "УПАЛ", out)
        self.assertIn("причина кода 1", rs)
        self.assertIn("тёмная тема", rs)
        self.assertEqual(end, "light")

    def test_simulator_refuses_dark_the_pass_is_not_run_and_the_layer_fails(self):
        st, rs, end, out = run_layer_five(0, 0, switch="fail")
        self.assertEqual(st, "УПАЛ", out)
        self.assertNotIn("run_drive a11y_dark", out)
        self.assertIn("appearance dark", rs)
        self.assertEqual(end, "light")

    def test_dark_that_did_not_apply_is_caught_by_reading_back(self):
        st, rs, end, out = run_layer_five(0, 0, switch="silent")
        self.assertEqual(st, "УПАЛ", out)
        self.assertNotIn("run_drive a11y_dark", out, "в светлой теме тёмный проход ничего бы не доказал")
        self.assertEqual(end, "light")

    def test_the_light_pass_alone_does_not_touch_the_theme_to_dark(self):
        st, rs, end, out = run_layer_five(0, 0)
        first_dark = out.index("appearance dark")
        self.assertLess(out.index("run_drive a11y appearance=light"), first_dark)


if __name__ == "__main__":
    unittest.main()
