"""Tests for the agenda builder and the committed agenda file (python3 -m unittest discover -s tools).

The Worker's own validation of the committed file lives in backend/test/api.test.ts, the CLI push in cli/test_wtfo.py.
"""
import copy
import datetime
import json
import unittest
from pathlib import Path

from build_agenda import build_agenda, render

ROOT = Path(__file__).resolve().parent.parent
# The fixture is the author's profile, whatever profile is active.
AUTHOR = ROOT / "profiles" / "author"
TEMPLATE = json.loads((AUTHOR / "week_template.json").read_text())
COMMITTED = AUTHOR / "agendas" / "agenda_2026-12-07.json"
COMMITTED_JANUARY = AUTHOR / "agendas" / "agenda_2027-01-04.json"
START = datetime.date(2026, 12, 7)
JANUARY = datetime.date(2027, 1, 4)


def built(weeks=4, template=TEMPLATE):
    return build_agenda(template, START, weeks)["days"]


def by_date(days):
    return {d["date"]: d["items"] for d in days}


class AgendaFileTest(unittest.TestCase):
    def test_committed_file_is_what_the_builder_makes(self):
        # Edit the template, then `python3 tools/build_agenda.py 2026-12-07 4`.
        self.assertEqual(COMMITTED.read_text(), render({"days": built()}))
        self.assertEqual(json.loads(COMMITTED.read_text())["days"], built())

    def test_four_weeks_from_monday_2026_12_07(self):
        days = built()
        self.assertEqual(len(days), 28)
        self.assertEqual((days[0]["date"], days[-1]["date"]), ("2026-12-07", "2027-01-03"))
        self.assertEqual(datetime.date.fromisoformat(days[0]["date"]).strftime("%A"), "Monday")

    def test_weekly_skeleton_full_body_mon_wed_fri_easy_run_tue(self):
        for week in range(4):
            days = built()[week * 7:(week + 1) * 7]
            kinds = [[(i["kind"], i.get("type")) for i in d["items"]] for d in days]
            self.assertEqual(kinds[0], [("strength", None)])
            self.assertEqual(kinds[1], [("run", "easy")])
            self.assertEqual(kinds[2], [("strength", None)])
            self.assertEqual(kinds[4], [("strength", None)])
            self.assertTrue(all(i.get("ref") == "next" for d in (days[0], days[2], days[4]) for i in d["items"]))

    def test_required_is_the_foundation_and_everything_else_is_bonus(self):
        for week in range(4):
            items = [i for d in built()[week * 7:(week + 1) * 7] for i in d["items"]]
            required = [i for i in items if i["kind"] == "strength" or i["required"]]
            self.assertEqual(sorted(i["kind"] for i in required), ["run", "strength", "strength", "strength"])
            run = next(i for i in required if i["kind"] == "run")
            self.assertEqual((run["type"], run["max_distance_m"], run["target"]["hr_bpm"][1]), ("easy", 7000, 150))
            for bonus in (i for i in items if i not in required):
                self.assertIs(bonus["required"], False, bonus["id"])

    def test_every_bonus_kind_of_the_plan_is_present(self):
        items = [i for d in built() for i in d["items"]]
        ids = {i["id"].split("-", 3)[3] for i in items if "id" in i}
        self.assertEqual(ids, {"easy-run", "yoga-mobility", "hiit-off-feet", "hiit-class", "mini-run", "long-ride"})
        hiit = next(i for i in items if i.get("id", "").endswith("hiit-off-feet"))
        work = next(s for s in hiit["steps"] if s["t"] == "work")
        self.assertEqual((work["reps"], work["dur_s"], work["hr_bpm"], work["rec"]["dur_s"]), (4, 240, [181, 200], 180))
        self.assertTrue(hiit["low_impact"])
        ride = next(i for i in items if i.get("id", "").endswith("long-ride"))
        self.assertEqual((ride["modality"], ride["target"]["hr_bpm"][1]), ("bike", 146))
        self.assertEqual(next(i for i in items if i.get("id", "").endswith("hiit-class"))["modality"], "class")

    def test_no_intensity_before_a_leg_session_and_none_on_the_feet(self):
        # Every full body has legs, so no hard item the day before one: Sun (Mon), Tue (Wed), Thu (Fri).
        for d in built():
            weekday = datetime.date.fromisoformat(d["date"]).weekday()
            for item in d["items"]:
                hard = item.get("modality") == "class" or any(s.get("hr_bpm", [0, 0])[0] >= 180 for s in item.get("steps", []))
                if weekday in (6, 1, 3):
                    self.assertFalse(hard, (d["date"], item["id"]))
                if hard:
                    self.assertEqual(item["kind"], "cardio", "intensity stays off the feet")
                    self.assertFalse(item["required"])
        for d in built():
            for item in d["items"]:
                if item["kind"] == "run":
                    self.assertFalse(any(s.get("hr_bpm", [0, 0])[0] >= 160 for s in item.get("steps", [])))

    def test_high_intensity_every_7_to_14_days_never_two_in_a_row(self):
        days = [d["date"] for d in built() for i in d["items"] if "hiit" in i.get("id", "")]
        gaps = [(datetime.date.fromisoformat(b) - datetime.date.fromisoformat(a)).days for a, b in zip(days, days[1:])]
        self.assertTrue(gaps and all(7 <= g <= 14 for g in gaps), (days, gaps))

    def test_heart_rate_never_above_the_assumed_max_of_200(self):
        hr_max = TEMPLATE["constants"]["hr_max"]
        self.assertEqual(hr_max, 200)

        def bands(node):
            if isinstance(node, dict):
                for k, v in node.items():
                    if k == "hr_bpm":
                        yield v
                    else:
                        yield from bands(v)
            elif isinstance(node, list):
                for v in node:
                    yield from bands(v)

        found = list(bands(built()))
        self.assertTrue(found)
        for lo, hi in found:
            self.assertLess(lo, hi)
            self.assertLessEqual(hi, hr_max)

    def test_january_agenda_is_the_four_weeks_after_the_first_file_with_the_new_run_rule(self):
        days = build_agenda(TEMPLATE, JANUARY, 4)["days"]
        self.assertEqual(COMMITTED_JANUARY.read_text(), render({"days": days}))
        self.assertEqual((days[0]["date"], days[-1]["date"], len(days)), ("2027-01-04", "2027-01-31", 28))
        runs = {d["date"]: i for d in days for i in d["items"] if i.get("id", "").endswith("easy-run")}
        self.assertEqual({k: v["max_distance_m"] for k, v in runs.items()},
                         {"2027-01-05": 7000, "2027-01-12": 7000, "2027-01-19": 7700, "2027-01-26": 8470})
        self.assertTrue(all(r["required"] and r["target"]["hr_bpm"] == [110, 150] for r in runs.values()))
        self.assertIn("10 %", runs["2027-01-19"]["note"])
        self.assertTrue(COMMITTED_JANUARY.read_text().isascii())

    def test_strides_start_in_mid_december_not_before(self):
        runs = {d["date"]: i for d in built() for i in d["items"] if i.get("id", "").endswith("easy-run")}
        self.assertEqual(len(runs), 4)
        for date, run in runs.items():
            self.assertEqual("lignes droites" in run["note"], date >= "2026-12-14", date)

    def test_ids_are_dated_and_unique_per_day(self):
        for d in built():
            ids = [i["id"] for i in d["items"] if "id" in i]
            self.assertEqual(len(ids), len(set(ids)))
            for i in ids:
                self.assertTrue(i.startswith(d["date"]) and len(i) <= 64, i)

    def test_builder_only_keys_never_reach_the_agenda(self):
        for d in built():
            for item in d["items"]:
                self.assertEqual([k for k in item if k.startswith("_")], [])

    def test_watch_facing_text_has_no_accents(self):
        self.assertTrue(COMMITTED.read_text().isascii())


class BuilderGuardsTest(unittest.TestCase):
    def test_start_must_be_a_monday(self):
        with self.assertRaisesRegex(ValueError, "Monday"):
            build_agenda(TEMPLATE, datetime.date(2026, 12, 8), 4)

    def test_weeks_are_bounded(self):
        for weeks in (0, 9):
            with self.assertRaisesRegex(ValueError, "weeks"):
                build_agenda(TEMPLATE, START, weeks)

    def test_a_run_ceiling_past_the_cap_follows_the_ten_percent_rule(self):
        # Owner's brief 2026-12-23: each run at most 10 % longer than the longest run of the last 30 days
        # (Frandsen 2025, PMID 40623829), one increase a week. The cap ends 2027-01-15 at 7000 m.
        def tuesday_runs(ceilings):
            tpl = copy.deepcopy(TEMPLATE)
            tpl["days"] = {d: [] for d in tpl["days"]}
            tpl["days"]["tue"] = [{"kind": "run", "type": "easy", "id": "r", "duration_min": 35, "required": True,
                                   "max_distance_m": c, "_from": f"2027-01-{day:02d}", "_until": f"2027-01-{day + 6:02d}"}
                                  for c, day in zip(ceilings, (5, 12, 19, 26))]
            return build_agenda(tpl, JANUARY, 4)["days"]
        ok = tuesday_runs([7000, 7000, 7700, 8470])
        self.assertEqual([i["max_distance_m"] for d in ok for i in d["items"]], [7000, 7000, 7700, 8470])
        for bad, message in (([7000, 7000, 7701, 8470], "more than 10 %"),       # 1 m over the longest of 30 days
                             ([7000, 7000, 8000, 8000], "more than 10 %"),       # a 14 % jump
                             ([7000, 7000, 7000, 9000], "more than 10 %")):      # 28 % over 7000
            with self.subTest(bad), self.assertRaisesRegex(ValueError, message):
                tuesday_runs(bad)

    def test_longest_run_m_anchors_the_day_before_the_range_whatever_the_cap_date(self):
        # A range starting 31 days after the cap must still judge its first run against constants.longest_run_m.
        tpl = copy.deepcopy(TEMPLATE)
        tpl["days"] = {d: [] for d in tpl["days"]}
        tpl["days"]["tue"] = [{"kind": "run", "type": "easy", "id": "r", "duration_min": 35, "required": True, "max_distance_m": 8470}]
        tpl["constants"]["longest_run_m"] = 7700
        self.assertEqual(build_agenda(tpl, datetime.date(2027, 2, 15), 1)["days"][1]["items"][0]["max_distance_m"], 8470)
        tpl["constants"]["longest_run_m"] = 7000
        with self.assertRaisesRegex(ValueError, "constants.longest_run_m"):
            build_agenda(tpl, datetime.date(2027, 2, 15), 1)

    def test_the_ceiling_may_rise_only_once_a_week(self):
        tpl = copy.deepcopy(TEMPLATE)
        tpl["days"] = {d: [] for d in tpl["days"]}
        run = {"kind": "run", "type": "easy", "duration_min": 35, "required": False}
        tpl["days"]["tue"] = [dict(run, id="a", max_distance_m=7700, _from="2027-01-19", _until="2027-01-19")]
        tpl["days"]["thu"] = [dict(run, id="b", max_distance_m=8470, _from="2027-01-21", _until="2027-01-21")]
        with self.assertRaisesRegex(ValueError, "one a week"):
            build_agenda(tpl, datetime.date(2027, 1, 18), 1)

    def test_run_and_cardio_items_must_state_required_explicitly(self):
        # No item is foundation by default: the plan says so, or the item is refused.
        for kind_item in ({"kind": "run", "type": "easy", "id": "x", "duration_min": 30},
                          {"kind": "cardio", "modality": "bike", "id": "x", "duration_min": 30},
                          {"kind": "run", "type": "easy", "id": "x", "duration_min": 30, "required": "yes"}):
            tpl = copy.deepcopy(TEMPLATE)
            tpl["days"]["mon"] = [kind_item]
            with self.subTest(kind_item), self.assertRaisesRegex(ValueError, "must say required: true"):
                build_agenda(tpl, START, 1)

    def test_every_template_item_and_every_built_item_states_it(self):
        for name, items in TEMPLATE["days"].items():
            for item in items:
                if item["kind"] != "strength":
                    self.assertIsInstance(item.get("required"), bool, f"{name} {item.get('id')}")
        for d in built():
            for item in d["items"]:
                if item["kind"] != "strength":
                    self.assertIsInstance(item["required"], bool, item["id"])

    def test_the_foundation_is_exactly_three_full_bodies_and_the_easy_run(self):
        for week in range(4):
            items = [i for d in built()[week * 7:(week + 1) * 7] for i in d["items"]]
            foundation = [i for i in items if i["kind"] == "strength" or i["required"] is True]
            self.assertEqual([(i["kind"], i.get("type")) for i in foundation],
                             [("strength", None), ("run", "easy"), ("strength", None), ("strength", None)])

    def test_duplicate_ids_on_a_day_are_refused(self):
        tpl = copy.deepcopy(TEMPLATE)
        tpl["days"]["mon"] = [{"kind": "run", "type": "easy", "id": "x", "duration_min": 30, "required": False},
                              {"kind": "run", "type": "easy", "id": "x", "duration_min": 30, "required": False}]
        with self.assertRaisesRegex(ValueError, "duplicate"):
            build_agenda(tpl, START, 1)

    def test_from_until_and_weeks_select_items(self):
        tpl = {"constants": {"run_cap_until": "2030-01-01"}, "days": {d: [] for d in ("mon", "tue", "wed", "thu", "fri", "sat", "sun")}}
        tpl["days"]["mon"] = [{"kind": "strength", "ref": "next", "_weeks": [2]},
                              {"kind": "strength", "ref": "A", "_from": "2026-12-14", "_until": "2026-12-14"}]
        days = [d for d in build_agenda(tpl, START, 3)["days"] if d["items"]]
        self.assertEqual([(d["date"], [i["ref"] for i in d["items"]]) for d in days], [("2026-12-14", ["next", "A"])])


if __name__ == "__main__":
    unittest.main()
