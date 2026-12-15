#!/usr/bin/env python3
"""Render the active profile's training program as one printable HTML page (standard library only).

Reads  profiles/<profile>/program.json + loads.json (profile: --profile or WTFO_PROFILE)
Writes build/sheet.html (--out to change), a page that opens in a browser and prints (A4, each session starts a new page).

Shows every session: warm-up, blocks (straight or superset), sets x reps, RIR on the last set,
transition and rest times, ramp-up sets, alternatives and start loads.

With WTFO_URL set (and the wtfo CLI able to reach the Worker) the loads shown are the current ones from
`wtfo context` instead of the profile's start loads; without it, or if the call fails, the start loads are shown.
"""
import argparse
import html
import json
import os
import subprocess
import sys
from pathlib import Path

from build_program import slug
from wtfo_profile import ProfileError, load as load_profile

ROOT = Path(__file__).resolve().parent.parent
WTFO = ROOT / "cli" / "wtfo"

# Labels per program locale; an unknown locale falls back to English.
LABELS = {
    "en": {
        "warmup": "Warm-up", "ramp": "Ramp-up", "alts": "If the machine is taken", "superset": "Superset",
        "straight": "Straight sets", "rounds": "rounds", "sets": "sets", "rir": "RIR on the last set",
        "transition": "between exercises", "rest": "rest after each round", "side": "pause between sides",
        "per_side": "per side", "per_hand": "per hand", "calibrate": "find it in weeks 1-2", "bodyweight": "bodyweight",
        "load": "start", "current": "current", "step": "step", "cut1": "never cut", "cut2": "2 rounds if late",
        "cut3": "drop if late", "bonus": "Optional sessions", "rotation": "Rotation", "target": "Target",
        "min": "min", "cap": "hard cap", "hold": "hold", "reps": "reps", "of": "of the working weight", "kg": "kg",
        "round": "round", "general": "General warm-up", "specific": "Specific warm-up", "generated": "Generated from profile",
        "load_source": "Loads", "load_start": "start loads from the profile", "load_live": "current loads from wtfo context",
    },
    "fr": {
        "warmup": "Échauffement", "ramp": "Montée en charge", "alts": "Si la machine est prise", "superset": "Superset",
        "straight": "Séries enchaînées", "rounds": "tours", "sets": "séries", "rir": "RIR à la dernière série",
        "transition": "entre exercices", "rest": "repos après chaque tour", "side": "pause entre les côtés",
        "per_side": "par côté", "per_hand": "par main", "calibrate": "à trouver en semaines 1-2", "bodyweight": "poids du corps",
        "load": "départ", "current": "actuel", "step": "pas", "cut1": "jamais coupé", "cut2": "2 tours si en retard",
        "cut3": "à sauter si en retard", "bonus": "Séances optionnelles", "rotation": "Rotation", "target": "Durée visée",
        "min": "min", "cap": "plafond", "hold": "tenue", "reps": "reps", "of": "de la charge de travail", "kg": "kg",
        "round": "tour", "general": "Échauffement général", "specific": "Échauffement spécifique", "generated": "Généré depuis le profil",
        "load_source": "Charges", "load_start": "charges de départ du profil", "load_live": "charges actuelles de wtfo context",
    },
}


def fmt_num(x):
    return f"{x:g}"


def fmt_dur(s):
    s = int(s)
    if s >= 60 and s % 60 == 0:
        return f"{s // 60} min"
    if s > 60:
        return f"{s // 60} min {s % 60:02d} s"
    return f"{s} s"


def reps_text(ex, L):
    if "hold_s" in ex:
        return f"{L['hold']} {ex['hold_s']} s"
    if "reps_min" in ex:
        lo, hi = ex["reps_min"], ex["reps_max"]
        return f"{lo}" if lo == hi else f"{lo}-{hi}"
    if "reps" in ex:
        return str(ex["reps"])
    return ""


def load_text(spec, current, L):
    """spec has inc, start, added, per_hand (a loads.json entry or an alternative)."""
    inc = spec.get("inc")
    if inc is None:
        return ""
    if inc == 0:
        return L["bodyweight"]
    weight, tag = (current, L["current"]) if current is not None else (spec.get("start", 0), L["load"])
    if not weight:
        text = L["calibrate"]
    else:
        text = f"{'+' if spec.get('added') else ''}{fmt_num(weight)} {L['kg']}"
        if spec.get("per_hand"):
            text += f" {L['per_hand']}"
        text = f"{tag} {text}"
    return f"{text} · {L['step']} {fmt_num(inc)} {L['kg']}"


def live_loads(wtfo=WTFO, env=os.environ):
    """(last logged weight per compiled exercise key from `wtfo context`, warning).

    Returns ({}, None) when WTFO_URL is unset and ({}, warning) when the call or its reply is unusable,
    so the page falls back to the profile's start loads.
    """
    if not env.get("WTFO_URL"):
        return {}, None
    try:
        proc = subprocess.run([sys.executable, str(wtfo), "context"], capture_output=True, text=True, timeout=60)
    except (OSError, subprocess.SubprocessError) as err:
        return {}, f"wtfo context could not run ({type(err).__name__}), showing start loads"
    if proc.returncode != 0:
        lines = proc.stderr.strip().splitlines()
        return {}, f"wtfo context failed: {lines[-1] if lines else 'exit ' + str(proc.returncode)}; showing start loads"
    try:
        exercises = json.loads(proc.stdout)["exercises"]
        return {e["exercise"]: e["last_weight"] for e in exercises if e.get("last_weight") is not None}, None
    except (ValueError, KeyError, TypeError, AttributeError):
        return {}, "wtfo context gave an unexpected reply; showing start loads"


def esc(x):
    return html.escape(str(x), quote=True)


def exercise_html(sid, ex, loads, current, L):
    name = ex["name"]
    key = f"{sid}.{slug(name)}"
    parts = []
    spec = loads.get(name)
    if spec is None and "hold_s" not in ex:
        raise ValueError(f"'{name}' missing from loads")
    meta = []
    rt = reps_text(ex, L)
    meta.append(f"<b>{esc(rt)}</b>" + ("" if "hold_s" in ex else f" {L['reps']}") + (f" {L['per_side']}" if ex.get("per_side") else ""))
    if "rir_last_set" in ex:
        meta.append(f"{L['rir']}: {ex['rir_last_set']}")
    if ex.get("side_rest_s"):
        meta.append(f"{L['side']}: {ex['side_rest_s']} s")
    if spec is not None:
        t = load_text(spec, current.get(key), L)
        if t:
            meta.append(esc(t))
    parts.append(f"<div class='ex'><div class='name'>{esc(name)}</div><div class='meta'>{' · '.join(meta)}</div>")
    if ex.get("ramp"):
        ramp = ", ".join(
            f"{int(r['fraction'] * 100)} % × {r['reps']}" + (f" ({esc(r['note'])})" if r.get("note") else "") for r in ex["ramp"]
        )
        parts.append(f"<div class='ramp'>{L['ramp']}: {ramp}</div>")
    if ex.get("notes"):
        parts.append(f"<div class='notes'>{esc(ex['notes'])}</div>")
    alts = ex.get("alternatives") or []
    if alts:
        items = []
        for alt in alts:
            own = {k: alt[k] for k in ("reps_min", "reps_max", "hold_s") if k in alt}
            merged = own if own else ex
            bits = [esc(alt["name"])]
            rt2 = reps_text(merged, L)
            if rt2:
                side = f" {L['per_side']}" if alt.get("per_side", ex.get("per_side")) else ""
                bits.append(f"{esc(rt2)} {'' if 'hold_s' in merged else L['reps']}".strip() + side)
            lt = load_text(alt, current.get(f"{key}~{slug(alt['name'])}"), L)
            if lt:
                bits.append(esc(lt))
            items.append("<li>" + " · ".join(bits) + "</li>")
        parts.append(f"<div class='alts'>{L['alts']}:<ul>{''.join(items)}</ul></div>")
    parts.append("</div>")
    return "".join(parts)


def warmup_list(steps, L):
    items = []
    for s in steps:
        bits = [esc(s["name"])]
        if "reps" in s:
            bits.append(f"{s['reps']} {L['reps']}" + (f" {L['per_side']}" if s.get("per_side") else ""))
        dur = s.get("duration_s") or s.get("hold_s")
        if dur:
            bits.append(f"{dur} s")
        if s.get("sets"):
            bits.append(f"{s['sets']} {L['sets']}")
        if s.get("rest_s"):
            bits.append(f"{L['rest']}: {s['rest_s']} s")
        items.append("<li>" + " · ".join(bits) + "</li>")
    return f"<ul class='warm'>{''.join(items)}</ul>"


def block_html(sid, blk, loads, current, L):
    exs = blk["exercises"]
    sets = blk.get("sets") or exs[0].get("sets")
    if blk["type"] not in ("straight", "superset"):
        raise ValueError(f"block {blk['id']}: unknown type '{blk['type']}' (straight or superset)")
    sup = blk["type"] == "superset"
    head = [f"<b>{esc(blk['id'])}</b>", L["superset"] if sup else L["straight"]]
    if sets:
        head.append(f"{sets} {L['rounds'] if sup else L['sets']}")
    cut = blk.get("cut_priority")
    if cut:
        head.append(L[f"cut{cut}"])
    times = []
    if sup and blk.get("transition_s"):
        times.append(f"{L['transition']}: {blk['transition_s']} s")
    rest = blk.get("rest_after_round_s") or exs[-1].get("rest_after_round_s")
    if rest:
        times.append(f"{L['rest']}: {fmt_dur(rest)}")
    body = "".join(exercise_html(sid, e, loads, current, L) for e in exs)
    return (
        f"<section class='block {'sup' if sup else ''}'><div class='bhead'>{' · '.join(head)}"
        + (f"<span class='times'>{' · '.join(times)}</span>" if times else "")
        + f"</div>{body}</section>"
    )


def session_html(sess, general, loads, current, L):
    out = [f"<article class='session'><h2><span class='sid'>{esc(sess['id'])}</span> {esc(sess['name'])}</h2>"]
    if sess.get("target_min"):
        out.append(f"<p class='sub'>{L['target']}: {sess['target_min']} {L['min']}</p>")
    if general and "warmup_specific" in sess:
        out.append(f"<h3>{L['warmup']}</h3><p class='sub'>{esc(general['label'])}</p>"
                   + warmup_list(general["steps"], L))
        out.append(f"<p class='sub'>{L['specific']}</p>" + warmup_list(sess["warmup_specific"]["steps"], L))
    elif sess.get("warmup"):
        out.append(f"<h3>{L['warmup']}</h3>" + warmup_list(sess["warmup"], L))
    for blk in sess["blocks"]:
        out.append(block_html(sess["id"], blk, loads, current, L))
    out.append("</article>")
    return "".join(out)


STYLE = """
:root{--fg:#1b1f24;--muted:#5b6572;--line:#d8dee6;--accent:#0a66c2;--bg:#fff;--card:#f6f8fa}
@media(prefers-color-scheme:dark){:root{--fg:#e6e9ee;--muted:#9aa5b1;--line:#2d3640;--accent:#6cb2ff;--bg:#0f1318;--card:#171d24}}
*{box-sizing:border-box}body{font:15px/1.45 system-ui,sans-serif;color:var(--fg);background:var(--bg);max-width:900px;margin:0 auto;padding:24px}
h1{margin:0 0 4px}h2{margin:28px 0 4px;border-bottom:2px solid var(--accent);padding-bottom:4px}h3{margin:14px 0 4px}
.sid{background:var(--accent);color:var(--bg);border-radius:6px;padding:0 8px;margin-right:6px}
.sub,.foot{color:var(--muted);margin:2px 0}.warm{margin:4px 0 8px;padding-left:20px}
.block{background:var(--card);border:1px solid var(--line);border-left:4px solid var(--line);border-radius:8px;padding:8px 12px;margin:10px 0;break-inside:avoid}
.block.sup{border-left-color:var(--accent)}.bhead{color:var(--muted);display:flex;gap:8px;flex-wrap:wrap}.times{margin-left:auto}
.ex{padding:6px 0;border-top:1px dashed var(--line)}.ex:first-of-type{border-top:0}.name{font-weight:600}
.ramp,.notes,.alts{color:var(--muted);font-size:.87em}.alts ul{margin:2px 0;padding-left:18px}
@page{size:A4;margin:12mm}
@media print{body{max-width:none;padding:0;font-size:11px;--bg:#fff;--fg:#000;--card:#fff;--muted:#444}.session{break-before:page}.session:first-of-type{break-before:auto}.bonus{break-before:page}.bonus .session{break-before:auto}.bonus .session+.session{break-before:page}}
"""


def render(program, loads, current=None, profile_name=""):
    L = LABELS.get(program.get("locale", "en"), LABELS["en"])
    current = current or {}
    general = program.get("warmup", {}).get("general")
    body = [f"<h1>{esc(program['program'])}</h1>"]
    meta = []
    if program.get("target_duration_min"):
        lo, hi = program["target_duration_min"]
        meta.append(f"{L['target']}: {lo}-{hi} {L['min']}")
    if program.get("hard_cap_min"):
        meta.append(f"{L['cap']}: {program['hard_cap_min']} {L['min']}")
    if program.get("rotation_rule"):
        meta.append(f"{L['rotation']}: {esc(program['rotation_rule'])}")
    body.append(f"<p class='sub'>{' · '.join(meta)}</p>")
    for sess in program["sessions"]:
        body.append(session_html(sess, general, loads, current, L))
    bonus = program.get("bonus_sessions")
    if bonus:
        body.append(f"<div class='bonus'><h2>{L['bonus']}</h2>")
        body.extend(f"<p class='sub'>{esc(r)}</p>" for r in bonus.get("rules", []))
        for sess in bonus["sessions"]:
            body.append(session_html(sess, None, loads, current, L))
        body.append("</div>")
    src = L["load_live"] if current else L["load_start"]
    body.append(f"<p class='foot'>{L['generated']} “{esc(profile_name)}” · {L['load_source']}: {src}"
                + "</p>")
    lang = "fr" if L is LABELS["fr"] else "en"
    return (f"<!doctype html><html lang='{lang}'><meta charset='utf-8'><meta name='viewport' content='width=device-width,initial-scale=1'>"
            f"<title>{esc(program['program'])}</title><style>{STYLE}</style><body>{''.join(body)}</body></html>\n")


def main(argv):
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    ap.add_argument("--profile", help="profile name (default: WTFO_PROFILE)")
    ap.add_argument("--out", default=str(ROOT / "build" / "sheet.html"))
    args = ap.parse_args(argv)
    try:
        prof = load_profile(args.profile)
        program = json.loads(prof.program.read_text())
        loads = json.loads(prof.loads.read_text())
        current, note = live_loads()
        page = render(program, loads, current, profile_name=prof.name)
    except (ProfileError, OSError, ValueError, KeyError) as err:
        sys.exit(f"error: {err}")
    out = Path(args.out)
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(page)
    if note:
        print(f"warning: {note}", file=sys.stderr)
    print(f"wrote {out}")


if __name__ == "__main__":
    main(sys.argv[1:])
