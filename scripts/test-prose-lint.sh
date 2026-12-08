#!/usr/bin/env bash
# test-prose-lint.sh — behavioural tests for scripts/marvin-prose-lint.sh (AOS-439, v0.52.0).
# Pins the PostToolUse plain-language advisory on handbook writes: Write / Edit / MultiEdit of a Markdown page
# under <docs_location>/handbooks/ in a Marvin project with plain_language not off; only the added text is
# measured; Edit lines come from the file (`?` when the text is not found again); CRLF counts as LF; a
# sub-agent's write is advised too; Windows drive-letter paths; findings capped at 10 plus `(+k more)`; valid
# JSON that never echoes the text; silence on a missing or 1 MB+ file, bad JSON, other tools; always exit 0.
# Mutations at the end: each `# GUARD:<name>` line of the hook is replaced in a copy, and its named case must
# then FAIL (a mutation the suite survives is a hole). Every GUARD marker must have a mutation row. The hook's
# handbooks-scope line carries no marker: reverting it alone is an equivalent mutant (see the hook's comment).
set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
HOOK="$SCRIPT_DIR/marvin-prose-lint.sh"; LIB="$SCRIPT_DIR/lib/marvin-hook-lib.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/marvin-pltest.XXXXXX") || { echo "FATAL: mktemp" >&2; exit 2; }
trap 'rm -rf "$WORK"' EXIT
WORK=$(cd "$WORK" && pwd -P)

PASSED=0; FAILED=0; CURRENT=""; OUT=""; RC=0
H="$HOOK"   # the hook under test; the mutation block repoints it at a mutated copy
hd()  { CURRENT="$1"; printf '\n== %s\n' "$1"; }
ok()  { PASSED=$((PASSED+1)); printf '   ok    %s\n' "$1"; }
bad() { FAILED=$((FAILED+1)); printf '   FAIL  [%s] %s\n' "$CURRENT" "$1"; }

# predicates over the last run (rc 0 = holds)
has()    { printf '%s\n' "$OUT" | grep -Fq -- "$1"; }
lacks()  { ! has "$1"; }
empty()  { [ -z "$OUT" ]; }
rc0()    { [ "$RC" = 0 ]; }
json_ok() { printf '%s' "$OUT" | python3 -c 'import json,sys; d=json.load(sys.stdin); h=d["hookSpecificOutput"]; assert h["hookEventName"]=="PostToolUse"; assert h["additionalContext"].startswith("Marvin plain-language check (.marvin/agents/plain-language.md): ")' 2>/dev/null; }
nfind()  { printf '%s' "$OUT" | python3 -c 'import json,sys; c=json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"].split("\n"); print(sum(1 for l in c if " — " in l))' 2>/dev/null; }

pyjson() { python3 -c 'import json,sys; print(json.dumps(sys.argv[1]), end="")' "$1"; }
mk_project() {  # mk_project <dir> [frontmatter line]...
  local d=$1; shift
  rm -rf "$d"; mkdir -p "$d/.marvin"
  { printf -- '---\nkit_version: 0.52.0\n'; for l in "$@"; do printf '%s\n' "$l"; done; printf -- '---\nFacts.\n'; } > "$d/.marvin/PROJECT-INFO.md"
}
put() { mkdir -p "$(dirname "$1")"; printf '%s' "$2" > "$1"; }   # put <file> <content>
# hook inputs: the agent prefix (sub-agent calls carry agent_id before hook_event_name, as the host emits it)
pre() { [ -n "${AGENT:-}" ] && printf '"agent_id":"a1","agent_type":"%s",' "$AGENT"; return 0; }
write_in() { printf '{"session_id":"s","cwd":"%s",%s"hook_event_name":"PostToolUse","tool_name":"%s","tool_input":{"file_path":%s,"content":%s},"tool_response":{}}' \
  "$P" "$(pre)" "${TOOL:-Write}" "$(pyjson "$1")" "$(pyjson "$2")"; }
edit_in() { printf '{"session_id":"s","cwd":"%s",%s"hook_event_name":"PostToolUse","tool_name":"%s","tool_input":{"file_path":%s,"old_string":"x","new_string":%s},"tool_response":{}}' \
  "$P" "$(pre)" "${TOOL:-Edit}" "$(pyjson "$1")" "$(pyjson "$2")"; }
multi_in() { printf '{"session_id":"s","cwd":"%s","hook_event_name":"PostToolUse","tool_name":"MultiEdit","tool_input":{"file_path":%s,"edits":[{"old_string":"a","new_string":%s},{"old_string":"b","new_string":%s}]},"tool_response":{}}' \
  "$P" "$(pyjson "$1")" "$(pyjson "$2")" "$(pyjson "$3")"; }
run() {  # run <project dir> <stdin>
  OUT=$(printf '%s' "$2" | PATH="${WINPATH:-$PATH}" CLAUDE_PROJECT_DIR="$1" bash "$H" 2>&1); RC=$?; }

sent() {  # sent <n> [word] — one sentence of exactly n words, the last ending in a full stop
  local i s=""; for ((i = 1; i < $1; i++)); do s="$s${2:-word}$i "; done; printf '%send.' "$s"; }
L30=$(sent 30); L31=$(sent 31 more); L20=$(sent 20)
CRLF() { printf '%s\n' "$1" | awk '{ printf "%s\r\n", $0 }'; }

# ---------------------------------------------------------------- fixtures
P="$WORK/p"; mk_project "$P"; HB="$P/.docs/handbooks/user"; PG="$HB/guide.md"
PO="$WORK/po"; mk_project "$PO" "plain_language: off"
PD="$WORK/pd"; mk_project "$PD" "docs_location: documentation"
NM="$WORK/nm"; mkdir -p "$NM/.docs/handbooks/user"
W="$P/.claude/worktrees/wt"; mk_project "$W"
W30=$(printf '# Guide\n\nShort intro here.\n\n%s\n' "$L30")
EDF="$WORK/edit-file.md"   # a 39-line page, then the edited text at line 40
{ for i in $(seq 1 39); do printf 'Line %d is short.\n' "$i"; done
  printf 'Unique lead sentence.\n%s\nTail two lead.\n%s\nTail.\n' "$L30" "$L31"; } > "$EDF"

# ---------------------------------------------------------------- cases (rc 0 = the behaviour holds against $H)
c_write_30_flagged() { put "$PG" "$W30"; run "$P" "$(write_in "$PG" "$W30")"
  rc0 && json_ok && has '.docs/handbooks/user/guide.md:5 — 30 words' && [ "$(nfind)" = 1 ]; }
c_write_20_silent() { local t; t=$(printf '# Guide\n\n%s\n' "$L20"); put "$PG" "$t"; run "$P" "$(write_in "$PG" "$t")"; rc0 && empty; }
c_skips_code_table_url_quote() { local t
  t=$(printf '# Guide\n\n```\n%s\n```\n\n| %s |\n\nRun `%s` now.\n\nRead https://example.com/a/b/c/d and go.\n\nHe said "%s" and left.\n' "$L30" "$L30" "$L30" "$L30")
  put "$PG" "$t"; run "$P" "$(write_in "$PG" "$t")"; rc0 && empty; }
c_cjk_skipped() { local t c="" i j s   # seven CJK sentences of 78 characters each, in one paragraph
  for i in 1 2 3 4 5 6 7; do s=""; for j in 1 2 3 4 5 6; do s="${s}これは日本語の長い文章です"; done; c="${c}${s}。"; done
  t=$(printf '# Guide\n\n%s\n' "$c"); put "$PG" "$t"; run "$P" "$(write_in "$PG" "$t")"; rc0 && empty; }
c_para_6_flagged() { local t='# Guide

One a. Two b. Three c. Four d. Five e. Six f.
'; put "$PG" "$t"; run "$P" "$(write_in "$PG" "$t")"
  rc0 && json_ok && has '.docs/handbooks/user/guide.md:3 — 6 sentences in one paragraph'; }
c_non_handbook_md_silent() { local f="$P/.docs/notes.md"; put "$f" "$L30"; run "$P" "$(write_in "$f" "$L30")"; rc0 && empty; }
c_php_silent() { local f="$HB/x.php"; put "$f" "$L30"; run "$P" "$(write_in "$f" "$L30")"; rc0 && empty; }
c_non_marvin_silent() { local f="$NM/.docs/handbooks/user/g.md"; put "$f" "$L30"; run "$NM" "$(write_in "$f" "$L30")"; rc0 && empty; }
c_plain_off_silent() { local f="$PO/.docs/handbooks/user/g.md"; put "$f" "$L30"; run "$PO" "$(write_in "$f" "$L30")"; rc0 && empty; }
c_docs_location_custom() { local f="$PD/documentation/handbooks/user/g.md" g="$PD/.docs/handbooks/user/g.md"
  put "$f" "$L30"; put "$g" "$L30"
  run "$PD" "$(write_in "$g" "$L30")"; rc0 && empty || return 1
  run "$PD" "$(write_in "$f" "$L30")"; rc0 && json_ok && has 'documentation/handbooks/user/g.md:1 — 30 words'; }
c_edit_line_from_file() { cp "$EDF" "$PG"; run "$P" "$(edit_in "$PG" "$(printf 'Unique lead sentence.\n%s' "$L30")")"
  rc0 && json_ok && has '.docs/handbooks/user/guide.md:41 — 30 words' && [ "$(nfind)" = 1 ]; }
c_edit_in_fence_silent() { local code="" i   # an Edit of code lines inside a fence: measured in the file's context
  for i in $(seq 1 12); do code="${code}echo one two three four five
"; done
  printf '# Guide\n\n```bash\n%s```\n\nShort tail.\n' "$code" > "$PG"
  run "$P" "$(edit_in "$PG" "${code%
}")"; rc0 && empty; }
c_edit_hr_led_flagged() { local t   # a new_string led by a `---` rule is no YAML header inside the file
  printf '# Guide\n\nIntro line.\n\n---\n\n%s\n\nTail.\n' "$L30" > "$PG"
  t=$(printf -- '---\n\n%s' "$L30"); run "$P" "$(edit_in "$PG" "$t")"
  rc0 && json_ok && has '.docs/handbooks/user/guide.md:7 — 30 words' && [ "$(nfind)" = 1 ]; }
c_edit_unmatched_line_q() { cp "$EDF" "$PG"; run "$P" "$(edit_in "$PG" "$(printf 'Nowhere lead.\n%s' "$L30")")"
  rc0 && json_ok && has '.docs/handbooks/user/guide.md:? — 30 words'; }
c_multiedit_two_edits() { cp "$EDF" "$PG"
  run "$P" "$(multi_in "$PG" "$(printf 'Unique lead sentence.\n%s' "$L30")" "$(printf 'Tail two lead.\n%s' "$L31")")"
  rc0 && json_ok && has '.docs/handbooks/user/guide.md:41 — 30 words' && has '.docs/handbooks/user/guide.md:43 — 31 words' && [ "$(nfind)" = 2 ]; }
c_docs_location_from_page_project() {   # session root .docs, but the page's project keeps its docs elsewhere
  local f="$PD/.docs/handbooks/user/g.md"; put "$f" "$L30"; run "$P" "$(write_in "$f" "$L30")"; rc0 && empty; }
ME64="$WORK/me64.md"; ME64J="$WORK/me64.json"   # a page of 64 chunks of ~8 KB (+1), and one MultiEdit re-adding them all
{ for i in $(seq 1 64); do printf 'Chunk %d lead.
' "$i"; yes 'Short filler item.' | head -n 400 | sed 's/^/- /'; done
  printf 'Chunk 65 lead.
%s
' "$L30"; } > "$ME64"
python3 - "$ME64" "$ME64J" <<'PY'
import json, sys
t = open(sys.argv[1]).read().split("Chunk ")[1:]
e = [{"old_string": "x", "new_string": "Chunk " + c.rstrip("\n")} for c in t]
open(sys.argv[2], "w").write(json.dumps({"session_id": "s", "hook_event_name": "PostToolUse", "tool_name": "MultiEdit",
  "tool_input": {"file_path": sys.argv[1].replace("me64.md", "p/.docs/handbooks/user/guide.md"), "edits": e}, "tool_response": {}}))
PY
c_multiedit_64x8k_fast() {   # 64 edits of 8 KB are read in one JSON pass (AOS-439 security fix): < 5 s, < 16 parses; the 65th is not read
  local TIMEFORMAT=%R secs; cp "$ME64" "$PG"
  { time run "$P" "$(cat "$ME64J")"; } 2> "$WORK/tm"; secs=$(tail -n 1 "$WORK/tm")
  awk -v s="$secs" 'BEGIN { exit !(s + 0 < 5) }' || { OUT="took $secs s"; return 1; }
  rc0 && empty || return 1
  : > "$WORK/parses"; WINPATH=$AP run "$P" "$(cat "$ME64J")"   # one pass, not one per edit (timing alone misses it on fast awks)
  [ "$(wc -l < "$WORK/parses")" -lt 16 ] || { OUT="$(wc -l < "$WORK/parses") JSON parses"; return 1; }
  rc0 && empty; }
c_documenter_write_flagged() { local f="$W/.docs/handbooks/user/g.md"; put "$f" "$L30"
  AGENT=marvin:documenter run "$P" "$(AGENT=marvin:documenter write_in "$f" "$L30")"
  rc0 && json_ok && has '.docs/handbooks/user/g.md:1 — 30 words'; }
c_windows_path() { put "$PG" "$W30"; WINPATH=$WP run "$P" "$(write_in 'C:\p\.docs\handbooks\user\guide.md' "$W30")"
  rc0 && json_ok && has '.docs/handbooks/user/guide.md:5 — 30 words'; }
c_crlf_content_same_count() { local lf crlf t
  put "$PG" "$W30"; run "$P" "$(write_in "$PG" "$W30")"; lf=$OUT
  t=$(CRLF "$W30"); put "$PG" "$t"; run "$P" "$(write_in "$PG" "$t")"; crlf=$OUT
  rc0 && [ -n "$lf" ] && [ "$lf" = "$crlf" ] || return 1
  cp "$EDF" "$PG"; run "$P" "$(edit_in "$PG" "$(printf 'Unique lead sentence.\n%s' "$L30")")"; lf=$OUT
  CRLF "$(cat "$EDF")" > "$PG"; run "$P" "$(edit_in "$PG" "$(CRLF "$(printf 'Unique lead sentence.\n%s' "$L30")")")"; crlf=$OUT
  rc0 && [ -n "$lf" ] && [ "$lf" = "$crlf" ]; }
c_json_valid_no_echo() { local t; t=$(sent 30 zebraquux); put "$PG" "$t"; run "$P" "$(write_in "$PG" "$t")"
  rc0 && json_ok && lacks zebraquux && has ':1 — 30 words'; }
c_cap_10_plus_more() { local t="" i; for i in $(seq 1 13); do t="$t$L30

"; done; put "$PG" "$t"; run "$P" "$(write_in "$PG" "$t")"
  rc0 && json_ok && [ "$(nfind)" = 10 ] && has '(+3 more)'; }
c_over_1mb_silent() { { yes 'Short filler line here.' | head -c 1100000; printf 'Big lead.\n%s\n' "$L30"; } > "$PG"
  run "$P" "$(edit_in "$PG" "$(printf 'Big lead.\n%s' "$L30")")"; rc0 && empty; }
c_missing_file_silent() { rm -f "$HB/gone.md"; run "$P" "$(write_in "$HB/gone.md" "$L30")"; rc0 && empty; }
c_bad_json_exit_0() { run "$P" '{"tool_name":"Write","tool_input":{"file_path":"x.md","content":'; rc0 && empty; }
c_other_tool_silent() { put "$PG" "$L30"; TOOL=NotebookEdit run "$P" "$(TOOL=NotebookEdit edit_in "$PG" "$L30")"; rc0 && empty; }
c_odd_path_this_page() { local f="$HB/my guide.md"; put "$f" "$L30"; run "$P" "$(write_in "$f" "$L30")"
  rc0 && json_ok && has 'this page:1 — 30 words' && lacks 'my guide'; }

# a stub cygpath stands in for Git Bash's: drive C: maps to $WORK, so C:\p is the project
mkdir -p "$WORK/winbin"
cat > "$WORK/winbin/cygpath" <<'STUB'
#!/usr/bin/env bash
[ "${1:-}" = -u ] && shift; [ "${1:-}" = -- ] && shift
p=${1:-}; r=${p#?:}; r=${r//\\//}; printf '%s%s\n' "$WINROOT" "$r"
STUB
chmod +x "$WORK/winbin/cygpath"
export WINROOT="$WORK"; WP="$WORK/winbin:$PATH"
REALAWK=$(command -v awk); mkdir -p "$WORK/awkbin"   # an awk that counts JSON parses (mode=…) before running the real one
cat > "$WORK/awkbin/awk" <<STUB
#!/usr/bin/env bash
case " \$* " in *" mode="*) printf 'x\n' >> "$WORK/parses" ;; esac
exec "$REALAWK" "\$@"
STUB
chmod +x "$WORK/awkbin/awk"; AP="$WORK/awkbin:$PATH"

CASES="write_30_flagged write_20_silent skips_code_table_url_quote cjk_skipped para_6_flagged non_handbook_md_silent
  php_silent non_marvin_silent plain_off_silent docs_location_custom edit_line_from_file edit_unmatched_line_q
  docs_location_from_page_project multiedit_64x8k_fast
  multiedit_two_edits edit_in_fence_silent edit_hr_led_flagged documenter_write_flagged windows_path crlf_content_same_count json_valid_no_echo
  cap_10_plus_more over_1mb_silent missing_file_silent bad_json_exit_0 other_tool_silent odd_path_this_page"

[ -f "$HOOK" ] || { hd "hook present"; bad "missing: $HOOK"; }
for c in $CASES; do
  hd "${c//_/-}"
  if [ -f "$H" ] && "c_$c"; then ok "${c//_/-}"; else bad "${c//_/-} (rc $RC): $(printf '%s' "$OUT" | head -c 300)"; fi
done

# ---------------------------------------------------------------- mutations
# mutate <name> <marker> <replacement> <case> [lib] — every line of the hook (or, with lib, of the hook lib) that
# carries <marker> is replaced by <replacement> in a copy; the case must hold unmutated and FAIL against it.
mutate() {
  local name=$1 m=$2 r=$3 c=$4 d="$WORK/mut/$1" src="$HOOK" n
  rm -rf "$d"; mkdir -p "$d/lib"; cp "$HOOK" "$d/marvin-prose-lint.sh"; cp "$LIB" "$d/lib/marvin-hook-lib.sh"
  [ -n "${5:-}" ] && src="$LIB"
  local dst="$d/marvin-prose-lint.sh"; [ -n "${5:-}" ] && dst="$d/lib/marvin-hook-lib.sh"
  n=$(grep -cF -- "$m" "$src")
  [ "$n" = 1 ] || { bad "mutation $name: marker found $n times — harness is stale"; return; }
  M="$m" R="$r" awk 'index($0, ENVIRON["M"]) { print ENVIRON["R"]; next } { print }' "$src" > "$dst"
  H="$HOOK"; "c_$c" || { bad "mutation $name: unmutated case $c fails"; return; }
  H="$d/marvin-prose-lint.sh"
  if "c_$c"; then bad "mutation survived: $name ($c still passes)"
  elif printf '%s' "$OUT" | grep -Eq 'syntax error|command not found|unexpected (EOF|token)'; then bad "mutation $name: mutant crashed — harness is stale"
  else ok "mutation caught: $name ($c)"; fi
  H="$HOOK"
}
MUTATIONS="tool md marvin plain docsloc samedocs winpath exists size lookup unmatched range filectx cap rel edits"
if [ -f "$HOOK" ]; then
  hd "M tool filter reverted";            mutate tool    '# GUARD:tool'    ':'                       other_tool_silent
  hd "M .md filter reverted";             mutate md      '# GUARD:md'      ':'                       php_silent
  hd "M Marvin-project check reverted";   mutate marvin  '# GUARD:marvin'  ':'                       non_marvin_silent
  hd "M plain_language off reverted";     mutate plain   '# GUARD:plain'   ':'                       plain_off_silent
  hd "M docs_location ignored";           mutate docsloc '# GUARD:docsloc' 'docs=.docs'              docs_location_custom
  hd "M Windows path not normalised";     mutate winpath '# GUARD:winpath' 'p=$fp'                   windows_path
  hd "M missing-file check reverted";     mutate exists  '# GUARD:exists'  ':'                       missing_file_silent
  hd "M 1 MB cap reverted";               mutate size    '# GUARD:size'    ':'                       over_1mb_silent
  hd "M Edit line lookup dropped";        mutate lookup  '# GUARD:lookup'  'base=1'                  edit_line_from_file
  hd "M unmatched Edit reported as 1";    mutate unmatched '# GUARD:unmatched' '[ -n "$base" ] || base=1' edit_unmatched_line_q
  hd "M Edit range filter dropped";      mutate range   '# GUARD:range'   '        keep = 1'       edit_line_from_file
  hd "M Edit measured without its fences"; mutate filectx '# GUARD:filectx' 'src=$(sed "s/^\`\`\`.*//" -- "$p")' edit_in_fence_silent
  hd "M page project's docs_location not re-read"; mutate samedocs '# GUARD:samedocs' ':' docs_location_from_page_project
  hd "M MultiEdit re-parsed once per edit"; mutate edits '# GUARD:edits' '    i=0; while [ "$i" -lt 64 ] && t=$(printf "%s" "$MH_IN" | mh_get "tool_input.edits.$i.new_string"); do place "$t"; i=$((i + 1)); done' multiedit_64x8k_fast
  hd "M finding cap raised";              mutate cap     '# GUARD:cap'     'CAP=1000'                cap_10_plus_more
  hd "M path charset check reverted";     mutate rel     '# GUARD:rel'     ':'                       odd_path_this_page
  hd "M sub-agent writes skipped";        mutate subagent 'mh_read_stdin || exit 0' 'mh_read_stdin || exit 0; mh_is_subagent_call && exit 0' documenter_write_flagged
  hd "M lib CR strip reverted";           mutate libcr   '  sub(/\r$/, "", l)' '' crlf_content_same_count lib
  hd "M every GUARD marker has a mutation row"
  for g in $(grep -oE '# GUARD:[a-z]+' "$HOOK" | sed 's/# GUARD://' | sort -u); do
    case " $MUTATIONS " in *" $g "*) ok "listed: $g" ;; *) bad "guard '$g' has no mutation row" ;; esac
  done
fi

printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" = 0 ]
