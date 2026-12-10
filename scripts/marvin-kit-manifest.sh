#!/usr/bin/env bash
# marvin-kit-manifest.sh — the committed kit integrity manifest (AOS-353; OWASP AST01/AST07/AST09).
#
#   marvin-kit-manifest.sh record <root> <kit_version>   write <root>/.marvin/kit-manifest
#   marvin-kit-manifest.sh check <root>                  compare the kit-owned files against it
#
# The manifest covers the kit-owned installed files, `.marvin/CLAUDE.marvin.md` and `.marvin/agents/**`
# (regular files only), never itself. Format: `# kit_version: <X.Y.Z>`, `# recorded: <UTC ISO>`, then one
# `<sha256>  <repo-relative path>` line per file, sorted by path (C locale). It is committed, so a pulled
# upgrade, a fresh clone and a worktree verify cleanly. Hash: `shasum -a 256`, else `sha256sum`, one call per
# file; a file that holds a CR is hashed with every CR that ends a line dropped (CRLF → LF, a final CR too),
# so a Windows checkout reads the same, and a LF-only file is hashed as it is; the manifest is parsed with
# every CR dropped and blank lines skipped.
#
# record: rc 0 written · 2 usage (no .marvin, a version not X.Y.Z, no hash tool) · 3 refused — a symlink
#   at .marvin, .marvin/agents, the core or the manifest, any non-regular non-directory entry (a symlink,
#   a FIFO) at the core or under .marvin/agents, or a path there holding a newline, or a covered file or
#   folder under .marvin/agents that cannot be read or entered (a constant message on stderr, nothing written,
#   an existing manifest untouched). Writers: only the install and upgrade skills (the orchestrator; .marvin/** is an
#   agent-config path), committing it in the same commit as the files it covers.
# check: stdout is only `changed|missing|extra <path>` lines, or `no-manifest`; rc 0 clean, 1 drift,
#   4 no manifest. Every non-directory entry is listed; only a regular file is ever opened, nothing is
#   followed: a recorded path that is now a symlink or a FIFO is `changed`, an unrecorded one `extra`;
#   a path holding a newline (the format cannot carry it) is `extra .marvin/agents`. Never fails open.
#   Manifest lines outside the covered scope are ignored, never followed. An unreadable covered file is
#   `changed` (only itself); a symlink, directory or FIFO at the manifest path is `changed .marvin/kit-manifest`.
#   An unreadable folder under .marvin/agents (or .marvin/agents itself) is `changed <folder>`, its files never
#   listed as missing: a folder find cannot enter never drops its files silently.
#   Names first: `missing` and `extra` (and unreadable folders) print before any file is hashed, so a check cut
#   short by the SessionStart time-out has already named them. Only a regular file of at most 1 MiB is ever hashed;
#   a larger one is `changed` (recorded) or `extra` without being opened, and record refuses it (rc 3).
# Neither mode ever prints file content; paths print with control characters replaced by `?`.
set -u
LC_ALL=C; export LC_ALL

MANIFEST_REL=.marvin/kit-manifest
CORE_REL=.marvin/CLAUDE.marvin.md
AGENTS_REL=.marvin/agents
MAX_MANIFEST=1048576
MAX_FILE=1048576  # a covered file over this is never hashed: `changed` (recorded) or `extra`; record refuses it
CR=$(printf '\r')
NL='
'
NONREG=$(printf '%064d' 0 | tr 0 -)  # the hash column of a non-regular entry: never a sha256
USAGE="usage: marvin-kit-manifest.sh record <root> <kit_version> | check <root>"

usage() { printf '%s\n' "$USAGE" >&2; exit 2; }

# pick_hash — HASH is the sha256 command: shasum -a 256, else sha256sum; rc 1 when neither exists
pick_hash() {
  if command -v shasum >/dev/null 2>&1; then HASH="shasum -a 256"
  elif command -v sha256sum >/dev/null 2>&1; then HASH="sha256sum"
  else return 1; fi
}

# covered_files — every covered non-directory entry's repo-relative path (regular file, symlink, FIFO, ...),
# one per line, sorted (cwd = root). Names holding a newline are left out here: newline_names reports them.
covered_files() {
  {
    if [ -e "$CORE_REL" ] || [ -L "$CORE_REL" ]; then printf '%s\n' "$CORE_REL"; fi
    if [ -d "$AGENTS_REL" ] && [ ! -L "$AGENTS_REL" ]; then find "$AGENTS_REL" ! -type d ! -path "*$NL*" -print 2>/dev/null; fi
  } | LC_ALL=C sort
}

# unreadable_dirs — prints each covered folder that cannot be read or entered, one per line: .marvin/agents
# itself, or a folder under it that find reports (cwd = root). A find that fails with no such folder named
# (a newline-named folder it cannot enter) names .marvin/agents, so nothing under it is dropped unseen.
# covered_files cannot carry this out of its pipeline, so record and check ask here, before they list.
unreadable_dirs() {
  local dirs d rc n=0
  [ -d "$AGENTS_REL" ] && [ ! -L "$AGENTS_REL" ] || return 0
  if [ ! -r "$AGENTS_REL" ] || [ ! -x "$AGENTS_REL" ]; then printf '%s\n' "$AGENTS_REL"; return 0; fi
  dirs=$(find "$AGENTS_REL" -type d ! -path "*$NL*" -print 2>/dev/null); rc=$?
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    if [ ! -r "$d" ] || [ ! -x "$d" ]; then printf '%s\n' "$d"; n=$((n+1)); fi
  done <<EOF
$dirs
EOF
  if [ "$rc" != 0 ] && [ "$n" = 0 ]; then printf '%s\n' "$AGENTS_REL"; fi
  return 0
}

# newline_names — prints something when a path under .marvin/agents holds a newline (the manifest format
# cannot represent it)
newline_names() {
  if [ -d "$AGENTS_REL" ] && [ ! -L "$AGENTS_REL" ]; then find "$AGENTS_REL" -path "*$NL*" -print 2>/dev/null | head -c 1; fi
}

# hash_one <path> <has_cr> — sets H1 (no subshell: every fork counts under the hook's 2 s) to the sha256 of
# ONE regular file, read through its own redirect: with every line-ending CR dropped (CRLF → LF) when has_cr
# is 1, as it is for a file holding a CR; a LF-only file is hashed as it is. H1 is NONREG when the file
# cannot be read or the tool fails: an unreadable file never gets a neighbour's hash, nor a valid-looking one.
hash_one() {
  local norm
  if [ "$2" = 1 ]; then
    norm=$( { set -o pipefail; { LC_ALL=C sed "s/$CR\$//" | $HASH; } < "$1"; } 2>/dev/null ) || norm=""
  else
    norm=$( { set -o pipefail; $HASH < "$1"; } 2>/dev/null ) || norm=""
  fi
  H1=${norm%% *}
  [ "${#H1}" = 64 ] || H1=$NONREG
}

# hash_files — stdin: paths; stdout: `<sha256>  <path>` per path, each file hashed on its own (no multi-file
# call whose output could shift). One cheap `grep -l` finds the files that hold a CR; only those are
# normalised (a SessionStart hook runs this under a 2 s timeout). An entry that is not a regular file (a
# symlink, a FIFO) is never opened: its line carries NONREG, so check reads it as drift; so does a file that
# cannot be read, and a regular file over MAX_FILE (never opened either: no hostile size can stall the hash).
hash_files() {
  local paths=() p crs cr big
  while IFS= read -r p; do
    if [ -f "$p" ] && [ ! -L "$p" ]; then paths[${#paths[@]}]=$p; else printf '%s  %s\n' "$NONREG" "$p"; fi
  done
  [ "${#paths[@]}" -gt 0 ] || return 0
  big=$(find "$CORE_REL" "$AGENTS_REL" -type f -size +"${MAX_FILE}c" ! -path "*$NL*" -print 2>/dev/null)
  # -U: grep on Windows (Git Bash) reads text mode and drops each line's CR, so a CRLF checkout would never
  # be normalised; a grep without -U (rc 2) is asked again without it (AOS-227)
  crs=$(grep -lU "$CR" -- "${paths[@]}" 2>/dev/null); [ $? -le 1 ] || crs=$(grep -l "$CR" -- "${paths[@]}" 2>/dev/null)
  for p in "${paths[@]}"; do
    case "$NL$big$NL" in *"$NL$p$NL"*) printf '%s  %s\n' "$NONREG" "$p"; continue ;; esac  # over the cap: never opened
    cr=0
    case "$NL$crs$NL" in *"$NL$p$NL"*) cr=1 ;; esac
    hash_one "$p" "$cr"; printf '%s  %s\n' "$H1" "$p"
  done
}

# refuse_links — rc 1 on any symlink or other non-regular entry, or a newline name, that record must not
# write through, hash or represent (cwd = root)
refuse_links() {
  [ -L .marvin ] || [ -L "$AGENTS_REL" ] || [ -L "$CORE_REL" ] || [ -L "$MANIFEST_REL" ] && return 1
  [ -e "$CORE_REL" ] && [ ! -f "$CORE_REL" ] && return 1
  if [ -d "$AGENTS_REL" ]; then
    [ -z "$(find "$AGENTS_REL" -type l -print 2>/dev/null | head -n 1)" ] || return 1
    [ -z "$(find "$AGENTS_REL" ! -type d ! -type f -print 2>/dev/null | head -n 1)" ] || return 1
    [ -z "$(newline_names)" ] || return 1
  fi
  return 0
}

# scope_filter — stdin: manifest text (CRs already dropped); stdout: its in-scope `<sha256>  <path>` lines
scope_filter() {
  awk -v core="$CORE_REL" -v agents="$AGENTS_REL/" '
    length($0) < 67 || substr($0, 65, 2) != "  " || substr($0, 1, 64) ~ /[^0-9a-f]/ { next }
    { p = substr($0, 67) }
    p != core && (index(p, agents) != 1 || p ~ /(^|\/)\.\.?(\/|$)/) { next }
    { print }'
}

cmd_record() {
  [ $# = 2 ] || usage
  local ver="$2" tmp
  case "$ver" in *[!0-9.]*) usage ;; esac
  [ "${#ver}" -le 20 ] && printf '%s' "$ver" | grep -Eq '^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$' || usage
  cd -- "$1" 2>/dev/null || usage
  [ -L .marvin ] && exit 3
  [ -d .marvin ] || usage
  refuse_links || exit 3
  [ -z "$(unreadable_dirs)" ] || { printf '%s\n' "marvin-kit-manifest: a covered file is unreadable; nothing recorded" >&2; exit 3; }
  pick_hash || { printf '%s\n' "marvin-kit-manifest: no sha256 tool (shasum or sha256sum)" >&2; exit 2; }
  [ -e "$MANIFEST_REL" ] && [ ! -f "$MANIFEST_REL" ] && exit 3
  tmp=$(mktemp .marvin/.kit-manifest.XXXXXX 2>/dev/null) || exit 2
  {
    printf '# kit_version: %s\n' "$ver"
    printf '# recorded: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    covered_files | hash_files
  } > "$tmp" || { rm -f -- "$tmp" 2>/dev/null; exit 2; }
  if grep -q -- "^$NONREG  " "$tmp"; then rm -f -- "$tmp"; printf '%s\n' "marvin-kit-manifest: a covered file is unreadable; nothing recorded" >&2; exit 3; fi
  mv -f -- "$tmp" "$MANIFEST_REL" || { rm -f -- "$tmp" 2>/dev/null; exit 2; }
  exit 0
}

cmd_check() {
  [ $# = 1 ] || usage
  local want names unread pre common hv post drift=0
  cd -- "$1" 2>/dev/null || { printf 'no-manifest\n'; exit 4; }
  if [ -L .marvin ] || [ ! -d .marvin ]; then printf 'no-manifest\n'; exit 4; fi
  if [ -L "$MANIFEST_REL" ] || { [ -e "$MANIFEST_REL" ] && [ ! -f "$MANIFEST_REL" ]; }; then printf 'changed %s\n' "$MANIFEST_REL"; exit 1; fi
  [ -f "$MANIFEST_REL" ] || { printf 'no-manifest\n'; exit 4; }
  pick_hash || { printf '%s\n' "marvin-kit-manifest: no sha256 tool (shasum or sha256sum)" >&2; exit 2; }
  want=$(head -c "$MAX_MANIFEST" -- "$MANIFEST_REL" 2>/dev/null | tr -d "$CR" | scope_filter)
  names=$(covered_files)
  unread=$(unreadable_dirs)
  # Phase 1, names only, before any file is hashed: missing / extra / unreadable folders. They print at once,
  # so a check cut short (the SessionStart time-out) has already said what it found by name.
  pre=$(UNREAD="$unread" awk '
    FILENAME == ARGV[1] { if (length($0) > 66) w[substr($0, 67)] = 1; next }
    $0 != "" { h[$0] = 1 }
    function under(p,   d) { for (d in u) if (p == d || index(p, d "/") == 1) return 1; return 0 }
    END {
      n = split(ENVIRON["UNREAD"], D, "\n")
      for (i = 1; i <= n; i++) if (D[i] != "") u[D[i]] = 1
      for (p in w) { if (under(p)) continue; if (!(p in h)) print "missing " p; else print "both " p }
      for (p in h) if (!(p in w) && !under(p)) print "extra " p
      for (d in u) print "changed " d
    }' <(printf '%s\n' "$want") <(printf '%s\n' "$names") | LC_ALL=C sort -k2)
  common=$(printf '%s\n' "$pre" | grep '^both ' | cut -c6-)
  pre=$(printf '%s\n' "$pre" | grep -v '^both ')
  [ -n "$(newline_names)" ] && pre=$(printf '%s\nextra %s' "$pre" "$AGENTS_REL")
  if emit_drift "$pre"; then drift=1; fi
  # Phase 2: hash only the names both sides carry (a non-regular or oversized one is never opened).
  if [ -n "$common" ]; then
    hv=$(printf '%s\n' "$common" | hash_files)
    post=$(awk '
      FILENAME == ARGV[1] { if (length($0) > 66) w[substr($0, 67)] = substr($0, 1, 64); next }
      length($0) > 66 { p = substr($0, 67); if (p in w && w[p] != substr($0, 1, 64)) print "changed " p }' \
      <(printf '%s\n' "$want") <(printf '%s\n' "$hv") | LC_ALL=C sort -k2)
    if emit_drift "$post"; then drift=1; fi
  fi
  [ "$drift" = 1 ] && exit 1
  exit 0
}

# emit_drift <lines> — prints each `kind path` line (a `missing` path that still exists in any form is `changed`;
# control characters in a path print as `?`); rc 0 when something printed, 1 when there was nothing to print
emit_drift() {
  local line kind p n=0
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    kind=${line%% *}; p=${line#* }
    if [ "$kind" = missing ]; then
      if [ -e "$p" ] || [ -L "$p" ]; then kind=changed; fi
    fi
    printf '%s %s' "$kind" "$p" | LC_ALL=C tr '\000-\037\177' '?'
    printf '\n'; n=$((n+1))
  done <<EOF
$1
EOF
  [ "$n" -gt 0 ]
}

case "${1:-}" in
  record) shift; cmd_record "$@" ;;
  check) shift; cmd_check "$@" ;;
  *) usage ;;
esac
