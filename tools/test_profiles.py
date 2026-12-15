"""Tests for profiles: the author's settings, the starter's scrubbing, profile:new, the signing key rule.

Intent: profile-config part of the public makeover plan (author keeps app id 08ea8c95..., starter has no personal
numbers and no new exercise, profile:new copies the starter with a fresh app id, an author build never generates a key).
"""
import datetime
import json
import os
import subprocess
import tempfile
import unittest
from pathlib import Path

from build_agenda import build_agenda
from build_program import compile_program
from new_profile import new_profile
from wtfo_profile import PROFILES, Profile, ProfileError

ROOT = Path(__file__).resolve().parent.parent
AUTHOR_APP_ID = "08ea8c954f8c4112bc950e5ac2c82347"


def exercise_names(program):
    names = set()
    for sess in program["sessions"] + program["bonus_sessions"]["sessions"]:
        for block in sess["blocks"]:
            for ex in block["exercises"]:
                names.add(ex["name"])
                names.update(alt["name"] for alt in ex.get("alternatives", []))
    return names


class AuthorProfileTest(unittest.TestCase):
    def test_keeps_the_app_id_the_watch_already_knows_and_signs_with_sops(self):
        author = Profile("author")
        self.assertEqual(author.get("app_id"), AUTHOR_APP_ID)
        self.assertEqual(author.get("signing_key.source"), "sops")
        self.assertEqual(author.get("timezone"), "Europe/Paris")
        self.assertEqual(author.get("watch_models"), ["fr965"])

    def test_the_author_build_refuses_to_generate_a_key(self):
        key = ROOT / ".keys" / "author.der"
        if key.exists():
            self.skipTest("a real author key is present in .keys/")
        with tempfile.TemporaryDirectory() as tmp:
            env = {**os.environ, "WTFO_PROFILE": "author", "WTFO_KEY_SOPS_FILE": f"{tmp}/missing.enc"}
            res = subprocess.run(["sh", str(ROOT / "tools" / "make-key.sh")], env=env, capture_output=True, text=True)
        self.assertEqual(res.returncode, 1)
        self.assertIn("does not exist", res.stderr)
        self.assertFalse(key.exists())


class StarterProfileTest(unittest.TestCase):
    def setUp(self):
        self.starter, self.author = Profile("starter"), Profile("author")

    def test_has_its_own_valid_app_id_and_generates_its_key(self):
        self.assertRegex(self.starter.get("app_id"), r"^[0-9a-f]{32}$")
        self.assertNotEqual(self.starter.get("app_id"), AUTHOR_APP_ID)
        self.assertEqual(self.starter.get("signing_key.source"), "generate")

    def test_compiles_and_has_exactly_the_exercises_of_the_author_program(self):
        # d:wotf-science-backed: the starter adds no exercise choice the author's cited program does not have.
        program = json.loads(self.starter.program.read_text())
        compiled = compile_program(program, json.loads(self.starter.loads.read_text()))
        self.assertEqual([s["id"] for s, _ in compiled], ["A", "B", "C", "S1", "S2"])
        self.assertEqual(exercise_names(program), exercise_names(json.loads(self.author.program.read_text())))

    def test_loads_keep_the_steps_and_drop_the_personal_start_weights(self):
        loads = json.loads(self.starter.loads.read_text())
        starts = {k: v["start"] for k, v in loads.items() if isinstance(v, dict) and v.get("start")}
        self.assertEqual(starts, {})
        author = json.loads(self.author.loads.read_text())
        strip = lambda d: {k: {f: x for f, x in v.items() if f != "start"} for k, v in d.items() if isinstance(v, dict)}
        self.assertEqual(strip(loads), strip(author))

    def test_files_carry_no_personal_numbers_dates_or_sandal_notes(self):
        text = "\n".join(p.read_text() for p in self.starter.dir.glob("*.json") if p.name != "settings.json")
        self.assertNotRegex(text, r"20\d\d-\d\d-\d\d")
        self.assertNotRegex(text, r"hr_bpm\"\s*:\s*\[\s*\d")
        for word in ("sandal", "owner", "2027", "30 kg par main"):
            self.assertNotIn(word, text.lower(), word)

    def test_week_template_builds_an_agenda_without_a_run_cap_date(self):
        template = json.loads(self.starter.week_template.read_text())
        days = build_agenda(template, datetime.date(2030, 1, 7), 2)["days"]
        kinds = [i["kind"] for d in days[:7] for i in d["items"]]
        self.assertEqual(kinds.count("strength"), 3)
        self.assertEqual(kinds.count("run"), 1)


class NewProfileTest(unittest.TestCase):
    def test_copies_the_starter_with_a_fresh_app_id_and_no_agendas(self):
        with tempfile.TemporaryDirectory() as tmp:
            profiles = Path(tmp)
            src = profiles / "starter"
            (src / "agendas").mkdir(parents=True)
            (src / "agendas" / "a.json").write_text("{}")
            (src / "program.json").write_text("{}")
            (src / "settings.json").write_text(json.dumps(
                {"app_id": "a" * 32, "app_name": "Muscu", "signing_key": {"source": "sops", "sops_file": "x"}}))
            dest = new_profile("mine", app_name="Gym", profiles_dir=profiles)
            settings = json.loads((dest / "settings.json").read_text())
            self.assertRegex(settings["app_id"], r"^[0-9a-f]{32}$")
            self.assertNotEqual(settings["app_id"], "a" * 32)
            self.assertEqual(settings["signing_key"], {"source": "generate"})
            self.assertEqual(settings["app_name"], "Gym")
            self.assertFalse((dest / "agendas").exists())
            with self.assertRaises(ProfileError):
                new_profile("mine", profiles_dir=profiles)
            with self.assertRaises(ProfileError):
                new_profile("Bad Name", profiles_dir=profiles)


class ProfileLoadingTest(unittest.TestCase):
    def test_unknown_profile_names_the_ones_that_exist(self):
        with self.assertRaisesRegex(ProfileError, "author"):
            Profile("nope")

    def test_every_committed_profile_loads(self):
        for p in PROFILES.iterdir():
            if p.is_dir():
                Profile(p.name)


if __name__ == "__main__":
    unittest.main()
