# Agenda, endurance plan and safety limits

The agent plans dated days with `PUT /v1/agenda` (agent token; replaces the listed days atomically; the body
is `{"days": [...]}` and nothing else). `GET /v1/agenda` (agent) reads them back, `GET /v1/today?date=YYYY-MM-DD` (watch or agent; the caller
sends its own local date) serves one day, and `context.agenda` carries the next 7 days. Each day holds
up to 10 items of three kinds:

- `run`: `type` (z2, easy, tempo, interval, long, recovery, free), `duration_min` or `distance_m`,
  optional `target` (`zone` 1..5, `hr_bpm`, `pace_s_per_km`), interval `steps` and `max_distance_m`
  (1..100000: a ceiling on a run planned by duration or steps, for example 7 km while the feet adapt to
  sandals; rejected next to `distance_m`), `required` (default false, see "Foundation and bonus" below) and
  `recap`, which governs the [recap of the run](run-history.md#recap-of-a-planned-run): `false` writes nothing;
  a string (max 40 chars, for example `allure semi`) is **published** as the name of the target pace.
- `cardio`: any other planned session: other cardio (for example when the legs are tired after heavy
  squats), and non-cardio bonus sessions told apart by `modality`.
  `modality` (swim, skierg, bike, indoor-bike, elliptical, stairs, rower, climb, yoga, mobility, class, other; `yoga`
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
over, `pending`, or `replaced` when a record [stands for it](run-history.md)) and `owed`, which is true only for a
skipped foundation item (to reschedule). A cardio session replaces a strength session only when the owner says so for
that day; the coach never proposes it (VISION.md). Each day's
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

## A run as a Garmin workout file

`GET /v1/today/run.fit?date=YYYY-MM-DD` serves the day's first `run` item as a Garmin FIT workout file
(`application/vnd.ant.fit`), so a watch app can hand it to the native Run app. It takes the same date and tokens as
`GET /v1/today`; a day without a run answers 404.

- The workout is a running workout named after the run (`Course` without a name), with one step per `steps` entry,
  or a single step from `duration_min` or `distance_m` with the run's `target`. `reps` adds a repeat step over the
  step and its `rec`.
- A step has one target: the heart-rate band, else the pace band, else the zone (the run's own `target` only), else
  none. With `steps`, the run's `target` is not used.
- `max_distance_m` cannot end a timed step, so it is written with the run's `note` in the first step's note
  (`Max 7000 m. ...`). Past the 254 bytes a FIT field holds, the middle is replaced by ` ... `, so the cap and the note's
  last sentences stay.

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
2027-01-15, then the per-run rule below, strides from 2026-12-14, one high-intensity session every 7-14 days off the feet).

- Foundation, required: 3 full bodies (Mon, Wed, Fri; strength `ref: next`, the A-B-C rotation picks the
  session) and one easy run on Tuesday (35 min, HR 110-150, `max_distance_m` 7000 until 2027-01-15, `required: true`). After the cap each run is at most 10 % longer than the
  longest run of the last 30 days, with one increase a week (Frandsen 2025, PMID 40623829): the ceilings are 7700 m from
  2027-01-16 and 8470 m from 2027-01-23, and the builder refuses a range that breaks the rule. The agenda for 4 to 31 January 2027 is
  `profiles/author/agendas/agenda_2027-01-04.json`.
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
one that does not, so nothing is foundation by default. The builder needs a Monday, refuses a run past the cap date
whose ceiling is more than 10 % over the longest run of the last 30 days, or a second increase in one week, and a test checks the committed file equals the builder's output. The Worker's
tests PUT the committed file, and the CLI end-to-end test pushes it through `wtfo agenda push`, so the
backend accepts it as is once deployed. Push it on or before its first day: the server refuses days before today
(the CLI test moves the file by whole weeks for that reason). The watch shows today's items (see [watch-sync.md](watch-sync.md)).

