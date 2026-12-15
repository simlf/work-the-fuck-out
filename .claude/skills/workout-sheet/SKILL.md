---
name: workout-sheet
description: Generate the printable workout sheet (build/sheet.html) from the active profile's program and hand the file to the person. Use when the person asks for their program, a workout page, a printout, or after the program or loads changed (plan push, edited program.json or loads.json, new profile).
---

# Workout sheet

`mise run sheet` renders the active profile (`WTFO_PROFILE`, default `starter`) into `build/sheet.html`: every session with warm-up, blocks, supersets, sets x reps, RIR, transition and rest times, ramp-up sets, alternatives and loads. The page opens in a browser and prints (A4, each session starts a new page).

## When to regenerate

- The person asks to see, print or share their program.
- `program.json` or `loads.json` of the profile changed, or a new plan was pushed with `wtfo plan push`. The old file is stale then.
- Before telling someone what is in a session, if `build/sheet.html` is older than the profile files.

## Steps

1. Pick the profile: `WTFO_PROFILE=<name> mise run sheet`, or `python3 tools/build_sheet.py --profile <name>`.
2. Optional, to show current loads instead of start loads: set `WTFO_URL` and `WTFO_TOKEN` (see `cli/wtfo`). The sheet then reads `wtfo context`; if that fails it prints a warning and shows the start loads. Say which one the page shows (its footer says it).
3. Hand the file over: give the person the path `build/sheet.html` (attach it where the chat allows), and tell them to open it in a browser or print it. Do not paste the HTML into the chat.

The script uses only the Python standard library. A missing exercise in `loads.json` stops it with an error; fix the profile, never the page.
