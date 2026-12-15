#!/usr/bin/env python3
"""Build a dated agenda (the body of `PUT /v1/agenda`) from the active profile's week_template.json (profiles/NAME/, WTFO_PROFILE).

    python3 tools/build_agenda.py 2026-12-07 4            # writes profiles/NAME/agendas/agenda_2026-12-07.json
    python3 tools/build_agenda.py 2026-12-07 4 --out -    # prints it

START must be a Monday. Then send it with `cli/wtfo agenda push profiles/NAME/agendas/agenda_2026-12-07.json`.
The template's `_from`, `_until` and `_weeks` keys select which items apply on a date (see its `_doc`);
the builder strips them and prefixes each item id with the date. The server validates the items.
"""
import argparse
import datetime
import json
import sys
from pathlib import Path

from wtfo_profile import ProfileError, load as load_profile

WEEKDAYS = ["mon", "tue", "wed", "thu", "fri", "sat", "sun"]


def applies(item, date, week):
    if "_from" in item and date.isoformat() < item["_from"]:
        return False
    if "_until" in item and date.isoformat() > item["_until"]:
        return False
    return "_weeks" not in item or week in item["_weeks"]


def build_agenda(template, start, weeks):
    """{"days": [...]} for `weeks` weeks from the Monday `start` (a date)."""
    if start.weekday() != 0:
        raise ValueError(f"start {start} is a {start.strftime('%A')}, it must be a Monday")
    if not 1 <= weeks <= 8:
        raise ValueError("weeks must be 1..8")
    cap_until = template.get("constants", {}).get("run_cap_until")
    days = []
    for offset in range(weeks * 7):
        date = start + datetime.timedelta(days=offset)
        items = []
        for raw in template["days"][WEEKDAYS[date.weekday()]]:
            if not applies(raw, date, offset // 7 + 1):
                continue
            item = {k: v for k, v in raw.items() if not k.startswith("_")}
            if item["kind"] != "strength" and not isinstance(item.get("required"), bool):
                # The foundation (3 full bodies + the easy run) is what the plan says it is: never a default.
                raise ValueError(f"{date}: the {item.get('id', item['kind'])} item must say required: true (foundation) "
                                 "or required: false (bonus, never owed) in the profile's week_template.json")
            if cap_until and "max_distance_m" in item and date.isoformat() > cap_until:
                raise ValueError(f"{date}: the {item['id']} distance cap ends {cap_until}; "
                                 "set the progression (+10 % per week at most) in the profile's week_template.json first")
            if "id" in item:
                item["id"] = f"{date.isoformat()}-{item['id']}"
            items.append(item)
        ids = [i["id"] for i in items if "id" in i]
        if len(ids) != len(set(ids)):
            raise ValueError(f"{date}: duplicate item ids {ids}")
        days.append({"date": date.isoformat(), "items": items})
    return {"days": days}


def render(agenda):
    """JSON with one item per line: readable and diff-friendly."""
    days = []
    for day in agenda["days"]:
        items = ",\n".join("      " + json.dumps(i, ensure_ascii=False) for i in day["items"])
        days.append(f'    {{"date": "{day["date"]}", "items": [\n{items}\n    ]}}')
    return '{"days": [\n' + ",\n".join(days) + "\n]}\n"


def main(argv=None):
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("start", help="first Monday, YYYY-MM-DD")
    ap.add_argument("weeks", type=int, nargs="?", default=4)
    ap.add_argument("--profile", help="profile name (default: WTFO_PROFILE, else starter)")
    ap.add_argument("--template", type=Path, help="template file (default: the profile's week_template.json)")
    ap.add_argument("--out", help="output file, '-' for stdout (default profiles/NAME/agendas/agenda_START.json)")
    args = ap.parse_args(argv)
    try:
        prof = load_profile(args.profile)
        template = args.template or prof.week_template
        start = datetime.date.fromisoformat(args.start)
        agenda = build_agenda(json.loads(template.read_text()), start, args.weeks)
    except (ValueError, ProfileError, OSError) as err:
        sys.exit(f"error: {err}")
    text = render(agenda)
    if args.out == "-":
        sys.stdout.write(text)
    else:
        out = Path(args.out) if args.out else prof.agendas / f"agenda_{args.start}.json"
        out.parent.mkdir(parents=True, exist_ok=True)
        out.write_text(text)
        print(f"{out}: {len(agenda['days'])} days, {sum(len(d['items']) for d in agenda['days'])} items")


if __name__ == "__main__":
    main()
