-- Safety limits the server enforces on PUT /v1/agenda. Append only: the current value of a limit is its latest row,
-- the older rows are the history of who loosened or tightened it and when. Only `PUT /v1/limits/:name` (the
-- `wtfo limits set` command) writes here; an agenda push never does.
CREATE TABLE limits (
  id     INTEGER PRIMARY KEY AUTOINCREMENT,
  name   TEXT NOT NULL,      -- run_max_distance_m: the longest run an agenda item may allow
  value  INTEGER NOT NULL,   -- meters
  until  TEXT NOT NULL,      -- YYYY-MM-DD, inclusive: the limit applies to agenda days up to and including this date
  note   TEXT,
  set_at TEXT NOT NULL
);
CREATE INDEX limits_name ON limits (name, id);

-- The limit approved in VISION.md: three months of barefoot sandals, no run beyond 7 km until 2027-01-15.
INSERT INTO limits (name, value, until, note, set_at)
VALUES ('run_max_distance_m', 7000, '2027-01-15', 'Barefoot sandals: no run beyond 7 km until 2027-01-15 (VISION.md).', strftime('%Y-%m-%dT%H:%M:%fZ', 'now'));
