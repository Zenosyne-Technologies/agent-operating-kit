#!/usr/bin/env bash
# marvin-placeholder-check.sh — lists install-time {{PLACEHOLDER}}s still left in a project's installed kit files
# (AOS-221). Read-only; run by the install and upgrade skills as their last mechanical check, so an install that
# skipped a substitution cannot report success. Every hit is a must-fix before the final report.
# Usage: bash marvin-placeholder-check.sh [<project-root>]   (default: $CLAUDE_PROJECT_DIR, else $PWD)
# Scans only what the kit writes: .marvin/ (not runs/, reports/, backups/), the docs-estate files that exist under this
# plugin's own templates/docs/ (derived at run time from the script's location), and the root CLAUDE.md. The docs
# estate root is PROJECT-INFO's docs_location, read through mh_docs_loc (.docs when absent or refused; AOS-445); a
# root that is, or sits under, a symlink is never scanned.
# A placeholder is any {{ followed by NAME = [A-Z][A-Z0-9_]* and then a non-name character or the end of the line:
# {{NAME}}, {{NAME: instructions}}, {{NAME + more}}. These stay in installed files by design — they are filled when
# a brief is dispatched (allowed only as {{NAME}} or {{NAME:):
#   PERIOD_DAYS, SCOPE   (the stats-collection brief)
# Output, one line per hit:  unresolved: <path relative to the root>:<line>:{{NAME
# Exit 0 clean (no output); 1 hits found; 2 usage error, no kit files, or a file/dir could not be read (never a
# false clean). Never writes.
set -u
[ "$#" -le 1 ] || { echo "usage: marvin-placeholder-check.sh [<project-root>]" >&2; exit 2; }
plug=$(cd "$(dirname "$0")/.." 2>/dev/null && pwd) || { echo "marvin-placeholder-check.sh: cannot resolve the plugin root" >&2; exit 2; }
root="${1:-${CLAUDE_PROJECT_DIR:-$PWD}}"
[ -d "$root" ] || { echo "marvin-placeholder-check.sh: no such directory" >&2; exit 2; }
cd "$root" 2>/dev/null || exit 2
[ -d "$plug/templates/docs" ] || { echo "marvin-placeholder-check.sh: no templates/docs under the plugin root" >&2; exit 2; }
# shellcheck source=lib/marvin-hook-lib.sh
. "$plug/scripts/lib/marvin-hook-lib.sh" 2>/dev/null || { echo "marvin-placeholder-check.sh: cannot load the hook lib" >&2; exit 2; }
fm=""; if [ -d .marvin ] && [ ! -L .marvin ]; then fm=$(mh_frontmatter .) || fm=""; fi
D=$(mh_docs_loc "$fm")
# the docs root counts only when no component of it is a symlink (find would otherwise follow the start path)
docs_ok() {
  local p="" c rest="$D/"
  while [ -n "$rest" ]; do c=${rest%%/*}; rest=${rest#*/}; p=${p:+$p/}$c; [ ! -L "$p" ] || return 1; done
  [ -d "$D" ]
}
# The three audience indexes are seeded from the ONE template handbooks/audience-index.md (install step 5, upgrade 4a/4c:
# .docs/handbooks/{developer,user,admin}/index.md); the template itself never exists in a consumer. test-placeholder-check.sh
# ties this list to both skills' wording.
AUDIENCES="developer user admin"
listing=$(cd "$plug/templates/docs" && find . -type f) \
  || { echo "marvin-placeholder-check.sh: could not list templates/docs under the plugin root" >&2; exit 2; }
seeded=$(printf '%s\n' "$listing" | sed 's|^\./||')
mapped=""
while IFS= read -r rel; do
  [ -n "$rel" ] || continue
  case "$rel" in
    handbooks/audience-index.md) for aud in $AUDIENCES; do mapped="$mapped
handbooks/$aud/index.md"; done ;;
    *) mapped="$mapped
$rel" ;;
  esac
done <<EOT
$seeded
EOT
set --
while IFS= read -r rel; do
  [ -n "$rel" ] || continue
  [ "$#" -eq 0 ] || set -- "$@" -o
  set -- "$@" -path "./$D/$rel"
done <<EOT
$mapped
EOT
# find (no -L) never follows a symlink, on BSD and GNU alike; grep gets plain files only.
files() {
  if [ -d .marvin ] && [ ! -L .marvin ]; then
    find .marvin \( -path .marvin/runs -o -path .marvin/reports -o -path .marvin/backups \) -prune -o -type f -print0
  fi
  # "./$D": the root can never be read as a find option (defence in depth — mh_docs_loc already refuses a leading -)
  if docs_ok && [ "$#" -gt 0 ]; then find "./$D" -type f \( "$@" \) -print0; fi
  if [ -f CLAUDE.md ] && [ ! -L CLAUDE.md ]; then printf 'CLAUDE.md\0'; fi
}
{ [ -d .marvin ] && [ ! -L .marvin ]; } || docs_ok || { [ -f CLAUDE.md ] && [ ! -L CLAUDE.md ]; } \
  || { echo "marvin-placeholder-check.sh: no .marvin, $D or CLAUDE.md under the root" >&2; exit 2; }
HIT=':[0-9]+:\{\{[A-Z][A-Z0-9_]*([^A-Za-z0-9_])?$'
# stderr is merged in on purpose: any line that is not a hit line is a read failure, never a clean result.
raw=$(files "$@" 2>&1 \
  | LC_ALL=C xargs -0 grep -noE '\{\{[A-Z][A-Z0-9_]*([^A-Za-z0-9_]|$)' /dev/null 2>&1 \
  | LC_ALL=C grep -vE ':[0-9]+:\{\{(PERIOD_DAYS|SCOPE)(\}|:)$' \
  | LC_ALL=C sed 's|^\./||' \
  | LC_ALL=C tr -c '[:print:]\n' '?')
bad=$(printf '%s\n' "$raw" | LC_ALL=C grep -vE "$HIT" | LC_ALL=C grep -v '^$' | head -n 1)
if [ -n "$bad" ]; then echo "marvin-placeholder-check.sh: could not read all files: $bad" >&2; exit 2; fi
hits=$(printf '%s\n' "$raw" | LC_ALL=C grep -E "$HIT" | LC_ALL=C sed -E 's/(\{\{[A-Z][A-Z0-9_]*)[^A-Za-z0-9_]?$/\1/')
[ -n "$hits" ] || exit 0
printf '%s\n' "$hits" | head -n 200 | sed 's/^/unresolved: /'
n=$(printf '%s\n' "$hits" | wc -l | tr -d ' ')
[ "$n" -le 200 ] || echo "unresolved: … $((n - 200)) more"
exit 1
