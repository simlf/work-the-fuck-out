-- What the training platform knows about a run beyond the Garmin summary, kept so an agent can judge the run
-- against its target. All nullable: a sender gives what it has, and a repeat fills only what is still empty.
ALTER TABLE runs ADD COLUMN training_load INTEGER;
ALTER TABLE runs ADD COLUMN hr_zone_s TEXT;        -- JSON array: seconds spent in each heart-rate zone, zone 1 first
ALTER TABLE runs ADD COLUMN hr_zone_bpm TEXT;      -- JSON array: that day's upper bound of each zone in bpm (the zones move with the athlete)
ALTER TABLE runs ADD COLUMN rpe INTEGER;           -- rated perceived effort, 1 (very easy) to 10 (maximal)
ALTER TABLE runs ADD COLUMN feel INTEGER;          -- how the run felt, 1 (best) to 5 (worst), the intervals.icu scale
ALTER TABLE runs ADD COLUMN elevation_gain_m INTEGER;
ALTER TABLE runs ADD COLUMN avg_cadence_spm INTEGER;
