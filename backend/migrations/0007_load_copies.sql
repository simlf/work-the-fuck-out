-- The watch's working loads, which otherwise exist only in the app's own storage. Append only: the latest row
-- is what an emptied app takes back.
CREATE TABLE load_copies (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  received_at TEXT NOT NULL,
  body        TEXT NOT NULL  -- {"rot": n, "x": {<exercise key>: {w, l, lw, h, p}}}, as the watch stores them
);

-- 1 = the session was done before the app had its loads back: its weights say nothing about the working loads.
ALTER TABLE workouts ADD COLUMN loads_pending INTEGER NOT NULL DEFAULT 0;
