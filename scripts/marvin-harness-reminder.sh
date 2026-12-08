#!/usr/bin/env bash
# marvin-harness-reminder.sh — UserPromptSubmit hook for the marvin plugin (v0.51.0).
# Re-injects the harness digest (hooks/harness-digest.txt: who the orchestrator is, the dispatch and lifecycle
# rules, each naming its kit-core section, and the user-update rules) when the session may have lost it. One
# block per prompt, the first reason that holds wins:
#   compaction — the first prompt after a compaction (a compact boundary, no user-role input since; a
#                synthetic one — a task notification, a session message — rides it too)
#   drift      — the previous reply broke the user-update format (U1–U3 of the update gate, the same
#                mh_ug_ids check, and U5 long prose unless plain_language is off; U4 never counts; only
#                when update_gate is not off)
#   cadence    — every Nth TYPED prompt (ruling R6), this one counted: P = typed prompts in the transcript + 1,
#                and only when this prompt is typed itself (mh_prompt_stats / mh_prompt_typed)
# N = harness_reminder in .marvin/PROJECT-INFO.md frontmatter: an integer 3–50; off = nothing at all
# (compaction included); absent, empty or invalid = 10. Stateless: everything is derived from the transcript.
# Contract: Marvin projects only (a linked worktree's root comes from mh_root); sub-agent invocations skipped;
# never writes; always exits 0; the output is the constant digest file — nothing from the prompt or the
# transcript is echoed. A missing digest or an unreadable transcript is silence.
set -u
. "$(dirname "$0")/lib/marvin-hook-lib.sh" 2>/dev/null || exit 0
mh_read_stdin || exit 0
mh_is_subagent_call && exit 0
[ "$(printf '%s' "$MH_IN" | mh_get hook_event_name)" = UserPromptSubmit ] || exit 0
root=$(mh_root); mh_is_marvin "$root" || exit 0
digest="$(dirname "$0")/../hooks/harness-digest.txt"
[ -f "$digest" ] && [ -r "$digest" ] || exit 0
fm=$(mh_frontmatter "$root") || fm=""
hr=$(mh_fm_value "$fm" harness_reminder | tr 'A-Z' 'a-z')
[ "$hr" = off ] && exit 0
n=10
if printf '%s' "$hr" | grep -Eq '^[0-9]{1,3}$' && [ "$((10#$hr))" -ge 3 ] && [ "$((10#$hr))" -le 50 ]; then n=$((10#$hr)); fi

tp=$(printf '%s' "$MH_IN" | mh_get transcript_path) || exit 0
stats=$(mh_prompt_stats "$tp") || exit 0
printf '%s' "$stats" | grep -Eq '^[0-9]+ [0-9]+ [0-9]+$' || exit 0
set -- $stats; count=$1; sc=$2; nc=$3
reason=""
if [ "$nc" -ge 1 ] && [ "$sc" -eq 0 ]; then
  reason=compaction
else
  ug=$(mh_fm_value "$fm" update_gate | tr 'A-Z' 'a-z')
  if [ "$ug" != off ]; then
    pat='^U[123]$'; mh_plain_on "$fm" && pat='^U[1235]$'
    ids=$(mh_ug_ids "$(mh_last_text "$tp" 2>/dev/null)" | grep -E "$pat")
    [ -n "$ids" ] && reason=drift
  fi
  [ -z "$reason" ] && [ $(( (count + 1) % n )) -eq 0 ] && mh_prompt_typed && reason=cadence
fi
[ -n "$reason" ] || exit 0

body=$(LC_ALL=C awk 'BEGIN { ORS = "" }
  { gsub(/\\/, "&&"); gsub(/"/, "\\\""); gsub(/\t/, "\\t"); gsub(/\r/, "\\r"); print $0 "\\n" }' "$digest") || exit 0
printf '{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"<marvin-harness reason=\\"%s\\">\\n%s</marvin-harness>"}}\n' "$reason" "$body"
exit 0
