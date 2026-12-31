"""Tests for the cleanup of the local servers, backend/lab.sh and backend/e2e.sh (python3 -m unittest discover -s tools).

Intent: once either script has stopped, the tokens file it wrote, backend/.dev.vars, is gone from the checkout. Each
test runs the real script in a copy of backend/, with stand-ins for the commands it calls.
"""
import os
import shutil
import signal
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
STAND_INS = {
    # Keeps a copy of the file the server was given, so a test can tell "removed" from "never written".
    "npx": 'case "$*" in "wrangler dev"*) cp .dev.vars ../given; eval "$SERVER";; esac',
    "curl": "exit 0",
    "python3": "echo 5000",
}


class TokensFileCleanup(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        tmp = Path(tmp.name).resolve()
        self.repo = tmp / "repo"
        (self.repo / "backend").mkdir(parents=True)
        (tmp / "bin").mkdir()
        for script in ("lab.sh", "e2e.sh"):
            shutil.copy(ROOT / "backend" / script, self.repo / "backend")
        for name, body in STAND_INS.items():
            (tmp / "bin" / name).write_text(f"#!/bin/sh\n{body}\n")
            (tmp / "bin" / name).chmod(0o755)
        self.env = {**os.environ, "PATH": f"{tmp / 'bin'}:{os.environ['PATH']}"}

    def start(self, script, server="exec sleep 60"):
        # Its own process group, as in a terminal: Ctrl-C reaches the script and its children, not the tests.
        run = subprocess.Popen(["sh", script], cwd=self.repo / "backend", env={**self.env, "SERVER": server},
                               stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True, start_new_session=True)
        self.addCleanup(run.stdout.close)
        return run

    def assert_removed(self):
        self.assertTrue((self.repo / "given").is_file(), "the server never got its tokens file")
        self.assertFalse((self.repo / "backend/.dev.vars").exists(), "backend/.dev.vars was left behind")

    def test_ctrl_c_on_the_lab_server_removes_it(self):
        run = self.start("lab.sh")
        self.assertIn("lab server ready", run.stdout.readline())
        os.killpg(run.pid, signal.SIGINT)
        run.wait(timeout=30)
        self.assert_removed()

    def test_a_lab_server_that_stops_by_itself_removes_it(self):
        self.start("lab.sh", server="exit 1").wait(timeout=30)
        self.assert_removed()

    def test_the_end_to_end_run_removes_it(self):
        self.assertEqual(self.start("e2e.sh").wait(timeout=30), 0)
        self.assert_removed()


if __name__ == "__main__":
    unittest.main()
