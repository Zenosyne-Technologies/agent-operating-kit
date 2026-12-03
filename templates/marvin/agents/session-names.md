---
doc: Session names
type: reference
status: active
summary: How every Marvin session titles itself — identity by role, the live state prefix and its precedence, the stage list, when to rename, the fleet's sidebar group and the silent host fallback.
updated: {{INSTALL_DATE}}
---

# Session names

Every Marvin session titles itself `<state> <identity>`, with the host's session-title tool, so the sidebar shows what a session works on and who waits on the user. Titles are not messages: the update gate does not check them.

## Identity and handle

| Session | Identity | Handle (`[a-z0-9-]`, at most 24) |
|---|---|---|
| Fleet master | `⚓ Fleet · <milestone>` | `fleet-<milestone>` |
| Fleet child | `<EPIC-KEY> · <epic name> · #<gen>` | `<key>-<gen>`, e.g. `aos-265-2` |
| Sub-session orchestrator | `Sub-sessions · <milestone>` | `subs-<milestone>` |
| Sub-session | `<KEY> · <unit name> · #<gen>` | `<key>-<gen>` |
| Solo, on a tracker issue | `<KEY> · <issue name>` | `<key>` |
| Solo, no issue | `Marvin · <topic>` | the host's default |

`#1` is a fleet epic's first child, or a unit's first sub-session; each successor counts up. A handle is the key lower-cased, `-`, the generation.

## State prefix

When several states hold, the first in this list wins:

1. `❓ Q<n>`: waiting on the user for question `Q<n>` (`questions.md`); the oldest open one, or `FLEET-Q<n>` where the sidebar is not loaded. The master, or a sub-sessions orchestrator, shows `❓<count>`, its children's open questions.
2. `⚠️ blocked`: stuck on something other than a question (a cross-epic lease, an outside blocker).
3. `✅ done`: the epic is finished and has asked to merge, or the issue is Done.
4. `⏭️ handed off`: an ended child whose successor has taken over.
5. `⏳ <stage>`: working; `<stage>` is one of `plan · build · validate · docs · release · compact`.

Examples: `⏳ build · AOS-265 · Auth rework · #1`, `❓ Q7 · AOS-265 · Auth rework · #1`, `❓3 ⚓ Fleet · m-0-43`.

## When to rename

- Only when the state or stage changes, never on a timer or every turn.
- Know the state without polling: the stage is the lifecycle gate you just passed (`.marvin/CLAUDE.marvin.md`), the question is the one you opened or resolved, blocked and done are events you recorded. Keep the last title you set and skip a rename that would repeat it.
- Opening a question re-titles to `❓ Q<n> …`; resolving it re-titles to the state that now holds.

## Fit and truncation

A title is at most 60 characters. Cut only the name part, at a word boundary, ending in `…`; the state prefix, key and `#<gen>` are never cut.

## Fleet and sub-session grouping

- The master — in sub-session mode, the orchestrator — sets each child's title and handle when it starts the child, and again for a successor (`#<gen+1>`; the old child's title becomes `⏭️ handed off …`).
- At fleet start the master creates a sidebar group `Fleet · <milestone>` (at its first sub-session, the orchestrator: `Sub-sessions · <milestone>`) with the host's sidebar-group tools, places itself first and moves every child and successor into it. It stores no group id: it finds the group by that name each time (a name already there is reused, never duplicated), so a fresh master after compaction needs nothing recorded.

## Fallback

Where the host cannot rename or group sessions, skip this guide silently: nothing blocks, and the doorbells, the board and the questions sidebar still carry the keys.
