---
doc: Stats collection brief — GitHub Issues
type: reference
status: active
summary: The dispatchable brief that snapshots label-dimension statistics from GitHub Issues into a report file.
updated: {{INSTALL_DATE}}
---

# Agent brief: collect tracker statistics (GitHub Issues)

Fill the placeholders, then hand this brief verbatim to an agent (works at the small-worker tier; micro-model if your `gh` CLI setup is reliable).

---

Collect issue statistics for {{PROJECT_NAME}} from GitHub Issues. Work synchronously, no sub-agents.

TOOLS: `gh` CLI via Bash — `gh issue list --json`, `gh api` (+ `jq`).

TARGET: repository {{GITHUB_REPO}}. SCOPE: {{SCOPE: "project" | "milestone:<slug>" | "release:v<version>"}} (milestone scope filters by the NATIVE milestone, not a label — `gh issue list --milestone <slug>`; release scope does NOT query the tracker, see step 1). PERIOD: last {{PERIOD_DAYS}} days.

1. QUERY (`gh issue list --label ... --json ...` / `gh api search/issues`, respect SCOPE): totals per label value for each dimension — type:*, area:*, origin:*, size:*; per native milestone the open vs closed split for `milestones`; sev1..sev4 split into open and closed (by issue state); defects per area (issues labeled type:bug, counted per area:* label, open+closed); `createdAt` and `closedAt` counts within PERIOD; oldest open issue labeled sev1-critical or sev2-high (number, or "none"). RELEASE SCOPE instead: read the `scope:` header of `{{DOCS_LOCATION}}/release-notes/v<version>.md` — that key set IS the scope, and it is the only place GitHub records it, since issues carry no version marker. Fetch each key with `gh issue view <n> --json labels,state,createdAt,closedAt` and compute the same dimensions over exactly those issues; a key the header names but the tracker cannot return is a failure to report, never a silent drop.
2. WRITE the snapshot to `.marvin/reports/<YYYY-MM-DD>-stats[-<scope-slug>].json` (create `.marvin/reports/` if absent; overwrite same-day same-scope file — re-runs are idempotent) with EXACTLY these top-level keys: stats_schema (4), generated, scope, pm_tool ("github"), project_key ({{GITHUB_REPO}}), issues_scanned, by_type, by_area, by_origin, by_size, sev_open, sev_closed, defects_by_area, milestones, period ({created, closed, days}), oldest_open_sev1_or_sev2, tokens (per `.marvin/agents/token-economics.md`: `null` ONLY when the telemetry DB is absent, otherwise an object whose `state` is `ok`/`scope-unresolved`/`no-rows`). Dimension objects map label value → count; omit zero-count values.
3. TOKENS (optional): DB absent per `.marvin/agents/token-economics.md` → `tokens: null`, done. Present → resolve SCOPE to its issue-key set by that file's recipe (containers expanded to the items that carry work; a release's keys come from the `scope:` header of `{{DOCS_LOCATION}}/release-notes/v<version>.md`), run the scoped sums for SCOPE and PERIOD beside the project's control event count, and write `tokens` with `state` + `scope_issue_keys` + `control_events` always, and the figures (tiers: `by_tier` incl. `ladder.by_rung`; models, cache hit rate, est_cost_usd from the pricing table) ONLY when `state` is `ok`. Never emit zeroed figures for `scope-unresolved` or `no-rows`.
4. COMMIT the snapshot file (selective add; attribution per the project's settings).

FINAL MESSAGE (machine-consumed): `snapshot: <path>`, `issues-scanned: <n>`, then any failures. Nothing else.
