#!/usr/bin/env python3
"""Flatten the training program into one linear step list per session for the watch app.

Reads  program/fullbody_abc_v2.json + program/loads.json
Writes watch/resources/program/*.json, watch/resources/program/program.xml
       and watch/source/generated/ProgramIndex.mc

Step types (compact keys, the watch has little memory):
  w  warm-up step     n name, lbl label, r reps | d duration s, ps per side
  r  ramp-up set      x exercise key, f fraction of working weight, r reps, i/c index/count
  i  block intro      xs exercise keys, rc rounds, ss 1 if superset (shown before the block)
  s  working set      x exercise key, rd/rc round index/count, j letter in superset, cut
Every step has b (block id) and rest (seconds of rest after it).

Alternatives (swap when a machine is taken): an exercise may list "alternatives" in the program.
Each becomes an extra entry in the session's "ex", keyed "<exercise key>~<slug>" (the part before
the "~" is the exercise it replaces) with "i" = its order in the menu. An alternative carries its
own load settings (never loads.json), so swapping cannot touch the original's progression. A
logged set uses the alternative's key, which already names the original.
Load keys: inc step, w0 start weight, add 1 = added to bodyweight, ph 1 = dumbbell lift, the logged
weight is one dumbbell (per hand).
To keep the session resource small (Connect IQ warns above 8 kB), an alternative leaves out what
it shares with the exercise it replaces: sets, rir, the reps range / hold when unchanged, and a
zero start weight. The watch fills them in from the key when it loads the session.
"""
import json
import re
import sys
import unicodedata
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "program" / "fullbody_abc_v2.json"
LOADS = ROOT / "program" / "loads.json"
OUT = ROOT / "watch" / "resources" / "program"
GEN_MC = ROOT / "watch" / "source" / "generated" / "ProgramIndex.mc"

RAMP_REST_S = 45
RAMP_LAST_REST_S = 60
RAMP_EST_WORK_S = 20
WARMUP_EST_REPS_S = 25


def slug(text):
    text = unicodedata.normalize("NFKD", text).encode("ascii", "ignore").decode()
    return re.sub(r"[^a-z0-9]+", "-", text.lower()).strip("-")


def warmup_step(raw, label, block, rest=0):
    step = {"t": "w", "n": raw["name"], "lbl": label, "b": block, "rest": rest}
    if "reps" in raw:
        step["r"] = raw["reps"]
    if "duration_s" in raw:
        step["d"] = raw["duration_s"]
    if "hold_s" in raw:
        step["d"] = raw["hold_s"]
    if raw.get("per_side"):
        step["ps"] = 1
    return step


ALT_SEP = "~"


def alternative_entry(orig_key, orig, raw, name, order):
    """Compiled entry of one alternative: the original's slot, with the alternative's own loads."""
    where = f"alternative '{raw.get('name')}' of '{name}'"
    if not raw.get("name") or raw["name"] == name:
        raise ValueError(f"{where}: needs a name different from the exercise")
    key = f"{orig_key}{ALT_SEP}{slug(raw['name'])}"
    entry = {"n": raw["name"], "i": order}
    if "hold_s" in raw or ("hold" in orig and "reps_min" not in raw):
        hold = raw.get("hold_s", orig.get("hold"))
        if hold != orig.get("hold"):
            entry["hold"] = hold
    else:
        lo, hi = raw.get("reps_min", orig.get("lo")), raw.get("reps_max", orig.get("hi"))
        if lo is None or hi is None:
            raise ValueError(f"{where}: needs reps_min and reps_max (the exercise is a hold)")
        if (lo, hi) != (orig.get("lo"), orig.get("hi")):
            entry["lo"], entry["hi"] = lo, hi
        if "inc" not in raw:
            raise ValueError(f"{where}: missing inc (0 = bodyweight)")
        if raw["inc"] > 0:
            entry["inc"] = raw["inc"]
            if raw.get("start", 0):
                entry["w0"] = raw["start"]
            if raw.get("added"):
                entry["add"] = 1
            if raw.get("per_hand"):
                entry["ph"] = 1
    if raw.get("per_side", "ps" in orig):
        entry["ps"] = 1
    if raw.get("notes"):
        entry["no"] = raw["notes"]
    return key, entry


def exercise_entry(session_id, raw, sets, loads):
    key = f"{session_id}.{slug(raw['name'])}"
    entry = {"n": raw["name"], "sets": sets}
    if "hold_s" in raw:
        entry["hold"] = raw["hold_s"]
    else:
        entry["lo"] = raw["reps_min"]
        entry["hi"] = raw["reps_max"]
        load = loads.get(raw["name"])
        if load is None:
            raise ValueError(f"'{raw['name']}' missing from loads")
        if load.get("inc", 0) > 0:
            entry["inc"] = load["inc"]
            entry["w0"] = load.get("start", 0)
            if load.get("added"):
                entry["add"] = 1
            if load.get("per_hand"):
                entry["ph"] = 1
    if raw.get("per_side"):
        entry["ps"] = 1
    if raw.get("notes"):
        entry["no"] = raw["notes"]
    if raw.get("side_rest_s"):
        entry["sr"] = raw["side_rest_s"]
    if "rir_last_set" in raw:
        entry["rir"] = raw["rir_last_set"]
    return key, entry


def build_session(sess, general_warmup, loads):
    sid = sess["id"]
    steps, ex = [], {}

    # Warm-up: general (A/B/C) then session-specific, or the bonus-session list.
    if "warmup_specific" in sess:
        rounds = general_warmup["rounds"]
        for rnd in range(1, rounds + 1):
            for raw in general_warmup["steps"]:
                steps.append(warmup_step(raw, f"Echauffement {rnd}/{rounds}", "W"))
        for raw in sess["warmup_specific"]["steps"]:
            steps.append(warmup_step(raw, "Echauffement specifique", "W"))
    else:
        for raw in sess.get("warmup", []):
            n = raw.get("sets", 1)
            for i in range(1, n + 1):
                steps.append(warmup_step(raw, f"Echauffement {i}/{n}", "W", raw.get("rest_s", 0)))

    blocks = sess["blocks"]
    for bi, block in enumerate(blocks):
        bid = block["id"]
        exercises = block["exercises"]
        if block["type"] == "straight":
            raw = exercises[0]
            sets, transition, rest_round = raw["sets"], 0, raw["rest_after_round_s"]
        else:
            sets, transition, rest_round = block["sets"], block["transition_s"], block["rest_after_round_s"]
        cut = block.get("cut_priority", 1)

        keys = []
        for raw in exercises:
            key, entry = exercise_entry(sid, raw, sets, loads)
            if key in ex:
                raise ValueError(f"duplicate exercise key {key}")
            ex[key] = entry
            keys.append(key)
            for order, araw in enumerate(raw.get("alternatives", []), 1):
                akey, aentry = alternative_entry(key, entry, araw, raw["name"], order)
                if akey in ex:
                    raise ValueError(f"duplicate alternative '{araw['name']}' of '{raw['name']}'")
                ex[akey] = aentry

        # Intro: what is coming (superset? which gear?) before any set of the block.
        intro = {"t": "i", "xs": keys, "rc": sets, "b": bid, "rest": 0}
        if len(keys) > 1:
            intro["ss"] = 1
        steps.append(intro)

        # Ramp-up sets for every exercise of the block, before its first round.
        ramps = []
        for raw, key in zip(exercises, keys):
            ramp = raw.get("ramp", [])
            for i, r in enumerate(ramp, 1):
                step = {"t": "r", "x": key, "f": r["fraction"], "r": r["reps"], "i": i, "c": len(ramp),
                        "b": bid, "rest": RAMP_REST_S}
                if r.get("note"):
                    step["no"] = r["note"]
                ramps.append(step)
        if ramps:
            ramps[-1]["rest"] = RAMP_LAST_REST_S
        steps.extend(ramps)

        last_block = bi == len(blocks) - 1
        for rd in range(1, sets + 1):
            for j, key in enumerate(keys):
                last_in_round = j == len(keys) - 1
                rest = rest_round if last_in_round else transition
                if last_block and rd == sets and last_in_round:
                    rest = 0
                step = {"t": "s", "x": key, "b": bid, "rd": rd, "rc": sets, "rest": rest, "cut": cut}
                if len(keys) > 1:
                    step["j"] = "abcdefgh"[j]
                steps.append(step)

    return {"id": sid, "name": sess["name"], "steps": steps, "ex": ex}


def estimate_s(session, raw_by_key):
    total = 0
    for st in session["steps"]:
        total += st["rest"]
        if st["t"] == "w":
            total += st.get("d", WARMUP_EST_REPS_S)
        elif st["t"] == "r":
            total += RAMP_EST_WORK_S
        elif st["t"] == "i":
            continue
        else:
            e = session["ex"][st["x"]]
            total += e.get("hold") or raw_by_key[st["x"]].get("est_work_s", 40)
    return total


def compile_program(program, loads):
    """Flatten a program into watch sessions. Returns [(session, estimated_minutes)]."""
    loads = {k: v for k, v in loads.items() if not k.startswith("_")}
    general = program["warmup"]["general"]
    out = []
    for sess in program["sessions"] + program.get("bonus_sessions", {}).get("sessions", []):
        session = build_session(sess, general, loads)
        raw_by_key = {}
        for block in sess["blocks"]:
            for raw in block["exercises"]:
                raw_by_key[f"{sess['id']}.{slug(raw['name'])}"] = raw
        out.append((session, estimate_s(session, raw_by_key) / 60))
    return out


def main():
    try:
        compiled = compile_program(json.loads(SRC.read_text()), json.loads(LOADS.read_text()))
    except ValueError as err:
        sys.exit(f"error: {err}")

    OUT.mkdir(parents=True, exist_ok=True)
    for old in OUT.glob("*.json"):
        old.unlink()

    built = []
    for session, mins in compiled:
        (OUT / f"s{session['id']}.json").write_text(json.dumps(session, ensure_ascii=False, separators=(",", ":")))
        built.append(session)
        print(f"{session['id']:>3}  {len(session['steps']):>3} steps  ~{mins:4.0f} min  {session['name']}")

    entries = "\n".join(f'    <jsonData id="s{s["id"]}" filename="s{s["id"]}.json"/>' for s in built)
    (OUT / "program.xml").write_text(f"<resources>\n{entries}\n</resources>\n")

    ids = ", ".join(json.dumps(s["id"]) for s in built)
    names = ", ".join(json.dumps(s["name"], ensure_ascii=False) for s in built)
    branches = "\n".join(
        f'        if (id.equals({json.dumps(s["id"])})) {{ return Rez.JsonData.s{s["id"]}; }}' for s in built)
    GEN_MC.parent.mkdir(parents=True, exist_ok=True)
    GEN_MC.write_text(f"""// Generated by tools/build_program.py. Do not edit.
import Toybox.Lang;

module ProgramIndex {{
    const IDS = [{ids}];
    const NAMES = [{names}];
    const ROTATION = ["A", "B", "C"];

    function res(id as String) as ResourceId? {{
{branches}
        return null;
    }}

    function nameOf(id as String) as String {{
        for (var i = 0; i < IDS.size(); i++) {{
            if (IDS[i].equals(id)) {{ return NAMES[i]; }}
        }}
        return id;
    }}
}}
""")


if __name__ == "__main__":
    main()
