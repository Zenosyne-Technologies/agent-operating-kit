# Shoot script: questions sidebar (v0.45.0, repo rule 11)

The screenshots for `docs/images/questions-sidebar/` must come from a real session on the release build. Taking them needs the architect, because a new demo folder raises Claude Code's workspace-trust prompt, and no agent answers that prompt. This file is the whole job, about two minutes. It stays in this folder as the repeatable recipe: the docs build allows PNGs, `captions.md` and a README here.

## What is ready

- `<demo>`: a scratch git repo with the questions guide imported from its `CLAUDE.md`, and a fleet marker saying it is a fleet **master**. It holds three questions the mod wrote and fingerprinted:
  - Q1, open: docs this release or next;
  - Q2, open: CSV export;
  - Q3, a mirrored consent gate: re-run at max effort.
- `<demo>-child`: a worktree of the demo marked as fleet **child** of epic `DEMO-7`. It holds Q5 (open: pagination). Q4 was opened and resolved during the live check, and its number is never reused.
- `<build>`: this branch's checkout, loaded with `--plugin-dir`. The demo's `.claude/settings.json` turns the installed `marvin@emprove` off for that folder only, so the two copies don't collide.

The session that orchestrated the build sends the two real paths with this file.

## Launch

```bash
cd <demo> && claude --plugin-dir <build> --model haiku
```

Answer the trust prompt once ("Yes, I trust this folder"). Widen the terminal to about 140 columns. Crop each shot to the pane and the prompt area, so no home-directory path is in the PNG.

## Shots, in order

1. Type `/marvin-questions`. The pane opens with group `DEMO-7` (Q5) and group `other`, the master's own questions (Q1 and Q2 as "waiting on you" cards, and Q3 as a gate card marked "gate — answer in the prompt"). Save it as **`pane-list.png`**.
2. Click **Q1**. The context, two options with *(Recommended)* on the first, and a text box are shown. Save it as **`question-expanded.png`**.
3. Close the pane, or look below it. The band above the prompt reads `❓ 3 waiting · oldest <age>` (Q1, Q2 and Q5 wait; the gate Q3 is not counted). Save it as **`prompt-band.png`**.
4. Reopen the pane and click **Q3**. It shows the context with no options and no text box. Save it as **`gate-read-only.png`**.
5. Click **Q2**, then press **Keep both (Recommended)**. The card turns to "answered — Marvin acting", and the session receives `ORPHAN Q2 answer: Keep both (Recommended)`. The asking session was a headless one that has ended, so this is the orphan path. Save the pane as **`answered.png`**.

## Caption lines (paste into this folder's `captions.md`, one per PNG you add)

```
- pane-list.png: Every open question in one place: the fleet master sees each child's questions under its epic.
- question-expanded.png: A question expands to its context and options; the suggested one is marked.
- prompt-band.png: A thin band above the prompt counts what is waiting on you and how long the oldest has waited.
- gate-read-only.png: A consent gate is mirrored read-only; it is answered only in the question prompt.
- answered.png: An answer is sent to the session as your words and waits there until Marvin resolves it.
```

## Interactive acceptance (the acceptance walk-through; note the result of each)

- After shot 5, Marvin applies the caution rule: it re-reads Q2 with `questions_get`, says what it verified, and acts or re-asks. Then it calls `questions_resolve`, and Q2 leaves the pane.
- Type an answer to Q1 in its text box. `ORPHAN Q1 answer: <your text>` arrives. Run `/compact`, then ask Marvin to act on Q1. It must read Q1 with `questions_get` before acting.
- Ask Marvin to commit. The deleted `Q1.md` and `Q2.md` ride that commit.
- Session naming needs a real two-child fleet on the desktop app, which is its own walk-through. If you run one, add **`fleet-group.png`** (the `Fleet · <milestone>` sidebar group) with a caption line.

## Then

Paste the caption lines into `docs/images/questions-sidebar/captions.md`, add the PNGs beside it, run `bash scripts/build-docs.sh` and commit `docs/`. The page `site/mods/questions-sidebar.html` already exists, registered with `feature = "questions-sidebar"`; the build adds its "See it in Claude Code" gallery. Tell the building session when done.
