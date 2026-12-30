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


def of_project(kind):
    return docker(kind, "ls", "--filter", f"label=com.docker.compose.project={PROJECT}", "--format", "{{.ID}}")


class CompileLeavesNoNetwork(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.addClassCleanup(docker, "compose", "down", "--rmi", "local")
        docker("compose", "build", "--quiet")

    def test_after_a_finished_compile(self):
        done = subprocess.run(COMPILE, cwd=ROOT, env=ENV, capture_output=True, text=True)
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertEqual(of_project("network"), [])

    def test_after_an_interrupted_compile(self):
        for sig in (signal.SIGINT, signal.SIGKILL):
            with self.subTest(sig.name):
                run = subprocess.Popen(COMPILE, cwd=ROOT, env=ENV, start_new_session=True,
                                       stdin=subprocess.DEVNULL, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
                while not of_project("container"):
                    self.assertIsNone(run.poll(), "the compile ended before it could be interrupted")
                    time.sleep(0.1)
                os.killpg(run.pid, sig)
                self.assertNotEqual(run.wait(), 0)
                self.assertEqual(of_project("network"), [])


if __name__ == "__main__":
    unittest.main()
