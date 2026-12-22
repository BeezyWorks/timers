-- Where the household lives, for Shabbos and Yom Tov times. Rounded to about a kilometre.
ALTER TABLE households ADD COLUMN latitude REAL;
ALTER TABLE households ADD COLUMN longitude REAL;
ALTER TABLE households ADD COLUMN one_day_yom_tov INTEGER NOT NULL DEFAULT 0;

-- Each person's presets and defaults, as one JSON document.
CREATE TABLE settings (user_id TEXT PRIMARY KEY, data TEXT NOT NULL);
