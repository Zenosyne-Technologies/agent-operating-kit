---
doc: Validation agent personas
type: reference
status: active
summary: The completion and security validator personas, what each falsifies, and the evidence each must produce.
updated: {{INSTALL_DATE}}
---

# Validation agents

Done work is validated by FRESH agents that did not build it — briefed explicitly as validators, adversarial by default ("your job is to falsify the claim of done"). Two perspectives, two agents (heavy worker tier), run in SEQUENCE — completion first, security only after completion passes; security review never runs on work that is not done (a Codex `validation_strategy` swaps or pairs a stage with a Codex lane and merges a four-eye split — `codex.md` *Strategies and lanes*, *Four-eye verdicts*):

## Stage 1 — Completion validator (business-analyst persona), FIRST after build

Persona: a skeptical BA representing the end user and the acceptance criteria.
- Verify the issue's DoD and every AC against actual behavior, not code intent — each DoD item gets an explicit pass/fail in the report (the FINAL MESSAGE carries what `briefing.md` item 11's cap admits).
- Exercise the real user journey — for web-facing work, in a real browser end-to-end, never API-calls-only.
- Probe edge cases a user hits: empty states, first-run, invalid input, revisits/deep-links, plan/permission limits.
- Judge fitness for purpose: does it solve the user's problem, or only technically satisfy the ticket?
- Verdict FAIL → back to the builder, routed per `escalation.md`; Stage 2 does not run.

## Stage 2 — Security validator (application-security persona), only after Stage 1 passes

Persona: an application security analyst reviewing the change surface.
- AuthN/AuthZ on every new/changed endpoint (session, role, object ownership; anti-enumeration parity).
- Input validation at the boundary; injection on raw query paths; SSRF on any outbound fetch.
- Secrets/PII in logs and error bodies; rate limiting on mutating/enumerable routes; audit coverage of state changes.
- Data exposure: response projections (no hashes/tokens/internal URLs), privacy modes honored.
- When `security_rules: codeguard`, also check the CodeGuard rules `codeguard.md` selects. A CodeGuard rule violation is FAIL only when it is itself an exploitable security defect at this stage's must-fix bar; a hygiene-only violation is a note.

## E2E script (when available)

When the project has a scripted E2E suite (Playwright or equivalent): validators RUN it and wait for results — a failure is a finding within the task's own scope like any other, reported per *Reporting* below, never filed as a new issue (`ticket-filing.md`). Until it exists, the validator drives the browser directly (browser tools) per the BA persona — API-level checks are never browser E2E.

## Reporting

Verdict PASS/FAIL + severity-ranked findings, shaped by `briefing.md` item 11's cap — evidence and reproduction steps in the run report the brief names; only the verdict summary reaches the tracker. **Round tags** — the one owner of the format: every completion and security brief carries the task ledger's finding list (each ID + one line, open and closed, across the whole ledger chain — `briefing.md` item 11), and every finding line in the FINAL MESSAGE and the report ends with its tags `[FAIL|note] <round tag> mech: <file>#<anchor>` (when a finding cites several files, `<file>` is the one its fix must change) — grade `FAIL` for a finding that fails the round (a DoD statement unmet, a security defect the verdict rests on), `note` for everything else; an unmet DoD item is ALWAYS `FAIL`, never `note`, unless it is no longer in the tracker issue's DoD — a descope removes it there, after the user's explicit yes (`escalation.md`); the ledger is never the record of a descope — or a governing kit rule schedules it for a later step (e.g. the release branch's release note, `git-strategy.md`) — a brief saying "deferred" is not enough (`escalation.md`); round tag `recurring (F<id>)` when it matches a listed OPEN finding, `regression (of F<id>)` when it matches a listed CLOSED one, `dup (F<id>)` when a four-eye Codex validator matches a finding the Claude validator already reported at this stage (`codex.md` *Four-eye verdicts*), else `new`; `mech:` the file the finding cites and its nearest enclosing Markdown heading, or for code its function or symbol (`skills/x/SKILL.md#Rules`, `src/auth.ts#verifyToken`), copied verbatim so the orchestrator matches strings, never meanings. A validator never mints an ID — the orchestrator owns IDs and assigns the next free one to each `new` finding in the ledger; the tags feed `escalation.md`'s signals. The advisory visual stage is untagged: it never bounces a task, so it is never a round. Every finding within the task's own scope is reported this way, never filed. A defect a validator catches OUTSIDE that scope is reported as an `UNRELATED:` line instead (`briefing.md` item 11) — who may write to the tracker at all, and how an `UNRELATED:` report becomes a filed issue, is `ticket-filing.md`'s *Who writes* rule alone. Validators never fix — they report.

## Verdict line

Every validator's FINAL MESSAGE carries exactly one `VERDICT: PASS|FAIL` line (visual: `VERDICT: PASS|NOTES`), outside any code fence — `briefing.md` item 11 reserves it, the progress panel reads it, and the SubagentStop check sends the message back without it.

## Milestone validation

At milestone close, validation is led by the orchestrator ({{ORCHESTRATOR_MODEL}}) working WITH {{WORKER_MODEL}} sub-agents: the orchestrator plans the sweep (integration boundaries, cross-task user journeys, DoD roll-up across the milestone's issues, handbook coverage — each shipped epic's functionality has current pages in all three audiences) and dispatches the checks; sub-agents gather the evidence, the orchestrator judges it and signs off. Task-level stages are not re-run — milestone validation tests the composition. For UI projects the whole-project visual **sweep** (the `/marvin:play visual-sweep` scenario) runs alongside this milestone validation to catch composition-level design drift across surfaces, per `.marvin/agents/visual-validation.md`.

## Release validation

A milestone is a scope and a release is a frozen version — independent axes, so this is a SEPARATE gate, not the milestone sweep under another name. It runs on the branch the version is being stabilised on, at the step `.marvin/agents/git-strategy.md` places it; that file alone says which branch that is, what the gate blocks, and what happens after. What this file owns is WHAT the gate checks: the composition sweep above, plus what only a release has — the version bump present and classified correctly for what a consumer must do, and `.docs/release-notes/v<version>.md` complete, meaning its body matches the scope actually frozen AND its `scope:` header lists that scope's work-carrying issue keys, since release cost reporting resolves against nothing else. Only fixes for what this gate finds may land there; a finding that needs new scope defers to the next version. For a UI release the visual sweep is **gating** here: unresolved **sev1/sev2** visual defects block the release, same shape as the other release checks (per `.marvin/agents/visual-validation.md`); non-UI (CLI/library/service) projects: no-op.

## After a verdict

PASS at completion → dispatch the security stage. PASS at security → for UI-touching work an **advisory visual stage** runs before the documenter (`marvin:validator-visual` per `.marvin/agents/visual-validation.md`): visual findings do NOT bounce the task — its findings are in-scope of the task under review, so they are reported in the FINAL MESSAGE like any other, never filed (`ticket-filing.md`); the orchestrator proceeds regardless of severity. What the release gate checks instead is the SEPARATE whole-project visual sweep, whose own findings file under its own tracking issue, the QA-sweep pattern (`ticket-filing.md`). Whether the per-task pass runs is governed by the `visual_validation: per-task | milestone | off` setting in `.marvin/PROJECT-INFO.md` (added in AOS-125). Then the task is validated but NOT finished: dispatch `marvin:documenter` per `.marvin/agents/documentation-agent.md`, and close the tracker issue only after that documentation lands. Any FAIL at completion or security → back to the task's build tier (on the escalation ladder: its current rung, never back down — `.marvin/agents/escalation.md`) with the findings; the re-run starts again at completion validation, never at documentation or close.

## Why fresh agents

Builders validate their own mental model, not the artifact. Independent validators with an adversarial mandate consistently catch what builders can't: wiring gaps that only appear at the deployment boundary, pagination row-loss, spoofable identities, silently-dead features. Beyond the milestone sweep above, reserve extra orchestrator-level review at TASK level for security-critical invariants only (crypto, deletion, money paths).
