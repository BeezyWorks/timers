CREATE TABLE households (id TEXT PRIMARY KEY, created_at INTEGER NOT NULL);

-- One household per person: user_id is the key.
CREATE TABLE members (
  user_id TEXT PRIMARY KEY,
  household_id TEXT NOT NULL REFERENCES households (id),
  name TEXT NOT NULL,
  joined_at INTEGER NOT NULL
);
CREATE INDEX members_household ON members (household_id);

-- Only a hash of the code is kept. An invite works once.
CREATE TABLE invites (
  code_hash TEXT PRIMARY KEY,
  household_id TEXT NOT NULL REFERENCES households (id),
  created_by TEXT NOT NULL,
  expires_at INTEGER NOT NULL,
  used_by TEXT
);

-- Phones and watches that can ring. A browser signed in to the portal is not one.
CREATE TABLE devices (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  name TEXT NOT NULL,
  platform TEXT NOT NULL CHECK (platform IN ('ios', 'watchos')),
  push_token TEXT,
  seen_at INTEGER NOT NULL
);
CREATE INDEX devices_user ON devices (user_id);
