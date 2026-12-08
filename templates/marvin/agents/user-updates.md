---
doc: User updates
type: reference
status: active
summary: The concrete formats the orchestrator uses when talking to the user — a fixed emoji legend, the shipped table, the issue callout with its five ordered points, the Next / Open questions tail, and when a plain line beats a table.
updated: {{INSTALL_DATE}}
---

# User updates — formats

The binding rule is `.marvin/CLAUDE.marvin.md`'s *Talking to the user* rule: say only what changed, say it once, say it plain, and leave detail in tickets and files. This file owns the formats. They are plain Markdown and render in any Markdown chat surface; no tool-specific visuals are needed.

**Legend** (fixed; use no other status emoji): ✅ done / passed · ❌ failed · ⚠️ needs attention · ⏳ in progress · ⏭️ skipped / deferred

**Table or line?** One event gets one plain line with its emoji (`✅ AOS-12 merged to develop.`). Use a table when there are two or more items in the same message, and a callout for every issue or blocker, however small.

## Shipped / done: a table, one row per item

Columns are `item | result | where`. `where` names the ticket, commit, file or report that holds the detail; the table never copies that detail. A sub-agent's summary is never pasted into chat, not even folded (a `<details>` fold does not render collapsed in every chat surface): link its run report instead.

| item | result | where |
|---|---|---|
| AOS-12 cache keys | ✅ documented | AOS-12 comment |
| AOS-13 export CSV | ❌ validator failed | AOS-13 comment |
| AOS-14 docs | ⏭️ deferred | `{{DOCS_LOCATION}}/future/export.md` |

## Issue / blocker: a callout with five points

This is a blockquote with a bold ⚠️ (needs attention) or ❌ (failed) lead. The points always appear in this order, one line each. Write `unknown` for a Cause that is not yet known. **Needs you?** names the decision required, or says `no`.

> **❌ AOS-13 blocked: completion validator failed**
> - **What**: the CSV export drops rows with unicode names.
> - **Impact**: AOS-13 cannot close; the release waits on it.
> - **Cause**: the encoder defaults to latin-1.
> - **Fix**: rebuild with UTF-8 (round 2, converging — same tier).
> - **Needs you?**: no.

A two-column table (`point | detail`) with the same five rows is an equal alternative when blockquotes render poorly.

**Language.** Reply in the language the user writes in, with the labels and headings translated (e.g. five bold points, a bold or `#` heading for the tail); the gate checks the shape, not the words. Plain-language rules: `.marvin/agents/plain-language.md`.

## Enforcement

Where the marvin plugin is enabled, five of these rules are checked on every message to the user — U1 no `<details>` fold, U2 no pictographic emoji outside the legend, U3 every issue callout carries five bold points (the English five, in order, when they are used), U4 a status update ends with a bold-only or `#` tail heading, U5 no long prose (three or more sentences over 25 words, or a paragraph over 5 sentences — `.marvin/agents/plain-language.md`). `update_gate` in `.marvin/PROJECT-INFO.md` sets the force: `advise` (default — the next prompt carries a note naming what failed; apply it from that reply on, without re-sending or apologising), `block` (U1–U3 send the message back once to be rewritten; failures are also noted on the next prompt, as in advise), `off`. U4 and U5 only ever advise: an empty tail is legal, and a long sentence is a style call; `plain_language: off` turns U5 off. The rules themselves stay here; the checks only catch drift. When U1–U3 or U5 failed and `update_gate` is not `off`, the next prompt also carries the harness digest (`harness_reminder`, `.marvin/PROJECT-INFO.md`), so these rules are re-read at the point of drift.

## Next / Open questions: the tail of every message

This is a short list at the end of the message. It is the ONLY part that repeats across messages. Everything above it is said once.

**Next**

- merge AOS-12

Where the `mcp__marvin__questions_*` tools exist (`questions.md`), the *Open questions* list becomes this one line, omitted when N = 0:

❓ 2 open questions — see the Questions sidebar

Without those tools the **Open questions** heading keeps its list, ending `(questions sidebar unavailable)`. Leave a heading out when empty. A message that changes nothing the user cares about is not sent. U2 exempts only that line's leading ❓ (any other emoji still fails), and U4 counts the line as the tail.
