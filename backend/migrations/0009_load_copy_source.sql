-- Which app sent a copy: 'beta' for the Store beta, '' for the cable-installed app (every row before this one).
-- An app sends its loads at every start; an unchanged copy must not pass for a newer one than the other app's.
ALTER TABLE load_copies ADD COLUMN source TEXT NOT NULL DEFAULT '';
