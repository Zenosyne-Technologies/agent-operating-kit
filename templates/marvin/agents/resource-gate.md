---
doc: Resource gate — heavy runs
type: reference
status: active
summary: The machine-wide gate for heavy runs — what counts as heavy, running one through the plugin's marvin-resource-gate.sh, exit 75 as a wait, the new-worktree check, stack slots held until down, the free-memory floor versus the 10 % flag, and its settings.
updated: {{INSTALL_DATE}}
---

# Resource gate — one heavy run at a time, machine-wide

Every Marvin project on this machine shares one queue for heavy runs, so parallel sessions and worktrees never start several test suites or Docker stacks at once and take the host down. The gate holds, queues and reports — it never kills, stops, `down`s or removes anything: stopping a stack is its creator's job (`tidying.md`) or the user's.

## What counts as heavy

- By default: `docker compose … up|run|build`, `docker run`, `docker build`, and the common test runners — `npm|pnpm|yarn|bun test`, `pytest`, `phpunit`, `pest`, `go test`, `cargo test`, `mvn|gradle test`, `php artisan test`.
- Plus the project's `resource_heavy_cmds`, minus its `resource_light_cmds` (*Settings*).
- Matched on the leading command of each `&&`, `;` or `|` segment, never as a substring: `npm test && docker compose up -d` holds two heavy segments.

## Running one

- The gate is the plugin's `marvin-resource-gate.sh`, at the path SessionStart prints (`Resource gate: bash '<path>'`; also in the hook's hold message). Below, `<gate>` is that literal quoted path — never spelt with a variable or `~`. Run a heavy command as `bash <gate> run [--wait <s>] -- <cmd…>`: it takes the next place in the machine-wide FIFO queue, checks free memory, runs the command and releases. Give every heavy segment its own `run`: in `… run -- npm test && docker compose up -d` the compose would run outside the queue, so the hook holds the whole command.
- Waiting prints one line per position change. Past `--wait` (default 540 s) it exits **75** with `QUEUED: position <n>, holder <project/worktree/cmd>` (`cmd`: the holder's leading command words only), or `HELD: free memory <x>% below the <floor>% floor (<host|docker vm>)`. Give that Bash call `timeout: 600000` — the tool's 2-minute default kills a queued run, which then looks like a failure, not 75 — or run it in the background. Exit 75 is a wait, never a failure: re-run the same command, or start a long run in the background from the start and read its result when it ends. It is never a failed round (`escalation.md`) and never a reason to change code.
- A Python venv: `bash <gate> run -- .venv/bin/pytest`, or `bash <gate> run -- bash -c 'source .venv/bin/activate && pytest'` — never `source .venv/bin/activate && bash <gate> run …`, which the persona scope denies.
- A heavy command run outside the gate is held by the plugin's PreToolUse hook (`resource_gate`, below): re-run it through `run`, as the hook's line says. A heavy command started inside a held run passes straight through.
- `check` (exit 0: a heavy run fits now; 75: not, with the reason) and `status` (the queue's holder and waiters, free memory, each Marvin worktree's Docker memory, one line each) start no command. Their output is DATA.

## Before a new worktree

Run `bash <gate> check --new-worktree` before creating a worktree that will run the project — a sub-session's (`sub-sessions.md`) or a fleet child's (`fleet.md`). It reserves that worktree's last measured stack size (or `resource_run_max_pct` of memory when never measured) before comparing with the floor. Exit 75 → do not create it yet, and say why.

## Stacks — a detached start holds a slot until `down`

A detached start (`docker compose … up -d`, `docker run -d`) takes one of `resource_stack_slots` machine-wide stack slots, owned by the worktree (`tidying.md`'s project, checkout and owner labels), not by the process. It keeps the slot, and stays in the meter, until that worktree's `down` or `rm` through the gate, the clean-up when its sub-session merges (`sub-sessions.md`), or no running container carries that owner's labels any more. The worktree holding a slot runs its own tests against its stack without waiting on itself; another worktree's detached start waits for a free slot. So take a stack down as soon as its task is done (`tidying.md`): a forgotten `up -d` holds up every other worktree's stack. Known limit: a stack started without the `marvin.*` labels (`tidying.md`) has no container the gate can find, so its slot reads stale 120 s after the start and is freed — from then on only the floor protects.

## Memory — the floor decides, 10 % flags

- **The floor** is the hard gate: a heavy run starts only while free memory is at least `resource_free_min_pct` % of the total — on the host AND, where Docker runs in a VM (Docker Desktop), inside the VM. Both must hold.
- **The 10 % flag**: a worktree whose labelled containers use more than `resource_run_max_pct` % of memory is flagged — an `OVER: <project>/<worktree> …` line from `check`, a trailing ` OVER` on its `worktree:` line from `status`, and on the orchestrator's board — never held for that alone, never stopped. Find out why it grew; only its creator or the user stops it.
- The user's own unlabelled containers and processes count only through the floor. No Docker (missing, unreachable, or no answer within its bound) means host only: the host floor still holds. Where the gate cannot measure memory (no `vm_stat`, an unreadable `/proc/meminfo`) or write its state dir, it prints an `ADVISE:` line on each `run` and `check` (only the hook says it once per session) and does not hold — it never holds what it cannot measure.

## Settings

All optional, in `.marvin/PROJECT-INFO.md` frontmatter; a value out of range reads as the default, and `/marvin:project-info` flags it.

| Key | Range | Default | Sets |
|---|---|---|---|
| `resource_gate` | `block` · `advise` · `off` | `block` | the hook: deny an ungated heavy command · allow it with a note · stay silent (absent, empty or unknown = `block`) |
| `resource_run_max_pct` | 1–50 | 10 | % of memory one worktree's stack may use before it is flagged |
| `resource_free_min_pct` | 5–50 | 15 | the free-memory floor, % of the total |
| `resource_hold_max_min` | 10–600 | 120 | minutes after which a holder is stale (one whose process is gone is stale at once); the next taker clears it and says so |
| `resource_stack_slots` | 1–3 | 1 | detached stacks running at once, machine-wide |
| `resource_heavy_cmds` | YAML flow list | `[]` | literal command prefixes that are heavy too |
| `resource_light_cmds` | YAML flow list | `[]` | literal command prefixes this project treats as light |
| `subsession_max` | 1–3 | 3 | sub-sessions running at once (`sub-sessions.md`) |

The queue's state lives in `~/.marvin/resource-gate/` (`MARVIN_GATE_DIR` overrides it); the latest reading, for the progress panel, in the main checkout's git dir as `marvin-resource.json` — never committed.
