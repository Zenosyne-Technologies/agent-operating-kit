---
doc: Tracker configuration — GitHub Issues
type: reference
status: active
summary: GitHub Issues' hierarchy against the kit's four levels, and why severity and size labels stand alone with no native field to mirror.
updated: {{INSTALL_DATE}}
---

# Tracker configuration — GitHub Issues

## Levels: 4 of 4 (kit target met natively)

Kit target hierarchy: milestone container → feature grouping → work item → sub-item.

**Milestone** (native, created via `gh api repos/{{GITHUB_REPO}}/milestones`) → **Epic** = a parent issue with sub-issues (`gh api` sub-issue endpoints where available; task-list fallback where the plan doesn't have sub-issues) → **Issue** → task-list items. No virtual constructs needed.

## Issue key

The kit's `<KEY>` for a GitHub issue is its bare number — `42`, never `#42` or `owner/repo#42`: the run folder `.marvin/runs/<session>/42/`, its ledger, and every commit prefix (`42: …`) use it, matching `briefing.md` item 11's key rule.

## Native field usage

- Sev labels are canonical, with NO native mirror — GitHub has no priority field; do not invent one.
- Size labels are canonical, with NO native estimate field to mirror.
- Native issue TYPE doesn't exist either — the `type:*` label is the only type dimension.
- `milestone:<slug>` labels are UNNECESSARY here (native milestones exist) — do not create them.

## Status and search

- Issues are open/closed only. **Backlog** = an open issue with no milestone assigned — derived from the issue itself, nothing recorded.
- **Duplicate search** (before every filing): `gh issue list --repo {{GITHUB_REPO}} --search "<terms>" --state all`.

## Release mapping: native, and the reference case for the other trackers

A GitHub Release ATTACHES to a git tag, so a version needs no simulation and no mirror here — but the two are created in that order, never in one step. The branch model, who may tag and how the version is classified are `.marvin/agents/git-strategy.md`'s; only the mapping is decided here.

- Tag FIRST, publish second — `gh release create` against a tag that does not yet exist invents a LIGHTWEIGHT one, which the tag rule forbids: `git tag -a v<version> -m …` on the release branch's merge commit, `git push origin v<version>`, then `gh release create v<version> --verify-tag --notes-file <body>` (a GitHub Release is publishing — authority per `git-strategy.md`; `--verify-tag` refusing to invent anything).
- `<body>` is the release note's BODY, extracted per `.marvin/agents/git-strategy.md` (which owns the rule that the header is never published): `awk 'NR==1 && /^---$/{h=1;next} h && /^---$/{h=0;next} !h' {{DOCS_LOCATION}}/release-notes/v<version>.md > <body>`. Closing the header block on its second `---` is the whole point — a form that keeps consuming `^---$` also eats the body's horizontal rules, and the Release then silently differs from the tag message and the document.
- Issues carry NO version marker. Native milestones are already the kit's milestone axis, and milestone and version are independent axes — spending the milestone field on a version would collapse two things that are not one. So the two scopes resolve from different places: MILESTONE scope from the native milestone (`gh issue list --milestone <slug>`), RELEASE scope from the note's `scope:` header field.
- `release:*` labels are UNNECESSARY here for the same reason `milestone:<slug>` labels are — a hand-synced label would be a second source of truth for what the Release object already holds.
