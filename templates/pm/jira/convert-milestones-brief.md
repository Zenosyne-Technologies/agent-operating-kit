---
doc: Convert virtual milestones and releases to Jira fixVersions
type: reference
status: active
summary: The dispatchable brief that turns every milestone slug label and every release version label into a Jira fixVersion once the connector supports creating them, retiring both virtual workarounds.
updated: {{INSTALL_DATE}}
---

# Agent brief: convert virtual milestones and releases to Jira fixVersions

Dispatch ONLY when the Jira MCP connector supports creating releases (v2). Fill the placeholders, then hand this brief verbatim to an agent (small-worker tier).

---

Convert {{PROJECT_NAME}}'s virtual milestones AND virtual releases to native fixVersions in Jira. Both axes ride the one fixVersion field — an issue may hold several, which is what lets them coexist. Work synchronously, no sub-agents.

TOOLS: one tool-search call for: searchJiraIssuesUsingJql, editJiraIssue, getVisibleJiraProjects, plus the v2 release-creation tool (name it from the tool search).

TARGET: Jira site {{JIRA_SITE_URL}}, project key {{PROJECT_KEY}}.

1. ENUMERATE: JQL `project = {{PROJECT_KEY}} AND labels is not EMPTY`, reading EVERY page — the `labels` field supports only `=`, `!=`, `in`, `not in`, `is`, `is not`, never a `~` prefix match, so filter by prefix HERE, not in JQL: from the returned labels collect the distinct `milestone:<slug>` labels and the issues carrying each, and the distinct `release:v<version>` labels and their issues.
2. For each label, idempotently: create the fixVersion if absent, named with the label's value VERBATIM — the `<slug>` from `milestone:<slug>`, the `v1.2.0` from `release:v1.2.0` (never re-prefix a value that already carries its `v`); mark a release fixVersion released, with the tag's date, where the tool exposes it; set it on every issue carrying that label (KEEP existing fixVersions — an issue in both a milestone and a release must end with both); then remove that label from those issues.
3. Do NOT edit the in-tracker "Issue Intake & Triage Guide": it is a mirror the next intake run overwrites from the installed `.marvin/agents/` files, so the orchestrator updates the source (below).

FINAL MESSAGE (machine-consumed): `milestones: <created N>/<existing M>`, `releases: <created N>/<existing M>`, `issues: <converted K>`, `labels-removed: <label list>`, then any failures. Nothing else.

---

After it completes, the ORCHESTRATOR applies these agent-config edits itself (a sub-agent never writes an agent-config path — `guardrails.md` `agent-config-edit`): `.marvin/agents/tracker-config.md` (levels 4 of 4, virtual-milestone section removed, release mapping now native — cite `.marvin/agents/git-strategy.md`, restate nothing) and `.marvin/PROJECT-INFO.md` frontmatter (`hierarchy_levels: 4/4`); then it re-dispatches the intake brief so the mirror is rewritten from the updated files. The tag stays canonical whichever way the labels went.
