#!/usr/bin/env bash
# test-harness-reminder.sh — behavioural tests for scripts/marvin-harness-reminder.sh (v0.51.0).
# Pins the cadence (default 10, 3–50, off, loose values), the prompt counted exactly once, the first prompt
# after a compaction, format drift (U1–U3 only, never U4, never with update_gate off), Marvin-only and
# sub-agent silence, linked-worktree roots, an unreadable and a 20 MB transcript, valid JSON, constant text
# (nothing from the prompt or transcript echoed) and exit 0.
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

hd "R8 a 20 MB transcript answers inside the 10 s timeout"
python3 - "$T" <<'PY'
import sys
line = '{"type":"assistant","message":{"id":"m","content":[{"type":"text","text":"' + 'a' * 900 + '"}]}}\n'
user = '{"type":"user","message":{"role":"user","content":"hello"}}\n'
with open(sys.argv[1], "w") as f:
    for i in range(9):
        f.write(user)
    size = 0
    while size < 20 * 1024 * 1024:
        f.write(line); size += len(line)
PY
s=$(date +%s); go "$P"; e=$(date +%s)
assert_reason cadence
[ $((e - s)) -lt 10 ] && ok "20 MB in $((e - s)) s" || bad "20 MB took $((e - s)) s"

printf '\n%d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" = 0 ]
