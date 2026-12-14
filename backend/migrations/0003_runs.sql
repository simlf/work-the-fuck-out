-- Run history: every done cardio-type activity (a run, or any other cardio session), as it really happened.
-- Strength sessions stay in `workouts`. Written by the agent (ingestion job, manual entry) or the watch.
CREATE TABLE runs (
  id                 INTEGER PRIMARY KEY AUTOINCREMENT,
  date               TEXT NOT NULL,     -- YYYY-MM-DD, local calendar date (Europe/Paris) the activity STARTED on
  start_time         TEXT,              -- HH:MM local, NULL when the sender gave only a date
  kind               TEXT NOT NULL CHECK (kind IN ('run', 'cardio')),
  modality           TEXT,              -- cardio only: skierg, bike, ... (NULL for a run)
  duration_s         INTEGER NOT NULL,
  distance_m         REAL,
  avg_hr             INTEGER,
  max_hr             INTEGER,
  avg_pace_s_per_km  REAL,              -- runs only
  source             TEXT NOT NULL,     -- garmin | watch | manual
  garmin_activity_id TEXT,              -- idempotency key for the Garmin ingestion job
  planned            INTEGER NOT NULL DEFAULT 0,  -- 1 when matched to an agenda item of the same kind that day
  agenda_item_id     TEXT,              -- the matched agenda item (agenda.item.id), NULL = unplanned
  note               TEXT,
  received_at        TEXT NOT NULL
);
CREATE UNIQUE INDEX runs_garmin_activity ON runs (garmin_activity_id) WHERE garmin_activity_id IS NOT NULL;
-- A watch or a retry may resend the same activity without a Garmin id: same start, same kind = same activity.
CREATE UNIQUE INDEX runs_start ON runs (date, start_time, kind) WHERE start_time IS NOT NULL;
CREATE INDEX runs_date ON runs (date);
