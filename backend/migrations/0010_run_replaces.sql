-- The planned session a done record stands for, when the owner says it replaced it: the id of an agenda item of the
-- record's date. NULL for every other record. Such a record matches no item.
ALTER TABLE runs ADD COLUMN replaces TEXT;
