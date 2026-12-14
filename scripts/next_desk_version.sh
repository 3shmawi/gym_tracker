#!/usr/bin/env bash
# Prints the next Azm Desk release version from Conventional Commits since the
# last desk-v* tag, or "skip" when nothing that ships in the desk changed.
#
#   scripts/next_desk_version.sh [auto|patch|minor|major]
#
# Same rules as scripts/next_version.sh, with these differences
# (docs/designs/desk_releases.md -> 6.1):
#   - only tags desk-v[0-9]* count (the app's v* tags are a separate line);
#   - only commits that touch a desk path count:
#       dashboard/** except dashboard/e2e/**, dashboard/test/** and *.md
#       supabase/functions/_shared/desk/** except *.test.ts
#   - chore(deps) is a patch (dependencies ship inside the binary); the other
#     docs/chore/ci/test/style commits alone are "skip";
#   - no desk-v* tag yet -> the version in dashboard/src-tauri/tauri.conf.json;
#     a higher version set there by hand wins over the computed one;
#   - an explicit bump (patch|minor|major) releases even with no new desk
#     commit (Go live: Actions -> Desk release -> major).
# Tested by test/scripts/next_desk_version.test.mjs (node --test).
set -euo pipefail
mode=${1:-auto}
case "$mode" in auto | patch | minor | major) ;; *)
  echo "Unknown bump '$mode' (use auto|patch|minor|major)" >&2
  exit 1
  ;;
esac

conf=dashboard/src-tauri/tauri.conf.json
conf_version=$(sed -n 's/^  "version":[[:space:]]*"\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)".*/\1/p' "$conf" | head -n 1)
if [ -z "$conf_version" ]; then
  echo "No version in $conf" >&2
  exit 1
fi
last_tag=$(git describe --tags --abbrev=0 --match 'desk-v[0-9]*' 2>/dev/null || true)
if [ -n "$last_tag" ]; then range="$last_tag..HEAD"; else range="HEAD"; fi

# True when the path ships in the desk binary.
is_desk_path() {
  case "$1" in
    dashboard/e2e/* | dashboard/test/* | *.md) return 1 ;;
    dashboard/*) return 0 ;;
    supabase/functions/_shared/desk/*.test.ts) return 1 ;;
    supabase/functions/_shared/desk/*) return 0 ;;
    *) return 1 ;;
  esac
}

subjects=""
bodies=""
for sha in $(git rev-list "$range"); do
  touches=false
  while IFS= read -r path; do
    if [ -n "$path" ] && is_desk_path "$path"; then
      touches=true
      break
    fi
  done < <(git diff-tree --no-commit-id --name-only -r --root "$sha")
  [ "$touches" = true ] || continue
  subjects+="$(git log -1 --format=%s "$sha")"$'\n'
  bodies+="$(git log -1 --format=%B "$sha")"$'\n'
done
subjects=${subjects%$'\n'}

if [ "$mode" != auto ]; then
  bump=$mode
elif [ -z "$subjects" ]; then
  echo skip
  exit 0
elif printf '%s\n' "$subjects" | grep -Eq '^[a-z]+(\([^)]*\))?!:' \
  || printf '%s\n' "$bodies" | grep -Eq '^BREAKING[ -]CHANGE'; then
  bump=major
elif printf '%s\n' "$subjects" | grep -Eq '^feat(\([^)]*\))?:'; then
  bump=minor
elif printf '%s\n' "$subjects" | grep -Eq '^chore\(deps\):' \
  || printf '%s\n' "$subjects" | grep -Evq '^(docs|chore|ci|test|style)(\([^)]*\))?:'; then
  bump="patch"
else
  echo skip
  exit 0
fi

# version_gt A B -> true when A > B
version_gt() {
  local a1 a2 a3 b1 b2 b3
  IFS=. read -r a1 a2 a3 <<<"$1"
  IFS=. read -r b1 b2 b3 <<<"$2"
  a1=${a1:-0}; a2=${a2:-0}; a3=${a3:-0}; b1=${b1:-0}; b2=${b2:-0}; b3=${b3:-0}
  [ "$a1" -gt "$b1" ] && return 0
  [ "$a1" -lt "$b1" ] && return 1
  [ "$a2" -gt "$b2" ] && return 0
  [ "$a2" -lt "$b2" ] && return 1
  [ "$a3" -gt "$b3" ]
}

if [ -z "$last_tag" ]; then
  echo "$conf_version"
  exit 0
fi

IFS=. read -r major minor patch <<<"${last_tag#desk-v}"
major=${major:-0}; minor=${minor:-0}; patch=${patch:-0}
case "$bump" in
  major) major=$((major + 1)); minor=0; patch=0 ;;
  minor) minor=$((minor + 1)); patch=0 ;;
  patch) patch=$((patch + 1)) ;;
esac
next="$major.$minor.$patch"

if version_gt "$conf_version" "$next"; then next=$conf_version; fi
echo "$next"
