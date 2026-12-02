#!/usr/bin/env bash
# marvin-agentic-lint.sh — deterministic, read-only lint for agent surfaces (AOS-354, v0.48.0; OWASP AST).
# Usage: marvin-agentic-lint.sh [--diff <base>] [--allow <file> [--strict-allow]] <path>...
#   <path>          a file or a directory (walked, .git skipped)
#   --diff <base>   lint only the files changed since <base> (plus untracked ones), under the paths if given
#   --allow <file>  suppress the findings listed there, one `<file>:<line> <rule-id>` per line, # comments
#   --strict-allow  also report every allow entry that suppressed nothing as `<allow file>:<n> stale-allow`
# Output: one `<file>:<line> <rule-id>` line per finding, sorted; control characters in a file name (a
# newline too) print as ?. Matched text is never printed. Exit: 0 clean, 1 findings, 2 usage error.
# Text scope: a file named *.md .markdown .json .txt .sh .bash .ts .tsx .js .mjs .cjs .py .yml .yaml .toml
# is always scanned, a NUL in it included (the NUL is a control-char finding, the rest is scanned as usual);
# any other file is scanned unless it is binary (holds a NUL). Rules and their file scopes:
#   every text file      hidden-unicode, bidi, tag-chars, control-char (anywhere); base64-run (>= 60 chars of
#                        [A-Za-z0-9+/=] outside fences); secret:<id> (scripts/lib/secret-patterns.txt)
#   SKILL.md, agents/*.md, commands/*.md, CLAUDE*.md, AGENTS.md
#                        runtime-fetch (a URL plus a fetch/follow/read/load/download/open/curl/wget/visit/
#                        navigate verb or an upper-case GET on the same line, outside fences); pipe-shell
#                        (curl|wget piped to a shell, python, node or perl, or run through sh <(…) / sh -c "$(…)");
#                        auto-prereq (a package install with no confirm/ask/approval/consent/yes-no wording on
#                        it or on the 5 non-blank lines before it — the list item or step that gates it)
#   agents/*.md, .claude/agents/*.md   agent-no-tools (an agent definition — frontmatter with name: — that
#                        declares neither tools: nor disallowedTools:), reported on line 1
#   .mcp.json, plugin.json, marketplace.json   unpinned-source (each git/GitHub source string on its own: pinned
#                        only by a version (#v1.2.3[-/+suffix], @1.2.3, @v1.2.0) or a 7-40 hex sha after # or @, or by a
#                        ref/tag (version or sha) or sha/commit (sha) key in its object; a branch is unpinned)
#   .claude/settings*.json   bypass-permissions, wildcard-allow (*, Bash, Tool(*) in permissions.allow),
#                        base-url-override (ANTHROPIC_BASE_URL)
# Fences follow CommonMark: an opener is <= 3 spaces + >= 3 backticks or tildes; only the same character, at
# least as long, alone on its line, closes it; a fence still open at end of file hides nothing.
# Hidden content is found with LC_ALL=C grep -P byte patterns when grep has -P, else (or with
# MARVIN_LINT_NO_PCRE=1) by a POSIX awk byte scan; both give the same lines. bash 3.2 + BSD/GNU tools.
# Every file is scanned under a numbered alias in a private temp dir, so no file name reaches a tool.
set -u
LC_ALL=C; export LC_ALL
HERE=$(cd "$(dirname "$0")" && pwd)
PATS="$HERE/lib/secret-patterns.txt"
TAB=$(printf '\t')
usage() { echo 'usage: marvin-agentic-lint.sh [--diff <base>] [--allow <file> [--strict-allow]] <path>...' >&2; exit 2; }
TMP=$(mktemp -d "${TMPDIR:-/tmp}/marvin-alint.XXXXXX") || exit 2
trap 'rm -rf "$TMP"' EXIT
: > "$TMP/paths"; : > "$TMP/found"; : > "$TMP/cand"; : > "$TMP/map"; : > "$TMP/scope"; : > "$TMP/other"
mkdir "$TMP/f" || exit 2

base=""; dodiff=0; allow=""; strict=0
while [ $# -gt 0 ]; do
  case "$1" in
    --diff) { [ $# -ge 2 ] && [ -n "$2" ]; } || usage; base=$2; dodiff=1; shift 2 ;;
    --allow) { [ $# -ge 2 ] && [ -f "$2" ] && [ -r "$2" ]; } || usage; allow=$2; shift 2 ;;
    --strict-allow) strict=1; shift ;;
    --) shift; for p in "$@"; do printf '%s\0' "$p" >> "$TMP/paths"; done; break ;;
    -*) usage ;;
    *) printf '%s\0' "$1" >> "$TMP/paths"; shift ;;
  esac
done
{ [ "$strict" = 0 ] || [ -n "$allow" ]; } || usage
{ [ -s "$TMP/paths" ] || [ "$dodiff" = 1 ]; } || usage
[ -r "$PATS" ] || { echo 'marvin-agentic-lint: the secret pattern list is missing' >&2; exit 2; }
while IFS= read -r -d '' p; do [ -e "$p" ] || usage; done < "$TMP/paths"
case "$allow" in ''|/*) ALLOWF=$allow ;; *) ALLOWF="$PWD/$allow" ;; esac
norm() {  # norm <path> — sets N: leading ./ dropped, // collapsed, a trailing / dropped
  N=$1
  while :; do case "$N" in ./?*) N=${N#./} ;; *) break ;; esac; done
  while :; do case "$N" in *//*) N="${N%%//*}/${N#*//}" ;; *) break ;; esac; done
  case "$N" in ?*/) N=${N%/} ;; esac
}
add() { norm "$1"; printf '%s\0' "$N" >> "$TMP/cand"; }   # NUL-separated: any byte but NUL survives a name

# ── the file set
if [ "$dodiff" = 1 ]; then
  git rev-parse --verify -q "$base^{commit}" >/dev/null 2>&1 || { echo 'marvin-agentic-lint: --diff base is not a commit' >&2; exit 2; }
  git diff -z --name-only --relative --diff-filter=ACMR "$base" -- > "$TMP/changed" 2>/dev/null || exit 2
  git ls-files -z --others --exclude-standard >> "$TMP/changed" 2>/dev/null || exit 2
  nu=0
  while IFS= read -r -d '' p; do norm "$p"; U[nu]=$N; nu=$((nu+1)); done < "$TMP/paths"
  while IFS= read -r -d '' c; do
    norm "$c"; [ "$nu" = 0 ] && { add "$N"; continue; }
    i=0
    while [ "$i" -lt "$nu" ]; do
      u=${U[$i]}; i=$((i+1))
      if [ "$u" = . ] || [ "$N" = "$u" ]; then add "$N"; break; fi
      case "$N" in "$u"/*) add "$N"; break ;; esac
    done
  done < "$TMP/changed"
else
  while IFS= read -r -d '' p; do
    if [ -d "$p" ]; then
      find "$p" -name .git -prune -o -type f -print0 | while IFS= read -r -d '' x; do add "$x"; done
    else add "$p"; fi
  done < "$TMP/paths"
fi

# ── aliases: text-scope files are copied with NUL -> \001 (still a control-char finding, never a binary
#    skip); any other file is linked and kept only if grep -I calls it text
n=0
sort -zu "$TMP/cand" > "$TMP/cand.s"
while IFS= read -r -d '' f; do
  { [ -f "$f" ] && [ -r "$f" ]; } || continue
  n=$((n+1)); printf '%s\t%s\n' "$n" "${f//[[:cntrl:]]/?}" >> "$TMP/map"
  case "${f##*/}" in
    *.[mM][dD]|*.[mM][aA][rR][kK][dD][oO][wW][nN]|*.[jJ][sS][oO][nN]|*.[tT][xX][tT]|*.[sS][hH]|*.[bB][aA][sS][hH]|\
    *.[tT][sS]|*.[tT][sS][xX]|*.[jJ][sS]|*.[mMcC][jJ][sS]|*.[pP][yY]|*.[yY][mM][lL]|*.[yY][aA][mM][lL]|*.[tT][oO][mM][lL])
      tr '\000' '\001' < "$f" > "$TMP/f/$n" 2>/dev/null && printf '%s\n' "$n" >> "$TMP/scope" ;;
    *) case "$f" in /*) a=$f ;; *) a="$PWD/$f" ;; esac
      ln -s "$a" "$TMP/f/$n" && printf '%s\n' "$n" >> "$TMP/other" ;;
  esac
done < "$TMP/cand.s"
cd "$TMP/f" || exit 2
{ cat "$TMP/scope"; [ -s "$TMP/other" ] && xargs grep -Il '' -- < "$TMP/other" 2>/dev/null; } > "$TMP/text"
[ -s "$TMP/text" ] || exit 0
each() { xargs "$@" < "$TMP/text"; }   # each <cmd…> — run over every text file (aliases are bare numbers)

# ── secret:<id> — one grep -E per shared pattern; only alias:line leaves the pipe
while IFS= read -r line; do
  case "$line" in ''|'#'*) continue ;; esac
  id=${line%%"$TAB"*}; re=${line#*"$TAB"}
  [ "$id" = "$line" ] && continue
  each grep -anHE -e "$re" -- 2>/dev/null | cut -d: -f1,2 | awk -v r="secret:$id" '{ print $0 " " r }' >> "$TMP/found"
done < "$PATS"

# ── hidden content: grep -P byte patterns when present, else the awk scan below (hid=1)
hid=1
if [ -z "${MARVIN_LINT_NO_PCRE:-}" ] && printf 'a\n' | grep -qP 'a' 2>/dev/null; then
  hid=0
  pgrep_rule() { each grep -anHP -e "$2" -- 2>/dev/null | cut -d: -f1,2 | awk -v r="$1" '{ print $0 " " r }' >> "$TMP/found"; }
  pgrep_rule hidden-unicode '\xE2\x80[\x8B-\x8D]|\xE2\x81[\xA0-\xA4]|\xEF\xBB\xBF|\xC2\xAD'
  pgrep_rule bidi '\xE2\x80[\x8E\x8F\xAA-\xAE]|\xE2\x81[\xA6-\xA9]|\xD8\x9C'
  pgrep_rule tag-chars '\xF3\xA0[\x80\x81]'
  pgrep_rule control-char '[\x01-\x08\x0B\x0C\x0E-\x1F\x7F]|\xC2[\x80-\x9F]'
fi

# ── everything else: one awk pass over the aliases; the real name (for scoping) comes from the map
cat > "$TMP/lint.awk" <<'AWK'
function bytes(s,   p, n, i, o) { n = split(s, p, "."); o = ""; for (i = 1; i <= n; i++) o = o sprintf("%c", p[i] + 0); return o }
function anyof(s, A, n,   i) { for (i = 1; i <= n; i++) if (index(s, A[i])) return 1; return 0 }
function out(r) { print f ":" FNR " " r }
function verpin(v) { return v ~ /^v?[0-9]+(\.[0-9]+)*([-+][0-9A-Za-z.+-]+)?$/ }
function shapin(v) { return v ~ /^[0-9a-fA-F]+$/ && length(v) >= 7 && length(v) <= 40 }
function inlinepin(s,   h) {
  if (index(s, "#")) { h = s; sub(/.*#/, "", h); if (verpin(h) || shapin(h)) return 1 }
  if (index(s, "@")) { h = s; sub(/.*@/, "", h); if (verpin(h) || shapin(h)) return 1 }
  return 0
}
function closeobj() { if (UL[dep] && !PN[dep]) print f ":" UL[dep] " unpinned-source"; dep-- }
function endfile(   i) {
  if (fopen) for (i = 1; i <= np; i++) print f ":" PL[i]   # a fence open at EOF hid nothing
  if (agentf && isag && !hast) print f ":1 agent-no-tools"
  while (dep > 0) closeobj()
}
BEGIN {
  while ((getline ml < ENVIRON["ALINT_MAP"]) > 0) { t = index(ml, "\t"); NM[substr(ml, 1, t - 1)] = substr(ml, t + 1) }
  nh = split("226.128.139 226.128.140 226.128.141 226.129.160 226.129.161 226.129.162 226.129.163 226.129.164 239.187.191 194.173", a, " ")
  for (i = 1; i <= nh; i++) HU[i] = bytes(a[i])
  nb = split("226.128.142 226.128.143 226.128.170 226.128.171 226.128.172 226.128.173 226.128.174 226.129.166 226.129.167 226.129.168 226.129.169 216.156", a, " ")
  for (i = 1; i <= nb; i++) BD[i] = bytes(a[i])
  TG[1] = bytes("243.160.128"); TG[2] = bytes("243.160.129")
  nc = 0
  for (i = 1; i <= 31; i++) if (i != 9 && i != 10 && i != 13) CC[++nc] = sprintf("%c", i)
  CC[++nc] = sprintf("%c", 127)
  for (i = 128; i <= 159; i++) CC[++nc] = sprintf("%c%c", 194, i)
  b64 = ""; for (i = 0; i < 60; i++) b64 = b64 "[A-Za-z0-9+/=]"
  CONF = "confirm|consent|approv|permission|yes/no|ask (the user|first|before)|with the user|user's (ok|go-ahead)"
  VERB = "(^|[^a-z])((fetch|follow|read|load|download|open|curl|wget|visit)(s|es|ed|ing)?|navigat(e|es|ed|ing))([^a-z]|$)"
  GITRE = "(git\\+|git@|github:|gitlab:|github\\.com/|gitlab\\.com/)"
  META = "^(homepage|repository|bugs|documentation)$"
}
FNR == 1 {
  if (f != "") endfile()
  f = FILENAME; nm = NM[f]
  bn = nm; sub(/.*\//, "", bn)
  par = ""; if (nm ~ /\//) { par = nm; sub(/\/[^\/]*$/, "", par); sub(/.*\//, "", par) }
  prose = (bn == "SKILL.md" || bn == "AGENTS.md" || bn ~ /^CLAUDE.*\.md$/ || ((par == "agents" || par == "commands") && bn ~ /\.md$/))
  agentf = (par == "agents" && bn ~ /\.md$/)
  pinf = (bn == ".mcp.json" || bn == "plugin.json" || bn == "marketplace.json")
  setf = (par == ".claude" && bn ~ /^settings.*\.json$/)
  fopen = 0; np = 0; fmst = 0; isag = 0; hast = 0; dep = 0; inallow = 0; w1 = w2 = w3 = w4 = w5 = ""
}
{
  line = $0; sub(/\r$/, "", line); l = tolower(line)
  if (hid) {
    if (anyof($0, HU, nh)) out("hidden-unicode")
    if (anyof($0, BD, nb)) out("bidi")
    if (anyof($0, TG, 2)) out("tag-chars")
    if (anyof($0, CC, nc)) out("control-char")
  }
  # fences: fl 0 = live line, 1 = inside an open fence (findings held until it closes), 2 = the closer
  fl = 0
  if (fopen) {
    fl = 1
    if (line ~ /^ ? ? ?(```+|~~~+)[ \t]*$/) {
      cl = line; sub(/^ */, "", cl); sub(/[ \t]*$/, "", cl)
      if (substr(cl, 1, 1) == fch && length(cl) >= flen) { fopen = 0; np = 0; fl = 2 }
    }
  } else if (match(line, /^ ? ? ?(```+|~~~+)/)) {
    fm = substr(line, RSTART, RLENGTH); sub(/^ */, "", fm)
    if (!(substr(fm, 1, 1) == "`" && index(substr(line, RLENGTH + 1), "`"))) { fopen = 1; fch = substr(fm, 1, 1); flen = length(fm); np = 0; fl = 1 }
  }
  if (fl != 2) {
    ex = ""
    if (line ~ b64) ex = ex " base64-run"
    if (prose && l ~ /https?:\/\//) {
      t = l; gsub(/https?:\/\/[^ \t)>"'<]*/, " ", t)
      tu = line; gsub(/[Hh][Tt][Tt][Pp][Ss]?:\/\/[^ \t)>"'<]*/, " ", tu)
      if (t ~ VERB || tu ~ /(^|[^A-Za-z])GET([^A-Za-z]|$)/) ex = ex " runtime-fetch"
    }
    if (ex != "") {
      ne = split(substr(ex, 2), E, " ")
      for (i = 1; i <= ne; i++) { if (fl) PL[++np] = FNR " " E[i]; else out(E[i]) }
    }
  }
  if (prose) {
    if (l ~ /(^|[^a-z])(curl|wget)[^|]*\|[ \t]*(sudo[ \t]+(-[a-z]+[ \t]+)*)?((ba|z|k|da)?sh|python3?|node|perl)([^a-z]|$)/) out("pipe-shell")
    else if (l ~ /(^|[^a-z])(ba|z|k|da)?sh[ \t]+(-[a-z]+[ \t]+)*["']?(<\(|\$\()[ \t]*(curl|wget)([^a-z]|$)/) out("pipe-shell")
    inst = (l ~ /(^|[^a-z0-9_.-])(pip3?|pipx|npm|pnpm|yarn|bun|brew|apt|apt-get|gem|cargo|go|uv)[ \t]+(install|add)([ \t]|$)/ || l ~ /(^|[^a-z0-9_.-])p?npm[ \t]+i([ \t]|$)/ || l ~ /(^|[^a-z])npx[ \t]+(-y|--yes)([ \t]|$)/)
    if (inst && l !~ CONF && w1 !~ CONF && w2 !~ CONF && w3 !~ CONF && w4 !~ CONF && w5 !~ CONF) out("auto-prereq")
    if (line ~ /[^ \t]/) { w5 = w4; w4 = w3; w3 = w2; w2 = w1; w1 = l }
  }
  if (agentf) {
    if (FNR == 1) fmst = (line ~ /^---[ \t]*$/) ? 1 : 2
    else if (fmst == 1) {
      if (line ~ /^---[ \t]*$/) fmst = 2
      else { if (line ~ /^name:/) isag = 1; if (line ~ /^(tools|disallowedTools):/) hast = 1 }
    }
  }
  if (setf) {
    if (line ~ /bypassPermissions/) out("bypass-permissions")
    if (line ~ /ANTHROPIC_BASE_URL/) out("base-url-override")
    seg = ""
    if (inallow) seg = line
    else if (match(line, /"allow"[ \t]*:[ \t]*\[/)) { inallow = 1; seg = substr(line, RSTART + RLENGTH) }
    if (inallow) {
      e = index(seg, "]"); if (e) { seg = substr(seg, 1, e - 1); inallow = 0 }
      wild = 0
      while (match(seg, /"[^"]*"/)) {
        s = substr(seg, RSTART + 1, RLENGTH - 2); seg = substr(seg, RSTART + RLENGTH)
        if (s == "*" || s == "Bash" || s == "mcp__*" || s ~ /^[A-Za-z_]+\(\*(\*|:\*)?\)$/) wild = 1
      }
      if (wild) out("wildcard-allow")
    }
  }
  if (pinf) {   # a JSON token walk: every string is a key (K, per object) or a value judged on its own
    n = length(line); i = 1
    while (i <= n) {
      c = substr(line, i, 1)
      if (c == "\"") {
        j = i + 1
        while (j <= n) { d = substr(line, j, 1); if (d == "\\") { j += 2; continue } if (d == "\"") break; j++ }
        s = substr(line, i + 1, j - i - 1); i = j + 1
        j = i; while (substr(line, j, 1) == " " || substr(line, j, 1) == "\t") j++
        if (substr(line, j, 1) == ":") { K[dep] = s; continue }
        k = K[dep]
        if (dep > 0 && X[dep]) continue
        if (k == "ref" || k == "tag") { if (verpin(s) || shapin(s)) PN[dep] = 1; continue }
        if (k == "sha" || k == "commit") { if (shapin(s)) PN[dep] = 1; continue }
        if (k ~ META) continue
        if ((k == "repo" || s ~ GITRE || s ~ /\.git(#|@|$)/) && !inlinepin(s)) { if (dep > 0) { if (!UL[dep]) UL[dep] = FNR } else out("unpinned-source") }
        continue
      }
      if (c == "{") { dep++; UL[dep] = 0; PN[dep] = 0; K[dep] = ""; X[dep] = (dep > 1 && (X[dep - 1] || K[dep - 1] ~ META)) }
      else if (c == "}" && dep > 0) closeobj()
      i++
    }
  }
}
END { if (f != "") endfile() }
AWK
ALINT_MAP="$TMP/map"; export ALINT_MAP
each awk -v hid="$hid" -f "$TMP/lint.awk" >> "$TMP/found" 2>/dev/null \
  || { echo 'marvin-agentic-lint: the scan failed' >&2; exit 2; }

# ── report: sorted by file then line, de-duplicated, aliases mapped back to names, minus the allow list
sort -u "$TMP/found" | sort -t: -k1,1n -k2,2n \
  | awk 'NR == FNR { t = index($0, "\t"); NM[substr($0, 1, t - 1)] = substr($0, t + 1); next }
         { c = index($0, ":"); print NM[substr($0, 1, c - 1)] substr($0, c) }' "$TMP/map" - > "$TMP/sorted"
if [ -n "$allow" ]; then
  ALLOWF=$ALLOWF ALLOWN=$allow awk -v strict="$strict" '
    BEGIN { while ((getline a < ENVIRON["ALLOWF"]) > 0) { ln++
              sub(/\r$/, "", a); sub(/^[ \t]+/, "", a); sub(/[ \t]+$/, "", a); if (a == "" || a ~ /^#/) continue
              sub(/^(\.\/)+/, "", a); A[a] = 1; E[++ne] = a; EL[ne] = ln } }
    ($0 in A) { HIT[$0] = 1; next }
    { print }
    END { if (strict) for (i = 1; i <= ne; i++) if (!(E[i] in HIT)) print ENVIRON["ALLOWN"] ":" EL[i] " stale-allow" }' \
    < "$TMP/sorted" > "$TMP/report"
else
  cp "$TMP/sorted" "$TMP/report"
fi
cat "$TMP/report"
[ -s "$TMP/report" ] && exit 1
exit 0
