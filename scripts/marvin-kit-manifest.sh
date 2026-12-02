#!/usr/bin/env bash
# marvin-kit-manifest.sh — the committed kit integrity manifest (AOS-353; OWASP AST01/AST07/AST09).
#
#   marvin-kit-manifest.sh record <root> <kit_version>   write <root>/.marvin/kit-manifest
#   marvin-kit-manifest.sh check <root>                  compare the kit-owned files against it
#
# The manifest covers the kit-owned installed files, `.marvin/CLAUDE.marvin.md` and `.marvin/agents/**`
# (regular files only), never itself. Format: `# kit_version: <X.Y.Z>`, `# recorded: <UTC ISO>`, then one
# `<sha256>  <repo-relative path>` line per file, sorted by path (C locale). It is committed, so a pulled
# upgrade, a fresh clone and a worktree verify cleanly. Hash: `shasum -a 256`, else `sha256sum`; a file's
# content is hashed with every CR that ends a line dropped (CRLF → LF, a final CR too), so a Windows
# checkout reads the same; the manifest is parsed with every CR dropped and blank lines skipped.
#
# record: rc 0 written · 2 usage (no .marvin, a version not X.Y.Z, no hash tool) · 3 refused — a symlink
#   at .marvin, .marvin/agents, the core or the manifest, any non-regular non-directory entry (a symlink,
#   a FIFO) at the core or under .marvin/agents, or a path there holding a newline. Writers: only the install and upgrade skills (the orchestrator; .marvin/** is an
#   agent-config path), committing it in the same commit as the files it covers.
# check: stdout is only `changed|missing|extra <path>` lines, or `no-manifest`; rc 0 clean, 1 drift,
#   4 no manifest. Every non-directory entry is listed; only a regular file is ever opened, nothing is
#   followed: a recorded path that is now a symlink or a FIFO is `changed`, an unrecorded one `extra`;
#   a path holding a newline (the format cannot carry it) is `extra .marvin/agents`. Never fails open.
#   Manifest lines outside the covered scope are ignored, never followed.
# Neither mode ever prints file content; paths print with control characters replaced by `?`.
set -u
LC_ALL=C; export LC_ALL

MANIFEST_REL=.marvin/kit-manifest
CORE_REL=.marvin/CLAUDE.marvin.md
AGENTS_REL=.marvin/agents
MAX_MANIFEST=1048576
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

# newline_names — prints something when a path under .marvin/agents holds a newline (the manifest format
# cannot represent it)
newline_names() {
  if [ -d "$AGENTS_REL" ] && [ ! -L "$AGENTS_REL" ]; then find "$AGENTS_REL" -path "*$NL*" -print 2>/dev/null | head -c 1; fi
}

# normalised_hash <path> — the sha256 of the file with every line-ending CR dropped (CRLF → LF)
normalised_hash() {
  local norm
  norm=$(LC_ALL=C sed "s/$CR\$//" -- "$1" 2>/dev/null | $HASH 2>/dev/null) || norm=""
  printf '%s' "${norm%% *}"
}

# hash_files — stdin: paths; stdout: `<sha256>  <path>` per path. Files holding no CR are hashed in one
# tool call (a SessionStart hook runs this); a file holding a CR is normalised first. An entry that is not
# a regular file (a symlink, a FIFO) is never opened: its line carries NONREG, so check reads it as drift.
hash_files() {
  local paths=() plain=() hashes=() p h j=0 crs
  while IFS= read -r p; do
    if [ -f "$p" ] && [ ! -L "$p" ]; then paths[${#paths[@]}]=$p; else printf '%s  %s\n' "$NONREG" "$p"; fi
  done
  [ "${#paths[@]}" -gt 0 ] || return 0
  crs=$(grep -l "$CR" -- "${paths[@]}" 2>/dev/null)
  for p in "${paths[@]}"; do
    case "$NL$crs$NL" in *"$NL$p$NL"*) ;; *) plain[${#plain[@]}]=$p ;; esac
  done
  if [ "${#plain[@]}" -gt 0 ]; then
    while IFS= read -r h; do h=${h#\\}; hashes[${#hashes[@]}]=${h%% *}; done < <($HASH -- "${plain[@]}" 2>/dev/null)
  fi
  for p in "${paths[@]}"; do
    case "$NL$crs$NL" in *"$NL$p$NL"*) h=$(normalised_hash "$p") ;; *) h=${hashes[$j]:-}; j=$((j + 1)) ;; esac
    [ "${#h}" = 64 ] || h=unreadable
    printf '%s  %s\n' "$h" "$p"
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
  pick_hash || { printf '%s\n' "marvin-kit-manifest: no sha256 tool (shasum or sha256sum)" >&2; exit 2; }
  [ -e "$MANIFEST_REL" ] && [ ! -f "$MANIFEST_REL" ] && exit 3
  tmp=$(mktemp .marvin/.kit-manifest.XXXXXX 2>/dev/null) || exit 2
  {
    printf '# kit_version: %s\n' "$ver"
    printf '# recorded: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    covered_files | hash_files
  } > "$tmp" && mv -f -- "$tmp" "$MANIFEST_REL"
  local rc=$?
  rm -f -- "$tmp" 2>/dev/null
  [ "$rc" = 0 ] || exit 2
  exit 0
}

cmd_check() {
  [ $# = 1 ] || usage
  local want have out p kind line
  cd -- "$1" 2>/dev/null || { printf 'no-manifest\n'; exit 4; }
  if [ -L .marvin ] || [ ! -d .marvin ]; then printf 'no-manifest\n'; exit 4; fi
  if [ -L "$MANIFEST_REL" ]; then printf 'changed %s\n' "$MANIFEST_REL"; exit 1; fi
  [ -f "$MANIFEST_REL" ] || { printf 'no-manifest\n'; exit 4; }
  pick_hash || { printf '%s\n' "marvin-kit-manifest: no sha256 tool (shasum or sha256sum)" >&2; exit 2; }
  want=$(head -c "$MAX_MANIFEST" -- "$MANIFEST_REL" 2>/dev/null | tr -d "$CR" | scope_filter)
  have=$(covered_files | hash_files)
  out=$(awk '
    FILENAME == ARGV[1] { if (length($0) > 66) w[substr($0, 67)] = substr($0, 1, 64); next }
    length($0) > 66 { p = substr($0, 67); h[p] = substr($0, 1, 64) }
    END {
      for (p in w) { if (!(p in h)) print "missing " p; else if (w[p] != h[p]) print "changed " p }
      for (p in h) if (!(p in w)) print "extra " p
    }' <(printf '%s\n' "$want") <(printf '%s\n' "$have") | LC_ALL=C sort -k2)
  [ -n "$(newline_names)" ] && out=$(printf '%s\nextra %s' "$out" "$AGENTS_REL")
  out=$(printf '%s\n' "$out" | grep -v '^$')
  [ -n "$out" ] || exit 0
  while IFS= read -r line; do
    kind=${line%% *}; p=${line#* }
    if [ "$kind" = missing ]; then
      if [ -e "$p" ] || [ -L "$p" ]; then kind=changed; fi
    fi
    printf '%s %s' "$kind" "$p" | LC_ALL=C tr '\000-\037\177' '?'
    printf '\n'
  done <<EOF
$out
EOF
  exit 1
}

case "${1:-}" in
  record) shift; cmd_record "$@" ;;
  check) shift; cmd_check "$@" ;;
  *) usage ;;
esac
