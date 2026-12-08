---
doc: Plain language
type: reference
status: active
summary: How Marvin writes — short plain sentences in the reader's own language (after ASD-STE100), what never changes, which language each text uses, and what the drift measure counts.
updated: {{INSTALL_DATE}}
---

# Plain language — how Marvin writes

This guide owns the writing rules for chat replies and for the long texts Marvin writes. Other files cite it and never restate it. The style follows ASD-STE100, Simplified Technical English (STE). The kit uses its own words. It quotes nothing from the standard and copies no dictionary.

## Every language

- Write a sentence in at most 25 words. Write a step or an instruction in at most 20 words.
- Give each sentence one idea. Give each paragraph one topic and at most 5 sentences.
- Use the active voice. Say who does what.
- Write steps as a numbered list. Give each step one action, as a command.
- Use the same term for the same thing. Do not swap in synonyms for variety.
- Do not use idioms, metaphors or humour.
- Define an abbreviation once, or do not use it.
- Keep a noun cluster to three words or fewer.

## English only

These rules apply only to text that is already English.

- Use common words. Give each word one meaning.
- Prefer one verb to a phrasal verb: "remove", not "get rid of".
- Use a plain verb where an "-ing" form is not needed.
- Use the simple tenses.

## Never changed

Plain language never edits code, code blocks, inline code, commands, paths, URLs, identifiers, quoted text, ticket keys or proper names. It never edits the emoji legend or the format labels in `.marvin/agents/user-updates.md`.

## Language

Never translate. Plain language works in the language the text already has.

- Chat follows the language the user writes in. Keep the format structure and translate only its labels.
- A written artifact keeps its own language, never the chatting user's:
  - a handbook page keeps its language, and a new page takes the language of the pages in its folder;
  - a new handbook set takes the language of the project README, or English when there is none;
  - a ticket follows the existing tickets of the tracker project;
  - a report follows the language of the request it answers.
- To change the documentation language, the user says so. Record it as a project rule in their `CLAUDE.md`.
- Never translate existing text to satisfy a rule.

## Measure

A hook measures drift. It only advises: it never blocks work and never fails a check.

- Update gate check U5 counts sentences over 25 words in a chat reply. It trips on three or more of them, or on any paragraph over 5 sentences.
- The prose lint counts the same in the text of one write to a page under `{{DOCS_LOCATION}}/handbooks/`. It names the file and line, never the sentence.
- Both skip code fences, inline code, table rows, URLs, headings and a leading header block. Both also skip a long sentence in a script without spaces, such as Chinese, because they cannot count it.
- The 20-word step limit is a rule only. No hook measures it.
- Fix what the lint flags in the pages you wrote. List the rest as `note` lines (`documentation-agent.md`).
- `plain_language: off` in `.marvin/PROJECT-INFO.md` turns off U5, its drift trigger and the prose lint. The rules stay. An absent or unknown value means `ste`.
