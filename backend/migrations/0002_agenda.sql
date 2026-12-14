-- Dated agenda: what the agent plans for each local calendar day (run and strength items).
-- Separate from the versioned strength program: replacing a day never creates a plan version.
CREATE TABLE agenda (
  date       TEXT NOT NULL,     -- YYYY-MM-DD, the user's local calendar date (chosen by the agent)
  slot       INTEGER NOT NULL,  -- order within the day, 0-based
  item       TEXT NOT NULL,     -- normalized item JSON (kind "run" or "strength")
  updated_at TEXT NOT NULL,
  PRIMARY KEY (date, slot)
);
