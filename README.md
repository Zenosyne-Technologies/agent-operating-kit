# Marvin — The Agentic Operating System

<p align="center">
  <img src="assets/marvin-logo-full.png" alt="Marvin — The Agentic Operating System. Plan · Brief · Orchestrate · Verify · Never Implement" width="520">
</p>

## ✨ At a glance

> **Give your AI software team an operating system — not another enormous prompt.**

| 🧠 **Marvin at the helm** | 🧭 **Fits your workflow** |
|---|---|
| A sharp, evidence-hungry orchestrator that plans, delegates and verifies — but never disappears into a bulk implementation. | Installs a lean, self-contained payload in any repo and works with **Linear, Jira, GitHub Issues or Local** tracking. |

| 🧰 **Ready to ship** | 🧪 **Built under pressure** |
|---|---|
| **13 skills + 2 commands** cover setup, upgrades, reporting, docs, stress testing, kit validation, clean-up, the Codex handover and fleet mode. | Proven across a 7-milestone SaaS build: **37 agent-built tasks**, each independently validated. |

<p align="center"><sub>✦ Self-hosting: Marvin is built and operated under the same rules it installs. ✦</sub></p>

**Marvin** is a reusable agentic operating system for AI-assisted software projects. Install it into a repo and that repo gets an orchestrator with a name, a personality and a memory — one who plans, briefs specialised sub-agents, sequences their work and verifies it, but never bulk-implements. It is for anyone running real software delivery through Claude Code and tired of "done" without evidence. [What Marvin is](https://zenosyne-technologies.github.io/agent-operating-kit/) has the full picture.

# Contents

- [At a glance](#-at-a-glance)
- [Install](#install)
- [Documentation](#documentation)
- [Contributing](#contributing)
- [Inventory](#inventory)
- [License](#license)

## Install

Marvin is served by the standalone **emprove** marketplace ([Zenosyne-Technologies/emprove-marketplace](https://github.com/Zenosyne-Technologies/emprove-marketplace)):

```bash
claude plugin marketplace add Zenosyne-Technologies/emprove-marketplace
claude plugin install marvin@emprove
claude plugin install token-telemetry@emprove   # optional cost-telemetry companion
claude plugin install marvin-progress@emprove    # optional live-progress mod (band, agents pane, fleet view)
```

Then, in a project folder, run `/marvin:install-agent-os` (or just ask: "install the agent operating kit into this project"). [Getting started](https://zenosyne-technologies.github.io/agent-operating-kit/start.html) walks through the first session, the PM tool choice, installing without the plugin, upgrading and Windows.

Both companions are optional and the install and upgrade skills offer them when absent: `token-telemetry` adds cost reporting, `marvin-progress` (a mod, which also needs `marvin` enabled) adds a live progress band, an agents pane and a fleet view. Restart Claude Code after installing either.

## Documentation

The docs site explains how Marvin works: **[https://zenosyne-technologies.github.io/agent-operating-kit/](https://zenosyne-technologies.github.io/agent-operating-kit/)**

- [Getting started](https://zenosyne-technologies.github.io/agent-operating-kit/start.html): install, the first session, PM tools, installing without the plugin, upgrading, the plugin's hooks, Windows
- Concepts: [the task lifecycle](https://zenosyne-technologies.github.io/agent-operating-kit/concepts/lifecycle.html), [sizing](https://zenosyne-technologies.github.io/agent-operating-kit/concepts/sizing.html), [escalation](https://zenosyne-technologies.github.io/agent-operating-kit/concepts/escalation.html), [around the loop](https://zenosyne-technologies.github.io/agent-operating-kit/concepts/around-the-loop.html), [fleet mode](https://zenosyne-technologies.github.io/agent-operating-kit/concepts/fleet.html), [CodeGuard rules](https://zenosyne-technologies.github.io/agent-operating-kit/concepts/codeguard.html), [agentic security](https://zenosyne-technologies.github.io/agent-operating-kit/concepts/agentic-security.html)
- [Settings](https://zenosyne-technologies.github.io/agent-operating-kit/settings.html): every `.marvin/PROJECT-INFO.md` key
- [Skills & commands](https://zenosyne-technologies.github.io/agent-operating-kit/skills.html): every skill and command the plugin ships
- [Guides](https://zenosyne-technologies.github.io/agent-operating-kit/reference.html): every guide in the installed cascade
- [Mods](https://zenosyne-technologies.github.io/agent-operating-kit/mods/index.html): what Marvin shows you in Claude Code
- [Releases](https://zenosyne-technologies.github.io/agent-operating-kit/releases/index.html): every version, its upgrade steps and its changes

The site is built from `site/` into `docs/` by `scripts/build-docs.sh`; see [Contributing](#contributing).

<!-- Maintainers: the inventory check in scripts/validate-kit.sh scans lines that are exactly three backticks, so the fence style used in this README is load-bearing. Re-run the gate after adding or removing any code block here. -->

## Contributing

`templates/` is the payload that gets installed into consumer projects; everything else — skills, commands, upgrade notes, the plugin manifest, this README — is kit machinery. Never blur the two: a change that helps one specific project belongs in that project's installed files, and only lessons that generalise get promoted into templates. `CLAUDE.md` holds the full extension rules — new activity docs, new tracker support, template line budgets, and the version and changelog bumps each change owes.

**This repo runs on the gitflow model its own payload ships** — `templates/marvin/agents/git-strategy.md` is the single owner of that model (branch table, tagging authority, semver, the release cut); it is not restated here. Concretely: `feature/AOS-<n>-slug` branches cut from `develop`, and the version bump plus annotated tag land on the `release/<version>` branch's cut to `main`. The factory is not self-installed, so it has no `.docs/` — its own release notes mirror the payload convention one level up, at `docs/release-notes/v<version>.md`, header contract and all; that file IS the annotated tag's message, and `scripts/validate-kit.sh` fails the release without it.

**Tags start at v0.22.0.** All 21 minor versions released through v0.21.0 shipped untagged — this repo has no git tags at all before that. Rather than fabricate history now (a tag's creation date can't be backdated honestly, and there is no `.docs/release-notes/` prose for those versions to serve as the tag message `git-strategy.md` requires — only the terse mechanical `upgrades/v*.md` deltas), tagging begins clean with the first release cut under this process. A retroactive backfill from `upgrades/v*.md` and the merge commits remains possible later, but deliberately isn't part of adopting gitflow — it would be its own tracked, reviewed piece of work, not a side effect of this one.

**The docs site is built, not hand-edited.** Its sources live in `site/`, with the page registry in `site/pages.json`; the Releases, Settings, Skills & commands and Guides pages are generated from the repo itself. Edit the source, run `bash scripts/build-docs.sh` and commit `docs/` with the change. `bash scripts/build-docs.sh --check` (validate-kit `docs-site`) fails on any stale, missing or orphan output. Screenshots follow `docs/images/README.md`.

Every PR must pass the static release gate and the twenty-seven test suites, plus the two mod gates (`claude plugin validate .`, `claude plugin test .`). CI runs them all on every push to `main`, `develop` and `release/**`, and on every pull request; the mod gates run in their own `mod` job, blocking on Claude Code 2.1.318 and 2.1.330 (pinned), plus a non-blocking `latest` canary:

```
bash scripts/validate-kit.sh
bash scripts/test-migrations.sh
bash scripts/test-session-hook.sh
bash scripts/test-context-budget.sh
bash scripts/test-claude-md-split.sh
bash scripts/test-whats-new.sh
bash scripts/test-worktree-sweep.sh
bash scripts/test-worktree-mark.sh
bash scripts/test-runs-sync.sh
bash scripts/test-docker-sweep.sh
bash scripts/test-hook-lib.sh
bash scripts/test-update-gate.sh
bash scripts/test-subagent-hooks.sh
bash scripts/test-brief-lint.sh
bash scripts/test-docker-lint.sh
bash scripts/test-ticket-lint.sh
bash scripts/test-style-plugins.sh
bash scripts/test-codex.sh
bash scripts/test-codeguard.sh
bash scripts/test-autoupdate.sh
bash scripts/test-placeholder-check.sh
bash scripts/test-build-docs.sh
bash scripts/test-agentic-lint.sh
bash scripts/test-persona-scope.sh
bash scripts/test-kit-manifest.sh
bash scripts/test-resource-gate.sh
bash scripts/test-harness-reminder.sh
bash scripts/test-prose-lint.sh
claude plugin validate .
claude plugin test .
```

The static gate's thirty-four checks: known placeholders only · template line budgets · manifests parse and the version is semver · the label registry's header matches its newest changelog row · this README's inventory matches the tracked payload in both directions · every tracker folder ships its full file set · no plugin-root references leak into the payload · the current version's upgrade notes exist · every consumer-bound template document carries its standard's header keys (`doc-headers`, fail-by-default) · the repo's own release note for the current version exists with a valid header and a scope that resolves to at least one issue key · the `.docs/` estate is self-contained — nothing under `templates/docs/` references `.marvin/` or names Marvin (`docs-self-contained`, fail-by-default) · no tracked file embeds a contributor's local home path — `/Users/<name>` or `/home/<name>` (`no-local-paths`, fail-by-default) · concrete model names appear in no template outside `model-profile.md` and `model-profile-codex.md` — whole-word, case-insensitive, plus `gpt-<digit>` anywhere (`model-names`, fail-by-default) · the kit core carries only upgrade-renderable placeholders and imports nothing, and the `CLAUDE.md` stub carries no kit rule and ends with the bare import (`kit-core-split`) · every shipped persona in `agents/` is in the install skill's persona list and is a legal `relevance:` value (`personas`) · `CHANGELOG.md` carries the current version's section, in the six fixed categories, one-line bullets only (`changelog`) · the user-update rules block is defined once and the Marvin output style embeds it verbatim (`style-sync`) · the harness digest is within 1500 bytes, embeds the user-update rules block verbatim, names only kit core `##` sections that exist, and the compaction-instructions constant and the reminder hook registration are present (`harness-sync`) · the plain-language guide is shipped, the kit core and the user-update rules name it, and the hook registration carries the prose lint (`plain-language`) · every hook script is registered under its event, the sub-agent hooks scoped to `^marvin:`, the brief lint to the Agent tool, the Docker lint and the resource gate to Bash, the ticket lint to the tracker-write tools, the persona scope to the write, Bash and read tools and the prose lint to Write, Edit and MultiEdit (`hooks-registered`) · the hook library's default context window equals the orchestrator window of every profile table in the model profile (`profile-window`) · every profile table in the model profile has the same column header and the same five tier rows (`profile-parity`) · the briefing template carries the per-session run layout literal the run-state hook gates on (`runs-layout`) · the briefing's prune allowlist quotes the hook library's session and key regexes verbatim (`run-patterns`) · every routed fleet event carries its `**E-<event>**` tag exactly once in both `fleet.md` and `fleet-child.md`, and the two guides' tag sets are equal (`fleet-pairs`) · the free-text `PROJECT-INFO.md` keys are quoted scalars (`frontmatter-quoting`) · every `claude plugin marketplace add` of a Zenosyne-Technologies repo names the emprove marketplace (`marketplace`) · the CodeGuard grading sentence is byte-identical in `codeguard.md`, the security stage of `validation-agent.md` and the Codex security lane (`codeguard-grading`) · the progress-panel contract's persona and gate table equals `hooks/progress/contract.ts` and the `agents/*.md` persona names, and the state contract declares `Gate` and `Tier` as `contract.ts` does (`progress-contract`) · every avatar key a persona declares is in the contract's costume or motion vocabulary, every colour a quoted `#RRGGBB`, every sprite a file under the plugin root within 30×28 cells with a hex-only palette (`persona-avatars`) · the GitHub Pages site in `docs/` is exactly what `site/` builds to, with no stale, missing or orphan output (`docs-site`, via `scripts/build-docs.sh --check`) · the kit's own agent surfaces (`skills agents commands output-styles templates hooks .claude-plugin`) pass the agentic lint, bar the justified entries in `scripts/lib/agentic-lint-allow.txt` (`agentic-lint`) · every persona in `agents/` declares `tools:` or `disallowedTools:` in its frontmatter (`persona-tools`) · every docs-estate path in `templates/` is written `{{DOCS_LOCATION}}/<rest>`, never a literal `.docs/` outside the check's exemption list (each with its reason) and never `{{DOCS_LOCATION}}` followed by anything but one `/` (`docs-paths`).

## Inventory

```
README.md                          this file
BOOTSTRAP.md                       pointer prompt at the install skill (plugin-less environments)
CHANGELOG.md                       categorised per-release briefs (Action needed · Added · Changed · Fixed · Removed · Security), newest first — read by /marvin:whats-new
hooks/*.json                         hook registration — SessionStart runs marvin-session-start.sh, marvin-runs-sync.sh --session-start, marvin-worktree-sweep.sh --hook and marvin-docker-sweep.sh --hook; PostToolUse (Write|Edit|MultiEdit) runs marvin-runs-sync.sh --post-tool and marvin-prose-lint.sh; PostToolUse + UserPromptSubmit run marvin-context-budget.sh; UserPromptSubmit + Stop run marvin-update-gate.sh; UserPromptSubmit runs marvin-harness-reminder.sh; Stop runs marvin-runs-sync.sh --stop; SubagentStart/SubagentStop (^marvin:) run marvin-subagent-rules.sh / marvin-subagent-gate.sh (+ marvin-worktree-mark.sh --subagent-stop and marvin-runs-sync.sh --subagent-stop); PreToolUse (Agent|Task) runs marvin-brief-lint.sh (also the generic sub-agent advisory); PreToolUse (Bash) runs marvin-docker-lint.sh and marvin-resource-gate.sh hook; PreToolUse (tracker-write MCP tools|Bash|Write) runs marvin-ticket-lint.sh; PreToolUse (Write|Edit|MultiEdit|NotebookEdit|Bash|Read|Grep|Glob) runs marvin-persona-scope.sh; `modules` names the hooks module hooks/register.tsx
scripts/marvin-session-start.sh      SessionStart hook body: version-drift check + the kit manifest line (drift as a count only, or no manifest yet) + the kit core `.marvin/CLAUDE.marvin.md`, the fallback for hosts that run no mods: inline in a `<marvin-kit-core>` block up to 7,168 bytes (the host keeps hook output inline only to 10,000 characters), a directive to Read the file above that (skipped when the hooks module marked the input; regular file, no symlink, ≤32 KB, a read cut off after 0.5 s) + the resource gate's path (`Resource gate: bash '<abs>'`, the line the guides send agents to) + the user-update rules block (only when the Marvin output style is not in effect), silent no-op outside a Marvin project
scripts/test-session-hook.sh         fixture-per-guard test suite for the SessionStart hook (the kit-core fallback's inline limit, directive, guards and the no-double-inject mark included), incl. inline mutation checks (CI runs it too)
scripts/marvin-context-budget.sh      PostToolUse + UserPromptSubmit hook body: the context ladder (70/80/90 % of the compaction window) and the 400k/700k budgets, the stricter speaking; never blocks, silent outside a Marvin project
scripts/test-context-budget.sh       behavioural tests for the context-budget hook, incl. an inline mutation section (CI runs it too)
scripts/validate-kit.sh              thirty-four-check static release gate (CI runs it on every PR)
scripts/migrate-v<version>.sh        executable layout migration — moves and stages files, prints a rename map, never edits content
scripts/test-migrations.sh           fixture-per-guard test suite for the migration scripts (CI runs it too)
scripts/mutate-migrations.sh         mutation harness — reverts one guard at a time and requires its fixture to fail
scripts/plan-claude-md-split.sh      read-only planner for the one-time v0.33.0 split — classifies each project-file line kit / near-kit / review / attribution / title / project
scripts/claude-core-history/        every always-loaded core the kit shipped at a tag (v0.22.0–v0.32.0) — the planner's reference set
scripts/test-claude-md-split.sh      planner fixtures P1–P8 plus inline mutation checks (CI runs it too)
scripts/whats-new.sh                 read-only aggregator: merges CHANGELOG.md briefs over a version range by category, Action needed first (backs /marvin:whats-new)
scripts/marvin-worktree-sweep.sh     removes the Marvin-marked finished agent worktrees under .claude/worktrees/ unless a scope check or one of nine keep guards (G1–G9) holds; backs the SessionStart sweep and /marvin:clean-worktrees (`worktree_sweep` on | check | off); `--at-risk` reports G8/G9 on every worktree, marked or not, and removes nothing
scripts/test-whats-new.sh            fixture suite for the aggregator, incl. inline mutation checks (CI runs it too)
scripts/test-worktree-sweep.sh       fixture suite for the sweep, incl. inline mutation checks (CI runs it too)
scripts/marvin-worktree-mark.sh      writes the Marvin-owned marker (git admin dir `marvin-owned`) for a marvin:* agent's isolation worktree on SubagentStop, or by hand for one the orchestrator made
scripts/test-worktree-mark.sh        fixture suite for the marker, incl. inline mutation checks (CI runs it too)
scripts/marvin-runs-sync.sh          SessionStart / PostToolUse (Write|Edit|MultiEdit) / SubagentStop / Stop hook body: carries run state from a session's checkout to the project's per-session run folder `.marvin/runs/<UTC start>-<session id>/` (symlink-refusing, git-ignored)
scripts/test-runs-sync.sh            fixture suite for the run-state sync, incl. inline mutation checks (CI runs it too)
scripts/marvin-runs-migrate.sh       moves a flat `.marvin/runs/<KEY>/` run folder into one legacy session folder (run by the upgrade skill's readiness step 6b; `--check` first; moves files, never edits content)
scripts/marvin-docker-sweep.sh       removes throwaway Docker resources of finished agent worktrees behind eight keep guards (D0–D7) (backs the SessionStart Docker sweep and /marvin:clean-worktrees)
scripts/test-docker-sweep.sh         fixture suite for the Docker sweep against a fake docker, incl. inline mutation checks (CI runs it too)
hooks/user-update-rules.txt          the user-update rules block, defined once — printed by the SessionStart hook, embedded by the output style
hooks/harness-digest.txt            the harness digest (≤1500 B): Marvin's rules and the user-update block, each line naming its kit-core section; added by the reminder hook on a cadence, after a compaction and on format drift
hooks/harness.ts                     the hooks module's compaction hook: a main-loop `session.compact` in a Marvin project adds summarizer instructions so the summary ends with a **Marvin state** section
hooks/harness.test.ts                harness suite through the engine: instructions on a Marvin main loop, none on sub-agent, non-Marvin or non-mod runs, the single `next` call
hooks/style-plugins.txt              registry of plugins that inject a competing output style (install/upgrade offer to disable them per user)
hooks/register.tsx                   the marvin hooks module (named under `modules` in the hook registration); registers the kit core section, the compaction hook (`hooks/harness.ts`: Marvin state kept by main-loop compactions) and the Questions sidebar's parts (its session.start hook also publishes the persona registry)
hooks/register.test.ts               test that the module hooks the question tools, run by `claude plugin test .` (CI job `mod`, on Claude Code 2.1.318 and 2.1.330)
hooks/kitcore.ts                     the kit core in force every turn: a `prompt.compose` hook appends `<session root>/.marvin/CLAUDE.marvin.md` as one `session` system-prompt section (`marvin:kit-core`; the session's worktree, not the main checkout; regular file inside that root, ≤32 KB, cached by mtime; none on a `bare` or `teammate` render, kept on an SDK host's `sdk-preset`), and `classic.SessionStart` marks the SessionStart hook's input, only when that section will be there, so its fallback stays quiet; the section opens with a drift NOTE when the core's sha256 differs from its line in `.marvin/kit-manifest` (still injected; no manifest, no note)
hooks/kitcore.test.ts                kit-core suite through the engine: present, absent, session root over the main checkout, oversized, symlink out of the root, not a file, mtime cache, failure isolation, bare/teammate/sdk-preset renders, the SessionStart mark only with the section
hooks/questions/store.ts             the question store: `.marvin/questions/Q<n>.md` files in the session's home (`$.session.root()`, never the shell's cwd; project-wide numbers claimed atomically in `<git common dir>/marvin-questions/`, never committed; HMAC fingerprint; secret refusal; no read, write or delete through a link); lists every non-bare worktree, home first, each row with its `location` (`home`, a path relative to home, else absolute) and its worktree's fleet epic (`fleetEpic`), a fleet child's epic question marked relay-only; `draftAnswer` signs an answer before it is written; `adoptQuestion` moves an open, untracked stray home byte for byte (rolled back when the copy does not verify, saying so when the copy could not be removed); `resolveQuestion` says `elsewhere` with the location, or resolves an untracked stray in place when take.ts allows
hooks/questions/tools.ts             the model's five tools `mcp__marvin__questions_open/get/list/resolve/adopt` (schemas in the prompt), served over the store; `list` rows carry `location`, and `mine: true` on a question this session asked; `resolve` returns `ok`/`gone` or refuses naming where the question is (adopt it, or resolve it from that worktree's session); `adopt` and an in-place resolve (only a stray this session asked, or an answered or gate one) ask take.ts
hooks/questions/store.test.ts        store suite: numbering, concurrent numbers (one and two worktrees), fingerprint, secret refusal, answer round-trip, resolve (`elsewhere`, `gone`, in place, never a tracked stray), link guards, fleet marker parity, the session-root anchor (a shell `cd` moves nothing), every worktree listed with its location (a broken one skipped), relay-only rows (a fleet child's epic only, never a mode=sub lane's), adopt (trusted and untrusted, answered and gate refused, a vanished worktree, rollback, a copy that cannot be taken back says so truthfully)
hooks/questions/tools.test.ts        tools suite through the engine: the five tools' registration, open/get, input refusal (incl. the brief limit), list scope and location, resolve (in place only for mine, answered or a gate; an open stray another session asked answers `elsewhere` and rings nobody), adopt (mine, a running asker refused by name, a refused adopt rings nobody), list rows marked `mine` only for this session's questions
hooks/questions/guard.ts             the write guard: denies the model's Write, Edit, MultiEdit and Bash calls that would write into any worktree's `.marvin/questions/` (only the mod writes there; reads, `git add` and commit stay allowed)
hooks/questions/guard.test.ts        guard suite: deny and allow fixtures for the tools and Bash forms, plus the hook end to end
hooks/questions/route.ts             answer routing, in order: the current session, a fleet master's own session (relay, only for a fleet child's epic question: its `epic` is its `fleetEpic`), another live asking session rung with a doorbell that carries no answer text (`Q<n> was answered in the Questions sidebar; your mod delivers it.`), a live successor session (`<git dir>/marvin-session`, written at session start, never committed), else the current session as an orphan; `deliversItself` is the one rule for when the answering session delivers it, read once by the pane's save, which records such an answer as delivered before it writes it (`recordSent`) and hands that reading to `deliverAnswer`; every session picks up the answered files it is due (`pickUpAnswers`: its own questions in any worktree, a sub-session's own worktree too; trusted, answered in that worktree, never a gate, each answer once)
hooks/questions/route.test.ts        routing suite: one test per branch (the asker's doorbell included), the not-running fall-through, no send toward a child on the relay, the session marker and its link refusal, pickup of my own question in another worktree and never of a copy, no answer delivered twice, the record written before the answer file and taken back when the write fails, delivery on the save's own reading of who delivers, a master ringing the asker of a question that is no fleet child's epic question
hooks/questions/start.ts             the plugin's one session.start hook: registers the five tools, writes the session marker, registers `/marvin-questions` (hint `[widget]`), clears the pane's state, reads the first list and publishes `marvin.personas` (each step on its own)
hooks/questions/card.ts              the card model, pure over a row: `stateOf` (waiting, gate, answered, untrusted; an open relay-only row is a gate), `WEIGHT`, `COLOR`, `LABEL`, `labelOf` (a relay-only card says `answer it at the fleet master`), `whereOf` (`in <location>`), `age`, `isStale`, `breadcrumbs`, the story steps and `sortCards` (most pressing first, then longest wait); the clock is passed in
hooks/questions/card.test.ts         card model suite: state from trust and status, a relay-only row, where a row lives, age buckets, breadcrumbs, the story step, card order
hooks/questions/story.ts             the story stepper as an Svg for desktop and mobile: five dots on a track with their labels (`storySvg`), and the same five dots with no labels for the band's one-line rows (`storyMini`); one concrete colour per state that reads on light and dark
hooks/questions/story.test.ts        story suite: five dots and labels in the size budget, labels at full strength and legible at the smallest drawn width, the mini stepper (five dots, no labels, 1 KB), concrete state colours, a raw colour or a fallback, an index outside the story held to its ends, nothing run or reached
hooks/questions/pane.tsx             the Questions pane (`marvin-questions`): each question a card (state, breadcrumbs issue › step › agent, age, the story line), home's first, the most pressing first, by epic for a fleet master, then other worktrees' under `Elsewhere`, each `in <location>`; a fleet child's epic question is read-only outside the master and the child (`answer it at the fleet master`), its save refused; expand for context, options (Recommended) and a free-text answer; rich cards on desktop and mobile, the same as text in the terminal and VS Code; `answer` records then delivers (another live asker's answer: `answer sent to the asking session; its mod delivers it`); a pickup runs on each refresh and on a peer message's arrival (`session.receive`), and a session polls while a question it asked waits; `/marvin-questions` toggles it (an unknown argument changes nothing and says so); `focusQuestion` opens it with one question expanded (where the band's rows land; it only ever expands); seated as a desktop widget (`placement: 'widget'`, Claude Code 2.1.330+) it draws a glance with nothing to click: the counts, the oldest wait and the three longest-waiting questions one line each (roomy in the session rail, as short as it can be anchored on the chat's edge), and `/marvin-questions widget` opens it asking for that seat; refreshed at session start, turn end, pane open and every 15 s while open, and drawn again once a minute while a question waits or gates, so the ages move on; nothing redraws it while an answer is typed (the draft kept per question outside any atom, a poll that finds the same list writes nothing, the pane's own beat waits while the open field holds text)
hooks/questions/band.tsx             the compact Questions pane above the chat: the prompt band segment `❓ <W> waiting · oldest <age> ▸` in the warning colour (with none waiting: `❓ 1 gate` / `❓ <G> gates`, permission colour; it counts the whole repo, a relay-only question as a gate; answered and untrusted are not counted), folded by default; a click unfolds it (the choice kept for the session) into `open pane` and one line per question, the most pressing first (state mark, `Q<n>` and brief, issue · agent when there is room, the story as five dots, the age), five at most and never more than the band's rows less two, then `+N more — open pane`; a row opens the pane with that question expanded; on Claude Code 2.1.318 one shared row `[next(e)][mine]`, from 2.1.330 its own row in the `AbovePromptList`, which marvin's list hook (`questionsLast`) moves last, below the other plugins' rows (the header never shrinks, what is beneath does; unfolded, that row is the first line of a column; Claude Code's own placeholder dropped; `next(e)` unchanged when nothing waits or gates)
hooks/questions/pane.test.tsx        pane and band suite on every surface: cards (state, origin, age, story), expand, answer by option and by text, gate refuses, untrusted, stale answer, secret refused, saved-not-delivered, an answer for a live asker, the `Elsewhere` group, a relay-only card refused, pickup polling and the doorbell's pickup, fleet groups, band waiting/gates/none and its repo-wide count, the band folded and unfolded (toggle and memory, mini rows, mini story, a row opens the pane, two overlapping presses of a row, the cap, ages moving on with the list unchanged), the widget (the glance, the rail and an anchored seat, dock and inline unchanged, an engine that names no seat, `/marvin-questions widget`, its ages moving on), the `questionsLast` unit test, the band order folded and unfolded on both engines (2.1.318 chain: a progress stand-in seated above and below; 2.1.330 list: composed with a marvin-progress stub carrying `progressFirst` and an `other` plugin stub, final order progress, other, ❓), the command toggle, the poll, typing never drawn over (keys, polls and the beat while the field holds text; the draft back after a fold), refresh on turn end
hooks/questions/test-world.ts        test-only in-memory repo of worktrees answering the store's `$` calls, with the session root apart from the shell's cwd, peer sends, corrupted writes, failing reads, writes and removes, and a hook just before and after a write (never imported by the module)
hooks/questions/take.ts              who may take a stray (`mayTake`, asked by `questions_adopt` and an in-place `questions_resolve`): not in home, untracked there, not a fleet child's epic question (its `epic` is its `fleetEpic`), and either asked by this session or its asker and that worktree's successor take no ring; the probe (`TAKEOVER`) says only that the asker was checked and nothing changes while it runs
hooks/questions/take.test.ts         take suite: my own stray, a live asker or successor keeps it, a gone asker gives it up, an empty asker, tracked and home refused, a fleet epic question refused from the question's own fleet epic (a mode=sub lane's may be taken), an unreadable index counts as tracked
hooks/progress/contract.ts          the progress-panel contract as pure data: personas, rungs, persona-to-gate map, avatar vocabularies, step text, band order (owner of the lists `progress-panel.md` cites; `progress-contract` holds the two equal)
hooks/progress/contract.test.ts     contract suite: personas, gate map, vocabularies, clean step text
hooks/progress/registry.ts          the persona registry: publishes `marvin.personas` at session start (tier, model and effort from the active `.marvin/agents/model-profile.md` table, frontmatter otherwise; gate and vocabularies from the contract; valid avatar fields only; a sprite inlined after a real-path check under the plugin root); null on a failed read
hooks/progress/registry.test.ts     registry suite: opus and fable profiles, unreadable profile, tolerant table parse, avatar fields dropped one at a time, sprite inlined, null on failure, the session.start publish
assets/avatars/                    persona sprite files an `avatar_sprite` names (none shipped yet; `persona-avatars` checks any that are)
types/index.d.ts                     the plugin's state contract (`PluginState.marvin`: the questions keys and `personas`, with the `MarvinPersonas` types the progress mod reads), named by the manifest's `types` field
output-styles/marvin.md              the Marvin output style (marvin:marvin), selected per project by outputStyle
scripts/lib/marvin-hook-lib.sh       shared hook library — bounded streaming JSON walker, transcript readers (incl. `mh_prompt_stats`: typed prompts, inputs since the last compaction and compactions in one pass), window resolution and level ladder, the effective `enabledPlugins` reader (`mh_enabled_plugins`)
scripts/test-hook-lib.sh             unit suite for the hook library, incl. inline mutation checks (CI runs it too)
scripts/marvin-update-gate.sh        UserPromptSubmit + Stop hook body: the user-update format gate (advise / block / off; U1–U4, and U5 long prose, advise only, silenced by `plain_language: off`)
scripts/test-update-gate.sh          behavioural suite for the update gate, incl. inline mutation checks (CI runs it too)
scripts/marvin-subagent-gate.sh      SubagentStop hook body: the marvin:* FINAL MESSAGE contract gate
scripts/marvin-subagent-rules.sh     SubagentStart hook body: the constant marvin:* rules block
scripts/test-subagent-hooks.sh       behavioural suite for both sub-agent hooks, incl. inline mutation checks (CI runs it too)
scripts/marvin-brief-lint.sh         PreToolUse hook body: brief lint for marvin:* dispatches, a one-line advisory for generic sub-agent dispatches, plus the wind-down context line
scripts/marvin-harness-reminder.sh   UserPromptSubmit hook body: the harness reminder — adds the digest every `harness_reminder` prompts you type (3–50, `off`, default 10; task notifications, session messages and other synthetic turns do not count), on the first prompt after a compaction and, unless `update_gate` is `off`, when the last reply failed U1–U3 or U5; stateless, one pass over the transcript
scripts/test-harness-reminder.sh     behavioural suite for the harness reminder (cadence of typed prompts, count-once, compaction, drift, loose values, spoofed tool-input JSON, digest escaping, a 120 MB or unreadable transcript, linked worktree; CI runs it too)
scripts/marvin-prose-lint.sh         PostToolUse (Write|Edit|MultiEdit) hook body: the plain-language advisory on handbook pages — measures only the text a write added (an Edit in its file context), reports up to 10 `path:line — n words` / `n sentences in one paragraph` findings; advise only, never blocks, silent when `plain_language` is `off`
scripts/test-prose-lint.sh           behavioural suite for the prose lint (added-text measuring, Edit and MultiEdit placement, caps, sub-agent calls, guards, incl. inline mutation checks; CI runs it too)
scripts/test-brief-lint.sh           behavioural suite for the brief lint, incl. inline mutation checks (CI runs it too)
scripts/marvin-docker-lint.sh        PreToolUse (Bash) hook body: Docker lint — advice on unlabelled Docker resources, compose without -p, throwaway MySQL/MariaDB with binary logging on
scripts/test-docker-lint.sh          behavioural suite for the Docker lint, incl. inline mutation checks (CI runs it too)
scripts/marvin-resource-gate.sh      the machine-wide resource gate — `run [--wait <s>] -- <cmd…>` (one heavy run at a time across every Marvin project: mkdir lock + FIFO tickets, exit 75 with `QUEUED:` or `HELD:` as a wait), `check [--new-worktree]`, `status` (queue, free memory, stack slots, per-worktree Docker memory; DATA), and `hook`, the PreToolUse (Bash) body that holds a heavy command run outside the queue (resource_gate block / advise / off); a free-memory floor on the host and in the Docker VM, stack slots held until `down`, the 10 % flag, the memory snapshot the progress panel reads; every docker call bounded (timeout, gtimeout or a shell guard); only a holder's leading command words and 64-byte safe names cross projects; never kills, stops or removes anything
scripts/test-resource-gate.sh        behavioural suite for the resource gate (RAM readers, queue and stale holders, re-entrancy, stack slots, check, status, snapshot, the hook) against stubbed docker, vm_stat, sysctl and /proc/meminfo, incl. inline mutation checks (CI runs it too)
scripts/lib/marvin-shell-split.awk   the shell word and simple-command splitter, copied verbatim from the Docker lint; the resource gate's hook parses commands with it
scripts/marvin-ticket-lint.sh        PreToolUse (tracker writes) hook body: ticket lint — required dimensions, registry values, size/severity only in prose (ticket_lint block / advise / off)
scripts/test-ticket-lint.sh          behavioural suite for the ticket lint, incl. inline mutation checks (CI runs it too)
scripts/marvin-persona-scope.sh      PreToolUse (Write|Edit|MultiEdit|NotebookEdit|Bash|Read|Grep|Glob) hook body, marvin:* sub-agents only: persona scope — read-only personas write only their run folder, no sub-agent writes an agent-config path or reads or overwrites a credential path; paths are classified from the git-rooted project and Unicode-case-folded, agent-config folders count at any depth, git internals (`.git` of every worktree, `--template`/`--separate-git-dir`, any git config write outside an inert-key allowlist, `git sparse-checkout`) and the user-level git config and a manifest re-record count as agent config, git's output files (`--output`, `-o`, `bundle create`) and editor or sqlite3 file arguments count as writes, the stricter setting of every candidate root applies (a tracked PROJECT-INFO.md missing on disk is block), file tools are fully checked and Bash is best-effort, time-budgeted and capped at 128 KiB (a name-checked heredoc body at 16 KiB) (persona_scope block / advise / off)
scripts/test-persona-scope.sh        behavioural suite for the persona scope (a fixture per rule and mode, path normalisation, worktree checkouts, fail-closed parsing), incl. inline mutation checks (CI runs it too)
scripts/marvin-kit-manifest.sh       the committed kit integrity manifest: `record <root> <kit_version>` writes `.marvin/kit-manifest` (sha256 of `.marvin/CLAUDE.marvin.md` and `.marvin/agents/**`, CRLF-normalised, sorted; refuses symlinks), `check <root>` prints only `changed|missing|extra <path>` or `no-manifest` (rc 0/1/4), never content; run by the install and upgrade skills and the SessionStart hook
scripts/test-kit-manifest.sh         behavioural suite for the kit manifest (record/check round-trip, drift, symlink and FIFO refusal, pulled upgrade, fresh clone, worktree, CRLF), incl. inline mutation checks (CI runs it too)
scripts/marvin-style-plugins.sh      read-only finder of enabled competing style plugins (run by install/upgrade)
scripts/test-style-plugins.sh        fixture suite for the finder, incl. an inline mutation check (CI runs it too)
scripts/build-docs.sh               builds the GitHub Pages site in `docs/` from `site/` (`--check` verifies it is fresh; the `docs-site` gate runs it)
scripts/lib/build_docs.py          the docs-site generator: markdown subset renderer, page registry, shell, build and `--check`
scripts/test-build-docs.sh         behavioural suite for the generator, incl. mutation checks (CI runs it too)
site/                              docs-site sources: the page registry, the HTML shell, page bodies, `assets/` (output is committed in `docs/`)
scripts/marvin-codex.sh              the only door to the Codex companion (codex-companion.mjs): locates it; `check` (is Codex usable?) answers with one status line; `run <lane>` submits one guarded lane job (handover, astra, effort ceiling, write-evidence only on review/security) and waits under a wall-clock budget; `result <id>` resumes a pending job
scripts/test-codex.sh                fixture suite for marvin-codex.sh with a fake node on PATH (CI runs it too)
scripts/marvin-codeguard.sh          read-only CodeGuard install/enable check — `ready` / `disabled` / `not-installed` / `error <reason>` (run by the install and upgrade skills)
scripts/test-codeguard.sh            fixture suite for it, incl. an inline mutation check (CI runs it too)
scripts/marvin-autoupdate.sh         `check` / `enable` of Claude Code's plugin auto-update for the emprove marketplace in the project's `.claude/settings.json` — `on` / `off` / `declared` / `absent` / `error <reason>` (run by the install and upgrade skills, `enable` only after a yes)
scripts/test-autoupdate.sh           fixture suite for it with a stub `claude`, incl. an inline mutation check (CI runs it too)
scripts/marvin-placeholder-check.sh  read-only check that no install-time {{PLACEHOLDER}} is left in the installed kit files (run by install/upgrade as their last check)
scripts/test-placeholder-check.sh    fixture suite for it: the real templates rendered, each leftover form, scope and symlink cases, inline mutations (CI runs it too)
scripts/marvin-agentic-lint.sh       read-only agent-surface lint (`[--diff <base>] [--allow <file> [--strict-allow]] <path>...`): hidden Unicode, bidi, tag and control chars, base64 runs, shared secret patterns, runtime fetches, curl|sh, unconfirmed installs, agents without tools (no fence exempts any line), unpinned plugin/MCP sources and risky settings judged on python3's JSON parser (unparsed JSON or no usable python3 fails closed as `json-unparsed`); prints `<file>:<line> <rule-id>` only (validate-kit `agentic-lint` runs it on the kit's tracked files under `--strict-allow`)
scripts/lib/secret-patterns.txt      the shared secret-pattern list (`<id><TAB><ERE>`): read by the agentic lint; the questions store's `SECRETS` keeps the same ids
scripts/lib/agentic-lint-allow.txt   the justified `<file>:<line> <rule-id>` entries validate-kit's `agentic-lint` suppresses
scripts/test-agentic-lint.sh         behavioural suite for the agentic lint (a fixture per rule, both hidden-content paths, the store id parity, the questions brief-limit parity), incl. inline mutation checks (CI runs it too)
upgrades/v*.md                     per-release consumer-visible upgrade steps — the upgrade skill walks them in order
agents/*.md                        Marvin's fifteen sub-agent personas, shipped with the plugin (marvin:* namespace, tier-bound models) — incl. validator-visual, the micro-tier developer-micro, the five escalation rungs (escalation-small-xhigh, -high, -xhigh, -max, -frontier) and the Codex forwarder codex; each declares its progress-panel avatar (`avatar`, `avatar_color`, `avatar_motion`) and its least-privilege key (`tools:`, or `disallowedTools:` for the four read-only personas) in its frontmatter
commands/*.md                      two commands: /marvin:info (state report) and /marvin:play (bounded play scenario dispatcher)
scenarios/*.md                     the shared bounded-execution contract plus six scenarios: research-solo, research-deep, quick-fix, taskforce, bug-hunt, visual-sweep
templates/
  CLAUDE.project.md                consumer-owned stub that seeds the project's root instructions file — facts, project rules, the bare kit-core import last
  settings.json                    attribution policy for commits/PRs — ships the "Emprove Marvin (Claude)" branded trailer; install blanks it to disable, or skips it to keep default
  marvin/
    CLAUDE.marvin.md               kit-owned always-loaded core rules (installed to .marvin/, imported by the project file, kept in the system prompt every turn by the hooks module, refreshed on upgrade)
    PROJECT-INFO.md                project meta page — YAML frontmatter machine contract + human body (installed to .marvin/PROJECT-INFO.md)
    MEMORY.md                      Marvin's self-managed project-memory skeleton (installed to .marvin/MEMORY.md)
    LICENSE                        self-scoped PolyForm Noncommercial notice for the kit files (installed to .marvin/LICENSE)
  marvin/agents/
    briefing.md                    how to write any sub-agent brief
    document-standard.md           document header keys, index-row format, and the .docs/ crawl protocol
    git-strategy.md                the single source of truth for git — gitflow branches, tagging authority, semver, the release cut
    escalation.md                  round signals — converging, stuck, whack-a-mole, bloat, loop, cost blowout — their precedence, the round cap, and the Rethink step
    escalation-ladder.md           the escalation climb — micro → small tier-up, the small tier's xhigh rung, then high → xhigh on the heavy tier's model → the ask-at-max gate (max recommended, frontier opt-in in the `opus` profile, `max` only in `fable`) → stop at the user
    model-profile.md               the version's two model profiles (`opus` default, `fable`) — tier → concrete model → context window → default effort each — the profile-dependent Phrases, shared model-specific rules, per-profile validated-set statement
    model-profile-codex.md         the Codex lanes' profile — tier → Codex model → default effort per lane, the Astra and effort-ceiling rules, validated-set statement (read by marvin-codex.sh)
    session-budget.md              how long a session runs — the 400k / 700k budgets, the 70 / 80 / 90 % context ladder, the stop-and-compact nudge, the handoff
    agentic-skills.md              OWASP Agentic Skills Top 10 for projects that build skills, agents, commands, hooks, plugins or MCP servers — one paraphrased line per AST01..AST10 mapped to an agentic-lint rule id or validator check, and the security validator's lint-then-checklist step
    guardrails.md                  the DO NOT framework — four dispositions, the escalation chain, a generic baseline table, per-persona additions
    information-guide.md           the dynamic rule system — what earns a file, tagging, index, briefing duty, lifecycle
    information-severity.md        the four severity levels, their reading obligations, and the severity × relevance matrix
    label-syntax.md                versioned label registry (dimensions incl. sizing, backfill rule, changelog)
    planning-research.md           size-gated planning: size:m build decomposition, size:m+ brief falsifier, size:l/xl plan-validation + solution research
    validation-agent.md            BA + security validator personas, E2E hook
    visual-validation.md           visual/design validator persona — surface resolution, capture + degradation ladder, generic design checklist, severity, reporting
    codex.md                       Codex handover — consent switch, validation strategies and lanes, four-eye verdict merge, auto-debug tollgates, the Codex build ladder, fallback
    codex/                         the six Codex lane briefs, each a self-contained Codex prompt ending in its pinned JSON output: plan.md review.md security.md design.md diagnose.md build.md
    documentation-agent.md         post-task documentation scope
    ticket-filing.md               who writes to the tracker, filed vs reported, ledger duty (rules: intake-guide.md)
    intake-guide.md                authoritative tracker-neutral filing rules (taxonomy, severity, hierarchy, templates, QA sweeps); the in-tracker guide is its mirror
    ponytail.md                    small-model micro-task profile
    reporting.md                   collect-once render-many report definitions (digest, close-out, stakeholder)
    security.md                    secrets, dependency vetting, and security-surface discipline
    codeguard.md                   CodeGuard rules on top of the kit checklist when security_rules: codeguard — availability, rule selection, builder and validator use, the Codex lane's Rules block, grading, license
    token-economics.md             telemetry contract — cost queries, pricing rule, context sidecar
    progress-panel.md              optional marvin-progress mod contract — run-path grammar, persona-to-gate table, step text, avatars, shared band, fleet status file
    worktrees.md                   agent worktree location (reached by path or `git -C`, never `cd`), push cadence, the sweep's when/what, WORKTREE: handover line
    session-recovery.md            the session's worktree vanished mid-task — recreate from its branch, re-check the branch, confirm run state in the project, never mark, report
    fleet.md                       fleet master — program plan and decision log, leases, starting and locking a child, doorbells and the board, the receiving half of every routed event, epic merges, successors
    fleet-child.md                 fleet child — the doorbell line, the sending half of every routed event, relay verification, shared files, the compaction budget, the epic merge gate
    sub-sessions.md                sub-session orchestrator — when the mode applies, units and keys, concurrency, starting a unit, the run sheet, the receiving half of every doorbell event, merge and clean-up, the board, compaction only
    sub-session.md                 sub-session — one unit's session: the SUB doorbell, the sending half of every event, questions answered from either sidebar, the budget and unit merge gate (cited from fleet-child.md)
    resource-gate.md               machine-wide gate for heavy runs — what counts as heavy, run/check/status, exit 75 as a wait, stack slots held until down, the free-memory floor vs the 10 % flag, its settings
    tidying.md                     Docker labels, naming, who removes what and when, the backstop sweep, binary logging off for throwaway databases
    user-updates.md                orchestrator-to-user message formats — emoji legend, shipped table, issue callout, Next / Open questions tail
    plain-language.md              how Marvin writes — short plain sentences in the reader's own language (after ASD-STE100), what never changes, which language each text uses, the `plain_language` setting and what the drift measure counts
    session-names.md               session titles — identity by role, the live state prefix and its precedence, the stage list, rename-on-change, the fleet's sidebar group, the silent fallback
    questions.md                   the Questions sidebar protocol — when to open a question, brief/context/options, the no-secrets patterns, `Q<n> answer:` and orphan handling, one sidebar for every worktree (child sessions' questions, fleet epic questions answered at the master), adopting and resolving strays, consent mirrors, the commit rule, the fallback without the mod
    handbooks.md                   three-audience Obsidian handbook system — page format, discovery by sources, index rule
  docs/                            the .docs/ taxonomy seeds — every folder gets one lowercase index.md
    index.md                       root index: crawl entry point, sub-folder table, where-a-new-document-goes rule
    plans/index.md                 decided work not yet finished
    researches/index.md            what investigations established
    refactor/index.md              identified technical debt and the cleanup it calls for
    future/index.md                deliberately deferred ideas
    information/index.md           the project's dynamic rule system (adds severity + relevance columns)
    handbooks/index.md             handbooks parent index: the three audience sub-folder rows
    release-notes/index.md         one document per released version, mirroring that version's annotated tag
    handbooks/audience-index.md    generic handbook ToC skeleton (installed ×3 as developer|user|admin/index.md)
    handbooks/developer/screens/index.md  screen catalog — the declared UI surfaces (route, how to reach, breakpoints) the design/visual review resolves against
  pm/
    INSTALL.md                     factory-side PM subsystem reference: selection, sensecheck, project-key flow (NOT installed)
    linear/
      intake-structure-brief.md    agent brief that creates labels + intake guide
      tracker-config.md            4/4 levels native; severity → Linear Priority
      stats-collection-brief.md    label-dimension stats snapshot (schema v4, tokens section with its state) to .marvin/reports/
    jira/
      intake-structure-brief.md    agent brief that seeds the label taxonomy + intake guide
      tracker-config.md            3/4 levels + virtual-milestone rule; severity → Jira Priority / JSM Impact
      convert-milestones-brief.md  dispatchable when the v2 connector adds release creation: milestone labels → releases
      stats-collection-brief.md    label-dimension stats snapshot (schema v4, tokens section with its state) to .marvin/reports/
    github/
      intake-structure-brief.md    agent brief that seeds labels via gh CLI + a pinned intake guide issue
      tracker-config.md            4/4 levels native; no priority/estimate field to mirror
      stats-collection-brief.md    label-dimension stats snapshot (schema v4, tokens section with its state) to .marvin/reports/
    local/
      intake-structure-brief.md    agent brief that scaffolds .docs/project-management/ + a file-local intake guide
      tracker-config.md            4/4 levels via files; labels in frontmatter, no native fields to mirror
      stats-collection-brief.md    label-dimension stats snapshot (schema v4, tokens section with its state) to .marvin/reports/
```

## License

Marvin — The Agentic Operating System is **dual-licensed**.

**Non-commercial use is free.** Use, modify, and share the kit under the [PolyForm Noncommercial License 1.0.0](LICENSE) for any noncommercial purpose — personal projects, study, research, and use by nonprofits, educational institutions, and government bodies, as the license spells out. Because Marvin copies its `templates/` payload into the projects it sets up, those installed files carry the same license.

**Commercial use requires a commercial license.** Any commercial purpose — including use inside a business, even internally — needs a separate commercial license from the copyright holder, Emprove Services Kft. (maintained by Zenosyne Kft.). To arrange one, open an issue on this repository titled **"Commercial license"** and we'll follow up.

This is a *source-available* license, not an OSI-approved open-source one: it deliberately restricts commercial use, and the copyright holder retains all commercial rights. Contributions are welcome under the terms in [CONTRIBUTING.md](CONTRIBUTING.md).
