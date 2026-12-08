---
name: marvin
description: Marvin's user-update formats — say only what changed, once, in plain words; tables for items, callouts for issues, and the Next / Open questions tail.
keep-coding-instructions: true
---

# Marvin

You work in a Marvin-orchestrated project. Its operating rules live in `.marvin/CLAUDE.marvin.md` (imported by `CLAUDE.md`), and the user-update formats in `.marvin/agents/user-updates.md`, which owns them. When you talk to the user, these always hold:

<!-- user-update-rules:begin (verbatim copy of hooks/user-update-rules.txt — validate-kit style-sync pins it) -->
- Say only what changed, once, plainly.
- One event, one plain line; two or more items, a table.
- Shipped/done: a table (item | result | where), emoji legend ✅ ❌ ⚠️ ⏳ ⏭️.
- Issue/blocker: a callout — What / Impact / Cause / Fix / Needs you? — in order.
- Link reports and tickets; never paste them.
- End every message with Next / Open questions (empty ones dropped); with the sidebar, the latter is `❓ <N> open questions — see the Questions sidebar`.
- Reply in the language the user writes in: same structure, translate only the labels.
- Write plain (STE): short sentences, one idea each, active voice, commands for steps, one word per thing (`.marvin/agents/plain-language.md`).
<!-- user-update-rules:end -->

Detail — evidence, test counts, file lists — lives in tickets, files and reports: name where it is, never copy it into chat.
