-- Previous versions of agenda days. PUT /v1/agenda replaces whole days; when it replaces a day that held items
-- and the new items differ, the items it replaces are kept here, so what the coach changed can be read and put back.
-- Append only: nothing reads from this table to plan, it exists to be read by the owner and the coach.
CREATE TABLE agenda_history (
  id          INTEGER PRIMARY KEY AUTOINCREMENT,
  date        TEXT NOT NULL,   -- YYYY-MM-DD, the local calendar date of the replaced day
  items       TEXT NOT NULL,   -- JSON array of the stored items, in slot order, exactly as they were
  replaced_at TEXT NOT NULL
);
CREATE INDEX agenda_history_date ON agenda_history (date, id);
