"""Tests for what a cable install does with the watch's saved data (python3 -m unittest discover -s tools).

Intent of StoreCopyTest: the store on the watch was once emptied around a cable install and nobody noticed for two weeks. So
an install copies the store before it pushes, keeps the copy outside the checkout, and stops when it is missing or smaller.
Intent of NewKeyTest: an app signed with a new key never replaces one already on the watch, whose data the watch would drop,
unless the person says so; a watch that hides the installed app's file is no exception.
Each test runs the real tools/install-watch.sh in a copy of the checkout. Stand-ins: a folder for the watch, with an
`mtp-rs` that prints the lines the real one printed for a Forerunner 965, and no Docker build. File sizes are the ones
read from that watch before (FULL) and after (EMPTIED_THEN_USED) the loss; the bytes are made up.
"""
import os
import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FULL = {"muscu.DAT": 14456, "muscu.IDX": 4072, "muscu.IMT": 524}
# What `mtp-rs ls` printed for that watch on 30 December 2026, before an install and with the app installed: there is no
# muscu.prg. Only the files of other apps are left out.
INSTALLED_APP_HIDDEN = {
    "GARMIN/Apps": """\
DIR             0 handle=16777345 TEMP
DIR             0 handle=16777346 LOGS
DIR             0 handle=16777347 DATA
DIR             0 handle=16777348 SETTINGS
DIR             0 handle=16777349 MAIL
FILE         7196 handle=16777350 OUT.BIN
""",
    "GARMIN/Apps/DATA": """\
FILE         3496 handle=16778237 muscu.IDX
FILE         9144 handle=16778238 muscu.DAT
FILE          452 handle=16778239 muscu.IMT
""",
    "GARMIN/Apps/SETTINGS": """\
FILE          119 handle=16778248 muscu.SET
""",
}
EMPTIED_THEN_USED = {line.split()[3]: int(line.split()[1]) for line in INSTALLED_APP_HIDDEN["GARMIN/Apps/DATA"].splitlines()}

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


class InstallTestCase(unittest.TestCase):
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
        for name in ("WTFO_ACCEPT_SMALLER_STORE", "WTFO_ACCEPT_NEW_KEY", "WTFO_KEY"):
            self.env.pop(name, None)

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


class StoreCopyTest(InstallTestCase):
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


class NewKeyTest(InstallTestCase):
    def setUp(self):
        super().setUp()
        # A second profile for the same app, whose key is generated and not decrypted as the author's is.
        subprocess.run([sys.executable, "tools/new_profile.py", "mine", "--from", "author"], cwd=self.repo, check=True, capture_output=True)
        self.env["WTFO_PROFILE"] = "mine"
        self.key = self.repo / ".keys/mine.der"
        self.script(self.repo.parent / "bin/mise", '#!/bin/sh\n[ "$2" != key ] || exec tools/make-key.sh\n')

    def plug_in(self, listed):
        """Fill the stand-in watch so that it lists the lines of LISTED."""
        shutil.rmtree(self.watch)
        for folder, lines in listed.items():
            (self.watch / folder).mkdir(parents=True, exist_ok=True)
            for kind, size, _, name in map(str.split, lines.splitlines()):
                if kind == "DIR":
                    (self.watch / folder / name).mkdir(exist_ok=True)
                else:
                    (self.watch / folder / name).write_bytes(b"x" * int(size))

    def make_key(self):
        subprocess.run(["sh", "tools/make-key.sh"], cwd=self.repo, env=self.env, check=True, capture_output=True)

    def assert_refused(self, done, trace):
        self.assertNotEqual(done.returncode, 0)
        self.assertIn(trace, done.stderr)
        self.assertNotIn("built", self.calls)
        self.assert_not_pushed()

    def test_refuses_a_new_key_when_the_watch_hides_the_installed_app(self):
        self.plug_in(INSTALLED_APP_HIDDEN)
        with self.subTest("the key would be generated by this install"):
            self.assert_refused(self.run_install(), "/GARMIN/Apps/DATA/muscu.DAT")
        with self.subTest("the key was generated by the setup of this checkout"):
            self.make_key()
            self.assert_refused(self.run_install(), "/GARMIN/Apps/DATA/muscu.DAT")

    def test_any_one_file_of_the_app_is_enough_to_refuse(self):
        # The app's file shows until the cable is out; that watch also holds apps with settings and no saved data.
        for path in ("muscu.prg", "DATA/muscu.IMT", "SETTINGS/muscu.SET"):
            with self.subTest(path):
                shutil.rmtree(self.key.parent, ignore_errors=True)
                self.plug_in({"GARMIN/Apps": INSTALLED_APP_HIDDEN["GARMIN/Apps"]})
                (self.watch / "GARMIN/Apps" / path).write_bytes(b"x")
                self.assert_refused(self.run_install(), f"/GARMIN/Apps/{path}")

    def test_a_new_key_installs_beside_other_apps_and_then_updates_its_own(self):
        self.plug_in(INSTALLED_APP_HIDDEN)
        self.env["WTFO_PROFILE"] = "starter"
        first = self.run_install()
        self.assertEqual(first.returncode, 0, first.stderr)
        # Once loaded, the app is hidden like the other one and has saved its data.
        (self.watch / "GARMIN/Apps/wtfo.prg").unlink()
        (self.data / "wtfo.DAT").write_bytes(b"x")
        update = self.run_install()
        self.assertEqual(update.returncode, 0, update.stderr)
        self.assertIn("put build/muscu.prg", self.calls)

    def test_accepts_the_backup_of_the_right_key_copied_over_a_new_one(self):
        self.plug_in(INSTALLED_APP_HIDDEN)
        self.make_key()
        self.key.write_bytes(b"backup of the key that signed the installed app")
        done = self.run_install()
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn("put build/muscu.prg", self.calls)

    def test_replaces_the_app_on_the_persons_yes_and_keeps_a_copy_of_its_data(self):
        self.plug_in(INSTALLED_APP_HIDDEN)
        done = self.run_install(WTFO_ACCEPT_NEW_KEY="1")
        self.assertEqual(done.returncode, 0, done.stderr)
        self.assertIn("put build/muscu.prg", self.calls)
        self.assertEqual(self.kept(), [EMPTIED_THEN_USED])

    def test_refuses_to_sign_an_install_with_another_key_file(self):
        self.plug_in(INSTALLED_APP_HIDDEN)
        self.env["WTFO_PROFILE"] = "author"
        self.assert_refused(self.run_install(WTFO_KEY=".keys/test.der"), "WTFO_KEY is set to .keys/test.der")


if __name__ == "__main__":
    unittest.main()
