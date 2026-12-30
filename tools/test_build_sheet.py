"""Tests for the workout sheet builder (python3 -m unittest discover -s tools).

Intent: `mise run sheet` shows every session, block, superset, warm-up, sets x reps, RIR, rest, alternatives and
start loads of the program. The fixture is the author's profile, whatever profile is active.
"""
import json
import unittest
from pathlib import Path

import os
import stat
import tempfile

from build_sheet import render, fmt_dur, live_loads

AUTHOR = Path(__file__).resolve().parent.parent / "profiles" / "author"
PROGRAM = json.loads((AUTHOR / "program.json").read_text())
LOADS = json.loads((AUTHOR / "loads.json").read_text())


def page(current=None):
    return render(PROGRAM, LOADS, current, profile_name="author")


def exercises(sess):
    return [e for b in sess["blocks"] for e in b["exercises"]]


class SheetTest(unittest.TestCase):
    def test_every_session_exercise_and_alternative_is_listed(self):
        html = page()
        for sess in PROGRAM["sessions"] + PROGRAM["bonus_sessions"]["sessions"]:
            self.assertIn(sess["name"].replace("&", "&amp;"), html)
            for ex in exercises(sess):
                self.assertIn(ex["name"].replace("'", "&#x27;"), html)
                for alt in ex.get("alternatives", []):
                    self.assertIn(alt["name"].replace("'", "&#x27;"), html)

    def test_warmups_are_listed(self):
        html = page()
        for step in PROGRAM["warmup"]["general"]["steps"]:
            self.assertIn(step["name"].replace("'", "&#x27;"), html)
        for step in PROGRAM["sessions"][0]["warmup_specific"]["steps"]:
            self.assertIn(step["name"], html)

    def test_superset_timing_reps_and_rir_of_block_b2(self):
        # B2 in the author's program: superset, 3 rounds, transition 60 s, rest 75 s, split squat 6-8 per side, RIR 1.
        html = page()
        start = html.index("<b>B2</b>")
        block = html[start:html.index("</section>", start)]
        self.assertIn("Superset", block)
        self.assertIn("3 tours", block)
        self.assertIn("entre exercices: 60 s", block)
        self.assertIn("repos après chaque tour: 1 min 15 s", block)
        self.assertIn("<b>6-8</b> reps par côté", block)
        self.assertIn("RIR à la dernière série: 1", block)
        self.assertIn("pause entre les côtés: 30 s", block)

    def test_start_loads_from_the_profile(self):
        html = page()
        self.assertIn("départ 30 kg par main · pas 2 kg", html)  # dumbbell bench press
        self.assertIn("départ +7.5 kg · pas 2.5 kg", html)  # weighted pull-ups

    def test_current_loads_replace_start_loads(self):
        html = page({"A.developpe-couche-halteres": 34})
        self.assertIn("actuel 34 kg par main · pas 2 kg", html)
        self.assertNotIn("départ 30 kg par main", html)

    def test_missing_load_fails_instead_of_a_partial_page(self):
        broken = {k: v for k, v in LOADS.items() if k != "Squat"}
        with self.assertRaisesRegex(ValueError, "'Squat' missing from loads"):
            render(PROGRAM, broken)

    def test_alternatives_keep_the_per_side_of_the_program(self):
        # B2 Squat bulgare is per side and its alternative "Fentes marchees halteres" says so itself.
        html = page()
        self.assertIn("Fentes marchees halteres · 6-8 reps par côté", html)

    def test_alternative_without_per_side_follows_its_exercise(self):
        # build_program gives an alternative the exercise's per_side unless it sets its own.
        program = json.loads(json.dumps(PROGRAM))
        squat = next(e for b in program["sessions"][1]["blocks"] for e in b["exercises"] if e["name"] == "Squat bulgare")
        del squat["alternatives"][0]["per_side"]
        self.assertIn("Fentes marchees halteres · 6-8 reps par côté", render(program, LOADS))
        squat["alternatives"][0]["per_side"] = False
        self.assertNotIn("Fentes marchees halteres · 6-8 reps par côté", render(program, LOADS))

    def test_general_warmup_shows_reps_durations_and_label(self):
        html = page()
        self.assertIn("Echauffement general (2 tours)", html)
        self.assertIn(f"{PROGRAM['warmup']['general']['steps'][0]['name']} · 30 s", html)
        self.assertIn("World&#x27;s greatest stretch · 4 reps par côté", html)

    def test_unknown_block_type_is_an_error(self):
        program = json.loads(json.dumps(PROGRAM))
        program["sessions"][0]["blocks"][0]["type"] = "circuit"
        with self.assertRaisesRegex(ValueError, "unknown type 'circuit'"):
            render(program, LOADS)

    def test_print_rules(self):
        html = page()
        self.assertIn("@page{size:A4", html)
        self.assertIn(".bonus{break-before:page}", html)
        self.assertIn(".session{break-before:page}", html)
        self.assertEqual(html.count("class='bonus'"), 1)
        self.assertLess(html.index("class='bonus'"), html.index("Séances optionnelles"))

    def test_durations(self):
        self.assertEqual([fmt_dur(s) for s in (45, 60, 75, 120)], ["45 s", "1 min", "1 min 15 s", "2 min"])


def stub(test, body):
    d = tempfile.TemporaryDirectory()
    test.addCleanup(d.cleanup)
    path = os.path.join(d.name, "wtfo")
    with open(path, "w") as f:
        f.write(body)
    os.chmod(path, os.stat(path).st_mode | stat.S_IXUSR)
    return path


ENV = {"WTFO_URL": "https://example.invalid"}


class LiveLoadsTest(unittest.TestCase):
    def test_unset_url_reads_nothing(self):
        self.assertEqual(live_loads(stub(self, "raise SystemExit(9)"), {}), ({}, None))

    def test_reads_last_weight_per_exercise_key(self):
        reply = {"exercises": [{"exercise": "A.squat", "last_weight": 85}, {"exercise": "A.x", "last_weight": None}]}
        path = stub(self, f"import json\nprint(json.dumps({reply!r}))")
        self.assertEqual(live_loads(path, ENV), ({"A.squat": 85}, None))

    def test_failure_warns_with_wtfo_message_and_no_paths(self):
        path = stub(self, "import sys\nsys.stderr.write('error: set WTFO_URL and WTFO_TOKEN\\n')\nsys.exit(1)")
        loads, warning = live_loads(path, ENV)
        self.assertEqual(loads, {})
        self.assertIn("error: set WTFO_URL and WTFO_TOKEN", warning)
        self.assertNotIn(path, warning)

    def test_reply_that_is_not_an_object_falls_back(self):
        loads, warning = live_loads(stub(self, "print('[1, 2]')"), ENV)
        self.assertEqual(loads, {})
        self.assertIn("unexpected reply", warning)


if __name__ == "__main__":
    unittest.main()
