-- W6a (docs/designs/gym_desk.md §6.14): check-ins from the Azm app, links to
-- Azm accounts and the check-in requests the desk pulls.
--
-- check_ins.source: `desk` (a scan or a manual check-in) or `app` (made from a
-- request of the member); request_id names that request. One check-in per
-- request, enforced here.
ALTER TABLE check_ins ADD COLUMN source TEXT NOT NULL DEFAULT 'desk' CHECK (source IN ('desk', 'app'));
ALTER TABLE check_ins ADD COLUMN request_id TEXT CHECK (request_id IS NULL OR length(request_id) <= 64);
CREATE UNIQUE INDEX IF NOT EXISTS check_ins_request_idx ON check_ins (request_id) WHERE request_id IS NOT NULL;

-- Server-owned tables, filled from `pull` only: the desk never writes an op for
-- them. Times are UTC ms. `desk_customer_links` has one active row (unlinked_at
-- NULL) per customer at most.
CREATE TABLE IF NOT EXISTS desk_customer_links (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  customer_id TEXT NOT NULL CHECK (length(customer_id) BETWEEN 1 AND 64),
  linked_at INTEGER NOT NULL CHECK (linked_at >= 0),
  unlinked_at INTEGER CHECK (unlinked_at >= 0)
) STRICT;
CREATE INDEX IF NOT EXISTS desk_customer_links_customer_idx ON desk_customer_links (customer_id);

-- A check-in request of a member. `status` is the server's (pending, recorded,
-- expired); `handled_at` / `outcome` are this desk's own marks (local only):
-- outcome `recorded` (a check-in was written), `already` (the member was
-- already in that day, nothing was written) or `skipped` (cannot be recorded).
CREATE TABLE IF NOT EXISTS checkin_requests (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  customer_id TEXT NOT NULL CHECK (length(customer_id) BETWEEN 1 AND 64),
  at INTEGER NOT NULL CHECK (at >= 0),
  business_date TEXT NOT NULL CHECK (date(business_date) IS business_date),
  hint TEXT NOT NULL CHECK (length(hint) <= 20),
  status TEXT NOT NULL CHECK (status IN ('pending', 'recorded', 'expired')),
  recorded_at INTEGER CHECK (recorded_at >= 0),
  handled_at INTEGER CHECK (handled_at >= 0),
  outcome TEXT CHECK (outcome IN ('recorded', 'already', 'skipped'))
) STRICT;
CREATE INDEX IF NOT EXISTS checkin_requests_open_idx ON checkin_requests (handled_at, at);
