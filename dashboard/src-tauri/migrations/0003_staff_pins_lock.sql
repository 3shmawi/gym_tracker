-- PIN lockout ladder (docs/features/desk.md, W1b): how many times this PIN
-- has been locked in a row. 0 -> 1 min, 1 -> 5 min, 2+ -> 30 min. A right
-- PIN resets it.
ALTER TABLE staff_pins ADD COLUMN lock_level INTEGER NOT NULL DEFAULT 0;
