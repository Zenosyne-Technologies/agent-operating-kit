#!/usr/bin/env bash
# marvin-update-gate.sh — UserPromptSubmit + Stop hook for the marvin plugin (v0.38.0).
# Checks the orchestrator's messages to the user against .marvin/agents/user-updates.md:
#   U1 a <details> fold · U2 a pictographic emoji outside the legend (✅ ❌ ⚠️ ⏳ ⏭️) · U3 a ⚠️/❌ issue
#   callout without five point lines (a bold-led bullet, or a point | detail table row, inside the blockquote
#   or directly below it; the header row is no point) — and, when the English What / Impact / Cause / Fix /
#   Needs you? are all there, not in that order · U4 a status update (a table row carrying a legend emoji,
#   or a callout) with no bold-only line or markdown heading after it · U5 long prose (v0.52.0, plain-language.md):
#   three or more sentences over 25 words, or a paragraph over 5 sentences, outside code, tables, URLs and
#   headings; advise only. STRUCTURE, not words: the same shape in the user's language passes (AOS-229). The questions tail line "❓ <N> <words> — <words>"
#   (AOS-294): its leading ❓ is the only U2 exemption (any other emoji, or a second ❓, still trips U2); it is a U4 tail.
# Fenced and inline code is ignored. Mode = update_gate in .marvin/PROJECT-INFO.md frontmatter:
#   advise (default) — on UserPromptSubmit, check the PREVIOUS assistant text in the transcript and
#                      inject one note with the prompt: passive, no extra turn. Stop stays silent. U5 is
#                      advised only when plain_language is not off.
#   block            — on Stop, send a message failing U1–U3 back once (never when stop_hook_active,
#                      never while a background task runs). U4 and U5 only ever advise: an empty tail is legal,
#                      and a long sentence is a style call, so a U5-only reply is never sent back.
#                      UserPromptSubmit advises every failed check exactly as in advise mode (passive, no extra
#                      turn), so a message posted while a background task ran (Stop skipped) is still checked.
#   off              — nothing.
# Advice is never given at Stop: Stop additionalContext forces an immediate continuation and loops (spec H11).
# Contract: Marvin projects only; sub-agent invocations skipped; never writes; always exits 0; the output
# is constant text — nothing from the message is echoed back.
set -u
. "$(dirname "$0")/lib/marvin-hook-lib.sh" 2>/dev/null || exit 0
mh_read_stdin || exit 0
mh_is_subagent_call && exit 0
event=$(printf '%s' "$MH_IN" | mh_get hook_event_name) || exit 0
case "$event" in UserPromptSubmit|Stop) ;; *) exit 0 ;; esac
root=$(mh_root); mh_is_marvin "$root" || exit 0
fm=$(mh_frontmatter "$root") || fm=""
mode=$(mh_fm_value "$fm" update_gate)
case "$mode" in block|off) ;; *) mode=advise ;; esac
[ "$mode" = off ] && exit 0

note() {  # note <ids> — the constant advice for the failed checks
  local s="" id
  for id in $1; do
    case "$id" in
      U1) s="$s; U1 a <details> fold — never fold, link the report or ticket instead" ;;
      U2) s="$s; U2 a status emoji outside the legend — use only ✅ ❌ ⚠️ ⏳ ⏭️" ;;
      U3) s="$s; U3 an issue callout without five bold points (What / Impact / Cause / Fix / Needs you? in that order, or the same in your language)" ;;
      U4) s="$s; U4 a status update with no Next / Open questions tail heading (or the same in your language) — end with it whenever anything is next or open" ;;
      U5) s="$s; U5 long prose — three or more sentences over 25 words, or a paragraph over 5 sentences; split them (.marvin/agents/plain-language.md)" ;;
    esac
  done
  printf '%s' "${s#; }"
}

if [ "$event" = Stop ]; then
  [ "$mode" = block ] || exit 0
  [ "$(printf '%s' "$MH_IN" | mh_get stop_hook_active)" = true ] && exit 0
  i=0
  while st=$(printf '%s' "$MH_IN" | mh_get "background_tasks.$i.status"); do
    [ "$st" = running ] && exit 0
    i=$((i + 1)); [ "$i" -lt 32 ] || break
  done
  text=$(printf '%s' "$MH_IN" | mh_get last_assistant_message) || exit 0
  ids=$(mh_ug_ids "$text" nou5 | grep -v '^U4$')   # nou5: U5 is never computed on Stop (it never blocks)
  [ -n "$ids" ] || exit 0
  printf '{"decision":"block","reason":"Marvin update gate (block mode): rewrite your last message to the user so it passes — %s. Formats: .marvin/agents/user-updates.md. Send only the corrected message, with no remark about the correction."}\n' "$(note "$ids")"
  exit 0
fi

tp=$(printf '%s' "$MH_IN" | mh_get transcript_path) || exit 0
text=$(mh_last_text "$tp") || exit 0
ids=$(mh_ug_ids "$text")
mh_plain_on "$fm" || ids=$(printf '%s\n' "$ids" | grep -v '^U5$')
[ -n "$ids" ] || exit 0
printf '{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"Marvin update check — your previous message to the user broke the format (.marvin/agents/user-updates.md): %s. Apply the formats from this reply on; do not re-send or apologise for the earlier message."}}\n' "$(note "$ids")"
exit 0
