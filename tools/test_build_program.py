"""Tests for the program compiler (python3 -m unittest discover -s tools)."""
import copy
import json
import unittest
from pathlib import Path

from wtfo_profile import ProfileError
from build_program import activity_name, beta_id, beta_version, build_settings, compile_program, for_watch

ROOT = Path(__file__).resolve().parent.parent
# The fixture is the author's profile, whatever profile is active.
AUTHOR = ROOT / "profiles" / "author"
PROGRAM = json.loads((AUTHOR / "program.json").read_text())
LOADS = json.loads((AUTHOR / "loads.json").read_text())


def sessions():
    return {s["id"]: (s, mins) for s, mins in compile_program(PROGRAM, LOADS)}


class CompileProgramTest(unittest.TestCase):
    def setUp(self):
        self.sessions = sessions()

    def test_all_sessions_compiled(self):
        self.assertEqual(sorted(self.sessions), ["A", "B", "C", "S1", "S2"])

    def test_full_body_sessions_fit_the_time_budget(self):
        for sid in "ABC":
            _, mins = self.sessions[sid]
            self.assertGreaterEqual(mins, PROGRAM["target_duration_min"][0] - 5, sid)
            self.assertLessEqual(mins, PROGRAM["hard_cap_min"], sid)

    def test_full_body_sessions_stay_inside_the_target_duration(self):
        for sid in "ABC":
            _, mins = self.sessions[sid]
            self.assertLessEqual(mins, PROGRAM["target_duration_min"][1], f"{sid}: {mins:.1f} min")

    def test_the_recap_attributes_reach_the_compiled_sessions(self):
        # Approved Strava recap plan: the one-arm row has one dumbbell, so it counts twice and not four times.
        single = [k for s, _ in self.sessions.values() for k, e in s["ex"].items() if "db" in e]
        self.assertEqual(single, ["A.rowing-buste-supporte~rowing-haltere-un-bras"])
        self.assertEqual({s["tv"] for s, _ in self.sessions.values()}, {1})
        # They are for the server: the program embedded in the watch build does not grow.
        embedded = for_watch(self.sessions["A"][0])
        self.assertNotIn("tv", embedded)
        row = embedded["ex"]["A.rowing-buste-supporte~rowing-haltere-un-bras"]
        self.assertNotIn("db", row)
        self.assertEqual(row["n"], "Rowing haltere un bras")

    def test_b2_leads_with_the_bulgarian_so_breathing_does_not_cap_the_load(self):
        # Owner, 2026-12-10: in the old pulldown-first superset the cardio gave out before the legs.
        session, mins = self.sessions["B"]
        intro = [s for s in session["steps"] if s["t"] == "i" and s["b"] == "B2"][0]
        self.assertEqual(intro["xs"], ["B.squat-bulgare", "B.lat-pulldown"])
        rounds = [s for s in session["steps"] if s["t"] == "s" and s["b"] == "B2"]
        self.assertEqual([s["x"] for s in rounds], ["B.squat-bulgare", "B.lat-pulldown"] * 3)
        self.assertGreaterEqual(rounds[0]["rest"], 60)   # recovery before the pulldown
        self.assertEqual(rounds[1]["rest"], 75)          # the next leg set starts 75 s after the pulldown
        self.assertEqual((session["ex"]["B.squat-bulgare"]["lo"], session["ex"]["B.squat-bulgare"]["hi"]), (6, 8))
        self.assertLessEqual(mins, 50)
        # Owner: the 30 s between legs must be a counted rest. Only the planned Bulgarian carries it; swapped-in
        # alternatives (own entries) do not, and est_work_s (80 s = two legs plus that pause) is unchanged.
        self.assertEqual(session["ex"]["B.squat-bulgare"]["sr"], 30)
        paused = [k for sess, _ in self.sessions.values() for k, e in sess["ex"].items() if "sr" in e]
        self.assertEqual(paused, ["B.squat-bulgare"])

    def test_calf_and_foot_work_twice_a_week_on_b_and_c_never_on_a(self):
        # Barefoot-sandal running: straight-knee raise on B, bent-knee (soleus) raise on C, foot drills in the A and C warm-ups.
        for sid, key, name in (("B", "B.mollets", "Mollets"), ("C", "C.mollets-assis", "Mollets assis")):
            session = self.sessions[sid][0]
            self.assertEqual(session["ex"][key]["n"], name)
            sets = [s for s in session["steps"] if s["t"] == "s" and s["x"] == key]
            self.assertEqual(len(sets), 3, key)
            self.assertGreaterEqual(session["ex"][key]["rir"], 2, key)   # never to failure on the Achilles
            self.assertGreaterEqual(len([k for k in session["ex"] if k.startswith(key + "~")]), 2, key)
        self.assertEqual([k for k in self.sessions["A"][0]["ex"] if "mollets" in k], [])
        warm = lambda sid: [s["n"] for s in self.sessions[sid][0]["steps"] if s["b"] == "W"]
        self.assertTrue(any(n.startswith("Short foot") for n in warm("A")))   # foot arch, no calf load before the Tuesday run
        self.assertTrue(any(n.startswith("Releve tibial") for n in warm("C")))

    def test_calf_exercises_are_folded_into_supersets_with_loads_and_the_why(self):
        b3 = [s for s in self.sessions["B"][0]["steps"] if s["t"] == "i" and s["b"] == "B3"][0]
        c3 = [s for s in self.sessions["C"][0]["steps"] if s["t"] == "i" and s["b"] == "C3"][0]
        self.assertEqual(b3["xs"][-1], "B.mollets")
        self.assertEqual(c3["xs"][-1], "C.mollets-assis")
        self.assertEqual(b3["ss"], 1)
        ex = self.sessions["B"][0]["ex"]["B.mollets"]
        self.assertEqual((ex["inc"], ex["w0"], ex["ph"]), (2, 10, 1))   # dumbbell per hand, conservative start
        self.assertEqual(self.sessions["C"][0]["ex"]["C.mollets-assis"]["inc"], 5)
        why = " ".join(PROGRAM["notes_for_agent"])
        self.assertIn("sandals", why)
        self.assertIn("calf", why.lower())

    def test_c_has_a_knee_flexion_hamstring_lift_and_no_hip_thrust(self):
        # Overlap audit, 2026-12-26: no session curled the hamstrings; the C3 hip thrust became a seated leg curl.
        ex = self.sessions["C"][0]["ex"]
        curl = ex["C.leg-curl-assis"]
        self.assertEqual((curl["n"], curl["lo"], curl["hi"], curl["inc"], curl["w0"]), ("Leg curl assis", 10, 12, 5, 0))
        self.assertEqual([k for k, e in ex.items() if "hip thrust" in e["n"].lower()], [])
        c3 = [s for s in self.sessions["C"][0]["steps"] if s["t"] == "i" and s["b"] == "C3"][0]
        self.assertEqual(c3["xs"][0], "C.leg-curl-assis")
        self.assertNotIn("Hip thrust", LOADS)

    def test_b3_triceps_lift_is_overhead_and_starts_calibrated_from_zero(self):
        # Overlap audit, 2026-12-26 (Maeo 2023): overhead loads the long head more, at lighter loads.
        ex = self.sessions["B"][0]["ex"]["B.extension-triceps-nuque-poulie"]
        self.assertEqual(ex["n"], "Extension triceps nuque poulie")
        self.assertEqual((ex["inc"], ex["w0"]), (2.5, 0))   # never converted from the pushdown weight
        self.assertNotIn("Extension triceps poulie", LOADS)

    def test_c4_hold_is_per_side_and_its_alternatives_are_not(self):
        # Overlap audit, 2026-12-26: side plank, 30 s a side; alternatives inherit per_side unless they say so.
        ex = self.sessions["C"][0]["ex"]["C.gainage-lateral"]
        self.assertEqual((ex["n"], ex["hold"]), ("Gainage lateral", 30))
        self.assertTrue(ex["ps"])
        alts = {k: e for k, e in self.sessions["C"][0]["ex"].items() if k.startswith("C.gainage-lateral~")}
        self.assertEqual(sorted(e["n"] for e in alts.values()), ["Hollow hold", "Planche"])
        self.assertTrue(all(not e.get("ps") for e in alts.values()))

    def test_per_side_hold_is_estimated_for_both_sides(self):
        # Overlap audit, 2026-12-26: the watch times both sides of the C4 side hold, so the estimate does too.
        program = copy.deepcopy(PROGRAM)
        c4 = [b for s in program["sessions"] if s["id"] == "C" for b in s["blocks"] if b["id"] == "C4"][0]
        side = [e for e in c4["exercises"] if e["name"] == "Gainage lateral"][0]
        base = dict((s["id"], m) for s, m in compile_program(program, LOADS))["C"]
        side["per_side"] = False
        one_side = dict((s["id"], m) for s, m in compile_program(program, LOADS))["C"]
        self.assertAlmostEqual(base - one_side, 3 * 30 / 60)   # 3 sets x the second 30 s side

    def test_new_exercises_carry_their_cue_notes(self):
        # Approved spec: slow return on the leg curl, full stretch with the back to the cable on the overhead extension.
        def note(name):
            return [e["notes"] for s in PROGRAM["sessions"] for b in s["blocks"] for e in b["exercises"] if e["name"] == name][0]
        self.assertIn("lent", note("Leg curl assis"))
        self.assertIn("poulie", note("Extension triceps nuque poulie"))

    def test_watch_strings_have_no_accents(self):
        for session, _ in self.sessions.values():
            blob = json.dumps(session, ensure_ascii=False)
            self.assertTrue(blob.isascii(), session["id"])

    def test_general_warmup_runs_twice_then_specific(self):
        steps = self.sessions["A"][0]["steps"]
        warm = [s for s in steps if s["b"] == "W"]
        self.assertEqual(len(warm), 2 * 5 + 4)   # A: 3 specific drills + short foot
        self.assertEqual(warm[0]["lbl"], "Echauffement 1/2")
        self.assertEqual(warm[-1]["lbl"], "Echauffement specifique")

    def test_jumping_jacks_open_both_warmup_rounds_of_a_b_and_c(self):
        # The owner's ask: jumping jacks replace the rope (or shadow boxing), same place, same 30 s.
        for sid in "ABC":
            firsts = {}
            for step in self.sessions[sid][0]["steps"]:
                firsts.setdefault(step.get("lbl"), (step.get("n"), step.get("d")))
            self.assertEqual(firsts["Echauffement 1/2"], ("Jumping jacks", 30), sid)
            self.assertEqual(firsts["Echauffement 2/2"], ("Jumping jacks", 30), sid)

    def test_every_block_starts_with_an_intro(self):
        steps = self.sessions["A"][0]["steps"]
        firsts = [s for i, s in enumerate(steps) if i == 0 or steps[i - 1]["b"] != s["b"]]
        for st in firsts[1:]:
            self.assertEqual(st["t"], "i", st)
        a1 = firsts[1]
        self.assertEqual(a1["xs"], ["A.tractions-lestees", "A.developpe-couche-halteres"])
        self.assertEqual(a1["ss"], 1)
        self.assertEqual(a1["rc"], 3)

    def test_superset_rests(self):
        work = [s for s in self.sessions["A"][0]["steps"] if s["t"] == "s" and s["b"] == "A1"]
        self.assertEqual([s["rest"] for s in work], [15, 120] * 3)
        self.assertEqual([s["j"] for s in work], ["a", "b"] * 3)

    def test_last_set_of_session_has_no_rest(self):
        self.assertEqual(self.sessions["A"][0]["steps"][-1]["rest"], 0)

    def test_ramps_precede_working_sets_and_last_ramp_rests_longer(self):
        a1 = [s for s in self.sessions["A"][0]["steps"] if s["b"] == "A1"]
        ramps = [s for s in a1 if s["t"] == "r"]
        self.assertEqual(len(ramps), 5)
        self.assertEqual([s["rest"] for s in ramps], [45, 45, 45, 45, 60])
        self.assertEqual(ramps[0]["f"], 0.0)
        self.assertEqual(ramps[0]["no"], "poids du corps")

    def test_loads_applied(self):
        ex = self.sessions["A"][0]["ex"]
        self.assertEqual(ex["A.tractions-lestees"]["inc"], 2.5)
        self.assertEqual(ex["A.tractions-lestees"]["w0"], 7.5)   # owner reported about +9 kg x 6; 7.5 = nearest on the 2.5 grid at or below
        self.assertEqual(ex["A.tractions-lestees"]["add"], 1)
        self.assertEqual(ex["A.squat"]["inc"], 5)
        self.assertEqual(ex["A.elevations-laterales-halteres"]["inc"], 1)
        self.assertEqual(ex["A.elevations-laterales-halteres"]["ph"], 1)
        self.assertEqual(ex["A.curl-marteau-halteres"]["inc"], 1)
        self.assertNotIn("ph", ex["A.squat"])
        bex = self.sessions["B"][0]["ex"]
        self.assertEqual(bex["B.dips-lestes"]["w0"], 12.5)   # owner reported about +12.5 kg x 6
        bench = ex["A.developpe-couche-halteres"]   # the owner benches with dumbbells: 30 kg per hand x 6
        self.assertEqual((bench["inc"], bench["w0"], bench["ph"]), (2, 30, 1))
        self.assertEqual(self.sessions["C"][0]["ex"]["C.developpe-epaules-halteres-assis~developpe-militaire-barre"]["w0"], 30)
        barbell = ex["A.developpe-couche-halteres~developpe-couche-barre"]   # barbell: alternative, unknown load, calibrate
        self.assertEqual(barbell["inc"], 2.5)
        self.assertNotIn("ph", barbell)
        self.assertNotIn("w0", barbell)
        self.assertEqual(bex["B.dips-lestes"]["add"], 1)
        self.assertEqual(bex["B.romanian-deadlift"]["inc"], 5)
        self.assertEqual(bex["B.curl-biceps-halteres"]["inc"], 1)
        self.assertEqual(bex["B.squat-bulgare"]["ph"], 1)
        self.assertNotIn("inc", ex["A.releves-de-genoux-suspendu"])

    def test_holds_have_no_rep_range(self):
        ex = self.sessions["C"][0]["ex"]["C.gainage-lateral"]
        self.assertEqual(ex["hold"], 30)
        self.assertNotIn("lo", ex)

    def test_straight_blocks_in_bonus_sessions(self):
        steps = self.sessions["S1"][0]["steps"]
        s1a = [s for s in steps if s["b"] == "S1a" and s["t"] == "s"]
        self.assertEqual(len(s1a), 4)
        self.assertEqual(s1a[0]["rest"], 120)
        self.assertNotIn("j", s1a[0])

    def test_missing_load_is_an_error(self):
        loads = copy.deepcopy(LOADS)
        del loads["Squat"]
        with self.assertRaisesRegex(ValueError, "Squat"):
            compile_program(PROGRAM, loads)


def exercises(program):
    for sess in program["sessions"] + program["bonus_sessions"]["sessions"]:
        for block in sess["blocks"]:
            for raw in block["exercises"]:
                yield sess["id"], raw


def without_alternatives(program):
    plain = copy.deepcopy(program)
    for _, raw in exercises(plain):
        raw.pop("alternatives", None)
    return plain


class AlternativesTest(unittest.TestCase):
    def setUp(self):
        self.sessions = sessions()

    def test_every_exercise_has_alternatives(self):
        for sid, raw in exercises(PROGRAM):
            alts = raw.get("alternatives", [])
            self.assertGreaterEqual(len(alts), 2, f"{sid} {raw['name']}")
            names = [a["name"] for a in alts]
            self.assertEqual(len(set(names)), len(names), f"{sid} {raw['name']}")
            self.assertNotIn(raw["name"], names)
            for a in alts:
                self.assertIn("category_hint", a, a["name"])

    def test_alternative_loads_are_its_own_not_in_loads_json(self):
        for sid, raw in exercises(PROGRAM):
            for a in raw["alternatives"]:
                if "hold_s" not in a:
                    self.assertIn("inc", a, f"{sid} {a['name']}")
        # loads.json is untouched by alternatives: still one entry per planned exercise.
        planned = {raw["name"] for _, raw in exercises(PROGRAM) if "hold_s" not in raw}
        self.assertEqual(planned - set(LOADS), set())

    def test_compiled_entries_are_compact_and_ordered(self):
        session, _ = self.sessions["A"]
        key = "A.squat~hack-squat-machine"
        e = session["ex"][key]
        self.assertEqual(e, {"n": "Hack squat machine", "i": 2, "inc": 5})
        # What it shares with the planned exercise (sets, rir, reps range) is left to the watch.
        for key, e in session["ex"].items():
            if "~" in key:
                self.assertIn(key.split("~")[0], session["ex"])
                self.assertNotIn("~", key.split("~")[0])
                self.assertNotIn("sets", e)
        orders = [e["i"] for k, e in session["ex"].items() if k.startswith("A.squat~")]
        self.assertEqual(orders, [1, 2, 3])

    def test_session_resources_stay_under_the_connect_iq_size_warning(self):
        for sid, (session, _) in self.sessions.items():
            size = len(json.dumps(session, ensure_ascii=False, separators=(",", ":")).encode())
            self.assertLess(size, 8000, f"{sid}: {size} bytes")

    def test_alternative_overrides_and_flags(self):
        ex = self.sessions["A"][0]["ex"]
        self.assertEqual((ex["A.squat~presse-a-cuisses"]["lo"], ex["A.squat~presse-a-cuisses"]["hi"]), (8, 10))
        self.assertNotIn("lo", ex["A.squat~hack-squat-machine"])  # same range as the squat: inherited
        pushups = ex["A.developpe-couche-halteres~pompes-lestees"]
        self.assertEqual(pushups["add"], 1)
        self.assertEqual(pushups["inc"], 2.5)
        self.assertNotIn("inc", ex["A.releves-de-genoux-suspendu~releves-de-genoux-chaise-romaine"])  # bodyweight
        unilateral = self.sessions["B"][0]["ex"]["B.squat-bulgare~fentes-marchees-halteres"]
        self.assertEqual(unilateral["ps"], 1)

    def test_dumbbell_alternatives_are_per_hand(self):
        ex = self.sessions["A"][0]["ex"]
        self.assertEqual(ex["A.developpe-couche-halteres"]["ph"], 1)
        self.assertNotIn("ph", ex["A.developpe-couche-halteres~developpe-couche-barre"])
        self.assertNotIn("ph", ex["A.developpe-couche-halteres~pompes-lestees"])
        self.assertNotIn("ph", ex["A.squat~hack-squat-machine"])
        bex = self.sessions["B"][0]["ex"]
        self.assertEqual(bex["B.squat-bulgare~fentes-marchees-halteres"]["ph"], 1)
        self.assertEqual(bex["B.squat-bulgare~fentes-marchees-halteres"]["ps"], 1)

    def test_single_dumbbell_alternatives_are_not_per_hand(self):
        singles = {"Squat gobelet halteres", "Glute bridge halteres", "Extension triceps haltere au-dessus de la tete"}
        found = set()
        for sid, (session, _) in self.sessions.items():
            for key, entry in session["ex"].items():
                if key.rsplit("~", 1)[-1] in {n.lower().replace(" ", "-") for n in singles}:
                    found.add(key)
                    self.assertNotIn("ph", entry, key)
        self.assertTrue(found)

    def test_hold_alternatives_stay_holds(self):
        ex = self.sessions["C"][0]["ex"]
        self.assertEqual(ex["C.gainage-lateral~planche"]["hold"], 45)      # differs from the 30 s side hold
        self.assertNotIn("lo", ex["C.gainage-lateral~planche"])
        self.assertNotIn("hold", ex["C.gainage-lateral~hollow-hold"])      # 30 s like the original
        self.assertNotIn("hold", self.sessions["B"][0]["ex"]["B.hollow-hold~planche"])  # 30 s like the original
        self.assertEqual(self.sessions["B"][0]["ex"]["B.hollow-hold~gainage-lateral"]["ps"], 1)

    def test_steps_and_original_entries_unchanged_by_alternatives(self):
        # Alternatives are extra data: the steps and every planned exercise's loads stay identical.
        plain = {s["id"]: s for s, _ in compile_program(without_alternatives(PROGRAM), LOADS)}
        for sid, (session, _) in self.sessions.items():
            self.assertEqual(session["steps"], plain[sid]["steps"], sid)
            for key, entry in plain[sid]["ex"].items():
                self.assertEqual(session["ex"][key], entry, key)
            self.assertNotIn("alt", plain[sid])

    def test_bad_alternatives_are_errors(self):
        def compile_with(alt, exercise_name="Squat"):
            program = copy.deepcopy(PROGRAM)
            for _, raw in exercises(program):
                if raw["name"] == exercise_name:
                    raw["alternatives"] = alt
            return compile_program(program, LOADS)

        with self.assertRaisesRegex(ValueError, "missing inc"):
            compile_with([{"name": "Hack squat", "category_hint": "SQUAT"}])
        with self.assertRaisesRegex(ValueError, "different from the exercise"):
            compile_with([{"name": "Squat", "category_hint": "SQUAT", "inc": 2.5}])
        with self.assertRaisesRegex(ValueError, "duplicate alternative"):
            compile_with([{"name": "Hack", "category_hint": "SQUAT", "inc": 5}, {"name": "Hack", "category_hint": "SQUAT", "inc": 5}])
        with self.assertRaisesRegex(ValueError, "needs reps_min and reps_max"):
            compile_with([{"name": "Dead bug", "category_hint": "CORE", "inc": 0, "reps_min": 10}], "Gainage lateral")


class BetaHandoffTest(unittest.TestCase):
    """Intent: the cable-installed app hands its server values to the private beta; the beta has nobody to hand them to."""

    def test_only_the_app_that_is_not_the_beta_names_it(self):
        settings = json.loads((AUTHOR / "settings.json").read_text())
        self.assertEqual(beta_id(settings), settings["beta_app_id"])
        self.assertEqual(beta_id({**settings, "app_id": settings["beta_app_id"]}), "")


class BetaBuildTest(unittest.TestCase):
    """Intent (the beta trial): the beta has its own app id and name, so that the current app is never replaced."""

    settings = json.loads((AUTHOR / "settings.json").read_text())

    def test_the_beta_is_another_app_with_nothing_to_hand_over(self):
        built = build_settings(self.settings, beta_version("2"))
        self.assertEqual(built["app_id"], self.settings["beta_app_id"])
        self.assertEqual(built["app_name"], "Work the Fuck Out beta")
        self.assertEqual(beta_id(built), "")

    def test_a_session_recorded_by_the_beta_is_not_called_beta(self):
        # Intent (renaming the app to Work the Fuck Out): the activity others see carries the app's new name.
        unnamed = {k: v for k, v in self.settings.items() if k != "activity_name"}
        self.assertEqual(activity_name(build_settings(unnamed, 3)), "Work the Fuck Out")
        self.assertEqual(activity_name(build_settings(self.settings, 3)), "WTFO")

    def test_without_a_version_the_build_is_the_cable_app(self):
        self.assertEqual(build_settings(self.settings, beta_version(None)), self.settings)

    def test_a_version_that_is_not_a_whole_number_from_one_is_refused(self):
        for value in ("0", "-1", "1.5", "two"):
            with self.subTest(value), self.assertRaisesRegex(ProfileError, "WTFO_BETA"):
                beta_version(value)

    def test_a_profile_without_a_beta_cannot_build_one(self):
        settings = {k: v for k, v in self.settings.items() if k != "beta_app_id"}
        with self.assertRaisesRegex(ProfileError, "beta_app_id"):
            build_settings(settings, 1)


if __name__ == "__main__":
    unittest.main()
