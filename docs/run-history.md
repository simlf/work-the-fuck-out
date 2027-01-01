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
  `note` (max 500), `replaces` (see [Replacing a planned session](#replacing-a-planned-session)), and these run facts, as a training platform such as intervals.icu holds them:
  `training_load` (integer 0..2000), `hr_zone_s` (seconds spent in each heart-rate zone, zone 1 first) and
  `hr_zone_bpm` (that day's upper bound of each zone in bpm, not decreasing), both arrays of 3..10 integers
  (seconds 0..86400 adding up to at most `duration_s`, bpm 30..250) and, when both are sent, of the same length;
  `rpe` (rated effort, 1..10), `feel` (1 best .. 5 worst), `elevation_gain_m` (0..10000), `avg_cadence_spm`
  (30..300). All are `null` when never sent. A run also takes `laps`: 1..500 of
  `{"duration_s": 0..86400, "distance_m": 0..200000}`, both required, in the order run. They are stored for the
  [recap](#recap-of-a-planned-run) and listed nowhere. Returns 201 with the stored record, `planned` and `agenda_item_id`.
- Idempotent: the same `garmin_activity_id`, or the same `date` + `start_time` + `kind`, is the same
  activity. A repeat returns 200 with `duplicate: true` and the first record; no stored value is overwritten.
  The exception is the run facts above and `laps`: a repeat fills those still `null` and leaves the others, so a
  daily job can backfill runs recorded before they existed.
- `DELETE /v1/runs/:id` (agent token only) removes a record with `source: manual` and matches its day again; it
  returns the removed record with `deleted: true`. A record from Garmin or the watch, or one with a
  `garmin_activity_id`, is refused (400); an unknown id is 404.
- `GET /v1/runs?from=YYYY-MM-DD&to=YYYY-MM-DD` (agent token only; local dates, inclusive; default the last
  28 days; at most 366 days), newest first, run facts included.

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

## Replacing a planned session

When the owner says a session stood for a planned one (a climb instead of a full body), record it with `replaces`:
the id of an agenda item of the same date, as `GET /v1/context` lists it (`<date>-strength-<n>` for strength). A
cardio session replaces a strength session only when the owner says so for that day; the coach never proposes it.

- The item must be neither done nor already replaced, otherwise the request is rejected (400).
- The item then has `status: replaced` and `owed: false`. The strength rotation does not move: `next_session` stays
  the session that was not done.
- The record matches no item (`planned: false`). It is not counted as an `extra` session while the item it names
  reads `replaced`; once that item is done after all, or is no longer on the day, it counts as one.
- A session done later that day claims an item that was not replaced first; when only the replaced one is free, it
  claims it and the item reads `done`.
- A repeat of a known activity never changes `replaces`. To take a replacement back, delete the record (`manual`, without a `garmin_activity_id`).
- `replaces` holds the item's id. A strength id is its position among the day's strength items, so re-planning the
  strength items of a day that has a replacement moves the replacement with the position.
- `GET /v1/today`, which the watch reads, still lists a replaced item.


**For the agent.** `GET /v1/context` gains `runs` (runs of the window, `days` default 28, newest first) and
`agenda.recent`: the last 14 days up to today, each day listing its agenda `items` (each with `id` and
`status`: `done`, `replaced`, `skipped` once the day is over, `pending` for today and later), the `done` sessions (runs,
cardio and strength workouts, each with `planned` and `agenda_item_id`) and a `summary`
(`planned`, `done`, `skipped`, `skipped_foundation`, `skipped_bonus`, `extra`; each item also has `required` and
`owed`, see [agenda-and-limits.md](agenda-and-limits.md)). Only days with an agenda item or something done are listed. The
`agenda.days` of the next 7 days carry the same `items` status and `summary`. Strength items have no id in
the agenda, so they are identified as `<date>-strength-<n>`; a strength workout matches a strength item
(same session first, then `next`, then any).

```json
{"kind": "cardio", "modality": "skierg", "date": "2026-12-03", "start_time": "18:05", "duration_s": 1800,
 "avg_hr": 131, "source": "garmin", "garmin_activity_id": "22334455667"}
{"kind": "run", "date": "2026-12-05", "start_time": "09:10", "duration_s": 2400, "avg_hr": 141, "training_load": 48,
 "hr_zone_s": [60, 1500, 700, 140, 0], "hr_zone_bpm": [122, 141, 156, 171, 190], "rpe": 5, "feel": 2,
 "elevation_gain_m": 40, "avg_cadence_spm": 170, "source": "garmin", "garmin_activity_id": "11223344556"}
```


## Recap of a strength session

`GET /v1/workouts/:id/recap` (agent token only; `id` as listed by `GET /v1/workouts`) answers what to publish about one recorded session: `id`, `session`, `date`, `duration_min`, `title` (`Muscu B · 7,7 t`), `description` (tonnage and number of sets, one line per exercise with its loads, then a credit line naming the project's page, `wtfo.simonlefourn.fr`) and `tonnage_kg`. It only reads; nothing is sent anywhere.

Tonnage counts the logged working sets, as weight times reps:

- a per-hand dumbbell exercise counts both dumbbells, unless the program says `one_dumbbell` (the one-arm row);
- a per-side exercise counts both sides;
- added weight counts as the weight added, and a timed hold counts nothing.

How each exercise counts comes from the plan version the watch ran. When that does not say (no plan version on the upload, an exercise the plan does not have, a per-hand per-side exercise in a plan pushed before these attributes existed, or a loaded exercise logged with its weight never set, which the watch sends as 0; added load at 0, such as dips without a belt, counts 0 and keeps the total), `tonnage_kg` is `null` and neither the title nor the description gives a total. Push the plan again after updating so that new sessions have them.

Bodyweight is not counted.

## Recap of a planned run

`GET /v1/runs/:id/recap` (agent token only; `id` as listed by `GET /v1/runs`) answers what to publish about one
recorded run: `id`, `date`, and either `title` and `description`, or `reason`, why nothing is to be written. It only
reads; nothing is sent anywhere.

```json
{"id": 12, "date": "2026-11-10", "title": "Fractionné · 6 × 3 min",
 "description": "Objectif : 6 × 3 min à allure semi (4:40 à 4:50/km), récup 2 min\nCouru : 6 × 3 min à 4:45/km en moyenne\n\nSéance prévue avec WTFO : wtfo.simonlefourn.fr"}
```

The text is built from the planned session's type, steps, duration or distance, target pace and `recap` words. The
session's `name` and `note` are private and never read into it, and nothing about heart rate is written.

- **Title:** the type, then the main block when there is only one. Warm-up and cool-down are not written.
- **Objectif:** each block with its target pace and recovery. A run without steps gives its planned duration or
  distance, with `sans forcer` on an easy, z2, long, recovery or free run that has no target pace.
- **The `recap` words** (see [agenda-and-limits.md](agenda-and-limits.md)) name the target pace. With blocks at
  different paces they are left out, since nothing says which pace they name.
- **Couru:** the number of efforts found in `laps` and their average pace (total distance over total time), per
  block. Each lap is tried as the first effort, so the warm-up need not have run its length; from there the laps are
  read in the order of the plan's steps, several laps at about the same pace (within 20 %) adding up to one step. The
  reading with the most efforts is kept, then the fastest. An effort counts from 90 % to 110 % of its planned duration
  or distance. With fewer efforts than planned, a single-block title says how many were run. No `Couru` line is written
  when what is read as a recovery reaches 90 % of its planned length without being at least 10 % slower than the
  efforts it follows, as when the laps are read out of place or are the auto-laps of a run done without the workout.
- **No effort found** (a run without steps, no laps, or laps that do not fit): the objective alone when the run is
  within a quarter of the planned duration or distance, otherwise nothing. Steps given partly by time and partly by
  distance, with neither `duration_min` nor `distance_m`, have no total: the run must then reach three quarters of
  both parts.
- **Nothing** for cardio, an unplanned run (such as a second run on a one-run day) or an item with `recap: false`.
