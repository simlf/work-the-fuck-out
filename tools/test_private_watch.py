"""Tests for the private watch build (python3 -m unittest discover -s tools).

Intent: the private build takes its four values from git-ignored secrets/watch.env, the tracked
built-in defaults stay empty, and the install refuses a build with empty values (WOTF-10).
Fixtures are fake values; no real token or address is used.
"""
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

from private_watch import DEFAULTS, KEYS, PrivateError, defaults_module, read_values, stage

ROOT = Path(__file__).resolve().parent.parent
FAKE = {
    "serverUrl": "https://fake.example.invalid",
    "watchToken": "fake-watch-token",
    "cfAccessId": "fake-access-id",
    "cfAccessSecret": "fake-access-secret",
}


def env_file(folder, lines):
    path = Path(folder) / "watch.env"
    path.write_text("\n".join(lines) + "\n")
    return path


def full_lines(values=FAKE):
    return [f"{KEYS[prop]}={value}" for prop, value in values.items()]


class ReadValues(unittest.TestCase):
    def test_refuses_a_missing_file_without_printing_values(self):
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaises(PrivateError) as ctx:
                read_values(Path(tmp) / "absent.env")
            self.assertIn("does not exist", str(ctx.exception))

    def test_refuses_an_empty_value_and_names_only_the_key(self):
        lines = full_lines()
        lines[3] = f"{KEYS['cfAccessSecret']}="
        with tempfile.TemporaryDirectory() as tmp:
            path = env_file(tmp, lines)
            with self.assertRaises(PrivateError) as ctx:
                read_values(path)
            message = str(ctx.exception)
            self.assertIn(KEYS["cfAccessSecret"], message)
            self.assertNotIn(FAKE["watchToken"], message)

    def test_reads_all_four_values(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertEqual(read_values(env_file(tmp, full_lines())), FAKE)


class Stage(unittest.TestCase):
    def test_writes_the_values_into_the_copy_and_leaves_the_tracked_defaults_empty(self):
        tracked = (ROOT / "watch" / DEFAULTS).read_text()
        with tempfile.TemporaryDirectory() as tmp:
            fake_root = Path(tmp) / "repo"
            (fake_root / "watch" / DEFAULTS.parent).mkdir(parents=True)
            (fake_root / "watch" / DEFAULTS).write_text(tracked)
            (fake_root / "watch" / "monkey.jungle").write_text("project.manifest = manifest.xml\n")
            out = Path(tmp) / "out"
            jungle = stage(fake_root, FAKE, out)
            copied = (out / "watch" / DEFAULTS).read_text()
            for prop, value in FAKE.items():
                self.assertIn(f'key.equals("{prop}")', copied)
                self.assertIn(f'return "{value}";', copied)
            self.assertTrue(jungle.is_file())
            self.assertEqual((fake_root / "watch" / DEFAULTS).read_text(), tracked)

    def test_the_values_are_quoted_so_a_quote_or_backslash_cannot_break_the_literal(self):
        module = defaults_module({"watchToken": 'tok"en\\x'})
        self.assertIn(r'return "tok\"en\\x";', module)

    def test_the_tracked_defaults_hold_no_value(self):
        tracked = (ROOT / "watch" / DEFAULTS).read_text()
        self.assertIn('return "";', tracked)
        for value in FAKE.values():
            self.assertNotIn(value, tracked)


class InstallRefusesEmptyValues(unittest.TestCase):
    def test_install_script_stops_before_any_watch_or_build_step(self):
        lines = full_lines()
        lines[1] = f"{KEYS['watchToken']}="
        with tempfile.TemporaryDirectory() as tmp:
            env = dict(os.environ, WTFO_WATCH_ENV=str(env_file(tmp, lines)))
            result = subprocess.run(["sh", str(ROOT / "tools" / "install-watch.sh")],
                                    capture_output=True, text=True, env=env, timeout=60)
            output = result.stdout + result.stderr
            self.assertNotEqual(result.returncode, 0)
            self.assertIn(KEYS["watchToken"], output)
            self.assertNotIn("Pushing", output)
            self.assertNotIn("no watch answered", output)


if __name__ == "__main__":
    unittest.main()
