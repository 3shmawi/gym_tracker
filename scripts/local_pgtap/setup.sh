#!/usr/bin/env bash
# One-time setup of the local pgTAP loop (scripts/local_pgtap/run.sh) on
# Ubuntu 24.04 as root (a cloud Claude session): PostgreSQL 16 and pgTAP from
# the Ubuntu archive, cluster 16/main started. Idempotent.
set -euo pipefail
if ! dpkg -s postgresql-16-pgtap >/dev/null 2>&1; then
  apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq postgresql-16 postgresql-16-pgtap >/dev/null
fi
pg_lsclusters | grep -q '^16 *main' || pg_createcluster 16 main
pg_ctlcluster 16 main status >/dev/null 2>&1 || pg_ctlcluster 16 main start
echo "local pgTAP ready: scripts/local_pgtap/run.sh supabase/tests/<file>.test.sql"
