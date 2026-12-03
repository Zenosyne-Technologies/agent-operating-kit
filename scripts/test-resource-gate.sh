#!/usr/bin/env bash
# test-resource-gate.sh — behavioural tests for scripts/marvin-resource-gate.sh (AOS-387, v0.50.0).
# Pins: the free-RAM readers (macOS vm_stat + sysctl, Linux MemAvailable, the Docker VM from docker info +
# docker stats), the machine-wide FIFO queue (mkdir lock, tickets, exit 75 + QUEUED/HELD lines, release on
# exit and SIGTERM, dead / over-age holders and orphan tickets cleared), re-entrancy by holder token, stack
# slots owned by worktree (take, reuse, release on down, stale when no labelled container runs), check
# (--new-worktree reservation, OVER flags only, no docker, unreadable memory advises), status lines, the v1
# snapshot under the git common dir, and that the gate itself never stops, downs or removes anything.
# Never touches the real ~/.marvin: MARVIN_GATE_DIR is always a temp dir; docker, vm_stat, sysctl and
# /proc/meminfo are stubbed through the gate's seams. bash 3.2 + POSIX awk; python3 optional.
set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$SCRIPT_DIR/marvin-resource-gate.sh"; LIB="$SCRIPT_DIR/lib/marvin-hook-lib.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/marvin-rgtest.XXXXXX") || { echo "FATAL: mktemp" >&2; exit 2; }
WORK=$(cd "$WORK" && pwd -P)
BGPIDS=""
cleanup() {
  local p
  touch "$WORK/go" 2>/dev/null   # lets any background holder's command finish on its own
  for p in $BGPIDS; do kill "$p" 2>/dev/null; done
  for p in $BGPIDS; do wait "$p" 2>/dev/null; done
  rm -rf "$WORK"
}
trap cleanup EXIT

PASSED=0; FAILED=0; CURRENT=""; OUT=""; RC=0
hd()  { CURRENT="$1"; printf '\n== %s\n' "$1"; }
ok()  { PASSED=$((PASSED+1)); printf '   ok    %s\n' "$1"; }
bad() { FAILED=$((FAILED+1)); printf '   FAIL  [%s] %s\n' "$CURRENT" "$1"; }
rc()  { if [ "$RC" = "$1" ]; then ok "exit $1"; else bad "exit $RC, want $1 — $(printf '%s' "$OUT" | tr '\n' '|' | head -c 300)"; fi; }
has() { if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then ok "out has: $1"; else bad "out lacks: $1 — got: $(printf '%s' "$OUT" | tr '\n' '|' | head -c 300)"; fi; }
hasnt() { if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then bad "out must not have: $1"; else ok "out free of: $1"; fi; }
line() { if printf '%s\n' "$OUT" | grep -Fxq -- "$1"; then ok "line: $1"; else bad "no line: $1 — got: $(printf '%s' "$OUT" | tr '\n' '|' | head -c 300)"; fi; }
yes_() { if eval "$1"; then ok "$2"; else bad "$2"; fi; }
upto() { local i=0; while [ $i -lt 200 ]; do eval "$1" && return 0; sleep 0.05; i=$((i+1)); done; return 1; }   # ≤10 s

# --- fixtures: a main checkout with one agent worktree, stubs, memory readings
PJ="$WORK/proj"; WT="$PJ/.claude/worktrees/wt1"; NOGIT="$WORK/plain"; mkdir -p "$NOGIT"
git init -q "$PJ" && git -C "$PJ" -c user.email=t@t -c user.name=t commit -q --allow-empty -m init \
  && mkdir -p "$PJ/.claude/worktrees" && git -C "$PJ" worktree add -q --detach "$WT" 2>/dev/null \
  || { echo "FATAL: git fixture" >&2; exit 2; }
BIN="$WORK/bin"; DK="$WORK/dk"; FX="$WORK/fx"; mkdir -p "$BIN" "$DK" "$FX"
cat > "$BIN/docker" <<EOF
#!/bin/sh
D="$DK"
printf '%s\n' "\$*" >> "\$D/log"
case "\$1" in
  info) [ -f "\$D/info" ] || exit 1; cat "\$D/info"; exit 0 ;;
  stats) cat "\$D/stats" 2>/dev/null; exit 0 ;;
  ps) case "\$*" in
        *marvin.project*) cat "\$D/ps-all" 2>/dev/null ;;
        *) o=""; for a in "\$@"; do case "\$a" in label=marvin.owner=*) o=\${a#label=marvin.owner=} ;; esac; done
           [ -n "\$o" ] && cat "\$D/psq-\$o" 2>/dev/null ;;
      esac; exit 0 ;;
esac
exit 0
EOF
printf '#!/bin/sh\ncat "%s/vmstat"\n' "$FX" > "$BIN/vm_stat"
printf '#!/bin/sh\n[ "$1 $2" = "-n hw.memsize" ] && echo 17179869184\n' > "$BIN/sysctl"
chmod +x "$BIN/docker" "$BIN/vm_stat" "$BIN/sysctl"
vmstat() {  # vmstat <free> <inactive> <speculative> <purgeable> — a 16 KiB-page vm_stat
  printf 'Mach Virtual Memory Statistics: (page size of 16384 bytes)\nPages free:                               %s.\nPages active:                            400000.\nPages inactive:                           %s.\nPages speculative:                         %s.\nPages throttled:                               0.\nPages wired down:                         150000.\nPages purgeable:                            %s.\n' "$1" "$2" "$3" "$4" > "$FX/vmstat"
}
meminfo() { printf 'MemTotal:       %s kB\nMemFree:          100000 kB\nMemAvailable:   %s kB\n' "$1" "$2" > "$FX/meminfo"; }
G="$WORK/g"
# The commands the gate runs resolve docker through PATH: the stub goes first, and the suite refuses to start
# if any docker but the stub would answer — a test must never start a real container.
export PATH="$BIN:$PATH"
[ "$(command -v docker)" = "$BIN/docker" ] || { echo "FATAL: docker does not resolve to the stub" >&2; exit 2; }
export MARVIN_GATE_DIR="$G" MARVIN_GATE_DOCKER="$BIN/docker" MARVIN_GATE_VMSTAT="$BIN/vm_stat" \
  MARVIN_GATE_SYSCTL="$BIN/sysctl" MARVIN_GATE_MEMINFO="$FX/meminfo" MARVIN_GATE_OS=Linux MARVIN_GATE_POLL_S=0.05
unset MARVIN_GATE_TOKEN CLAUDE_PROJECT_DIR
reset() {  # a fresh state dir, Linux with 4500 of 16384 MB available, a native (non-VM) docker with nothing running
  rm -rf "$G" "$DK"/* "$WORK/go" "$WORK/order" "$WORK/ran" "$WORK/cpid"; mkdir -p "$DK"
  export MARVIN_GATE_OS=Linux MARVIN_GATE_DOCKER="$BIN/docker"; unset MARVIN_GATE_TOKEN
  meminfo 16777216 4608000; printf 'Ubuntu 24.04 LTS|17179869184\n' > "$DK/info"; : > "$DK/stats"; : > "$DK/ps-all"
}
gate() {  # gate <dir> <args…> — runs the gate from <dir>; sets OUT (stdout+stderr) and RC
  local d="$1"; shift
  OUT=$(cd "$d" && CLAUDE_PROJECT_DIR="$d" bash "${GATE:-$SCRIPT}" "$@" 2>&1); RC=$?
}
bg() {  # bg <dir> <logfile> <args…> — the gate in the background; its pid in BG
  local d="$1" log="$2"; shift 2
  ( cd "$d" && CLAUDE_PROJECT_DIR="$d" exec bash "${GATE:-$SCRIPT}" "$@" ) >"$log" 2>&1 &
  BG=$!; BGPIDS="$BGPIDS $BG"
}
HOLDCMD="while [ ! -f '$WORK/go' ]; do sleep 0.05; done"
hold() {  # a live holder in the background (main checkout) until $WORK/go exists
  bg "$PJ" "$WORK/holder.log" run -- sh -c "$HOLDCMD"; HOLDER=$BG
  upto '[ -f "$G/lock/holder" ]' || bad "the background holder never took the lock"
}
release() { touch "$WORK/go"; wait "$HOLDER" 2>/dev/null; rm -f "$WORK/go"; }
deadpid() { sh -c 'exit 0' & local p=$!; wait "$p" 2>/dev/null; echo "$p"; }
fake_lock() {  # fake_lock <pid> <start> — a holder record written by hand
  mkdir -p "$G/lock" "$G/queue" "$G/stacks" "$G/meter"
  printf 'pid=%s\nstart=%s\nproject=ghost\nworktree=wtx\ncmd=npm test\ntoken=tok-%s\n' "$1" "$2" "$1" > "$G/lock/holder"
}
now() { date +%s; }

[ -f "$SCRIPT" ] || { bad "marvin-resource-gate.sh missing: $SCRIPT"; printf '\n----\ntest-resource-gate: %d passed, %d failed\n' "$PASSED" "$FAILED"; exit 1; }

hd "readers: macos idle 16 GB → free ≥ 15%"
reset; export MARVIN_GATE_OS=Darwin MARVIN_GATE_DOCKER="$WORK/no-docker"; vmstat 100000 200000 10000 5000
gate "$PJ" status; rc 0; has "memory: host 4921/16384 MB (30%), docker vm absent"
gate "$PJ" check; rc 0

hd "readers: macos loaded → below the floor"
reset; export MARVIN_GATE_OS=Darwin MARVIN_GATE_DOCKER="$WORK/no-docker"; vmstat 5000 20000 1000 0
gate "$PJ" status; rc 0; has "memory: host 406/16384 MB (2%), docker vm absent"
gate "$PJ" check; rc 75; line "HELD: free memory 2% below the 15% floor (host)"

hd "readers: linux MemAvailable"
reset; gate "$PJ" status; rc 0; has "memory: host 4500/16384 MB (27%), docker vm absent"

hd "run: free queue runs the command, exit passes through"
reset; gate "$PJ" run -- sh -c 'echo ran-it; exit 3'; rc 3; has "ran-it"
yes_ '[ ! -e "$G/lock" ]' "lock released on exit"
yes_ '[ -z "$(ls "$G/queue")" ]' "no ticket left"
yes_ '[ "$(ls -ld "$G" | cut -c1-10)" = drwx------ ]' "state dir is 0700"

hd "run: releases the lock on exit and on SIGTERM"
reset; bg "$PJ" "$WORK/term.log" run -- sh -c "echo \$\$ > '$WORK/cpid'; exec sleep 30"; T=$BG
upto '[ -s "$WORK/cpid" ] && [ -f "$G/lock/holder" ]' || bad "the run never started"
kill -TERM "$T" 2>/dev/null; kill -TERM "$(cat "$WORK/cpid")" 2>/dev/null; wait "$T" 2>/dev/null; RC=$?
yes_ '[ "$RC" != 0 ]' "the terminated run exits non-zero ($RC)"
yes_ '[ ! -e "$G/lock" ]' "lock released after SIGTERM"
yes_ '[ -z "$(ls "$G/queue")" ]' "no ticket left after SIGTERM"

hd "run: FIFO"
reset; hold
bg "$PJ" "$WORK/a.log" run --wait 20 -- sh -c "echo A >> '$WORK/order'"; A=$BG
upto '[ "$(ls "$G/queue" | wc -l | tr -d " ")" = 1 ]' || bad "waiter A never queued"
bg "$WT" "$WORK/b.log" run --wait 20 -- sh -c "echo B >> '$WORK/order'"; B=$BG
upto '[ "$(ls "$G/queue" | wc -l | tr -d " ")" = 2 ]' || bad "waiter B never queued"
release; wait "$A" 2>/dev/null; wait "$B" 2>/dev/null
OUT=$(cat "$WORK/b.log"); has "queued — position 2, holder proj/main/sh -c"
yes_ '[ "$(tr "\n" " " < "$WORK/order")" = "A B " ]' "waiters start in ticket order ($(tr '\n' ' ' < "$WORK/order" 2>/dev/null))"

hd "run: --wait elapses → 75 + QUEUED line"
reset; hold
gate "$WT" run --wait 0 -- sh -c "touch '$WORK/ran'"; rc 75
line "QUEUED: position 1, holder proj/main/$(printf '%.120s' "sh -c $HOLDCMD")"
yes_ '[ ! -e "$WORK/ran" ]' "the command did not run"
yes_ '[ -z "$(ls "$G/queue")" ]' "the ticket is withdrawn"
release

hd "run: low RAM → 75 + HELD line, lock released"
reset; meminfo 16777216 1048576
gate "$PJ" run --wait 0 -- sh -c "touch '$WORK/ran'"; rc 75
line "HELD: free memory 6% below the 15% floor (host)"
yes_ '[ ! -e "$WORK/ran" ]' "the command did not run"
yes_ '[ ! -e "$G/lock" ]' "the slot is released"

hd "run: docker vm below floor holds though host is fine"
VMCASE() { reset; export MARVIN_GATE_OS=Darwin; vmstat 100000 200000 10000 5000
  printf 'Docker Desktop|4294967296\n' > "$DK/info"; printf 'aaaaaaaaaaaa\t3.8GiB / 4GiB\n' > "$DK/stats"; }
VMCASE; gate "$PJ" run --wait 0 -- sh -c "touch '$WORK/ran'"; rc 75
line "HELD: free memory 5% below the 15% floor (docker vm)"
yes_ '[ ! -e "$WORK/ran" ]' "the command did not run"
VMCASE; gate "$PJ" status; has "docker vm 205/4096 MB (5%)"

hd "run: dead holder cleared"
DEADCASE() { reset; fake_lock "$(deadpid)" "$(now)"; }
DEADCASE; gate "$PJ" run --wait 0 -- sh -c 'echo after-dead'; rc 0; has "after-dead"; has "cleared a stale queue holder (ghost/wtx/npm test)"

hd "run: over-age holder cleared"
reset; fake_lock "$$" "$(( $(now) - 121 * 60 ))"
gate "$PJ" run --wait 0 -- sh -c 'echo after-old'; rc 0; has "after-old"; has "held over 120 min"

hd "run: orphan ticket skipped"
reset; mkdir -p "$G/queue"; OP=$(deadpid); : > "$G/queue/0000000000.$OP"
gate "$PJ" run --wait 0 -- sh -c 'echo after-orphan'; rc 0; has "after-orphan"; has "orphan queue ticket (0000000000.$OP)"
yes_ '[ ! -e "$G/queue/0000000000.$OP" ]' "the orphan ticket is gone"

hd "run: nested run with the holder token passes through"
reset; gate "$PJ" run -- bash "$SCRIPT" run --wait 0 -- sh -c 'echo nested-ran; exit 4'; rc 4; has "nested-ran"

hd "run: forged token waits"
reset; hold
OUT=$(cd "$WT" && CLAUDE_PROJECT_DIR="$WT" MARVIN_GATE_TOKEN=forged bash "$SCRIPT" run --wait 0 -- sh -c "touch '$WORK/ran'" 2>&1); RC=$?
rc 75; has "QUEUED: position 1"; yes_ '[ ! -e "$WORK/ran" ]' "the command did not run"
release

hd "stack: detached up takes a slot; a second worktree waits; the same worktree reuses it"
reset; echo cid-wt1 > "$DK/psq-wt1"
gate "$WT" run -- docker compose -p x up -d; rc 0
yes_ 'grep -qx "owner=wt1" "$G/stacks/1/holder"' "slot 1 owned by wt1"
gate "$PJ" run --wait 0 -- docker run -d nginx; rc 75; line "QUEUED: position 1, holder proj/wt1/stack slot 1"
yes_ '! grep -q "^run -d nginx" "$DK/log"' "the second worktree's start did not run"
gate "$WT" run --wait 0 -- docker run --detach redis; rc 0
yes_ '[ "$(ls "$G/stacks")" = 1 ]' "the same worktree reuses its slot"
gate "$PJ" run --wait 0 -- docker compose up; rc 0   # attached: a heavy run, no stack slot

hd "stack: down releases"
gate "$WT" run -- docker compose -p x down; rc 0
yes_ '[ ! -e "$G/stacks/1" ]' "slot released by the worktree's down"
gate "$PJ" run --wait 0 -- docker run -d nginx; rc 0
yes_ 'grep -qx "owner=main" "$G/stacks/1/holder"' "slot 1 now owned by main"

hd "stack: no labelled container → stale, cleared"
reset; echo cid-wt1 > "$DK/psq-wt1"; gate "$WT" run -- docker compose up -d; rc 0
rm -f "$DK/psq-wt1"
gate "$PJ" run --wait 0 -- docker compose up --detach; rc 0; has "stack slot 1 (proj/wt1)"; has "cleared"
yes_ 'grep -qx "owner=main" "$G/stacks/1/holder"' "slot 1 now owned by main"

hd "check: --new-worktree reserves the measured size"
reset; gate "$PJ" check --new-worktree; rc 0
mkdir -p "$G/meter"; echo 2500 > "$G/meter/proj--wt1"
gate "$PJ" check --new-worktree; rc 75; line "HELD: free memory 12% below the 15% floor (host)"
gate "$PJ" check; rc 0

hd "check: over-budget worktree flags OVER, exit 0"
reset; printf 'aaaaaaaaaaaa\tproj\twt1\t%s\nbbbbbbbbbbbb\tproj\twt1\t%s\ncccccccccccc\tother\tmain\t/y/other\n' "$PJ" "$PJ" > "$DK/ps-all"
printf 'aaaaaaaaaaaa\t1.5GiB / 7.7GiB\nbbbbbbbbbbbb\t512MiB / 7.7GiB\ncccccccccccc\t100MiB / 7.7GiB\ndddddddddddd\t50MiB / 7.7GiB\n' > "$DK/stats"
gate "$PJ" check; rc 0; line "OVER: proj/wt1 at 12% of memory (budget 10%)"; hasnt "OVER: other/main"
yes_ '[ "$(cat "$G/meter/proj--wt1")" = 2048 ]' "the meter keeps the measured MB"

hd "check: no docker → host only"
reset; export MARVIN_GATE_DOCKER="$WORK/no-docker"; gate "$PJ" check; rc 0
reset; rm -f "$DK/info"; gate "$PJ" status; has "docker vm absent"

hd "check: unreadable memory → advise"
reset; export MARVIN_GATE_MEMINFO="$WORK/missing-meminfo"; gate "$PJ" check; rc 0
yes_ '[ "$(printf "%s\n" "$OUT" | grep -c "^ADVISE: ")" = 1 ]' "exactly one ADVISE: line"
export MARVIN_GATE_MEMINFO="$FX/meminfo"

hd "check: a busy queue → 75 + QUEUED"
reset; hold; gate "$WT" check; rc 75; has "QUEUED: position 1, holder proj/main/"; release

hd "settings: resource_free_min_pct from PROJECT-INFO"
reset; mkdir -p "$PJ/.marvin"; printf -- '---\nresource_free_min_pct: 30\n---\n' > "$PJ/.marvin/PROJECT-INFO.md"
gate "$PJ" check; rc 75; line "HELD: free memory 27% below the 30% floor (host)"
printf -- '---\nresource_free_min_pct: 99\n---\n' > "$PJ/.marvin/PROJECT-INFO.md"
gate "$PJ" check; rc 0
rm -rf "$PJ/.marvin"

hd "status: one line per holder, slot, worktree"
reset; echo cid > "$DK/psq-wt1"; gate "$WT" run -- docker compose up -d
printf 'aaaaaaaaaaaa\tproj\twt1\t%s\ncccccccccccc\tother\tmain\t/y/other\n' "$PJ" > "$DK/ps-all"
printf 'aaaaaaaaaaaa\t2GiB / 7.7GiB\ncccccccccccc\t100MiB / 7.7GiB\n' > "$DK/stats"
hold; gate "$WT" status; rc 0
yes_ 'printf "%s\n" "$OUT" | grep -Eq "^queue: holder proj/main/sh -c .* since [0-9]+s, waiters 0$"' "queue line"
has "memory: host 4500/16384 MB (27%), docker vm absent"
yes_ 'printf "%s\n" "$OUT" | grep -Eq "^stack: 1 proj/wt1 since [0-9]+s$"' "stack line"
line "worktree: proj/wt1 2048 MB 12% OVER"; line "worktree: other/main 100 MB 0%"
release; gate "$PJ" status; line "queue: free"

hd "snapshot: v1 schema, atomic, under git-common-dir"
SNAP="$PJ/.git/marvin-resource.json"; rm -f "$SNAP"
reset; echo cid > "$DK/psq-wt1"; gate "$WT" run -- docker compose up -d
printf 'aaaaaaaaaaaa\tproj\twt1\t%s\n' "$PJ" > "$DK/ps-all"; printf 'aaaaaaaaaaaa\t2GiB / 7.7GiB\n' > "$DK/stats"
gate "$WT" status
yes_ '[ -f "$SNAP" ]' "snapshot in the main checkout's git dir"
yes_ '[ ! -e "$WT/.git/marvin-resource.json" ] && [ -z "$(ls "$PJ/.git" | grep "marvin-resource.json." )" ]' "no stray or temp snapshot"
if command -v python3 >/dev/null 2>&1; then
  V=$(python3 - "$SNAP" <<'PY' 2>&1
import json, sys
d = json.load(open(sys.argv[1]))
assert d["v"] == 1 and isinstance(d["updated"], int) and d["updated"] > 10**12
assert d["floor_pct"] == 15 and d["run_max_pct"] == 10 and d["slots"] == 1
assert d["host"] == {"total_mb": 16384, "free_mb": 4500, "free_pct": 27}
assert d["vm"] is None
assert d["queue"] == {"holder": None, "waiters": 0}
assert [(s["project"], s["owner"]) for s in d["stacks"]] == [("proj", "wt1")] and isinstance(d["stacks"][0]["since"], int)
assert d["worktrees"] == [{"project": "proj", "owner": "wt1", "mb": 2048, "pct": 12, "over": True}]
print("ok")
PY
)
  yes_ '[ "$V" = ok ]' "v1 schema (python3): $V"
else
  OUT=$(. "$LIB"; for k in v floor_pct run_max_pct slots host.total_mb host.free_mb worktrees.0.owner worktrees.0.over; do printf '%s=%s\n' "$k" "$(mh_get "$k" < "$SNAP")"; done)
  line "v=1"; line "floor_pct=15"; line "host.free_mb=4500"; line "worktrees.0.owner=wt1"; line "worktrees.0.over=true"
fi
reset; VMCASE; gate "$PJ" check
yes_ 'grep -q "\"vm\":{\"total_mb\":4096,\"free_mb\":205,\"free_pct\":5}" "$SNAP"' "vm reading in the snapshot"
reset; gate "$NOGIT" status; rc 0; yes_ '[ -z "$(ls -A "$NOGIT")" ]' "outside git: no snapshot written"

hd "state: a symlinked state dir is refused, never followed"
reset; mkdir -p "$WORK/elsewhere"; ln -s "$WORK/elsewhere" "$G"
gate "$PJ" run --wait 0 -- sh -c 'echo ungated'; rc 0; has "ADVISE: "; has "ungated"
yes_ '[ -z "$(ls -A "$WORK/elsewhere")" ]' "nothing written through the link"
rm -f "$G"

hd "never stops anything"
reset; : > "$DK/log"; echo cid > "$DK/psq-wt1"; printf 'aaaaaaaaaaaa\tproj\twt1\t%s\n' "$PJ" > "$DK/ps-all"
gate "$WT" run -- sh -c true; gate "$WT" check; gate "$WT" check --new-worktree; gate "$WT" status
mkdir -p "$G/stacks/1"; printf 'project=proj\ncheckout=%s\nowner=gone\nstart=%s\n' "$PJ" "$(now)" > "$G/stacks/1/holder"
gate "$PJ" run --wait 0 -- sh -c true; gate "$PJ" status
yes_ '! grep -Eqw "stop|kill|down|rm|rmi|prune|pause" "$DK/log"' "the gate's own docker calls never stop, kill, down or remove ($(sort -u "$DK/log" | cut -d" " -f1 | sort -u | tr '\n' ' '))"

hd "usage"
reset; gate "$PJ" run npm test; rc 2; gate "$PJ" bogus; rc 2; gate "$PJ" run --wait x -- true; rc 2

# --- inline mutations (the test-codeguard.sh pattern): each guard reverted, its fixture must fail
mutant() {  # mutant <name> <exact line> <replacement> — writes $WORK/m-<name>/s.sh; rc 1 when the line is absent
  local d="$WORK/m-$1"; rm -rf "$d"; mkdir -p "$d/lib"; cp "$LIB" "$d/lib/"
  A="$2" B="$3" awk '$0 == ENVIRON["A"] { print ENVIRON["B"]; next } { print }' "$SCRIPT" > "$d/s.sh"
  if cmp -s "$d/s.sh" "$SCRIPT"; then bad "mutation $1: target line not found — harness is stale"; return 1; fi
  MUT="$d/s.sh"
}
hd "mutation: the stale-pid check dropped — 'dead holder cleared' must FAIL"
if mutant pid '  alive "$HP" || { STALE_WHY="its process $HP is gone"; return 2; }' ':'; then
  DEADCASE; GATE="$MUT" gate "$PJ" run --wait 0 -- sh -c 'echo after-dead'
  if [ "$RC" = 0 ]; then bad "mutation survived"; elif [ "$RC" = 75 ]; then ok "mutation caught (queued behind the dead holder)"; else bad "mutant crashed — harness is stale: $RC $OUT"; fi
fi
hd "mutation: the VM check dropped — 'docker vm below floor' must FAIL"
if mutant vm '  if [ "$V_OK" = 1 ]; then vm_fits "$r" || return 1; fi' ':'; then
  VMCASE; GATE="$MUT" gate "$PJ" run --wait 0 -- sh -c "touch '$WORK/ran'"
  if [ "$RC" = 75 ]; then bad "mutation survived"; elif [ "$RC" = 0 ] && [ -e "$WORK/ran" ]; then ok "mutation caught (ran despite the VM)"; else bad "mutant crashed — harness is stale: $RC $OUT"; fi
fi

printf '\n----\ntest-resource-gate: %d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
