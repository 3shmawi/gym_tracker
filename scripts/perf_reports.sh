#!/usr/bin/env bash
# Speed of the money report RPC on two years of busy-gym data
# (supabase/perf/report_range_perf.sql, docs/performance.md → "Money reports").
#   supabase db start && ./scripts/perf_reports.sh
#   DB_URL=postgresql://... ./scripts/perf_reports.sh   # another local database
# Needs `psql` and a LOCAL database with the migrations applied: it creates
# about a million rows and rolls them all back, but never point it at a
# real project. Fails (exit 1) when the median of 3 calls is over 2 s.
set -euo pipefail
cd "$(dirname "$0")/.."

# The default is the local Supabase stack's database (supabase/config.toml, [db] port).
DB_URL="${DB_URL:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}"
case "$DB_URL" in
  *127.0.0.1*|*localhost*|*"@[::1]"*) ;;
  *) echo "Refusing to run on a database that is not local." >&2; exit 2 ;;
esac

psql "$DB_URL" -X -q -v ON_ERROR_STOP=1 -f supabase/perf/report_range_perf.sql
