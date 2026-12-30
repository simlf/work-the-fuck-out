-- The laps of a run, [{"duration_s", "distance_m"}] in order, from which its recap tells the efforts really run.
ALTER TABLE runs ADD COLUMN laps TEXT;
