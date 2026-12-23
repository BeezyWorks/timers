-- Keys a person makes for their own scripts. Only a hash is kept; `hint` is the end of the key, to tell them apart.
CREATE TABLE api_keys (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  name TEXT NOT NULL,
  key_hash TEXT NOT NULL UNIQUE,
  hint TEXT NOT NULL,
  can_change INTEGER NOT NULL,
  created_at INTEGER NOT NULL,
  used_at INTEGER
);
CREATE INDEX api_keys_user ON api_keys (user_id);

-- Addresses called about every timer that rings for a person. A single timer's own address is kept with the timer.
CREATE TABLE hooks (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  url TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  -- How the last call went: an HTTP status, or 0 for no answer.
  last_at INTEGER,
  last_status INTEGER
);
CREATE INDEX hooks_user ON hooks (user_id);

-- What a person's calls are signed with. It has to be readable to sign with it.
CREATE TABLE hook_secrets (user_id TEXT PRIMARY KEY, secret TEXT NOT NULL);
