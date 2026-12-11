#!/usr/bin/env bash
# test-hook-lib.sh — unit tests for scripts/lib/marvin-hook-lib.sh (v0.38.0).
# Pins the JSON walker (escapes, \u and surrogate pairs, paths into objects and arrays, scalars,
# containers, keys hidden inside strings, malformed and deep input, a 1 MiB string in one pass), the
# transcript readers, window/budget resolution and the level ladder. The mutation section reverts one
# line of the lib at a time in a throwaway copy; the named fixture's result must then change.
# Run from anywhere: bash scripts/test-hook-lib.sh — exit 0 = all passed.
set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
LIB="$SCRIPT_DIR/lib/marvin-hook-lib.sh"; LIBUSE="$LIB"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/marvin-libtest.XXXXXX") || { echo "FATAL: mktemp" >&2; exit 2; }
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_CONFIG_DIR="$WORK/cfg"
export CLAUDE_CODE_AUTO_COMPACT_WINDOW="" CLAUDE_CODE_DISABLE_1M_CONTEXT="" CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=""

PASSED=0; FAILED=0; CURRENT=""; OUT=""; RC=0
hd()  { CURRENT="$1"; printf '\n== %s\n' "$1"; }
ok()  { PASSED=$((PASSED+1)); printf '   ok    %s\n' "$1"; }
bad() { FAILED=$((FAILED+1)); printf '   FAIL  [%s] %s\n' "$CURRENT" "$1"; }
eq()  { if [ "$OUT" = "$1" ]; then ok "= $(printf '%s' "$1" | head -c 60)"; else bad "got '$(printf '%s' "$OUT" | head -c 120)', want '$(printf '%s' "$1" | head -c 120)'"; fi; }
rc()  { if [ "$RC" = "$1" ]; then ok "rc $1"; else bad "rc $RC, want $1"; fi; }

J()  { OUT=$(printf '%s' "$1" | ( . "$LIBUSE"; mh_json "$2" "$3" ) 2>&1); RC=$?; }   # J <json> <mode> <path>
F()  { OUT=$( ( . "$LIBUSE"; "$@" ) 2>&1); RC=$?; }                                   # F <lib fn> <args…>

hd "J1 top-level string with the simple escapes"
J '{"a":"x\ny\t\"q\" back\\slash \/"}' get a; rc 0; eq "x
y	\"q\" back\\slash /"

hd "J2 \\u escapes: BMP and a surrogate pair decode to UTF-8; raw UTF-8 passes through"
J '{"a":"\u00e9 \u2705 \ud83d\ude80"}' get a; rc 0; eq "é ✅ 🚀"
J '{"a":"é ✅ 🚀"}' get a; rc 0; eq "é ✅ 🚀"

hd "J3 paths into nested objects and arrays"
J '{"tool_input":{"description":"d","prompt":"brief text"}}' get tool_input.prompt; rc 0; eq "brief text"
J '{"background_tasks":[{"status":"done"},{"status":"running"}]}' get background_tasks.1.status; rc 0; eq "running"
J '{"background_tasks":[]}' get background_tasks.0.status; rc 1

hd "J4 scalars print their literal; containers and absent paths are rc 1"
J '{"stop_hook_active":true,"n":12,"z":null}' get stop_hook_active; rc 0; eq "true"
J '{"stop_hook_active":true,"n":12,"z":null}' get n; rc 0; eq "12"
J '{"o":{"k":"v"}}' get o; rc 1
J '{"o":{"k":"v"}}' get nope; rc 1

hd "J5 a key-looking text inside a string value is never a key"
J '{"last_assistant_message":"see \"agent_type\":\"marvin:fake\" here","k":"v"}' get agent_type; rc 1
J '{"t":"a\"b","k":"v"}' get k; rc 0; eq "v"

hd "J6 malformed or truncated JSON is rc 1"
J '{"a":"unterminated' get a; rc 1
J '{"a" "missing colon"}' get a; rc 1
J 'not json' get a; rc 1

hd "J7 nesting deeper than 64 is refused"
deep="$(printf '%.0s[' $(seq 70))1$(printf '%.0s]' $(seq 70))"
dpath=$(printf '0.%.0s' $(seq 70)); dpath=${dpath%.}
J "$deep" get "$dpath"; rc 1

hd "J8 members lists the scalar members of an object"
J '{"enabledPlugins":{"a@m":true,"b@m":false,"c@m":{"x":1}},"other":1}' members enabledPlugins; rc 0
eq "$(printf 'a@m\ttrue\nb@m\tfalse')"

hd "J8b mh_each: one key from each element object, NUL-terminated, until one lacks it, at most 64 (AOS-439)"
EA=(); each() { EA=(); while IFS= read -r -d '' x; do EA+=("$x"); done < <(printf '%s' "$1" | ( . "$LIBUSE"; mh_each "$2" "$3" )); OUT="${#EA[@]}:${EA[*]:-}"; }
CURRENT="each-basic"; each '{"t":{"e":[{"o":"a","n":"x\ny"},{"n":"z\u00e9","o":"q"},{"o":"b"},{"n":"never"}]}}' t.e n; eq "2:x${NL:-$'\n'}y zé"
CURRENT="each-empty"; each '{"t":{"e":[]}}' t.e n; eq "0:"
each '{"t":{}}' t.e n; eq "0:"
each '{"t":{"e":{"n":"x"}}}' t.e n; eq "0:"
CURRENT="each-cap-64"; EJ=$(awk 'BEGIN { printf "{\"e\":["; for (i = 0; i < 70; i++) printf "%s{\"n\":\"%d\"}", (i ? "," : ""), i; print "]}" }')
each "$EJ" e n; eq "64:$(echo $(seq 0 63))"
CURRENT="each-first-key-wins"; each '{"e":[{"n":"a","n":"b"},{"n":{"x":1}},{"n":"c"}]}' e n; eq "1:a"

hd "J9 a 1 MiB string decodes in one pass, in under 10 s"
big=$(awk 'BEGIN { printf "{\"m\": \""; for (i = 0; i < 350000; i++) printf "ab\\n"; print "\"}" }')   # no python dependency
SECONDS=0; J "$big" get m; t=$SECONDS; rc 0
if [ "${#OUT}" -ge 1049990 ]; then ok "length ${#OUT}"; else bad "decoded length ${#OUT}"; fi
if [ "$t" -lt 10 ]; then ok "took ${t}s"; else bad "took ${t}s"; fi

hd "L1 mh_last_text: the last main-thread assistant text block, decoded"
T="$WORK/t.jsonl"
{ printf '{"type":"assistant","message":{"id":"msg_1","content":[{"type":"text","text":"first"}]}}\n'
  printf '{"type":"user","message":{"content":"plain \\"type\\":\\"text\\" talk"}}\n'
  printf '{"type":"assistant","message":{"id":"msg_2","content":[{"type":"thinking","thinking":"x"}]}}\n'
  printf '{"type":"assistant","message":{"id":"msg_2","content":[{"type":"text","text":"last \\u2705\\nline2"}]}}\n'
  printf '{"type":"assistant","message":{"id":"msg_2","content":[{"type":"tool_use","id":"t","name":"X","input":{"type":"text"}}]}}\n'
  printf '{"type":"assistant","isSidechain":true,"message":{"id":"msg_3","content":[{"type":"text","text":"side"}]}}\n'
} > "$T"
F mh_last_text "$T"; rc 0; eq "last ✅
line2"
F mh_last_text "$WORK/none.jsonl"; rc 1
ln -s "$T" "$WORK/link.jsonl"; F mh_last_text "$WORK/link.jsonl"; rc 1

hd "L2 mh_first_user_text: string form and text-block form"
printf '{"type":"user","message":{"role":"user","content":"brief with WORKTREE: line"}}\n{"type":"user","message":{"content":"second"}}\n' > "$WORK/a1.jsonl"
F mh_first_user_text "$WORK/a1.jsonl"; rc 0; eq "brief with WORKTREE: line"
printf '{"type":"user","message":{"content":[{"type":"text","text":"array brief INFORMATION:"}]}}\n' > "$WORK/a2.jsonl"
F mh_first_user_text "$WORK/a2.jsonl"; rc 0; eq "array brief INFORMATION:"

hd "L3 mh_budget_init: frontmatter > AUTO_COMPACT_WINDOW > DISABLE_1M > profile default; invalid ignored"
probe() { ( . "$LIBUSE"; mh_budget_init "$1"; echo "$MH_SOFT $MH_HARD $MH_WIN $MH_SCALE" ); }
OUT=$(probe ""); eq "400 700 1000 100"
OUT=$(CLAUDE_CODE_DISABLE_1M_CONTEXT=1 probe ""); eq "400 700 200 100"
OUT=$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=300000 CLAUDE_CODE_DISABLE_1M_CONTEXT=1 probe ""); eq "400 700 300 100"
OUT=$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=500000 probe "context_window_ktokens: 300"); eq "400 700 300 100"
OUT=$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=99999 probe ""); eq "400 700 1000 100"
OUT=$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=abc probe "context_window_ktokens: 0"); eq "400 700 1000 100"
OUT=$(CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=50 probe "session_soft_ktokens: 100
session_hard_ktokens: 200"); eq "100 200 1000 50"
OUT=$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=500000 probe "context_window_ktokens: 300   # note"); eq "400 700 300 100"
OUT=$(probe "session_soft_ktokens: 100 # x
session_hard_ktokens: 200"); eq "100 200 1000 100"
OUT=$(probe "context_window_ktokens: 12x"); eq "400 700 1000 100"
OUT=$(CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=500 probe "session_soft_ktokens: 300
session_hard_ktokens: 200"); eq "400 700 1000 100"

hd "L4 mh_pct steps the window up and never passes 100; mh_level takes the stricter scale"
lvl() { ( . "$LIBUSE"; mh_budget_init "$1"; shift; for k in "$@"; do printf '%s:%s:%s ' "$k" "$(mh_pct "$k")" "$(mh_level "$k")"; done ); }
OUT=$(lvl "context_window_ktokens: 100" 50 150 900 1500); eq "50:50:0 150:75:1 900:90:3 1500:100:3 "
OUT=$(lvl "session_soft_ktokens: 900
session_hard_ktokens: 990" 0 690 705 805 905); eq "0:0:0 690:69:0 705:70:1 805:80:2 905:90:3 "
OUT=$(lvl "" 405 705); eq "405:40:1 705:70:2 "
OUT=$(CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=50 lvl "session_soft_ktokens: 900
session_hard_ktokens: 990" 340 355 405 455); eq "340:34:0 355:35:1 405:40:2 455:45:3 "

hd "L5 mh_q encodes anything outside the safe set"
F mh_q "explanatory-output-style@claude-plugins-official"; eq "explanatory-output-style@claude-plugins-official"
F mh_q "a b\"c\\"; eq '"a b\"c\\"'

hd "L6 mh_is_subagent_call looks only before hook_event_name"
OUT=$( ( . "$LIBUSE"; MH_IN='{"agent_id":"a","hook_event_name":"PostToolUse"}'; mh_is_subagent_call && echo yes || echo no ) ); eq yes
OUT=$( ( . "$LIBUSE"; MH_IN='{"hook_event_name":"PostToolUse","tool_input":{"agent_id":"a"}}'; mh_is_subagent_call && echo yes || echo no ) ); eq no

hd "L7 mh_fm_value: quotes trimmed, a trailing # comment dropped, a # inside a word kept"
FM=$'a: block   # strict\nb: "q" #c\nc: x#y\nd: # only a comment\ne: plain'
F mh_fm_value "$FM" a; eq "block"
F mh_fm_value "$FM" b; eq "q"
F mh_fm_value "$FM" c; eq "x#y"
F mh_fm_value "$FM" d; eq ""
F mh_fm_value "$FM" e; eq "plain"

hd "L13 mh_frontmatter: the whole block up to its closing ---, bounded (200 lines, 16 KiB)"
fmfile() {  # fmfile <dir> <padding lines> <key line> — PROJECT-INFO with the key after the padding, a body key after ---
  mkdir -p "$1/.marvin"
  { printf -- '---\n'; i=0; while [ "$i" -lt "$2" ]; do printf 'pad_%s: x\n' "$i"; i=$((i+1)); done
    printf '%s\n---\nresource_gate: body\n' "$3"; } > "$1/.marvin/PROJECT-INFO.md"
}
fmval() { OUT=$( ( . "$LIBUSE"; fm=$(mh_frontmatter "$1") || fm=""; mh_fm_value "$fm" "$2" ) 2>&1); RC=$?; }
fmfile "$WORK/fm45" 43 'resource_free_min_pct: 8'   # the key on line 45, past the old 40-line cap
fmval "$WORK/fm45" resource_free_min_pct; eq "8"
fmval "$WORK/fm45" resource_gate; eq ""            # the body's key is not frontmatter
fmfile "$WORK/fm200" 198 'resource_gate: off'; fmval "$WORK/fm200" resource_gate; eq "off"     # line 200: inside
fmfile "$WORK/fm201" 199 'resource_gate: off'; fmval "$WORK/fm201" resource_gate; eq ""        # line 201: past the bound
mkdir -p "$WORK/fmbig/.marvin"
{ printf -- '---\n'; i=0; while [ "$i" -lt 120 ]; do printf 'pad_%s: %0200d\n' "$i" 0; i=$((i+1)); done
  printf 'resource_gate: off\n---\n'; } > "$WORK/fmbig/.marvin/PROJECT-INFO.md"
fmval "$WORK/fmbig" resource_gate; eq ""          # past 16 KiB
printf 'title\n---\nresource_gate: off\n---\n' > "$WORK/fmbig/.marvin/PROJECT-INFO.md"
fmval "$WORK/fmbig" resource_gate; eq ""          # no opening --- on line 1: no frontmatter
OUT=$( (set -o pipefail; trap '' PIPE; . "$LIBUSE"; mh_frontmatter "$WORK/fm45" >/dev/null; echo "rc=$?") 2>&1); eq "rc=0"

hd "L8 mh_path: one comparable form for Windows spellings; POSIX paths pass through"
F mh_path 'C:\Work\a b\r'; rc 0; eq "/c/Work/a b/r"
F mh_path 'C:/Work/x'; rc 0; eq "/c/Work/x"
F mh_path '/c/Work/x'; rc 0; eq "/c/Work/x"
F mh_path '/private/tmp/x'; rc 0; eq "/private/tmp/x"
F mh_path 'c:\x\y'; rc 0; eq "/c/x/y"
F mh_path 'C:\Work\\a b'; rc 0; eq "/c/Work/a b"
F mh_path 'C://Work//x'; rc 0; eq "/c/Work/x"
F mh_path ''; rc 1

hd "L8b mh_proot: a Windows CLAUDE_PROJECT_DIR or cwd is a root candidate (AOS-428)"
# A stub cygpath stands in for Git Bash's: drive C: maps to $WORK.
mkdir -p "$WORK/winbin" "$WORK/wp/.marvin" "$WORK/wp/src" "$WORK/nowhere"
cat > "$WORK/winbin/cygpath" <<'STUB'
#!/usr/bin/env bash
[ "${1:-}" = -u ] && shift; [ "${1:-}" = -- ] && shift
p=${1:-}; r=${p#?:}; r=${r//\\//}; printf '%s%s\n' "$WINROOT" "$r"
STUB
chmod +x "$WORK/winbin/cygpath"
PR() {  # PR <CLAUDE_PROJECT_DIR> <hook input> [all] — mh_proot from a folder outside any project
  OUT=$( ( cd "$WORK/nowhere" && export WINROOT="$WORK" PATH="$WORK/winbin:$PATH" CLAUDE_PROJECT_DIR="$1" MH_IN="$2"
           . "$LIBUSE"; mh_proot ${3:-} ) 2>&1); RC=$?; }
WPX="$WORK/wp"; while :; do case "$WPX" in *//*) WPX=${WPX//\/\//\/} ;; *) break ;; esac; done   # mh_path squeezes // runs
PR 'C:\wp\src' '{}'; rc 0; eq "$WPX"
PR 'C:/wp/src' '{}'; rc 0; eq "$WPX"
PR '' '{"cwd":"C:\\wp\\src"}'; rc 0; eq "$WPX"
PR 'C:\wp' '{}' all; rc 0; eq "$WPX"

hd "L9 mh_mode: lower-cased when allowed; absent/empty -> default; invalid -> default + MH_MODE_INVALID"
mode() { OUT=$( ( . "$LIBUSE"; mh_mode "$1" worktree_sweep "off on dry-run" "$2" >/dev/null; echo "$MH_MODE|inv=${MH_MODE_INVALID:-}" ) 2>&1); RC=$?; }   # mode <fm> <default>
mode $'worktree_sweep: OFF' on; rc 0; eq "off|inv="
mode $'other: 1' on; rc 0; eq "on|inv="
mode $'worktree_sweep:' on; rc 0; eq "on|inv="
mode $'worktree_sweep: on # c' off; rc 0; eq "on|inv="
mode $'worktree_sweep: "Dry-Run"' on; rc 0; eq "dry-run|inv="
mode $'worktree_sweep: Bogus' on; rc 0; eq "on|inv=Bogus"
mode $'worktree_sweep: bogus' off; rc 0; eq "off|inv=bogus"
mode $'worktree_sweep: on off' off; rc 0; eq "off|inv=on off"
# the printed value matches MH_MODE; both globals are reset on the next call
OUT=$( ( . "$LIBUSE"; mh_mode $'worktree_sweep: bogus' worktree_sweep "off on" on >/dev/null; a=$MH_MODE_INVALID
         v=$(mh_mode $'worktree_sweep: off' worktree_sweep "off on" on); mh_mode $'worktree_sweep: off' worktree_sweep "off on" on >/dev/null
         echo "$v|$MH_MODE|a=$a|after=${MH_MODE_INVALID:-}" ) 2>&1); RC=$?; rc 0; eq "off|off|a=bogus|after="

hd "L9a mh_docs_loc: a bare repo-relative directory, else .docs (AOS-445)"
docsloc() { OUT=$( ( . "$LIBUSE"; mh_docs_loc "$1" ) 2>&1); RC=$?; }
CURRENT="docs-loc-default"; docsloc $'other: 1'; rc 0; eq ".docs"
docsloc $'docs_location:'; rc 0; eq ".docs"
CURRENT="docs-loc-custom"; docsloc $'docs_location: docs'; rc 0; eq "docs"
docsloc $'docs_location: "docs" # moved'; rc 0; eq "docs"
CURRENT="docs-loc-nested"; docsloc $'docs_location: documentation/kit'; rc 0; eq "documentation/kit"
CURRENT="docs-loc-trailing-slash"; docsloc $'docs_location: docs/'; rc 0; eq ".docs"
CURRENT="docs-loc-leading-slash"; docsloc $'docs_location: /docs'; rc 0; eq ".docs"
CURRENT="docs-loc-double-slash"; docsloc $'docs_location: docs//kit'; rc 0; eq ".docs"
CURRENT="docs-loc-dotdot"; docsloc $'docs_location: ../docs'; rc 0; eq ".docs"
docsloc $'docs_location: docs/../x'; rc 0; eq ".docs"
docsloc $'docs_location: docs/..'; rc 0; eq ".docs"
docsloc $'docs_location: ..'; rc 0; eq ".docs"
CURRENT="docs-loc-leading-dash"; docsloc $'docs_location: -delete'; rc 0; eq ".docs"
docsloc $'docs_location: --foo/bar'; rc 0; eq ".docs"
docsloc $'docs_location: a/-b'; rc 0; eq "a/-b"
CURRENT="docs-loc-dot"; docsloc $'docs_location: .'; rc 0; eq ".docs"
CURRENT="docs-loc-dot-segment"; docsloc $'docs_location: ./x'; rc 0; eq ".docs"
docsloc $'docs_location: x/./y'; rc 0; eq ".docs"
docsloc $'docs_location: x/.'; rc 0; eq ".docs"
docsloc $'docs_location: x/.hidden'; rc 0; eq "x/.hidden"
CURRENT="docs-loc-bad-chars"; docsloc $'docs_location: doc`s'; rc 0; eq ".docs"
docsloc $'docs_location: doc s'; rc 0; eq ".docs"
docsloc $'docs_location: d\u00e9cs'; rc 0; eq ".docs"
docsloc $'docs_location: dócs'; rc 0; eq ".docs"
CURRENT="docs-loc-no-newline"; OUT=$( ( . "$LIBUSE"; mh_docs_loc $'docs_location: docs'; echo "|end" ) 2>&1); eq "docs|end"
CURRENT="docs-loc-dots-in-name"; docsloc $'docs_location: .docs'; rc 0; eq ".docs"
CURRENT="docs-loc-reserved-marvin"; docsloc $'docs_location: .marvin'; rc 0; eq ".docs"
docsloc $'docs_location: .marvin/runs'; rc 0; eq ".docs"
docsloc $'docs_location: .marvin/reports'; rc 0; eq ".docs"
CURRENT="docs-loc-reserved-case"; docsloc $'docs_location: .Marvin/Runs'; rc 0; eq ".docs"
docsloc $'docs_location: .GIT'; rc 0; eq ".docs"
CURRENT="docs-loc-reserved-claude"; docsloc $'docs_location: .claude'; rc 0; eq ".docs"
docsloc $'docs_location: .claude/x'; rc 0; eq ".docs"
CURRENT="docs-loc-reserved-git"; docsloc $'docs_location: .git'; rc 0; eq ".docs"
docsloc $'docs_location: .git/docs'; rc 0; eq ".docs"
CURRENT="docs-loc-reserved-not-prefix"; docsloc $'docs_location: .marvinx'; rc 0; eq ".marvinx"
docsloc $'docs_location: docs/.marvin'; rc 0; eq "docs/.marvin"
docsloc $'docs_location: .github/docs'; rc 0; eq ".github/docs"
docsloc $'docs_location: my..docs'; rc 0; eq "my..docs"

hd "L9b mh_is_key: a ticket key or exactly adhoc"
isk() { OUT=$( ( . "$LIBUSE"; mh_is_key "$1" && echo yes || echo no ) 2>&1); RC=$?; }
isk adhoc; eq yes
isk AOS-1; eq yes
isk aos-1; eq no
isk adhoc2; eq no
isk ""; eq no
isk 42; eq yes                     # a GitHub issue number
isk T-1; eq yes                    # a one-letter prefix
isk A-; eq no
isk 1a; eq no
isk -1; eq no
isk $'AOS-1\nAOS-2'; eq no         # single-line only: grep would match line by line
isk $'42\n'; eq no

hd "L10 mh_runs_root: the main checkout's physical .marvin/runs, from any linked worktree"
RR="$WORK/rr main"; mkdir -p "$RR" && git -C "$RR" init -q -b main . && git -C "$RR" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i \
  && git -C "$RR" worktree add -q "$WORK/rr wt" -b side 2>/dev/null
PHYS=$(cd "$RR" && pwd -P)
F mh_runs_root "$RR"; rc 0; eq "$PHYS/.marvin/runs"
F mh_runs_root "$WORK/rr wt"; rc 0; eq "$PHYS/.marvin/runs"
mkdir -p "$RR/sub dir"; F mh_runs_root "$RR/sub dir"; rc 0; eq "$PHYS/.marvin/runs"
git init -q --bare "$WORK/rr.git"; F mh_runs_root "$WORK/rr.git"; rc 1; eq ""
mkdir -p "$WORK/notrepo"; F mh_runs_root "$WORK/notrepo"; rc 1; eq ""
F mh_runs_root ""; rc 1
# a separate-git-dir checkout (common dir is not <main>/.git) has no run state
git init -q --separate-git-dir "$WORK/rr sep.gitdir" "$WORK/rr sep" >/dev/null 2>&1; F mh_runs_root "$WORK/rr sep"; rc 1; eq ""

hd "L11 layout regexes: session folder, key, stamp, marker"
re() { OUT=$( ( . "$LIBUSE"; printf '%s' "$2" | grep -Eq "${!1}" && echo match || echo no ) 2>&1); RC=$?; }   # re <CONST> <value>
re MH_SESSION_RE 20261019T101500Z-0b1f6c1e-aaaa-4bbb-8ccc-0123456789ab; eq match
re MH_SESSION_RE 20261019T101500Z-short; eq no
re MH_KEY_RE AOS-222; eq match
re MH_KEY_RE adhoc; eq no
re MH_KEY_RE aos-222; eq no
re MH_KEY_RE A-1; eq match
re MH_KEY_RE 42; eq match
re MH_KEY_RE A-; eq no
re MH_KEY_RE 1a; eq no
re MH_STAMP_RE 20261019T101500Z-note.md; eq match
re MH_STAMP_RE note.md; eq no
re MH_MARKER_RE 'marvin-owned marvin:developer-small 0123abcd 20261019T101500Z'; eq match
re MH_MARKER_RE 'marvin-owned orchestrator - 20261019T101500Z'; eq match
re MH_MARKER_RE 'marvin-owned marvin:Dev 0123abcd 20261019T101500Z'; eq no
re MH_MARKER_RE 'marvin-owned orchestrator abc 20261019T101500Z'; eq no

hd "L12 mh_is_marked / mh_marker_in: a regular-file marker whose FIRST line is valid (the sweep's and the marker's rule)"
MK="$WORK/mk main"; mkdir -p "$MK" && git -C "$MK" init -q -b main . && git -C "$MK" -c user.name=t -c user.email=t@t commit -q --allow-empty -m i \
  && git -C "$MK" worktree add -q "$WORK/mk wt" -b mkwt 2>/dev/null
MKGD=$(git -C "$WORK/mk wt" rev-parse --absolute-git-dir)
GOOD='marvin-owned marvin:developer 0123abcd 20261019T101500Z'
F mh_is_marked "$WORK/mk wt"; rc 1                                                  # no marker
printf '%s\n' "$GOOD" > "$MKGD/marvin-owned"; F mh_is_marked "$WORK/mk wt"; rc 0
F mh_marker_in "$MKGD"; rc 0
printf 'junk\n%s\n' "$GOOD" > "$MKGD/marvin-owned"; F mh_is_marked "$WORK/mk wt"; rc 1   # valid, but not the first line
printf '%s\n' "$GOOD" > "$WORK/goodmarker"; rm -f "$MKGD/marvin-owned"; ln -s "$WORK/goodmarker" "$MKGD/marvin-owned"
f_mklink() { F mh_is_marked "$WORK/mk wt"; }
f_mklink; rc 1                                                                         # a symlinked valid marker
F mh_is_marked "$WORK/nowhere"; rc 1; F mh_marker_in ""; rc 1
# ── fleet role marker and settings (fleet-mode) ───────────────────────────────────────────────────
# fleet <root>… → OUT="<printed role>|<MH_FLEET_ROLE>|<MH_FLEET_EPIC>" and RC = mh_fleet_role's OWN status, both of
# the LAST root. The roots are called in ONE shell in order (the globals do not survive a $( ) subshell, and the
# earlier calls let a test see whether a no-marker call resets them). Stderr is collected in $WORK/fleet.err.
fleet() {
  : > "$WORK/fleet.err"
  OUT=$( ( . "$LIBUSE"; for _r in "$@"; do mh_fleet_role "$_r" > "$WORK/fleet.out" 2>> "$WORK/fleet.err"; echo $? > "$WORK/fleet.rc"; done
           printf '%s|%s|%s' "$(cat "$WORK/fleet.out")" "$MH_FLEET_ROLE" "$MH_FLEET_EPIC" ) 2>&1 )
  RC=$(cat "$WORK/fleet.rc")
}
mkrepo() { rm -rf "$1"; mkdir -p "$1"; git -C "$1" init -q; }
gdir()   { ( cd "$1" && cd "$(git rev-parse --git-dir)" && pwd -P ); }

hd "F1 a role=child marker in the private git dir prints child and sets MH_FLEET_EPIC"
mkrepo "$WORK/f1"; printf 'role=child\nepic=ABC-12\n' > "$(gdir "$WORK/f1")/marvin-fleet"
fleet "$WORK/f1"; rc 0; eq "child|child|ABC-12"
printf 'role=master\n' > "$(gdir "$WORK/f1")/marvin-fleet"; fleet "$WORK/f1"; rc 0; eq "master|master|"
printf 'role=child\nepic=bad key\n' > "$(gdir "$WORK/f1")/marvin-fleet"; fleet "$WORK/f1"; eq "child|child|"
printf 'role=child\r\nepic=ABC-12\r\n' > "$(gdir "$WORK/f1")/marvin-fleet"; fleet "$WORK/f1"; eq "child|child|ABC-12"

hd "F1b the marker lives in one worktree's private git dir; the main checkout reads nothing"
mkrepo "$WORK/f1b"; git -C "$WORK/f1b" -c user.email=t@t -c user.name=t commit -q --allow-empty -m i
git -C "$WORK/f1b" worktree add -q "$WORK/f1b-wt" -b wt 2>/dev/null
printf 'role=child\nepic=XY-7\n' > "$(gdir "$WORK/f1b-wt")/marvin-fleet"
fleet "$WORK/f1b-wt"; rc 0; eq "child|child|XY-7"
fleet "$WORK/f1b"; rc 0; eq "||"

hd "F2 no marker is empty output, rc 0"
mkrepo "$WORK/f2"; fleet "$WORK/f2"; rc 0; eq "||"
hd "F2b a call that finds no marker resets MH_FLEET_ROLE and MH_FLEET_EPIC set by the call before"
printf 'role=child\nepic=ABC-12\n' > "$(gdir "$WORK/f1")/marvin-fleet"
fleet "$WORK/f1" "$WORK/f2"; rc 0; eq "||"
fleet "$WORK/f1" "$WORK/f5"; rc 0; eq "||"
fleet "$WORK/f2" "$WORK/f1"; rc 0; eq "child|child|ABC-12"

hd "F3 a marker that is a symlink is never followed"
mkrepo "$WORK/f3"; printf 'role=child\nepic=ABC-12\n' > "$WORK/f3-real"; ln -s "$WORK/f3-real" "$(gdir "$WORK/f3")/marvin-fleet"
fleet "$WORK/f3"; rc 0; eq "||"

hd "F4 an unknown role or an empty marker is empty output"
mkrepo "$WORK/f4"; printf 'role=admiral\nepic=ABC-12\n' > "$(gdir "$WORK/f4")/marvin-fleet"
fleet "$WORK/f4"; rc 0; eq "||"
: > "$(gdir "$WORK/f4")/marvin-fleet"; fleet "$WORK/f4"; rc 0; eq "||"

hd "S1 mode: sub line sets MH_FLEET_MODE=sub; absent, or any other spelling, is fleet; no role is empty"
fmode() { OUT=$( ( . "$LIBUSE"; mh_fleet_role "$1" >/dev/null; printf '%s|%s' "$MH_FLEET_ROLE" "$MH_FLEET_MODE" ) 2>&1 ); }
mkrepo "$WORK/s1"; printf 'role=child\nepic=ABC-12\nmode=sub\n' > "$(gdir "$WORK/s1")/marvin-fleet"
fmode "$WORK/s1"; eq "child|sub"
printf 'role=master\nmode=sub\n' > "$(gdir "$WORK/s1")/marvin-fleet"; fmode "$WORK/s1"; eq "master|sub"
printf 'role=child\nepic=ABC-12\n' > "$(gdir "$WORK/s1")/marvin-fleet"; fmode "$WORK/s1"; eq "child|fleet"
printf 'role=child\nmode=Sub\n' > "$(gdir "$WORK/s1")/marvin-fleet"; fmode "$WORK/s1"; eq "child|fleet"
printf 'role=child\nmode = sub\n' > "$(gdir "$WORK/s1")/marvin-fleet"; fmode "$WORK/s1"; eq "child|fleet"
printf 'mode=sub\n' > "$(gdir "$WORK/s1")/marvin-fleet"; fmode "$WORK/s1"; eq "|"
printf 'role=child\nmode=sub\n' > "$(gdir "$WORK/s1")/marvin-fleet"
OUT=$( ( . "$LIBUSE"; mh_fleet_role "$WORK/s1" >/dev/null; mh_fleet_role "$WORK/f2" >/dev/null; printf '%s|%s' "$MH_FLEET_ROLE" "$MH_FLEET_MODE" ) 2>&1 ); eq "|"

hd "F1c every malformed epic key leaves the child role with no epic — one repo per input"
_n=0; for _e in 'ABC' 'ABC-' '-12' '1ABC-12' 'ABC-12 x' 'AB_C-12' 'ABC-1-2' ''; do
  _n=$((_n+1)); mkrepo "$WORK/f1c$_n"; printf 'role=child\nepic=%s\n' "$_e" > "$(gdir "$WORK/f1c$_n")/marvin-fleet"
  fleet "$WORK/f1c$_n"; eq "child|child|"; done
mkrepo "$WORK/f1d"; printf 'role=child\n' > "$(gdir "$WORK/f1d")/marvin-fleet"; fleet "$WORK/f1d"; eq "child|child|"   # no epic line at all

hd "F4b parsing is strict: role=/epic= start the line, no whitespace around the = — anything else is not a marker line"
mkrepo "$WORK/f4b"; printf 'role = child\nepic=ABC-12\n' > "$(gdir "$WORK/f4b")/marvin-fleet"; fleet "$WORK/f4b"; eq "||"
printf ' role=child\nepic=ABC-12\n' > "$(gdir "$WORK/f4b")/marvin-fleet"; fleet "$WORK/f4b"; eq "||"
printf 'role=child\n epic=ABC-12\n' > "$(gdir "$WORK/f4b")/marvin-fleet"; fleet "$WORK/f4b"; eq "child|child|"

hd "F4c only the first 4096 bytes of a marker are read"
mkrepo "$WORK/f4c"; pad=$(head -c 5000 /dev/zero | tr '\0' x)
printf 'role=child\n%s\nepic=ABC-12\n' "$pad" > "$(gdir "$WORK/f4c")/marvin-fleet"; fleet "$WORK/f4c"; eq "child|child|"   # epic line past the cap
printf '%s\nrole=child\nepic=ABC-12\n' "$pad" > "$(gdir "$WORK/f4c")/marvin-fleet"; fleet "$WORK/f4c"; eq "||"            # role line past the cap

hd "F5 a root that is not a git repo is empty output, rc 0, nothing on stderr"
noerr() { if [ ! -s "$WORK/fleet.err" ]; then ok "no stderr"; else bad "stderr: $(head -c 80 "$WORK/fleet.err")"; fi; }   # fleet() truncates the file per call: check after EACH call
mkdir -p "$WORK/f5"; fleet "$WORK/f5"; rc 0; eq "||"; noerr
fleet "$WORK/f5-missing"; rc 0; eq "||"; noerr
fleet "$WORK/f5" "$WORK/f5-missing"; rc 0; eq "||"; noerr

fprobe() { OUT=$( ( . "$LIBUSE"; mh_fleet_init "$1"; printf '%s %s %s' "$MH_FLEET_MAX_CHILDREN" "$MH_FLEET_MAX_COMPACTIONS" "$MH_FLEET_RESTART_PCT" ) 2>&1 ); RC=$?; }
hd "S1 fleet_max_compactions: 0–9, else 3"
fprobe ""; eq "3 3 33"
for v in abc -1 99 10; do fprobe "fleet_max_compactions: $v"; eq "3 3 33"; done
fprobe "fleet_max_compactions: 0"; eq "3 0 33"
fprobe "fleet_max_compactions: 9   # cap"; eq "3 9 33"

hd "S2 fleet_restart_max_pct: 1–99, else 33"
for v in 0 100 x -5 007x; do fprobe "fleet_restart_max_pct: $v"; eq "3 3 33"; done
fprobe "fleet_restart_max_pct: 50"; eq "3 3 50"
fprobe "fleet_restart_max_pct: 08"; eq "3 3 8"

hd "S3 fleet_max_children: 1–9, else 3"
for v in 0 12 a; do fprobe "fleet_max_children: $v"; eq "3 3 33"; done
fprobe "fleet_max_children: 2"; eq "2 3 33"
fprobe "fleet_max_children: 9
fleet_max_compactions: 1
fleet_restart_max_pct: 99"; eq "9 1 99"

# ── compaction metrics from the transcript (fleet-mode) ───────────────────────────────────────────
# amsg <file> <k> appends one assistant message of context size k (thousands); boundary <file> [sidechain] appends a
# compaction line. mh_compactions / mh_since_compact are read through F (OUT = stdout+stderr, RC = their own status).
CMSG=0
amsg() { CMSG=$((CMSG+1))
  printf '{"type":"assistant","message":{"id":"msg_c%d","content":[{"type":"thinking","thinking":"hm"}],"usage":{"input_tokens":2,"cache_creation_input_tokens":998,"cache_read_input_tokens":%d,"output_tokens":50}}}\n' "$CMSG" $(( $2 * 1000 - 1000 )) >> "$1"; }
boundary() { printf '{"type":"system","subtype":"compact_boundary","isSidechain":%s,"compactMetadata":{"trigger":"auto","preTokens":990000}}\n' "${2:-false}" >> "$1"; }

hd "C1 mh_compactions counts main-thread compaction lines over the whole file"
C="$WORK/c1.jsonl"; : > "$C"; amsg "$C" 900; boundary "$C"; amsg "$C" 120; boundary "$C"; amsg "$C" 130
F mh_compactions "$C"; rc 0; eq 2
: > "$C"; amsg "$C" 100; F mh_compactions "$C"; rc 0; eq 0
: > "$C"; boundary "$C"; for _i in $(seq 450); do amsg "$C" 50; done   # the boundary is far outside any 400-line tail
F mh_compactions "$C"; rc 0; eq 1
F mh_compactions "$WORK/none.jsonl"; rc 1
F mh_compactions ""; rc 1

hd "C2 compaction text quoted in a tool result, or without the system type, is not a compaction"
C="$WORK/c2.jsonl"; : > "$C"
printf '{"type":"user","message":{"content":[{"type":"tool_result","content":"{\\"type\\":\\"system\\",\\"subtype\\":\\"compact_boundary\\"}"}]}}\n' >> "$C"
printf '{"type":"user","subtype":"compact_boundary","message":{"content":"x"}}\n' >> "$C"
F mh_compactions "$C"; rc 0; eq 0
boundary "$C"; F mh_compactions "$C"; rc 0; eq 1

hd "C3 a sub-agent (sidechain) compaction is not the main thread's"
C="$WORK/c3.jsonl"; : > "$C"; boundary "$C" true; F mh_compactions "$C"; rc 0; eq 0
boundary "$C"; F mh_compactions "$C"; rc 0; eq 1

hd "C4 mh_since_compact: messages after the LAST compaction, and the size of the first of them"
C="$WORK/c4.jsonl"; : > "$C"; amsg "$C" 900; boundary "$C"; amsg "$C" 120; amsg "$C" 130
F mh_since_compact "$C"; rc 0; eq "2 120"
: > "$C"; amsg "$C" 900; boundary "$C"; amsg "$C" 700; boundary "$C"; amsg "$C" 150; amsg "$C" 160; amsg "$C" 170
F mh_since_compact "$C"; rc 0; eq "3 150"
: > "$C"; boundary "$C"; amsg "$C" 80; boundary "$C" true; amsg "$C" 90   # a sidechain boundary does not reset the count
F mh_since_compact "$C"; rc 0; eq "2 80"
# one message over several lines is one message, last line's size (as mh_sizes)
: > "$C"; boundary "$C"; amsg "$C" 100; CMSG=$((CMSG-1)); amsg "$C" 110; amsg "$C" 120
F mh_since_compact "$C"; rc 0; eq "2 110"
F mh_since_compact "$WORK/none.jsonl"; rc 1

hd "C4b sidechain assistant messages after a boundary count like any message (as mh_sizes does) — pinned, not endorsed"
C="$WORK/c4b.jsonl"; : > "$C"; boundary "$C"; amsg "$C" 140; sed -i.bak 's/^{"type":"assistant"/{"type":"assistant","isSidechain":true/' "$C"; rm -f "$C.bak"; amsg "$C" 120
F mh_since_compact "$C"; rc 0; eq "2 140"
hd "C4c a symlinked transcript is read like the file it points to (as mh_sizes does)"
C="$WORK/c4c.jsonl"; : > "$C"; amsg "$C" 900; boundary "$C"; amsg "$C" 120; ln -sf "$C" "$WORK/c4c.link"
F mh_since_compact "$WORK/c4c.link"; rc 0; eq "1 120"; F mh_compactions "$WORK/c4c.link"; rc 0; eq 1

hd "C5 mh_since_compact prints nothing without a compaction or without a message after it"
C="$WORK/c5.jsonl"; : > "$C"; amsg "$C" 100; amsg "$C" 200
F mh_since_compact "$C"; rc 0; eq ""
boundary "$C"; F mh_since_compact "$C"; rc 0; eq ""
: > "$C"; F mh_since_compact "$C"; rc 0; eq ""

hd "C6 mh_since_compact reads at most 400 lines and 8 MB after the boundary: n saturates, k stays the first message's"
C="$WORK/c6.jsonl"; : > "$C"; amsg "$C" 900; boundary "$C"; amsg "$C" 77; for _i in $(seq 449); do amsg "$C" 50; done
F mh_since_compact "$C"; rc 0; eq "400 77"
C="$WORK/c6b.jsonl"; : > "$C"; boundary "$C"; pad=$(head -c 100000 /dev/zero | tr '\0' x)   # 100 lines of ~100 KB: ~10 MB after the boundary
for _i in $(seq 100); do CMSG=$((CMSG+1))
  printf '{"type":"assistant","message":{"id":"msg_c%d","content":[{"type":"text","text":"%s"}],"usage":{"input_tokens":2,"cache_creation_input_tokens":998,"cache_read_input_tokens":%d}}}\n' "$CMSG" "$pad" $(( (60 + _i) * 1000 - 1000 )) >> "$C"
done
F mh_since_compact "$C"; rc 0
if printf '%s' "$OUT" | grep -Eq '^([1-9]|[1-9][0-9]) 61$'; then ok "n < 100 (capped at 8 MB), k = first message ($OUT)"; else bad "got '$OUT', want '<n<100> 61'"; fi

hd "PS1 mh_prompt_stats: \"<typed> <since> <compactions>\" — tool results, commands, meta and sidechain lines never count"
up() { printf '{"parentUuid":"p","isSidechain":false,"type":"user","message":{"role":"user","content":%s},"uuid":"u%d"}\n' "$2" "$RANDOM" >> "$1"; }
upx() { printf '{"parentUuid":"p","isSidechain":false,%s"type":"user","message":{"role":"user","content":%s},"uuid":"u"}\n' "$2" "$3" >> "$1"; }
# upo <file> <fields after message, each ending in a comma> <content> — real transcripts write turnOrigin/origin after message
upo() { printf '{"parentUuid":"p","isSidechain":false,"promptId":"q","type":"user","message":{"role":"user","content":%s},"uuid":"u",%s"userType":"external"}\n' "$3" "$2" >> "$1"; }
C="$WORK/up1.jsonl"; : > "$C"
up "$C" '"first prompt"'
up "$C" '[{"type":"text","text":"second prompt"}]'
up "$C" '[{"type":"tool_result","tool_use_id":"toolu_1","content":"out"}]'
up "$C" '[{"type":"tool_result","tool_use_id":"toolu_2","content":"out"}]'
up "$C" '"<command-name>/model</command-name>\n<command-message>model</command-message>"'
up "$C" '[{"type":"text","text":"[Request interrupted by user]"}]'
upx "$C" '"isMeta":true,' '[{"type":"text","text":"Base directory for this skill: x"}]'
printf '{"isSidechain":true,"type":"user","message":{"role":"user","content":"sub-agent brief"}}\n' >> "$C"
up "$C" '"<local-command-stdout>Set model</local-command-stdout>"'
up "$C" '"<local-command-stderr>oops</local-command-stderr>"'
printf '{"type":"assistant","message":{"role":"assistant","content":[{"type":"text","text":"reply"}]}}\n' >> "$C"
up "$C" '"third prompt"'
F mh_prompt_stats "$C"; rc 0; eq "3 3 0"   # no boundary: since is the overall user-role count

hd "PS2 since counts after the last main-thread boundary; the compact summary and a sidechain boundary are no input"
C="$WORK/up2.jsonl"; : > "$C"
up "$C" '"p1"'; up "$C" '"p2"'; boundary "$C"
upx "$C" '"isCompactSummary":true,' '"This session is being continued from a previous conversation"'
printf '{"isSidechain":true,"type":"system","subtype":"compact_boundary","content":"Conversation compacted"}\n' >> "$C"
up "$C" '"p3"'
F mh_prompt_stats "$C"; rc 0; eq "3 1 1"
boundary "$C"; F mh_prompt_stats "$C"; rc 0; eq "3 0 2"

hd "PS3 unreadable, missing, empty-arg and empty-file inputs"
F mh_prompt_stats "$WORK/none.jsonl"; rc 1
F mh_prompt_stats ""; rc 1
F mh_prompt_stats "$WORK"; rc 1
: > "$WORK/up3.jsonl"; F mh_prompt_stats "$WORK/up3.jsonl"; rc 0; eq "0 0 0"

hd "PS4 R6: only typed prompts count toward typed; synthetic turns still count toward since"
C="$WORK/ps4.jsonl"; : > "$C"
upo "$C" '"turnOrigin":"human",' '"typed one"'
upo "$C" '"turnOrigin":"human","origin":{"kind":"human"},' '[{"type":"text","text":"<system-reminder>\nThe session finished.\n</system-reminder>"},{"type":"text","text":"typed two"}]'
upo "$C" '"origin":{"kind":"human"},' '"typed three"'
upo "$C" '"turnOrigin":"host_synthetic",' '"<system-reminder>\nThe session finished.\n</system-reminder>"'
upo "$C" '"turnOrigin":"task_notification","origin":{"kind":"task-notification"},' '"<task-notification>\n<task-id>a</task-id>\n</task-notification>"'
upo "$C" '"turnOrigin":"peer",' '"a peer message"'
upo "$C" '"turnOrigin":"sdk",' '"<system-reminder>x</system-reminder>"'
upo "$C" '"turnOrigin":"host_synthetic","origin":{"kind":"human"},' '"turnOrigin wins over origin"'
upo "$C" '"turnOrigin":"human",' '"<bash-input>ls</bash-input>"'
upo "$C" '"turnOrigin":"human",' '"<bash-stdout>out</bash-stdout><bash-stderr></bash-stderr>"'
upo "$C" '"turnOrigin":"human",' '[{"type":"text","text":"<system-reminder>x</system-reminder>"},{"type":"text","text":"<bash-input>ls</bash-input>"}]'
upo "$C" '"origin":{"kind":"task-notification"},' '"<task-notification>x</task-notification>"'
upo "$C" '"origin":{"kind":"plugin"},' '"a plugin turn"'
up "$C" '"<task-notification>x</task-notification>"'                  # no origin fields: the text decides
up "$C" '"<system-reminder>x</system-reminder>"'
up "$C" '[{"type":"text","text":"<task-notification>x</task-notification>"}]'
up "$C" '"Another Claude session sent a message: hi"'
F mh_prompt_stats "$C"; rc 0; eq "3 17 0"

hd "PS5 a tool input holding raw user or compact-boundary JSON is neither a prompt nor a compaction"
C="$WORK/ps5.jsonl"; : > "$C"
up "$C" '"real prompt"'
printf '{"parentUuid":"p","isSidechain":false,"message":{"role":"assistant","content":[{"type":"tool_use","id":"t1","name":"Write","input":{"type":"user","message":{"role":"user","content":"fake"}}}]},"type":"assistant","uuid":"a1"}\n' >> "$C"
printf '{"parentUuid":"p","isSidechain":false,"message":{"role":"assistant","content":[{"type":"tool_use","id":"t2","name":"Write","input":{"type":"system","subtype":"compact_boundary"}}]},"type":"assistant","uuid":"a2"}\n' >> "$C"
printf '{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t3","name":"Write","input":{"x":{"type":"user","message":{"content":"fake"}},"y":{"type":"system","subtype":"compact_boundary"}}}]}}\n' >> "$C"
F mh_prompt_stats "$C"; rc 0; eq "1 1 0"
printf '{"type":"user","message":{"role":"user","content":"type-first key order"}}\n' >> "$C"
F mh_prompt_stats "$C"; rc 0; eq "2 2 0"

hd "PS6 a 20 MB transcript is counted well inside the hook's 10 s timeout"
C="$WORK/up4.jsonl"; : > "$C"; bigpad=$(head -c 2000 /dev/zero | tr "\0" x)
for _i in $(seq 100); do printf '{"isSidechain":false,"type":"assistant","message":{"content":[{"type":"text","text":"%s"}]}}\n' "$bigpad"; done > "$WORK/up4.blk"
up "$C" '"head"'
for _i in $(seq 100); do cat "$WORK/up4.blk"; done >> "$C"   # 10000 lines, ~20 MB
up "$C" '"tail"'
t0=$SECONDS; F mh_prompt_stats "$C"; t1=$SECONDS
rc 0; eq "2 2 0"
if [ $((t1 - t0)) -le 5 ]; then ok "$(( $(wc -c < "$C") / 1000000 )) MB in $((t1 - t0)) s"; else bad "took $((t1 - t0)) s"; fi

hd "PT1 mh_prompt_typed: the hook input's own prompt, by the same rule (rc 0 typed, 1 synthetic)"
ptyped() { MH_IN=$1; mh_prompt_typed; }
F ptyped '{"prompt":"hello"}'; rc 0
F ptyped '{"prompt":""}'; rc 0
F ptyped '{"session_id":"s"}'; rc 0
F ptyped '{"prompt":"<system-reminder>\nThe session finished.\n</system-reminder>\n\nfix the bug"}'; rc 0
F ptyped '{"turnOrigin":"human","prompt":"hi"}'; rc 0
F ptyped '{"prompt":"<task-notification>\n<task-id>x</task-id>\n</task-notification>"}'; rc 1
F ptyped '{"prompt":"<system-reminder>\nThe session finished.\n</system-reminder>"}'; rc 1
F ptyped '{"prompt":"<system-reminder>a</system-reminder>\n<system-reminder>b</system-reminder>\n"}'; rc 1
F ptyped '{"prompt":"<system-reminder>never closed"}'; rc 1
F ptyped '{"prompt":"<bash-input>ls</bash-input>"}'; rc 1
F ptyped '{"prompt":"<bash-stdout>x</bash-stdout>"}'; rc 1
F ptyped '{"prompt":"<bash-stderr>x</bash-stderr>"}'; rc 1
F ptyped '{"prompt":"Another Claude session sent a message: hi"}'; rc 1
F ptyped '{"turnOrigin":"task_notification","prompt":"hi"}'; rc 1
F ptyped '{"origin":{"kind":"peer"},"prompt":"hi"}'; rc 1
F ptyped '{"turnOrigin":"human","prompt":"<bash-input>ls</bash-input>"}'; rc 1
if [ -z "$OUT" ]; then ok "prints nothing"; else bad "printed: $OUT"; fi

hd "UG1 mh_ug_ids: the update gate's check ids, one per line; empty on a clean reply"
F mh_ug_ids $'All done.\n<details>\nfold\n</details>'; rc 0; eq "U1"
F mh_ug_ids "All done. Nothing folded."; rc 0; eq ""
F mh_ug_ids $'All done 🚀'; rc 0; eq "U2"
F mh_ug_ids $'| a | ✅ |\n'; rc 0; eq "U4"
F mh_ug_ids $'<details>x 🚀'; rc 0; eq "U1
U2"

# ── plain-language measure (AOS-437): mh_prose_long / mh_prose_long_para / mh_plain_on, U5 in mh_ug_ids ──
ws() { local i s=""; for ((i = 1; i <= $1; i++)); do s="$s w$i"; done; printf '%s' "${s# }"; }   # ws <n> — n words, no full stop
TB=$'\t'; NL=$'\n'
GP="Die Prüfung läuft über alle Dateien im großen Verzeichnis heute"                            # 10 German words
JP8="日本語の文章です"                                                                           # 8 characters, no space
PL_SKIPS="Short intro.

\`\`\`
$(ws 40)
\`\`\`

Text \`$(ws 40)\` end.

| $(ws 40) |

> | $(ws 40) |

# $(ws 40)

https://example.com/a/b

$(ws 22) https://a.example/x https://b.example/y http://c.example/z ftp://d.example/w."
PL_CALLOUT="> **What** $(ws 30)
> - **Impact** $(ws 30)"
PL_BOUND="$(ws 15)

$(ws 15)
# Heading
$(ws 15)
| a | b |
$(ws 15)
\`\`\`
code
\`\`\`
$(ws 15)
- $(ws 15)
- $(ws 15)
> $(ws 15)
> $(ws 15)"
PL_BULLETS=""; for _i in 1 2 3 4 5 6 7 8 9 10; do PL_BULLETS="$PL_BULLETS- $(ws 6)$NL"; done
PL_WRAP="Intro.

$(ws 10)
$(ws 10)
$(ws 10)."
printf -v PL_CRLF '%s.\r\n%s.\r\n%s\r\n\r\n%s\r' "$(ws 20)" "$(ws 20)" "$(ws 15)" "$(ws 15)"   # not $( ): Git Bash's drops each CR before a LF (AOS-227)
PL_QUOTE="$(ws 24) \"$(ws 10)\".

$(ws 24) “$(ws 10)”.

$(ws 24) „$(ws 10)“.

$(ws 24) «$(ws 10)».

$(ws 24) „$(ws 10)”."
PL_URL="$(ws 15) see the [guide](https://example.com/guide). $(ws 15).
$(ws 15) at https://example.com.
$(ws 15)."
PL_JPMIX=""; for _i in 1 2 3 4 5 6 7; do PL_JPMIX="${PL_JPMIX}設定は plain_language と update_gate で変えます。"; done
PL_YAML="---
doc: plain-language
summary: $(ws 35)
updated: 2026-12-07
---

Short body."
PL_YAML_OPEN="---
$(ws 30)."
PL_DE="$GP $GP $GP. $GP $GP $GP."
PL_FW="$(ws 30)！ $(ws 30)？"
PL_JP="$JP8$JP8$JP8$JP8$JP8$JP8$JP8$JP8$JP8$JP8$JP8$JP8$JP8$JP8$JP8。"
PL_JPPARA=""; for _i in 1 2 3 4 5 6; do PL_JPPARA="$PL_JPPARA$JP8$JP8$JP8$JP8$JP8$JP8$JP8$JP8。$NL"; done
PL_CLOSER="$(ws 20) (see notes.) $(ws 20) **done.** $(ws 20)."
PL_PUNCT="$(ws 24) - & | done."
PP_SIX="Intro.

One two. Three four. Five six.
Seven eight. Nine ten. Eleven twelve."
PP_FIVE="Intro.

One two. Three four. Five six.
Seven eight. Nine ten."
PP_LIST=""; for _i in 1 2 3 4 5 6; do PP_LIST="$PP_LIST- One two.$NL"; done

hd "PL1 mh_prose_long: sentences over the limit as <line>TAB<words>"
CURRENT="prose-long-30"; F mh_prose_long "$(ws 30)."; rc 0; eq "1${TB}30"
CURRENT="prose-long-20"; F mh_prose_long "$(ws 20)."; rc 0; eq ""
CURRENT="prose-long-hard-wrap"; F mh_prose_long "$PL_WRAP"; rc 0; eq "3${TB}30"
CURRENT="prose-long-bullets-split"; F mh_prose_long "$PL_BULLETS"; rc 0; eq ""
CURRENT="prose-long-limit-arg"; F mh_prose_long "$(ws 20)." 10; rc 0; eq "1${TB}20"
F mh_prose_long "$(ws 20)." x; rc 0; eq ""
F mh_prose_long "$(ws 30)." 0; rc 0; eq "1${TB}30"

hd "PL2 mh_prose_long: skipped regions, callouts, quotations, boundaries"
CURRENT="prose-long-skips"; F mh_prose_long "$PL_SKIPS"; rc 0; eq ""
CURRENT="prose-long-callout"; F mh_prose_long "$PL_CALLOUT"; rc 0; eq "1${TB}30${NL}2${TB}30"
CURRENT="prose-long-quote-one-word"; F mh_prose_long "$PL_QUOTE"; rc 0; eq ""
CURRENT="prose-long-boundaries"; F mh_prose_long "$PL_BOUND"; rc 0; eq ""
CURRENT="prose-long-crlf"; F mh_prose_long "$PL_CRLF"; rc 0; eq ""
CURRENT="prose-long-closer"; F mh_prose_long "$PL_CLOSER"; rc 0; eq ""
CURRENT="prose-long-punct-not-word"; F mh_prose_long "$PL_PUNCT"; rc 0; eq ""
CURRENT="prose-long-url-end"; F mh_prose_long "$PL_URL"; rc 0; eq ""
CURRENT="prose-long-yaml-header"; F mh_prose_long "$PL_YAML"; rc 0; eq ""
CURRENT="prose-long-yaml-unclosed"; F mh_prose_long "$PL_YAML_OPEN"; rc 0; eq "2${TB}30"

hd "PL3 mh_prose_long: other languages"
CURRENT="prose-long-non-english"; F mh_prose_long "$PL_DE"; rc 0; eq "1${TB}30${NL}1${TB}30"
CURRENT="prose-long-fullwidth-enders"; F mh_prose_long "$PL_FW"; rc 0; eq "1${TB}30${NL}1${TB}30"
CURRENT="prose-long-cjk-skipped"; F mh_prose_long "$PL_JP"; rc 0; eq ""
CURRENT="prose-long-cjk-inner-enders"; F mh_prose_long "$PL_JPMIX"; rc 0; eq ""

hd "PL4 mh_prose_long: edge inputs, rc 0 always"
CURRENT="prose-long-empty"; F mh_prose_long ""; rc 0; eq ""
F mh_prose_long; rc 0; eq ""
CURRENT="prose-long-no-final-newline"; F mh_prose_long "$(ws 30)"; rc 0; eq "1${TB}30"
CURRENT="prose-long-huge-line"
PL_HUGE=$(awk 'BEGIN { for (i = 0; i < 420000; i++) printf "word " }')   # one 2.1 MB line: over the 4096-byte cap
t0=$(date +%s); F mh_prose_long "$PL_HUGE"; t1=$(date +%s); rc 0; eq ""
if [ $((t1 - t0)) -lt 5 ]; then ok "finished in $((t1 - t0)) s (< 5 s)"; else bad "took $((t1 - t0)) s"; fi
unset PL_HUGE
CURRENT="prose-long-line-cap"   # a line of 4096 bytes is measured, one of 4097 is not (and ends the paragraph)
PL_CAPB="$(ws 30) "; PL_CAP4096="$PL_CAPB$(printf '%*s' $((4095 - ${#PL_CAPB})) '' | tr ' ' x)."
F mh_prose_long "$PL_CAP4096"; rc 0; eq "1${TB}31"
F mh_prose_long "x$PL_CAP4096"; rc 0; eq ""
F mh_prose_long_para "One. Two. Three.
x$PL_CAP4096
Four. Five. Six."; rc 0; eq ""

hd "PL5 mh_prose_long: linear work per line (AOS-437 security fix) — each shape well inside the hook budgets"
# tmd <fn> <args…> — F, with the wall time in SECS; fast <secs> — SECS under <secs>
tmd() { local TIMEFORMAT=%R; { time F "$@"; } 2> "$WORK/tm"; SECS=$(tail -n 1 "$WORK/tm"); }
fast() { awk -v s="$SECS" -v m="$1" 'BEGIN { exit !(s + 0 < m + 0) }'; }
tcase() { tmd mh_prose_long "$1"; rc 0; if fast 2; then ok "finished in $SECS s (< 2 s)"; else bad "took $SECS s"; fi; }
# rep <n> <awk string expr> — that string n times (awk: no shell loop, no python)
rep() { awk -v n="$1" "BEGIN { s = $2; for (i = 0; i < n; i++) printf \"%s\", s }"; }
PT_URL1="$(rep 60000 '"a"') ://x"                         # 60 KB: one alnum run, then a bare ://
PT_QOPEN=$(rep 20000 '"\342\200\234"')                    # 20k unmatched “
PT_QPAIRS=$(rep 20000 '"\342\200\236x\342\200\235"')     # 20k „…” pairs
PT_URLS=$(rep 120 'sprintf("%4085s ://x\n", "") ' | tr ' ' a | sed 's/a:/ :/')   # 120 lines of 4085 a + " ://x"
PT_CLOSE=$(rep 120 'sprintf("%4089s", "") "x\n"' | tr ' ' ')')                   # 120 tokens of 4089 ) then x
PT_QLINES=$(rep 400 'sprintf("%1363s\n", "")' | sed "s/ /$(printf '\342\200\234')/g")   # 400 lines of 1363 unmatched “
CURRENT="prose-time-url-line"; tcase "$PT_URL1"; eq ""
CURRENT="prose-time-quote-open"; tcase "$PT_QOPEN"; eq ""
CURRENT="prose-time-quote-pairs"; tcase "$PT_QPAIRS"; eq ""
CURRENT="prose-time-url-lines"; tcase "$PT_URLS"; eq "1${TB}240"   # hard-wrapped: one sentence, 2 words a line
CURRENT="prose-time-closers"; tcase "$PT_CLOSE"; eq "1${TB}120"
CURRENT="prose-time-quote-lines"; tcase "$PT_QLINES"; eq "1${TB}400"
CURRENT="prose-quote-first-closer"; F mh_prose_long "$(ws 20) „a” $(ws 10) “b”."; rc 0; eq "1${TB}32"

hd "PP1 mh_prose_long_para: paragraphs over the sentence limit as <first line>TAB<sentences>"
CURRENT="prose-para-6"; F mh_prose_long_para "$PP_SIX"; rc 0; eq "3${TB}6"
F mh_prose_long_para "$PP_FIVE"; rc 0; eq ""
CURRENT="prose-para-list-split"; F mh_prose_long_para "$PP_LIST"; rc 0; eq ""
CURRENT="prose-para-cjk-skipped"; F mh_prose_long_para "$PL_JPPARA"; rc 0; eq ""
CURRENT="prose-para-limit-arg"; F mh_prose_long_para "One. Two. Three." 2; rc 0; eq "1${TB}3"
F mh_prose_long_para ""; rc 0; eq ""

hd "UG2 mh_ug_ids: U5 on three long sentences or a long paragraph (threshold 3, AOS-438 calibration)"
CURRENT="ug-u5"; F mh_ug_ids "$(ws 30). $(ws 30). $(ws 30)."; rc 0; eq "U5"
CURRENT="ug-nou5"; F mh_ug_ids "$(ws 30). $(ws 30). $(ws 30)." nou5; rc 0; eq ""
F mh_ug_ids $'<details>x\n'"$(ws 30). $(ws 30). $(ws 30)." nou5; rc 0; eq "U1"
F mh_ug_ids "$(ws 30). $(ws 30)."; rc 0; eq ""
F mh_ug_ids "$(ws 30)."; rc 0; eq ""
F mh_ug_ids "All done. Nothing folded."; rc 0; eq ""
F mh_ug_ids "$PP_SIX"; rc 0; eq "U5"
F mh_ug_ids $'<details>x\n'"$(ws 30). $(ws 30). $(ws 30)."; rc 0; eq "U1${NL}U5"

hd "PO1 mh_plain_on: rc 0 unless plain_language resolves to off"
CURRENT="plain-on"
F mh_plain_on $'other: 1'; rc 0; eq ""
F mh_plain_on $'plain_language: ste'; rc 0
F mh_plain_on $'plain_language: STE'; rc 0
F mh_plain_on $'plain_language: bogus'; rc 0
F mh_plain_on $'plain_language: off'; rc 1; eq ""
F mh_plain_on $'plain_language: OFF # quiet'; rc 1
F mh_plain_on; rc 0

hd "EP mh_enabled_plugins: effective enabledPlugins across user < project < local < managed"
EPR="$WORK/ep"; mkdir -p "$EPR/p/.claude" "$EPR/cfg"; EPT=$(printf '\t')
epw() { printf '{"enabledPlugins":{"x@m":%s}}' "$2" > "$1"; }
export MARVIN_MANAGED_SETTINGS="$EPR/none.json"
cfg0=$CLAUDE_CONFIG_DIR; export CLAUDE_CONFIG_DIR="$EPR/cfg"
epw "$EPR/cfg/settings.json" true; epw "$EPR/p/.claude/settings.local.json" false
F mh_enabled_plugins "$EPR/p"; rc 0; eq "3${EPT}x@m${EPT}false"
rm "$EPR/p/.claude/settings.local.json"; epw "$EPR/cfg/settings.json" false; epw "$EPR/p/.claude/settings.json" true
F mh_enabled_plugins "$EPR/p"; rc 0; eq "2${EPT}x@m${EPT}true"
epw "$EPR/p/.claude/settings.local.json" true; epw "$EPR/managed.json" false; export MARVIN_MANAGED_SETTINGS="$EPR/managed.json"
F mh_enabled_plugins "$EPR/p"; rc 0; eq "9${EPT}x@m${EPT}false"
export MARVIN_MANAGED_SETTINGS="$EPR/none.json"; rm "$EPR/p/.claude/settings.local.json"
printf '{"enabledPlugins":{"x@m":' > "$EPR/p/.claude/settings.json"
F mh_enabled_plugins "$EPR/p"; rc 0; eq "1${EPT}x@m${EPT}false"
rm "$EPR/cfg/settings.json" "$EPR/p/.claude/settings.json"
F mh_enabled_plugins "$EPR/p"; rc 0; eq ""
export CLAUDE_CONFIG_DIR="$cfg0"; unset MARVIN_MANAGED_SETTINGS

# ── mutations: revert one lib line in a copy; the fixture's OUT|RC must then change ────────────────
mutlib() {  # mutlib <name> <exact line> <replacement> <fixture-fn>
  local m="$WORK/lib-$1.sh" orig
  A="$2" B="$3" awk '$0 == ENVIRON["A"] { print ENVIRON["B"]; next } { print }' "$LIB" > "$m"   # ENVIRON: no escape processing
  if cmp -s "$m" "$LIB"; then bad "mutation $1: target line not found — harness is stale"; return; fi
  LIBUSE="$LIB"; "$4"; orig="$OUT|$RC"
  LIBUSE="$m"; "$4"; LIBUSE="$LIB"
  if [ "$OUT|$RC" = "$orig" ]; then bad "mutation $1 survived"; else ok "mutation $1 caught"; fi
}
f_sur()   { J '{"a":"\ud83d\ude80"}' get a; }
f_skip()  { J '{"t":"a\"b","k":"v"}' get k; }
f_win()   { OUT=$(CLAUDE_CODE_AUTO_COMPACT_WINDOW=500000 probe "context_window_ktokens: 300"); RC=0; }
f_deep()  { J "$deep" get "$dpath"; }
f_cmt()   { F mh_fm_value "update_gate: block   # strict" update_gate; }
f_fm45()  { fmval "$WORK/fm45" resource_free_min_pct; }
hd "ML28 frontmatter read capped at 40 lines again — L13 must catch it"
mutlib fmcap 'MH_FM_LINES=200; MH_FM_BYTES=16384' 'MH_FM_LINES=40; MH_FM_BYTES=16384' f_fm45
hd "ML1 surrogate-pair combining removed — J2 must catch it"
mutlib sur '    if (b >= 56320 && b <= 57343) { pos += 6; a = 65536 + (a - 55296) * 1024 + (b - 56320) }' '    b = b' f_sur
hd "ML2 escape skipping in skipped strings broken — J5 must catch it"
mutlib skip '    if (c == "\\") { pos += 2; continue }' '    if (c == "\\") { pos += 1; continue }' f_skip
hd "ML3 frontmatter window no longer first — L3 must catch it"
mutlib win '  if [ -n "$w" ] && [ "$((10#$w))" -gt 0 ]; then MH_WIN=$((10#$w))' '  if false; then :' f_win
f_cwin()  { OUT=$(probe "context_window_ktokens: 300   # note"); RC=0; }
hd "ML6 window read bypasses the comment-stripping reader — L3 must catch it"
mutlib cwin "  w=\$(mh_fm_value \"\$fm\" context_window_ktokens)" "  w=\$(printf '%s\\n' \"\$fm\" | sed -nE 's/^context_window_ktokens:[[:space:]]*([0-9]{1,5})[[:space:]]*\$/\\1/p' | head -n 1)" f_cwin
hd "ML4 depth guard removed — J7 must catch it"
mutlib deep '  if (d > 64) fail()' '  if (d > 100000) fail()' f_deep
hd "ML5 trailing-comment strip removed — L7 must catch it"
mutlib cmt "    | sed -E 's/(^|[[:space:]]+)#.*\$//' \\" '    | cat \' f_cmt
f_fsym()  { fleet "$WORK/f3"; }
f_frole() { printf 'role=admiral\nepic=ABC-12\n' > "$(gdir "$WORK/f4")/marvin-fleet"; fleet "$WORK/f4"; }
f_fepic() { printf 'role=child\nepic=bad key\n' > "$(gdir "$WORK/f1")/marvin-fleet"; fleet "$WORK/f1"; }
f_fpct()  { fprobe "fleet_restart_max_pct: 100"; }
hd "ML7 symlink guard on the fleet marker removed — F3 must catch it"
mutlib fsym '  [ ! -L "$mk" ] && [ -f "$mk" ] || return 0' '  [ -f "$mk" ] || return 0' f_fsym
hd "ML8 role allow-list opened to any value — F4 must catch it"
mutlib frole '    master) MH_FLEET_ROLE=master; MH_FLEET_MODE=$mode; echo master ;;' '    ?*) MH_FLEET_ROLE=$role; echo "$role" ;;' f_frole
f_fnogit() { fleet "$WORK/f5"; }
f_fnomk()  { fleet "$WORK/f2"; }
f_fvar()   { printf 'role=child\nepic=ABC-12\n' > "$(gdir "$WORK/f1")/marvin-fleet"; fleet "$WORK/f1"; }
f_freset() { printf 'role=child\nepic=ABC-12\n' > "$(gdir "$WORK/f1")/marvin-fleet"; fleet "$WORK/f1" "$WORK/f2"; }
hd "ML11 not-a-repo guard returns 1 — F5 rc must catch it"
mutlib fnogit '  gd=$(git -C "$root" rev-parse --git-dir 2>/dev/null) || return 0' '  gd=$(git -C "$root" rev-parse --git-dir 2>/dev/null) || return 1' f_fnogit
hd "ML12 no-marker guard returns 1 — F2 rc must catch it"
mutlib fnomk '  [ ! -L "$mk" ] && [ -f "$mk" ] || return 0' '  [ ! -L "$mk" ] && [ -f "$mk" ] || return 1' f_fnomk
hd "ML13 MH_FLEET_ROLE no longer set for a child — F1 must catch it"
mutlib fvar '      MH_FLEET_ROLE=child; MH_FLEET_MODE=$mode; echo child ;;' '      echo child ;;' f_fvar
hd "ML14 globals no longer reset per call — F2b must catch it"
mutlib freset '  MH_FLEET_ROLE=; MH_FLEET_EPIC=; MH_FLEET_MODE=' '  :' f_freset
f_fmode() { printf 'role=child\nmode = sub\n' > "$(gdir "$WORK/s1")/marvin-fleet"; fmode "$WORK/s1"; }
hd "ML15 mode=sub match loosened (spaces, case) — S1 must catch it"
mutlib fmode "  mode=fleet; printf '%s\\n' \"\$body\" | grep -qx 'mode=sub' && mode=sub" "  mode=fleet; printf '%s\\n' \"\$body\" | grep -qiE 'mode *= *sub' && mode=sub" f_fmode
hd "ML9 epic key shape check removed — F1 must catch it"
mutlib fepic "      if printf '%s' \"\$epic\" | grep -Eq '^[A-Za-z][A-Za-z0-9]*-[0-9]+\$'; then MH_FLEET_EPIC=\$epic; fi" '      MH_FLEET_EPIC=$epic' f_fepic
hd "ML10 restart-percentage upper bound removed — S2 must catch it"
mutlib fpct '  if [ -n "$p" ] && [ "$((10#$p))" -ge 1 ] && [ "$((10#$p))" -le 99 ]; then MH_FLEET_RESTART_PCT=$((10#$p)); fi' '  if [ -n "$p" ] && [ "$((10#$p))" -ge 1 ]; then MH_FLEET_RESTART_PCT=$((10#$p)); fi' f_fpct
f_cpat()  { F mh_compactions "$WORK/c2.jsonl"; }
f_cside() { F mh_compactions "$WORK/c3.jsonl"; }
f_ctail() { F mh_compactions "$WORK/c1.jsonl"; }
f_cm()    { local f="$WORK/cm.jsonl"; : > "$f"; amsg "$f" 900; boundary "$f"; amsg "$f" 700; boundary "$f"; amsg "$f" 150; amsg "$f" 160; F mh_since_compact "$f"; }
f_crc()   { F mh_compactions "$WORK/none.jsonl"; }
hd "ML15 compaction match loses the system type — C2 must catch it"
mutlib cpat "MH_COMPACT_PAT='\"type\":\"system\",\"subtype\":\"compact_boundary\"'" "MH_COMPACT_PAT='\"subtype\":\"compact_boundary\"'" f_cpat
hd "ML16 sidechain compactions counted — C3 must catch it"
mutlib cside "  LC_ALL=C grep -F -- \"\$MH_COMPACT_PAT\" \"\$1\" 2>/dev/null | LC_ALL=C grep -vc '\"isSidechain\":true'" "  LC_ALL=C grep -F -- \"\$MH_COMPACT_PAT\" \"\$1\" 2>/dev/null | LC_ALL=C grep -c ''" f_cside
hd "ML17 compactions read only the 400-line tail — C1 must catch it"
mutlib ctail "  LC_ALL=C grep -F -- \"\$MH_COMPACT_PAT\" \"\$1\" 2>/dev/null | LC_ALL=C grep -vc '\"isSidechain\":true'" "  tail -n 400 -- \"\$1\" | LC_ALL=C grep -F -- \"\$MH_COMPACT_PAT\" 2>/dev/null | LC_ALL=C grep -vc '\"isSidechain\":true'" f_ctail
hd "ML18 since_compact anchors on the FIRST compaction — C4 must catch it"
mutlib clast "  ln=\$(LC_ALL=C grep -nF -- \"\$MH_COMPACT_PAT\" \"\$1\" 2>/dev/null | LC_ALL=C grep -v '\"isSidechain\":true' | tail -n 1 | cut -d: -f1)" "  ln=\$(LC_ALL=C grep -nF -- \"\$MH_COMPACT_PAT\" \"\$1\" 2>/dev/null | LC_ALL=C grep -v '\"isSidechain\":true' | head -n 1 | cut -d: -f1)" f_cm
f_cside2() { local f="$WORK/cs2.jsonl"; : > "$f"; boundary "$f"; amsg "$f" 80; boundary "$f" true; amsg "$f" 90; F mh_since_compact "$f"; }
hd "ML21 since_compact's boundary search counts a sidechain boundary — C4 must catch it"
mutlib csb2 "  ln=\$(LC_ALL=C grep -nF -- \"\$MH_COMPACT_PAT\" \"\$1\" 2>/dev/null | LC_ALL=C grep -v '\"isSidechain\":true' | tail -n 1 | cut -d: -f1)" "  ln=\$(LC_ALL=C grep -nF -- \"\$MH_COMPACT_PAT\" \"\$1\" 2>/dev/null | cat | tail -n 1 | cut -d: -f1)" f_cside2
f_ccap()  { F mh_since_compact "$WORK/c6.jsonl"; }
f_ccapb() { F mh_since_compact "$WORK/c6b.jsonl"; }
hd "ML22 since_compact reads past 400 lines after the boundary — C6 must catch it"
mutlib ccap '  tail -n "+$((ln + 1))" -- "$1" 2>/dev/null | head -n 400 | head -c 8000000 \' '  tail -n "+$((ln + 1))" -- "$1" 2>/dev/null | head -c 8000000 \' f_ccap
hd "ML23 since_compact reads past 8 MB after the boundary — C6 must catch it"
mutlib ccapb '  tail -n "+$((ln + 1))" -- "$1" 2>/dev/null | head -n 400 | head -c 8000000 \' '  tail -n "+$((ln + 1))" -- "$1" 2>/dev/null | head -n 400 \' f_ccapb
hd "ML19 since_compact reports the LAST message's size, not the first's — C4 must catch it"
mutlib cfirst "  | awk \"\$MH_SIZES_AWK\" | awk 'NR == 1 { f = \$0 } END { if (NR) print NR, f }'" "  | awk \"\$MH_SIZES_AWK\" | awk '{ f = \$0 } END { if (NR) print NR, f }'" f_cm
hd "ML20 unreadable file no longer rc 1 — C1 rc must catch it"
mutlib crc '  [ -n "${1:-}" ] && [ -f "$1" ] && [ -r "$1" ] || return 1' '  [ -n "${1:-}" ] && [ -f "$1" ] && [ -r "$1" ] || return 0' f_crc
f_keynl() { isk $'AOS-1\nAOS-2'; }
hd "ML24 a symlinked marker trusted — L12 must catch it"
mutlib mklink '  [ -n "${1:-}" ] && [ ! -L "$f" ] && [ -f "$f" ] || return 1' '  [ -n "${1:-}" ] && [ -f "$f" ] || return 1' f_mklink
hd "ML25 the key rule's single-line guard removed — L9b must catch it"
mutlib keynl "  case \"\${1:-}\" in *\$'\\n'*) return 1 ;; esac" '  :' f_keynl

f_fcap()    { printf 'role=child\n%s\nepic=ABC-12\n' "$pad" > "$(gdir "$WORK/f4c")/marvin-fleet"; fleet "$WORK/f4c"; }
f_fstrict() { printf ' role=child\nepic=ABC-12\n' > "$(gdir "$WORK/f4b")/marvin-fleet"; fleet "$WORK/f4b"; }
hd "ML26 the 4096-byte marker cap removed — F4c must catch it"
mutlib fcap "  body=\$(head -c 4096 -- \"\$mk\" 2>/dev/null | tr -d '\\r')" "  body=\$(cat -- \"\$mk\" 2>/dev/null | tr -d '\\r')" f_fcap
hd "ML27 role= no longer anchored at the line start — F4b must catch it"
mutlib fstrict "  role=\$(printf '%s\\n' \"\$body\" | sed -nE 's/^role=//p' | head -n 1)" "  role=\$(printf '%s\\n' \"\$body\" | sed -nE 's/^ *role=//p' | head -n 1)" f_fstrict

f_ps1() { F mh_prompt_stats "$WORK/up1.jsonl"; }
f_ps2() { F mh_prompt_stats "$WORK/up2.jsonl"; }
f_ps4() { F mh_prompt_stats "$WORK/ps4.jsonl"; }
f_ps5() { F mh_prompt_stats "$WORK/ps5.jsonl"; }
f_pt()  { F ptyped '{"prompt":"<system-reminder>\nThe session finished.\n</system-reminder>"}'; }
hd "ML29 a line's type taken from any type token, not the first — PS5 must catch it"
mutlib psfirst 'substr(t, 1, 8) == "\"type\":\"" { if (ft == "") ft = t; next }' 'substr(t, 1, 8) == "\"type\":\"" { if (ft == "" || t == "\"type\":\"user\"") ft = t; next }' f_ps5
hd "ML30 a boundary token anywhere in the line counts — PS5 must catch it"
mutlib psbound 't == cpat { if (ft == "") ft = t; next }' 't == cpat { ft = t; next }' f_ps5
hd "ML31 turnOrigin ignored — PS4 must catch it"
mutlib psorigin 'substr(t, 1, 14) == "\"turnOrigin\":\"" { if (!hto) { hto = 1; to = substr(t, 15, length(t) - 15) }; next }' 'substr(t, 1, 14) == "\"turnOrigin\":\"" { next }' f_ps4
hd "ML32 origin.kind ignored — PS4 must catch it"
mutlib pskind 'substr(t, 1, 18) == "\"origin\":{\"kind\":\"" { if (!hok) { hok = 1; ok = substr(t, 19, length(t) - 19) }; next }' 'substr(t, 1, 18) == "\"origin\":{\"kind\":\"" { next }' f_ps4
hd "ML33 bash input/output counted as typed — PS4 must catch it"
mutlib psbash '  else if (substr(m, 1, 6) == "<bash-") bash = 1' '  else if (0) bash = 1' f_ps4
hd "ML34 tool_result lines no longer dropped — PS1 must catch it"
mutlib pstres "  | LC_ALL=C grep -avF -- '\"type\":\"tool_result\"' 2>/dev/null \\" '  | cat \' f_ps1
hd "ML35 the prefilter drops boundary lines — PS2 must catch it"
mutlib psprefilter "  LC_ALL=C grep -aF -e '\"type\":\"user\"' -e '\"subtype\":\"compact_boundary\"' -- \"\$1\" 2>/dev/null \\" "  LC_ALL=C grep -aF -e '\"type\":\"user\"' -- \"\$1\" 2>/dev/null \\" f_ps2
hd "ML36 since not reset at a boundary — PS2 must catch it"
mutlib pssince '  if (ft == cpat) { nc++; since = 0; return }' '  if (ft == cpat) { nc++; return }' f_ps2
hd "ML37 a reminder-only prompt taken as typed — PT1 must catch it"
mutlib ptrem '          if (r && s == "") exit 1' '          if (0) exit 1' f_pt

f_proot() { PR 'C:\wp\src' '{}'; }
hd "ML38 a drive-letter root candidate dropped again — L8b must catch it"
mutlib proot '    case "$b" in [A-Za-z]:|[A-Za-z]:[\\/]*) b=$(mh_path "$b") ;; esac   # a Windows spelling (AOS-428)' '    :' f_proot
f_dl_slash() { docsloc $'docs_location: docs//kit'; }
f_dl_chars() { docsloc $'docs_location: doc`s'; }
hd "ML39 mh_docs_loc lets a slash form through — docs-loc-double-slash must catch it"
mutlib dlslash "    ''|-*|/*|*/|*//*|.|./*|*/.|*/./*|..|../*|*/..|*/../*) v=.docs ;;" "    '') v=.docs ;;" f_dl_slash
f_dl_dash() { docsloc $'docs_location: -delete'; }
f_dl_dot()  { docsloc $'docs_location: x/./y'; }
hd "ML39b mh_docs_loc lets a leading dash through — docs-loc-leading-dash must catch it"
mutlib dldash "    ''|-*|/*|*/|*//*|.|./*|*/.|*/./*|..|../*|*/..|*/../*) v=.docs ;;" "    ''|/*|*/|*//*|.|./*|*/.|*/./*|..|../*|*/..|*/../*) v=.docs ;;" f_dl_dash
hd "ML39c mh_docs_loc lets a . segment through — docs-loc-dot-segment must catch it"
mutlib dldot "    ''|-*|/*|*/|*//*|.|./*|*/.|*/./*|..|../*|*/..|*/../*) v=.docs ;;" "    ''|-*|/*|*/|*//*|..|../*|*/..|*/../*) v=.docs ;;" f_dl_dot
f_dl_rsv()  { docsloc $'docs_location: .Marvin/Runs'; }
hd "ML40b mh_docs_loc accepts a reserved first segment — docs-loc-reserved-case must catch it"
mutlib dlrsv "  case \"\$(printf '%s' \"\${v%%/*}\" | LC_ALL=C tr 'A-Z' 'a-z')\" in .marvin|.claude|.git) v=.docs ;; esac   # reserved roots" '  :' f_dl_rsv
hd "ML40c mh_docs_loc reserved check case-sensitive — docs-loc-reserved-case must catch it"
mutlib dlrsvcase "  case \"\$(printf '%s' \"\${v%%/*}\" | LC_ALL=C tr 'A-Z' 'a-z')\" in .marvin|.claude|.git) v=.docs ;; esac   # reserved roots" '  case "${v%%/*}" in .marvin|.claude|.git) v=.docs ;; esac' f_dl_rsv
hd "ML40 mh_docs_loc skips the character rule — docs-loc-bad-chars must catch it"
mutlib dlchars "    *) LC_ALL=C grep -Eqx '[A-Za-z0-9._/@+-]+' <<<\"\$v\" || v=.docs ;;" "    *) : ;;" f_dl_chars

# plain-language measure (AOS-437): every guard and boundary of MH_PROSE_AWK, U5 and mh_plain_on
f_pl_skips()   { F mh_prose_long "$PL_SKIPS"; }
f_pl_callout() { F mh_prose_long "$PL_CALLOUT"; }
f_pl_bound()   { F mh_prose_long "$PL_BOUND"; }
f_pl_bullets() { F mh_prose_long "$PL_BULLETS"; }
f_pl_wrap()    { F mh_prose_long "$PL_WRAP"; }
f_pl_crlf()    { F mh_prose_long "$PL_CRLF"; }
f_pl_quote()   { F mh_prose_long "$PL_QUOTE"; }
f_pl_de()      { F mh_prose_long "$PL_DE"; }
f_pl_fw()      { F mh_prose_long "$PL_FW"; }
f_pl_closer()  { F mh_prose_long "$PL_CLOSER"; }
f_pl_punct()   { F mh_prose_long "$PL_PUNCT"; }
f_pl_lim()     { F mh_prose_long "$(ws 20)." x; }
f_pp_five()    { F mh_prose_long_para "$PP_FIVE"; }
f_pp_list()    { F mh_prose_long_para "$PP_LIST"; }
f_pp_jp()      { F mh_prose_long_para "$PL_JPPARA"; }
f_ug_one()     { F mh_ug_ids "$(ws 30). $(ws 30)."; }
f_ug_para()    { F mh_ug_ids "$PP_SIX"; }
f_po_off()     { F mh_plain_on $'plain_language: off'; }
hd "ML41 fences no longer skipped — prose-long-skips must catch it"
mutlib plfence '  if (l ~ /^[ \t]*(```|~~~)/) { fp(); fence = !fence; return }' '  if (0) { fp(); fence = !fence; return }' f_pl_skips
hd "ML42 fence body measured — prose-long-skips must catch it"
mutlib plinfence '  if (fence) return' '  if (0) return' f_pl_skips
hd "ML43 a fence no longer ends the paragraph — prose-long-boundaries must catch it"
mutlib plfencebd '  if (l ~ /^[ \t]*(```|~~~)/) { fp(); fence = !fence; return }' '  if (l ~ /^[ \t]*(```|~~~)/) { fence = !fence; return }' f_pl_bound
hd "ML44 inline code measured — prose-long-skips must catch it"
mutlib plcode '  if (index(l, "`")) gsub(/`[^`]*`/, "", l)' '  l = l' f_pl_skips
hd "ML45 headings measured — prose-long-skips must catch it"
mutlib plhead '  if (l ~ /^[ \t]*$/ || l ~ /^[ \t]*(#+([ \t]|$)|\|)/) { fp(); return }' '  if (l ~ /^[ \t]*$/ || l ~ /^[ \t]*\|/) { fp(); return }' f_pl_skips
hd "ML46 table rows measured — prose-long-skips must catch it"
mutlib pltable '  if (l ~ /^[ \t]*$/ || l ~ /^[ \t]*(#+([ \t]|$)|\|)/) { fp(); return }' '  if (l ~ /^[ \t]*$/ || l ~ /^[ \t]*#+([ \t]|$)/) { fp(); return }' f_pl_skips
hd "ML47 blank lines, headings and table rows no longer boundaries — prose-long-boundaries must catch it"
mutlib plskipbd '  if (l ~ /^[ \t]*$/ || l ~ /^[ \t]*(#+([ \t]|$)|\|)/) { fp(); return }' '  if (l ~ /^[ \t]*$/ || l ~ /^[ \t]*(#+([ \t]|$)|\|)/) return' f_pl_bound
hd "ML48 URLs counted — prose-long-skips must catch it"
mutlib plurl '  if (index(l, "://")) l = us(l)' '  l = l' f_pl_skips
hd "ML49 a table row inside a callout measured — prose-long-skips must catch it"
mutlib plcotable '    if (l ~ /^\|/) return' '    l = l' f_pl_skips
hd "ML50 a callout's list marker kept, so its label counts — prose-long-callout must catch it"
mutlib plcolist '    sub(/^([-*+]|[0-9]+[.)])[ \t]+/, "", l)' '    l = l' f_pl_callout
hd "ML51 a callout's bold label counted — prose-long-callout must catch it"
mutlib pllabel '    sub(/^\*\*[^*]+\*\*:?[ \t]*/, "", l) }' '    l = l }' f_pl_callout
hd "ML52 a callout line no longer a boundary — prose-long-boundaries must catch it"
mutlib plcobd '  if (l ~ /^[ \t]*>/) { fp(); sub(/^[ \t]*(>[ \t]*)+/, "", l)' '  if (l ~ /^[ \t]*>/) { sub(/^[ \t]*(>[ \t]*)+/, "", l)' f_pl_bound
hd "ML53 a list item no longer a boundary — prose-long-bullets-split must catch it"
mutlib pllistbd '  else if (l ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/) { fp()' '  else if (l ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/) { x = 0' f_pl_bullets
hd "ML54 a list item ends the sentence but not the paragraph — prose-para-list-split must catch it"
mutlib pllistpara '  else if (l ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/) { fp()' '  else if (l ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/) { fs()' f_pp_list
hd "ML55 a plain line break ends the sentence — prose-long-hard-wrap must catch it"
mutlib plwrap '  for (i = 1; i <= n; i++) tok(T[i]) }' '  for (i = 1; i <= n; i++) tok(T[i]); fs() }' f_pl_wrap
hd "ML56 the trailing CR kept — prose-long-crlf must catch it"
# An awk that reads its input in text mode (Git Bash's) drops each CR before a LF itself, so keeping it in the
# lib changes nothing there: an equivalent mutant, skipped only where this awk is seen to do that (AOS-227).
if [ "$(printf 'a\r\n' | LC_ALL=C awk '{ print length($0) }')" = 1 ]; then ok "skipped: this awk drops a CR before a LF itself, so the mutant is equivalent here"
else mutlib plcr '  sub(/\r$/, "", l)' '  l = l' f_pl_crlf; fi
hd "ML57 . ! ? no longer end a sentence — prose-long-non-english must catch it"
mutlib plend '  if (e ~ /[.!?]$/) fs()' '  if (0) fs()' f_pl_de
hd "ML58 。！？ no longer end a sentence — prose-long-fullwidth-enders must catch it"
mutlib plendfw '  else if (e ~ /(\343\200\202|\357\274\201|\357\274\237)$/) fs() }' '  else if (0) fs() }' f_pl_fw
hd "ML59 a closing ) or ** after the full stop hides it — prose-long-closer must catch it"
mutlib plcloser "  for (j = length(t); j > 0 && index(\"])\\\"'*_\", substr(t, j, 1)); j--) ; e = substr(t, 1, j)" '  e = t' f_pl_closer
hd "ML60 punctuation-only tokens counted as words — prose-long-punct-not-word must catch it"
mutlib plword '  if (t ~ /[A-Za-z0-9\200-\377]/) {' '  if (1) {' f_pl_punct
hd "ML61 a „…“ quotation counted word by word — prose-long-quote-one-word must catch it"
mutlib plqde '  if (index(l, "\342\200\236")) l = qs(l, "\342\200\236", "\342\200\234", "\342\200\235")' '  l = l' f_pl_quote
hd "ML62 a “…” quotation counted word by word — prose-long-quote-one-word must catch it"
mutlib plqen '  if (index(l, "\342\200\234")) l = qs(l, "\342\200\234", "\342\200\235", "")' '  l = l' f_pl_quote
hd "ML63 a «…» quotation counted word by word — prose-long-quote-one-word must catch it"
mutlib plqfr '  if (index(l, "\302\253")) l = qs(l, "\302\253", "\302\273", "")' '  l = l' f_pl_quote
hd "ML64 a \"…\" quotation counted word by word — prose-long-quote-one-word must catch it"
mutlib plqascii '  if (index(l, "\"")) gsub(/"[^"]*"/, "Q", l)' '  l = l' f_pl_quote
hd "ML65 no-space sentences (CJK) counted — prose-para-cjk-skipped must catch it"
mutlib plcjk '  if (sw && !(sc > 60 && sw < 4)) { pc++; if (mode == "long" && sw > lim) print sl "\t" sw }' '  if (sw) { pc++; if (mode == "long" && sw > lim) print sl "\t" sw }' f_pp_jp
hd "ML66 a sentence of exactly the limit flagged — prose-long-quote-one-word must catch it"
mutlib plgt '  if (sw && !(sc > 60 && sw < 4)) { pc++; if (mode == "long" && sw > lim) print sl "\t" sw }' '  if (sw && !(sc > 60 && sw < 4)) { pc++; if (mode == "long" && sw >= lim) print sl "\t" sw }' f_pl_quote
hd "ML67 a paragraph of exactly the limit flagged — prose-para-6 must catch it"
mutlib ppgt '  fs(); if (mode == "para" && pc > lim) print pl "\t" pc' '  fs(); if (mode == "para" && pc >= lim) print pl "\t" pc' f_pp_five
hd "ML68 a non-numeric limit taken as 0 — prose-long-limit-arg must catch it"
mutlib pllim 'BEGIN { if (lim !~ /^[0-9]+$/ || lim + 0 < 1) lim = (mode == "para") ? 5 : 25' 'BEGIN { if (lim == "") lim = (mode == "para") ? 5 : 25' f_pl_lim
hd "ML69 U5 on two long sentences (threshold back to 2) — ug-u5 must catch it"
mutlib ugone "  case \"\$l\" in *\$'\\n'*\$'\\n'*) echo U5 ;;" "  case \"\$l\" in *\$'\\n'*) echo U5 ;;" f_ug_one
hd "ML70 U5 ignores a long paragraph — ug-u5 must catch it"
mutlib ugpara '    *) [ -z "$(mh_prose_long_para "${1:-}")" ] || echo U5 ;; esac' '    *) : ;; esac' f_ug_para
hd "ML71 plain_language: off no longer read — plain-on must catch it"
mutlib plainon 'mh_plain_on() { [ "$(mh_mode "${1:-}" plain_language "ste off" ste)" != off ]; }' 'mh_plain_on() { return 0; }' f_po_off
# fix round 1 (AOS-437 review): URL end, Hungarian „…”, inner 。！？, the YAML header
f_pl_url()     { F mh_prose_long "$PL_URL"; }
f_pl_jpmix()   { F mh_prose_long "$PL_JPMIX"; }
f_pl_yaml()    { F mh_prose_long "$PL_YAML"; }
f_pl_yopen()   { F mh_prose_long "$PL_YAML_OPEN"; }
hd "ML72 a URL swallows the full stop and the link's ) — prose-long-url-end must catch it"
mutlib plurlend '    while (e <= n && !index(USTOP, C[e])) { if (!index(UPUN, C[e])) x = e; e++ }' '    while (e <= n && !index(USTOP, C[e])) { x = e; e++ }' f_pl_url
hd "ML73 „…” (Hungarian, Polish) no longer closes — prose-long-quote-one-word must catch it"
mutlib plqhu '  if (index(l, "\342\200\236")) l = qs(l, "\342\200\236", "\342\200\234", "\342\200\235")' '  if (index(l, "\342\200\236")) l = qs(l, "\342\200\236", "\342\200\234", "")' f_pl_quote
hd "ML74 。！？ inside a token no longer end a sentence — prose-long-cjk-inner-enders must catch it"
mutlib pljpsplit '  if (l ~ /\343\200\202|\357\274\201|\357\274\237/) gsub(/\343\200\202|\357\274\201|\357\274\237/, "& ", l)' '  l = l' f_pl_jpmix
hd "ML75 the YAML header measured — prose-long-yaml-header must catch it"
mutlib plyaml '  if (NR == 1 && l == "---") { yh = 1; next }' '  if (0) { yh = 1; next }' f_pl_yaml
hd "ML76 the YAML header never closes, so it is replayed — prose-long-yaml-header must catch it"
mutlib plyclose '  if (yh) { if (l == "---") { yh = 0; split("", H) } else H[NR] = l; next }' '  if (yh) { H[NR] = l; next }' f_pl_yaml
hd "ML77 an unclosed header swallows the text — prose-long-yaml-unclosed must catch it"
mutlib plyopen 'END { if (yh) for (LN = 2; LN <= NR; LN++) line(H[LN])' 'END { if (0) for (LN = 2; LN <= NR; LN++) line(H[LN])' f_pl_yopen
# security fix (AOS-437): linear per-line work, the 4096-byte line cap, U5 skipped on request
f_t_urls()  { tmd mh_prose_long "$PT_URLS"; if fast 1; then OUT=fast; else OUT=slow; fi; RC=0; }
f_t_close() { tmd mh_prose_long "$PT_CLOSE"; if fast 1; then OUT=fast; else OUT=slow; fi; RC=0; }
f_t_qopen() { tmd mh_prose_long "$PT_QLINES"; if fast 1; then OUT=fast; else OUT=slow; fi; RC=0; }
f_pl_cap()  { F mh_prose_long "x$PL_CAP4096"; }
f_pl_qmin() { F mh_prose_long "$(ws 20) „a” $(ws 10) “b”."; }
f_ug_nou5() { F mh_ug_ids "$(ws 30). $(ws 30). $(ws 30)." nou5; }
f_each_cap() { each "$EJ" e n; RC=0; }
f_each_stop() { each '{"t":{"e":[{"o":"a","n":"x"},{"o":"b"},{"n":"never"}]}}' t.e n; RC=0; }
hd "ML84 mh_each past 64 elements — each-cap-64 must catch it"
mutlib eachcap '    for (i = 0; i < 64 && ch(pos) == "{" && eobj(d + 1); i++) { ws(); c = ch(pos); pos++; if (c != ",") exit 0; ws() }' '    for (i = 0; i < 1000 && ch(pos) == "{" && eobj(d + 1); i++) { ws(); c = ch(pos); pos++; if (c != ",") exit 0; ws() }' f_each_cap
hd "ML85 mh_each goes on past an element without the key — each-basic must catch it"
mutlib eachstop '    for (i = 0; i < 64 && ch(pos) == "{" && eobj(d + 1); i++) { ws(); c = ch(pos); pos++; if (c != ",") exit 0; ws() }' '    for (i = 0; i < 64 && ch(pos) == "{"; i++) { eobj(d + 1); ws(); c = ch(pos); pos++; if (c != ",") exit 0; ws() }' f_each_stop
# ML78-ML80: the rescanning regex is slow only in some awks; Git Bash's runs it fast, so the mutant cannot be
# told apart there. The Linux and macOS jobs run them (AOS-227).
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) RESCAN_SKIP=1 ;; *) RESCAN_SKIP=0 ;; esac
slowmut() { if [ "$RESCAN_SKIP" = 1 ]; then ok "skipped: Git Bash's awk runs the rescanning regex fast, so the slow mutant looks the same"; else mutlib "$@"; fi; }
hd "ML78 the URL strip back to the rescanning regex — prose-time-url-lines must catch it (slow)"
slowmut plurllin '  if (index(l, "://")) l = us(l)' '  if (index(l, "://")) gsub(/[A-Za-z][A-Za-z0-9+.-]*:\/\/[^] \t()<>]*[^] \t()<>.,;:!?]/, "", l)' f_t_urls
hd "ML79 the closer strip back to the rescanning regex — prose-time-closers must catch it (slow)"
slowmut plcloselin "  for (j = length(t); j > 0 && index(\"])\\\"'*_\", substr(t, j, 1)); j--) ; e = substr(t, 1, j)" "  e = t; sub(/[])\"'*_]+\$/, \"\", e)" f_t_close
hd "ML80 the “…” strip back to the rescanning regex — prose-time-quote-lines must catch it (slow)"
slowmut plqlin '  if (index(l, "\342\200\234")) l = qs(l, "\342\200\234", "\342\200\235", "")' '  if (index(l, "\342\200\234")) gsub(/\342\200\234([^\342]|\342[^\200]|\342\200[^\235])*\342\200\235/, "Q", l)' f_t_qopen
hd "ML81 a line over 4096 bytes measured — prose-long-line-cap must catch it"
mutlib plcap '  if (length(l) > 4096) { fp(); return }' '  l = l' f_pl_cap
hd "ML82 a quotation closed at the later of its two closers — prose-quote-first-closer must catch it"
mutlib plqmin '    if (!a || (b && b < a)) a = b' '    if (!a) a = b' f_pl_qmin
hd "ML83 nou5 ignored, U5 computed anyway — ug-nou5 must catch it"
mutlib ugnou5 '  [ "${2:-}" = nou5 ] && return 0' '  :' f_ug_nou5

printf '\n----\ntest-hook-lib: %d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
