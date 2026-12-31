#!/usr/bin/env python3
"""Flatten the training program into one linear step list per session for the watch app.

Reads  profiles/<profile>/program.json + loads.json + settings.json (profile: --profile or WTFO_PROFILE)
Writes watch/resources/program/*.json, watch/resources/program/program.xml,
       watch/source/generated/ProgramIndex.mc, watch/manifest.xml (app id, devices from the profile),
       watch/resources/profile/profile.xml (app name), and from watch/drawings.json and art/png the
       exercise drawings (watch/resources/drawings/, watch/source/generated/Drawings.mc).
       All of these are git-ignored build outputs.
`--sessions-only --out DIR` writes just the session JSON files, for the Worker tests' fixture.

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
weight is one dumbbell (per hand). db and the session's tv are for the server's recap: the built-in program
leaves them out, and a synced watch downloads and ignores them.
To keep the session resource small (Connect IQ warns above 8 kB), an alternative leaves out what
it shares with the exercise it replaces: sets, rir, the reps range / hold when unchanged, and a
zero start weight. The watch fills them in from the key when it loads the session.
"""
import argparse
import json
import os
import re
import shutil
import sys
import unicodedata
from pathlib import Path
from xml.sax.saxutils import escape, quoteattr

from wtfo_profile import ProfileError, load as load_profile

ROOT = Path(__file__).resolve().parent.parent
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


def tonnage_attributes(entry, raw):
    """What only the session recap reads (backend/src/recap.ts): db 1 = one dumbbell."""
    if raw.get("one_dumbbell"):
        entry["db"] = 1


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
    tonnage_attributes(entry, raw)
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
    tonnage_attributes(entry, raw)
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

    # tv tells the recap that this compiler writes db, so that its absence means "no".
    return {"id": sid, "name": sess["name"], "tv": 1, "steps": steps, "ex": ex}


def for_watch(session):
    """The session as the watch build embeds it: without what only the server's recap reads, so that those
    attributes take nothing from the resource size the watch is limited by."""
    ex = {k: {a: v for a, v in e.items() if a != "db"} for k, e in session["ex"].items()}
    return {**{k: v for k, v in session.items() if k != "tv"}, "ex": ex}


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
            hold = e.get("hold")
            # A per-side hold is timed once per side on the watch.
            total += hold * (2 if "ps" in e else 1) if hold else raw_by_key[st["x"]].get("est_work_s", 40)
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


MANIFEST_TEMPLATE = ROOT / "watch" / "manifest.template.xml"
MANIFEST = ROOT / "watch" / "manifest.xml"
PROFILE_XML = ROOT / "watch" / "resources" / "profile" / "profile.xml"
# Exercise name -> "<set>/<drawing>"; the images of every drawing are art/png/<drawing>-<pose>.png.
DRAWINGS_TABLE = ROOT / "watch" / "drawings.json"
DRAWINGS_PNG = ROOT / "art" / "png"
DRAWINGS_OUT = ROOT / "watch" / "resources" / "drawings"
DRAWINGS_MC = ROOT / "watch" / "source" / "generated" / "Drawings.mc"


def write_manifest(settings):
    """watch/manifest.xml from the template: the profile's app id and devices."""
    products = "\n".join(f"            <iq:product id={quoteattr(m)}/>" for m in settings["watch_models"])
    text = MANIFEST_TEMPLATE.read_text().replace("@APP_ID@", settings["app_id"]).replace("@PRODUCTS@", products)
    MANIFEST.write_text(text)
    PROFILE_XML.parent.mkdir(parents=True, exist_ok=True)
    PROFILE_XML.write_text(f'<strings>\n    <string id="AppName">{escape(settings["app_name"])}</string>\n</strings>\n')


def drawing_poses(drawing):
    """The images of one drawing, in pose order."""
    return sorted(DRAWINGS_PNG.glob(f"{drawing}-[0-9].png"))


def write_drawings():
    """The watch's bitmap resources and the name lookup over them. Every drawing of the table goes in, not only the
    program's: a plan the watch syncs may name an exercise the built-in program does not have."""
    table = json.loads(DRAWINGS_TABLE.read_text())["exercises"]
    shutil.rmtree(DRAWINGS_OUT, ignore_errors=True)
    DRAWINGS_OUT.mkdir(parents=True)
    bitmaps, ids = [], {}
    for drawing in sorted({v.split("/")[1] for v in table.values()}):
        poses = drawing_poses(drawing)
        if not poses:
            raise ValueError(f"{DRAWINGS_TABLE.name}: no image for drawing '{drawing}' in art/png")
        ids[drawing] = []
        for png in poses:
            rid = "d_" + png.stem.replace("-", "_")
            shutil.copyfile(png, DRAWINGS_OUT / png.name)
            ids[drawing].append(f"Rez.Drawables.{rid}")
            bitmaps.append(f'    <bitmap id="{rid}" filename="{png.name}" packingFormat="png" dithering="none"/>')
    (DRAWINGS_OUT / "drawings.xml").write_text("<drawables>\n" + "\n".join(bitmaps) + "\n</drawables>\n")
    branches = "\n".join(
        f'        if (name.equals({json.dumps(name, ensure_ascii=False)})) {{ return [{", ".join(ids[v.split("/")[1]])}]; }}'
        for name, v in table.items())
    DRAWINGS_MC.parent.mkdir(parents=True, exist_ok=True)
    DRAWINGS_MC.write_text(f"""// Generated by tools/build_program.py from watch/drawings.json. Do not edit.
import Toybox.Lang;

module Drawings {{
    // The poses of the exercise the program calls `name`, or null when it has no drawing.
    function of(name as String) as Array<ResourceId>? {{
{branches}
        return null;
    }}
}}
""")


def beta_version(value):
    """WTFO_BETA as the number of the Store beta to build, 0 for any other build."""
    if not value:
        return 0
    if not (value.isascii() and value.isdigit() and int(value) > 0):
        raise ProfileError(f"WTFO_BETA must be the beta's version, a whole number from 1, not '{value}'")
    return int(value)


def build_settings(settings, beta):
    """The profile's settings for this build: the Store beta is another app, with its own id and name."""
    if not beta:
        return settings
    if "beta_app_id" not in settings:
        raise ProfileError("WTFO_BETA is set and the profile's settings.json has no beta_app_id")
    return {**settings, "app_id": settings["beta_app_id"], "app_name": f"{settings['app_name']} beta",
            "activity_name": activity_name(settings)}


def activity_name(settings):
    """What a recorded session is called before its letter; the same in the Store beta."""
    return settings.get("activity_name") or settings["app_name"]


def beta_id(settings):
    """The app id of the profile's Store beta, unless this build is that beta."""
    beta = settings.get("beta_app_id", "")
    return "" if beta == settings["app_id"] else beta


def main():
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--profile", help="profile name (default: WTFO_PROFILE, else starter)")
    ap.add_argument("--sessions-only", action="store_true", help="write only the session JSON files, into --out")
    ap.add_argument("--out", help="output folder of the session JSON files")
    args = ap.parse_args()
    try:
        prof = load_profile(args.profile)
        compiled = compile_program(json.loads(prof.program.read_text()), json.loads(prof.loads.read_text()))
        beta = beta_version(os.environ.get("WTFO_BETA"))
        settings = build_settings(prof.settings, beta)
    except (ProfileError, ValueError) as err:
        sys.exit(f"error: {err}")

    out = Path(args.out) if args.out else OUT
    out.mkdir(parents=True, exist_ok=True)
    for old in out.glob("*.json"):
        old.unlink()

    built = []
    for session, mins in compiled:
        if not args.sessions_only:
            session = for_watch(session)
        (out / f"s{session['id']}.json").write_text(json.dumps(session, ensure_ascii=False, separators=(",", ":")))
        built.append(session)
        print(f"{session['id']:>3}  {len(session['steps']):>3} steps  ~{mins:4.0f} min  {session['name']}")
    if args.sessions_only:
        return

    write_manifest(settings)
    try:
        write_drawings()
    except ValueError as err:
        sys.exit(f"error: {err}")
    print(f"profile {prof.name}: app {settings['app_name']} ({settings['app_id']}), devices {', '.join(settings['watch_models'])}")
    entries = "\n".join(f'    <jsonData id="s{s["id"]}" filename="s{s["id"]}.json"/>' for s in built)
    (out / "program.xml").write_text(f"<resources>\n{entries}\n</resources>\n")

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
    // The private Store beta this build can hand its server values to; "" in a build that has none, the beta included.
    const BETA_APP_ID = "{beta_id(settings)}";
    // The version of the Store beta, 0 in any other build (Beta.mc).
    const BETA_VERSION = {beta};
    // Followed by the session's letter, the name of the recorded activity (Workout.mc).
    const ACTIVITY_NAME = {json.dumps(activity_name(settings), ensure_ascii=False)};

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
