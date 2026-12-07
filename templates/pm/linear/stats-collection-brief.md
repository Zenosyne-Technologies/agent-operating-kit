---
doc: Stats collection brief — Linear
type: reference
status: active
summary: The dispatchable brief that snapshots label-dimension statistics from Linear into a report file.
updated: {{INSTALL_DATE}}
---

# Agent brief: collect tracker statistics (Linear)

Fill the placeholders, then hand this brief verbatim to an agent (works at the small-worker tier; micro-model if your Linear MCP tools are reliable).

---

Collect issue statistics for {{PROJECT_NAME}} from Linear. Work synchronously, no sub-agents.

TOOLS: one tool-search call for: list_issues, list_issue_labels, list_milestones (Linear MCP).

TARGET: team "{{TEAM_NAME}}" (key {{TEAM_KEY}}), project "{{PROJECT_NAME}}". SCOPE: {{SCOPE: "project" | "milestone:<slug>" | "release:v<version>"}} (milestone scope filters to that native project milestone; release scope does NOT query the tracker, see step 1). PERIOD: last {{PERIOD_DAYS}} days.

1. QUERY (paginate list_issues over the project; respect SCOPE): totals per label value for each dimension — type:*, area:*, origin:*, size:*; per native milestone the open vs done split for `milestones` (slugified milestone name as key); sev1..sev4 split into open (state not in Done/Canceled) and closed; defects per area (issues labeled type:bug, counted per area:* label, open+closed); created and completed counts within PERIOD; oldest open issue labeled sev1-critical or sev2-high (identifier, or "none"). RELEASE SCOPE instead: read the `scope:` header of `{{DOCS_LOCATION}}/release-notes/v<version>.md` — that key set IS the scope, whether or not the workspace has native Releases — and fetch exactly those issues by identifier, computing the same dimensions over them.
2. WRITE the snapshot to `.marvin/reports/<YYYY-MM-DD>-stats[-<scope-slug>].json` (create `.marvin/reports/` if absent; overwrite same-day same-scope file — re-runs are idempotent) with EXACTLY these top-level keys: stats_schema (4), generated, scope, pm_tool ("linear"), project_key ({{TEAM_KEY}}), issues_scanned, by_type, by_area, by_origin, by_size, sev_open, sev_closed, defects_by_area, milestones, period ({created, closed, days}), oldest_open_sev1_or_sev2, tokens (per `.marvin/agents/token-economics.md`: `null` ONLY when the telemetry DB is absent, otherwise an object whose `state` is `ok`/`scope-unresolved`/`no-rows`). Dimension objects map label value → count; omit zero-count values.
3. TOKENS (optional): DB absent per `.marvin/agents/token-economics.md` → `tokens: null`, done. Present → resolve SCOPE to its issue-key set by that file's recipe (containers expanded to the items that carry work; a release's keys come from the `scope:` header of `{{DOCS_LOCATION}}/release-notes/v<version>.md`), run the scoped sums for SCOPE and PERIOD beside the project's control event count, and write `tokens` with `state` + `scope_issue_keys` + `control_events` always, and the figures (tiers: `by_tier` incl. `ladder.by_rung`; models, cache hit rate, est_cost_usd from the pricing table) ONLY when `state` is `ok`. Never emit zeroed figures for `scope-unresolved` or `no-rows`.
4. COMMIT the snapshot file (selective add; attribution per the project's settings).

FINAL MESSAGE (machine-consumed): `snapshot: <path>`, `issues-scanned: <n>`, then any failures. Nothing else.
