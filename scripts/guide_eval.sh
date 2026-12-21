#!/usr/bin/env bash
# Runs the in-app guide's eval questions against the REAL Gemini model and
# prints the accuracy per language (docs/designs/in_app_guide.md §7.4).
#
# It spends free-tier quota (about 4.5 s per question, ~100 questions), so run
# it by hand before changing the prompt, the knowledge or the model; never in
# CI. The key comes from the environment only and is never printed:
#   GEMINI_API_KEY=... ./scripts/guide_eval.sh
# Optional: GUIDE_MODEL=gemini-3.6-flash (same rule as the function).
set -euo pipefail
cd "$(dirname "$0")/../supabase/functions/guide"
if [ -z "${GEMINI_API_KEY:-}" ]; then
  echo "GEMINI_API_KEY is not set. This script calls the real Gemini API and uses your free-tier quota, so it needs your own key (Google AI Studio)." >&2
  exit 1
fi
if [ "${CI:-}" = "true" ]; then
  echo "guide_eval.sh is for manual runs, never CI." >&2
  exit 1
fi
exec deno run --frozen --no-prompt --allow-net=generativelanguage.googleapis.com --allow-env=GEMINI_API_KEY,GUIDE_MODEL eval/run.ts
