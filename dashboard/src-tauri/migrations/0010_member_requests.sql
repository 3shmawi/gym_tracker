-- D1a (docs/designs/member_requests.md 6.2): member requests (renew by transfer,
-- freeze from the app).
--
-- `member_requests` is SERVER-owned: filled from `pull` only, the desk never
-- writes an op for it. Times are UTC ms. The last three columns are the desk's
-- own marks and are never overwritten by a pull:
--   handled_at  when this desk dealt with an accepted request;
--   outcome     `applied` (the sale or freeze was written), `already` (a sale or
--               freeze of this request was already here) or `failed` (it could not
--               be applied: `apply_fail` holds the code sent to the server);
--   apply_fail  the fail code, kept until the server confirms it.
-- `payer` and `reference` are personal data: the server nulls them 90 days
-- after the request closes and the next pull carries the nulls here.
CREATE TABLE IF NOT EXISTS member_requests (
  id TEXT PRIMARY KEY NOT NULL CHECK (length(id) BETWEEN 1 AND 64),
  customer_id TEXT NOT NULL CHECK (length(customer_id) BETWEEN 1 AND 64),
  kind TEXT NOT NULL CHECK (kind IN ('renew', 'freeze')),
  status TEXT NOT NULL CHECK (status IN ('pending', 'checking', 'accepted', 'declined', 'cancelled', 'expired', 'done', 'failed', 'closed')),
  created_at INTEGER NOT NULL CHECK (created_at >= 0),
  updated_at INTEGER NOT NULL CHECK (updated_at >= 0),
  closed_at INTEGER CHECK (closed_at >= 0),
  package_id TEXT CHECK (length(package_id) <= 64),
  package_name TEXT CHECK (length(package_name) <= 80),
  price INTEGER CHECK (price >= 0),
  method TEXT CHECK (method IN ('transfer', 'wallet')),
  payer TEXT CHECK (length(payer) <= 60),
  reference TEXT CHECK (length(reference) <= 40),
  subscription_id TEXT CHECK (length(subscription_id) <= 64),
  reason TEXT CHECK (length(reason) <= 200),
  decided_by TEXT CHECK (length(decided_by) <= 80),
  decided_at INTEGER CHECK (decided_at >= 0),
  decline_reason TEXT CHECK (length(decline_reason) <= 200),
  checking_note TEXT CHECK (length(checking_note) <= 200),
  fail_code TEXT CHECK (length(fail_code) <= 30),
  close_note TEXT CHECK (length(close_note) <= 200),
  done_at INTEGER CHECK (done_at >= 0),
  handled_at INTEGER CHECK (handled_at >= 0),
  outcome TEXT CHECK (outcome IN ('applied', 'already', 'failed')),
  apply_fail TEXT CHECK (length(apply_fail) <= 30)
) STRICT;
CREATE INDEX IF NOT EXISTS member_requests_open_idx ON member_requests (status, created_at);
CREATE INDEX IF NOT EXISTS member_requests_customer_idx ON member_requests (customer_id);

-- A freeze made from a request names it (one freeze per request).
ALTER TABLE subscription_events ADD COLUMN request_id TEXT CHECK (request_id IS NULL OR length(request_id) <= 64);
CREATE INDEX IF NOT EXISTS subscription_events_request_idx ON subscription_events (request_id) WHERE request_id IS NOT NULL;
