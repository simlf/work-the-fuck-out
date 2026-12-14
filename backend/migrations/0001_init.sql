-- One row per uploaded program version; the watch-ready sessions live in plan_sessions.
CREATE TABLE plans (
  version    INTEGER PRIMARY KEY AUTOINCREMENT,
  created_at TEXT NOT NULL,
  note       TEXT,
  source     TEXT NOT NULL,  -- program JSON as written by the agent
  loads      TEXT NOT NULL,  -- loads JSON
  rotation   TEXT NOT NULL   -- JSON array of session ids, e.g. ["A","B","C"]
);

CREATE TABLE plan_sessions (
  version INTEGER NOT NULL REFERENCES plans(version),
  id      TEXT NOT NULL,
  name    TEXT NOT NULL,
  body    TEXT NOT NULL,     -- compiled session (steps + ex) as the watch reads it
  PRIMARY KEY (version, id)
);

CREATE TABLE workouts (
  id           INTEGER PRIMARY KEY AUTOINCREMENT,
  session      TEXT NOT NULL,
  started_at   INTEGER NOT NULL,  -- epoch seconds, from the watch
  duration_s   INTEGER NOT NULL,
  plan_version INTEGER,
  received_at  TEXT NOT NULL,
  UNIQUE (session, started_at)    -- the watch may resend: uploads are idempotent
);

CREATE TABLE sets (
  workout_id INTEGER NOT NULL REFERENCES workouts(id) ON DELETE CASCADE,
  idx        INTEGER NOT NULL,
  exercise   TEXT NOT NULL,       -- key, e.g. "A.squat"
  round      INTEGER,
  reps       INTEGER NOT NULL,    -- reps, or seconds held for timed exercises
  weight     REAL,
  PRIMARY KEY (workout_id, idx)
);
CREATE INDEX sets_exercise ON sets (exercise);

-- Daily health metrics (sleep, HRV, resting HR...), free-form JSON per day.
CREATE TABLE health (
  date       TEXT PRIMARY KEY,    -- YYYY-MM-DD
  data       TEXT NOT NULL,
  updated_at TEXT NOT NULL
);
