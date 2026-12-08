#!/usr/bin/env bash
# test-update-gate.sh — behavioural tests for scripts/marvin-update-gate.sh (v0.38.0).
# Pins U1–U5 (pass and fail), code stripping, advise on UserPromptSubmit from the PREVIOUS transcript text,
# block mode at Stop (once: never under stop_hook_active, never while a background task runs; U4 and U5 never
# block), U5 (long prose, v0.52.0) silent under plain_language: off, off, non-Marvin and sub-agent silence,
# no echo of message content, never writes, exit 0.
set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
HOOK="$SCRIPT_DIR/marvin-update-gate.sh"; LIB="$SCRIPT_DIR/lib/marvin-hook-lib.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/marvin-ugtest.XXXXXX") || { echo "FATAL: mktemp" >&2; exit 2; }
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

pyjson() { python3 -c 'import json,sys; print(json.dumps(sys.argv[1], ensure_ascii=(sys.argv[2]=="ascii")), end="")' "$1" "${2:-raw}"; }
mk_project() {  # mk_project <dir> [update_gate]
  rm -rf "$1"; mkdir -p "$1/.marvin"
  { printf -- '---\nkit_version: 0.38.0\n'; [ -n "${2:-}" ] && printf 'update_gate: %s\n' "$2"; printf -- '---\nFacts.\n'; } > "$1/.marvin/PROJECT-INFO.md"
}
mk_t() {  # mk_t <text> [ascii] — transcript whose last main-thread assistant text is <text>
  local q; q=$(pyjson "$1" "${2:-raw}")
  { printf '{"type":"user","message":{"role":"user","content":"go"}}\n'
    printf '{"type":"assistant","message":{"id":"msg_1","content":[{"type":"thinking","thinking":"hm"}]}}\n'
    printf '{"type":"assistant","message":{"id":"msg_1","content":[{"type":"text","text":%s}]}}\n' "$q"
    printf '{"type":"assistant","isSidechain":true,"message":{"id":"msg_9","content":[{"type":"text","text":"<details> side 🚀"}]}}\n'
  } > "$T"
}
ups_in()  { printf '{"session_id":"s","transcript_path":"%s","cwd":"%s","hook_event_name":"UserPromptSubmit","prompt":"next"}' "$T" "$1"; }
stop_in() {  # stop_in <project> <text> [active] [bg-status]
  local q bg=""; q=$(pyjson "$2")
  [ -n "${4:-}" ] && bg=$(printf '{"id":"a1","type":"subagent","status":"%s","description":"x ] y","agent_type":"marvin:ponytail"}' "$4")
  printf '{"session_id":"s","transcript_path":"%s","cwd":"%s","hook_event_name":"Stop","stop_hook_active":%s,"last_assistant_message":%s,"background_tasks":[%s]}' "$T" "$1" "${3:-false}" "$q" "$bg"
}
run() { OUT=$(printf '%s' "$3" | CLAUDE_PROJECT_DIR="$2" bash "$1" 2>&1); RC=$?; }   # run <hook> <project> <stdin>

P="$WORK/p"; mk_project "$P"; PB="$WORK/pb"; mk_project "$PB" block; PO="$WORK/po"; mk_project "$PO" off
PC="$WORK/pc"; mk_project "$PC" "block   # strict"
T="$WORK/t.jsonl"
GOOD_TABLE='| item | result | where |
|---|---|---|
| AOS-12 | ✅ merged | AOS-12 |

**Next**

- merge AOS-13'
GOOD_CALLOUT='> **❌ AOS-13 blocked: validator failed**
> - **What**: rows drop.
> - **Impact**: AOS-13 cannot close.
> - **Cause**: unknown
> - **Fix**: rebuild.
> - **Needs you?**: no.

**Open questions**

- ship it?'

hd "G1 non-Marvin project — nothing"
mkdir -p "$WORK/plain"; mk_t "<details>x</details>"; run "$HOOK" "$WORK/plain" "$(ups_in "$WORK/plain")"; assert_rc0; assert_empty

hd "G2 U1: a <details> fold is advised on the next prompt"
mk_t "Done.
<details><summary>log</summary>x</details>"
run "$HOOK" "$P" "$(ups_in "$P")"; assert_rc0; assert_json
assert_out '"hookEventName":"UserPromptSubmit"'; assert_out "Marvin update check"; assert_out "U1"; assert_out "user-updates.md"

hd "G3 U2: a status emoji outside the legend — raw and \\u-escaped; the legend alone passes"
mk_t "🚀 shipped"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U2"
mk_t "🚀 shipped" ascii; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U2"
mk_t "✅ AOS-12 merged. ❌ x ⚠️ y ⏳ z ⏭️ w"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty
mk_t "✅ AOS-12 merged." ascii; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty

hd "G4 U3: a callout missing a point, or out of order; the full callout passes"
mk_t "$GOOD_CALLOUT"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty
mk_t "$(printf '%s\n' "$GOOD_CALLOUT" | grep -v Cause)"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U3"
mk_t "$(printf '%s\n' "$GOOD_CALLOUT" | sed -E 's/\*\*(What|Impact|Cause|Fix|Needs you\?)\*\*:/**\1:**/')"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # **What:** colon inside the bold
mk_t "$(printf '%s\n' "$GOOD_CALLOUT" | sed -E 's/\*\*(What|Impact|Cause|Fix|Needs you\?)\*\*:/**\1:**/' | grep -v Cause)"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U3"
mk_t "> **⚠️ x**
> - **Impact**: a
> - **What**: b
> - **Cause**: c
> - **Fix**: d
> - **Needs you?**: no."; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U3"
mk_t '> **⚠️ AOS-13 slow**
> | point | detail |
> |---|---|
> | What | export is slow. |
> | Impact | AOS-13 waits. |
> | Cause | unknown |
> | Fix | add an index. |
> | Needs you? | no |

**Next**

- fix it'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty
mk_t '> **❌ AOS-13 blocked**

| point | detail |
|---|---|
| **What** | rows drop. |
| **Impact** | AOS-13 waits. |
| **Cause** | unknown |
| **Fix** | rebuild. |
| **Needs you?:** | no |

**Open questions**

- ship it?'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty
mk_t '> **❌ AOS-13 blocked**

| point | detail |
|---|---|
| Impact | AOS-13 waits. |
| What | rows drop. |
| Cause | unknown |
| Fix | rebuild. |
| Needs you? | no |

**Next**

- fix it'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U3"
mk_t '> **❌ AOS-13 blocked**

| point | detail |
|---|---|
| What | rows drop. |
| Impact | AOS-13 waits. |
| Fix | rebuild. |
| Needs you? | no |

**Next**

- fix it'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U3"

hd "G5 U4: a legend table without the tail is advised; with it, or a plain one-liner, passes"
mk_t "$GOOD_TABLE"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty
mk_t "$(printf '%s\n' "$GOOD_TABLE" | sed '/Next/,$d')"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U4"
mk_t "✅ AOS-12 merged to develop."; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty
mk_t "$(printf '%s\n' "$GOOD_TABLE" | sed -E 's/^\*\*(Next|Open questions)\*\*$/**\1:**/')"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # **Next:** tail
mk_t "$(printf '%s\n' "$GOOD_CALLOUT" | sed -E 's/^\*\*Open questions\*\*$/**Open questions:**/')"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty

hd "G5b structure, not words (AOS-229): a callout of five bold points in any language; a tail heading in any language"
HU_CALLOUT='> **❌ AOS-13 blokkolva: a validátor elbukott**
> - **Mi**: az export elhagy sorokat.
> - **Hatás**: AOS-13 nem zárható.
> - **Ok**: ismeretlen
> - **Javítás**: újraépítés.
> - **Kell tőled?**: nem.

**Következő**

- AOS-13 újrafuttatása'
mk_t "$HU_CALLOUT"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # HU1 five Hungarian points, a Hungarian tail
mk_t "$(printf '%s\n' "$HU_CALLOUT" | grep -v 'Ok\*\*')"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U3"   # HU2 four points
mk_t "$(printf '%s\n' "$HU_CALLOUT" | sed -E 's/\*\*(Mi|Hatás|Ok|Javítás|Kell tőled\?)\*\*:/**\1:**/')"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # colon inside the bold
mk_t '| tétel | eredmény | hol |
|---|---|---|
| AOS-12 | ✅ kész | AOS-12 |

**Következő**

- AOS-13'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # HU3
mk_t '| tétel | eredmény | hol |
|---|---|---|
| AOS-12 | ✅ kész | AOS-12 |'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U4"   # HU4
mk_t '| tétel | eredmény | hol |
|---|---|---|
| AOS-12 | ✅ kész | AOS-12 |

## Következő

- AOS-13'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # a markdown heading is a tail
mk_t '> **⚠️ AOS-13 lassú**

| pont | részlet |
|---|---|
| Mi | az export lassú. |
| Hatás | AOS-13 vár. |
| Ok | ismeretlen |
| Javítás | index. |
| Kell tőled? | nem |

**Következő**

- javítás'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # TBL: table-form, Hungarian first cells
mk_t '> **⚠️ AOS-13 lassú**

| pont | részlet |
|---|---|
| Mi | az export lassú. |
| Hatás | AOS-13 vár. |
| Ok | ismeretlen |
| Javítás | index. |

**Következő**

- javítás'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U3"   # the header row is not a point: four rows fail
mk_t '> **⚠️ x**
> - **Hatás**: a
> - **Mi**: b
> - **Ok**: c
> - **Javítás**: d
> - **Kell tőled?**: nem

**Következő**

- x'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # Hungarian labels are not order-checked
mk_t "> **⚠️ x**
> - **Impact**: a
> - **What**: b
> - **Cause**: c
> - **Fix**: d
> - **Needs you?**: no

**Next**

- x"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U3"   # EN-order: all five English labels, out of order

mk_t "$(printf '%s\n' "$HU_CALLOUT" | sed -E 's/^> - /> * /')"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # '*' bullets
mk_t "$(printf '%s\n' "$HU_CALLOUT" | sed -E 's/^> - /> * /' | grep -v 'Ok\*\*')"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U3"   # four '*' bullets
mk_t '> **⚠️ AOS-13 lassú**
> | pont | részlet |
> |:--|---|
> | Mi | az export lassú. |
> | Hatás | AOS-13 vár. |
> | Ok | ismeretlen |
> | Javítás | index. |
> | Kell tőled? | nem |

**Következő**

- javítás'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # table inside the blockquote
mk_t '> **⚠️ AOS-13 lassú**
> | pont | részlet |
> |---|---|
> | Mi | az export lassú. |
> | Hatás | AOS-13 vár. |
> | Ok | ismeretlen |
> | Javítás | index. |

**Következő**

- javítás'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U3"   # quoted table: header not a point

hd "G6 fenced and inline code is ignored"
mk_t 'Example:
```
<details>x</details> 🚀
```
and `🚀` inline.'; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty

hd "G7 advise mode: Stop is silent even on a violation"
run "$HOOK" "$P" "$(stop_in "$P" "<details>x</details>")"; assert_rc0; assert_empty

hd "G8 block mode: Stop blocks U1–U3 once; never under stop_hook_active or a running background task; U4 never blocks"
run "$HOOK" "$PB" "$(stop_in "$PB" "<details>x</details>")"; assert_json; assert_out '"decision":"block"'; assert_out "U1"
run "$HOOK" "$PB" "$(stop_in "$PB" "<details>x</details>" true)"; assert_empty
run "$HOOK" "$PB" "$(stop_in "$PB" "<details>x</details>" false running)"; assert_empty
run "$HOOK" "$PB" "$(stop_in "$PB" "<details>x</details>" false completed)"; assert_out '"decision":"block"'
run "$HOOK" "$PB" "$(stop_in "$PB" "$(printf '%s\n' "$GOOD_TABLE" | sed '/Next/,$d')")"; assert_empty
mk_t "<details>x</details>"; run "$HOOK" "$PB" "$(ups_in "$PB")"; assert_out "U1"   # R12: block-mode UserPromptSubmit advises U1–U3 too (a skipped Stop must not hide them)
mk_t "$(printf '%s\n' "$GOOD_TABLE" | sed '/Next/,$d')"; run "$HOOK" "$PB" "$(ups_in "$PB")"; assert_out "U4"

hd "G8b an inline YAML comment after the mode still selects it"
run "$HOOK" "$PC" "$(stop_in "$PC" "<details>x</details>")"; assert_out '"decision":"block"'

hd "G9 off: nothing anywhere"
mk_t "<details>x</details>"; run "$HOOK" "$PO" "$(ups_in "$PO")"; assert_empty
run "$HOOK" "$PO" "$(stop_in "$PO" "<details>x</details>")"; assert_empty

hd "G10 a sub-agent invocation is skipped"
run "$HOOK" "$PB" "{\"agent_id\":\"a\",$(stop_in "$PB" "<details>x</details>" | cut -c2-)"; assert_empty

hd "G11 nothing from the message is echoed back"
mk_t "ZQX-ECHO-MARK <details>x</details> \" \\ %s"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_json; assert_no "ZQX-ECHO-MARK"
run "$HOOK" "$PB" "$(stop_in "$PB" "ZQX-ECHO-MARK <details>")"; assert_json; assert_no "ZQX-ECHO-MARK"

hd "G12 missing transcript, malformed stdin, empty stdin — nothing, exit 0"
run "$HOOK" "$P" "$(printf '{"hook_event_name":"UserPromptSubmit","transcript_path":"%s","cwd":"%s"}' "$WORK/none" "$P")"; assert_rc0; assert_empty
run "$HOOK" "$P" '{"hook_event_name":"Stop","last_assistant_message":"unterminated'; assert_rc0; assert_empty
run "$HOOK" "$P" ''; assert_rc0; assert_empty

hd "G13 never writes"
mk_t "<details>x</details>"; before=$(ls -R "$WORK" | cksum)
run "$HOOK" "$P" "$(ups_in "$P")"; run "$HOOK" "$PB" "$(stop_in "$PB" "<details>")"
after=$(ls -R "$WORK" | cksum); if [ "$before" = "$after" ]; then ok "nothing written"; else bad "the hook wrote something"; fi

hd "G14 the last text block is read, past later tool_use-only lines"
mk_t "<details>x</details>"
printf '{"type":"assistant","message":{"id":"msg_2","content":[{"type":"tool_use","id":"t","name":"X","input":{"type":"text"}}]}}\n' >> "$T"
run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U1"

hd "G15 questions tail line (AOS-294): U2 exempts the exact tail line only; U4 accepts it and the list fallback"
TAILQ='❓ 3 open questions — see the Questions sidebar'
mk_t "$GOOD_TABLE
$TAILQ"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # U2 tail-line exempt
mk_t "$GOOD_TABLE
$TAILQ" ascii; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty
mk_t "✅ AOS-12 merged. ❓ is this ok?"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U2"   # U2 other ❓
mk_t "$GOOD_TABLE
$TAILQ 🚀"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U2"   # another emoji on the tail line
mk_t "$(printf '%s\n' "$GOOD_TABLE" | sed '/Next/,$d')
❓ 2 builds broke — 🔥 investigating"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U2"
mk_t "$GOOD_TABLE
$TAILQ ❓"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U2"   # the exemption is the whole line, nothing appended
mk_t "$(printf '%s\n' "$GOOD_TABLE" | sed '/Next/,$d')
$TAILQ"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # U4 tail-line is the tail
mk_t "$(printf '%s\n' "$GOOD_TABLE" | sed '/Next/,$d')
$TAILQ

$(printf '%s\n' "$GOOD_TABLE" | sed '/Next/,$d')"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U4"   # a later status update with no tail after it
mk_t "$(printf '%s\n' "$GOOD_TABLE" | sed '/Next/,$d')
❓ 2 nyitott kérdés — lásd a Kérdések oldalsávot"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # the same line in the project's language
mk_t "$GOOD_TABLE

**Open questions**

- ship it? (questions sidebar unavailable)"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # U4 list-fallback

hd "G16 U5 long prose (v0.52.0): advised on the next prompt, three long sentences or one long paragraph; silent for tables and code"
longs() { local i s=""; for ((i = 0; i < ${1:-26}; i++)); do s="$s alpha"; done; printf '%s.' "${s# }"; }   # longs [words] — one sentence of N words
mk_projectp() {  # mk_projectp <dir> <update_gate|-> <plain_language> — a project with an explicit plain_language setting
  rm -rf "$1"; mkdir -p "$1/.marvin"
  { printf -- '---\nkit_version: 0.52.0\n'; [ "$2" != - ] && printf 'update_gate: %s\n' "$2"; printf 'plain_language: %s\n' "$3"; printf -- '---\nFacts.\n'; } > "$1/.marvin/PROJECT-INFO.md"
}
U5TWO="$(longs 26) $(longs 27) $(longs 28)"   # three long sentences: the threshold
U5PARA='Alpha one. Alpha two. Alpha three. Alpha four. Alpha five. Alpha six.'
mk_t "$U5TWO"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_rc0; assert_json   # u5-two-long
assert_out "U5 long prose"; assert_out "plain-language.md"; assert_out "Marvin update check"
mk_t "$U5PARA"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U5 long prose"   # u5-six-sentence-para
mk_t "$(longs 26)"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # one long sentence is below the threshold
mk_t "$(longs 26) $(longs 27)"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # two are below it too (calibrated 3, AOS-438)
mk_t "$(longs 25) $(longs 25) $(longs 25)"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # 25 words is not over the limit
mk_t "Alpha one. Alpha two. Alpha three. Alpha four. Alpha five."; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # five sentences pass
mk_t "| item | note |
|---|---|
| AOS-12 | $(longs 26) $(longs 27) $(longs 28) |
| AOS-13 | $(longs 28) $(longs 29) $(longs 30) |"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # u5-silent-table-reply
mk_t "Example:
\`\`\`
$U5TWO
$U5PARA
\`\`\`
and \`$U5TWO\` inline."; run "$HOOK" "$P" "$(ups_in "$P")"; assert_empty   # u5-silent-code-block
mk_t "$U5TWO" ascii; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U5"
mk_t "<details>x</details> $U5TWO"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_out "U1"; assert_out "U5 long prose"   # alongside another failed check
mk_t "ZQX-ECHO-MARK $U5TWO"; run "$HOOK" "$P" "$(ups_in "$P")"; assert_json; assert_no "ZQX-ECHO-MARK"   # the note is constant text
run "$HOOK" "$PB" "$(ups_in "$PB")"; assert_out "U5 long prose"   # block-mode UserPromptSubmit advises U5 too

hd "G17 U5 never blocks at Stop (a U5-only reply is never sent back); a mixed reply is sent back without U5"
run "$HOOK" "$PB" "$(stop_in "$PB" "$U5TWO")"; assert_rc0; assert_empty   # u5-block-not-sent-back
run "$HOOK" "$PB" "$(stop_in "$PB" "$U5PARA")"; assert_empty
run "$HOOK" "$PB" "$(stop_in "$PB" "<details>x</details> $U5TWO")"; assert_json; assert_out '"decision":"block"'; assert_out "U1"; assert_no "U5"
run "$HOOK" "$P" "$(stop_in "$P" "$U5TWO")"; assert_empty   # advise mode: Stop silent

hd "G18 plain_language: off silences U5 and nothing else"
PP="$WORK/pp"; mk_projectp "$PP" - off
mk_t "$U5TWO"; run "$HOOK" "$PP" "$(ups_in "$PP")"; assert_empty   # u5-plain-off
mk_t "$U5PARA"; run "$HOOK" "$PP" "$(ups_in "$PP")"; assert_empty
mk_t "<details>x</details> $U5TWO"; run "$HOOK" "$PP" "$(ups_in "$PP")"; assert_out "U1"; assert_no "U5"   # U1 still fires
PPB="$WORK/ppb"; mk_projectp "$PPB" block off
mk_t "$U5TWO"; run "$HOOK" "$PPB" "$(ups_in "$PPB")"; assert_empty
run "$HOOK" "$PPB" "$(stop_in "$PPB" "<details>x</details>")"; assert_out '"decision":"block"'; assert_out "U1"
PPO="$WORK/ppo"; mk_projectp "$PPO" - OFF
mk_t "$U5TWO"; run "$HOOK" "$PPO" "$(ups_in "$PPO")"; assert_empty   # case-insensitive
PPS="$WORK/pps"; mk_projectp "$PPS" - ste
mk_t "$U5TWO"; run "$HOOK" "$PPS" "$(ups_in "$PPS")"; assert_out "U5"   # ste = on
PPX="$WORK/ppx"; mk_projectp "$PPX" - bogus
mk_t "$U5TWO"; run "$HOOK" "$PPX" "$(ups_in "$PPX")"; assert_out "U5"   # an unknown value = on
PGO="$WORK/pgo"; mk_projectp "$PGO" off ste
mk_t "$U5TWO"; run "$HOOK" "$PGO" "$(ups_in "$PGO")"; assert_empty   # update_gate: off still wins

# ── mutations ──────────────────────────────────────────────────────────────────────────────────────
hd "G19 long replies stay inside the hook budget (AOS-437/438 security fix): a 60 KB reply still blocks on U1"
# trun <hook> <project> <stdin> — run, with the wall time in SECS; fast <secs> — SECS under <secs>
trun() { local TIMEFORMAT=%R; { time run "$@"; } 2> "$WORK/tm"; SECS=$(tail -n 1 "$WORK/tm"); }
fast() { awk -v s="$SECS" -v m="$1" 'BEGIN { exit !(s + 0 < m + 0) }'; }
tok_() { if fast "$1"; then ok "finished in $SECS s (< $1 s)"; else bad "took $SECS s"; fi; }
LONG1=$(awk 'BEGIN { for (i = 0; i < 60000; i++) printf "a"; printf " ://x" }')                       # one 60 KB line
LONGN=$(awk 'BEGIN { for (j = 0; j < 15; j++) { for (i = 0; i < 4085; i++) printf "a"; printf " ://x\n" } }')   # 15 lines of 4 KB
trun "$HOOK" "$PB" "$(stop_in "$PB" "<details>x</details>
$LONG1")"; assert_rc0; assert_out '"decision":"block"'; assert_out "U1"; tok_ 3   # stop-60k-blocks
trun "$HOOK" "$PB" "$(stop_in "$PB" "<details>x</details>
$LONGN")"; assert_rc0; assert_out '"decision":"block"'; assert_out "U1"; tok_ 3
mk_t "$LONG1"; trun "$HOOK" "$P" "$(ups_in "$P")"; assert_rc0; tok_ 3   # advise: the previous reply measured for U5
mk_t "$LONGN"; trun "$HOOK" "$P" "$(ups_in "$P")"; assert_rc0; tok_ 3

mutation() {  # mutation <name> <exact line> <replacement> <project> <stdin> — a mutant must change the output
  local d="$WORK/m-$1" orig rc1
  rm -rf "$d"; mkdir -p "$d/lib"; cp "$LIB" "$d/lib/"
  A="$2" B="$3" awk '$0 == ENVIRON["A"] { print ENVIRON["B"]; next } { print }' "$HOOK" > "$d/hook.sh"
  A="$2" B="$3" awk '$0 == ENVIRON["A"] { print ENVIRON["B"]; next } { print }' "$LIB" > "$d/lib/marvin-hook-lib.sh"   # the check's awk lives in the lib (MH_UG_AWK)
  if [ ! -f "$HOOK" ] || { cmp -s "$d/hook.sh" "$HOOK" && cmp -s "$d/lib/marvin-hook-lib.sh" "$LIB"; }; then bad "mutation $1: target line not found — harness is stale"; return; fi
  run "$HOOK" "$4" "$5"; orig=$OUT; rc1=$RC
  run "$d/hook.sh" "$4" "$5"
  if [ "$rc1" != 0 ] || [ "$RC" != 0 ]; then bad "mutation $1: run failed (exit $rc1 / $RC)"; return; fi
  if [ "$OUT" = "$orig" ]; then bad "mutation $1 survived"; else ok "mutation $1 caught"; fi
}
hd "M1 fence skipping removed — G6 must catch it"
mk_t 'x
```
<details>
```'
mutation fence '  if (fence) next' '  fence = fence' "$P" "$(ups_in "$P")"
hd "M2 stop_hook_active guard removed — G8 must catch it"
mutation active '  [ "$(printf '"'"'%s'"'"' "$MH_IN" | mh_get stop_hook_active)" = true ] && exit 0' '  :' "$PB" "$(stop_in "$PB" "<details>" true)"
hd "M3 background-task guard removed — G8 must catch it"
mutation bg '    [ "$st" = running ] && exit 0' '    :' "$PB" "$(stop_in "$PB" "<details>" false running)"
hd "M4 legend not stripped before the emoji test — G3 must catch it"
mk_t "✅ AOS-12 merged."
mutation legend '    t = l; gsub(ck, "", t); gsub(cx, "", t); gsub(wn, "", t)' '    t = l' "$P" "$(ups_in "$P")"
hd "M5 table-below-the-callout not read — G4 must catch it"
mk_t '> **❌ AOS-13 blocked**

| point | detail |
|---|---|
| What | a |
| Impact | b |
| Cause | c |
| Fix | d |
| Needs you? | no |

**Next**

- x'
mutation tablebelow '      if (!cnt) { while (j <= n && L[j] ~ /^[ \t]*$/) j++' '      if (0) { while (j <= n && L[j] ~ /^[ \t]*$/) j++' "$P" "$(ups_in "$P")"

hd "M6 colon inside bold labels not normalised — an out-of-order callout with them must catch it"
mk_t "> **⚠️ x**
> - **Impact:** a
> - **What:** b
> - **Cause:** c
> - **Fix:** d
> - **Needs you?:** no

**Next**

- x"
mutation labelcolon '  if (s !~ /^[ \t]*(>[ \t]*)?\|/) return lb(s)' '  if (s !~ /^[ \t]*(>[ \t]*)?\|/) return s' "$P" "$(ups_in "$P")"
hd "M7 the tail regex back to the English headings — a Hungarian tail (HU3) must catch it"
mk_t '| tétel | eredmény | hol |
|---|---|---|
| AOS-12 | ✅ kész | AOS-12 |

**Következő**

- AOS-13'
TLNEW='    if (l ~ /^[ \t]*(\*\*[^*]+\*\*:?|#+[ \t]+[^ \t].*)[ \t:]*$/) tl = i }'
mutation tailwords "$TLNEW" '    if (l ~ /^[ \t]*(\*\*(Next|Open questions):?\*\*|#+[ \t]+(Next|Open questions))[ \t:]*$/) tl = i }' "$P" "$(ups_in "$P")"
hd "M8 markdown heading not accepted as a tail — the '## Következő' fixture must catch it"
mk_t '| tétel | eredmény | hol |
|---|---|---|
| AOS-12 | ✅ kész | AOS-12 |

## Következő

- AOS-13'
mutation tailheading "$TLNEW" '    if (l ~ /^[ \t]*(\*\*[^*]+\*\*:?)[ \t:]*$/) tl = i }' "$P" "$(ups_in "$P")"
hd "M9 point threshold lowered to four — four Hungarian points (HU2) must catch it"
mk_t "$(printf '%s\n' "$HU_CALLOUT" | grep -v 'Ok\*\*')"
mutation threshold '      if (cnt < 5 || (hasall(c) && !inorder(c))) u3 = 1' '      if (cnt < 4 || (hasall(c) && !inorder(c))) u3 = 1' "$P" "$(ups_in "$P")"
hd "M10 English order check dropped — the out-of-order English callout (EN-order) must catch it"
mk_t "> **⚠️ x**
> - **Impact**: a
> - **What**: b
> - **Cause**: c
> - **Fix**: d
> - **Needs you?**: no

**Next**

- x"
mutation order '      if (cnt < 5 || (hasall(c) && !inorder(c))) u3 = 1' '      if (cnt < 5) u3 = 1' "$P" "$(ups_in "$P")"
hd "M11 table header counted as a point — a four-row table (header + 4) must catch it"
mk_t '> **⚠️ AOS-13 lassú**

| pont | részlet |
|---|---|
| Mi | az export lassú. |
| Hatás | AOS-13 vár. |
| Ok | ismeretlen |
| Javítás | index. |

**Következő**

- javítás'
mutation header '    y = nx; if (sub(/^[ \t]*(>[ \t]*)?\|/, "", y) && y ~ /^[ \t]*:?-+:?[ \t]*(\|.*)?$/) return 0' '    if (0) return 0' "$P" "$(ups_in "$P")"

hd "M12 tail-line U2 exemption dropped — the tail-line fixture (G15) must catch it"
mk_t "$GOOD_TABLE
$TAILQ"
mutation tailexempt '    if (l ~ TQ) { tl = i; sub("^" qm, "", l) }' '    if (l ~ TQ) { tl = i }' "$P" "$(ups_in "$P")"
hd "M13 tail line not accepted as the U4 tail — the U4 tail-line fixture (G15) must catch it"
mk_t "$(printf '%s\n' "$GOOD_TABLE" | sed '/Next/,$d')
$TAILQ"
mutation tailaccept '    if (l ~ TQ) { tl = i; sub("^" qm, "", l) }' '    if (l ~ TQ) { sub("^" qm, "", l) }' "$P" "$(ups_in "$P")"

hd "M14 the Stop path computes U5 (nou5 dropped) — a U5-only reply (G17) must catch it"
mutation u5stop "  ids=\$(mh_ug_ids \"\$text\" nou5 | grep -v '^U4\$')   # nou5: U5 is never computed on Stop (it never blocks)" "  ids=\$(mh_ug_ids \"\$text\" | grep -v '^U4\$')" "$PB" "$(stop_in "$PB" "$U5TWO")"
hd "M15 plain_language: off not honoured on UserPromptSubmit — G18 must catch it"
mk_t "$U5TWO"
mutation u5plain 'mh_plain_on "$fm" || ids=$(printf '"'"'%s\n'"'"' "$ids" | grep -v '"'"'^U5$'"'"')' '  :' "$PP" "$(ups_in "$PP")"

printf '\n----\ntest-update-gate: %d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
