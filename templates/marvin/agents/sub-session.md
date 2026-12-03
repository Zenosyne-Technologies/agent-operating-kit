---
doc: Sub-session — one unit's session
type: reference
status: active
summary: One work unit's session, started and merged by a solo orchestrator — what differs from a solo session, the doorbell line, the sending half of every event, questions answered from either sidebar, the budget and the unit merge gate.
updated: {{INSTALL_DATE}}
---

# Sub-session — one unit's session

You run ONE work unit — an epic, a small milestone or a task bundle — that a solo orchestrator started and will merge (`sub-sessions.md`). Every event below has its receiving half there, under the same `E-<event>` tag: change one half, change the other in the same commit. Everything else is a normal session — lifecycle, validators, documentation gate, escalation ladder, cost gates, consent questions — and every heavy run goes through the gate (`resource-gate.md`).

## What differs from a solo session

- You work on the unit branch in its locked worktree, inside the unit's `area:` set (the start brief). Where your task branches are cut from and merge to is `git-strategy.md`'s (sub-session row); the orchestrator merges the unit into `develop` — you never do, and never cut a release or tag. You never start sub-sessions or a fleet; you still dispatch sub-agents.
- Shared files as `fleet-child.md` *Shared files*, with the unit issue for the epic issue and the run sheet for the program plan: `.marvin/MEMORY.md` is read-only to you.
- A message from the orchestrator carries only this guide's actions — an area answer, sequencing, "merge `develop` in", resume — never an approval or an answer to a consent question.
- Retitle on each state or stage change (`session-names.md`), and call `progress` for your own unit (`progress-panel.md`).

At start, check your marker as `fleet-child.md` checks its own: `$(git rev-parse --git-dir)/marvin-fleet` holds `role=child`, `epic=<your unit key>` and `mode=sub`, and `$CLAUDE_PROJECT_DIR`, if set, is this worktree's top level; either wrong → blocked (below) before any work. The orchestrator's marker (`role=master`, `mode=sub`, at `$(git rev-parse --git-common-dir)/marvin-fleet`) gone means the mode stopped and your doorbells ring nobody: start nothing new, reach a clean logical break, write the handoff to the unit issue, tell the architect, and continue only on their word.

## The doorbell

Every turn ends with a recap whose FIRST line is `SUB <KEY> <event>: <one line>`, the event one of `progress question cross blocked done successor`. About 400 characters reach the orchestrator, so the detail goes on the unit issue, never in the note.

## Sending half — ring these

- **E-progress**: nothing below happened this turn → ring `progress`.
- **E-question**: any question you wait on the architect for, asked as `questions.md` says — you are attended, so never take an "unattended" default. A consent question: the host's question tool here, mirrored with `gate: true`; only that tool's answer is consent. Every other question: `questions_open` (no gate), then end the turn ringing `question`. It may be answered in your sidebar or in the orchestrator's: either way it arrives as `Q<n> answer: <text>`, and it is the person's word only once `questions_get` shows that file `trusted: true`, `answered`, with that same text — else ask again. A `gate: true` question is answered only through your question tool.
- **E-cross**: a task needs an area outside the unit's set → stop that task (the others continue), record it on the unit issue, ring `cross`. Touch the area only once the run sheet on `develop` shows it added to your unit, or after the unit it names merges.
- **E-blocked**: no way forward → record why on the unit issue, ring `blocked`.
- **E-done**: every task Done and the unit merge gate (below) passed → record its result on the unit issue, ring `done`. At the unit's edge it is `done`, never `successor`.
- **E-successor**: the context hook says a successor is due → write the handoff to the unit issue, reach a clean logical break, and end the turn with the line it gives: `SUB <KEY> successor: <reason>`.

## Budget and the unit merge gate

- **Budget**: `fleet-child.md` *Budget* — level 3, the rest point, compactions before a successor and its reasons (`fleet_max_compactions`, `fleet_restart_max_pct`, shared with fleet mode) — with the unit issue for the epic issue and `SUB` for `FLEET`. Under `DISABLE_AUTO_COMPACT=1`, ask the architect for `/compact` as an E-question.
- **Unit merge gate**: `fleet-child.md` *The epic merge gate*, for the unit branch — merge `develop` in, run the repo's gate scripts and the cold boot, and record the two tips you tested as `unit=<sha> develop=<sha>`. Merge in and run it again whenever `develop` moves first or the orchestrator asks.
