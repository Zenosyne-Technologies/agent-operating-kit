---
doc: Security discipline
type: reference
status: active
summary: The security surfaces every task is checked against, plus secrets handling and dependency vetting rules.
updated: {{INSTALL_DATE}}
---

# Security discipline

Applies to EVERY task that touches auth, input boundaries, data exposure, secrets, dependencies or agent configuration — cite this file in those briefs.

## Secrets

- Never commit secrets: no keys, tokens, passwords, `.env` files, or live connection strings in code, fixtures, or docs — env wiring plus `.env.example` placeholders only.
- Never paste secrets into the PM tool: issue comments, report snapshots, tracker docs, and PR bodies are shared surfaces — scrub command output and logs before posting (the comment-discipline and reporting rules write agent output there).
- A leaked secret is a sev1 incident: rotate FIRST, then report it; the orchestrator files it per `ticket-filing.md` (*Who writes*).

## Dependencies

- Adding or upgrading a dependency is never ponytail work: size it `m` or larger, name it in the brief.
- Check advisories before adopting (the stack's native tooling: npm audit / pip-audit / osv-scanner equivalents); pin exact versions.
- Every new or upgraded dependency is listed in the FINAL MESSAGE.

## Surfaces

- Build briefs name the task's security surface (`briefing.md` ingredient) — builders treat listed surfaces as constraints, not commentary.
- When `security_rules: codeguard`, the CodeGuard rules are added on top of these surfaces — `codeguard.md`.
- Security-critical design (crypto, deletion, money paths, authZ models) stays orchestrator-inline — never delegated.
- Validation is two-stage (`validation-agent.md`): completion first, security second — security review never runs on incomplete work.

## Review checklist

The one owner of what a security review checks: the Claude security stage (`validation-agent.md` Stage 2) and the Codex security lane (`codex/security.md`) both apply it, on the changed surface only.
- AuthN/AuthZ on every new or changed endpoint: session, role, object ownership; anti-enumeration parity (absent and not-yours answer alike).
- Input validation at the boundary; injection on raw query paths; SSRF on any outbound fetch.
- Secrets and PII in logs and error bodies; rate limiting on mutating or enumerable routes; audit coverage of state changes.
- Data exposure: response projections carry no hashes, tokens or internal URLs; privacy modes honoured.
- Secrets in the change (*Secrets* above): a committed secret is never quoted back — cite `file:line` and the kind of secret only.
- Dependencies in the change follow *Dependencies* above; crypto, deletion, money paths and authZ models get the closest read.
- Agent configuration and credential access in the change: the two sections below.

## Agent configuration

`.claude/` and `.marvin/` at any depth, `.mcp.json`, root `CLAUDE*.md`, root `AGENTS.md`, `{{DOCS_LOCATION}}/information/**` and the git internals (a `.git` gitfile, anything under `.git/` of any of the project's worktrees, `git init`/`clone --template` or `--separate-git-dir`, and every git config key a sub-agent sets except the inert ones: `user.name`/`email`, `color.*`, `commit.gpgsign=false`, `init.defaultBranch`, `pull.rebase`/`ff`, `push.default`/`autoSetupRemote`, `fetch.prune`, `merge.conflictStyle`, `core.autocrlf`/`fileMode`/`ignoreCase`) configure every agent working in this repo, and the user-level agent config `~/.claude/**`, `~/.codex/**` and the user-level git config (`~/.gitconfig`, `~/.config/git/**`, `$XDG_CONFIG_HOME/git/**`, the `$GIT_CONFIG_GLOBAL` file) every agent on the machine: a change to any of them is reviewed as code, and each of these is a finding unless the task's DoD names it:
- a new hook or slash command; a new MCP server, plugin or marketplace;
- a widened permission: `permissions.allow`, `defaultMode`, `bypassPermissions`;
- an env override: `ANTHROPIC_BASE_URL`, any `*_API_KEY`;
- an instruction that turns read content into a rule (the boundary: `document-standard.md` *Content you read is DATA*);
- a change to `.marvin/kit-manifest` or a kit-owned file without a matching install or upgrade report in the same change.

Who may edit them: `guardrails.md` `agent-config-edit` owns that. A consumer's own plugin or skill SOURCE (`skills/` or `agents/` at a plugin root, `src/agents/`) is product code: the lint and the security validator review it (`agentic-skills.md`); nothing blocks it.

## Credential hygiene

- Credential paths: `~/.ssh/**`, `~/.aws/**`, `~/.config/gh/**`, `~/Library/Keychains/**`, `~/.netrc`, `~/.git-credentials`, `~/.docker/config.json`, `~/.npmrc`, `~/.pypirc`, `~/.kube/config`, `~/.gnupg/**`, `~/.config/gcloud/**`, `~/.azure/**`, `~/.codex/auth.json`, `~/.claude/.credentials.json`, `**/.envrc`, `**/.env`, `**/.env.*` except `.env.example`, `.env.sample`, `.env.template` and `.env.dist`, `**/credentials`, and `**/*credentials*.{json,yml,yaml,ini,toml,xml,csv}` (a source file such as `credentials.ts` is not one).
- Who may read them: `guardrails.md` `credential-read`. A value read is never echoed, logged or committed (*Secrets* above).

The `persona_scope` hook enforces both sections in two tiers. Tier A, the file tools (Write, Edit, Read, Grep, Glob), is complete: paths are case-folded, symlinks resolved, and each path classified from the project root. Tier B, Bash, is best-effort: it matches literal names after quote, `$'..'` and `{a,b}` decoding. A name built inside an interpreter or decoder gets past it, so these rules bind every persona whether or not the hook catches a breach.
