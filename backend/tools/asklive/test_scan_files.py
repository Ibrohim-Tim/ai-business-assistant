# Проверки scan_files.py на выдуманных значениях (настоящие ключи не используются):
#   python3 -m unittest discover -s backend/tools/asklive -p 'test_*.py'
import os
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
TOOL = os.path.join(HERE, 'scan_files.py')
FAKE_KEY = 'fake-llm-key-0123456789abcdef'
FAKE_PROJECT = 'b1gfakefolder12345'


class ScanFiles(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.env = os.path.join(self.dir, '.env')
        with open(self.env, 'w', encoding='utf-8') as f:
            f.write('LLM_API_KEY=%s\nLLM_PROJECT=%s\nLLM_MODEL=aliceai-llm\nPORT=8080\n' % (FAKE_KEY, FAKE_PROJECT))

    def run_tool(self, text):
        path = os.path.join(self.dir, 'out.txt')
        with open(path, 'w', encoding='utf-8') as f:
            f.write(text)
        r = subprocess.run([sys.executable, TOOL, '--env', self.env, path], capture_output=True, text=True)
        return r.returncode, r.stdout + r.stderr

    def test_clean_file_passes(self):
        rc, out = self.run_tool('Долг 35 дней. Модель aliceai-llm ответила.\n')
        self.assertEqual(rc, 0, out)
        self.assertIn('находок нет', out)

    def test_key_is_found_and_never_printed(self):
        rc, out = self.run_tool('что-то %s что-то\n' % FAKE_KEY)
        self.assertEqual(rc, 1)
        self.assertIn('LLM_API_KEY', out)
        self.assertNotIn(FAKE_KEY, out)

    def test_project_and_gpt_prefix_are_found(self):
        rc, out = self.run_tool('model gpt://%s/aliceai-llm\n' % FAKE_PROJECT)
        self.assertEqual(rc, 1)
        self.assertIn('LLM_PROJECT', out)
        self.assertIn('gpt://', out)
        self.assertNotIn(FAKE_PROJECT, out)

    def test_authorization_header_and_tokenlike_are_found(self):
        rc, out = self.run_tool('Authorization: Bearer abc\n' + 'A' * 43 + '\n')
        self.assertEqual(rc, 1)
        self.assertIn('Authorization/Bearer', out)
        self.assertIn('токеноподобное', out)

    def test_nonsecret_env_values_are_not_searched(self):
        rc, out = self.run_tool('порт 8080, модель aliceai-llm\n')
        self.assertEqual(rc, 0, out)

    def test_missing_file_is_an_error(self):
        r = subprocess.run([sys.executable, TOOL, '--env', self.env, os.path.join(self.dir, 'нет.txt')], capture_output=True, text=True)
        self.assertEqual(r.returncode, 2)

    def test_no_arguments_is_an_error(self):
        r = subprocess.run([sys.executable, TOOL], capture_output=True, text=True)
        self.assertEqual(r.returncode, 2)


if __name__ == '__main__':
    unittest.main()
