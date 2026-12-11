# Changelog

What changed in each Marvin release, newest first, in fixed categories — Action needed is what you must do after upgrading. Ask Marvin "what's new" (`/marvin:whats-new`) for the changes between your project's version and the latest. Full release notes: `docs/release-notes/`.

## [0.53.0] — 2026-12-11

### Added
- `questions_adopt`: moves a stray question the session asked from another worktree into its home, byte for byte, and keeps it trusted. It never runs `git rm` or `git add` in another worktree (AOS-465).
- The Questions pane's **Elsewhere** group: questions from other worktrees, each with `in <location>`. A fleet child's epic question shows read-only with "answer it at the fleet master" (AOS-466).
- `questions_list` rows carry `location`, and `mine: true` for the questions this session asked (AOS-463).

### Changed
- The questions mod anchors to the session's own folder (`session.root`), not the shell's cwd. A `cd` moves nothing (AOS-462).
- The sidebar, band and tools cover every worktree of the repo, home first (AOS-463).
- An answer given in any sidebar reaches the asking session. A doorbell carries no answer text, and the asker's own mod picks the answer up from the signed file. Each answer is delivered once (AOS-464).
- `questions_resolve` says where a question is (`elsewhere`). It resolves in place only a question this session asked, or one answered or a gate (AOS-465).
- `questions.md`: questions go back to the orchestrator by default; adopt or resolve strays; the ORPHAN rule covers answered questions in home or asked by this session. `worktrees.md`: the orchestrator never uses `cd` in Bash (AOS-467).
- The question `brief` is the card's title, at most 40 characters; the card's title and origin lines wrap (AOS-456).

### Fixed
- Questions no longer go missing when the shell moves between worktrees (AOS-461).
- Typing a free-text answer in the pane is never redrawn over (AOS-457).
- Windows (Git Bash): the fleet marker is found in a linked worktree, a CRLF checkout no longer reads as kit drift, persona scope treats Git Bash's `/tmp` as temp, and the worktree sweep prints paths in one form (AOS-227).

### Action needed
- Run `/marvin:upgrade-agent-os` and restart every running session. Adopt the old strays you asked. See `upgrades/v0.53.0.md`.

## [0.52.0] — 2026-12-08

### Added
- `templates/marvin/agents/plain-language.md`: how Marvin writes. Short plain sentences in the reader's language, after ASD-STE100. What never changes, which language each text uses, and what the drift measure counts (AOS-440).
- Update gate rule U5 (advisory): three or more sentences over 25 words, or a paragraph over 5 sentences. It shows only while `plain_language` is on; a U5 reply also draws the harness digest as `drift` (AOS-438).
- `scripts/marvin-prose-lint.sh` (PostToolUse on Write, Edit and MultiEdit): an advisory on `<docs_location>/handbooks/*.md` that lists long sentences and paragraphs in the added text, ten at most (AOS-439).
- Shared measure `mh_prose_long` / `mh_prose_long_para` in the hook lib. It skips code, tables, URLs, headings, a YAML header and lines over 4,096 bytes (AOS-437).
- Optional key `plain_language: ste | off` (absent = `ste`). `off` turns off the checks, never the rules (AOS-442).
- validate-kit check `plain-language` (34 checks); `scripts/test-prose-lint.sh`, the 27th suite (AOS-441, AOS-439).

### Changed
- The user-update rules block: reply in the language the user writes in, and write plain (AOS-440).
- `docs_location` now applies to every installed kit path, the factory skills and the persona scope (AOS-445).
- `mh_docs_loc` reads a leading dash, a `.` or `..` segment, or a first folder `.marvin`, `.claude` or `.git` (any case) as `.docs` (AOS-445).
- The upgrade checks the docs root before any write and names the `issue_log_path` fix (AOS-445).
- SessionStart test cap 175 → 200 words: the rules block grew by one line.

### Action needed
- Run `/marvin:upgrade-agent-os` to copy the new guide. If `docs_location` is not `.docs` while your kit docs are in `.docs/`, answer the upgrade's one question. See `upgrades/v0.52.0.md`.

## [0.51.2] — 2026-12-07

### Fixed
- Persona scope: a drive-letter path in a tool call (`C:\…`, `C:/…`) counts as absolute on a Windows host only (`OSTYPE` msys, cygwin or win32). On macOS and Linux it stays relative to its base, as the shell reads it (AOS-428).

### Security
- v0.51.1 let a `marvin:*` sub-agent on macOS or Linux get past the persona scope with a drive-letter word. `echo x > C:/../.claude/settings.json` writes the project's `.claude/settings.json`, but the hook read it as `/.claude/settings.json` and allowed it; `cat C:/../.env` passed the same way. v0.51.0 and earlier, and Windows hosts, were not affected.

### Action needed
- Update the plugin if you run v0.51.1. Nothing to run in the project.

## [0.51.1] — 2026-12-07

### Fixed
- Persona scope on Windows: `C:\…` and `C:/…` paths in a tool call, the cwd, `HOME`, a Glob pattern and the project-root candidates now go through `mh_path`, so the agent-config rule (`.claude/settings.json`) and the credential rule (`~/.ssh/…`) match them. They failed open before (AOS-428).
- `mh_proot` accepts a Windows `CLAUDE_PROJECT_DIR` or cwd as a root candidate (AOS-428).
- CRLF checkouts: the agentic lint, the Codex prompt check and the resource gate strip a trailing CR from each secret pattern, and the resource gate strips CRs from its shell splitter. Before, every pattern missed and the checks passed secrets silently (AOS-429).

### Changed
- `.gitattributes` pins `scripts/`, `hooks/`, `templates/`, `agents/`, `skills/`, `*.awk` and `*.py` to LF (AOS-429).
- Docs site: the Windows page names the wider LF pinning and the hooks that compare Windows paths.

### Action needed
- None. Update the plugin.

## [0.51.0] — 2026-12-06

### Added
- Harness digest, `hooks/harness-digest.txt` (≤ 1,500 bytes): Marvin's core rules in one screen, each line naming its kit-core section, with the user-update rules block verbatim.
- `scripts/marvin-harness-reminder.sh` (UserPromptSubmit): adds the digest every N prompts you type (`harness_reminder`, 3–50, default 10, `off`), on the first prompt after a compaction, and after a reply that failed U1–U3 of the update gate (not when `update_gate: off`). Notifications, session messages and SDK prompts do not count toward the cadence.
- `hooks/harness.ts` (hooks module, `session.compact`): every main-loop compaction in a Marvin project ends its summary with a *Marvin state* section — plan, open tasks with key, step and persona, agents and sub-sessions in flight, open questions, consents and decisions still awaiting an answer, the last Next list.
- The brief lint adds one line when the orchestrator dispatches a generic sub-agent (`general-purpose`, `Explore`, `Plan` or none); `harness_reminder: off` silences it.
- validate-kit check `harness-sync`: the digest stays under its byte cap, holds the rules block verbatim, cites only real kit-core headings and holds no control byte; `hooks-registered` pins the reminder under UserPromptSubmit.
- `scripts/test-harness-reminder.sh`, the 26th suite, run by CI; `hooks/harness.test.ts`.
- Docs site: *The harness loop* on the *Around the loop* page; the hooks page lists the reminder.

### Changed
- The update gate's U1–U4 check moved into the hook library (`mh_ug_ids`), so the gate and the reminder share one implementation. No behaviour change.
- `user-updates.md` and `session-budget.md` name the drift digest and what a compaction keeps.

### Action needed
- Run `/marvin:upgrade-agent-os`. Optionally set `harness_reminder` (3–50 or `off`) in `.marvin/PROJECT-INFO.md`.

## [0.50.0] — 2026-12-03

### Added
- Sub-sessions: a solo orchestrator runs up to three work units (`subsession_max`, 1–3) as sessions in their own worktrees. It reads their doorbell lines (`SUB <KEY> <event>: <line>`), merges each finished unit and cleans up after it. Guides: `sub-sessions.md` (orchestrator) and `sub-session.md` (the unit's session).
- Resource gate, `scripts/marvin-resource-gate.sh run|check|status|hook`: one machine-wide FIFO queue for heavy runs, a free-memory floor on the host and the Docker VM, stack slots, a per-worktree memory meter and a snapshot for the progress panel. Exit 75 means still queued. It never stops anything. Guide: `resource-gate.md`.
- A PreToolUse hook holds heavy commands (tests, Docker builds and stacks) that Claude runs outside the gate (`resource_gate: block | advise | off`, default `block`).
- Settings: `subsession_max`, `resource_gate`, `resource_run_max_pct`, `resource_free_min_pct`, `resource_hold_max_min`, `resource_stack_slots`, `resource_heavy_cmds`, `resource_light_cmds`.
- SessionStart prints the gate's path (`Resource gate: bash '<path>'`) in Marvin projects.
- `scripts/test-resource-gate.sh`, the 25th suite, run by CI; `scripts/lib/marvin-shell-split.awk`, the shared word splitter.
- Docs site: *Sub-sessions* and *Resource gate* concept pages, with sub-session sections on the fleet, marvin-progress and questions-sidebar pages.

### Changed
- Questions: a sub-session's question can be answered from the orchestrator's sidebar too; the sub-session's own mod picks the answer up.
- The context hook and the progress contract know `mode=sub` (child and orchestrator texts, the marker mode, the sub-session pane title).
- The persona scope lets Marvin's sub-agents run the plugin's own gate, and still checks the command the gate runs.
- The Docker lint also reads a command run through the gate.
- `mh_frontmatter` reads the whole frontmatter block (up to 200 lines / 16 KiB), so keys past line 40 are read.
- `/marvin:fleet stop` refuses a sub-session marker and names the mode.

### Security
- The gate takes its command as argv, never through `eval`. Its numbers are checked as whole digit words before any arithmetic.
- Records that cross projects keep only the program and its first plain subcommand word, with secret patterns redacted. Names are cut to 64 bytes of `[A-Za-z0-9._-]`. Every Docker call is time-bounded.
- Recognising the gate only adds checks in the persona scope: the gated command, its here-strings and heredocs, and the gate's stdin are all checked.
- Closes two persona-scope holes present in v0.49.0 and earlier: a sub-agent could write a protected path (e.g. `.claude/settings.json`) through `bash +c '…'`, or through `-c` text that runs a shell reading the command's stdin (`bash -c bash <<< '…'`). Both are now denied; upgrade to close them.

### Action needed
- Run `/marvin:upgrade-agent-os`. Heavy commands are now held unless run through the gate; set `resource_gate: advise` or `off` to soften that. Update marvin-progress to 0.4.0 for the sub-session view.

## [0.49.0] — 2026-12-02

### Added
- Plugin auto-update, asked once by install and upgrade. A yes adds `autoUpdate: true` for the `emprove` marketplace to the committed `.claude/settings.json`, covering marvin, marvin-progress and token-telemetry.
- `scripts/marvin-autoupdate.sh check|enable`: reports `on`, `off`, `declared`, `absent` or `error <reason>`. It merges the key without touching any other key, writes atomically, restores the file on any failure, and never follows a symlink.
- `plugin_autoupdate: on | off` in `PROJECT-INFO.md`. Absent means not asked yet; an unknown value counts as `off`. `/marvin:info` reports it with the live status.
- `scripts/test-autoupdate.sh`, the 24th suite, run by CI.
- Docs site: a *Token telemetry* page for the companion plugin, and an *Automatic updates* flow on the Upgrading page.

### Changed
- With auto-update on, the session-start message says *Marvin updated itself to vX*, followed by the same upgrade steps.
- Docs site clears the Impeccable 4.13 design findings: no side-tab bars, glows or eyebrow labels, and an 11px floor for small text. Montserrat stays as the brand face (AOS-377).
- Docs site: the marvin-progress page covers v0.3.2's agents pane, with an illustrative render.
- `agentic-skills.md` names the consented `emprove` auto-update as the one AST02/AST07 exception; any other `autoUpdate: true` is a finding.
- `AGENTS.md` is a byte copy of `CLAUDE.md`, and the docs test holds it so.

### Security
- Only the kit's own `emprove` source counts, read as Claude Code reads it: one source object, each key once, the type deciding which key names the repo. Any other entry, or a settings key written with an escape, is refused and reported, never turned on.
- The question discloses that updates install without review or a signed-update check (AOS-359, AOS-381); the upgrade plan lists the key, the command and GitHub as its network host.

### Action needed
- Run `/marvin:upgrade-agent-os` and answer the auto-update question. After a yes, commit `.claude/settings.json`.

## [0.48.0] — 2026-12-02

### Added
- OWASP Agentic Skills Top 10 map: an audit report (`docs/decisions/`) and the *Agentic security* site page. Each risk is marked covered or partial and names the check that runs. There is no compliance badge.
- Persona scope hook (`persona_scope: block | advise | off`). Read-only personas write only their run folder, and the researcher also writes `.docs/researches/`. No `marvin:*` sub-agent writes agent config or git internals, or reads a credential path. File tools are checked fully; Bash is best-effort.
- `tools:` / `disallowedTools:` on every persona. Validators and the researcher cannot Edit.
- `marvin-agentic-lint.sh`: hidden Unicode, base64 runs, shared secret patterns, runtime fetches, `curl|sh`, unconfirmed installs, agents without tools, unpinned plugin or MCP sources, and risky settings. It prints `file:line rule` only. validate-kit runs it on the kit (`agentic-lint`).
- `agentic-skills.md`: guidance for projects that build skills, agents, hooks, plugins or MCP servers. The security validator runs the lint and then its checklist.
- `intake-guide.md`: the filing rules, installed locally.
- Committed kit manifest (`.marvin/kit-manifest`). SessionStart and the kit core note drift, and Marvin asks before following a drifted kit file.
- Install and upgrade print their plan before the first write and ask once. The plan is saved in the committed report.

### Changed
- Agent configuration is security surface (`security.md`), with credential hygiene and three new guardrail rows: `agent-config-edit`, `plugin-install`, `credential-read`.
- Every brief carries a `DATA:` line, and the brief lint checks for it.
- `questions_get` wraps question content in a labelled data fence. Untrusted rows in `questions_list` are marked. Codex output is labelled as data.
- One consent rule for standing rules, memory and `CLAUDE.md` conventions: they come from the user's own words, never from read content.
- The tracker's intake guide is a mirror for humans and is data. Each tracker config names its duplicate search and Backlog.
- The documenter drafts `PROJECT-INFO.md` changes and the orchestrator applies them. The orchestrator also commits the researcher's memo.
- Docs site: the marvin-progress page covers v0.3.1 (Details opens in the band, the desktop widget) with four illustrative renders; live shots follow in AOS-331.

### Security
- Codex write lanes run only in a Marvin worktree with an explicit sandbox. Every lane refuses a prompt that matches a secret pattern.
- The question store's secret check uses the shared pattern list, which now covers `github_pat_`, `glpat-`, `AIza`, JWT and Slack tokens.

### Action needed
- Run `/marvin:upgrade-agent-os` and approve its plan, then reload every open session.
- Re-approve each `critical` file in `.docs/information/` with `approved_by: user <date>`, or it stops binding.

## [0.47.0] — 2026-12-01

### Added
- Questions pane cards. Each question shows its state chip, `Q<n>`, the brief and its age. Under that are the origin line (`issue · title › step › agent`), the session title, and a five-step story: arose, asked, you, answered, resolved.
- Desktop and mobile draw the story as a small stepper; the terminal and VS Code draw it as a line of text.
- Four colour-coded states: waiting on you, gate (answer in the prompt), answered (Marvin acting), not opened here. A header counts them, and cards sort most pressing first, then oldest.
- Origin fields on `questions_open`: `issue`, `issue_title`, `issue_url`, `step`, `agent` and `session_title`. They are optional and display-only, fingerprinted and secret-checked, and never read by routing.
- `issue` takes a tracker key (`AOS-291`) or an issue number (`42`). A link is drawn only for a trusted `https://` address with no userinfo.
- The compact band: `❓ <N> waiting · oldest <age>` unfolds into up to five mini rows, each with a mini stepper. A row or `open pane` opens the full pane. Folded or unfolded is remembered per session.
- `/marvin-questions widget` asks the desktop app for a glance widget: counts, the oldest wait, and the top three waiting rows. An unknown argument changes nothing.

### Changed
- The band reads `❓ <W> waiting · oldest <age>` (or `❓ 1 gate` / `❓ <G> gates`) instead of `❓ <N> open questions`, coloured by the most pressing state. A click unfolds it instead of opening the pane. The band order with marvin-progress is unchanged.
- Ages in the band, pane and widget tick every minute while a question waits.
- `questions.md` tells Marvin to pass the origin fields when it knows them, and never to guess them.
- `questions_list` returns the origin keys in snake_case (`issue_title`, `issue_url`, `session_title`), the same spelling `questions_open` takes.
- Docs site: the Progress panel page covers marvin-progress v0.2.1, with persona labels and agent cards, and adds the first two live screenshots (agents, band).

### Fixed
- An expanded question had two send controls; it now has one, the answer field.
- A gate's hint showed twice; it now shows once.
- A card's origin line keeps an issue title that has no issue key, and never shows an empty agent label.
- A pane opened without a title is titled "Questions". A desktop tab reading "Plugin" may be the app's own label for the tile, and AOS-342 checks it live.

### Removed
- The five v0.45 Questions sidebar screenshots, which show a look that no longer ships. Shots of the v0.47 build follow in AOS-342.

### Action needed
- Run `/marvin:upgrade-agent-os`, then reload every open session (`/reload-plugins` or a restart). A session still on v0.46 shows new questions as read-only.

## [0.46.1] — 2026-11-30

### Added
- Docs site: a contents tree on the left of every page. It shows the whole site, with the current page expanded to its headings, and it folds behind a "Contents" toggle on phones.
- Getting started is split into short Start pages: Install, First session, PM tools, Upgrading, Hooks, and Windows & portability.

### Changed
- Docs site: every hand page is rewritten short and visual, diagram first. Settings, Skills & commands and the guide index (now titled "Guides") show one line per item and link to GitHub for the detail.
- Docs site: the persona inspector stays hidden until you pick a persona; Esc or the close button dismisses it. The escalation staircase is redrawn so persona names never break mid-word.

### Fixed
- Docs site: 10 statements were corrected against their source guides during the rewrite.

### Action needed
- None.

## [0.46.0] — 2026-11-30

### Added
- Kit core in force every turn: marvin's hooks module keeps `.marvin/CLAUDE.marvin.md` in the system prompt as one section (`marvin:kit-core`), so Marvin's rules survive long sessions and compactions; guarded to a regular file in the session root, 32 KB at most, cached by mtime.
- SessionStart fallback for hosts that run no mods: `marvin-session-start.sh` brings the kit core back at startup, resume, clear and compact — inline when it fits the host's hook-output limit, else a directive to read `.marvin/CLAUDE.marvin.md` in full — and stays quiet where the hooks module has it in the system prompt.
- `progress-panel.md`: the contract for the optional `marvin-progress` mod — run-path grammar, persona-to-gate table, when the orchestrator calls `progress`, the step-text rule, avatars, the shared band and the fleet status file; `hooks/progress/contract.ts` is its machine-readable owner.
- marvin's hooks module publishes `marvin.personas` at session start: tier, model and effort from the active model profile, the gate, and each persona's declared crab avatar (sprites checked and inlined).
- `avatar`, `avatar_color` and `avatar_motion` frontmatter on all 15 personas.
- Install and upgrade offer the optional `marvin-progress` mod (`claude plugin install marvin-progress@emprove`); absent, nothing changes.
- Docs site: the Progress panel mod page; the `VERDICT:` line on the lifecycle page; the Fleet pane as the live view on the fleet page; the kit core's per-turn delivery on the loop page.
- Factory: `validate-kit` checks `progress-contract` (contract.ts against progress-panel.md, the personas, the gate's verdict values and the real model-profile tables) and `persona-avatars` (29 checks).

### Changed
- Validator final messages carry one reserved `VERDICT:` line outside the 25-line cap — completion and security `PASS`|`FAIL`, visual `PASS`|`NOTES`; the SubagentStop FINAL MESSAGE gate enforces it for the three validators always.
- The visual validator never FAILs: `visual-validation.md`'s verdict is `PASS | NOTES` (was `PASS | ADVISORY | FAIL`); a release gate weighs the visual sweep's sev1/sev2 findings, never the verdict line.
- The questions band draws one shared row on Claude Code before 2.1.330 (never shrinking its own segment, never nesting Claude Code's own band node) and its own row, moved last, from 2.1.330; progress stays first either way.
- `fleet.md` points at the optional live Fleet view; the board stays the record, doorbells the trigger, open questions the sidebar's.

### Action needed
- Update the plugin and restart; run `/marvin:upgrade-agent-os` and start a new session. Optional: install `marvin-progress@emprove`.
- A `.marvin/CLAUDE.marvin.md` over 32 KB is no longer injected by the plugin (one notice says so); the shipped core is about 16 KB.

## [0.45.1] — 2026-11-30

### Fixed
- The Questions sidebar's prompt-band row (`❓ <N> open questions`) is drawn last again on Claude Code 2.1.330 and later. The band became one row per plugin there, and the mod now orders it with an `AbovePromptList` hook. Claude Code 2.1.318 is unchanged.
- The mod's tests type-check on Claude Code 2.1.330: answer routing asks only for `prompt.submit`, and the test call sites are spelled for both engines.

### Changed
- Factory: the CI `mod` job is pinned to Claude Code 2.1.318 and 2.1.330 and blocks. A non-blocking `latest` leg is a canary for the next engine change.

### Action needed
- Update the plugin and start a new session. Nothing to run in the project.

## [0.45.0] — 2026-11-30

### Added
- The Questions sidebar: an in-kit Claude Code mod (`hooks/questions/`, named under `modules` in `hooks/hooks.json`). It adds a **Questions** pane, a prompt band (`❓ <N> open questions`) and `/marvin-questions`.
- The tools `mcp__marvin__questions_open/get/list/resolve` over committed `.marvin/questions/Q<n>.md` files. Numbers are unique across worktrees, each file carries an HMAC fingerprint, and secrets are refused.
- Answering in place: an option or typed text reaches the asking session as `Q<n> answer: <text>`, or as `ORPHAN Q<n> answer: …` (handled under a caution rule) when the asker is gone.
- `.marvin/agents/questions.md`: when to open a question, the answer and orphan protocol, the consent mirror, the commit rule and the fallback without mods.
- `.marvin/agents/session-names.md`: session titles `<state> <identity>` with a live state prefix, and a fleet master's `Fleet · <milestone>` sidebar group.
- Docs site: the Questions sidebar mod page, and the "How a question travels" flow on Around the loop.
- Factory: the mod's tests run under `claude plugin test .` (80 tests); CI gains a `mod` job (`claude plugin validate .` and `claude plugin test .`).

### Changed
- The status-update tail: the Open questions list becomes `❓ <N> open questions — see the Questions sidebar`. The update gate's U4 accepts that line as the tail, and U2 exempts only its leading ❓.
- Every consent gate (the max gate, cost blowout, descope, the Codex `ask` and user gate, a fleet child's consent questions) is also mirrored to the sidebar read-only. A sidebar answer is data, never consent.
- Fleet: the master's pane shows each child's questions under its epic. An answer there reaches the master as a relay prompt; it logs a `D<m>`, relays the answer, and the child resolves its own question.
- Repo rule 8 names the mod gates `claude plugin validate .` and `claude plugin test .`.

### Security
- Only questions the mod wrote and fingerprinted are answerable; other files show read-only.
- A guard denies the model's Write, Edit, MultiEdit and Bash writes into `.marvin/questions/`.
- Sub-agents cannot open or resolve questions.

### Action needed
- Run `/marvin:upgrade-agent-os`, then start a new session so the mod loads. Keep `.marvin/questions/` tracked.

## [0.44.0] — 2026-11-26

### Added
- `security_rules: kit | codeguard` in `PROJECT-INFO.md`: install and upgrade ask once (no answer or unattended: `kit`), `project-info` validates it, `/marvin:info` reports it with the CodeGuard status.
- `.marvin/agents/codeguard.md`: how the advisor, builders, the security validator and the Codex security lane use Project CodeGuard (CoSAI / OASIS, CC BY 4.0, validated v1.5.0) on top of the kit checklist; a missing plugin never fails or blocks a task.
- Install step 6e offers CodeGuard and, on a yes, installs `codeguard-security@project-codeguard` at project scope pinned to v1.5.0; a re-install keeps a committed `security_rules`.
- Codex security lane: a `### Rules` block (the orchestrator's `rules` DATA, transient) carries the brief's named rules and the always-apply rules.
- Docs site: the CodeGuard concept page and the `security_rules` Settings entry.
- Factory: `scripts/marvin-codeguard.sh`, a read-only install/enable check (`ready` / `disabled` / `not-installed` / `error <reason>`), with `scripts/test-codeguard.sh` (inline mutation check, run in CI; 20 suites).
- Factory: `mh_enabled_plugins` in the hook library, one reader of the effective `enabledPlugins`, shared with the style-plugin finder.
- Factory: `validate-kit` check `codeguard-grading` (27 checks): the grading sentence is identical in `codeguard.md`, `validation-agent.md` and `codex/security.md`.

### Changed
- `briefing.md` item 4 names the always-apply rules plus the topic rules whose tags match the task, within the stack's language row; `security.md`, `validation-agent.md`, `codex.md`, `codex/security.md` and the kit core cite `codeguard.md`.
- The upgrade's clean-path refusal names `.claude/settings.json` with a commit-or-restore instruction (the plugin CLI rewrites that committed file).

### Security
- A CodeGuard violation is graded by the kit's severity scale and is a FAIL only when it is itself an exploitable defect at the stage's must-fix bar; CodeGuard adds checks and never softens a kit rule.

### Action needed
- Run `/marvin:upgrade-agent-os`: it asks once whether to install CodeGuard (no answer: `kit`); after a yes, commit the `.claude/settings.json` change.

## [0.43.1] — 2026-11-26

### Added
- The GitHub Pages documentation site, built from `site/` into `docs/`: Home, Getting started, concept pages (lifecycle, sizing, escalation, around the loop, fleet), Mods, and generated Settings, Skills & commands, Reference and per-release pages.
- `scripts/build-docs.sh` (stdlib Python generator `scripts/lib/build_docs.py`); `--check` fails on stale, missing or orphan output.
- `validate-kit` check `docs-site` (26th) and the `scripts/test-build-docs.sh` suite, mutation-tested and run in CI.
- Rule-11 screenshot galleries from `docs/images/<feature>/captions.md`; self-hosted Montserrat and IBM Plex Mono (OFL), so visitors' browsers make no third-party requests.

### Changed
- README slimmed to the pitch, install, contributing and the inventory; everything explanatory moved to the site.
- Factory: repo rules 8, 10 and 11 (CLAUDE.md and AGENTS.md) name the site, `site/`, `captions.md` and the `docs-site` gate; `validate-kit` `marketplace` scans every page under `docs/` and `site/`.

### Action needed
- None.

## [0.43.0] — 2026-11-26

### Added
- `model_profile: opus | fable` in `PROJECT-INFO.md`: install and upgrade ask once (no answer or unattended: `opus`), `project-info` validates it, `/marvin:info` reports it; the `fable` profile runs the main session on Fable 5.2 and its max gate offers `max` only.
- `.marvin/agents/model-profile-codex.md`: the Codex table moves out of `model-profile.md` (the legacy section is still read until moved).
- Placeholders `{{ORCHESTRATOR_MODEL}}`, `{{MODEL_PROFILE}}` and `{{FRONTIER_SWAP_OPTION}}`, rendered per profile.
- `validate-kit` check `profile-parity` (25th) and a per-profile `profile-window`; `test-codex` fixtures for the split Codex table.

### Changed
- The frontier tier is Fable 5.2 (the `fable` alias already resolved to 5.2 on Claude Code v2.1.321 and later; gateway sessions resolve it to Fable 5); rule 1 is kept and re-dated, re-measure pending AOS-272.
- The ceiling is the heavy tier's model, no longer the orchestrator's.
- Factory: the kit-core line budget is raised from 55 to 100; `model-names` covers both profile files.
- Factory (AOS-281): repo rule 10 — a release is cut only when its update instructions and documentation are committed.
- Factory (AOS-296): repo rule 11 — the Pages guide gets updated visuals for workflow changes and screenshots for every new mod or visualization.

### Fixed
- The install skill's telemetry advice named the wrong marketplace repo (AOS-297); `validate-kit` check `marketplace` now guards it.

### Action needed
- Run `/marvin:upgrade-agent-os`: it asks once for `model_profile` (no answer: `opus`); an invalid held value stops the upgrade before any write.
- Move a customised Codex table from `.marvin/backups/v0.43.0/` into `model-profile-codex.md`; token-telemetry users run `/token-telemetry:pricing-update` for `claude-fable-5-2`.

## [0.42.2] — 2026-11-26

### Added
- `scripts/marvin-placeholder-check.sh`: a read-only check that no install-time `{{PLACEHOLDER}}` is left in the files the kit writes (`.marvin/` minus runs/reports/backups, the seeded `.docs/` files, root `CLAUDE.md`); exit 0 clean, 1 hits, 2 check failed.
- `scripts/test-placeholder-check.sh`, mutation-tested and run in CI.

### Changed
- Install (step 10) and upgrade (step 7) end with the placeholder check: hits in files the run wrote are resolved, and what cannot be resolved or sits in consumer-owned content is reported as a count, never edited.

### Action needed
- None: update the plugin; the next `/marvin:upgrade-agent-os` runs the check.

## [0.42.1] — 2026-10-20

### Added
- `validate-kit` check `frontmatter-quoting` (23rd): the free-text `PROJECT-INFO.md` keys are quoted scalars; `fleet-pairs` also requires the fleet guides' `E-*` tag sets to be equal.
- `/marvin:info` reports a fleet marker (role, age) and flags a stale master marker.
- The master's own handoff has a home: a **Handoff** section in the program plan.

### Changed
- `PROJECT-INFO.md` writes its free-text values (`project`, `description`, `brief`, `owner`, `tracker_coordinates`, `stack`, `dev_command`) as double-quoted YAML; the install and `project-info` skills escape `\` and `"` and repair an unquoted `: ` value.
- Fleet: a child compares resolved paths for `CLAUDE_PROJECT_DIR`, treats a missing master marker as a stopped fleet and, told the fleet is stopping, hands off and ends its turn; `/marvin:fleet stop` lists the running children first, accepts a squash/rebase-merged epic with the architect's confirmation, and the Local-tracker refusal keys on `pm_tool`; resume rewrites a missing child marker.
- `git-strategy.md` scopes its `develop` row and branch death for fleet mode; the fleet guides no longer restate the branch cut or the lock command; a board item without a `FLEET-Q<n>` is never relayed; the MEMORY.md-before-compaction rule carries the fleet-child exception.

### Fixed
- `test-docker-lint.sh` and `test-ticket-lint.sh` no longer fail intermittently: the "never writes" snapshot listed the shared temp directory, which any concurrent `mktemp` changed.
- A fleet child on a symlinked project path is no longer reported blocked.

### Action needed
- Run `/marvin:upgrade-agent-os`, then `/marvin:project-info` if a free-text `PROJECT-INFO.md` value holds `: ` unquoted (`upgrades/v0.42.1.md`).

## [0.42.0] — 2026-10-20

### Added
- `worktree_sweep: on | check | off` in `PROJECT-INFO` (absent = check, report only); the upgrade writes `on` when missing.
- `docker_lint: advise | off` in `PROJECT-INFO` (absent = advise).
- Run-state hooks carry the ledger, build briefs and run reports to the project's `.marvin/runs/<UTC>-<session_id>/<KEY|adhoc>/` from any worktree (SessionStart, PostToolUse, SubagentStop, and a Stop catch-up for Bash-written ledgers); a clash keeps both copies and saves a `.clash-*` sidecar.
- `/marvin:clean-worktrees --mark <path>` and the sweep's report-only `--at-risk` mode.
- `.marvin/agents/session-recovery.md`: the procedure when a session's worktree vanishes mid-task.
- Upgrade step 6b (session readiness) and `scripts/marvin-runs-migrate.sh`: run state moved into the per-session layout, open sessions deferred, at-risk files and both sweeps' `--check` lines reported.
- A Windows CI job (Git Bash), a README Windows section and LF `.gitattributes`; the job is non-blocking until its first green run.

### Changed
- The worktree sweep removes only worktrees Marvin marked as its own (agent worktrees at stop, hand-made ones via `--mark`); session and older worktrees are never touched. G8/G9 keep a worktree whose ignored `.env*` or carried run file is not safely in the main checkout.
- Ledgers chain across sessions (the newest earlier ledger for a key is authoritative), and the milestone prune follows the per-session layout.
- An absent `ticket_lint` now means advise; an unknown explicit value still blocks.
- The update gate checks the structure of callouts and tails, not their English labels, so a project may write them in its own language.
- The precedence clause gates only selective staging and the tagging authority; the branch model, merge style and push cadence are project-refinable.
- Hook stdin paths are decoded and compared in one form (`mh_path`), so Windows `C:\` paths work.
- The task key rule admits single-letter prefixes and bare GitHub issue numbers.
- Codex: the forwarder's prompt file is `<base>.prompt.txt`, and its DATA files are passed as absolute paths under the orchestrator's checkout.

### Action needed
- Pre-set `ticket_lint`, `worktree_sweep` and `docker_lint` before updating the plugin if you want other than the defaults. Restart other open sessions after `/marvin:upgrade-agent-os`, and run the upgrade again once deferred sessions have finished.

## [0.41.0] — 2026-10-20

### Added
- Fleet mode: a master orchestrator runs up to three child orchestrators, one per epic, started by `/marvin:fleet` (set up, resume, stop). The master owns the program plan (epics, dependencies, area leases, merge order, lineage, decision log) and one board for the architect; rules in `.marvin/agents/fleet.md` and `.marvin/agents/fleet-child.md`.
- Three optional `PROJECT-INFO` keys: `fleet_max_children` (3), `fleet_max_compactions` (3), `fleet_restart_max_pct` (33).
- The context hook's fleet modes: a fleet child winds down to a 94 % rest point, lets the host compact it, and asks for a successor after three compactions or a high post-compaction context; the master compacts and never hands off while a child runs.
- `validate-kit.sh` check `fleet-pairs`: every routed fleet event has both its child and its master half.

### Changed
- `git-strategy.md` owns the fleet merge and release authority: in fleet mode only the master merges epic branches into `develop` and cuts releases.
- `session-budget.md`, `worktrees.md` and the kit core carry the fleet clauses (rest rule, locked child worktrees, the cascade line).
- The context hook reads a per-worktree role marker on every call (one `git rev-parse`); sessions outside a fleet see exactly the same messages.

### Security
- In fleet mode the consent questions in `escalation.md`, `escalation-ladder.md`, `guardrails.md` and `codex.md` also accept a relay of the architect's exact words — only after the child verifies it mechanically against the decision log on `develop`; a master message is never an approval, and anything unverified stays data.

### Action needed
- After `/marvin:upgrade-agent-os`, start a new session so the rules load. Fleet mode needs a shared tracker (Linear, Jira or GitHub); the Local tracker is refused.

## [0.40.0] — 2026-10-19

### Added
- Codex (ChatGPT) handover through the `codex` plugin, opt-in per project: a consent switch (`codex_handover: off | ask | auto`), a validation strategy (`claude`, `codex`, `four-eye` or `claude+lanes` with chosen lanes) and an evidence setting (`codex_evidence`), owned by `.marvin/agents/codex.md`.
- Six Codex lane briefs (plan, review, security, design, diagnose, build) in `.marvin/agents/codex/`, and a Codex profile in `model-profile.md` with each lane's model and effort.
- Auto-debug tollgates: a Stuck signal and the max gate on the Claude escalation ladder, and an off-ladder validator failing twice, ask Codex for a read-only diagnosis.
- `/marvin:codex <lane>` (architect-commanded handover; `build` runs the Codex build ladder), `/marvin:codex-astra` (the only path to the frontier Codex model) and `/marvin:codex-setup` (availability check and an install runbook that asks before each step).
- The `marvin:codex` forwarder persona and the guarded runner `scripts/marvin-codex.sh`.

### Changed
- `/marvin:info` shows the Codex status and the four Codex settings.
- Install asks the Codex round in step 6c, and upgrade asks it once in step 4a; with no answer, the defaults change nothing.

### Security
- Codex runs read-only except for an architect-commanded build or a review/security evidence run. Effort is capped at `xhigh`, the frontier model is reachable only via `/marvin:codex-astra`, a security FAIL is never overruled by the orchestrator, and an evidence run that changes tracked code is discarded.

### Action needed
- Answer the upgrade's Codex question (or leave it unanswered to keep Codex off); to use Codex, run `/marvin:codex-setup` and log in yourself (`!codex login`).
- After `/marvin:upgrade-agent-os`, start a new session so the rules and persona load.

## [0.39.0] — 2026-10-15

### Added
- A Docker sweep (session start and `/marvin:clean-worktrees`) removes the throwaway containers, networks, volumes and images of finished agent worktrees, keeping anything that is another checkout's, not `throwaway`, main-owned, still in use, or an image with several tags.
- Four Docker labels (`marvin.project`, `marvin.checkout`, `marvin.owner`, `marvin.lifetime`) that every agent-created resource carries; the new `.marvin/agents/tidying.md` owns them.
- A Docker lint advises on unlabelled resources, compose stacks without a project name, and throwaway MySQL/MariaDB containers with binary logging on; throwaway databases now run with binary logging off.
- A ticket lint checks tracker writes to the project's own tracker for the required labels and registry values (`ticket_lint: block | advise | off`); a `gh` command it cannot parse with certainty only gets advice.
- The intake brief's label audit: it reports non-conforming open items by default and backfills only after you say yes.

### Changed
- Label registry v1.5.0: `size:` on every non-epic item at filing, labels never prose, severity spelled exactly (`sev4-low`).
- When the upgrade's label audit flags items on your tracker, it asks ONE yes/no on backfilling them.

### Fixed
- Tracker items filed with a size or severity only in prose, or with bare `sev4`, are now flagged instead of passing as labelled — denied under `ticket_lint: block` when the write can be read with certainty, advised otherwise.

### Action needed
- Label your Docker resources per `tidying.md`; resources created before this upgrade carry no labels and are never swept, so remove them by hand.
- After `/marvin:upgrade-agent-os`, start a new session so the new hooks and rules load.

## [0.38.0] — 2026-10-15

### Added
- A Marvin output style (`marvin:marvin`); install and upgrade offer it per project, and offer — never silently apply — a per-user disable of plugins that inject a competing style.
- A user-update check on every message to the user: by default a note rides on your next prompt; `update_gate: block` sends a failing message back once and also advises on the next prompt; `off` disables it.
- Sub-agent checks: a final message missing a reserved line (`TRACKER:`, `GUARDRAILS:`, or one its brief reserves) or over 25 lines goes back to the agent once; every persona gets a constant rules block; briefs are linted at dispatch.
- A context ladder: at 70 / 80 / 90 % of the compaction window Marvin plans, winds down, then stops at a clean point and nudges you to `/compact` (or a fresh session at an epic edge).

### Changed
- The SessionStart rules block prints only when the project's output style is not Marvin's own.
- The 400k / 700k session budgets now share the ladder's wording; the stricter of the two speaks.
- Every upgrade re-runs the competing-style scan and offers the Marvin style when the project has none.

### Action needed
- After `/marvin:upgrade-agent-os`, start a new session so the new hooks, the style and the rules load.

## [0.37.0] — 2026-10-14

### Added
- Finished agent worktrees under `.claude/worktrees/` are removed at session start and by `/marvin:clean-worktrees`, and only when seven guards all hold.
- The sweep keeps any worktree that is locked, in use, holding another worktree or repository, active in the last 15 minutes, mid-merge or rebase, dirty, or not yet merged into another branch.
- A local branch is deleted only when origin's copy contains the worktree's commits; otherwise it is kept and reported.
- Every sub-agent that commits work ends with a `WORKTREE:` line saying whether its worktree is safe to delete; the session handoff lists the ones left.

### Changed
- Agents push done work often: each committing sub-agent pushes its own branch, the orchestrator merges it and pushes the parent at once; main and tags still move only at a release.
- `.gitignore` now also ignores `.claude/worktrees/`.

### Action needed
- Update promptly: the personas and the sweep ship with the plugin and act at once, before `/marvin:upgrade-agent-os` installs `worktrees.md`.
- After `/marvin:upgrade-agent-os`, start a new session so the new hook, skill and rules load.

## [0.36.1] — 2026-10-08

### Fixed
- The kit's own CI test suites run fully on Linux again; nothing changes in installed projects.

## [0.36.0] — 2026-10-08

### Added
- A micro-tier developer (`marvin:developer-micro`, Haiku 5.5 at high effort) builds fully-specified small tasks, pieces and corrections.
- A small-tier escalation rung (`marvin:escalation-small-xhigh`, Sonnet 5.5 at xhigh) before a stuck small task reaches the Opus rungs.
- `/marvin:whats-new` explains what changed between your version and the latest, Action needed first.

### Changed
- Marvin targets the Claude 5.5 family: Opus 5.5 orchestrates, Sonnet 5.5 and Haiku 5.5 run their personas at high effort.
- A stuck build climbs effort within its tier, then tiers up toward the orchestrator's model, never above it by default.
- The update notice now carries the safe update procedure: when to start a new session and when to upgrade.
- Session length follows context size: past 400k tokens Marvin suggests a fresh session at a clean break; past 700k it starts no new task first. Nothing blocks.

### Action needed
- After `/marvin:upgrade-agent-os`, start a new session so the refreshed rules, personas and hooks load.

## [0.35.1] — 2026-10-07

### Action needed
- Jira only: if you parented Tasks under Stories, re-parent them to the Epic by hand after the upgrade.

### Changed
- The kit core names the personas of the max and frontier escalation rungs.
- The attribution policy covers every outward-facing text and outranks footers a harness or tool asks for.
- Relevance rules can target the visual validator and every escalation rung; a rung also matches the build persona it replaced.

### Fixed
- Jira milestone conversion no longer fails on a query operator Jira rejects; it reads every page and filters by prefix itself.
- The Jira hierarchy now matches Jira: Story, Task and Bug are peers under the Epic, and Sub-task is the only child level.

## [0.35.0] — 2026-09-27

### Action needed
- If the upgrade stops on a blocked move, clear what its report names (commit or remove the file, even a .DS_Store) and re-run `/marvin:upgrade-agent-os`.

### Changed
- Reports (stats snapshots, digests, milestone close-outs, install and upgrade reports) move from `.docs/reports/` to `.marvin/reports/`, still committed.
- A blocked move stops the upgrade cleanly: it commits only its report naming the blocker and keeps the old version stamp.

### Security
- The move is a guarded, tested script: it refuses untracked files, collisions, symlinks and unsafe repo states before moving anything, and rolls back on failure.

## [0.34.0] — 2026-09-26

### Added
- Every sub-agent reply ends with its TRACKER lines (one per tracker write, or none); the orchestrator logs them and carries open items into rework briefs.
- A close-out check before an issue closes confirms every reported item was filed or dismissed with a reason, and no unassigned tracker write slipped through.

### Changed
- Only the orchestrator or a sub-agent whose brief assigns it one named write may touch the tracker; validators and the brief falsifier never do.
- A finding inside a task's scope is reported and carried to the task, never filed as a new issue; an unrelated defect is filed by the orchestrator, linked.

## [0.33.0] — 2026-09-24

### Action needed
- Restart Claude Code after updating the plugin, then run `/marvin:upgrade-agent-os` and confirm the one-time CLAUDE.md split when it asks.
- Skip the "re-sync CLAUDE.md" step of any older release note, including the hand edit of model names; the upgrade now does it for you.
- Keep `.marvin/` tracked, not gitignored: otherwise the CLAUDE.md import loads nothing in other clones (the upgrade flags it).

### Added
- A session hook warns when a project's install and the plugin differ in version and injects the user-update rules every session, after compaction too.

### Changed
- Kit rules move out of your CLAUDE.md into a kit-owned file it imports, so every upgrade refreshes them with no hand edit.
- The split asks before writing, shows near-copies of kit lines to keep or drop, and backs up your CLAUDE.md; declining writes only the report.
- Your own CLAUDE.md rules override kit rules, except the safety gates: validators, consent questions, destructive-operation guards, secrets and commit hygiene.

## [0.32.0] — 2026-09-24

### Action needed
- Before running the upgrade, re-sync CLAUDE.md's Model-tier dispatch section with the new model profile (skip this when upgrading to v0.33.0 or later).

### Added
- A model profile declares the version's model set and its model-specific rules; other models are unsupported, with one callout when the session's model differs.

### Changed
- This version targets Opus 5.5 as orchestrator (medium effort), Sonnet 5 and Haiku 4.5 as workers, and Fable 5.1 as the opt-in frontier tier.
- The max gate now recommends max effort on the orchestrator's model first and offers the frontier tier second, as the costlier alternative.
- Install reads tier-to-model names from the plugin's profile instead of re-checking at install time.

## [0.31.0] — 2026-09-24

### Action needed
- Re-sync CLAUDE.md's nine changed kit-authored parts with the current template (not needed when upgrading to v0.33.0 or later, which does it for you).

### Added
- Terse, visual user-update formats for every orchestrator message; install and upgrade also write a run report.

### Changed
- size:m splits into a heavy-tier core plus small and micro pieces validated together; a read-only falsifier checks the brief before any size:m+ build.
- Planning research splits into a small-tier survey plus heavy-tier synthesis, for size:l and size:xl only.
- Escalation reads a failed round's pattern (stuck, whack-a-mole, loop, cost blowout, round cap), not a count; a RETHINK step and a per-task ledger are added.
- The orchestrator is on a context diet: capped sub-agent replies, full reports in gitignored run reports, tracker and release steps go to the micro persona.

## [0.30.0] — 2026-09-23

### Action needed
- Re-sync CLAUDE.md's three changed kit-authored parts with the current template (not needed when upgrading to v0.33.0 or later, which does it for you).

### Added
- An escalation ladder: a build task that fails twice climbs effort levels (high, xhigh) on the orchestrator's model; research, docs and validation never climb.

### Changed
- The orchestrator's model is the ceiling: before max effort the orchestrator asks whether to swap this task to the frontier tier, and no answer means max.
- Heavy workers and the validators pin medium effort instead of inheriting the session's.
- Stats snapshots move to schema v4 with cost tiers assigned by role and a ladder bucket; read the first tier trend across the upgrade with care.

## [0.29.0] — 2026-09-23

### Added
- `/marvin:play visual-sweep` fans out visual validators across every UI surface (at most 4 per round) and aggregates one whole-project design report.
- Visual capture can fall back to Playwright when a project already scripts E2E, which also surfaces console and network errors a screenshot misses.

### Changed
- The visual-validation capture procedure is executable: it names the concrete browser-pane tools and ties each degradation exit to an observable browser outcome.

## [0.28.0] — 2026-09-22

### Action needed
- Merge the conditional visual-validation lifecycle step into CLAUDE.md, keeping your own rules (not needed when upgrading to v0.33.0 or later).

### Added
- An advisory visual and design validation stage for UI tasks, with its own validator persona and rules guide; it gates only at the UI release gate (sev1, sev2).
- A screen catalog that surfaces are resolved against, plus two new PROJECT-INFO keys, screens_guide and visual_validation (per-task, milestone or off).
- Builders declare the screens they touched in a SURFACES line of their final message.
- A new finding:visual label (registry v1.4.0), an orthogonal axis for slicing design findings.

## [0.27.0] — 2026-09-22

### Added
- The install's attribution question gains a third option, "Emprove Marvin (Claude)", a branded commit and PR trailer.

### Changed
- The greenfield install interview asks what you are building first, so the stack suggestion reasons from that brief. New installs only.

## [0.26.1] — 2026-09-03

### Changed
- The plugin manifest now declares its licence, PolyForm Noncommercial 1.0.0, matching the LICENSE file; no behaviour or installed-file changes.

## [0.26.0] — 2026-09-02

### Action needed
- If you customised the installed licence notice, reconcile it from the upgrade's backup after the refresh.

### Added
- `/marvin:play` runs five bounded, self-terminating scenarios (research-solo, research-deep, quick-fix, taskforce, bug-hunt), each with a goal, limits and exits.
- bug-hunt only finds and reports: it never attacks, exploits, touches a live system or makes a state-changing call to prove a finding.

### Changed
- The licence holder becomes Emprove Services Kft. (maintained by Zenosyne Kft.); the installed notice is re-rendered, with the PolyForm body unchanged.

### Security
- A new static check fails the build if any tracked file embeds a contributor's local home path, and the one already in the history was scrubbed.

## [0.24.0] — 2026-09-02

### Action needed
- Optional: drop the `.marvin/` pointers from your own `.docs/` index files by hand, so `.docs/` can be shared without exposing the agent machinery.

### Added
- Greenfield installs interview you (audience, size, app type, stack) and can scaffold the chosen stack as a tracked Milestone 0; existing projects are unchanged.

### Changed
- The `.docs/` estate is self-contained: Marvin guides may point into it, but nothing in it references Marvin, and a check fails the build if that returns.
- Marvin's persona leans into work-directed skepticism: unverified work is assumed broken until the evidence says otherwise. New installs get it.

## [0.23.0] — 2026-09-02

### Action needed
- Add the new guardrails row to your CLAUDE.md rules cascade, verbatim from the template (not needed when upgrading to v0.33.0 or later).

### Added
- A guardrails guide: a DO NOT framework with four dispositions, an escalation chain and per-persona rows; briefs carry a GUARDRAILS line in the final message.
- Every install carries its own copy of the kit's licence notice, PolyForm Noncommercial 1.0.0.

### Changed
- Builders document the API surface: every new or modified public class or method gets a docblock in the language's own standard (PHPDoc, TSDoc, Javadoc…).

## [0.22.0] — 2026-08-10

### Action needed
- Cut new work from develop on gitflow branches; finish and merge any in-flight `milestone/*` branch as it is.
- Merge the git cascade row, the Git, branches, releases standing rule and a lifecycle sentence into CLAUDE.md (not needed when upgrading to v0.33.0 or later).
- Make two small prose edits by hand in your `.docs/index.md` (the release-notes folder row is merged for you), so writers are routed to release notes.

### Added
- A release-notes folder in the docs estate: one document per released version, with a mandatory scope header listing that version's issue keys.

### Changed
- Gitflow replaces the milestone branch: one guide owns the branch model, orchestrator-only annotated tags and semver classified by consumer impact.

### Fixed
- Stats snapshots (schema 3) no longer render an unexplained zero as $0.00: a missing telemetry DB, an unresolved scope and no rows are now distinct states.

## [≤0.21.x]

- Releases before v0.22.0 carry no brief here — see the git history and `upgrades/`.
