#!/usr/bin/env bash
# Prepares a fresh cloud Claude Code session (Ubuntu, root, no Flutter) to
# build and test this repo: Flutter at the version in .fvmrc, the dashboard's
# npm packages, Deno at the version CI uses, and the local pgTAP loop.
# Idempotent; each part is skipped when already there.
# Run from the repo root: ./scripts/cloud_setup.sh
# Network it needs: github.com (Flutter, Deno), storage.googleapis.com
# (Flutter's Dart SDK and engine), the npm and pub registries, the Ubuntu
# archive. No secrets are used.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
cd "$root"

flutter_version=$(sed -n 's/.*"flutter": *"\([^"]*\)".*/\1/p' .fvmrc)
deno_version=$(sed -n 's/.*denoland\/deno:\([0-9.]*\).*/\1/p' .github/workflows/ci.yml | head -1)
tools=${TOOLS_DIR:-/opt}

# Flutter
if [ ! -x "$tools/flutter/bin/flutter" ]; then
  git clone -q --depth 1 --branch "$flutter_version" https://github.com/flutter/flutter.git "$tools/flutter"
fi
export PATH="$tools/flutter/bin:$PATH"
flutter --disable-analytics >/dev/null 2>&1 || true
flutter --version | head -1
flutter pub get >/dev/null
flutter gen-l10n >/dev/null

# Dashboard (Preact/Vite); Playwright's Chromium comes with the cloud image.
if [ -f dashboard/package-lock.json ] && [ ! -d dashboard/node_modules ]; then
  (cd dashboard && npm ci --no-audit --no-fund >/dev/null)
fi

# Deno (Edge Functions tests), same version as CI.
if [ -n "$deno_version" ] && [ ! -x "$tools/deno/deno" ]; then
  mkdir -p "$tools/deno"
  curl -fsSL -o "$tools/deno/deno.zip" \
    "https://github.com/denoland/deno/releases/download/v$deno_version/deno-x86_64-unknown-linux-gnu.zip"
  (cd "$tools/deno" && python3 -c 'import zipfile; zipfile.ZipFile("deno.zip").extractall(".")' && chmod +x deno && rm deno.zip)
fi

# Database tests without Docker.
"$root/scripts/local_pgtap/setup.sh"

cat <<MSG
Ready. In each new shell:
  export PATH=$tools/flutter/bin:$tools/deno:\$PATH
Then: flutter analyze, flutter test, (cd dashboard && npm test),
scripts/local_pgtap/run.sh supabase/tests/<file>.test.sql,
(cd supabase/functions/<name> && deno test --frozen --no-prompt).
MSG
