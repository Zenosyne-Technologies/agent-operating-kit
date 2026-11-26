---
doc: Progress panel contract
type: reference
status: active
summary: The seam with the optional marvin-progress mod — run-path grammar, persona and gate table, when to call progress, step text, avatars, the shared band and the fleet status file.
updated: {{INSTALL_DATE}}
---

# Live progress panel contract

The one description of the seam between the kit and the optional `marvin-progress` plugin (tools `mcp__marvin-progress__progress` and `mcp__marvin-progress__step`; panes `marvin-agents`, `marvin-fleet`; commands `/marvin-agents`, `/marvin-fleet`). Machine-readable owner of every list below: `hooks/progress/contract.ts` in the marvin plugin.

**Absent means nothing happens: nothing warns, no rule changes.** Every rule here is for the mod's reading and for the orchestrator's use of its tools when they exist.

## Run path and gate

The mod reads each `marvin:*` brief for the agent's own write path: the repo-relative run path whose persona segment equals `subagentType` (`briefing.md` item 11 owns the layout; not restated). It splits the filename with the known persona and rung lists (rungs: `small-xhigh high xhigh max frontier`), then maps persona to gate by the lifecycle line in `CLAUDE.marvin.md`. `validate-visual` is advisory; `none` is a support run under its key. One row per persona; the `progress-contract` check compares this table with `contract.ts`:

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

A validator's verdict is its `VERDICT:` line, owned by `validation-agent.md` and cited here, never defined.

## The orchestrator's calls

Call `progress` only when the tool is in your tool list: at milestone or epic start, on a re-plan, at task close and at epic end. Never per gate; the mod derives gates from the runs. Pane costs are live estimates, never report figures (`token-economics.md`).

## Step text

At spawn the mod appends to every `marvin:*` brief the one-line step-reporting text (`STEP_TEXT` in `contract.ts`). It holds no reserved line token (`<TOKEN>:`) and no `.marvin/runs/` path, because the sub-agent gate and the run-state sync read the brief as rewritten.

## Avatars

A persona declares its crab in its own frontmatter: `avatar` (costume), `avatar_color` (`#RRGGBB`), `avatar_motion`, `avatar_sprite` (plugin-root-relative, at most 30x28 cells, palette `char: #RRGGBB`). Vocabularies: `COSTUMES` and `MOTIONS` in `contract.ts`. Fallback, per field: declared, then the tier default, then the generic crab. The marvin plugin publishes `marvin.personas`: `{ version, profile, personas: [{name, tier, model, effort, gate, avatar?, avatar_color?, avatar_motion?, sprite?}], rungs, costumes, motions, step_text }`; the mod parses no kit file.

## Shared band

Every mod drawing above the prompt in a Marvin session draws one row of its own segment plus `await next(e)`: progress first (`[mine][next]`), the open-questions sidebar last (`[next][mine]`). A mod with nothing to show returns `next(e)`. The questions segment is never cut.

## Fleet seam

The fleet role marker is `fleet.md`'s (`marvin-fleet`, in the git dir). The mod's own status file, `<git-dir>/marvin-progress.json`, is written and read only by the mod.
