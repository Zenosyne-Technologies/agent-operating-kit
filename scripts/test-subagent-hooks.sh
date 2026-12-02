#!/usr/bin/env bash
# test-subagent-hooks.sh — behavioural tests for marvin-subagent-gate.sh (SubagentStop) and
# marvin-subagent-rules.sh (SubagentStart), v0.38.0. Pins: marvin:* personas only; TRACKER:/GUARDRAILS:
# always; INFORMATION:/WORKTREE:/SURFACES: when the brief reserves them; reserved lines must START a line;
# the 25-line cap with its exempt lines; one block only (stop_hook_active); no echo; never writes; exit 0.
set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
GATE="$SCRIPT_DIR/marvin-subagent-gate.sh"; RULES="$SCRIPT_DIR/marvin-subagent-rules.sh"; LIB="$SCRIPT_DIR/lib/marvin-hook-lib.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/marvin-satest.XXXXXX") || { echo "FATAL: mktemp" >&2; exit 2; }
trap 'rm -rf "$WORK"' EXIT
export CLAUDE_CONFIG_DIR="$WORK/cfg"
export CLAUDE_CODE_AUTO_COMPACT_WINDOW="" CLAUDE_CODE_DISABLE_1M_CONTEXT="" CLAUDE_AUTOCOMPACT_PCT_OVERRIDE=""

PASSED=0; FAILED=0; CURRENT=""; OUT=""; RC=0
hd()  { CURRENT="$1"; printf '\n== %s\n' "$1"; }
ok()  { PASSED=$((PASSED+1)); printf '   ok    %s\n' "$1"; }
bad() { FAILED=$((FAILED+1)); printf '   FAIL  [%s] %s\n' "$CURRENT" "$1"; }
assert_rc0()   { if [ "$RC" = 0 ]; then ok "exit 0"; else bad "exit $RC, want 0"; fi; }
assert_out()   { if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then ok "out has: $1"; else bad "out lacks: $1"; fi; }
assert_no()    { if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then bad "out must not have: $1"; else ok "out free of: $1"; fi; }
assert_empty() { if [ -z "$OUT" ]; then ok "no output"; else bad "expected no output, got: $(printf '%s' "$OUT" | head -c 160)"; fi; }
assert_json()  { if printf '%s' "$OUT" | python3 -c 'import json,sys; json.load(sys.stdin)' 2>/dev/null; then ok "valid JSON"; else bad "not valid JSON"; fi; }

pyjson() { python3 -c 'import json,sys; print(json.dumps(sys.argv[1]), end="")' "$1"; }
P="$WORK/p"; mkdir -p "$P/.marvin"; printf -- '---\nkit_version: 0.38.0\n---\n' > "$P/.marvin/PROJECT-INFO.md"
AT="$WORK/agent.jsonl"
brief() { printf '{"type":"user","message":{"role":"user","content":%s}}\n' "$(pyjson "$1")" > "$AT"; }
stop_in() {  # stop_in <agent_type> <message> [active]
  printf '{"session_id":"s","cwd":"%s","agent_id":"a1","agent_type":"%s","hook_event_name":"SubagentStop","stop_hook_active":%s,"agent_transcript_path":"%s","last_assistant_message":%s}' \
    "$P" "$1" "${3:-false}" "$AT" "$(pyjson "$2")"
}
start_in() { printf '{"session_id":"s","cwd":"%s","agent_id":"a1","agent_type":"%s","hook_event_name":"SubagentStart"}' "$2" "$1"; }
run() { OUT=$(printf '%s' "$3" | CLAUDE_PROJECT_DIR="$2" bash "$1" 2>&1); RC=$?; }

OKMSG='DONE: built it
- TRACKER: none
GUARDRAILS: NONE'
brief "Do X. FINAL MESSAGE: verdict, TRACKER:, GUARDRAILS:. Run report: .marvin/runs/AOS-1/x.md"

hd "S1 a non-marvin agent is ignored"
run "$GATE" "$P" "$(stop_in Explore "no lines at all")"; assert_rc0; assert_empty

hd "S2 a complete message passes"
run "$GATE" "$P" "$(stop_in marvin:ponytail "$OKMSG")"; assert_rc0; assert_empty

hd "S3 missing TRACKER: is sent back, naming it"
run "$GATE" "$P" "$(stop_in marvin:developer "DONE
GUARDRAILS: NONE")"; assert_json; assert_out '"decision":"block"'; assert_out "TRACKER:"; assert_out "briefing.md item 11"; assert_no "Missing reserved line(s): TRACKER: GUARDRAILS:"

hd "S4 WORKTREE: is required only when the brief reserves it"
run "$GATE" "$P" "$(stop_in marvin:developer "$OKMSG")"; assert_empty
brief "FINAL MESSAGE spec: TRACKER:, GUARDRAILS:, WORKTREE: <path>. Report: .marvin/runs/A/r.md"
run "$GATE" "$P" "$(stop_in marvin:developer "$OKMSG")"; assert_out "WORKTREE:"
run "$GATE" "$P" "$(stop_in marvin:developer "$OKMSG
WORKTREE: /x — branch b pushed; safe to delete once merged")"; assert_empty

hd "S5 an array-form brief reserving INFORMATION: is enforced"
printf '{"type":"user","message":{"content":[{"type":"text","text":"INFORMATION: line reserved; TRACKER:"}]}}\n' > "$AT"
run "$GATE" "$P" "$(stop_in marvin:validator-completion "$OKMSG")"; assert_out "INFORMATION:"

hd "S6 the 25-line cap — TRACKER:, UNRELATED: and FAIL lines do not count"
brief "plain brief"
long=$(printf 'line %s\n' $(seq 30)); run "$GATE" "$P" "$(stop_in marvin:developer "$OKMSG
$long")"; assert_out "keep it to 25"
fails=$(printf 'F%s FAIL x.sh:1 broken\n' $(seq 10)); short=$(printf 'line %s\n' $(seq 18))
run "$GATE" "$P" "$(stop_in marvin:validator-completion "$OKMSG
VERDICT: FAIL
$short
$fails")"; assert_empty

hd "S7 the re-fire (stop_hook_active) passes as is"
run "$GATE" "$P" "$(stop_in marvin:developer "nothing" true)"; assert_empty

hd "S8 non-Marvin project, missing agent transcript, empty stdin"
mkdir -p "$WORK/plain"; run "$GATE" "$WORK/plain" "$(stop_in marvin:developer "x")"; assert_empty
rm -f "$AT"; run "$GATE" "$P" "$(stop_in marvin:developer "$OKMSG")"; assert_rc0; assert_empty
run "$GATE" "$P" ''; assert_rc0; assert_empty

hd "S9 a reserved token mid-sentence does not count — it must start a line"
brief "plain brief"
run "$GATE" "$P" "$(stop_in marvin:developer "I made no TRACKER: writes
GUARDRAILS: NONE")"; assert_out "TRACKER:"

hd "S10 nothing from the message or brief is echoed"
brief "ZQX-BRIEF-MARK WORKTREE:"
run "$GATE" "$P" "$(stop_in marvin:developer "ZQX-MSG-MARK \" \\")"; assert_json; assert_no "ZQX-MSG-MARK"; assert_no "ZQX-BRIEF-MARK"

hd "S11 marvin:codex (the Codex forwarder) is gated like every persona — the ^marvin: matcher covers it"
brief "Lane review. FINAL MESSAGE: CODEX verdict line, TRACKER:, GUARDRAILS:. Run report: .marvin/runs/AOS-1/x-codex.md"
run "$GATE" "$P" "$(stop_in marvin:codex "CODEX: FAIL (review)
src/a.ts:3 — token not verified [FAIL] new mech: src/a.ts#verify
TRACKER: none
GUARDRAILS: NONE")"; assert_rc0; assert_empty
run "$GATE" "$P" "$(stop_in marvin:codex "CODEX: unavailable not-logged-in")"; assert_json; assert_out '"decision":"block"'; assert_out "TRACKER:"; assert_out "GUARDRAILS:"
run "$GATE" "$P" "$(stop_in marvin:codex "CODEX: unavailable not-logged-in" true)"; assert_empty

hd "S12 marvin:codex's output check (the node one-liner in agents/codex.md) passes the lane schema, rejects the rest"
SN=$(sed -n "s/.*node -e '\(.*\)' <base>\.out <base>\.json <lane>.*/\1/p" "$SCRIPT_DIR/../agents/codex.md")
if [ -z "$SN" ]; then bad "one-liner not found in agents/codex.md — harness is stale"
elif ! command -v node >/dev/null 2>&1; then ok "node absent — one-liner fixtures skipped"
else
  case "$SN" in *"'"*) bad "one-liner holds a single quote (breaks its shell quoting)" ;; *) ok "one-liner free of single quotes" ;; esac
  cx() {  # cx <lane> <rawOutput> <want>
    python3 -c 'import json,sys; print(json.dumps({"storedJob":{"result":{"rawOutput":sys.argv[1]}}}))' "$2" > "$WORK/cx.out"
    rm -f "$WORK/cx.json"; OUT=$(node -e "$SN" "$WORK/cx.out" "$WORK/cx.json" "$1" 2>&1)
    if [ "$OUT" = "$3" ]; then ok "$1 → $3"; else bad "$1: got '$OUT', want $3 for: $(printf '%s' "$2" | head -c 90)"; fi
  }
  G='{"verdict":"needs-attention","summary":"s","findings":[{"severity":"high","title":"t","tag":"new","mech":"a#b","dod_item":"none"}],"next_steps":[]}'
  cx review "$G" parsed; cx design "$G" parsed; cx security "$(printf '```json\n%s\n```' "$G")" parsed
  cx plan '{"verdict":"approve","brief_verdict":"brief-ok","summary":"s","findings":[],"memo":"","next_steps":[]}' parsed
  cx diagnose '{"hypotheses":[{"cause":"c","confidence":0.5}],"suggested_approach":"a"}' parsed
  cx build-micro '{"changed_files":["a.ts"],"notes":"DoD 1: met"}' parsed
  cx review '{"verdict":"approved","summary":"s","findings":"none","next_steps":[]}' invalid-output
  cx review '{"verdict":"approve","summary":"s","findings":null,"next_steps":[]}' invalid-output
  cx review '{"verdict":"approve","summary":"s","findings":[{"severity":"blocker","title":"t","tag":"new","mech":"m","dod_item":"none"}],"next_steps":[]}' invalid-output
  cx review '{"verdict":"approve","summary":"s","findings":[{"severity":"low","title":"t","tag":"new","mech":"m"}],"next_steps":[]}' invalid-output
  cx review '{"verdict":"approve","summary":"s","findings":[],"next_steps":"none"}' invalid-output
  cx review 'Looks fine to me.' invalid-output
  cx plan '{"verdict":"approve","summary":"s","findings":[],"next_steps":[]}' invalid-output
  cx diagnose '{"hypotheses":[{"evidence":"e"}],"suggested_approach":"a"}' invalid-output
  cx build '{"changed_files":"a.ts","notes":"x"}' invalid-output
  cx bogus "$G" invalid-output
fi

hd "gate: step text inert — the marvin-progress mod's appended STEP_TEXT changes neither the reserved-line set nor the result"
STEP=$(sed -n "/^export const STEP_TEXT =/{n;s/^ *'//;s/'\$//;p;}" "$SCRIPT_DIR/../hooks/progress/contract.ts")
case "$STEP" in "Progress reporting:"*) ok "STEP_TEXT read from hooks/progress/contract.ts" ;; *) bad "STEP_TEXT not found in contract.ts: $STEP" ;; esac
inert() {  # inert <label> <agent_type> <brief> <message> — same output (and a block/pass as expected) with and without the step text
  local a b; brief "$3"; run "$GATE" "$P" "$(stop_in "$2" "$4")"; a="$OUT"
  brief "$3

$STEP"; run "$GATE" "$P" "$(stop_in "$2" "$4")"; b="$OUT"
  if [ "$a" = "$b" ]; then ok "$1: identical result with the step text appended"; else bad "$1: differs — without: $a — with: $b"; fi
  OUT="$b"
}
inert "plain brief, complete message" marvin:developer "Do X. FINAL MESSAGE: TRACKER:, GUARDRAILS:." "$OKMSG"; assert_empty
inert "plain brief, TRACKER: missing" marvin:developer "Do X. FINAL MESSAGE: TRACKER:, GUARDRAILS:." "DONE
GUARDRAILS: NONE"; assert_out '"decision":"block"'; assert_out "TRACKER:"
inert "brief reserving WORKTREE:, line absent" marvin:developer "FINAL MESSAGE: TRACKER:, GUARDRAILS:, WORKTREE: <path>." "$OKMSG"; assert_out "WORKTREE:"
inert "brief reserving WORKTREE:, line present" marvin:developer "FINAL MESSAGE: TRACKER:, GUARDRAILS:, WORKTREE: <path>." "$OKMSG
WORKTREE: /x — branch b pushed"; assert_empty
inert "validator, VERDICT: missing" marvin:validator-completion "Validate. FINAL MESSAGE: VERDICT:, TRACKER:, GUARDRAILS:." "$OKMSG"; assert_out "VERDICT:"
inert "validator, VERDICT: present" marvin:validator-completion "Validate. FINAL MESSAGE: VERDICT:, TRACKER:, GUARDRAILS:." "$OKMSG
VERDICT: PASS"; assert_empty
brief "plain brief

$STEP"; run "$GATE" "$P" "$(stop_in marvin:developer "$OKMSG")"; assert_empty   # the step text itself reserves nothing
for t in INFORMATION WORKTREE SURFACES; do case "$STEP" in *"$t:"*) bad "STEP_TEXT carries the reserved token $t:" ;; *) ok "STEP_TEXT free of $t:" ;; esac; done

hd "R1 SubagentStart injects the rules for a marvin persona"
run "$RULES" "$P" "$(start_in marvin:developer-small "$P")"; assert_rc0; assert_json
assert_out '"hookEventName":"SubagentStart"'; assert_out "Marvin sub-agent rules"; assert_out "TRACKER:"; assert_out "never create, move or delete a git tag"
assert_out "tidying.md"; assert_out "label every Docker resource you create"; assert_out "binary logging off"

hd "rules: credential line present"
run "$RULES" "$P" "$(start_in marvin:validator-security "$P")"; assert_rc0; assert_json
assert_out "never read a credential path"; assert_out "guardrails.md credential-read"; assert_out "security.md Credential hygiene"
assert_out "never edit an agent-config path"; assert_out "guardrails.md agent-config-edit"; assert_out "report the need for the orchestrator"

hd "R2 not for other agents or non-Marvin projects"
run "$RULES" "$P" "$(start_in Explore "$P")"; assert_empty
run "$RULES" "$WORK/plain" "$(start_in marvin:developer "$WORK/plain")"; assert_empty

hd "R3 never writes (both hooks)"
brief "x"; before=$(ls -R "$WORK" | cksum)
run "$GATE" "$P" "$(stop_in marvin:developer "x")"; run "$RULES" "$P" "$(start_in marvin:developer "$P")"
after=$(ls -R "$WORK" | cksum); if [ "$before" = "$after" ]; then ok "nothing written"; else bad "a hook wrote something"; fi

hd "V1 verdict: pass / verdict: fail — completion and security each pass with the line"
VP="$OKMSG
VERDICT: PASS"; VF="$OKMSG
VERDICT: FAIL"
for a in marvin:validator-completion marvin:validator-security; do
  run "$GATE" "$P" "$(stop_in $a "$VP")"; assert_empty
  run "$GATE" "$P" "$(stop_in $a "$VF")"; assert_empty
done
hd "V2 verdict: missing — no line is sent back, naming VERDICT:"
run "$GATE" "$P" "$(stop_in marvin:validator-completion "$OKMSG")"; assert_json; assert_out '"decision":"block"'; assert_out "VERDICT:"; assert_out "PASS|FAIL"
run "$GATE" "$P" "$(stop_in marvin:validator-security "$OKMSG")"; assert_out "VERDICT:"
hd "V3 verdict: malformed — VERDICT: ok is sent back"
run "$GATE" "$P" "$(stop_in marvin:validator-completion "$OKMSG
VERDICT: ok")"; assert_out '"decision":"block"'; assert_out "VERDICT:"
hd "V4 verdict: notes wrong persona — NOTES from completion/security is sent back"
run "$GATE" "$P" "$(stop_in marvin:validator-completion "$OKMSG
VERDICT: NOTES")"; assert_out '"decision":"block"'; assert_out "VERDICT:"
run "$GATE" "$P" "$(stop_in marvin:validator-security "$OKMSG
VERDICT: NOTES")"; assert_out "VERDICT:"
hd "V5 verdict: visual notes — visual takes PASS or NOTES, not FAIL"
run "$GATE" "$P" "$(stop_in marvin:validator-visual "$OKMSG
VERDICT: NOTES")"; assert_empty
run "$GATE" "$P" "$(stop_in marvin:validator-visual "$OKMSG
VERDICT: PASS")"; assert_empty
run "$GATE" "$P" "$(stop_in marvin:validator-visual "$OKMSG
VERDICT: FAIL")"; assert_out "VERDICT:"
hd "V6 verdict: twice — two VERDICT: lines are sent back"
run "$GATE" "$P" "$(stop_in marvin:validator-completion "$OKMSG
VERDICT: PASS
VERDICT: PASS")"; assert_out '"decision":"block"'; assert_out "VERDICT:"
hd "V7 verdict: fenced — a VERDICT: line only inside a code fence does not count"
run "$GATE" "$P" "$(stop_in marvin:validator-completion "$OKMSG
\`\`\`
VERDICT: PASS
\`\`\`")"; assert_out '"decision":"block"'; assert_out "VERDICT:"
run "$GATE" "$P" "$(stop_in marvin:validator-completion "$OKMSG
~~~
VERDICT: PASS
~~~
VERDICT: FAIL")"; assert_empty
hd "V8 verdict: other persona — a developer final message without it passes"
run "$GATE" "$P" "$(stop_in marvin:developer "$OKMSG")"; assert_empty
hd "V9 the VERDICT: line is exempt from the 25-line cap, like TRACKER:"
run "$GATE" "$P" "$(stop_in marvin:validator-completion "$OKMSG
$(printf 'line %s\n' $(seq 23))
VERDICT: PASS")"; assert_empty

# ── mutations on the gate ──────────────────────────────────────────────────────────────────────────
mutation() {  # mutation <name> <exact line> <replacement> <stdin>
  local d="$WORK/m-$1" orig rc1
  rm -rf "$d"; mkdir -p "$d/lib"; cp "$LIB" "$d/lib/"
  A="$2" B="$3" awk '$0 == ENVIRON["A"] { print ENVIRON["B"]; next } { print }' "$GATE" > "$d/hook.sh"
  if [ ! -f "$GATE" ] || cmp -s "$d/hook.sh" "$GATE"; then bad "mutation $1: target line not found — harness is stale"; return; fi
  run "$GATE" "$P" "$4"; orig=$OUT; rc1=$RC
  run "$d/hook.sh" "$P" "$4"
  if [ "$rc1" != 0 ] || [ "$RC" != 0 ]; then bad "mutation $1: run failed (exit $rc1 / $RC)"; return; fi
  if [ "$OUT" = "$orig" ]; then bad "mutation $1 survived"; else ok "mutation $1 caught"; fi
}
hd "M1 stop_hook_active guard removed — S7 must catch it"
mutation active '[ "$(printf '"'"'%s'"'"' "$MH_IN" | mh_get stop_hook_active)" = true ] && exit 0' ':' "$(stop_in marvin:developer "nothing" true)"
hd "M2 brief-reserved lines ignored — S4 must catch it"
brief "FINAL MESSAGE spec: TRACKER:, GUARDRAILS:, WORKTREE: <path>."
mutation brief '  case "$brief" in *"$t:"*) has "$t" || missing="$missing $t:" ;; esac' '  :' "$(stop_in marvin:developer "$OKMSG")"
hd "M3 line-start anchor dropped — S9 must catch it"
brief "plain brief"
mutation anchor 'has() { printf '"'"'%s\n'"'"' "$msg" | grep -Eq '"'"'^[[:space:]>*`-]*'"'"'"$1"'"'"':'"'"'; }' 'has() { printf '"'"'%s\n'"'"' "$msg" | grep -Eq "$1:"; }' "$(stop_in marvin:developer "I made no TRACKER: writes
GUARDRAILS: NONE")"

printf '\n----\ntest-subagent-hooks: %d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
