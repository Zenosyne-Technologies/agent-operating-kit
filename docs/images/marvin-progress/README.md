# Shoot script: progress panel (repo rule 11)

The screenshots for `docs/images/marvin-progress/` must come from a real session on the release build. A new demo folder raises Claude Code's workspace-trust prompt: approve the folder-trust prompt yourself when it appears. This file is the whole job. It stays here as the repeatable recipe: the docs build allows PNGs, `captions.md` and a README in this folder.

## Launch

```
# A workspace-trust prompt appears once per folder: approve it yourself in each terminal.
# Terminal 1, the child with an open question (the master shows it as ❓1):
cd <demo-child> && claude --plugin-dir <marvin build> --plugin-dir <marvin-progress build> --model haiku
# Terminal 2, the second child (ask it a question with AskUserQuestion for the ⚑ row):
cd <demo-child2> && claude --plugin-dir <marvin build> --plugin-dir <marvin-progress build> --model haiku
# Terminal 3, the fleet master, started last:
cd <demo-master> && claude --plugin-dir <marvin build> --plugin-dir <marvin-progress build> --model haiku
```

The build session's hand-over note gives the exact folders.

The session needs a scratch Marvin project (a fleet master with at least two children for the last shot), the marvin plugin's build and the `marvin-progress` plugin loaded. The `captions.md` here stays empty until the PNGs exist.

## Privacy (rule 11)

Show no secrets, tokens or private project content: scratch project, scratch keys, no home-directory path in the frame. Widen the terminal to about 140 columns and crop each shot to the part it shows.

## Shots, in order

1. **`band.png`**: the band above the prompt with a milestone, epic, the bar, the active task's key and gate, the crew count, and the `❓ N` segment last, all on one line.
2. **`agents.png`**: `/marvin-agents` open with a Running section (several personas, each its own crab, with model, gate strip, step bar, context, cost and time), a Planned section and a collapsed Done section.
3. **`avatar-declaration.png`**: a persona's definition file with its `avatar`, `avatar_color` and `avatar_motion` frontmatter lines next to that persona's crab in the pane.
4. **`fleet.png`**: a fleet master with `/marvin-fleet` open: a child showing `⚑ waiting for you` with its question line first, another child with `❓n`, and the band's fleet segment.
5. **`agent-hover.png`** (desktop app, marvin-progress 0.2.0 or later): `/marvin-agents` with the pointer resting on a running validator's card. Its tier-coloured chip reads `marvin:validator-… · <tier>`, and `▸ Details` shows at the card's right edge.
6. **`agent-card.png`**: the same card after pressing `▸ Details`, open with Task, Dispatch, Gate, Persona, Model, Steps (with its bar), Time, Spend, Report and `▾ Hide`.
7. **`crab-hover.png`** (optional): the collapsed strip with the pointer on one crab, showing that crab's chip.

## Caption lines (paste into this folder's `captions.md`, one per PNG you add)

```
- band.png: The shared band — progress first, open questions last.
- agents.png: The agents panel — each persona as its own crab, with model, gate, steps, context, cost and time.
- avatar-declaration.png: A persona declares its avatar in its own frontmatter.
- fleet.png: A fleet master's view of its children, with a blocked child first.
- agent-hover.png: Hover an agent's card to see its persona and tier.
- agent-card.png: Press Details for what the agent is working on: task, gate, steps, time, spend and its run report.
- crab-hover.png: In the collapsed strip, each crab names itself.
```

## Interactive checks while you are there (note the result of each)

- Narrow the window: the band stays on one line, with both the progress and the `❓` segments, and the questions segment is never cut.
- In the master, a blocked child shows `⚑` and sorts first, and a child with open questions shows `❓n`, which opens the questions pane.
- Disable or uninstall `marvin-progress` and restart: the kit behaves as before, with only the questions band.

## Then

Drop the PNGs into this folder, paste the caption lines into `captions.md`, run `bash scripts/build-docs.sh` and commit `docs/`. The page `site/mods/marvin-progress.html` already exists, registered with `feature = "marvin-progress"`; the build renders the gallery from the captions. Tell the building session when done.
