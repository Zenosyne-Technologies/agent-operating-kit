---
doc: Progress panel contract
type: reference
status: active
summary: The seam with the optional marvin-progress mod — run-path grammar, persona and gate table, when to call progress, step text, avatars, the shared band, the fleet marker mode and sub-session pane.
updated: {{INSTALL_DATE}}
---

# Live progress panel contract

The one description of the seam between the kit and the optional `marvin-progress` plugin (tools `mcp__marvin-progress__progress` and `mcp__marvin-progress__step`; panes `marvin-agents`, `marvin-fleet`; commands `/marvin-agents`, `/marvin-fleet`). Machine-readable owner of every list below: `hooks/progress/contract.ts` in the marvin plugin.

**Absent means nothing happens: nothing warns, no rule changes.** Every rule here is for the mod's reading and for the orchestrator's use of its tools when they exist.

## Run path and gate

The mod reads each `marvin:*` brief for the agent's own write path: the repo-relative run path whose persona segment equals `subagentType` (`briefing.md` item 11 owns the layout; not restated). It splits the filename with the known persona and rung lists (rungs: `RUNGS` in `contract.ts`), then maps persona to gate by the lifecycle line in `CLAUDE.marvin.md`. `validate-visual` is advisory; `none` is a support run under its key. One row per persona; the `progress-contract` check compares this table with `contract.ts`:

| Persona | Gate |
|---|---|
| marvin:developer | build |
| marvin:developer-small | build |
| marvin:developer-micro | build |
| marvin:escalation-small-xhigh | build |
| marvin:escalation-high | build |
| marvin:escalation-xhigh | build |
| marvin:escalation-max | build |
| marvin:escalation-frontier | build |
| marvin:validator-completion | validate-completion |
| marvin:validator-security | validate-security |
| marvin:validator-visual | validate-visual |
| marvin:documenter | document |
| marvin:ponytail | none |
| marvin:researcher | none |
| marvin:codex | none |

A validator's verdict is its `VERDICT:` line, owned by `validation-agent.md` and cited here, never defined. `marvin:codex` validator lanes emit no `VERDICT:` and map to no gate, so Codex runs tick no stage.

## The orchestrator's calls

Call `progress` only when the tool is in your tool list: at milestone or epic start, on a re-plan, at task close and at epic end; under `mode=sub` its tasks are the units (a merged unit is `closed`) and its own small tasks. Never per gate; the mod derives gates from the runs. Pane costs are live estimates, never report figures (`token-economics.md`).

## Step text

At spawn the mod appends to every `marvin:*` brief the one-line step-reporting text (`STEP_TEXT` in `contract.ts`). It holds no reserved line token (`<TOKEN>:`) and no `.marvin/runs/` path, because the sub-agent gate and the run-state sync read the brief as rewritten.

## Avatars

A persona declares its crab in its own frontmatter: `avatar` (costume), `avatar_color` (quoted `"#RRGGBB"`), `avatar_motion`, `avatar_sprite` (plugin-root-relative). A sprite file is palette lines `<char>: #RRGGBB`, one blank line, then rows of one character a cell (a character with no palette line is empty), at most 30x28. Vocabularies: `COSTUMES` and `MOTIONS` in `contract.ts`; the `persona-avatars` check holds every declaration to them. Fallback, per field: declared, then the tier default, then the generic crab.

At session start and on every reload the marvin plugin publishes `marvin.personas`: `{ version, profile, personas: [{name, tier, model, effort, gate, avatar?, avatar_color?, avatar_motion?, sprite?}], rungs, costumes, motions, step_text }`, each `name` as `marvin:<name>`. Tier and model come from the `model-profile.md` table `model_profile` names (the `opus` profile when unset), effort from the persona; an invalid avatar field is left out alone, and a sprite is inlined, never a path. Outside a Marvin project, or with the profile unreadable, it still publishes, from persona frontmatter, `profile` empty; a failed read publishes null. The mod reads no kit file except `briefing.md`, for the run-sync literal that marks a Marvin session, and vendors `hooks/progress/contract.ts` verbatim, so changing that file needs a mod release.

## Shared band

Every mod drawing above the prompt in a Marvin session draws its own segment, progress before the open-questions sidebar. Where Claude Code hands every mod one shared row, a segment is drawn with `await next(e)` beside it: progress first (`[mine][next]`), the sidebar last (`[next][mine]`). Where it gives each mod a band row of its own, stacked by `AbovePromptList`, the progress mod hooks that list to keep its row above the sidebar's. A mod with nothing to show returns `next(e)`. Claude Code's own placeholder (a `next(e)` of `{ type: 'engine' }`) is dropped, never nested. The questions segment is never cut.

## Fleet and sub-session seam

The role marker is `fleet.md`'s (`marvin-fleet`, in the git dir); its `mode` line (`MARKER_MODES` in `contract.ts`) reads `sub` only as an exact `mode=sub`, absent or other is fleet. Under `mode=sub` the pane is titled `Sub-sessions · <milestone>` (`SUB_PANE_TITLE`), a row per unit; the mod reads RAM from `<main git-dir>/marvin-resource.json`, never running the gate script, and writes only its own `<git-dir>/marvin-progress.json`.
