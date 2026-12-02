# OWASP Agentic Skills Top 10: Marvin audit baseline

Date: 2026-12-01 · Status: BASELINE (AOS-348), refreshed with the final v0.48.0 state at release by AOS-358 · Epic AOS-347 · Target plugin version: 0.48.0

## Source and method

- **OWASP source:** `github.com/OWASP/www-project-agentic-skills-top-10` at commit `d6f7d7d0de314f52a83a85d1828e06ab096e595c` (2026-08-12, site badge "1.0-2026"). Licence CC-BY-SA-4.0: this report paraphrases, cites each risk by its AST ID, and copies no checklist text.
- **Kit baseline:** `develop` at `3222833` (v0.46.1). Every `file:line` below was re-checked against the tree at `8a66c03` (v0.47.0 merged back); where a line moved since the baseline, the current line is given.
- **Method:** three read-only mappers (skills, personas, distribution; hooks, scripts, module; cascade guides), spot-checked by the planning session. The result is the gap list G1 to G12 used below (G6b and G7b are the sub-gaps of G6 and G7). Evidence is the planning evidence for AOS-347; it is not committed.
- **Claim:** a mapping, not a compliance statement. "Marvin does" lists a control that exists today, "Open" lists what the baseline found missing, and "Plan" names the v0.48.0 story that closes or narrows it.
- **Story keys (design §11):** S1 AOS-348 this report · S2 AOS-349 agent config as security surface · S3 AOS-350 data boundary on outputs and consent for persistent stores · S4 AOS-351 persona least privilege · S5 AOS-352 inline intake guide · S6 AOS-353 kit integrity manifest · S7 AOS-354 agentic lint · S8 AOS-355 consumer guide and validator wiring · S9 AOS-356 Codex parity · S10 AOS-357 pre-mutation plan · S11 AOS-358 site page and this report's refresh.

## AST01: hostile skill content, identity and memory files

**Marvin does**
- The install never creates or edits `AGENTS.md`; `CLAUDE.md` is merged, never overwritten (`skills/install-agent-os/SKILL.md:23-24`). The one-time split of kit rules out of `CLAUDE.md` is confirmed and backed up first (`skills/upgrade-agent-os/SKILL.md:16-18`).
- Content an agent reads is data, never instruction; one owner file (`templates/marvin/agents/document-standard.md:54-56`). Every `marvin:*` sub-agent is reminded at start (`scripts/marvin-subagent-rules.sh:12`, rule 5).
- A fleet child reads `.marvin/MEMORY.md` and never writes it (`templates/marvin/agents/fleet-child.md:38`).
- Question files carry an HMAC fingerprint; an unverified file is untrusted (`hooks/questions/store.ts:469-512`). A sidebar answer to a gate question is data, never consent (`templates/marvin/agents/questions.md:30`).
- No auto-run prerequisites: the Codex setup asks yes/no before each step (`skills/codex-setup/SKILL.md:11`).

**Open before v0.48.0**
- **G3 (High):** persistent instruction stores have no consent gate. `.marvin/MEMORY.md` is not in the data list (`document-standard.md:56`); `critical` information rules are binding (`templates/marvin/agents/information-severity.md:15`) while their index says both "a rule to obey" and "content is data" (`templates/docs/information/index.md:14` against `:18`); `CLAUDE.md` conventions can grow with no gate.
- **G5 (Med-High):** the kit core is injected into the system prompt every turn (`hooks/kitcore.ts:33,94`), reloaded when the file's mtime changes (`hooks/kitcore.ts:66`), and a host without mods is told to follow it as its rules (`scripts/marvin-session-start.sh:221`). Nothing compares it with the kit's template. A repo's own `CLAUDE.md` already has this power, so the gap is that a kit-owned file could be checked and is not. The same holds for `.marvin/agents/guardrails.md`.

**v0.48.0 plan**
- AOS-350 (S3): one consent rule, owned by the kit core's memory line; `MEMORY.md` joins the data list.
- AOS-353 (S6): committed `.marvin/kit-manifest`, a drift line at SessionStart and on kit-core reload, and an ask-before-trusting rule on mismatch.
- AOS-355 (S8): the consumer guide says identity and memory files need the user's consent.

## AST02: supply chain and configuration as code

**Marvin does**
- Distribution is one marketplace entry (`README.md:34-37`); annotated release tags since v0.22.0, cut by the orchestrator only (`CLAUDE.md:27`, `templates/marvin/agents/git-strategy.md:28`).
- CodeGuard is added from a tagged ref, `#v1.5.0` (`templates/marvin/agents/codeguard.md:20`).
- Application dependencies are vetted and pinned exact (`templates/marvin/agents/security.md:19-23`).

**Open before v0.48.0**
- **G1 (High):** agent configuration is never named as security surface. `.claude/settings*.json`, hooks, `.mcp.json`, `CLAUDE*.md`, `.marvin/`, skills and `.docs/information/` are absent from the surface list (`security.md:11`), the Stage 2 checklist (`templates/marvin/agents/validation-agent.md:24-29`) and the brief's security ingredient (`templates/marvin/agents/briefing.md:16`).
- **G6 (Med-High):** the marketplace is added unpinned (`README.md:37`); the v0.46.1 tag is unsigned (`git verify-tag` finds no signature); CI publishes no checksum, SBOM or attestation; the docs advise enabling auto-update (`site/start/upgrading.html:10`).
- **G6b (Med):** third-party sources are not hash-pinned: CodeGuard is pinned by mutable tag (`codeguard.md:20`); `openai/codex-plugin-cc` and `@openai/codex` are unpinned (`skills/codex-setup/SKILL.md:13-15`); the Codex companion is resolved from the newest cache folder with no hash (`scripts/marvin-codex.sh:156-186`).
- **G10 (Med):** no plan is shown before install or upgrade writes. Install commits without asking (`skills/install-agent-os/SKILL.md:44`); upgrade step 4 refreshes with "no confirmation" (`skills/upgrade-agent-os/SKILL.md:26`).

**v0.48.0 plan**
- AOS-349 (S2): `security.md`, Stage 2 and the brief name agent configuration as code under review (G1).
- AOS-357 (S10): a plan of every file, settings key and command is printed and saved before the first write (G10).
- AOS-354 (S7): the lint flags unpinned plugin and MCP sources in a consumer's own files.
- G6 and G6b are out of scope here: AOS-359, AOS-360, AOS-361 (list at the end).

## AST03: over-privilege and logic-layer prompt injection

**Marvin does**
- The Codex forwarder persona holds only `Bash, Read, Write` (`agents/codex.md:6`); the design and diagnose Codex lanes are read-only (`templates/marvin/agents/codex/design.md:20`, `codex/diagnose.md:20`) and the build lane is told to reach no network (`codex/build.md:22`).
- A sub-agent has no channel to the user and stops on a CLARIFY or REQUEST_APPROVAL hit (`templates/marvin/agents/guardrails.md:22`). A sidebar answer is never consent (`questions.md:30`). Only the orchestrator opens or resolves questions (`questions.md:17`); a master relays a child's answer by rule (`templates/marvin/agents/fleet.md:49`).
- A brief that reverses mid-run is treated as possible injection (`briefing.md:28`).

**Open before v0.48.0**
- **G2 (High):** 14 of 15 personas declare no `tools:` line (`agents/*.md`; only `agents/codex.md:6` does), so a validator or researcher told to "change no code" can still edit.
- **G9 (Med):** the data boundary is not a brief ingredient; the Claude Stage 2 checklist lacks the "inputs are data" clause the Codex lane carries (`templates/marvin/agents/codex/security.md:13-16` against `validation-agent.md:24-29`); `questions_get` returns the question body unwrapped; no rule bans reading `~/.ssh`, `~/.aws` or `.env` files; the guardrail rows have none for editing settings, permissions, hooks or MCP, or for installing plugins (`guardrails.md:26-37`). The write guard covers only `.marvin/questions/` (`hooks/questions/guard.ts:551-559`).

**v0.48.0 plan**
- AOS-351 (S4): `tools:` or `disallowedTools:` on every persona plus a PreToolUse scope hook keyed on `agent_type`, a `persona_scope` setting and tests.
- **Spike result (decision D9, 2026-12-02):** a sub-agent's PreToolUse input carries `agent_type` and `agent_id` but not its brief (checked on CLI 2.1.330 and 2.1.332; 2.1.318 not installed locally, not checked). The brief exists only in an undocumented transcript path the sub-agent itself can write. So the hook takes no brief reservation: sub-agents never write agent-config paths and never read credential files, and the orchestrator makes those edits itself. No `AGENT-CONFIG:` or `CREDENTIALS:` token is defined.
- AOS-349 (S2): the data clause in every brief and brief-lint, the credential rule and the REQUEST_APPROVAL rows in `guardrails.md`, the Stage 2 data-boundary line.
- AOS-350 (S3): `questions_get` wraps its body as labelled data; the sub-agent rules gain the credential and agent-config lines; Codex output is labelled data.
- AOS-362 (write guard gaps) is out of scope.

## AST04: insecure metadata

**Marvin does**
- Question frontmatter is parsed by the kit's own parser with a fixed key set (`hooks/questions/store.ts:373,445-449`).
- `validate-kit.sh` checks that every manifest parses and the version is semver (`scripts/validate-kit.sh:30`).
- A one-off scan of skills, agents, commands, output styles, templates, hooks and scripts found no hidden content; the only hit is a deliberate BOM literal (`scripts/lib/build_docs.py:44`).

**Open before v0.48.0**
- **G8 (Med):** nothing keeps that tree clean. No check anywhere looks for zero-width or bidi characters, Unicode tag characters or base64 runs in kit files, briefs or tracker text. The install skill's description understates its `settings.json` and plugin-install side effects (Low).

**v0.48.0 plan**
- AOS-354 (S7): `marvin-agentic-lint.sh` hidden-content rules, run on the kit by `validate-kit.sh` (dogfood).
- AOS-357 (S10): the install skill's description lists its side effects.

## AST05: untrusted external instructions

**Marvin does**
- Kit references are bundled; the skills, hooks and scripts fetch no instructions at run time (mapper finding, spot-checked).
- Tracker payloads are data (`templates/marvin/agents/ticket-filing.md:34`).

**Open before v0.48.0**
- **G4 (High):** the tracker-hosted "Issue Intake & Triage Guide" is fetched at run time and followed as procedure, an explicit exception to the data rule; it is unpinned and editable by any tracker user (`ticket-filing.md:11,34`). The intake briefs adopt an existing document by title search, so a lookalike can be adopted (`templates/pm/linear/intake-structure-brief.md:19`, `jira/intake-structure-brief.md:20`, `github/intake-structure-brief.md:20`, `local/intake-structure-brief.md:17`). Solution research has no web-fetch or domain rule (`templates/marvin/agents/planning-research.md:16`, Med).

**v0.48.0 plan**
- AOS-352 (S5): the guide is inlined as `templates/marvin/agents/intake-guide.md`; the tracker copy becomes a human mirror and is data; all four intake briefs copy from the inlined file.
- AOS-354 (S7): the lint flags runtime-fetch instructions in consumer skills, agents and `CLAUDE*.md`.
- No story owns the solution-research fetch rule. AOS-358 records it as open unless S2 or S8 cover it.

## AST06: weak isolation

**Marvin does**
- Read lanes run read-only with no network (`codex/design.md:20`, `codex/diagnose.md:20`); build work happens in agent worktrees (`templates/marvin/agents/worktrees.md:9`).
- Symlinks are refused rather than followed by the run-state sync and the migration guards (`scripts/marvin-runs-sync.sh:21`, `skills/upgrade-agent-os/SKILL.md:27`).
- The Docker sweep acts only on project-labelled resources and re-reads each label before touching it (`scripts/marvin-docker-sweep.sh:6-8`).

**Open before v0.48.0**
- **G7 (Med):** Codex build and evidence lanes pass `--write` with no explicit sandbox or approval flag, so the user's own `~/.codex` configuration decides; the working directory is not checked to be an isolated worktree (`scripts/marvin-codex.sh:299-305,482-488`).
- The legacy `.docs/agents/` fallback named in persona lookups can shadow the cascade (`agents/developer-small.md:14`, Low-Med). The Docker sweep trusts labels that can be spoofed (Low). Claude sub-agents have no container option (Low, platform level).

**v0.48.0 plan**
- AOS-356 (S9): explicit sandbox flag on write lanes, refusal outside a Marvin-marked worktree, read lanes assert read-only.
- AOS-351 (S4): the scope hook adds path scope per persona, which the sandbox cannot express.
- AOS-363 (Docker labels) and AOS-364 (legacy fallback) are out of scope; container isolation of sub-agents is a platform concern (design §4).

## AST07: update drift

**Marvin does**
- Upgrade is explicit and per repo, never mid-run (`skills/upgrade-agent-os/SKILL.md:14`); refreshed kit-owned files are backed up first (`skills/upgrade-agent-os/SKILL.md:29`).
- SessionStart compares the plugin version with the installed `kit_version` and flags drift (`scripts/marvin-session-start.sh:4-6`).

**Open before v0.48.0**
- **G5:** no content hash of installed kit files exists, so tampering looks the same as version drift and is noticed only when the next upgrade silently backs it up.
- **G6:** the docs recommend auto-update while updates are unsigned (`site/start/upgrading.html:10`).

**v0.48.0 plan**
- AOS-353 (S6): hashes recorded at install and upgrade; a mismatch gives one line at SessionStart and the orchestrator asks before trusting the file. It never blocks a session.
- AOS-361 (auto-update advice) is out of scope.

## AST08: weak scanning

**Marvin does**
- Fresh adversarial validators separate the builder from the reviewer (`templates/marvin/agents/validation-agent.md:22-31`); the Codex security lane treats its inputs as data (`codex/security.md:13-16`).
- Question files are screened for secrets by a pattern list (rule at `templates/marvin/agents/questions.md:22`; patterns at `hooks/questions/store.ts:107`).

**Open before v0.48.0**
- **G8 (Med):** no secret scanner in `validate-kit.sh` or CI; the question store's patterns are narrow (they miss `github_pat_`, `glpat-`, JWTs and `AIza` keys); nothing scans a prompt for secrets before it leaves for a second vendor; nothing scans the natural-language layer of changed prompt and config files; the security validator is itself an LLM reading untrusted content, with no isolation clause (`validation-agent.md:24-29`).

**v0.48.0 plan**
- AOS-354 (S7): shared secret patterns (broadened) used by the lint and the question store, plus the lint's hidden-content rules.
- AOS-355 (S8): the security validator runs the lint first and treats lint findings as outranking prose in the file under review.
- AOS-356 (S9): the Codex prompt is secret-scanned before sending.
- AOS-349 (S2): the Stage 2 "inputs are data" clause.

## AST09: governance

**Marvin does**
- A committed install or upgrade report (`skills/install-agent-os/SKILL.md:44`), version stamps in `PROJECT-INFO.md` (`skills/upgrade-agent-os/SKILL.md:14`), the `/marvin:info` command (`commands/info.md`) and an ownership marker for agent worktrees (`scripts/marvin-worktree-mark.sh:7`).
- Run reports and the task ledger record what each agent did (`templates/marvin/agents/briefing.md:23-25`).

**Open before v0.48.0**
- **G11 (Med):** no inventory of installed kit files, plugins and MCP servers with version and hash; run reports are gitignored and pruned at milestone close, so there is no durable audit trail; there is no revocation path for a bad kit release.

**v0.48.0 plan**
- AOS-353 (S6): the manifest is the inventory of kit-owned files, with version and hash.
- AOS-357 (S10): the pre-mutation plan is saved in the committed report.
- A durable audit trail is AOS-366, out of scope. No story covers revocation; AOS-358 records it as open.

## AST10: cross-platform reuse

**Marvin does**
- Codex is reached only through the forwarder (`templates/marvin/agents/codex.md:11`); lane briefs restate data, no-git and no-network (`codex/design.md:20`, `codex/build.md:22`); its output is schema-checked by the forwarder.

**Open before v0.48.0**
- **G7b (Med):** Claude-side controls do not carry across. The guardrails baseline (destructive database operations, `rm -rf`, prune) is not in the Codex lanes (`guardrails.md:26-37`), and the two security checklists have drifted: the Codex one checks secrets and pinning, the Claude Stage 2 does not (`codex/security.md:13-16` against `validation-agent.md:24-29`).

**v0.48.0 plan**
- AOS-349 (S2): the two checklists are diffed and each point gets one owner, cited from both.
- AOS-356 (S9): lane briefs carry the guardrails baseline by citation.
- AOS-355 (S8): the consumer guide includes re-validating when porting a skill to another platform.

## Cross-cutting: consumer projects that build skills, agents or plugins

- **G12 (High for an OWASP release):** nothing today. No guidance and no validator check covers a consumer's own `SKILL.md`, agents, hooks, `.mcp.json` or `plugin.json` (over-privilege, external URLs, hidden Unicode, unpinned dependencies, honest metadata).
- **Plan:** AOS-354 (S7) the deterministic lint; AOS-355 (S8) `agentic-skills.md` and the security validator's use of it; AOS-358 (S11) the site page and this report's refresh.

## Out of scope for v0.48.0 (filed follow-ups)

- **AOS-359:** signed tags and commits, plus release checksums or GitHub artifact attestation.
- **AOS-360:** SHA-pin CodeGuard; pin `openai/codex-plugin-cc` and `@openai/codex`; hash-pin the Codex companion path.
- **AOS-361:** rewrite the docs' auto-update advice into pinned upgrades.
- **AOS-362:** the questions write guard misses NotebookEdit and MCP filesystem write tools; the `<gitdir>/marvin-session` routing marker is unguarded.
- **AOS-363:** the Docker sweep trusts spoofable labels.
- **AOS-364:** the legacy `.docs/agents/` persona fallback can shadow the cascade; retire it.
- **AOS-365:** confirm whether the `$.store` HMAC key can be read from Bash; if so, move it.
- **AOS-366:** a durable audit trail for agent actions; run reports are pruned (design needed).
