-- Android phones and Wear OS watches. SQLite can't change a CHECK, so the table is made again.
CREATE TABLE devices_new (
  id TEXT PRIMARY KEY,
  user_id TEXT NOT NULL,
  name TEXT NOT NULL,
  platform TEXT NOT NULL CHECK (platform IN ('ios', 'watchos', 'android', 'wearos')),
  push_token TEXT,
  seen_at INTEGER NOT NULL
);
INSERT INTO devices_new SELECT id, user_id, name, platform, push_token, seen_at FROM devices;
DROP TABLE devices;
ALTER TABLE devices_new RENAME TO devices;
CREATE INDEX devices_user ON devices (user_id);
