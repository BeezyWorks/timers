-- Timers don't depend on where anyone lives.
ALTER TABLE households DROP COLUMN latitude;
ALTER TABLE households DROP COLUMN longitude;
ALTER TABLE households DROP COLUMN one_day_yom_tov;
