#!/usr/bin/env bash
# The desk update feed's data, changed through PostgREST with the service key
# (docs/designs/desk_releases.md 6.5 and 6.12). Two callers:
#   - .github/workflows/desk-release.yml, job `publish`:   register
#   - .github/workflows/desk-control.yml (owner approves):  pause | resume | block | unblock
#
# Everything comes from the environment (the workflows set it under `env:`):
#   SUPABASE_URL          https://<project>.supabase.co (public)
#   SUPABASE_SECRET_KEY   the service key: sent only as a curl config line on
#                         stdin (never on a command line), never printed
#   ACTION                pause | resume | block | unblock | register
#   VERSION, ROLLBACK_TO, REASON                         (block, unblock, pause)
#   GH_REPO, SIGNATURE_FILE, SHA256, MIN_BINARY          (register)
#
# Every value is checked first; JSON is built with jq --arg, so no input is
# ever read as code. The response body is shown only on a failure (it holds
# PostgREST's message, never the key). No shell tracing: it would print the key.
set -euo pipefail

die() {
  echo "::error::$*"
  exit 1
}

SEMVER='^[0-9]+\.[0-9]+\.[0-9]+$'
semver() { [[ ${1:-} =~ $SEMVER ]]; }

: "${ACTION:?ACTION is required}"
[ -n "${SUPABASE_URL:-}" ] || die "SUPABASE_URL is not set."
[ -n "${SUPABASE_SECRET_KEY:-}" ] || die "SUPABASE_SECRET_KEY is not set."
[[ $SUPABASE_URL =~ ^https://[a-z]{20}\.supabase\.co/?$ ]] || die "SUPABASE_URL is not https://<project ref>.supabase.co."
VERSION=${VERSION:-}
ROLLBACK_TO=${ROLLBACK_TO:-}
REASON=${REASON:-}
[ "${#REASON}" -le 200 ] || die "The reason is ${#REASON} characters; the limit is 200."
[[ $REASON != *$'\n'* ]] || die "The reason must be one line."

RESP=$(mktemp)
trap 'rm -f "$RESP"' EXIT

# rest METHOD PATH [BODY]: prints nothing, leaves the answer in $RESP, sets $CODE.
rest() {
  local method=$1 path=$2 body=${3:-}
  local args=(-sS --max-time 30 -X "$method" -o "$RESP" -w '%{http_code}'
    -H 'Content-Type: application/json'
    -H "Prefer: ${PREFER:-return=representation}"
    --config -)
  [ -z "$body" ] || args+=(--data-binary "$body")
  CODE=$(printf 'header = "apikey: %s"\n' "$SUPABASE_SECRET_KEY" | curl "${args[@]}" "${SUPABASE_URL%/}/rest/v1/$path") ||
    die "The request to Supabase failed."
}

ok() { [[ $CODE =~ ^2[0-9][0-9]$ ]]; }
failed() {
  echo "::error::Supabase answered $CODE for $1."
  head -c 400 "$RESP" || true
  echo
  exit 1
}
# The number of rows in the last answer.
rows() { jq 'if type == "array" then length else 0 end' "$RESP"; }

now() { date -u +%Y-%m-%dT%H:%M:%SZ; }

# $1 is lower than $2 (both X.Y.Z).
lower() { [ "$1" != "$2" ] && [ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -n 1)" = "$1" ]; }

# The release row `$1`: `blocked` as true/false, or "none".
release_state() {
  rest GET "desk_releases?select=blocked&version=eq.$1"
  ok || failed "reading release $1"
  if [ "$(rows)" = 0 ]; then echo none; else jq -r '.[0].blocked | tostring' "$RESP"; fi
}

case "$ACTION" in
  pause | resume)
    paused=false
    [ "$ACTION" = pause ] && paused=true
    body=$(jq -n --argjson p "$paused" --arg r "$REASON" --arg t "$(now)" \
      '{paused: $p, reason: (if $r == "" then null else $r end), updated_at: $t}')
    rest PATCH 'desk_update_control?id=eq.true' "$body"
    ok || failed "$ACTION"
    [ "$(rows)" = 1 ] || die "The control row was not found (is migration 0041 deployed?)."
    echo "Updates are now $([ "$paused" = true ] && echo paused || echo running)."
    ;;

  block)
    semver "$VERSION" || die "version must be X.Y.Z."
    state=$(release_state "$VERSION")
    [ "$state" != none ] || die "Release $VERSION is not registered."
    if [ -n "$ROLLBACK_TO" ]; then
      semver "$ROLLBACK_TO" || die "rollback_to must be X.Y.Z."
      lower "$ROLLBACK_TO" "$VERSION" || die "rollback_to must be lower than the blocked version."
      target=$(release_state "$ROLLBACK_TO")
      [ "$target" != none ] || die "Release $ROLLBACK_TO is not registered."
      [ "$target" = false ] || die "Release $ROLLBACK_TO is blocked: it cannot be a rollback."
    fi
    body=$(jq -n --arg r "$REASON" --arg to "$ROLLBACK_TO" \
      '{blocked: true,
        blocked_reason: (if $r == "" then null else $r end),
        rollback_to: (if $to == "" then null else $to end)}')
    rest PATCH "desk_releases?version=eq.$VERSION" "$body"
    ok || failed "block $VERSION"
    [ "$(rows)" = 1 ] || die "Release $VERSION was not updated."
    echo "Release $VERSION is blocked${ROLLBACK_TO:+; desks on it are offered $ROLLBACK_TO}."
    ;;

  unblock)
    semver "$VERSION" || die "version must be X.Y.Z."
    [ -z "$ROLLBACK_TO" ] || die "unblock takes no rollback_to."
    rest PATCH "desk_releases?version=eq.$VERSION" \
      '{"blocked": false, "blocked_reason": null, "rollback_to": null}'
    ok || failed "unblock $VERSION"
    [ "$(rows)" = 1 ] || die "Release $VERSION was not found."
    echo "Release $VERSION is no longer blocked."
    ;;

  register)
    semver "$VERSION" || die "VERSION must be X.Y.Z."
    semver "${MIN_BINARY:-}" || die "MIN_BINARY must be X.Y.Z."
    [[ ${SHA256:-} =~ ^[0-9a-f]{64}$ ]] || die "SHA256 must be 64 lower-case hex digits."
    [[ ${GH_REPO:-} =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]] || die "GH_REPO must be owner/name."
    [ -f "${SIGNATURE_FILE:-}" ] || die "The signature file is missing."
    signature=$(tr -d '\r\n' < "$SIGNATURE_FILE")
    [ "${#signature}" -ge 100 ] && [ "${#signature}" -le 2000 ] || die "The signature has an unexpected length."
    url="https://github.com/$GH_REPO/releases/download/desk-v$VERSION/azm-desk_${VERSION}_x64-setup.exe"
    body=$(jq -n --arg v "$VERSION" --arg u "$url" --arg s "$signature" --arg h "$SHA256" --arg m "$MIN_BINARY" \
      '{version: $v, url: $u, signature: $s, sha256: $h, min_binary: $m}')
    # A re-run finds the row already there: ignore the duplicate.
    PREFER='resolution=ignore-duplicates,return=representation' rest POST desk_releases "$body"
    ok || failed "registering $VERSION"
    if [ "$(rows)" = 1 ]; then
      echo "Registered desk release $VERSION: desks are offered it now (unless updates are paused)."
    else
      echo "Desk release $VERSION was already registered."
    fi
    ;;

  *)
    die "ACTION must be pause, resume, block, unblock or register."
    ;;
esac
