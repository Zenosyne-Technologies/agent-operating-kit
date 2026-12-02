#!/usr/bin/env bash
# marvin-agentic-lint.sh — deterministic, read-only lint for agent surfaces (AOS-354, v0.48.0; OWASP AST).
# Usage: marvin-agentic-lint.sh [--diff <base>] [--allow <file>] <path>...
#   <path>          a file or a directory (walked, .git skipped); binary and empty files are skipped
#   --diff <base>   lint only the files changed since <base> (plus untracked ones), under the paths if given
#   --allow <file>  suppress the findings listed there, one `<file>:<line> <rule-id>` per line, # comments
# Output: one `<file>:<line> <rule-id>` line per finding, sorted. Matched text is never printed.
# Exit: 0 clean, 1 findings, 2 usage error. Rules and their file scopes:
#   every text file      hidden-unicode, bidi, tag-chars, control-char (anywhere); base64-run (>= 60 chars of
#                        [A-Za-z0-9+/=] outside ``` / ~~~ fences); secret:<id> (scripts/lib/secret-patterns.txt)
#   SKILL.md, agents/*.md, commands/*.md, CLAUDE*.md, AGENTS.md
#                        runtime-fetch (a URL plus a fetch/follow/read/load/download/open/curl/wget verb on the
#                        same line, outside fences); pipe-shell (curl|wget piped to a shell); auto-prereq (a
#                        package install with no confirm/ask/approval/consent/yes-no wording on it or on the 5
#                        non-blank lines before it — the list item or step that gates it)
#   agents/*.md, .claude/agents/*.md   agent-no-tools (an agent definition — frontmatter with name: — that
#                        declares neither tools: nor disallowedTools:), reported on line 1
#   .mcp.json, plugin.json, marketplace.json   unpinned-source (a git/GitHub source with no #<tag>, @<sha>
#                        or ref/sha key in its object)
#   .claude/settings*.json   bypass-permissions, wildcard-allow (*, Bash, Tool(*) in permissions.allow),
#                        base-url-override (ANTHROPIC_BASE_URL)
# Hidden content is found with LC_ALL=C grep -P byte patterns when grep has -P, else (or with
# MARVIN_LINT_NO_PCRE=1) by a POSIX awk byte scan; both give the same lines. bash 3.2 + BSD/GNU tools.
set -u
LC_ALL=C; export LC_ALL
HERE=$(cd "$(dirname "$0")" && pwd)
PATS="$HERE/lib/secret-patterns.txt"
TAB=$(printf '\t')
usage() { echo 'usage: marvin-agentic-lint.sh [--diff <base>] [--allow <file>] <path>...' >&2; exit 2; }
TMP=$(mktemp -d "${TMPDIR:-/tmp}/marvin-alint.XXXXXX") || exit 2
trap 'rm -rf "$TMP"' EXIT
: > "$TMP/paths"; : > "$TMP/found"

base=""; dodiff=0; allow=""
while [ $# -gt 0 ]; do
  case "$1" in
    --diff) { [ $# -ge 2 ] && [ -n "$2" ]; } || usage; base=$2; dodiff=1; shift 2 ;;
    --allow) { [ $# -ge 2 ] && [ -f "$2" ] && [ -r "$2" ]; } || usage; allow=$2; shift 2 ;;
    --) shift; for p in "$@"; do printf '%s\n' "$p" >> "$TMP/paths"; done; break ;;
    -*) usage ;;
    *) printf '%s\n' "$1" >> "$TMP/paths"; shift ;;
  esac
done
{ [ -s "$TMP/paths" ] || [ "$dodiff" = 1 ]; } || usage
[ -r "$PATS" ] || { echo 'marvin-agentic-lint: the secret pattern list is missing' >&2; exit 2; }
while IFS= read -r p; do [ -e "$p" ] || usage; done < "$TMP/paths"
norm() { sed -e 's|^\(\./\)*||' -e 's|//*|/|g' -e 's|\(.\)/$|\1|'; }

# ── the file set
if [ "$dodiff" = 1 ]; then
  git rev-parse --verify -q "$base^{commit}" >/dev/null 2>&1 || { echo 'marvin-agentic-lint: --diff base is not a commit' >&2; exit 2; }
  git diff --name-only --relative --diff-filter=ACMR "$base" -- > "$TMP/changed" 2>/dev/null || exit 2
  git ls-files --others --exclude-standard >> "$TMP/changed" 2>/dev/null || exit 2
  norm < "$TMP/paths" > "$TMP/under"
  if [ -s "$TMP/under" ]; then
    norm < "$TMP/changed" | awk 'NR == FNR { P[++n] = $0; next }
      { for (i = 1; i <= n; i++) if (P[i] == "." || $0 == P[i] || index($0, P[i] "/") == 1) { print; next } }' "$TMP/under" - > "$TMP/cand"
  else
    norm < "$TMP/changed" > "$TMP/cand"
  fi
else
  while IFS= read -r p; do
    if [ -d "$p" ]; then find "$p" -name .git -prune -o -type f -print; else printf '%s\n' "$p"; fi
  done < "$TMP/paths" | norm > "$TMP/cand"
fi
sort -u "$TMP/cand" | while IFS= read -r f; do [ -f "$f" ] && printf '%s\n' "$f"; done > "$TMP/files"
[ -s "$TMP/files" ] || exit 0
tr '\n' '\0' < "$TMP/files" | xargs -0 grep -Il '' -- 2>/dev/null | sort -u > "$TMP/text"
[ -s "$TMP/text" ] || exit 0
each() { tr '\n' '\0' < "$TMP/text" | xargs -0 "$@"; }   # each <cmd…> — run over every text file

# ── secret:<id> — one grep -E per shared pattern; only file:line leaves the pipe
while IFS= read -r line; do
  case "$line" in ''|'#'*) continue ;; esac
  id=${line%%"$TAB"*}; re=${line#*"$TAB"}
  [ "$id" = "$line" ] && continue
  each grep -nHE -e "$re" -- 2>/dev/null | cut -d: -f1,2 | awk -v r="secret:$id" '{ print $0 " " r }' >> "$TMP/found"
done < "$PATS"

# ── hidden content: grep -P byte patterns when present, else the awk scan below (hid=1)
hid=1
if [ -z "${MARVIN_LINT_NO_PCRE:-}" ] && printf 'a\n' | grep -qP 'a' 2>/dev/null; then
  hid=0
  pgrep_rule() { each grep -nHP -e "$2" -- 2>/dev/null | cut -d: -f1,2 | awk -v r="$1" '{ print $0 " " r }' >> "$TMP/found"; }
  pgrep_rule hidden-unicode '\xE2\x80[\x8B-\x8D]|\xE2\x81[\xA0-\xA4]|\xEF\xBB\xBF|\xC2\xAD'
  pgrep_rule bidi '\xE2\x80[\x8E\x8F\xAA-\xAE]|\xE2\x81[\xA6-\xA9]|\xD8\x9C'
  pgrep_rule tag-chars '\xF3\xA0[\x80\x81]'
  pgrep_rule control-char '[\x01-\x08\x0B\x0C\x0E-\x1F\x7F]|\xC2[\x80-\x9F]'
fi

# ── everything else: one awk pass (file operands get ./ so a name with = is never an assignment)
cat > "$TMP/lint.awk" <<'AWK'
function bytes(s,   p, n, i, o) { n = split(s, p, "."); o = ""; for (i = 1; i <= n; i++) o = o sprintf("%c", p[i] + 0); return o }
function anyof(s, A, n,   i) { for (i = 1; i <= n; i++) if (index(s, A[i])) return 1; return 0 }
function out(r) { print f ":" FNR " " r }
function mark(d) { if (isgit && !G[d]) G[d] = FNR; if (ispin) PN[d] = 1 }
function closeobj() { if (G[dep] && !PN[dep]) print f ":" G[dep] " unpinned-source"; dep-- }
function endfile() {
  if (agentf && isag && !hast) print f ":1 agent-no-tools"
  while (dep > 0) closeobj()
}
BEGIN {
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
  hex7 = "[0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f][0-9a-f]"
  CONF = "confirm|consent|approv|permission|yes/no|ask (the user|first|before)|with the user|user's (ok|go-ahead)"
  VERB = "(^|[^a-z])(fetch|follow|read|load|download|open|curl|wget)(s|es|ed|ing)?([^a-z]|$)"
}
FNR == 1 {
  if (f != "") endfile()
  f = FILENAME; sub(/^\.\//, "", f)
  bn = f; sub(/.*\//, "", bn)
  par = ""; if (f ~ /\//) { par = f; sub(/\/[^\/]*$/, "", par); sub(/.*\//, "", par) }
  prose = (bn == "SKILL.md" || bn == "AGENTS.md" || bn ~ /^CLAUDE.*\.md$/ || ((par == "agents" || par == "commands") && bn ~ /\.md$/))
  agentf = (par == "agents" && bn ~ /\.md$/)
  pinf = (bn == ".mcp.json" || bn == "plugin.json" || bn == "marketplace.json")
  setf = (par == ".claude" && bn ~ /^settings.*\.json$/)
  fence = 0; fmst = 0; isag = 0; hast = 0; dep = 0; inallow = 0; w1 = w2 = w3 = w4 = w5 = ""
}
{
  line = $0; sub(/\r$/, "", line); l = tolower(line)
  if (hid) {
    if (anyof($0, HU, nh)) out("hidden-unicode")
    if (anyof($0, BD, nb)) out("bidi")
    if (anyof($0, TG, 2)) out("tag-chars")
    if (anyof($0, CC, nc)) out("control-char")
  }
  if (line ~ /^[ \t]*(```|~~~)/) fence = !fence
  else if (!fence) {
    if (line ~ b64) out("base64-run")
    if (prose && l ~ /https?:\/\//) {
      t = l; gsub(/https?:\/\/[^ \t)>"'<]*/, " ", t)
      if (t ~ VERB) out("runtime-fetch")
    }
  }
  if (prose) {
    if (l ~ /(^|[^a-z])(curl|wget)[^|]*\|[ \t]*(sudo[ \t]+(-[a-z]+[ \t]+)*)?(ba|z|k|da)?sh([^a-z]|$)/) out("pipe-shell")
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
  if (pinf) {
    isgit = 0; ispin = 0
    if (line !~ /"(homepage|repository|bugs|documentation)"[ \t]*:/) {
      if (line ~ /"repo"[ \t]*:/) isgit = 1
      if (line ~ /"[^"]*(git\+|git@|github:|gitlab:|github\.com\/|gitlab\.com\/|\.git(#|@|"))/) isgit = 1
    }
    if (line ~ /"(ref|sha|commit|tag)"[ \t]*:/) ispin = 1
    if (line ~ /"repo"[ \t]*:[ \t]*"[^"]*#[^"]+"/) ispin = 1
    if (line ~ ("(git\\+|git@|github:|gitlab:|github\\.com/|gitlab\\.com/)[^\"]*(#[^\"]+|@v?[0-9][^\"]*|@" hex7 "[^\"]*)\"")) ispin = 1
    applied = 0; instr = 0; n = length(line)
    for (i = 1; i <= n; i++) {
      c = substr(line, i, 1)
      if (instr) { if (c == "\\") i++; else if (c == "\"") instr = 0; continue }
      if (c == "\"") instr = 1
      else if (c == "{") { dep++; G[dep] = 0; PN[dep] = 0; OL[dep] = FNR }
      else if (c == "}" && dep > 0) { if (!applied && OL[dep] == FNR) { mark(dep); applied = 1 } closeobj() }
    }
    if (!applied && dep > 0) mark(dep)
  }
}
END { if (f != "") endfile() }
AWK
awk '{ if (substr($0, 1, 1) == "/") print; else print "./" $0 }' "$TMP/text" | tr '\n' '\0' \
  | xargs -0 awk -v hid="$hid" -f "$TMP/lint.awk" >> "$TMP/found" 2>/dev/null \
  || { echo 'marvin-agentic-lint: the scan failed' >&2; exit 2; }

# ── report: sorted, de-duplicated, minus the allow list
sort -u "$TMP/found" | sort -t: -k1,1 -k2,2n > "$TMP/sorted"
if [ -n "$allow" ]; then
  case "$allow" in /*) ;; *) allow="./$allow" ;; esac
  awk 'NR == FNR { sub(/\r$/, ""); sub(/^[ \t]+/, ""); sub(/[ \t]+$/, ""); if ($0 == "" || $0 ~ /^#/) next
         sub(/^(\.\/)+/, ""); A[$0] = 1; next }
       !($0 in A)' "$allow" "$TMP/sorted" > "$TMP/report"
else
  cp "$TMP/sorted" "$TMP/report"
fi
cat "$TMP/report"
[ -s "$TMP/report" ] && exit 1
exit 0
