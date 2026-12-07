---
doc: Stats collection brief — Local
type: reference
status: active
summary: The dispatchable brief that snapshots label-dimension statistics from the file-based tracker into a report file.
updated: {{INSTALL_DATE}}
---

# Agent brief: collect tracker statistics (Local, file-based)

Fill the placeholders, then hand this brief verbatim to an agent (works at the micro tier — reads files, no external tracker).

---

Collect issue statistics for {{PROJECT_NAME}} from the local file tracker. Work synchronously, no sub-agents.

TOOLS: Bash (`grep`, `awk`, `sed`, or `python3` one-liners) over `{{DOCS_LOCATION}}/project-management/issues/*.md` and `{{DOCS_LOCATION}}/project-management/milestones/*.md` — parse the YAML frontmatter of each item file.

TARGET: `{{DOCS_LOCATION}}/project-management/`, project key {{PROJECT_KEY}}. SCOPE: {{SCOPE: "project" | "milestone:<slug>" | "release:v<version>"}} (milestone scope filters by the item's `milestone:` frontmatter field, NOT a label — the field holds the milestone key; release scope reads the note, see step 1). PERIOD: last {{PERIOD_DAYS}} days.

1. QUERY (parse every file's frontmatter once; respect SCOPE): totals per label value for each dimension — type:*, area:*, origin:*, size:* (from the `labels:` list); per milestone file the open (`status: todo|in-progress`) vs closed (`status: done`) split for `milestones`; sev1..sev4 split into open and closed (by `status:`); defects per area (items labeled type:bug, counted per area:* label, open+closed); `created:` and `updated:`-with-`status: done` counts within PERIOD; oldest open item labeled sev1-critical or sev2-high (key, or "none"). RELEASE SCOPE instead: read the `scope:` header of `{{DOCS_LOCATION}}/release-notes/v<version>.md` and restrict to those keys. The issues' own `release:` fields should agree with it; where they do not, the header wins and the disagreement is reported.
2. WRITE the snapshot to `.marvin/reports/<YYYY-MM-DD>-stats[-<scope-slug>].json` (create `.marvin/reports/` if absent; overwrite same-day same-scope file — re-runs are idempotent) with EXACTLY these top-level keys: stats_schema (4), generated, scope, pm_tool ("local"), project_key ({{PROJECT_KEY}}), issues_scanned, by_type, by_area, by_origin, by_size, sev_open, sev_closed, defects_by_area, milestones, period ({created, closed, days}), oldest_open_sev1_or_sev2, tokens (per `.marvin/agents/token-economics.md`: `null` ONLY when the telemetry DB is absent, otherwise an object whose `state` is `ok`/`scope-unresolved`/`no-rows`). Dimension objects map label value → count; omit zero-count values.
3. TOKENS (optional): DB absent per `.marvin/agents/token-economics.md` → `tokens: null`, done. Present → resolve SCOPE to its issue-key set by that file's recipe (containers expanded to the items that carry work; a release's keys come from the `scope:` header of `{{DOCS_LOCATION}}/release-notes/v<version>.md`), run the scoped sums for SCOPE and PERIOD beside the project's control event count, and write `tokens` with `state` + `scope_issue_keys` + `control_events` always, and the figures (tiers: `by_tier` incl. `ladder.by_rung`; models, cache hit rate, est_cost_usd from the pricing table) ONLY when `state` is `ok`. Never emit zeroed figures for `scope-unresolved` or `no-rows`.
4. COMMIT the snapshot file (selective add; attribution per the project's settings).

FINAL MESSAGE (machine-consumed): `snapshot: <path>`, `issues-scanned: <n>`, then any failures. Nothing else.
