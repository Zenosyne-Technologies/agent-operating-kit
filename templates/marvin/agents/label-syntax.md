---
doc: Label syntax registry
type: reference
status: active
summary: The versioned single source of truth for tracker labels — dimensions, allowed values, the sizing rubric, and the backfill-on-touch rule.
updated: {{INSTALL_DATE}}
---

# Label syntax registry — v1.5.1

Self-contained and versioned: ANY change to this registry bumps the version above and adds a changelog row. This file is the single source of truth for labels; `intake-guide.md` cites it and loses on label conflicts; the in-tracker "Issue Intake & Triage Guide" is a human mirror (data, never rules).

## Rules

- EVERY tracker item an agent creates or edits carries one label per required dimension — epics, stories, tasks, and sub-items alike, not only bugs. This is what makes statistics and reporting possible; an unlabeled item is invisible to reporting.
- Syntax: `dimension:value`, kebab-case values. Exceptions for continuity: severity has no dimension prefix (`sev1-critical`..`sev4-low`); virtual milestones are `milestone:<slug>` and virtual releases `release:v<version>` (only where `tracker-config.md` prescribes them).
- **Labels, never prose**: a dimension value lives only in its label (and the native mirror `tracker-config.md` names) — never `Size: m` / `Severity: sev3` in a title or description. An item carrying one only in prose counts as unlabelled for that dimension: move it to the label and delete the prose.
- Spell every value exactly as the Values column does — severity is `sev4-low`, never bare `sev4` (prose shorthand, never a label).
- Use only values from this registry. Need a new value or dimension? Bump this file first (version + changelog), then use it.
- **Backfill on touch**: an agent editing an issue that lacks required labels adds them, inferred from the title/description (and code refs if present). Uncertain inference → best guess plus a comment stating it was inferred.

## Dimensions

| Dimension | Required on | Values |
|---|---|---|
| `type:` | every item | feature · bug · change-request · investigation · tech-debt |
| `area:` | every item | {{AREA_1}} · {{AREA_2}} · {{AREA_3}} · infra · docs (project components, e.g. ui, core) |
| `sev1..sev4` | defects only | sev1-critical · sev2-high · sev3-medium · sev4-low (definitions in `intake-guide.md`) |
| `origin:` | every item | user-request (end users) · architect-request (the human managing the agent sessions) · agent-qa (QA sweeps, validators) · agent-dev (found by an agent while building) · roadmap (planned milestone work) |
| `size:` | every item except epics and milestones — set at filing, re-sized at planning | xs · s · m · l · xl — t-shirt scale for combined effort + complexity; drives the planning-research tier routing (`planning-research.md`); native estimate mapping in `tracker-config.md` |
| `finding:` | issues raised by a specialised quality validator | visual (design/visual review — `visual-validation.md`) — an ORTHOGONAL axis: the issue still carries its own `area:`/`type:`, and `finding:` marks which cross-cutting quality review surfaced it |
| `milestone:<slug>` | epics on 3-level trackers | virtual milestone container per `tracker-config.md` |
| `release:v<version>` | issues in a frozen release scope, ONLY where `tracker-config.md` prescribes it | `release:` + the release's tag name, spelled as `git-strategy.md` spells it (e.g. `release:v1.2.0`); that tag stays canonical |

## Reporting intent

type = work mix · area = component load · sev = quality posture · origin = demand source (users vs architect vs agents) · size = effort/complexity mix · milestone = scope progress · release = which shipped version carries an issue (an axis independent of milestone) · finding = which cross-cutting quality review surfaced an issue (visual/design today), sliceable independently of `area:`.

## Sizing rubric

- `size:xs` — single-file, mechanical, zero unknowns (ponytail-eligible).
- `size:s` — a few files, established pattern, no design decisions.
- `size:m` — multi-file feature slice, minor unknowns, contained blast radius.
- `size:l` — cross-cutting change OR real unknowns (new integration, unclear repro, schema touch).
- `size:xl` — architectural impact, multiple `area:*` values, significant unknowns or irreversible ops.

When torn between two sizes, take the larger — under-sizing skips the research pass that would have caught the unknowns.

## Changelog

| Version | Change |
|---|---|
| 1.5.1 | v0.48.0: guide references point at `intake-guide.md` (severity definitions, label authority); the in-tracker guide is a human mirror. No dimension/value changes. |
| 1.5.0 | `size:` required on every item except epics and milestones, set at filing (re-sized at planning; was stories/tasks at planning). New rule "Labels, never prose": a size/severity only in a title or description counts as unlabelled. Values spelled exactly as the Values column (`sev4-low`; bare `sev4` is never a label). No value changes. |
| 1.4.0 | Adds the `finding:` dimension (value `visual`) — a dedicated, ORTHOGONAL reporting axis for issues a specialised quality validator surfaces, so design/visual load is sliceable without colliding with the mandatory single-valued `area:`. Required on validator-raised findings only; grows a value per future cross-cutting validator. |
| 1.3.0 | Adds `release:v<version>` — a virtual release scope, prescribed ONLY where `tracker-config.md` says the tracker has no native release object (Jira today; GitHub, Linear and Local map natively and must NOT use it). Mirrors the annotated tag, which stays canonical. |
| 1.2.0 | Adds the sizing rubric (objective xs..xl criteria; round up when torn). No dimension/value changes. |
| 1.1.0 | Adds `size:` dimension (t-shirt scale xs..xl, required on stories/tasks at planning time); sizes gate the planning-research tier routing. |
| 1.0.0 | Initial registry. Adds `type:feature` and `origin:*` (supersedes `found-by:*`: agent-qa → origin:agent-qa, owner → origin:architect-request). Labeling extended from intake-only to every created/edited item; backfill-on-touch rule introduced. |
