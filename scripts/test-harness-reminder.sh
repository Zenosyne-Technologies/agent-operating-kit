#!/usr/bin/env bash
# test-harness-reminder.sh — behavioural tests for scripts/marvin-harness-reminder.sh (v0.51.0).
# Pins the cadence (default 10, 3–50, off, loose values; typed prompts only, ruling R6), the prompt counted
# exactly once, the first prompt after a compaction (a synthetic one included), format drift (U1–U3 and U5,
# never U4, never with update_gate off; U5 never with plain_language: off), spoofed tool-input JSON, Marvin-only and sub-agent silence,
# linked-worktree roots, an unreadable transcript, a 120 MB transcript and a 100 MB tool-result line inside
# 3 s and a 100 MB typed line inside the timeout,
# a digest with JSON-special bytes, valid JSON, constant text (nothing echoed) and exit 0.
set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
HOOK="$SCRIPT_DIR/marvin-harness-reminder.sh"
DIGEST="$SCRIPT_DIR/../hooks/harness-digest.txt"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/marvin-hrtest.XXXXXX") || { echo "FATAL: mktemp" >&2; exit 2; }
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_CONFIG_DIR="$WORK/cfg"

PASSED=0; FAILED=0; CURRENT=""; OUT=""; RC=0
hd()  { CURRENT="$1"; printf '\n== %s\n' "$1"; }
ok()  { PASSED=$((PASSED+1)); printf '   ok    %s\n' "$1"; }
bad() { FAILED=$((FAILED+1)); printf '   FAIL  [%s] %s\n' "$CURRENT" "$1"; }
assert_rc0()   { if [ "$RC" = 0 ]; then ok "exit 0"; else bad "exit $RC, want 0"; fi; }
assert_out()   { if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then ok "out has: $1"; else bad "out lacks: $1"; fi; }
assert_no()    { if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then bad "out must not have: $1"; else ok "out free of: $1"; fi; }
assert_empty() { if [ -z "$OUT" ]; then ok "no output"; else bad "expected no output, got: $(printf '%s' "$OUT" | head -c 160)"; fi; }
assert_json()  { if printf '%s' "$OUT" | python3 -c 'import json,sys; json.load(sys.stdin)' 2>/dev/null; then ok "valid JSON"; else bad "not valid JSON"; fi; }
assert_reason() { assert_rc0; assert_json; assert_out "<marvin-harness reason=\\\"$1\\\">"; assert_out "</marvin-harness>"; }

pyjson() { python3 -c 'import json,sys; print(json.dumps(sys.argv[1], ensure_ascii=False), end="")' "$1"; }
mk_project() {  # mk_project <dir> [frontmatter lines…]
  local d="$1"; shift
  rm -rf "$d"; mkdir -p "$d/.marvin"
  { printf -- '---\nkit_version: 0.51.0\n'; local l; for l in "$@"; do printf '%s\n' "$l"; done; printf -- '---\nFacts.\n'; } > "$d/.marvin/PROJECT-INFO.md"
}
T="$WORK/t.jsonl"
# mk_t <prior-prompts> [last-assistant-text] — N real prompts, each answered; the last reply is <text>.
mk_t() {
  local n="$1" q i; q=$(pyjson "${2:-fine}"); : > "$T"
  for ((i = 1; i <= n; i++)); do
    printf '{"type":"user","message":{"role":"user","content":"prompt %d"}}\n' "$i" >> "$T"
    printf '{"type":"assistant","message":{"id":"msg_%d","content":[{"type":"text","text":%s}]}}\n' "$i" "$q" >> "$T"
  done
}
add_compact() { printf '{"type":"system","subtype":"compact_boundary","isSidechain":false}\n{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"summary"}}\n' >> "$T"; }
ups_in() { printf '{"session_id":"s","transcript_path":"%s","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"CANARYPROMPT"}' "${2-$T}" "$1"; }
run() { OUT=$(printf '%s' "$3" | CLAUDE_PROJECT_DIR="$2" bash "$1" 2>&1); RC=$?; }   # run <hook> <project> <stdin>
go()  { run "$HOOK" "$1" "$(ups_in "$1")"; }
gop() { run "$HOOK" "$1" "$(ups_in "$1" | sed "s|\"prompt\":\"CANARYPROMPT\"|\"prompt\":$2|")"; }   # gop <project> <prompt as a JSON string>
# syn <origin> <content> — one synthetic user-role line (fields after message, as real transcripts write them)
syn() { printf '{"parentUuid":"p","isSidechain":false,"type":"user","message":{"role":"user","content":%s},"uuid":"u","turnOrigin":"%s"}\n' "$2" "$1" >> "$T"; }

P="$WORK/p"; mk_project "$P"
hd "R0 the digest file"
[ "$(wc -c < "$DIGEST")" -le 1500 ] && ok "digest ≤ 1500 bytes" || bad "digest over 1500 bytes"
grep -Fq '<!-- user-update-rules:begin -->' "$DIGEST" && ok "rules begin marker" || bad "no rules begin marker"
awk '/user-update-rules:begin/{f=1;next}/user-update-rules:end/{f=0}f' "$DIGEST" | cmp -s - "$SCRIPT_DIR/../hooks/user-update-rules.txt" && ok "rules embedded verbatim" || bad "rules block differs from user-update-rules.txt"

hd "R1 cadence, default N = 10 — this prompt counts once"
mk_t 9; go "$P"; assert_reason cadence
mk_t 8; go "$P"; assert_empty; assert_rc0
mk_t 19; go "$P"; assert_reason cadence
mk_t 0; go "$P"; assert_empty

hd "R2 harness_reminder values"
P3="$WORK/p3"; mk_project "$P3" "harness_reminder: 3"; mk_t 2; go "$P3"; assert_reason cadence; mk_t 1; go "$P3"; assert_empty
PO="$WORK/po"; mk_project "$PO" "harness_reminder: off"; mk_t 9; go "$PO"; assert_empty
mk_t 9; add_compact; go "$PO"; assert_empty
for v in 1 99 x 2 51 "" 0; do
  PV="$WORK/pv"; mk_project "$PV" "harness_reminder: $v"; mk_t 9; go "$PV"; assert_reason cadence; mk_t 8; go "$PV"; assert_empty
done
for v in '"10"' '10 # every ten' '"3"' "'3'"; do
  PV="$WORK/pv"; mk_project "$PV" "harness_reminder: $v"; n=9; case "$v" in *3*) n=2 ;; esac
  mk_t "$n"; go "$PV"; assert_reason cadence
  mk_t "$((n - 1))"; go "$PV"; assert_empty
done
PV="$WORK/pv"; mk_project "$PV" "harness_reminder:  off  "; mk_t 9; go "$PV"; assert_empty
mk_project "$PV" "harness_reminder:   off # quiet"; mk_t 9; go "$PV"; assert_empty
mk_project "$PV" "harness_reminder: 50"; mk_t 49; go "$PV"; assert_reason cadence; mk_t 9; go "$PV"; assert_empty

hd "R3 first prompt after a compaction, then silence"
mk_t 3; add_compact; go "$P"; assert_reason compaction
mk_t 3; add_compact; printf '{"type":"user","message":{"role":"user","content":"after"}}\n{"type":"assistant","message":{"id":"m","content":[{"type":"text","text":"ok"}]}}\n' >> "$T"; go "$P"; assert_empty
mk_t 0; go "$P"; assert_empty   # a fresh session is no compaction
mk_t 8; add_compact; go "$P"; assert_reason compaction   # compaction wins over cadence (P = 9 + 1)
assert_no 'reason=\"cadence\"'
mk_t 3 "<details>x</details>"; add_compact; go "$P"; assert_reason compaction   # compaction wins over drift
assert_no 'reason=\"drift\"'

hd "R4 format drift"
mk_t 2 "Done.
<details><summary>log</summary>x</details>"; go "$P"; assert_reason drift
mk_t 2 "🚀 shipped"; go "$P"; assert_reason drift
mk_t 2 '> **❌ AOS-13 blocked**
> - **What**: rows drop.
> - **Impact**: waits.
> - **Fix**: rebuild.
> - **Needs you?**: no.

**Next**

- fix'; go "$P"; assert_reason drift
mk_t 2 '| item | result | where |
|---|---|---|
| AOS-12 | ✅ merged | AOS-12 |'; go "$P"; assert_empty   # U4 alone is no drift
mk_t 2 "all good"; go "$P"; assert_empty
mk_t 9 "<details>x</details>"; go "$P"; assert_reason drift   # one block only, drift beats cadence
PU="$WORK/pu"; mk_project "$PU" "update_gate: off"; mk_t 2 "<details>x</details>"; go "$PU"; assert_empty
mk_t 9 "<details>x</details>"; go "$PU"; assert_reason cadence
PB="$WORK/pb"; mk_project "$PB" "update_gate: block"; mk_t 2 "<details>x</details>"; go "$PB"; assert_reason drift

hd "R4b format drift counts U5 (long prose, v0.52.0) — unless update_gate or plain_language is off"
longs() { local i s=""; for ((i = 0; i < ${1:-26}; i++)); do s="$s alpha"; done; printf '%s.' "${s# }"; }
U5TWO="$(longs 26) $(longs 27) $(longs 28)"   # three long sentences: the threshold
mk_t 2 "$U5TWO"; go "$P"; assert_reason drift   # drift-u5
mk_t 2 'Alpha one. Alpha two. Alpha three. Alpha four. Alpha five. Alpha six.'; go "$P"; assert_reason drift   # a six-sentence paragraph
mk_t 2 "$(longs 26)"; go "$P"; assert_empty   # one long sentence is below the threshold
mk_t 2 "$(longs 26) $(longs 27)"; go "$P"; assert_empty   # two are below it too (calibrated 3, AOS-438)
mk_t 9 "$U5TWO"; go "$P"; assert_reason drift; assert_no 'reason=\"cadence\"'   # drift beats cadence
mk_t 2 "| item | note |
|---|---|
| AOS-12 | $U5TWO |"; go "$P"; assert_empty   # a table row is not measured
PUG="$WORK/pug"; mk_project "$PUG" "update_gate: off"; mk_t 2 "$U5TWO"; go "$PUG"; assert_empty   # drift-u5-update-gate-off
PPL="$WORK/ppl"; mk_project "$PPL" "plain_language: off"; mk_t 2 "$U5TWO"; go "$PPL"; assert_empty   # drift-u5-plain-off
mk_t 2 "<details>x</details> $U5TWO"; go "$PPL"; assert_reason drift   # U1 still drifts with plain_language: off
mk_t 9 "$U5TWO"; go "$PPL"; assert_reason cadence   # plain off: the cadence still fires
PPS="$WORK/pps"; mk_project "$PPS" "plain_language: ste"; mk_t 2 "$U5TWO"; go "$PPS"; assert_reason drift
mk_t 3 "$U5TWO"; add_compact; go "$P"; assert_reason compaction   # compaction wins over U5 drift

hd "R5 scope: non-Marvin, sub-agent, other events, unreadable transcript"
mkdir -p "$WORK/plain"; mk_t 9; go "$WORK/plain"; assert_empty; assert_rc0
mk_t 9; run "$HOOK" "$P" "{\"agent_id\":\"a\",$(ups_in "$P" | cut -c2-)"; assert_empty; assert_rc0
mk_t 9; run "$HOOK" "$P" "$(ups_in "$P" | sed 's/UserPromptSubmit/Stop/')"; assert_empty
run "$HOOK" "$P" "$(ups_in "$P" "$WORK/missing.jsonl")"; assert_empty; assert_rc0
run "$HOOK" "$P" "$(ups_in "$P" "")"; assert_empty; assert_rc0
mk_t 9; chmod 000 "$T"; run "$HOOK" "$P" "$(ups_in "$P")"; chmod 644 "$T"
if [ "$(id -u)" = 0 ]; then ok "unreadable file (skipped as root)"; else assert_empty; assert_rc0; fi
run "$HOOK" "$P" ""; assert_empty; assert_rc0
run "$HOOK" "$P" "not json"; assert_empty; assert_rc0

hd "R6 a linked worktree with .marvin/ still gets the reminder"
if command -v git >/dev/null 2>&1; then
  M="$WORK/main"; mk_project "$M"; git -C "$M" init -q 2>/dev/null; git -C "$M" -c user.email=t@t -c user.name=t add -A >/dev/null 2>&1
  git -C "$M" -c user.email=t@t -c user.name=t commit -qm i >/dev/null 2>&1
  git -C "$M" worktree add -q "$WORK/wt" -b wtb >/dev/null 2>&1
  ls "$WORK/wt/.marvin" >/dev/null 2>&1 && ok "worktree has .marvin" || bad "worktree fixture lacks .marvin"
  mk_t 9; go "$WORK/wt"; assert_reason cadence
else ok "git absent — skipped"; fi

hd "R7 constant text — nothing echoed; output is valid JSON"
{ printf '{"type":"user","message":{"role":"user","content":"CANARYTRANSCRIPT"}}\n'
  printf '{"type":"assistant","message":{"id":"m","content":[{"type":"text","text":"CANARYREPLY <details>"}]}}\n'; } > "$T"
for i in 1 2 3 4 5 6 7 8; do printf '{"type":"user","message":{"role":"user","content":"x"}}\n' >> "$T"; done
go "$P"; assert_reason drift; assert_no CANARYPROMPT; assert_no CANARYTRANSCRIPT; assert_no CANARYREPLY
printf '%s' "$OUT" | python3 -c 'import json,sys; c=json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"]; sys.exit(0 if c == "<marvin-harness reason=\"drift\">\n" + open(sys.argv[1]).read() + "</marvin-harness>" else 1)' "$DIGEST" \
  && ok "context = marker + digest verbatim" || bad "context differs from the digest"
assert_out '"hookEventName":"UserPromptSubmit"'

hd "R8 R6: the cadence counts typed prompts only; a compaction still rides a synthetic first turn"
mk_t 8; syn task_notification '"<task-notification>\n<task-id>a</task-id>\n</task-notification>"'; go "$P"; assert_empty   # typed 8 + this = 9
mk_t 9; syn task_notification '"<task-notification>x</task-notification>"'; syn host_synthetic '"<system-reminder>\nThe session finished.\n</system-reminder>"'; syn peer '"hi"'
go "$P"; assert_reason cadence   # typed 9 + this = 10, the synthetic lines between do not count
mk_t 9; gop "$P" '"<task-notification>\n<task-id>a</task-id>\n</task-notification>"'; assert_empty   # a synthetic current prompt never fires the cadence
mk_t 9; gop "$P" '"<system-reminder>\nThe session finished.\n</system-reminder>"'; assert_empty
mk_t 9; gop "$P" '"<system-reminder>\nThe session finished.\n</system-reminder>\n\nfix the bug"'; assert_reason cadence   # typed text after a reminder is typed
mk_t 8; syn human '[{"type":"text","text":"<system-reminder>x</system-reminder>"},{"type":"text","text":"typed"}]'; go "$P"; assert_reason cadence
mk_t 8; syn human '"<bash-input>ls</bash-input>"'; go "$P"; assert_empty
mk_t 3; add_compact; gop "$P" '"<task-notification>x</task-notification>"'; assert_reason compaction   # the first turn after a compaction, synthetic
mk_t 3; add_compact; syn task_notification '"<task-notification>x</task-notification>"'; go "$P"; assert_empty   # that turn already went by

hd "R9 raw JSON in a tool input is neither a prompt nor a compaction"
mk_t 8; printf '{"parentUuid":"p","isSidechain":false,"message":{"role":"assistant","content":[{"type":"tool_use","id":"t","name":"Write","input":{"type":"user","message":{"role":"user","content":"x"}}}]},"type":"assistant","uuid":"a"}\n' >> "$T"
go "$P"; assert_empty
mk_t 3; printf '{"parentUuid":"p","isSidechain":false,"message":{"role":"assistant","content":[{"type":"tool_use","id":"t","name":"Write","input":{"type":"system","subtype":"compact_boundary"}}]},"type":"assistant","uuid":"a"}\n' >> "$T"
go "$P"; assert_empty

hd "R10 a 120 MB transcript and a 100 MB tool-result line answer inside 3 s; a 100 MB typed line inside the timeout"
now() { perl -MTime::HiRes=time -e 'printf "%d", time * 1000'; }
mk_t 9; pad=$(head -c 2000 /dev/zero | tr '\0' a)
for _i in $(seq 100); do printf '{"type":"assistant","message":{"id":"m","content":[{"type":"text","text":"%s"}]}}\n' "$pad"; done > "$WORK/blk"
for _i in $(seq 600); do cat "$WORK/blk"; done >> "$T"; rm -f "$WORK/blk"   # 600 × 100 lines × ~2 KB ≈ 120 MB
mb=$(( $(wc -c < "$T") / 1000000 ))
s=$(now); go "$P"; e=$(now)
assert_reason cadence
[ "$mb" -ge 100 ] && [ $((e - s)) -lt 3000 ] && ok "$mb MB in $((e - s)) ms" || bad "$mb MB took $((e - s)) ms"
# the usual huge line is a tool result, dropped at grep speed; no real transcript line tops 2 MB, so a 100 MB typed
# line is pathological — it only has to stay inside the hook's 10 s timeout
{ printf '{"type":"user","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"t","content":"'; head -c 100000000 /dev/zero | tr '\0' b; printf '"}]}}\n'; } > "$T"
s=$(now); go "$P"; e=$(now)
assert_empty; assert_rc0
[ $((e - s)) -lt 3000 ] && ok "100 MB tool-result line in $((e - s)) ms" || bad "100 MB tool-result line took $((e - s)) ms"
{ printf '{"type":"user","message":{"role":"user","content":"'; head -c 100000000 /dev/zero | tr '\0' b; printf '"}}\n'; } > "$T"
s=$(now); go "$P"; e=$(now)
assert_empty; assert_rc0
[ $((e - s)) -lt 8000 ] && ok "100 MB typed line in $((e - s)) ms" || bad "100 MB typed line took $((e - s)) ms"
: > "$T"

hd "R11 a digest with JSON-special bytes is escaped exactly (backslash, quote, tab, CR)"
K="$WORK/kit"; mkdir -p "$K/scripts/lib" "$K/hooks"
cp "$HOOK" "$K/scripts/"; cp "$SCRIPT_DIR/lib/marvin-hook-lib.sh" "$K/scripts/lib/"
printf 'a\\b "q" c\\\\d\te\r\nline two \\n\n' > "$K/hooks/harness-digest.txt"
mk_t 9; run "$K/scripts/marvin-harness-reminder.sh" "$P" "$(ups_in "$P")"; assert_reason cadence
printf '%s' "$OUT" | python3 -c 'import json,sys; c=json.load(sys.stdin)["hookSpecificOutput"]["additionalContext"]; sys.exit(0 if c == "<marvin-harness reason=\"cadence\">\n" + open(sys.argv[1], newline="").read() + "</marvin-harness>" else 1)' "$K/hooks/harness-digest.txt" \
  && ok "context = marker + digest verbatim" || bad "context differs from the digest"

printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" = 0 ]
