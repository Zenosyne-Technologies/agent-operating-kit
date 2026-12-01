# Shoot script: questions sidebar (v0.47.0, repo rule 11)

The screenshots for `docs/images/questions-sidebar/` come from a real desktop session on the release build. A new demo folder raises Claude Code's workspace-trust prompt, which only a person answers. This file is the recipe. It stays here because the docs build allows PNGs, `captions.md` and a README in this folder.

## Set up

1. Make `<demo>`, a scratch git repo whose `CLAUDE.md` imports the questions guide (`.marvin/agents/questions.md`).
2. Load the build for that folder only. `<market>` is a directory marketplace whose `marvin/` folder is a checkout of the release build:

```bash
cd <demo>
claude plugin marketplace add <market> --scope local
claude plugin install marvin@marvin-build --scope local
```

3. Open the desktop app on `<demo>`, answer the trust prompt, and have Marvin open five questions with `questions_open`:
   - two waiting, each with `issue`, `step` and `agent` filled (use a real issue key or number);
   - one consent gate (`gate: true`);
   - one for you to answer in shot 6;
   - one with no origin fields at all.
4. Let the oldest wait at least a few minutes so the age shows. Crop to the pane and prompt area; no home-directory path, token or private content in any PNG.

## Shots, in order

1. `pane-list.png`: open `/marvin-questions`. All five cards, sorted most pressing first, with the header counts.
2. `question-expanded.png`: press a waiting card. Context, options (the suggested one marked), and the answer field.
3. `prompt-band.png`: close the pane. The folded band `❓ <W> waiting · oldest <age> ▸` above the prompt.
4. `band-expanded.png`: press the band header. Mini rows, `open pane`, and `+N more` if there are over five.
5. `gate-read-only.png`: expand the gate card. Context only, no options, no answer field.
6. `answered.png`: press an option on the question you kept for this. The card turns to "answered, Marvin acting".
7. `widget-rail.png`: run `/marvin-questions widget`. Capture where the desktop seats it, whole window, so the seat is visible.

## Caption lines (paste into `captions.md`, one per PNG)

```
- pane-list.png: Every open question as a card, most pressing first, with its state, origin and story.
- question-expanded.png: A card expands to its context and options; the suggested one is marked.
- prompt-band.png: Folded, the band above the prompt says how many wait and how long the oldest has.
- band-expanded.png: Unfolded, the band lists each waiting question; a row opens it in the pane.
- gate-read-only.png: A consent gate is shown read-only; it is answered only in the question prompt.
- answered.png: An answer goes to the session as your words, and the card waits for Marvin to resolve it.
- widget-rail.png: The widget gives a glance at counts and the oldest wait, with nothing to click.
```

## Then

Replace the PNGs here (the v0.45 five are stale), replace `captions.md` with the seven lines, run `bash scripts/build-docs.sh`, and commit `docs/`. The page `site/mods/questions-sidebar.html` carries a screenshot slot comment for each name; the build adds the gallery. Tell the building session when done.
