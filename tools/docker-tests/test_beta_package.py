"""A real beta package, compiled in Docker (mise run test:docker).

Intent (the beta trial): the package sent to Garmin holds no server address and no token, and is checked for them
before the upload.
"""
import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import private_watch  # noqa: E402

# Values of the shape of the real ones; what the staged copy compiles in is what the check must find.
VALUES = {
    "serverUrl": "https://wtfo.marker-host.example",
    "watchToken": "marker-watch-token-3f9c1a",
    "cfAccessId": "marker-access-id.access",
    "cfAccessSecret": "marker-access-secret-b7d2",
}
ENV = {**os.environ, "WTFO_PROFILE": "author", "WTFO_KEY": ".keys/test.der"}


def run(*command, env=ENV):
    return subprocess.run(command, cwd=ROOT, env=env, capture_output=True, text=True)


def ok(*command, env=ENV):
    done = run(*command, env=env)
    if done.returncode:
        raise AssertionError(f"{command}: {done.stdout}{done.stderr}")


class BetaPackage(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.addClassCleanup(ok, "python3", "tools/build_program.py")   # the generated files of an ordinary build again
        ok("python3", "tools/build_program.py", env={**ENV, "WTFO_BETA": "1"})
        ok("tools/make-key.sh", "--test")
        private_watch.stage(ROOT, VALUES, ROOT / "build" / "beta-marker")
        for jungle, out in (("watch/monkey.jungle", "build/beta-clean.iq"),
                            ("build/beta-marker/watch/monkey.jungle", "build/beta-marker.iq")):
            ok("tools/ciq.sh", jungle, out, "-e", "-r")
        work = tempfile.TemporaryDirectory()
        cls.addClassCleanup(work.cleanup)
        cls.values_file = Path(work.name) / "watch.env"
        cls.values_file.write_text("".join(f"{private_watch.KEYS[k]}={v}\n" for k, v in VALUES.items()))

    def check(self, package):
        return run("python3", "tools/check_beta_package.py", package, env={**ENV, "WTFO_WATCH_ENV": str(self.values_file)})

    def test_the_package_built_from_the_tracked_sources_passes(self):
        done = self.check("build/beta-clean.iq")
        self.assertEqual(done.returncode, 0, done.stdout + done.stderr)

    def test_a_package_with_the_values_compiled_in_is_refused_without_printing_them(self):
        done = self.check("build/beta-marker.iq")
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        for name in private_watch.KEYS.values():
            self.assertIn(f"holds {name}", done.stderr)
        for value in VALUES.values():
            self.assertNotIn(value, done.stdout + done.stderr)


if __name__ == "__main__":
    unittest.main()
