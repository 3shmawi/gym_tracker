#!/usr/bin/env bash
# Runs make_invites.py in a private virtualenv with hash-pinned packages.
# Run it on YOUR computer, never in CI. Needs Python 3.10+ (PYTHON=… to pick one).
#
#   export SUPABASE_URL=https://<project-ref>.supabase.co
#   export SUPABASE_SECRET_KEY=…        # from your password manager, not a file in the repo
#   scripts/make_invites/run.sh --gym <gym-uuid> --count 20
#
# The key is only ever read from the environment (docs/security.md).
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
venv="${XDG_CACHE_HOME:-$HOME/.cache}/azm-make-invites/venv"

if [ -n "${GITHUB_ACTIONS:-}" ] || [ -n "${CI:-}" ]; then
  echo "error: refusing to run in CI" >&2
  exit 2
fi

# The pinned packages need Python 3.10+ (macOS's own python3 is 3.9).
# PYTHON=/path/to/python3.x picks one; otherwise the newest python3.1x found.
is_new_enough() {
  "$1" -c 'import sys; sys.exit(0 if sys.version_info >= (3, 10) else 1)' 2>/dev/null
}
pick_python() {
  if [ -n "${PYTHON:-}" ]; then
    printf '%s' "$PYTHON"
    return
  fi
  for candidate in python3.14 python3.13 python3.12 python3.11 python3.10 python3; do
    if command -v "$candidate" >/dev/null 2>&1 && is_new_enough "$candidate"; then
      printf '%s' "$candidate"
      return
    fi
  done
}
if [ -x "$venv/bin/python" ] && ! is_new_enough "$venv/bin/python"; then
  rm -rf "$venv"   # made with an older Python: start again
fi
if [ ! -x "$venv/bin/python" ]; then
  python="$(pick_python)"
  if [ -z "$python" ] || ! is_new_enough "$python"; then
    echo "error: needs Python 3.10 or newer (macOS: brew install python@3.13)" >&2
    exit 2
  fi
  "$python" -m venv "$venv"
fi
stamp="$venv/.requirements.sha256"
if command -v shasum >/dev/null 2>&1; then
  want="$(shasum -a 256 "$here/requirements.txt" | cut -d' ' -f1)"
else
  want="$(sha256sum "$here/requirements.txt" | cut -d' ' -f1)"
fi
if [ ! -f "$stamp" ] || [ "$(cat "$stamp")" != "$want" ]; then
  "$venv/bin/python" -m pip install --quiet --disable-pip-version-check \
    --require-hashes --only-binary=:all: -r "$here/requirements.txt"
  printf '%s' "$want" > "$stamp"
fi

exec "$venv/bin/python" -I "$here/make_invites.py" "$@"
