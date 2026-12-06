#!/usr/bin/env bash
# marvin-harness-reminder.sh — UserPromptSubmit hook for the marvin plugin (v0.51.0).
# Re-injects the harness digest (hooks/harness-digest.txt: who the orchestrator is, the dispatch and lifecycle
# rules, each naming its kit-core section, and the user-update rules) when the session may have lost it. One
# block per prompt, the first reason that holds wins:
#   compaction — the first prompt after a compaction (a compact boundary, no real prompt since)
#   drift      — the previous reply broke the user-update format (U1–U3 of the update gate, the same
#                mh_ug_ids check; U4 never counts; only when update_gate is not off)
#   cadence    — every Nth real prompt, this one counted (P = prompts in the transcript + 1)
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
count=$(mh_user_prompts "$tp") || exit 0
printf '%s' "$count" | grep -Eq '^[0-9]+$' || exit 0
reason=""
nc=$(mh_compactions "$tp" 2>/dev/null); case "$nc" in ''|*[!0-9]*) nc=0 ;; esac
sc=$(mh_user_prompts "$tp" --since-compact 2>/dev/null); case "$sc" in ''|*[!0-9]*) sc=1 ;; esac
if [ "$nc" -ge 1 ] && [ "$sc" -eq 0 ]; then
  reason=compaction
else
  ug=$(mh_fm_value "$fm" update_gate | tr 'A-Z' 'a-z')
  if [ "$ug" != off ]; then
    ids=$(mh_ug_ids "$(mh_last_text "$tp" 2>/dev/null)" | grep -E '^U[123]$')
    [ -n "$ids" ] && reason=drift
  fi
  [ -z "$reason" ] && [ $(( (count + 1) % n )) -eq 0 ] && reason=cadence
fi
[ -n "$reason" ] || exit 0

body=$(LC_ALL=C awk 'BEGIN { ORS = "" }
  { gsub(/\\/, "\\\\"); gsub(/"/, "\\\""); gsub(/\t/, "\\t"); gsub(/\r/, "\\r"); print $0 "\\n" }' "$digest") || exit 0
printf '{"hookSpecificOutput":{"hookEventName":"UserPromptSubmit","additionalContext":"<marvin-harness reason=\\"%s\\">\\n%s</marvin-harness>"}}\n' "$reason" "$body"
exit 0
