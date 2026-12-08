---
project: "{{PROJECT_NAME}}"
description: "{{ONE_SENTENCE_DESCRIPTION}}"
brief: "{{PROJECT_BRIEF}}"
owner: "{{OWNER_ORG_OR_PERSON}}"
pm_tool: {{PM_TOOL}}
tracker_coordinates: "{{TRACKER_COORDINATES}}"
project_key: {{PROJECT_KEY_OR_NA}}
hierarchy_levels: {{LEVELS}}
intake_guide_url: {{TRACKER_GUIDE_URL}}
stack: "{{LANGUAGES_FRAMEWORKS_DATASTORES}}"
dev_command: "{{DEV_COMMAND_AND_PORTS}}"
audience: {{AUDIENCE}}
project_size: {{PROJECT_SIZE}}
app_type: {{APP_TYPE}}
screens_guide: {{SCREENS_GUIDE}}
visual_validation: {{VISUAL_VALIDATION}}
model_profile: {{MODEL_PROFILE}}
docs_location: {{DOCS_LOCATION}}
issue_log_path: {{DOCS_ISSUE_LOG_PATH}}
telemetry: {{TELEMETRY}}
update_gate: advise
ticket_lint: block
worktree_sweep: on
docker_lint: advise
persona_scope: block
codex_handover: off
validation_strategy: claude
codex_lanes: []
codex_evidence: claude
security_rules: {{SECURITY_RULES}}
plugin_autoupdate: {{PLUGIN_AUTOUPDATE}}
# Optional overrides: session-budget.md, fleet.md, sub-sessions.md, resource-gate.md
# context_window_ktokens: 1000
# fleet_max_children: 3
# fleet_max_compactions: 3
# fleet_restart_max_pct: 33
# subsession_max: 3
# resource_gate: block
kit_version: {{KIT_VERSION}}
label_syntax_version: {{LABEL_SYNTAX_VERSION}}
---

# {{PROJECT_NAME}} — project information

Meta overview for foreign agents, agentic OS frameworks, and reporting tools. The YAML frontmatter above is the machine contract and the source of truth for facts; this body is the human overview. The orchestrator, which changes a fact below, updates the frontmatter in the same change (a sub-agent drafts the change; `.marvin/agents/guardrails.md` `agent-config-edit`). Facts only — operating rules live in `.marvin/CLAUDE.marvin.md` (imported by `CLAUDE.md`), `CLAUDE.md`'s project rules and `.marvin/agents/`.

- Repository layout: {{MONOREPO_OR_SINGLE + one-line top-level map}}
- Hierarchy details, virtual milestones, severity/size native mappings: `.marvin/agents/tracker-config.md`
- `screens_guide` points into the UI screen catalog (`{{DOCS_LOCATION}}/handbooks/developer/screens/index.md` by default) — the declared surface source design/visual review resolves against; `visual_validation` sets when that review runs (`per-task` | `milestone` | `off`); `model_profile` picks the model set the tiers run (`opus` | `fable`; absent reads as the `opus` profile, any other value is a must-act finding) — `.marvin/agents/model-profile.md`; to switch, edit it and run `/marvin:upgrade-agent-os`
- `update_gate` sets the user-update format check (`advise` | `block` | `off`, `.marvin/agents/user-updates.md` *Enforcement*); `plain_language` (`ste` | `off`; absent, empty or unknown = `ste`) turns off the plain-language checks, never the rules — `.marvin/agents/plain-language.md`; `context_window_ktokens`, `session_soft_ktokens` and `session_hard_ktokens` are optional overrides for `.marvin/agents/session-budget.md`; `fleet_max_children` (1–9), `fleet_max_compactions` (0–9) and `fleet_restart_max_pct` (1–99) are optional overrides for `.marvin/agents/fleet.md` / `fleet-child.md`; `harness_reminder` (3–50 = every N typed prompts, or `off`; absent = 10) sets the rules digest cadence; `subsession_max` (1–3, default 3) caps the sub-sessions (`.marvin/agents/sub-sessions.md`); `resource_gate` (`block` | `advise` | `off`; absent, empty or unknown = `block`) sets the machine-wide RAM gate — `.marvin/agents/resource-gate.md`, which also documents the tuning keys `resource_run_max_pct`, `resource_free_min_pct`, `resource_hold_max_min`, `resource_stack_slots`, `resource_heavy_cmds`, `resource_light_cmds`
- `ticket_lint` sets the tracker-write label check (`block` | `advise` | `off`; absent or empty = `advise`; an unknown value = `block`) — `.marvin/agents/ticket-filing.md`
- `worktree_sweep` sets the automatic worktree sweep (`on` | `check` | `off`; absent or invalid = `check`, which reports what it would remove and removes nothing) — `.marvin/agents/worktrees.md`
- `docker_lint` sets the Docker-label check (`advise` | `off`; absent or invalid = `advise`; `off` silences it) — `.marvin/agents/tidying.md`
- `persona_scope` sets the sub-agent scope check (`block` | `advise` | `off`; absent or empty = `advise`; an unknown value = `block`): read-only personas write only their run folder, no sub-agent writes agent config or reads credentials — `.marvin/agents/guardrails.md`
- `codex_handover` (`off` | `ask` | `auto`), `validation_strategy` (`claude` | `codex` | `four-eye` | `claude+lanes`), `codex_lanes` (any of `plan`, `review`, `security`, `design`) and `codex_evidence` (`claude` | `codex`) set the Codex handover — `.marvin/agents/codex.md`
- `security_rules` (`kit` | `codeguard`; absent, empty or unknown = `kit`) sets whether the security advisor and validators add the CodeGuard rules on top of the kit checklist — `.marvin/agents/codeguard.md`
- `plugin_autoupdate` (`on` | `off`; empty or any other value = `off`; absent = not asked yet, so `/marvin:upgrade-agent-os` asks) records the install or upgrade answer on Claude Code's own plugin auto-update for the `emprove` marketplace, which a yes declares in the committed `.claude/settings.json`
- Label registry: `.marvin/agents/label-syntax.md` · Filing rules: `.marvin/agents/intake-guide.md` (who files: `.marvin/agents/ticket-filing.md`)
- Operating rules: `.marvin/CLAUDE.marvin.md` (imported by `CLAUDE.md`) + the `.marvin/agents/` rules cascade
