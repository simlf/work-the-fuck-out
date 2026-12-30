"""Tests for the copy of the watch's saved data (python3 -m unittest discover -s tools).

Intent: the store on the watch was once emptied around a cable install and nobody noticed for two weeks. So an install
copies the store before it pushes, keeps the copy outside the checkout, and stops when the store is missing or smaller.
Each test runs the real tools/install-watch.sh in a copy of the checkout. Stand-ins: a folder for the watch, with an
`mtp-rs` that prints the lines the real one printed for a Forerunner 965, and no Docker build. File sizes are the ones
read from that watch before (FULL) and after (EMPTIED_THEN_USED) the loss; the bytes are made up.
"""
import os
import shutil
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FULL = {"muscu.DAT": 14456, "muscu.IDX": 4072, "muscu.IMT": 524}
EMPTIED_THEN_USED = {"muscu.DAT": 9144, "muscu.IDX": 3496, "muscu.IMT": 452}

MTP_RS = """#!/usr/bin/env python3
import os, shutil, sys
from pathlib import Path
base = Path(os.environ["FAKE_WATCH"])
args = [a for a in sys.argv[1:] if not a.startswith("--")]
with open(base / "calls.log", "a") as log:
    log.write(" ".join(args[:2]) + "\\n")
if args[0] == "ls":
    folder = base / args[1].lstrip("/")
    if not folder.is_dir():
        sys.exit("error: no MTP device found")
    for n, p in enumerate(sorted(folder.iterdir())):
        print(f"{'DIR ' if p.is_dir() else 'FILE'} {0 if p.is_dir() else p.stat().st_size:>12} handle={16777345 + n} {p.name}")
elif args[0] == "get":
    if os.environ.get("FAKE_GET_FAILS"):
        Path(args[2]).write_bytes(b"cut")
        sys.exit("error: transfer interrupted")
    shutil.copyfile(base / args[1].lstrip("/"), args[2])
elif args[0] == "put":
    shutil.copyfile(args[1], base / args[2].lstrip("/"))
    for name in os.environ.get("FAKE_PUSH_DELETES", "").split():
        (base / "GARMIN/Apps/DATA" / name).unlink()
"""


class InstallTest(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        tmp = Path(tmp.name).resolve()
        self.repo, self.watch, self.copies = tmp / "repo", tmp / "watch", tmp / "copies"
        for folder in ("tools", "profiles", "watch"):
            shutil.copytree(ROOT / folder, self.repo / folder, ignore=shutil.ignore_patterns("__pycache__"))
        self.data = self.watch / "GARMIN/Apps/DATA"
        self.data.mkdir(parents=True)
        (tmp / "values.env").write_text("".join(f"WATCH_{k}=fake\n" for k in ("SERVER_URL", "TOKEN", "CF_ACCESS_ID", "CF_ACCESS_SECRET")))
        self.script(self.repo / "tools/ciq.sh", '#!/bin/sh\nmkdir -p build && echo app > build/muscu.prg\necho built >> "$FAKE_WATCH/calls.log"\n')
        self.script(tmp / "bin/mtp-rs", MTP_RS)
        self.script(tmp / "bin/mise", "#!/bin/sh\n")
        self.script(tmp / "bin/pgrep", "#!/bin/sh\nexit 1\n")
        self.env = {**os.environ, "PATH": f"{tmp / 'bin'}:{os.environ['PATH']}", "WTFO_PROFILE": "author", "FAKE_WATCH": str(self.watch),
                    "WTFO_WATCH_ENV": str(tmp / "values.env"), "WTFO_WATCH_DATA": str(self.copies)}
        self.env.pop("WTFO_ACCEPT_SMALLER_STORE", None)

    def script(self, path, text):
        path.parent.mkdir(exist_ok=True)
        path.write_text(text)
        path.chmod(0o755)

    def put_on_watch(self, sizes):
        for old in self.data.iterdir():
            old.unlink()
        for name, size in sizes.items():
            (self.data / name).write_bytes(name[-1].encode() * size)

    def run_install(self, *args, **env):
        done = subprocess.run(["sh", "tools/install-watch.sh", *args], cwd=self.repo, env={**self.env, **env}, capture_output=True, text=True)
        log = self.watch / "calls.log"
        self.calls = log.read_text().splitlines() if log.exists() else []
        log.unlink(missing_ok=True)
        return done

    def kept(self):
        """One {file name: size} for each copy, oldest first."""
        return [{f.name: f.stat().st_size for f in folder.iterdir()} for folder in sorted((self.copies / "muscu").glob("*"))]

    def assert_not_pushed(self):
        self.assertEqual([c for c in self.calls if c.startswith("put")], [])

    def test_copies_the_store_before_the_push(self):
        self.put_on_watch(FULL)
        done = self.run_install()
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(self.kept(), [FULL])
        pushed = self.calls.index("put build/muscu.prg")
        self.assertEqual([c for c in self.calls[pushed:] if c.startswith("get")], [])

    def test_stops_after_a_push_that_emptied_the_store_and_the_copy_is_still_there(self):
        self.put_on_watch(FULL)
        done = self.run_install(FAKE_PUSH_DELETES="muscu.DAT muscu.IDX muscu.IMT")
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("muscu.DAT is missing from the watch; the copy has 14456 bytes", done.stderr)
        self.assertNotIn("Installed", done.stdout)
        self.assertEqual(self.kept(), [FULL])

    def test_stops_before_the_build_when_the_store_shrank_since_the_last_copy(self):
        self.put_on_watch(FULL)
        self.run_install()
        self.put_on_watch(EMPTIED_THEN_USED)
        for args in ([], ["--check"]):
            with self.subTest(args=args):
                done = self.run_install(*args)
                self.assertNotEqual(done.returncode, 0)
                self.assertIn("muscu.DAT is 9144 bytes on the watch; the copy has 14456", done.stderr)
                self.assertNotIn("built", self.calls)
                self.assert_not_pushed()

    def test_installs_after_a_loss_only_on_the_persons_yes_and_copies_what_is_left(self):
        self.put_on_watch(FULL)
        self.run_install()
        self.put_on_watch(EMPTIED_THEN_USED)
        # Copies are named by the second they were made in: age the first one so that the two never share a name.
        first = next((self.copies / "muscu").iterdir())
        first.rename(first.with_name("2026-12-12T153500Z"))
        done = self.run_install(WTFO_ACCEPT_SMALLER_STORE="1")
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(self.kept(), [FULL, EMPTIED_THEN_USED])
        self.assertEqual(self.run_install("--check").returncode, 0)

    def test_entries_deleted_by_the_app_are_not_a_loss(self):
        self.put_on_watch(FULL)
        self.run_install()
        self.put_on_watch({**FULL, "muscu.IMT": 266})
        self.assertEqual(self.run_install("--check").returncode, 0)

    def test_pushes_nothing_when_the_copy_fails_and_keeps_no_half_copy(self):
        self.put_on_watch(FULL)
        done = self.run_install(FAKE_GET_FAILS="1")
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("nothing was pushed", done.stderr)
        self.assert_not_pushed()
        self.assertEqual(self.kept(), [])

    def test_refuses_to_keep_copies_inside_the_checkout(self):
        self.put_on_watch(FULL)
        done = self.run_install(WTFO_WATCH_DATA=str(self.repo / "build/copies"))
        self.assertNotEqual(done.returncode, 0)
        self.assertIn("inside this checkout", done.stderr)
        self.assert_not_pushed()
        self.assertFalse((self.repo / "build/copies").exists())

    def test_first_install_has_nothing_to_copy(self):
        done = self.run_install()
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertEqual(self.kept(), [])


if __name__ == "__main__":
    unittest.main()
