"""Tests for the beta package script, tools/build-beta.sh (python3 -m unittest discover -s tools).

Intent (the beta trial): every version of the beta is signed with the profile's own key, and no decrypted copy of
that key stays behind. Each test runs the real script in a copy of the checkout, on the author profile, with fake
values and a stand-in sops.
"""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

from private_watch import KEYS

ROOT = Path(__file__).resolve().parent.parent
# Stopped by a signal to the whole group, as by Ctrl-C, with half of the key written.
INTERRUPTED_SOPS = "#!/bin/sh\nprintf half-a-key\nkill -TERM 0\n"


class BuildBeta(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        tmp = Path(tmp.name).resolve()
        self.repo = tmp / "repo"
        for folder in ("tools", "profiles"):
            shutil.copytree(ROOT / folder, self.repo / folder, ignore=shutil.ignore_patterns("__pycache__"))
        (tmp / "values.env").write_text("".join(f"{name}=fake\n" for name in KEYS.values()))
        (tmp / "key.enc").write_text("encrypted")
        (tmp / "bin").mkdir()
        (tmp / "bin/sops").write_text(INTERRUPTED_SOPS)
        (tmp / "bin/sops").chmod(0o755)
        self.env = {**os.environ, "PATH": f"{tmp / 'bin'}:{os.environ['PATH']}", "WTFO_PROFILE": "author",
                    "WTFO_WATCH_ENV": str(tmp / "values.env"), "WTFO_KEY_SOPS_FILE": str(tmp / "key.enc")}
        self.env.pop("WTFO_KEY", None)

    def build(self, **env):
        # Its own process group: the stand-in's signal stops the script and its children, not the tests.
        return subprocess.run(["sh", "tools/build-beta.sh", "1"], cwd=self.repo, env={**self.env, **env},
                              capture_output=True, text=True, timeout=60, start_new_session=True)

    def test_refuses_to_sign_with_another_key(self):
        done = self.build(WTFO_KEY=".keys/test.der")
        self.assertEqual(done.returncode, 1, done.stdout + done.stderr)
        self.assertIn("WTFO_KEY is set to .keys/test.der", done.stderr)

    def test_an_interrupted_decryption_leaves_no_key_behind(self):
        done = self.build()
        self.assertNotEqual(done.returncode, 0, done.stdout + done.stderr)
        self.assertTrue((self.repo / ".keys").is_dir(), done.stdout + done.stderr)   # decryption had started
        self.assertEqual(list((self.repo / ".keys").iterdir()), [])


if __name__ == "__main__":
    unittest.main()
