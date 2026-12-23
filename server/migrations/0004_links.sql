-- A link that lets someone outside the household have one timer. Only a hash of the code is kept. It works for as long as
-- the timer exists; expires_at only says when the row can be thrown away.
CREATE TABLE links (
  code_hash TEXT PRIMARY KEY,
  household_id TEXT NOT NULL,
  timer_id TEXT NOT NULL,
  created_by TEXT NOT NULL,
  from_name TEXT NOT NULL,
  expires_at INTEGER NOT NULL
);
