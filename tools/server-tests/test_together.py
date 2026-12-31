"""The lab server and the end-to-end suite side by side (mise run test:together).

Intent: starting `mise run test:e2e` beside a running `mise run lab-server` leaves the lab server running, as
backend/e2e.sh says the two can run together. Both tasks are the real ones, in this checkout.
"""
import os
import signal
import socket
import subprocess
import tempfile
import unittest
import urllib.request
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


class LabServerBesideEndToEnd(unittest.TestCase):
    def test_the_lab_server_still_answers_after_an_end_to_end_run(self):
        with socket.socket() as s:
            s.bind(("127.0.0.1", 0))
            port = s.getsockname()[1]
        log = tempfile.NamedTemporaryFile("w+")
        self.addCleanup(log.close)
        # Its own process group, so that stopping it reaches mise, the script and wrangler.
        lab = subprocess.Popen(["mise", "run", "lab-server"], cwd=ROOT, env={**os.environ, "LAB_PORT": str(port)},
                               stdout=log, stderr=subprocess.STDOUT, start_new_session=True)
        self.addCleanup(self.stop, lab)
        self.wait_until_ready(lab, log)

        e2e = subprocess.run(["mise", "run", "test:e2e"], cwd=ROOT, capture_output=True, text=True, timeout=180)

        self.assertEqual(e2e.returncode, 0, e2e.stdout + e2e.stderr)
        self.assertIsNone(lab.poll(), "the lab server stopped:\n" + Path(log.name).read_text())
        request = urllib.request.Request(f"http://127.0.0.1:{port}/v1/context",
                                         headers={"Authorization": "Bearer e2e-agent"})
        with urllib.request.urlopen(request, timeout=30) as answer:
            self.assertEqual(answer.status, 200)

    def wait_until_ready(self, lab, log):
        # The script prints this line once the server answers and is seeded.
        for _ in range(180):
            if "lab server ready" in Path(log.name).read_text():
                return
            try:
                lab.wait(timeout=1)
                break
            except subprocess.TimeoutExpired:
                pass
        self.fail("the lab server never got ready:\n" + Path(log.name).read_text())

    def stop(self, lab):
        try:
            os.killpg(lab.pid, signal.SIGINT)
        except ProcessLookupError:
            return
        lab.wait(timeout=30)


if __name__ == "__main__":
    unittest.main()
