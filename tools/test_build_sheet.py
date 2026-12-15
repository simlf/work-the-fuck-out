"""Tests for the workout sheet builder (python3 -m unittest discover -s tools).

Intent: `mise run sheet` shows every session, block, superset, warm-up, sets x reps, RIR, rest, alternatives and
start loads of the program. The fixture is the author's profile, whatever profile is active.
"""
import json
import unittest
from pathlib import Path

from build_sheet import render, fmt_dur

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

    def test_durations(self):
        self.assertEqual([fmt_dur(s) for s in (45, 60, 75, 120)], ["45 s", "1 min", "1 min 15 s", "2 min"])


if __name__ == "__main__":
    unittest.main()
