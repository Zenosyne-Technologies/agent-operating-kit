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
#   error <reason>      the file is not well-formed JSON (comments and trailing commas count), it or .claude is a
#                       symlink (never followed), autoUpdate is not a boolean or is given twice, the emprove entry's
#                       source is not exactly Zenosyne-Technologies/emprove-marketplace (one source object, each key
#                       once: github + repo, or git/url + its github URL, ref optional), a key name holds an escape
#                       (Claude Code decodes it, so it could hide a second source or emprove), or the CLI failed
# Exit: check 0 (2 on a usage error or a lib-load failure). enable 0 when the status afterwards is on; 1 on error,
# the file left byte-identical; 3 on off, untouched; 2 on a usage error.
# enable: absent -> run "$MARVIN_CLAUDE" plugin marketplace add … --scope project --json in the root (its output goes
# to stderr prefixed "cli: ", as data, never parsed); declared -> insert "autoUpdate": true right after the emprove
# object's opening brace, in the file's own indentation; then re-run check, and on anything but on restore the
# pre-run backup byte for byte (also on INT/TERM; a failed restore keeps the backup and names it). Only the project
# file is read or written: user and local settings never count. What the CLI itself writes outside the project (its
# user-level marketplace state) is the CLI's, and no restore here undoes it.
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
  local doc pr emp n last src wrc
  # a symlinked file or .claude dir could point outside the project (even at user settings): refuse, never follow
  if [ -L "$root/.claude" ] || [ -L "$file" ]; then echo "error settings.json is a symlink"; return; fi
  [ -f "$file" ] || { echo absent; return; }
  doc=$(head -c "$MH_MAX_IN" -- "$file" 2>/dev/null) || { echo "error unreadable settings.json"; return; }
  # members at the root walks the whole object: a comment, a trailing comma or a truncation fails it; walk then
  # refuses any text after the root object
  printf '%s\n' "$doc" | mh_json members "" >/dev/null 2>&1 || { echo "error unreadable settings.json"; return; }
  pr=$(printf '%s\n' "$doc" | walk probe); wrc=$?
  [ "$wrc" = 3 ] && { echo "error escaped key in settings.json"; return; }   # Claude Code would decode it; never guess
  [ "$wrc" = 0 ] || { echo "error unreadable settings.json"; return; }
  read -r emp n last src <<EOF
$pr
EOF
  [ "$emp" = 1 ] || { echo absent; return; }
  [ "$src" = 1 ] || { echo "error emprove points at another source"; return; }   # never auto-update a foreign source
  [ "$n" = 0 ] && { echo declared; return; }
  [ "$n" = 1 ] || { echo "error duplicate autoUpdate keys"; return; }
  case "$last" in true) echo on ;; false) echo off ;; *) echo "error autoUpdate is not a boolean" ;; esac
}

# walk probe|insert — one string-aware, depth-tracked pass over the settings JSON, so an "emprove" or "autoUpdate"
# key anywhere but extraKnownMarketplaces.emprove is never the target. The last emprove object wins, as it does for
# Claude Code's own parser. probe (stdin: the file) prints `<emprove found 0|1> <autoUpdate count> <raw value>`, the
# raw value being the literal (true, false, null, 1), or string / container — so a quoted "true" is not a boolean.
# insert (stdin: the file then one \001 sentinel byte, so a missing or present final newline survives the record
# split) prints the file with "autoUpdate": true added as that object's first member, in the file's own indentation.
walk() {
  awk -v mode="$1" -v want="$REPO" '
  { s = s $0 "\n" }
  END {
    n = length(s); depth = 0; key = ""; at = 0; emp = 0; cnt = 0; last = ""
    for (i = 1; i <= n; i++) {
      c = substr(s, i, 1)
      if (closed && !index(" \t\r\n\001", c)) { trail = 1; break }   # text after the root object
      if (c == "\"") {
        v = ""; i++
        while (i <= n) { c = substr(s, i, 1); if (c == "\\") { v = v substr(s, i, 2); i += 2; continue } if (c == "\"") break; v = v c; i++ }
        j = i + 1; while (j <= n && index(" \t\r\n", substr(s, j, 1))) j++
        key = (substr(s, j, 1) == ":") ? v : ""
        if (key != "" && index(key, "\\")) { esc = 1; break }   # an escaped key name: refused, never decoded
        if (key == "autoUpdate" && depth == 3 && path[2] == "extraKnownMarketplaces" && path[3] == "emprove") {
          j++; while (j <= n && index(" \t\r\n", substr(s, j, 1))) j++
          c = substr(s, j, 1)
          if (c == "\"") raw = "string"; else if (c == "{" || c == "[") raw = "container"
          else { raw = ""; while (j <= n && !index(",}] \t\r\n", substr(s, j, 1))) { raw = raw substr(s, j, 1); j++ } }
          cnt++; last = raw
        }
        if (key == "source" && depth == 3 && path[2] == "extraKnownMarketplaces" && path[3] == "emprove") srcn++
        if (key != "" && depth == 4 && path[2] == "extraKnownMarketplaces" && path[3] == "emprove" && path[4] == "source") {
          # one member of the source object: count it, and keep its string value raw (escapes kept, so an escaped
          # value never equals the plain kit value); a non-string value is marked, and refused below
          kc[key]++; klist = klist "\001" key
          j++; while (j <= n && index(" \t\r\n", substr(s, j, 1))) j++
          if (substr(s, j, 1) == "\"") {
            sv = ""; j++
            while (j <= n) { c2 = substr(s, j, 1); if (c2 == "\\") { sv = sv substr(s, j, 2); j += 2; continue } if (c2 == "\"") break; sv = sv c2; j++ }
            kv[key] = sv
          } else kv[key] = "\001"
        }
        continue
      }
      if (c == "{" || c == "[") { depth++; path[depth] = key; key = ""
        if (c == "{" && depth == 3 && path[2] == "extraKnownMarketplaces" && path[3] == "emprove") { at = i; emp = 1; cnt = 0; last = ""; srcn = 0; klist = ""; split("", kc); split("", kv) }
        continue }
      if (c == "}" || c == "]") { depth--; key = ""; if (depth == 0) closed = 1; continue }
      if (!index(" \t\r\n:", c)) key = ""
    }
    if (esc) exit 3
    if (trail) exit 2
    if (mode == "probe") {
      # the source names the kit marketplace the way Claude Code reads it: exactly one source object, every
      # member once and a string, and the type decides which keys count. github: {source, repo, ref} with repo the
      # kit repo; git or url: {source, url, ref} with url the kit URL (case-insensitive, optional .git or /). A
      # duplicate key, a stray url/repo/path, or any other type is refused, so no second value can ride along.
      t = kv["source"]
      ok = (srcn == 1 && kc["source"] == 1)
      if (t == "github") { allow = "\001source\001repo\001ref\001"; need = "repo" }
      else if (t == "git" || t == "url") { allow = "\001source\001url\001ref\001"; need = "url" }
      else ok = 0
      m = split(klist, kl, "\001")
      for (q = 2; q <= m; q++) if (kc[kl[q]] != 1 || kv[kl[q]] == "\001" || !index(allow, "\001" kl[q] "\001")) ok = 0
      if (ok) {
        u = tolower(kv[need]); w = tolower(want)
        if (need == "repo") ok = (u == w)
        else { sub(/\/$/, "", u); sub(/\.git$/, "", u); ok = (u == "https://github.com/" w || u == "git@github.com:" w) }
      }
      printf "%d %d %s %d\n", emp, cnt, (last == "" ? "-" : last), ok; exit 0 }
    if (!at) exit 1
    j = at + 1; while (j <= n && index(" \t\r", substr(s, j, 1))) j++
    empty = (substr(s, j, 1) == "}")
    nl = (substr(s, j, 1) == "\n")
    eol = (j > 1 && substr(s, j - 1, 1) == "\r") ? "\r\n" : "\n"
    if (nl) {
      # multi-line: one new line, indented like the member after it (or one step past the brace line when empty)
      k = j + 1; ind = ""
      while (k <= n && index(" \t", substr(s, k, 1))) { ind = ind substr(s, k, 1); k++ }
      if (substr(s, k, 1) == "}") {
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
trap 'rm -rf "$tmp"; [ -n "${sib:-}" ] && rm -f -- "$sib"' EXIT
had=0; [ -f "$file" ] && { cp -p -- "$file" "$tmp/backup" || { echo "error cannot back up settings.json"; exit 1; }; had=1; }
restore() { rm -f -- "$file"; [ "$had" = 1 ] && { cp -p -- "$tmp/backup" "$file"; return; }; return 0; }   # rm first: never write through a link the CLI left
# a failed restore keeps the backup (the EXIT trap would delete it) and says where it is
fail() { restore || { trap - EXIT; echo "error $1 (restore failed; backup kept at $tmp/backup)"; exit 1; }; echo "error $1"; exit 1; }
trap 'fail interrupted' INT TERM

if [ "$st" = absent ]; then
  ( cd -- "$root" && "${MARVIN_CLAUDE:-claude}" plugin marketplace add "$REPO" --scope project --json ) > "$tmp/cli" 2>&1
  crc=$?
  tr -d '\000-\010\013-\037\177' < "$tmp/cli" | sed 's/^/cli: /' >&2   # data: control bytes (terminal escapes) dropped
  [ "$crc" = 0 ] || fail "cli exit $crc"
  st=$(status)
  case "$st" in on|declared) ;; off) fail "cli declared autoUpdate false" ;; *) fail "not declared after cli" ;; esac
fi

if [ "$st" = declared ]; then
  { head -c "$MH_MAX_IN" -- "$file"; printf '\001'; } | walk insert > "$tmp/new" || fail "emprove entry not found for the insert"
  # a sibling copy keeps the file's mode, gets the new bytes, then is renamed over it: a crash mid-write never
  # leaves a truncated settings.json. Without a writable .claude dir, write in place (the backup still covers it).
  # mktemp makes a new regular file with a random name, so a planted link is never written through
  if sib=$(mktemp "$file.marvin.XXXXXX" 2>/dev/null) && cp -p -- "$file" "$sib" 2>/dev/null; then
    { cat "$tmp/new" > "$sib" && mv -f -- "$sib" "$file"; } || { rm -f -- "$sib"; fail "cannot write settings.json"; }
  else
    [ -n "${sib:-}" ] && rm -f -- "$sib"; sib=""
    cat "$tmp/new" > "$file" || fail "cannot write settings.json"
  fi
fi

st=$(status)
[ "$st" = on ] || fail "merge not verified ($st)"
echo on
exit 0
