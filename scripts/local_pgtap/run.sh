#!/usr/bin/env bash
# Runs the database tests (pgTAP) on a local PostgreSQL 16 with Supabase
# stand-ins (stubs.sql), for machines without Docker / `supabase db start`
# (cloud Claude sessions). CI keeps using the real Supabase stack; this is
# only a fast local loop.
#
# Usage: scripts/local_pgtap/run.sh supabase/tests/<file>.test.sql [...]
#        scripts/local_pgtap/run.sh supabase/tests/*.test.sql
# Each run makes a fresh database `azm_test`, loads stubs.sql and every
# migration in order, then runs the given files and prints ok / not ok per
# file. Exit 1 if any test fails. Setup once: scripts/local_pgtap/setup.sh.
#
# Known stand-in gaps (they fail here and pass in CI, also on main):
#   followup_list.test.sql #145 (role statement_timeout), report_range #83.
# Real-time: there is no Realtime partition logic; tests replace
# public.realtime_signal inside their transaction (see online_coaching.test.sql).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
repo=${REPO:-$(cd "$here/../.." && pwd)}
log=$(mktemp)
trap 'rm -f "$log"' EXIT
chmod 644 "$log"
as_pg() { su postgres -c "$1"; }

pg_ctlcluster 16 main status >/dev/null 2>&1 || pg_ctlcluster 16 main start
# postgres must be able to read the files: copy the stubs to a readable place.
stubs=$(mktemp --suffix=.sql)
cp "$here/stubs.sql" "$stubs"
chmod 644 "$stubs"
trap 'rm -f "$log" "$stubs"' EXIT

as_pg "dropdb --if-exists azm_test" && as_pg "createdb azm_test"
as_pg "psql -X -q -v ON_ERROR_STOP=1 -d azm_test -f '$stubs'" >/dev/null
for f in "$repo"/supabase/migrations/*.sql; do
  if ! as_pg "psql -X -q -v ON_ERROR_STOP=1 -d azm_test -f '$f'" >"$log" 2>&1; then
    echo "MIGRATION FAILED: $(basename "$f")"
    tail -5 "$log"
    exit 1
  fi
done
echo "migrations ok"

set +e
fail=0
for t in "$@"; do
  out=$(as_pg "psql -X -q -t -A -v ON_ERROR_STOP=1 -d azm_test -f '$t'" 2>&1)  # like pg_prove: no headers, no alignment
  nok=$(grep -cE '^\s*not ok' <<<"$out")
  ok=$(grep -cE '^\s*ok ' <<<"$out")
  err=$(grep -E 'ERROR|error:|Looks like' <<<"$out" | head -5)
  # pg_prove (CI) also reads a bare query row that starts with "ok" as a test
  # line, which breaks the numbering: "Tests out of sequence".
  seq=$(awk '/^[[:space:]]*(not )?ok/{n++; if ($0 !~ "^[[:space:]]*(not )?ok "n"( |$)") {print "out of sequence at test " n ": " $0; exit}}' <<<"$out")
  err=${err:-$seq}
  echo "$(basename "$t"): ok=$ok not_ok=$nok ${err:+| $err}"
  if [ "$nok" != 0 ] || [ -n "$err" ]; then
    fail=1
    grep -E -A3 '^\s*not ok' <<<"$out" | head -40
  fi
done
exit $fail
