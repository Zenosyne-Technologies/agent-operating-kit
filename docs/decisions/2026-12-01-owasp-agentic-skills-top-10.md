# OWASP Agentic Skills Top 10: Marvin audit

Date: 2026-12-01 (baseline, AOS-348) · Refreshed 2026-12-02 with the final v0.48.0 state (AOS-358) · Status: FINAL for v0.48.0 · Epic AOS-347 · Release: plugin version 0.48.0 · OWASP source commit `d6f7d7d`

## Source and method

- **OWASP source:** `github.com/OWASP/www-project-agentic-skills-top-10` at commit `d6f7d7d0de314f52a83a85d1828e06ab096e595c` (2026-08-12, site badge "1.0-2026"). Licence CC-BY-SA-4.0: this report paraphrases, cites each risk by its AST ID, and copies no checklist text.
- **Kit baseline:** `develop` at `3222833` (v0.46.1). Every `file:line` below was re-checked against the tree at `8a66c03` (v0.47.0 merged back); where a line moved since the baseline, the current line is given.
- **Method:** three read-only mappers (skills, personas, distribution; hooks, scripts, module; cascade guides), spot-checked by the planning session. The result is the gap list G1 to G12 used below (G6b and G7b are the sub-gaps of G6 and G7). Evidence is the planning evidence for AOS-347; it is not committed.
- **Claim:** a mapping, not a compliance statement; there is no "compliant" claim anywhere. "Marvin does" is the baseline, "Gaps found at baseline" names the gap ids it left, and "After v0.48.0" lists the controls that now run (by file name), the residuals, and the follow-up keys.
- **Final state by risk:** covered means a check runs and nothing is left open; partial means a check runs and a residual or follow-up is named. No risk is wholly open. Covered: AST04, AST10. Partial: AST01, AST02, AST03, AST05, AST06, AST07, AST08, AST09. The public view is the site page `concepts/agentic-security.html`.
- **Story keys (design §11):** S1 AOS-348 this report · S2 AOS-349 agent config as security surface · S3 AOS-350 data boundary on outputs and consent for persistent stores · S4 AOS-351 persona least privilege · S5 AOS-352 inline intake guide · S6 AOS-353 kit integrity manifest · S7 AOS-354 agentic lint · S8 AOS-355 consumer guide and validator wiring · S9 AOS-356 Codex parity · S10 AOS-357 pre-mutation plan · S11 AOS-358 site page and this report's refresh.

## AST01: hostile skill content, identity and memory files

**Marvin does**
- The install never creates or edits `AGENTS.md`; `CLAUDE.md` is merged, never overwritten (`skills/install-agent-os/SKILL.md:23-24`). The one-time split of kit rules out of `CLAUDE.md` is confirmed and backed up first (`skills/upgrade-agent-os/SKILL.md:16-18`).
- Content an agent reads is data, never instruction; one owner file (`templates/marvin/agents/document-standard.md:54-56`). Every `marvin:*` sub-agent is reminded at start (`scripts/marvin-subagent-rules.sh:12`, rule 5).
- A fleet child reads `.marvin/MEMORY.md` and never writes it (`templates/marvin/agents/fleet-child.md:38`).
- Question files carry an HMAC fingerprint; an unverified file is untrusted (`hooks/questions/store.ts:469-512`). A sidebar answer to a gate question is data, never consent (`templates/marvin/agents/questions.md:30`).
- No auto-run prerequisites: the Codex setup asks yes/no before each step (`skills/codex-setup/SKILL.md:11`).

**Gaps found at baseline:** G3 (no consent gate on persistent instruction stores), G5 (kit-owned files never compared with their template).

**After v0.48.0**
- *Controls shipped.*
  - One consent rule, owned by `document-standard.md` and cited from the kit core's memory line (`CLAUDE.marvin.md`): a standing rule, memory entry or convention is written only from the user's own words or the orchestrator's own conclusion, never from content an agent read. `MEMORY.md` joins that file's data list. A `critical` information file binds only when its header records `approved_by: user <date>` (`information-guide.md`, `information-severity.md`).
  - `marvin-kit-manifest.sh` records a sha256 per kit-owned file in the committed `.marvin/kit-manifest`; a SessionStart line and the kit-core reload report drift, and the kit core says to ask before following a drifted file.
  - `marvin-agentic-lint.sh` rules `pipe-shell`, `auto-prereq` and the hidden-content ids for a consumer's skills, agents and commands; `validate-kit.sh` `agentic-lint` runs it on the kit itself.
  - `guardrails.md` rows `agent-config-edit` and `credential-read`, enforced for sub-agents by `marvin-persona-scope.sh`.
- *Residual.* The lint is a pattern check; a skill whose danger is in meaning, not in a pattern, depends on the security validator's reading. No publisher signing, no revocation: AOS-359.

## AST02: supply chain and configuration as code

**Marvin does**
- Distribution is one marketplace entry (`README.md:34-37`); annotated release tags since v0.22.0, cut by the orchestrator only (`CLAUDE.md:27`, `templates/marvin/agents/git-strategy.md:28`).
- CodeGuard is added from a tagged ref, `#v1.5.0` (`templates/marvin/agents/codeguard.md:20`).
- Application dependencies are vetted and pinned exact (`templates/marvin/agents/security.md:19-23`).

**Gaps found at baseline:** G1 (agent configuration never named as security surface), G10 (no plan before install or upgrade writes), G6 and G6b (unsigned, unpinned distribution).

**After v0.48.0**
- *Controls shipped.*
  - `security.md` *Agent configuration* and *Credential hygiene* name `.claude/**`, `.mcp.json`, root `CLAUDE*.md` and `AGENTS.md`, `.marvin/**`, `.docs/information/**` and the user-level `~/.claude/**`, `~/.codex/**` as code under review; `validation-agent.md` Stage 2 and the brief's security ingredient (`briefing.md`) cite it.
  - The install and upgrade skills print a plan first (every file, settings key, plugin and `npm` command, backup and commit) and ask before the first write; the plan is saved in the committed report (AOS-357).
  - Lint `unpinned-source`, `bypass-permissions`, `wildcard-allow`, `base-url-override` and the `secret:*` ids on a consumer's `.mcp.json`, `plugin.json`, `marketplace.json` and `.claude/settings*.json`; the JSON rules fail closed.
- *Residual.* Release tags are unsigned and no checksum or attestation is published (AOS-359). CodeGuard, the Codex plugin and the Codex CLI are not hash-pinned (AOS-360).

## AST03: over-privilege and logic-layer prompt injection

**Marvin does**
- The Codex forwarder persona holds only `Bash, Read, Write` (`agents/codex.md:6`); the design and diagnose Codex lanes are read-only (`templates/marvin/agents/codex/design.md:20`, `codex/diagnose.md:20`) and the build lane is told to reach no network (`codex/build.md:22`).
- A sub-agent has no channel to the user and stops on a CLARIFY or REQUEST_APPROVAL hit (`templates/marvin/agents/guardrails.md:22`). A sidebar answer is never consent (`questions.md:30`). Only the orchestrator opens or resolves questions (`questions.md:17`); a master relays a child's answer by rule (`templates/marvin/agents/fleet.md:49`).
- A brief that reverses mid-run is treated as possible injection (`briefing.md:28`).

**Gaps found at baseline:** G2 (14 of 15 personas declared no `tools:`), G9 (data boundary and credential reads unguarded).

**After v0.48.0**
- *Controls shipped.*
  - Every persona declares `tools:` or `disallowedTools:`; the `persona-tools` check of `validate-kit.sh` enforces it.
  - `marvin-persona-scope.sh`, a PreToolUse hook for `marvin:*` sub-agents keyed on `agent_type`, mode `persona_scope: block | advise | off`. Read-only personas write only under `.marvin/runs/` (the researcher also `.docs/researches/`); no persona writes an agent-config path or reads a credential path. Decision D9: the hook cannot see a brief, so there is no reservation token; the orchestrator makes those edits itself.
  - Two guarantee tiers. Tier A (Write, Edit, MultiEdit, NotebookEdit, Read, Grep, Glob) is complete: case-folded, symlink-resolved, classified from the project root. Tier B (Bash) is best-effort: literal names after quote removal, `$'..'` decoding and brace expansion, plus the explicit write positions.
  - Git internals are agent config: no sub-agent writes a `.git` gitfile or anything under `.git/`, and a sub-agent's `git config` write is allowed only for inert keys. User-level git config (`~/.gitconfig`, `~/.config/git/`), `git init` and `clone --template`, and every worktree's gitfile and `.marvin/` count as agent config too. `persona_scope` is the stricter of every candidate project root.
  - Git's own output-file options (`--output`, `format-patch -o`, `archive -o`, `bundle create`) count as writes; `git sparse-checkout` is refused; a tracked `.marvin/PROJECT-INFO.md` that is missing on disk makes the hook act as `block`.
  - A `DATA:` line in every brief, checked by `marvin-brief-lint.sh`; the data clause in Stage 2; `questions_get` returns labelled data; the sub-agent rules carry the credential and agent-config lines; `guardrails.md` carries the new rows.
- *Residual (accepted).*
  - Names built at run time inside an interpreter or decoder (`python -c`, `node -e`, `base64 -d`, `printf '\x..'`).
  - Env-only write targets that name nothing guarded.
  - Build-cache writes by a build or test command (spec C2).
  - A link created in a temp folder (Tier B; validators write test output to `mktemp` dirs, which outranks the check).
  - A repo-root Grep over a gitignored `.env`.
  - A developer persona is denied `cp .env.example .env`: env setup is the orchestrator's.
  - The hook relies on `agent_type` being present in a sub-agent's input (seen on CLI 2.1.330 and 2.1.332; not checked on 2.1.318, which CI pins); absent, it stays silent and never blocks the orchestrator.
  - A Bash command over 128 KiB, a name-checked heredoc body over 16 KiB, an over-long word that holds an expansion, or a command too complex to check within the time budget, is refused rather than checked in `block` mode, and only advised in `advise` mode.
  - A pulled or applied commit can change agent config; it leaves a commit trace.
  - Files your own git config includes, and a global hooks folder you already have, are not guarded.
  - Checking out or resetting to a commit from before the install removes the settings; it leaves a trace in git.
  - AOS-362 (write-guard gaps) and AOS-365 (HMAC key location) remain.

## AST04: insecure metadata

**Marvin does**
- Question frontmatter is parsed by the kit's own parser with a fixed key set (`hooks/questions/store.ts:373,445-449`).
- `validate-kit.sh` checks that every manifest parses and the version is semver (`scripts/validate-kit.sh:30`).
- A one-off scan of skills, agents, commands, output styles, templates, hooks and scripts found no hidden content; the only hit is a deliberate BOM literal (`scripts/lib/build_docs.py:44`).

**Gaps found at baseline:** G8 (nothing kept the kit tree clean of hidden content).

**After v0.48.0**
- *Controls shipped.* `marvin-agentic-lint.sh` rules `hidden-unicode`, `bidi`, `tag-chars`, `control-char` and `base64-run` on every text file, with decoded-string checks for JSON keys and values; `validate-kit.sh` `agentic-lint` runs them on the kit's own agent surfaces (justified entries only in `scripts/lib/agentic-lint-allow.txt`). The install skill's description lists its side effects. `agentic-skills.md` tells a consumer to keep names and descriptions honest.
- *Residual.* Without `python3` the JSON rules report `json-unparsed` (fail closed) and exotic filesystem case-folding of scope names is not modelled. Whether a description matches behaviour is a validator judgement, not a lint rule.

## AST05: untrusted external instructions

**Marvin does**
- Kit references are bundled; the skills, hooks and scripts fetch no instructions at run time (mapper finding, spot-checked).
- Tracker payloads are data (`templates/marvin/agents/ticket-filing.md:34`).

**Gaps found at baseline:** G4 (the tracker-hosted intake guide was fetched and followed as procedure).

**After v0.48.0**
- *Controls shipped.* The guide is inlined as `templates/marvin/agents/intake-guide.md` and installed with the cascade; the tracker document is a human mirror and data; all four intake briefs copy from the inlined file. Lint `runtime-fetch` flags a URL with a fetch or follow verb in a consumer's skills, agents and `CLAUDE*.md`; `agentic-skills.md` tells builders to inline or pin and hash what they reference.
- *Residual.* Solution research (`planning-research.md`) still has no web-fetch or domain rule. No ticket is filed for it. The GitHub intake still adopts an existing issue by title search, as an idempotent re-run; the adopted text is data, so it cannot steer an agent.

## AST06: weak isolation

**Marvin does**
- Read lanes run read-only with no network (`codex/design.md:20`, `codex/diagnose.md:20`); build work happens in agent worktrees (`templates/marvin/agents/worktrees.md:9`).
- Symlinks are refused rather than followed by the run-state sync and the migration guards (`scripts/marvin-runs-sync.sh:21`, `skills/upgrade-agent-os/SKILL.md:27`).
- The Docker sweep acts only on project-labelled resources and re-reads each label before touching it (`scripts/marvin-docker-sweep.sh:6-8`).

**Gaps found at baseline:** G7 (Codex write lanes left the sandbox to the user's own configuration, with no worktree check).

**After v0.48.0**
- *Controls shipped.* `marvin-codex.sh` passes the companion's one sandbox switch on write lanes, states the effective sandbox on stderr, and refuses a write lane outside a linked, Marvin-marked worktree (or Claude Code's isolation worktree), symlink-proof; read lanes assert read-only on the result. `marvin-persona-scope.sh` adds per-persona path scope, which a sandbox cannot express.
- *Residual.* Claude sub-agents have no container option (platform level). The Docker sweep still trusts spoofable labels (AOS-363). The legacy `.docs/agents/` fallback can still shadow the cascade (AOS-364). A cross-repo isolation worktree is permitted by the spec.

## AST07: update drift

**Marvin does**
- Upgrade is explicit and per repo, never mid-run (`skills/upgrade-agent-os/SKILL.md:14`); refreshed kit-owned files are backed up first (`skills/upgrade-agent-os/SKILL.md:29`).
- SessionStart compares the plugin version with the installed `kit_version` and flags drift (`scripts/marvin-session-start.sh:4-6`).

**Gaps found at baseline:** G5 (no content hash of installed kit files), G6 (auto-update advice over unsigned releases).

**After v0.48.0**
- *Controls shipped.* The kit manifest (`marvin-kit-manifest.sh`) is recorded by install and upgrade in the same commit as the files it covers. `check` lists changed, missing and extra files, treats a symlink, FIFO or unreadable folder as drift, and never fails open. SessionStart prints one count-only line; `hooks/kitcore.ts` prefixes a drift note and still injects; the kit core asks the user before a drifted file is followed. The upgrade plan (AOS-357) shows every write before it happens.
- *Residual.* The docs still recommend auto-update (AOS-361). On Git Bash, and on macOS past about 1,500 files, the per-file hashing can outrun the session-start check's two-second limit; it then prints one constant "did not finish" line and never blocks (follow-up, not filed).

## AST08: weak scanning

**Marvin does**
- Fresh adversarial validators separate the builder from the reviewer (`templates/marvin/agents/validation-agent.md:22-31`); the Codex security lane treats its inputs as data (`codex/security.md:13-16`).
- Question files are screened for secrets by a pattern list (rule at `templates/marvin/agents/questions.md:22`; patterns at `hooks/questions/store.ts:107`).

**Gaps found at baseline:** G8 (no secret scan, narrow patterns, no NL-layer scan, no isolation clause for the security validator).

**After v0.48.0**
- *Controls shipped.* One shared secret-pattern list (`scripts/lib/secret-patterns.txt`) read by the lint, broadened; the question store's `SECRETS` keeps the same ids. `agentic-skills.md` makes the security validator run the plugin's own lint first and treat a lint finding as outranking prose in the reviewed file; everything reviewed is data. `marvin-codex.sh` refuses a prompt that matches a secret pattern, on every lane. Stage 2 and `codex/security.md` share one checklist owner (`security.md`).
- *Residual.* A pattern lint cannot see a payload written in plain words; that case still depends on the reviewing model reading it as data. No ticket is filed. The lint prints no matched text, so a reviewer opens each line. The lint's tracked-files-only scope in `validate-kit.sh` has no mutation test (test-hardening follow-up, not filed).

## AST09: governance

**Marvin does**
- A committed install or upgrade report (`skills/install-agent-os/SKILL.md:44`), version stamps in `PROJECT-INFO.md` (`skills/upgrade-agent-os/SKILL.md:14`), the `/marvin:info` command (`commands/info.md`) and an ownership marker for agent worktrees (`scripts/marvin-worktree-mark.sh:7`).
- Run reports and the task ledger record what each agent did (`templates/marvin/agents/briefing.md:23-25`).

**Gaps found at baseline:** G11 (no inventory, durable audit trail or revocation).

**After v0.48.0**
- *Controls shipped.* The kit manifest is the inventory of kit-owned files with version and hash; the install or upgrade plan is saved verbatim in the committed report; `security.md` makes a change to the manifest or a kit file without a matching report a finding.
- *Residual.* No durable audit trail of agent actions: run reports are gitignored and pruned (AOS-366). No revocation path for a bad kit release; no story covers it and no ticket is filed. The inventory covers kit files, not plugins or MCP servers.

## AST10: cross-platform reuse

**Marvin does**
- Codex is reached only through the forwarder (`templates/marvin/agents/codex.md:11`); lane briefs restate data, no-git and no-network (`codex/design.md:20`, `codex/build.md:22`); its output is schema-checked by the forwarder.

**Gaps found at baseline:** G7b (Claude-side controls did not carry to Codex).

**After v0.48.0**
- *Controls shipped.* `security.md` *Review checklist* is the one owner of what a security review checks, applied by the Claude Stage 2 and the Codex security lane (the lane fails closed if the file is unreadable). Codex build, review and security lanes cite the `guardrails.md` *Generic baseline*, `agent-config-edit` and `credential-read` included. `agentic-skills.md` says to re-validate a surface ported to another platform.
- *Residual.* Marvin does not adopt a portable signed skill format (design non-goal). A Codex lane's guard is a brief clause plus the sandbox, not the persona scope hook, which covers `marvin:*` sub-agents only.

## Cross-cutting: consumer projects that build skills, agents or plugins

- **G12 (High for an OWASP release), at baseline:** nothing. No guidance and no validator check covered a consumer's own `SKILL.md`, agents, hooks, `.mcp.json` or `plugin.json` (over-privilege, external URLs, hidden Unicode, unpinned dependencies, honest metadata).
- **After v0.48.0:** `marvin-agentic-lint.sh` (AOS-354) is the deterministic check; `templates/marvin/agents/agentic-skills.md` (AOS-355) maps AST01 to AST10 to its rule ids and sets the security validator's lint-then-checklist step, using the plugin's own lint script only and never `--allow`. The public view is the site page `concepts/agentic-security.html` (AOS-358).

## Out of scope for v0.48.0 (filed follow-ups)

- **AOS-359:** signed tags and commits, plus release checksums or GitHub artifact attestation.
- **AOS-360:** SHA-pin CodeGuard; pin `openai/codex-plugin-cc` and `@openai/codex`; hash-pin the Codex companion path.
- **AOS-361:** rewrite the docs' auto-update advice into pinned upgrades.
- **AOS-362:** the questions write guard misses NotebookEdit and MCP filesystem write tools; the `<gitdir>/marvin-session` routing marker is unguarded.
- **AOS-363:** the Docker sweep trusts spoofable labels.
- **AOS-364:** the legacy `.docs/agents/` persona fallback can shadow the cascade; retire it.
- **AOS-365:** confirm whether the `$.store` HMAC key can be read from Bash; if so, move it.
- **AOS-366:** a durable audit trail for agent actions; run reports are pruned (design needed).

## Residuals recorded at the release (not tickets)

- Persona scope Tier B (Bash) is best-effort: run-time name building in interpreters and decoders, env-only targets, build-cache writes (spec C2), a link created in a temp folder, a repo-root Grep over a gitignored `.env`.
- The agentic lint without `python3` fails closed on JSON files; exotic filesystem case-folding of scope names is not modelled.
- The kit manifest check on Git Bash, and on macOS past about 1,500 files, can outrun the session-start two-second limit; it then prints one constant "did not finish" line, never silence (batching the hash is a sev4 follow-up, not filed).
- The scope hook needs `agent_type` in a sub-agent's PreToolUse input: seen on CLI 2.1.330 and 2.1.332, not checked on 2.1.318 (CI pins it).
- Not filed as tickets yet: a fetch and domain rule for solution research (AST05), a revocation path for a bad kit release (AST09), a mutation test for `validate-kit.sh`'s tracked-files-only lint scope.

## Release record

- Plugin version 0.48.0, epic AOS-347, stories AOS-348 to AOS-358; OWASP source at commit `d6f7d7d0de314f52a83a85d1828e06ab096e595c`, CC-BY-SA-4.0, paraphrased throughout.
- Branch `feature/AOS-347-owasp`; merge and tag are cut by the orchestrator per `git-strategy.md`. This report does not record a release sha.
