"""Real compiles in Docker (mise run test:docker).

Intent: a compile leaves no Docker network behind, whether it finishes or is interrupted. Each checkout used to leave
one, until Docker refused new networks to every project on the machine.
"""
import os
import signal
import subprocess
import time
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
# A project of its own: a network an older version left for this checkout would otherwise be reused and counted.
PROJECT = f"wtfo-network-test-{os.getpid()}"
ENV = {**os.environ, "COMPOSE_PROJECT_NAME": PROJECT}
COMPILE = ["tools/ciq.sh", "watch/test.jungle", "build/network-test.prg", "--unit-test"]


def docker(*args):
    return subprocess.run(["docker", *args], cwd=ROOT, env=ENV, check=True, capture_output=True, text=True).stdout.split()


def of_project(kind, *flags):
    return docker(kind, "ls", *flags, "--quiet", "--filter", f"label=com.docker.compose.project={PROJECT}")


class CompileLeavesNoNetwork(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.addClassCleanup(docker, "compose", "down", "--rmi", "local")
        docker("compose", "build", "--quiet")

    def setUp(self):
        self.addCleanup(docker, "compose", "down")

    def wait_until(self, condition, what):
        deadline = time.monotonic() + 60
        while not condition():
            self.assertLess(time.monotonic(), deadline, f"waited a minute for {what}")
            time.sleep(0.05)

    def interrupt_a_compile(self, sig):
        run = subprocess.Popen(COMPILE, cwd=ROOT, env=ENV, start_new_session=True, stdin=subprocess.DEVNULL,
                               stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        self.wait_until(lambda: of_project("container"), "the compile to start")
        os.killpg(run.pid, sig)
        self.assertNotEqual(run.wait(), 0, "the compile finished before the signal")
        # The container outlives the killed command by a few seconds; Docker keeps an image or a network it still uses.
        self.wait_until(lambda: not of_project("container", "--all"), "the interrupted container to go")

    def test_after_a_finished_compile(self):
        done = subprocess.run(COMPILE, cwd=ROOT, env=ENV, capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual(of_project("network"), [])

    def test_after_ctrl_c(self):
        self.interrupt_a_compile(signal.SIGINT)
        self.assertEqual(of_project("network"), [])

    def test_after_a_killed_compile(self):
        self.interrupt_a_compile(signal.SIGKILL)
        self.assertEqual(of_project("network"), [])


if __name__ == "__main__":
    unittest.main()
