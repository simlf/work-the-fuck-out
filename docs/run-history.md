# Run history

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
`owed`, see [agenda-and-limits.md](agenda-and-limits.md)). Only days with an agenda item or something done are listed. The
`agenda.days` of the next 7 days carry the same `items` status and `summary`. Strength items have no id in
the agenda, so they are identified as `<date>-strength-<n>`; a strength workout matches a strength item
(same session first, then `next`, then any).

```json
{"kind": "cardio", "modality": "skierg", "date": "2026-12-03", "start_time": "18:05", "duration_s": 1800,
 "avg_hr": 131, "source": "garmin", "garmin_activity_id": "22334455667"}
```

