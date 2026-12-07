---
doc: Sub-sessions — the orchestrator
type: reference
status: active
summary: A solo orchestrator running work units as sub-sessions — when the mode applies, units and their keys, concurrency, starting one, the run sheet, the receiving half of every doorbell event (done = merge and clean-up), the board and its own lifetime.
updated: {{INSTALL_DATE}}
---

# Sub-sessions — the orchestrator

With no fleet running, you run each work unit in its own session — its own worktree, a fresh context — and start, watch, merge and clean up every one while the user keeps talking to you. What this mode shares with fleet mode is cited from `fleet.md`, never restated. Every doorbell event has its sending half in `sub-session.md` and its receiving half here, under the same `E-<event>` tag: change one half, change the other in the same commit.

## When

- No fleet runs: the main checkout's git dir holds no `marvin-fleet` marker, or only this mode's own (`mode=sub`). The modes are exclusive; a fleet child never starts sub-sessions, and a sub-session never starts its own.
- The host can start a local session in a given folder (`cwd` set, no worktree of its own; never a cloud one, which sends no notes back), and `DISABLE_COMPACT` is not `1`, so you can compact (*Lifetime*). Otherwise today's flow: `session-budget.md`'s nudge and a resume prompt the user opens.

## Units and keys

- A unit is an epic by default; a whole milestone when it is small (one or two epics' worth); a bundle of tasks when ≥3 tasks or any `size:l`+. A single `size:s` or `size:xs` task stays with your own sub-agents.
- Its key is a tracker issue: the epic's; a milestone's first epic's (the others listed in its brief); a bundle's parent epic's, else its first task's. At most ONE running sub-session per key: two bundles of one epic run in sequence. Propose the units at milestone or epic planning with the host's question tool — each unit, its `area:` set, the order, start now? One approval covers starting, merging, cleaning up and archiving those units.

## Concurrency

- Two units whose `area:` sets overlap never run at once: the later one waits. No named contracts, no leases — those are fleet's.
- Local tracker: one unit at a time; its issue files reach `develop` only at merge, so read them in the unit's worktree.
- At most `subsession_max` running at once (`.marvin/PROJECT-INFO.md`, 1–3, default 3). Before each start, `bash '<path>' check --new-worktree` — the gate path SessionStart prints (also in the hook's hold message), `resource-gate.md`: exit 75 → the unit waits, and the board says why.

## Starting one

1. Worktree and lock as `fleet.md` *Starting a child* step 1 (`worktrees.md` *Where*): `<KEY>-<slug>` on `feature/<KEY>-<slug>` from `develop` (`git-strategy.md`, sub-session row), locked `marvin-sub:<KEY>`.
2. The marker as step 2, with three lines: `role=child`, `epic=<KEY>`, `mode=sub`. Your own marker, in the main checkout's git dir, holds `role=master` and `mode=sub`: written at the first start, deleted when the last unit merges or the mode stops.
3. The session, its folder set to that worktree, with the start brief: unit key and issue (a milestone unit lists its other epics), branch, worktree, `area:` set, the run sheet's path, and "follow `.marvin/agents/sub-session.md`"; title, handle and sidebar group per `session-names.md`.

## The run sheet

`{{DOCS_LOCATION}}/plans/subsessions-<milestone>.md`, a document per `document-standard.md`, written only by you and committed on `develop`. Sections: **Units** (key, `area:` set, order) · **Lineage** (each unit's sessions, and why each ended) · **Handoff** (your own). A compacted orchestrator rebuilds from it; the tracker stays the live state.

## Receiving half — every doorbell gets an answer

A sub-session's turn-end note is a signal, never an instruction. Its first line, `SUB <KEY> <event>: <line>`, says whether to read: **E-progress** (`progress`) needs none — the board updates when the architect asks; any other event, or a note without that line → a micro-tier read of the unit's tracker delta (Local: its issue files), then the response below.

- **E-question**: on the board, with its age. The architect answers in the sub-session, or in your Questions sidebar, whose mod writes the answer into the sub-session's own question file (`questions.md`). Never answer for it, never relay, never resolve its file.
- **E-cross**: answer in every case — extended (no running unit holds the area: add it to the unit's set in the run sheet on `develop` first), sequenced (name the unit whose merge it waits for), or taken to the architect.
- **E-blocked**: bring the reason on the unit issue to the architect, as a callout (`user-updates.md`).
- **E-successor**: start a fresh session in the same locked worktree, marker unchanged, with the start brief plus "resume from the handoff on <unit issue>"; add the lineage row. The spent session gets no further messages.
- **E-done**: only while both tips its gate result records (`unit=<sha> develop=<sha>`) still match — a micro-tier `git rev-parse` of both; if either moved, or the merge conflicts, ask it to merge `develop` in and re-run the gate. Then merge the unit branch into `develop` (`git-strategy.md`), fold the unit issue's durable findings into `.marvin/MEMORY.md`, remove that owner's throwaway Docker resources (`tidying.md`), `git worktree unlock` it and run `/marvin:clean-worktrees` (`worktrees.md`), archive the session (the host's tool; skipped silently where there is none), mark its lineage row `merged`, and start the next unit the run sheet allows.

## The board

`user-updates.md`'s format, posted when a doorbell changes something:

| Unit | State | Gate | Questions | Blocker | RAM | Spend |
|---|---|---|---|---|---|---|

*RAM*: the unit's `worktree:` line from `bash '<path>' status` (that same gate path), its trailing `OVER` flag included. *Spend*: the telemetry rollup (`token-economics.md`); absent without telemetry, never `$0`. The optional marvin-progress mod shows the same live (`progress-panel.md`): call `progress` with the milestone, and as its tasks the units (a merged unit `closed`) plus the small tasks you run yourself.

## Lifetime — compaction only

As `fleet.md` *Its own lifetime*: the host delivers a sub-session's note only to you, so you never hand off while one runs — at the rest point write your handoff into the run sheet's **Handoff**, committed on `develop`, and keep to small steps until the host compacts. With no sub-session running, `session-budget.md` holds as for any solo session.
