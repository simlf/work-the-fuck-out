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
            if "id" in item:
                item["id"] = f"{date.isoformat()}-{item['id']}"
            items.append(item)
        ids = [i["id"] for i in items if "id" in i]
        if len(ids) != len(set(ids)):
            raise ValueError(f"{date}: duplicate item ids {ids}")
        days.append({"date": date.isoformat(), "items": items})
    check_run_progression(days, template.get("constants", {}))
    return {"days": days}


def check_run_progression(days, constants):
    """After the cap date a run's ceiling may exceed the longest ceiling of the last 30 days by at most 10 %, and
    the longest may rise once per ISO week (Frandsen 2025, PMID 40623829). Needs constants.run_cap_until and
    longest_run_m (the longest run before the range); a template with no cap date has no rule to check."""
    cap_until = constants.get("run_cap_until")
    if not cap_until:
        return
    first = datetime.date.fromisoformat(days[0]["date"])
    history = [(first - datetime.timedelta(days=1), constants.get("longest_run_m", 0))]
    raised_weeks = set()
    for day in days:
        date = datetime.date.fromisoformat(day["date"])
        for item in day["items"]:
            ceiling = item.get("max_distance_m") if item["kind"] == "run" else None
            if ceiling is None:
                continue
            longest = max([m for d, m in history if (date - d).days <= 30] or [0])
            if date.isoformat() > cap_until:
                if ceiling * 10 > longest * 11:
                    raise ValueError(f"{date}: the {item['id']} ceiling {ceiling} m is more than 10 % over the longest run "
                                     f"of the last 30 days ({longest} m); raise it one step at a time in the profile's week_template.json "
                                     "(or set constants.longest_run_m to the longest run before this range)")
                week = date.isocalendar()[:2]
                if ceiling > longest:
                    if week in raised_weeks:
                        raise ValueError(f"{date}: the {item['id']} ceiling {ceiling} m is a second increase in the week of {date}; one a week at most")
                    raised_weeks.add(week)
            history.append((date, ceiling))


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
