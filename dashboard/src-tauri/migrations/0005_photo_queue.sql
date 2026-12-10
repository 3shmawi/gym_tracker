-- Photos waiting to be uploaded (W2c-2). LOCAL ONLY: never synced, never in
-- the outbox. The photo bytes live in the `photos/` folder next to the database.
CREATE TABLE IF NOT EXISTS photo_queue (
  photo_id   TEXT PRIMARY KEY,
  tries      INTEGER NOT NULL DEFAULT 0,
  next_at    INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL
);
