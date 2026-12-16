# work-the-fuck-out

Personal training system on a Garmin Forerunner 965: a Connect IQ watch app that runs the gym
program (warm-ups, ramp-up sets, supersets, rest timers), logs reps and weight, and applies double
progression. Sessions are recorded as Garmin Strength activities.

What the project is for, and what it refuses to become, is in [VISION.md](VISION.md).

## Profiles

Everything personal lives in a profile, a folder under `profiles/`. Tools, the CLI, the lab and the watch build read the one named by `WTFO_PROFILE`, which `mise.toml` defaults to `starter`. To change it, put this in `mise.local.toml` (git-ignored):

```toml
[env]
WTFO_PROFILE = "mine"
```

- `mise run profile:new mine` copies the starter to `profiles/mine` with a fresh app id; edit its `program.json`, `loads.json`, `week_template.json` and `settings.json`. `mise run profile` shows the active one.
- `mise run sheet` renders the active profile's program (sessions, supersets, reps, RIR, rests, alternatives, loads) into `build/sheet.html`, a page that opens in a browser and prints. With `WTFO_URL` set it shows current loads from `wtfo context`. The `workout-sheet` skill tells an agent when to regenerate it.
- `settings.json`: `app_id` (32 hex characters, the watch tells apps apart by it), `app_name`, `watch_models` (Connect IQ device ids; the first is built), `timezone` (an IANA name, required; `mise run deploy` passes it to the Worker for its calendar days, which use Europe/Paris when the Worker is given none) and `signing_key` (`{"source": "generate"}`, or `sops` with a `sops_file` for an encrypted key that is never regenerated).
- The author's profile keeps the app id already on their watch and signs with a SOPS-encrypted key kept in a private repo, checked out next to this one (`WTFO_KEY_SOPS_FILE` overrides the path). Its build refuses to generate a key. Other profiles generate theirs in `.keys/<profile>.der`: back it up.
- The test suites always use the author's profile as their fixture, whatever profile is active. `mise run test:watch` signs with a throwaway key.
- Migrations are the author's history and stay as they are: `0005` seeds the author's 7 km run limit until 2027-01-15. Change it with `wtfo limits set` (see Safety limits).

## Layout

| Path | What |
|---|---|
| `profiles/author/` | the author's profile: program, loads, week template, dated agendas and `settings.json` (app id, app name, watch models, signing key source, timezone). The tests' fixture |
| `profiles/starter/` | the author's program with the personal numbers removed (start loads, heart rates, dates, sandal notes) and its own app id. The default profile |
| `tools/build_program.py` | flattens the active profile's program into per-session step lists for the watch and writes `watch/manifest.xml` |
| `tools/build_agenda.py` | builds a dated agenda file from the profile's week template |
| `watch/` | Connect IQ app (Monkey C) |
| `backend/` | Cloudflare Worker + D1: plan, workouts, agenda, run history, health, agent context API |
| `cli/wtfo` | command line for the owner and their agents (stdlib Python) |
| `backend/lab.sh` | local Worker (`wrangler dev`) seeded with the plan and today's agenda, for the simulator (`mise run lab-server`) |

## Build and test

Requirements: [mise](https://mise.jdx.dev) (`brew install mise`; do not pipe an install script into a shell),
OrbStack or another Docker, `openssl`, the FR965 device files from the Garmin SDK Manager, and the Mac
Connect IQ SDK for the simulator.

```sh
mise run setup    # mise install (node 22, python 3.12, sops, age, mtp-rs), Docker check, compile image, backend deps, git hooks, signing key
mise run doctor   # what only a person can do: Garmin SDK Manager sign-in and device files, Mac SDK
mise tasks        # every task with its description
```

Personal settings go in `mise.local.toml` (git-ignored). Other tasks: `mise run watch:install` (build and push to a plugged-in watch), `program`, `agenda <start> <weeks>`, `image`, `hooks`, `clean`.

```sh
mise run check   # every test suite + builds; the pre-push hook runs it (mise run hooks to enable)
mise run build   # build/muscu.prg (compiled in the container)
mise run demo    # build/muscu-demo.prg: autopilot walks through the screens in the simulator
mise run lab     # build/muscu-lab.prg: simulator build wired to `mise run lab-server` (see "Watch sync")
```

| Suite | Target | Runs in |
|---|---|---|
| program compiler | `mise run test:program` | host (Python) |
| Worker API | `mise run test:backend` | host (vitest in workerd, local D1) + type check |
| CLI end-to-end | `mise run test:e2e` | host: real `wrangler dev` + local D1 |
| watch logic | `mise run test:watch` | Mac simulator (the Linux one segfaults on Apple Silicon) |

CI (GitHub Actions) runs everything except the watch suite, which needs the Garmin device files
and the Mac simulator. `swift tools/simshot.swift` prints the simulator window id, for
`screencapture -l <id>`.

## Swapping an exercise (machine taken)

Every exercise lists `alternatives` in the program (same muscle group, other equipment, own `inc`/
`start`/`added`/`per_hand`; reps range, sets and RIR default to the original's). On the watch, BACK opens the
pause menu on a block intro, a set, or the rest before a new block: **Changer d'exercice** lists the alternatives (and the planned
exercise again) and swaps for the rest of the block. The rest before a block shows that block (its exercises with their
loads, and the first warm-up weight under the first exercise), and when it ends the watch goes straight to the block's
first set (its first warm-up set when it has one); swaps and **Passer le bloc** made during that rest act on the block it
previews. When a swap makes that list too long for the screen, the "+/- 15 s" hint is hidden so the list keeps its space; the countdown always stays. The first block after the warm-up still opens on its "Prepare le materiel" intro, and so does a block reached
with **Passer le bloc**, or with **Passer l'etape** on the last set of the block before it. A swapped set is logged under the key
`<planned key>~<slug>` (e.g. `A.squat~hack-squat-machine`), so the existing `k` field of `POST
/v1/workouts` carries the swap and the API is unchanged. The alternative has its own weight and
progression. The planned exercise's weight, last reps, last weight and hint are left untouched whenever any of
its sets went to an alternative; swapping back and finishing all its sets progresses it normally.

## Warm-up sets and last weights

A warm-up (ramp-up) set shows its load and reps, what that load is a share of, and the weight used last time:
`40 kg x6`, then `50% de 80 kg` (today's working weight, rounded down to the exercise's step), then
`Derniere fois 80 kg`. After double progression raised the weight, the two differ (`50% de 85 kg`, `Derniere fois
80 kg`). The last weight is the weight of the last set logged in the session the last reps come from; it is stored
when a session is saved, and the first start of a version that stores it reads it once from the sessions already
in the watch's history. While no weight is remembered for an exercise (never done, start 0 = calibrate), its warm-up
shows `50% de ta charge` and `Travail : poids ?` and takes the working weight with UP/DOWN (`+/- charge`); once one
is remembered, the warm-up only shows it (`START fait`) and the weight is changed on the working set.
An exercise with added load (`added` in loads.json, such as weighted pull-ups or dips) reads `Lest 0` at no added
load, on its warm-up and everywhere else; an exercise that is never weighted (`inc` 0) reads `poids du corps`.

## Agents: the wtfo CLI

```sh
cli/wtfo context --days 28     # plan, next session, recent workouts, progress, health
cli/wtfo plan push --note "…"  # compile the active profile's program and upload it as a new plan version
cli/wtfo workouts --since 2026-11-01
cli/wtfo health set 2026-11-27 metrics.json
```

Run plans (agenda). Dates are local calendar dates (YYYY-MM-DD); the server's "today" is in the Worker's time zone (the profile's `timezone`, default Europe/Paris).

```sh
cli/wtfo run add 2026-12-03 z2 --duration-min 45 --max-distance-m 7000 --hr 130-145 --pace 6:10-5:50 --note "calm"
cli/wtfo run add 2026-12-08 easy --duration-min 35 --max-distance-m 7000 --required   # a foundation run
cli/wtfo agenda push agenda.json      # or pipe JSON on stdin; replaces the listed days
cli/wtfo agenda push profiles/author/agendas/agenda_2026-12-07.json   # the endurance plan, see "Endurance plan" below
cli/wtfo agenda show --from 2026-12-01 --to 2026-12-14 [--json]
cli/wtfo agenda today [--date 2026-12-03] [--json]   # one day as the watch sees it
cli/wtfo agenda history [--from D] [--to D] [--json]   # versions of days that a push replaced
cli/wtfo limits show                  # the safety limits the server enforces
cli/wtfo limits set run-max-distance --meters 7000 --until 2027-01-15   # owner only, see "Safety limits"
```

- `run add DATE TYPE` (`z2 easy tempo interval long recovery free`) needs `--duration-min` or
  `--distance-m`. It reads that day, adds the run and sends the day back, so the day's other items
  (strength, anything else) are kept. It picks a free id (`DATE-TYPE-N`) unless `--id` is given.
  `--dry-run` prints the day it would send. A run is a bonus (optional) unless `--required`: only the
  foundation of the week is required, see "Foundation and bonus". `--max-distance-m N` sets the ceiling of a
  run planned by duration, which the run limit asks for.
- `--pace M:SS-M:SS` is per km and stored as seconds (`6:10` = 370); `--hr LOW-HIGH` in bpm. Either
  order is accepted and sorted. Nonsense (`6:75`, `fast`, one end only, out of range) exits 1 with a message.
- `agenda push` takes `{"days": [{"date": "...", "items": [...]}]}` and passes every item through
  to the server, which validates it (any kind the server accepts, e.g. interval `steps`).
- Agent-friendly: no prompts, exit code 0/1, errors on stderr, the token is never printed.
  `agenda show` and `agenda today` print text; add `--json` for the raw response.

Config: `WTFO_URL` and `WTFO_TOKEN`, or an optional SOPS-encrypted `secrets/wtfo.enc.yaml` (keys `url`, `agent_token`) that you create yourself.
The agent token can do everything; the watch token only reads the plan and uploads workouts.

The deployed API sits behind Cloudflare Access (service tokens). When `WTFO_CF_ACCESS_CLIENT_ID` and
`WTFO_CF_ACCESS_CLIENT_SECRET` are set, or `cf_access_client_id` and `cf_access_client_secret` are in
`secrets/wtfo.enc.yaml`, the CLI sends them as `CF-Access-Client-Id` / `CF-Access-Client-Secret` on every
request (environment first, then the file). They are optional (not needed against a local Worker); giving only
one of the two is an error, and neither is ever printed. A 401/403 that does not come from the API itself
(the Access page, not JSON) is reported as "blocked before the API". `WTFO_SECRETS_FILE` points the CLI at
another secrets file (tests use it).

## Agenda: run, cardio and strength items

The agent plans dated days with `PUT /v1/agenda` (agent token; replaces the listed days atomically; the body
is `{"days": [...]}` and nothing else). `GET /v1/agenda` (agent) reads them back, `GET /v1/today?date=YYYY-MM-DD` (watch or agent; the caller
sends its own local date) serves one day, and `context.agenda` carries the next 7 days. Each day holds
up to 10 items of three kinds:

- `run`: `type` (z2, easy, tempo, interval, long, recovery, free), `duration_min` or `distance_m`,
  optional `target` (`zone` 1..5, `hr_bpm`, `pace_s_per_km`), interval `steps` and `max_distance_m`
  (1..100000: a ceiling on a run planned by duration or steps, for example 7 km while the feet adapt to
  sandals; rejected next to `distance_m`) and `required` (default false, see "Foundation and bonus").
- `cardio`: any other planned session: other cardio (for example when the legs are tired after heavy
  squats), and non-cardio bonus sessions told apart by `modality`.
  `modality` (skierg, bike, indoor-bike, elliptical, stairs, rower, yoga, mobility, class, other; `yoga`
  also covers Pilates, `mobility` stretching, `class` a group class such as RPM or Hyrox),
  `duration_min` or `distance_m` (exactly one, same limits as runs: 1..600 min, 1..100000 m; with `steps`
  both may be left out), optional `name`, `target` (`zone` 1..5, `hr_bpm` `[low, high]`; no pace),
  interval `steps` (same shape as run steps, without pace: for example 4 x 4 min hard on a bike, off the
  feet), `note` (max 500 chars), `required` (default false), `low_impact` (boolean, flag only), `id`.
  The same modalities are accepted by `POST /v1/runs`, so a done yoga class or Hyrox session is recorded
  and matched like any other cardio.
- `strength`: `ref` a session id or `next`.

Validation is strict: unknown keys and out-of-range values are rejected with 400, never clamped.
`id` (letters, digits and `. _ ~ -`, max 64) is unique per day across run and cardio items.
`required` tells the foundation from the bonus, see the next section. `agenda show` prints `required` or
`optional` on every run and cardio item.

```json
{"days": [{"date": "2026-12-03", "items": [
  {"kind": "cardio", "modality": "skierg", "name": "Easy SkiErg", "duration_min": 30,
   "target": {"zone": 2, "hr_bpm": [120, 140]}, "note": "Legs tired after squats", "low_impact": true}
]}]}
```

### Foundation and bonus

The foundation of a week is three full-body sessions and one easy run; everything else (high-intensity cardio,
long easy rides, yoga, mobility, a second run) is bonus: offered, never mandatory (VISION.md). So an item is
foundation only when the plan says so: a strength item always is, a `run` or `cardio` item is only with
`required: true`, and leaving `required` out means `false`, a bonus. Items stored before this default changed kept
the value that was written into them (the old default, `true`, was stored explicitly), so they read the same;
re-push a day to change one. A skipped foundation session is rescheduled and the plan adapted around it; a
skipped bonus is never owed and never rescheduled.

`GET /v1/context` makes the difference readable in `agenda.days` and `agenda.recent.days`: every item carries
`required` (true for a strength item and a required run or cardio), `status` (`done`, `skipped` once the day is
over, `pending`) and `owed`, which is true only for a skipped foundation item (to reschedule). Each day's
`summary` splits the skips into `skipped_foundation` and `skipped_bonus` (`skipped` is their sum).

### Agenda safety: no rewriting the past, history, limits

An autonomous coach writes the agenda, so the server bounds what a write can do.

- **Past days are refused.** `PUT /v1/agenda` answers 400 with the reason for any listed day before today
  (the Worker's time zone, the mirror of the run history's refusal of a date more than one day ahead), including to clear
  one. Today and later days can be written and rewritten; what happened on a past day is recorded by
  `POST /v1/runs` and `POST /v1/workouts`, not by editing the plan. One past day refuses the whole request.
- **A replaced day is kept.** When a push replaces a day that held items and the new items differ, the items it
  replaces go to `agenda_history` (migration 0004). Pushing the same plan again changes nothing and keeps
  nothing. `GET /v1/agenda/history?from=&to=` (agent, default today..+14 days, 366 days at most) lists the
  versions, newest first within a day: `{id, date, replaced_at, items}`. `wtfo agenda history` prints them. To
  undo a change, push a version's `items` back (that replaces the day again, and the version it replaced is
  kept in turn).
- **Safety limits are data the server enforces.** See below.

## Safety limits

Limits are rules the coach cannot talk its way around: `PUT /v1/agenda` checks every run item against them and
refuses with 400 and the reason, never clamping or rewriting the item. They live in the `limits` table
(migration 0005, append only: the latest row of a name is the current limit, older rows are the history) and are
read with `GET /v1/limits` (agent) and in `GET /v1/context` as `limits`, so the coach sees them before it writes.

| Limit | Value shipped | Meaning |
| --- | --- | --- |
| `run_max_distance_m` | 7000 m until 2027-01-15 | no `run` agenda item on a day up to and including that date may allow more than that distance |

A run's distance is bounded by its `distance_m`, its `max_distance_m` ceiling, or, when every step is given by
distance, the sum of its steps (the largest of those that apply). A run that nothing bounds (planned by duration or
steps only, no ceiling) is refused too, because it cannot be shown to respect the limit: give it a
`max_distance_m`. Cardio, strength and days after the date are not affected. The 7 km limit comes with the
migration (three months of barefoot sandals, VISION.md), so it is active from the first deploy.

It is changed in one place only: `PUT /v1/limits/:name` with `{"value": meters, "until": "YYYY-MM-DD", "note": ...}`,
which `wtfo limits set run-max-distance --meters N --until YYYY-MM-DD [--note TEXT]` wraps. The response carries the
previous value and `GET /v1/limits` lists the history. An agenda push cannot set or change a limit: its body takes
`days` and nothing else, and a day takes `date` and `items`. This is the owner's command; the coach does not run
it. (The agent token is the only one there is, so that rule is a convention of the coach's policy, not a
credential; a second token would be needed to make it a mechanism.) Setting `until` to a past date ends a limit.

**Stop on unusual pain is not a limit the server can check.** It stays a human rule: the owner stops a session on
unusual pain in the foot, calf or Achilles tendon, and the coach says so in the notes of the sessions concerned
(the weekly template's run notes do). There is no mechanism for it and none is planned.

## Endurance plan: weekly template and the 4-week agenda

The accepted plan (2026-12-01) is data, not prose. `profiles/author/week_template.json` (the starter has its own, without the author's numbers) holds the week as agenda
items; its `_doc` lists the rules (placement, heart-rate numbers with max 200, the 7 km cap until
2027-01-15, strides from 2026-12-14, one high-intensity session every 7-14 days off the feet).

- Foundation, required: 3 full bodies (Mon, Wed, Fri; strength `ref: next`, the A-B-C rotation picks the
  session) and one easy run on Tuesday (35 min, HR 110-150, `max_distance_m` 7000, `required: true`).
- Bonus, `required: false`: Thursday yoga or mobility, Saturday a high-intensity session (week 1: 4 x 4 min
  at HR 181+ on an indoor bike with 3 min recovery, as `steps`; week 3: a group class; weeks 2 and 4: a
  very easy mini-run), Sunday a long easy ride (90 min up to 3 h, HR under 146).
- Calf and foot strengthening is in the full-body sessions, not in the agenda (`program.json` of the profile:
  B and C).

```sh
mise run agenda 2026-12-07 4     # writes profiles/<profile>/agendas/agenda_2026-12-07.json
cli/wtfo agenda push profiles/author/agendas/agenda_2026-12-07.json
```

Every run and cardio item in the template says `required: true` or `required: false` itself; the builder refuses
one that does not, so nothing is foundation by default. The builder needs a Monday, refuses a distance cap past
its end date (set the +10 % per week progression in the template first), and a test checks the committed file equals the builder's output. The Worker's
tests PUT the committed file, and the CLI end-to-end test pushes it through `wtfo agenda push`, so the
backend accepts it as is once deployed. Push it on or before its first day: the server refuses days before today
(the CLI test moves the file by whole weeks for that reason). The watch shows today's items (see "Watch sync").

## Run history: what was actually done

The agenda says what was planned; run history records what happened, so the agent can adapt when a
session was skipped or replaced (a treadmill run then a SkiErg session, no session the day before).
Strength sessions already come from `POST /v1/workouts`; this adds runs and other cardio.

- `POST /v1/runs` (agent or watch token) records one done activity. Body, all strict (unknown keys and
  out-of-range values are rejected with 400, never clamped):
  `kind` (`run` or `cardio`), `duration_s` (1..86400), and the date given one of two ways:
  `date` (`YYYY-MM-DD`) with optional `start_time` (`HH:MM`), or `started_at` (epoch seconds), from which
  the backend derives both in the Worker's time zone (default Europe/Paris). Optional: `modality` (cardio only, required there: same list as
  agenda cardio), `distance_m` (0..200000), `avg_hr`, `max_hr` (30..250, max >= avg), `avg_pace_s_per_km`
  (runs only, 60..3600), `source` (`garmin`, `watch`, `manual`; default `watch` for the watch token, `manual`
  for the agent), `garmin_activity_id` (1..32 of letters, digits, `_`, `-`; a number is accepted),
  `note` (max 500). Returns 201 with the stored record, `planned` and `agenda_item_id`.
- Idempotent: the same `garmin_activity_id`, or the same `date` + `start_time` + `kind`, is the same
  activity. A repeat returns 200 with `duplicate: true` and the first record; nothing is overwritten.
- `GET /v1/runs?from=YYYY-MM-DD&to=YYYY-MM-DD` (agent token only; local dates, inclusive; default the last
  28 days; at most 366 days), newest first.

Dates are local calendar dates (the Worker's time zone, default Europe/Paris) of the moment the activity **started**; the watch sends its own
date. A run that starts at 23:50 and ends after midnight belongs to the day it started. If a sender gives
both `started_at` and `date`/`start_time` and they disagree in that time zone (for example a date taken after
midnight), the request is rejected. Dates more than one day in the future are rejected.

**Matching (planned or unplanned).** A done run or cardio session matches an agenda item of the same kind on
the same local date; no item means `planned: false`, `agenda_item_id: null` (an extra session). With several
items, the day's activities are taken in start order and each claims the closest free item: same modality
(cardio), then fewest target bands (HR, pace) the averages fall outside of, then the smallest relative gap in
duration or distance, then the earliest slot. An item is claimed once, so a second run on a one-run day is the
extra one. The result does not depend on the order records arrive in, and it is recomputed for the days a
`PUT /v1/agenda` replaces, so re-planning a day (today or later) updates the flags of the runs already on it.

**For the agent.** `GET /v1/context` gains `runs` (runs of the window, `days` default 28, newest first) and
`agenda.recent`: the last 14 days up to today, each day listing its agenda `items` (each with `id` and
`status`: `done`, `skipped` once the day is over, `pending` for today and later), the `done` sessions (runs,
cardio and strength workouts, each with `planned` and `agenda_item_id`) and a `summary`
(`planned`, `done`, `skipped`, `skipped_foundation`, `skipped_bonus`, `extra`; each item also has `required` and
`owed`, see "Foundation and bonus"). Only days with an agenda item or something done are listed. The
`agenda.days` of the next 7 days carry the same `items` status and `summary`. Strength items have no id in
the agenda, so they are identified as `<date>-strength-<n>`; a strength workout matches a strength item
(same session first, then `next`, then any).

```json
{"kind": "cardio", "modality": "skierg", "date": "2026-12-03", "start_time": "18:05", "duration_s": 1800,
 "avg_hr": 131, "source": "garmin", "garmin_activity_id": "22334455667"}
```

## Install on the watch

By cable, from the Mac (Docker/OrbStack running):

```sh
mise run watch:install
```

It quits early, before the slow build, when Garmin Express or Garmin Connect is running (they hold the USB connection), no watch answers, or a signing key it would generate now meets an app of the same file name already on the watch (a new key would replace it with a different app). Otherwise it builds for the profile's watch (`mise run build`, which generates the signing key into `.keys/` on first run, or decrypts the author's), pushes `build/muscu.prg` to `/GARMIN/Apps/<app name in lowercase>.prg` (`muscu.prg` for the author profile, `wtfo.prg` for the starter) with `mtp-rs put --replace --verify`, lists the folder back and prints the next steps: unplug the cable, and close and reopen the app if it was running. A signing key it decrypted for the run is deleted afterwards. `mtp-rs` comes from `mise install` (a prebuilt release, no Rust toolchain needed).

Why `mtp-rs`: OpenMTP 3.3.0 on the owner's Mac listed the watch but could not open its folders, and libmtp's `mtp-sendfile` was refused by the watch. `mtp-rs` worked (verified 2026-12-06). To do it by hand: quit the Garmin apps, then `mtp-rs put build/muscu.prg /GARMIN/Apps/<app name in lowercase>.prg --replace --verify` (`muscu.prg` for the author profile, `wtfo.prg` for the starter) (mind the case of `/GARMIN/Apps`) and `mtp-rs ls /GARMIN/Apps`.

Saved weights and history survive an update as long as the build is signed with the same key
(`.keys/<profile>.der`, back it up and never regenerate it: a new key makes the watch treat it as another
app and drop them). A saved weight always wins over the program's start load, so a new `start` in
the profile's `loads.json` only applies to exercises with no saved weight yet; to move a running exercise
to a new load, change it on the watch.

## Run your own

The author's own setup is the `author` profile, published as an example; the `starter` profile is the same program without their numbers. To run it for yourself:

1. **Profile.** `mise run profile:new mine`, then set `WTFO_PROFILE = "mine"` in `mise.local.toml`. The copy has its own app id, and `mise run build` generates its signing key into `.keys/mine.der`. Back it up: a new key makes the watch treat the app as a different one and drop its saved weights and history.
2. **Worker.** In `backend/`, run `wrangler d1 create wtfo`, put the returned id in `wrangler.jsonc`, apply the migrations (`wrangler d1 migrations apply wtfo --remote`), set the secrets (`wrangler secret put AGENT_TOKEN`, `wrangler secret put WATCH_TOKEN`) and run `mise run deploy`, which passes the profile's `timezone` to the Worker as its `TIMEZONE` variable.
3. **CLI.** Set `WTFO_URL` and `WTFO_TOKEN` (add the Cloudflare Access variables if you put the Worker behind Access). Then `wtfo plan push` sends the profile's program.
4. **Program.** Edit the profile's `program.json`, `loads.json` and `week_template.json` to yours; the compiler and the CLI read them. Keep the exercise choices backed by studies you can cite.

The Connect IQ SDK is not part of this repository: the Docker image downloads it at build time, under Garmin's own terms. Do not redistribute a built image.

## Watch sync

The watch runs its built-in program on its own; when it can reach the server it also follows the server's plan.
Everything is best effort: any failure (no phone, no network, Access refused, bad answer) leaves the watch as it
was, with its weights and history intact.

- **On app start and on demand** (BAS, then `Synchro`; also whenever the settings change) it calls, one request
  at a time: `GET /v1/plan`; `GET /v1/plan/sessions/<id>` for every session only when the plan version differs
  from the installed one (all or none: a download that fails halfway keeps the previous program);
  `GET /v1/today?date=<watch local date>`; then `POST /v1/workouts` for every record the server has not
  confirmed. A plan only replaces sessions, names and rotation (`Program.mc`): working weights, last reps, last weights, hints,
  rotation pointer and history are never touched. Without a plan, or offline, the built-in program runs.
- **After a session is saved** the record is queued and uploaded at once (body = the history record, plus
  `plan_version` when a server plan was in force). Unsent records wait in the queue and go up at the next sync,
  oldest first. The server ignores a repeat (same session, same start), so a lost answer just means a resend.
  A record the server refuses for good (400/413/422) leaves the queue but stays in the watch's history;
  any other failure (offline, 401/403, 404, 429, 5xx) keeps it queued. Records saved before this version
  existed are all uploaded once, the first time sync is configured.
- **Home screen**: `Aujourd'hui` and the strength session planned for today (START begins it) when the
  agenda has one, else `Prochaine seance` as before; runs and other cardio planned today are listed below it,
  for example `Course Z2 45 min` / `FC 130-145  max 7 km` (heart-rate band and `max_distance_m` cap; cardio shows
  its name or modality). The last line says how the sync went (`synchro ok - plan 3`, `hors ligne`,
  `acces refuse`, `reponse invalide`) and how many records are waiting. The run "coach" data field is not part
  of this.
- **Settings** (Connect IQ app settings, `resources/settings/settings.xml`): `URL du serveur`, `Jeton de la
  montre` (the server's watch token), and the Cloudflare Access service token `Client Id` / `Client Secret`,
  sent as `CF-Access-Client-Id` / `CF-Access-Client-Secret` on every request when set. Empty URL or token =
  no sync. `Communications` is declared in the manifest. Garmin Connect (phone) only offers an app's
  settings for apps installed through the Connect IQ Store (a private/beta listing is enough): a plain sideloaded
  `.prg` has no settings screen, so the watch stays offline until the app is listed.
  Not verified on a real watch yet.
- **Limits**: a stored value is capped around 8 kB and a session is 7+ kB, so sessions are stored in chunks
  (`Program.mc`); the CLI end-to-end suite asserts the served sessions stay under 8000 bytes and within the chunk limits.
  A response too big for the watch (`reponse invalide`, code -402) keeps the built-in program.

Tests: the watch suite (`mise run test:watch`, `SyncTests.mc`) runs the whole flow against a scripted server
(plan install, offline, Access refused, half-downloaded plan, queue and retry, home items); the CLI end-to-end
suite replays the same requests against a real Worker (`test_9_the_watch_sync_sequence`) and checks the
Access headers with a stub server. To see it in the simulator against a real local Worker:

```sh
mise run lab-server   # Worker + local D1 on localhost:8787, plan pushed, today's agenda seeded (stays in the foreground)
mise run lab          # build/muscu-lab.prg: settings default to that server (throwaway e2e tokens), prints sync steps
```

then in the simulator turn **Use Device HTTPS Requirements** off (Settings menu; the lab server is plain http,
the simulator otherwise answers every request with -1001) and load `build/muscu-lab.prg`
(`monkeydo build/muscu-lab.prg fr965`). The lab build logs one `sync: ...` line per answer in the console, never a
header or token, and saves one short session 8 seconds after start to watch the upload arrive
(`wtfo workouts`). Real builds have no default URL or token and none of that code.
