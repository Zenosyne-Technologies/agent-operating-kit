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
# any other file is scanned unless it is binary (holds a NUL). A directory walk lints symlinked files (their
# targets) and expands a symlinked directory under its own name when its target resolves inside the walked
# directory (each physical target once, so a loop ends); a named path or a --diff entry that is a directory
# link is expanded when its target resolves inside the repository (else the working directory). Past 1000
# expansions the walk stops with one `<root>:0 walk-capped` finding (fail closed, a6). --diff takes type
# changes (a file turned link) too, and lints a changed file under the target of a tracked directory link
# that resolves inside the repository under the link's name as well (a6). No line is
# ever exempt: there is no fence or code-block exemption for any rule (a4, C-D6), so a deliberate example in
# a kit file needs a justified allow entry.
# Rules and their file scopes — every scope name and directory component (.claude, agents, commands) matches
# case-insensitively — a non-ASCII name on its NFC Unicode casefold when python3 is usable (a6; without python3
# ASCII case only, so a U+017F/U+212A fold stays a residual) — and a file's scope is judged on the path as given
# AND on its resolved path (a5):
#   every text file      hidden-unicode, bidi, tag-chars, control-char (anywhere); base64-run (>= 60 chars of
#                        [A-Za-z0-9+/=]); secret:<id> (scripts/lib/secret-patterns.txt)
#   SKILL.md, agents/*.md, commands/*.md, CLAUDE*.md, AGENTS.md
#                        runtime-fetch (a URL plus a fetch/follow/read/load/download/open/curl/wget/visit/
#                        navigate verb or an upper-case GET on the same line; a bare URL is clean; also an
#                        `npx <pkg>` with no version or @latest, a7); pipe-shell
#                        (curl|wget piped to a shell, python, node or perl, or run through sh <(…) / sh -c "$(…)";
#                        an `env [-opts] [VAR=v]` before the shell is no disguise, a7);
#                        auto-prereq (a package install with no confirm/ask/approval/consent/yes-no wording on
#                        it or on the 5 non-blank lines before it — the list item or step that gates it)
#   agents/*.md, .claude/agents/*.md   agent-no-tools (an agent definition — frontmatter with name: — that
#                        declares neither tools: nor disallowedTools:), reported on line 1
#   JSON scope: .mcp.json, plugin.json, marketplace.json, .claude/settings*.json — parsed by python3's json
#   (pure-Python scanner, every key/value pair kept, duplicates included, every string fully unescaped, no
#   number ever converted) and judged on the decoded strings, each finding on its string's line; the four
#   hidden-content rules also run on every decoded key and string. A file that does not parse, or any
#   JSON-scope file when python3 is unusable (absent, a stub that would prompt an install, or
#   MARVIN_LINT_NO_PYTHON=1), is one `<file>:1 json-unparsed` finding: the JSON rules fail closed.
#     .mcp.json, plugin.json, marketplace.json   unpinned-source: a git source (git+…, git@…, git://…, *.git,
#                        github:/gitlab:/bitbucket:, a github.com/gitlab.com/bitbucket.org URL, or any `repo`
#                        value) is pinned only when every ref in it (@ref before a #, the # committish unless
#                        it holds k=v params) is a version (v?1.2.3[-/+suffix]) or a 7-40 hex sha, at least one
#                        exists (a repo/url beside ref/tag or sha/commit keys may take its pin from them, all of
#                        them pins), and no main/master/HEAD/develop/latest appears anywhere in it. A url in a
#                        source object (under a source or repository key, or typed by a bare "source" value)
#                        is judged on any host. Other homepage/repository/bugs/documentation values are metadata.
#     .claude/settings*.json   bypass-permissions (any key or value naming it), wildcard-allow (*, Bash, mcp__*,
#                        Tool(*) in any "allow" list), base-url-override (ANTHROPIC_BASE_URL as a key or value)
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
: > "$TMP/paths"; : > "$TMP/cls"; : > "$TMP/found"; : > "$TMP/cand"; : > "$TMP/map"; : > "$TMP/scope"; : > "$TMP/other"; : > "$TMP/json"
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
phys() { P=$(cd -P -- "$1" 2>/dev/null && pwd -P); }   # phys <dir> — sets P to its physical path; fails if none
take() {  # take <path> <root> — a symlinked directory is queued for expansion inside <root>; anything else is a candidate
  if [ -L "$1" ] && [ -d "$1" ]; then printf '%s\0%s\0' "$1" "$2" >> "$TMP/q"; else add "$1"; fi
}
walk() {  # walk <dir> <root> — every file under <dir> (the dir itself followed if a link), .git skipped
  find -H "$1" -name .git -prune -o \( -type f -o -type l \) -print0 | while IFS= read -r -d '' x; do take "$x" "$2"; done
}
: > "$TMP/q"; : > "$TMP/direct"; SEEN=""; NSEEN=0; NL='
'
capped() {  # capped <root> — the expansion cap was reached under <root>: one `<root>:0 walk-capped` finding (fail closed)
  [ -s "$TMP/direct" ] || printf '%s:0 walk-capped\n' "${1//[[:cntrl:]]/?}" > "$TMP/direct"
}
if phys "$(git rev-parse --show-toplevel 2>/dev/null || echo .)"; then REPO=$P; else phys . || exit 2; REPO=$P; fi

# ── the file set (a symlinked directory is expanded under its own name when it stays inside the root: the
#    walked directory, or the repository / working directory for a named path or a --diff entry)
if [ "$dodiff" = 1 ]; then
  git rev-parse --verify -q "$base^{commit}" >/dev/null 2>&1 || { echo 'marvin-agentic-lint: --diff base is not a commit' >&2; exit 2; }
  git diff -z --name-only --relative --diff-filter=ACMRT "$base" -- > "$TMP/changed" 2>/dev/null || exit 2   # T: a file turned link
  git ls-files -z --others --exclude-standard >> "$TMP/changed" 2>/dev/null || exit 2
  # a changed file under the target of a tracked directory link that stays inside the repository is also linted
  # under the link's name (as ls-files mode does, a6); mapped names are mapped again, 6 rounds at most, and past
  # 5000 names the mapping stops with one walk-capped finding
  nl=0
  while IFS= read -r -d '' e; do
    case "$e" in 120000\ *) ;; *) continue ;; esac
    l=${e#*"$TAB"}; { [ -L "$l" ] && [ -d "$l" ] && phys "$l"; } || continue
    case "$P/" in "$REPO"/*) LN[nl]=$l; LT[nl]=$P; nl=$((nl+1)) ;; esac
  done < <(git ls-files -s -z 2>/dev/null)
  cp "$TMP/changed" "$TMP/names"
  if [ "$nl" -gt 0 ] && phys .; then
    CWDP=$P; cp "$TMP/changed" "$TMP/round"; rounds=0; total=0
    while [ -s "$TMP/round" ] && [ "$rounds" -lt 6 ]; do
      rounds=$((rounds+1)); : > "$TMP/next"
      while IFS= read -r -d '' c; do
        norm "$c"; c=$N; dd=${c%/*}; [ "$dd" = "$c" ] && dd=.
        Ap=""; phys "$dd" && Ap="$P/${c##*/}"
        k=0
        while [ "$k" -lt "$nl" ]; do
          ln=${LN[$k]}; lt=${LT[$k]}; k=$((k+1))
          case "$c" in "$ln"/*) continue ;; esac   # never through the link the name already goes through
          for X in "$CWDP/$c" "$Ap"; do
            case "$X" in "$lt"/*) printf '%s\0' "$ln/${X#"$lt"/}" >> "$TMP/next"; total=$((total+1)); break ;; esac
          done
        done
      done < "$TMP/round"
      if [ "$total" -gt 5000 ]; then capped "$REPO"; break; fi
      cat "$TMP/next" >> "$TMP/names"; mv "$TMP/next" "$TMP/round"
    done
  fi
  nu=0
  while IFS= read -r -d '' p; do norm "$p"; U[nu]=$N; nu=$((nu+1)); done < "$TMP/paths"
  while IFS= read -r -d '' c; do
    norm "$c"; [ "$nu" = 0 ] && { take "$N" "$REPO"; continue; }
    i=0
    while [ "$i" -lt "$nu" ]; do
      u=${U[$i]}; i=$((i+1))
      if [ "$u" = . ] || [ "$N" = "$u" ]; then take "$N" "$REPO"; break; fi
      case "$N" in "$u"/*) take "$N" "$REPO"; break ;; esac
    done
  done < "$TMP/names"
else
  while IFS= read -r -d '' p; do
    if [ -L "$p" ]; then take "$p" "$REPO"
    elif [ -d "$p" ]; then phys "$p" && walk "$p" "$P"
    else add "$p"; fi
  done < "$TMP/paths"
fi
while [ -s "$TMP/q" ]; do   # expand queued directory links; each physical target once (loop-safe), capped
  mv "$TMP/q" "$TMP/q.cur"; : > "$TMP/q"
  while IFS= read -r -d '' l && IFS= read -r -d '' r; do
    phys "$l" || continue
    if [ "$r" != / ]; then case "$P/" in "$r"/*) ;; *) continue ;; esac; fi   # never out of the root
    case "$SEEN" in *"$NL$P$NL"*) continue ;; esac
    NSEEN=$((NSEEN+1))
    if [ "$NSEEN" -gt 1000 ]; then capped "$r"; continue; fi   # past the cap: one finding, never silence
    SEEN="$SEEN$NL$P$NL"; walk "$l" "$r"
  done < "$TMP/q.cur"
done

# ── scope: judged on the path as given AND on its resolved path (a match on either applies), names compared
#    case-insensitively — a case-insensitive file system, or a link, hands Claude Code the same file
classify() {  # classify <path> — raises C_PIN C_SET C_PROSE C_AGENT for the scopes <path> names
  local b=${1##*/} d=${1%/*}
  [ "$d" = "$1" ] && d=""; d=${d##*/}
  fold "$d/$b"; b=${F##*/}; d=${F%/*}
  shopt -s nocasematch
  case "$b" in .mcp.json|plugin.json|marketplace.json) C_PIN=1 ;; esac
  case "$b" in settings*.json) [[ "$d" == .claude ]] && C_SET=1 ;; esac
  case "$b" in skill.md|agents.md|claude*.md) C_PROSE=1 ;; esac
  case "$d/$b" in agents/*.md|commands/*.md) C_PROSE=1 ;; esac
  case "$d/$b" in agents/*.md) C_AGENT=1 ;; esac
  shopt -u nocasematch
}
py_ok() {  # py_ok — sets PY when python3 runs without any chance of an install prompt; silent either way
  [ -z "${MARVIN_LINT_NO_PYTHON:-}" ] || return 1
  PY=$(command -v python3 2>/dev/null) || return 1
  case "$PY" in */WindowsApps/*) return 1 ;; esac   # the Microsoft Store stub
  if [ "$PY" = /usr/bin/python3 ] && [ "$(uname -s 2>/dev/null)" = Darwin ]; then
    xcode-select -p >/dev/null 2>&1 || return 1     # the macOS CLT stub would open an install dialog
  fi
  "$PY" -I -c 'import json, json.decoder, json.scanner' >/dev/null 2>&1 < /dev/null
}
if py_ok; then PYF=$PY; else PYF=""; fi
fold() {  # fold <name> — sets F: a non-ASCII name NFC-normalised and Unicode-casefolded (python3), else the name as is
  F=$1
  [ -n "$PYF" ] || return 0   # no usable python3: ASCII folding (nocasematch) only — a recorded residual
  case "$1" in *[![:ascii:]]*) ;; *) return 0 ;; esac
  F=$(printf '%s' "$1" | "$PYF" -I -c 'import sys, unicodedata as u
s = u.normalize("NFC", sys.stdin.buffer.read().decode("utf-8", "surrogateescape"))
sys.stdout.buffer.write(u.normalize("NFC", s.casefold()).encode("utf-8", "surrogateescape"))' 2>/dev/null) || F=$1
}
LASTD=""; LASTP=""
resolve() {  # resolve <file> — sets R to its physical path (file links followed, 40 hops at most)
  local i=0 t dd
  R=$1
  while [ -L "$R" ] && [ "$i" -lt 40 ]; do
    t=$(readlink -- "$R") || return 1
    case "$t" in /*) R=$t ;; *) case "$R" in */*) R="${R%/*}/$t" ;; *) R=$t ;; esac ;; esac
    i=$((i+1))
  done
  dd=${R%/*}; [ "$dd" = "$R" ] && dd=.; [ -n "$dd" ] || dd=/
  if [ "$dd" != "$LASTD" ]; then phys "$dd" || return 1; LASTD=$dd; LASTP=$P; fi
  R="$LASTP/${R##*/}"
}

# ── aliases: text-scope files are copied with NUL -> \001 (still a control-char finding, never a binary
#    skip); any other file is linked and kept only if grep -I calls it text
n=0
sort -zu "$TMP/cand" > "$TMP/cand.s"
while IFS= read -r -d '' f; do
  { [ -f "$f" ] && [ -r "$f" ]; } || continue
  n=$((n+1)); printf '%s\t%s\n' "$n" "${f//[[:cntrl:]]/?}" >> "$TMP/map"
  C_PIN=0; C_SET=0; C_PROSE=0; C_AGENT=0; classify "$f"; resolve "$f" && classify "$R"
  [ "$C_PIN" = 1 ] && printf '%s:pin\n' "$n" >> "$TMP/json"
  [ "$C_SET" = 1 ] && printf '%s:set\n' "$n" >> "$TMP/json"
  printf '%s\t%s%s\n' "$n" "$C_PROSE" "$C_AGENT" >> "$TMP/cls"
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
[ -s "$TMP/text" ] || { cat "$TMP/direct"; [ -s "$TMP/direct" ] && exit 1; exit 0; }   # a walk-capped finding still fails
each() { xargs "$@" < "$TMP/text"; }   # each <cmd…> — run over every text file (aliases are bare numbers)

# ── secret:<id> — one grep -E per shared pattern; only alias:line leaves the pipe
while IFS= read -r line; do
  line=${line%$'\r'}   # a CRLF checkout (Git for Windows autocrlf) must not end every pattern in a CR (AOS-429)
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

# ── everything else: one awk pass over the aliases; each alias's scope flags come from the cls file
cat > "$TMP/lint.awk" <<'AWK'
function bytes(s,   p, n, i, o) { n = split(s, p, "."); o = ""; for (i = 1; i <= n; i++) o = o sprintf("%c", p[i] + 0); return o }
function anyof(s, A, n,   i) { for (i = 1; i <= n; i++) if (index(s, A[i])) return 1; return 0 }
function out(r) { print f ":" FNR " " r }
# npx_pkgbad(tok) — 1 when tok is an npm package spec with no version or with @latest (a fetch of whatever is newest)
function npx_pkgbad(t,   u, k) {
  gsub(/^["'`]+|["'`,;.)]+$/, "", t)
  if (t !~ /^(@[a-z0-9._~-]+\/)?[a-z0-9][a-z0-9._~-]*(@[^ \t]*)?$/) return 0   # not a package spec (a path, a <placeholder>, a $VAR)
  u = t; if (substr(u, 1, 1) == "@") u = substr(u, index(u, "/") + 1)
  k = index(u, "@")
  return (k == 0 || substr(u, k + 1) == "" || substr(u, k + 1) == "latest")
}
# npx_fetch(line) — 1 when an npx command on the (lower-cased) line names a package with no version or @latest;
# flags are skipped, -p/--package=<spec> are package specs too, and once one was named the next word is its command
function npx_fetch(s,   n, a, i, t, want, named) {
  while (match(s, "(^|[^a-z0-9_./-])npx[ \t]+")) {
    s = substr(s, RSTART + RLENGTH)
    n = split(s, a, /[ \t]+/); want = 0; named = 0
    for (i = 1; i <= n; i++) {
      t = a[i]
      if (t == "") continue
      if (want) { want = 0; named = 1; if (npx_pkgbad(t)) return 1; continue }
      if (t == "-p" || t == "--package") { want = 1; continue }
      if (t ~ /^--package=/) { named = 1; if (npx_pkgbad(substr(t, 11))) return 1; continue }
      if (t ~ /^-/) continue
      if (!named && npx_pkgbad(t)) return 1
      break
    }
  }
  return 0
}
function endfile() { if (agentf && isag && !hast) print f ":1 agent-no-tools" }
BEGIN {
  while ((getline ml < ENVIRON["ALINT_CLS"]) > 0) { t = index(ml, "\t"); CL[substr(ml, 1, t - 1)] = substr(ml, t + 1) }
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
}
FNR == 1 {
  if (f != "") endfile()
  f = FILENAME   # scope flags from the shell's classify (given and resolved path, case-insensitive)
  prose = (substr(CL[f], 1, 1) == "1"); agentf = (substr(CL[f], 2, 1) == "1")
  fmst = 0; isag = 0; hast = 0; w1 = w2 = w3 = w4 = w5 = ""
}
{
  line = $0; sub(/\r$/, "", line); l = tolower(line)
  if (hid) {
    if (anyof($0, HU, nh)) out("hidden-unicode")
    if (anyof($0, BD, nb)) out("bidi")
    if (anyof($0, TG, 2)) out("tag-chars")
    if (anyof($0, CC, nc)) out("control-char")
  }
  # every line is live: no fence or code block exempts anything (a4, C-D6)
  if (line ~ b64) out("base64-run")
  rfd = 0
  if (prose && l ~ /https?:\/\//) {
    t = l; gsub(/https?:\/\/[^ \t)>"'<]*/, " ", t)
    tu = line; gsub(/[Hh][Tt][Tt][Pp][Ss]?:\/\/[^ \t)>"'<]*/, " ", tu)
    if (t ~ VERB || tu ~ /(^|[^A-Za-z])GET([^A-Za-z]|$)/) { out("runtime-fetch"); rfd = 1 }
  }
  if (prose && !rfd && l ~ /npx/ && npx_fetch(l)) out("runtime-fetch")   # npx <pkg> with no version or @latest (a7)
  if (prose) {
    le = l   # `env [-opt|VAR=val]…` in front of a command is no disguise: judge the line without it (a7)
    while (match(le, /(^|[^a-z0-9_.-])env[ \t]+((-[a-z-]*|[a-z_][a-z0-9_]*=[^ \t]*)[ \t]+)*/))
      le = substr(le, 1, RSTART - 1) (substr(le, RSTART, 1) == "e" ? "" : substr(le, RSTART, 1)) substr(le, RSTART + RLENGTH)
    if (le ~ /(^|[^a-z])(curl|wget)[^|]*\|[ \t]*(sudo[ \t]+(-[a-z]+[ \t]+)*)?((ba|z|k|da)?sh|python3?|node|perl)([^a-z]|$)/) out("pipe-shell")
    else if (le ~ /(^|[^a-z])(ba|z|k|da)?sh[ \t]+(-[a-z]+[ \t]+)*["']?(<\(|\$\()[ \t]*(curl|wget)([^a-z]|$)/) out("pipe-shell")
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
}
END { if (f != "") endfile() }
AWK
ALINT_CLS="$TMP/cls"; export ALINT_CLS
each awk -v hid="$hid" -f "$TMP/lint.awk" >> "$TMP/found" 2>/dev/null \
  || { echo 'marvin-agentic-lint: the scan failed' >&2; exit 2; }

# ── JSON scope: a real parser (python3 json), judged on decoded strings; anything unparsed fails closed
cat > "$TMP/json.py" <<'PY'
import bisect, re, sys
import json.decoder as D, json.scanner as S
VER = re.compile(r'v?[0-9]+(\.[0-9]+)*([-+][0-9A-Za-z.+-]+)?\Z')
SHA = re.compile(r'[0-9a-fA-F]{7,40}\Z')
GIT = re.compile(r'^(git\+|git@|git://|github:|gitlab:|bitbucket:)|(^|[^A-Za-z0-9.-])(github\.com|gitlab\.com|bitbucket\.org)[/:]'
                 r'|\.git([#@/]|\Z)', re.I)
BRANCH = ('main', 'master', 'head', 'develop', 'latest')
META = ('homepage', 'repository', 'bugs', 'documentation')
WILD = re.compile(r'(\*|Bash|mcp__\*|[A-Za-z_]+\(\*(\*|:\*)?\))\Z')
ORIG = D.scanstring
class P(str):   # a decoded string that knows its line
    pass
class Obj(list):   # an object as its (key, value) pairs, in order, duplicates kept
    pass
class NoMemo(dict):   # JSONObject interns keys through memo.setdefault: keep each key's own line
    def setdefault(self, k, d=None):
        return d
def hook(pairs):
    return Obj(pairs)
def parse(text):
    nl = [m.start() for m in re.finditer('\n', text)]
    def pstr(s, end, strict=True):
        v, e = ORIG(s, end, strict)
        p = P(v); p.ln = bisect.bisect_right(nl, end - 1) + 1
        return p, e
    D.scanstring = pstr   # object keys: JSONObject calls the module's scanstring
    c = type('Ctx', (), {})()
    c.strict = True; c.object_hook = None; c.object_pairs_hook = hook; c.memo = NoMemo()
    c.parse_int = lambda s: 0   # numbers are never judged: no big int is built (quadratic on python <= 3.10)
    c.parse_float = lambda s: 0.0; c.parse_constant = {'NaN': 0, 'Infinity': 0, '-Infinity': 0}.__getitem__
    c.parse_object = D.JSONObject; c.parse_array = D.JSONArray; c.parse_string = pstr
    scan = S.py_make_scanner(c)   # the pure-Python scanner, so every string goes through pstr
    w = D.WHITESPACE.match
    obj, end = scan(text, w(text, 0).end())
    if w(text, end).end() != len(text):
        raise ValueError('trailing data')
    return obj
def pin(v):
    return isinstance(v, str) and (VER.match(v) is not None or SHA.match(v) is not None)
def refs(s):   # the ref components an installer reads: @ref before the #, the # committish unless it is k=v params
    r = re.sub(r'^git\+', '', s, flags=re.I)
    r = re.sub(r'^[A-Za-z][A-Za-z0-9+.-]*://([^/@#]*@)?', '', r)
    r = re.sub(r'^[^/@#:]+@(?=[^/@#]*:)', '', r)
    head, _, frag = r.partition('#')
    out = head.split('@')[1:]
    if frag and '=' not in frag:
        out += frag.split('@')
    elif '#' in r and not frag:
        out.append('')
    return out
def pinned(s, objpin):
    if any(t.lower() in BRANCH for t in re.split(r'[^A-Za-z0-9._-]+', s)):
        return False
    rs = refs(s)
    if any(not pin(x) for x in rs):
        return False
    return bool(rs) or objpin
def sources(v, emit, pos=False):   # pos: a source object (under source/repository, or typed by a bare source)
    if isinstance(v, Obj):
        pos = pos or any(k == 'source' and isinstance(x, P) and '/' not in x for k, x in v)
        rk = [(k, x) for k, x in v if k in ('ref', 'tag', 'sha', 'commit')]
        ok = all((pin(x) if k in ('ref', 'tag') else isinstance(x, str) and SHA.match(x) is not None) for k, x in rk)
        for k, x in v:
            if k in ('ref', 'tag', 'sha', 'commit'):
                continue
            if k in META and not (k == 'repository' and isinstance(x, Obj)):
                continue
            if isinstance(x, P) and (k == 'repo' or (k == 'url' and (pos or GIT.search(x)))):
                if not ok or not pinned(x, bool(rk)):
                    emit(x.ln, 'unpinned-source')
            else:
                sources(x, emit, k in ('source', 'repository'))
    elif isinstance(v, list):
        for x in v:
            sources(x, emit)
    elif isinstance(v, P) and GIT.search(v) and not pinned(v, False):
        emit(v.ln, 'unpinned-source')
def settings(v, emit):
    if isinstance(v, Obj):
        for k, x in v:
            settings(k, emit)
            if k.lower() == 'allow' and isinstance(x, list):
                for e in x:
                    if isinstance(e, P) and WILD.match(re.sub(r'\s+', '', e)):
                        emit(e.ln, 'wildcard-allow')
            settings(x, emit)
    elif isinstance(v, list):
        for x in v:
            settings(x, emit)
    elif isinstance(v, P):
        if 'bypasspermissions' in v.lower():
            emit(v.ln, 'bypass-permissions')
        if 'anthropic_base_url' in v.lower():
            emit(v.ln, 'base-url-override')
HIDDEN = (('hidden-unicode', re.compile('[\u00ad\u200b-\u200d\u2060-\u2064\ufeff]')),
          ('bidi', re.compile('[\u061c\u200e\u200f\u202a-\u202e\u2066-\u2069]')),
          ('tag-chars', re.compile('[\U000e0000-\U000e007f]')),
          ('control-char', re.compile('[\x00-\x08\x0b\x0c\x0e-\x1f\x7f-\x9f]')))
def hidden(v, emit):   # the byte rules again, on every decoded key and string (a \u escape hides nothing)
    if isinstance(v, Obj):
        for k, x in v:
            hidden(k, emit)
            hidden(x, emit)
    elif isinstance(v, list):
        for x in v:
            hidden(x, emit)
    elif isinstance(v, P):
        for rule, rx in HIDDEN:
            if rx.search(v):
                emit(v.ln, rule)
def main():
    sys.setrecursionlimit(4000)
    for arg in sys.argv[1:]:
        alias, _, kind = arg.partition(':')
        found = []
        emit = lambda ln, rule: found.append('%s:%d %s' % (alias, ln, rule))
        try:
            with open(alias, 'rb') as fh:
                doc = parse(fh.read().decode('utf-8'))
            (sources if kind == 'pin' else settings)(doc, emit)
            hidden(doc, emit)
        except Exception:   # unreadable, not UTF-8, not JSON, too deep: one finding, never the content
            found = ['%s:1 json-unparsed' % alias]
        for line in found:
            sys.stdout.write(line + '\n')
main()
PY
if [ -s "$TMP/json" ]; then
  if py_ok && tr "\n" "\0" < "$TMP/json" | xargs -0 "$PY" -I "$TMP/json.py" > "$TMP/jfound" 2>/dev/null; then
    cat "$TMP/jfound" >> "$TMP/found"
  else
    awk -F: '{ print $1 ":1 json-unparsed" }' "$TMP/json" >> "$TMP/found"
  fi
fi

# ── report: sorted by file then line, de-duplicated, aliases mapped back to names, minus the allow list
sort -u "$TMP/found" | sort -t: -k1,1n -k2,2n \
  | awk 'NR == FNR { t = index($0, "\t"); NM[substr($0, 1, t - 1)] = substr($0, t + 1); next }
         { c = index($0, ":"); print NM[substr($0, 1, c - 1)] substr($0, c) }' "$TMP/map" - > "$TMP/sorted"
cat "$TMP/direct" >> "$TMP/sorted"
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
