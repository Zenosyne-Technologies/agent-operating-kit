#!/usr/bin/env bash
# marvin-autoupdate.sh — does this project's committed .claude/settings.json turn on Claude Code's own plugin
# auto-update for the emprove marketplace (marvin, marvin-progress, token-telemetry)? `check` reads; `enable` writes,
# and is run by the install and upgrade skills only after the user said yes. The kit makes no network call of its own:
# the one command that may reach the network is `claude plugin marketplace add`, and only on `enable` from `absent`.
# Usage: bash marvin-autoupdate.sh check|enable [<project-root>]   (default root: $CLAUDE_PROJECT_DIR, else $PWD)
# Stdout, one status line:
#   on                  the project settings declare emprove under extraKnownMarketplaces with autoUpdate true
#   off                 declared with autoUpdate false — the project's own choice, never changed
#   declared            declared without autoUpdate
#   absent              no settings file, or no emprove entry in it
#   error <reason>      the file is not well-formed JSON (comments and trailing commas count), autoUpdate is not a
#                       boolean, or the CLI failed
# Exit: check 0 (2 on a usage error or a lib-load failure). enable 0 when the status afterwards is on; 1 on error,
# the file left byte-identical; 3 on off, untouched; 2 on a usage error.
# enable: absent -> run "$MARVIN_CLAUDE" plugin marketplace add … --scope project --json in the root (its output goes
# to stderr prefixed "cli: ", as data, never parsed); declared -> insert "autoUpdate": true right after the emprove
# object's opening brace, in the file's own indentation; then re-run check, and on anything but on restore the
# pre-run backup byte for byte. Only the project file is read or written: user and local settings never count.
# Seams: MARVIN_CLAUDE (default claude), CLAUDE_PROJECT_DIR.
set -u
export LC_ALL=C
. "$(dirname "$0")/lib/marvin-hook-lib.sh" 2>/dev/null || { echo "marvin-autoupdate.sh: cannot load lib/marvin-hook-lib.sh" >&2; exit 2; }
case "${1:-}" in check|enable) ;; *) echo "usage: marvin-autoupdate.sh check|enable [<project-root>]" >&2; exit 2 ;; esac
[ "$#" -le 2 ] || { echo "usage: marvin-autoupdate.sh check|enable [<project-root>]" >&2; exit 2; }
mode=$1
root="${2:-${CLAUDE_PROJECT_DIR:-$PWD}}"
file="$root/.claude/settings.json"
REPO=Zenosyne-Technologies/emprove-marketplace
KEY=extraKnownMarketplaces.emprove

status() {
  local doc au
  [ -f "$file" ] || { echo absent; return; }
  doc=$(head -c "$MH_MAX_IN" -- "$file" 2>/dev/null) || { echo "error unreadable settings.json"; return; }
  # members at the root walks the whole object: a comment, a trailing comma or a truncation fails it
  printf '%s\n' "$doc" | mh_json members "" >/dev/null 2>&1 || { echo "error unreadable settings.json"; return; }
  printf '%s\n' "$doc" | mh_json members "$KEY" >/dev/null 2>&1 || { echo absent; return; }
  if ! au=$(printf '%s\n' "$doc" | mh_json get "$KEY.autoUpdate" 2>/dev/null); then
    # absent, or an object: an object is not "absent", and inserting a second autoUpdate would hide it
    printf '%s\n' "$doc" | mh_json members "$KEY.autoUpdate" >/dev/null 2>&1 && { echo "error autoUpdate is not a boolean"; return; }
    echo declared; return
  fi
  case "$au" in true) echo on ;; false) echo off ;; *) echo "error autoUpdate is not a boolean" ;; esac
}

# insert_autoupdate — stdin: the settings file followed by one \001 sentinel byte (so a missing or present final
# newline survives the record split). Prints it with "autoUpdate": true added as the first member of
# extraKnownMarketplaces.emprove (depth-tracked, string-aware, so an "emprove" key anywhere else is never the target).
insert_autoupdate() {
  awk '
  { s = s $0 "\n" }
  END {
    n = length(s); depth = 0; key = ""; at = 0
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      if (c == "\"") {
        v = ""; i++
        while (i <= n) { c = substr(s, i, 1); if (c == "\\") { v = v substr(s, i, 2); i += 2; continue } if (c == "\"") break; v = v c; i++ }
        j = i + 1; while (j <= n && index(" \t\r\n", substr(s, j, 1))) j++
        key = (substr(s, j, 1) == ":") ? v : ""
        continue
      }
      if (c == "{" || c == "[") { depth++; path[depth] = key; key = ""
        if (c == "{" && depth == 3 && path[2] == "extraKnownMarketplaces" && path[3] == "emprove") { at = i; break }
        continue }
      if (c == "}" || c == "]") { depth--; key = ""; continue }
      if (!index(" \t\r\n:", c)) key = ""
    }
    if (!at) exit 1
    j = at + 1; while (j <= n && index(" \t\r", substr(s, j, 1))) j++
    empty = (substr(s, j, 1) == "}")
    nl = (substr(s, j, 1) == "\n")
    eol = (j > 1 && substr(s, j - 1, 1) == "\r") ? "\r\n" : "\n"
    if (nl) {
      # multi-line: one new line, indented like the member after it (or one step past the brace line when empty)
      k = j + 1; ind = ""
      while (k <= n && index(" \t", substr(s, k, 1))) { ind = ind substr(s, k, 1); k++ }
      if (empty || substr(s, k, 1) == "}") {
        b = at; while (b > 1 && substr(s, b - 1, 1) != "\n") b--
        ind = ""; while (index(" \t", substr(s, b, 1))) { ind = ind substr(s, b, 1); b++ }
        ins = eol ind "  \"autoUpdate\": true"
      } else ins = eol ind "\"autoUpdate\": true,"
      out = substr(s, 1, at) ins substr(s, at + 1)
    } else {
      out = substr(s, 1, at) (empty ? "\"autoUpdate\":true" : "\"autoUpdate\":true,") substr(s, at + 1)
    }
    printf "%s", substr(out, 1, length(out) - 2)   # drop the sentinel and the newline awk added after it
  }'
}

st=$(status)
if [ "$mode" = check ]; then echo "$st"; exit 0; fi

case "$st" in
  on) echo on; exit 0 ;;
  off) echo off; exit 3 ;;
  error*) echo "$st"; exit 1 ;;
esac

tmp=$(mktemp -d "${TMPDIR:-/tmp}/marvin-autoupdate.XXXXXX") || { echo "error no temp dir"; exit 1; }
trap 'rm -rf "$tmp"' EXIT
had=0; [ -f "$file" ] && { cp -p "$file" "$tmp/backup" || { echo "error cannot back up settings.json"; exit 1; }; had=1; }
restore() { if [ "$had" = 1 ]; then cp -p "$tmp/backup" "$file"; else rm -f "$file"; fi; }
fail() { restore; echo "error $1"; exit 1; }

if [ "$st" = absent ]; then
  ( cd "$root" && "${MARVIN_CLAUDE:-claude}" plugin marketplace add "$REPO" --scope project --json ) > "$tmp/cli" 2>&1
  crc=$?
  sed 's/^/cli: /' "$tmp/cli" >&2
  [ "$crc" = 0 ] || fail "cli exit $crc"
  st=$(status)
  case "$st" in on|declared) ;; off) fail "cli declared autoUpdate false" ;; *) fail "not declared after cli" ;; esac
fi

if [ "$st" = declared ]; then
  { head -c "$MH_MAX_IN" -- "$file"; printf '\001'; } | insert_autoupdate > "$tmp/new" || fail "emprove entry not found for the insert"
  cat "$tmp/new" > "$file" || fail "cannot write settings.json"
fi

st=$(status)
[ "$st" = on ] || fail "merge not verified ($st)"
echo on
exit 0
