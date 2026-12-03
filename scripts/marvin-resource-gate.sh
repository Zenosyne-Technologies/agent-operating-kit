#!/usr/bin/env bash
# marvin-resource-gate.sh — the machine-wide resource gate (AOS-387, v0.50.0). Rules: .marvin/agents/resource-gate.md
#
#   marvin-resource-gate.sh run [--wait <s>] -- <cmd…>   wait in the machine-wide FIFO queue, check free RAM, run, release
#   marvin-resource-gate.sh check [--new-worktree]       0 when a heavy run (or a new worktree) fits now, else 75
#   marvin-resource-gate.sh status                       the queue, free memory, stack slots, per-worktree meter (DATA)
#
# One heavy run at a time across every Marvin project on this machine (an atomic mkdir lock plus FIFO tickets),
# started only while free memory is at or above resource_free_min_pct of total on the host AND, where Docker runs
# in a VM (Darwin, or docker info naming Docker Desktop), inside the VM. A detached Docker start (`compose … up -d`,
# `run -d`) also takes one of resource_stack_slots machine-wide stack slots, owned by its worktree (project +
# checkout + owner, the tidying.md labels) until that worktree's `down`/`rm`/`stop` through `run`, or until no
# running container carries its labels (stale). A teardown through `run` never queues: it only frees memory.
# The gate NEVER kills, stops, downs or removes a process or container: it holds, queues and reports, and removes
# only its own stale lock, ticket and slot records. The command runs as argv ("$@"), never through eval.
#
# run: exit = the command's exit code; 75 past --wait (default 540 s) with `QUEUED: position <n>, holder <p/w/cmd>`
#   or `HELD: free memory <x>% below the <floor>% floor (<host|docker vm>)` on stderr. Exit 75 is a wait, never a
#   failed round. Nested: a run whose MARVIN_GATE_TOKEN equals the live holder's token runs straight away.
# check: 0 fits · 75 with one reason line (QUEUED/HELD); `OVER:` lines only flag; `ADVISE:` when memory or the
#   state dir cannot be read — the gate never holds what it cannot measure.
# Exit 2: usage, or the hook library missing.
# State: $MARVIN_GATE_DIR (default ~/.marvin/resource-gate/, 0700, never followed through a symlink): lock/holder,
#   queue/<10-digit seq>.<pid>, seq + seq.d/, stacks/<n>/holder, meter/<project>--<owner> (last measured MB).
# Snapshot: <git-common-dir>/marvin-resource.json ("v":1, atomic) on every run, check and status inside git.
# Seams: MARVIN_GATE_DIR MARVIN_GATE_DOCKER MARVIN_GATE_VMSTAT MARVIN_GATE_SYSCTL MARVIN_GATE_MEMINFO MARVIN_GATE_OS
#   MARVIN_GATE_POLL_S. Settings (PROJECT-INFO frontmatter; out of range = default): resource_free_min_pct 5–50 (15),
#   resource_run_max_pct 1–50 (10), resource_hold_max_min 10–600 (120), resource_stack_slots 1–3 (1).
set -u

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
LIB="$SELF_DIR/lib/marvin-hook-lib.sh"
[ -f "$LIB" ] || { printf 'marvin-resource-gate: hook library missing: %s\n' "$LIB" >&2; exit 2; }
# shellcheck source=lib/marvin-hook-lib.sh
. "$LIB"

ME=marvin-resource-gate
USAGE="usage: marvin-resource-gate.sh run [--wait <s>] -- <cmd…> | check [--new-worktree] | status"
say() { printf '%s: %s\n' "$ME" "$1" >&2; }
die() { printf '%s: %s\n' "$ME" "$2" >&2; exit "$1"; }
clean() { printf '%s' "$1" | LC_ALL=C tr -d '\000-\037\177'; }            # control characters dropped
js() { printf '"%s"' "$(clean "$1" | sed 's/\\/\\\\/g; s/"/\\"/g')"; }   # a JSON string literal
alive() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; kill -0 "$1" 2>/dev/null || ps -p "$1" >/dev/null 2>&1; }
old() { [ -n "$(find "$1" -maxdepth 0 -mmin +1 2>/dev/null)" ]; }            # older than a minute
int_in() {  # int_in <value> <lo> <hi> <default>
  if printf '%s' "$1" | grep -Eq '^[0-9]{1,4}$' && [ "$((10#$1))" -ge "$2" ] && [ "$((10#$1))" -le "$3" ]; then echo "$((10#$1))"; else echo "$4"; fi
}
US=$(printf '\037')                                                         # the STACKS field separator
digits() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; [ "${#1}" -le 12 ]; }   # a bounded unsigned integer
key() { printf '%s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_'; }             # a safe file-name part

# ── settings, identity, seams ─────────────────────────────────────────────────────────────────────────────────
ROOT=${CLAUDE_PROJECT_DIR:-$PWD}
FM=$(mh_frontmatter "$ROOT" 2>/dev/null) || FM=""
FLOOR=$(int_in "$(mh_fm_value "$FM" resource_free_min_pct)" 5 50 15)
RUNMAX=$(int_in "$(mh_fm_value "$FM" resource_run_max_pct)" 1 50 10)
HOLDMAX=$(int_in "$(mh_fm_value "$FM" resource_hold_max_min)" 10 600 120)
SLOTS=$(int_in "$(mh_fm_value "$FM" resource_stack_slots)" 1 3 1)
POLL=${MARVIN_GATE_POLL_S:-2}
printf '%s' "$POLL" | grep -Eq '^[0-9]{1,2}(\.[0-9]{1,3})?$' && ! printf '%s' "$POLL" | grep -Eq '^0+(\.0+)?$' || POLL=2
[ "${POLL%%.*}" -lt 20 ] || POLL=20   # ≤ 20 s: a waiter's ticket heartbeat must beat queue_scan's one-minute bound
OSN=${MARVIN_GATE_OS:-$(uname -s 2>/dev/null)}
DK=${MARVIN_GATE_DOCKER:-docker}
TMO=""; command -v timeout >/dev/null 2>&1 && TMO=8
dk() { if [ -n "$TMO" ]; then timeout "$TMO" "$DK" "$@" </dev/null 2>/dev/null; else "$DK" "$@" </dev/null 2>/dev/null; fi; }

# <P> main checkout dir name, <C> its path, <O> the worktree dir name under .claude/worktrees/ (main for the main
# checkout) — as marvin-docker-sweep.sh derives them. Outside git: the root's name, the root, main.
P=$(basename "$ROOT"); C=$ROOT; O=main; COMMON=""
if COMMON=$(git -C "$ROOT" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && [ -n "$COMMON" ]; then
  case "$COMMON" in
    */.git) C=$(git -C "${COMMON%/.git}" worktree list --porcelain 2>/dev/null | sed -n '1s/^worktree //p')
            [ -n "$C" ] || C=${COMMON%/.git}; P=$(basename "$C")
            TOP=$(git -C "$ROOT" rev-parse --show-toplevel 2>/dev/null) || TOP=""
            case "$TOP" in "$C/.claude/worktrees/"?*) O=${TOP#"$C/.claude/worktrees/"}; O=${O%%/*} ;; esac ;;
  esac
else COMMON=""; fi
P=$(clean "$P"); O=$(clean "$O")

# ── the state dir: 0700, this user's, never a symlink anywhere we write ───────────────────────────────────────
G=${MARVIN_GATE_DIR:-${HOME:-}/.marvin/resource-gate}
GATE_OK=0; STATE_WHY=""
state_init() {
  local s t
  case "$G" in /*) ;; *) STATE_WHY="its state dir is not an absolute path"; return 1 ;; esac
  [ -L "$G" ] && { STATE_WHY="its state dir is a symlink"; return 1; }
  (umask 077; mkdir -p -- "$G") 2>/dev/null || { STATE_WHY="it cannot create its state dir"; return 1; }
  [ ! -L "$G" ] && [ -d "$G" ] && [ -O "$G" ] || { STATE_WHY="its state dir is not this user's directory"; return 1; }
  chmod 700 -- "$G" 2>/dev/null
  for s in lock seq.d seq queue stacks meter; do [ -L "$G/$s" ] && { STATE_WHY="$s in its state dir is a symlink"; return 1; }; done
  for s in queue stacks meter; do (umask 077; mkdir -p -- "$G/$s") 2>/dev/null || { STATE_WHY="it cannot write its state dir"; return 1; }; done
  t=$(mktemp "$G/.probe.XXXXXX" 2>/dev/null) || { STATE_WHY="it cannot write its state dir"; return 1; }
  rm -f -- "$t"; GATE_OK=1
}
state_init

# ── free memory ───────────────────────────────────────────────────────────────────────────────────────────────
# mem_host — H_OK H_TOTAL H_FREE (MB). macOS: sysctl hw.memsize + vm_stat (free + inactive + speculative +
# purgeable pages × the header's page size); Linux: MemTotal / MemAvailable. rc 1 when unreadable.
mem_host() {
  local b out f
  H_OK=0; H_TOTAL=0; H_FREE=0
  case "$OSN" in
    Darwin)
      b=$("${MARVIN_GATE_SYSCTL:-sysctl}" -n hw.memsize 2>/dev/null) || return 1
      printf '%s' "$b" | grep -Eq '^[0-9]{6,20}$' || return 1
      out=$("${MARVIN_GATE_VMSTAT:-vm_stat}" 2>/dev/null | head -c 65536 | awk '
        /page size of/ { for (i = 1; i <= NF; i++) if ($i ~ /^[0-9]+$/) ps = $i }
        /^Pages (free|inactive|speculative|purgeable):/ { v = $NF; gsub(/[^0-9]/, "", v); n += v; if ($2 ~ /^(free|inactive):$/) seen++ }
        END { if (ps > 0 && seen == 2) printf "%d", int(n * ps / 1048576) }')
      [ -n "$out" ] || return 1
      H_TOTAL=$((b / 1048576)); H_FREE=$out ;;
    Linux)
      f=${MARVIN_GATE_MEMINFO:-/proc/meminfo}
      [ -r "$f" ] || return 1
      out=$(head -c 65536 -- "$f" 2>/dev/null | awk '/^MemTotal:/ { t = $2 } /^MemAvailable:/ { a = $2; s = 1 }
        END { if (t > 0 && s) printf "%d %d", int(t / 1024), int(a / 1024) }')
      [ -n "$out" ] || return 1
      H_TOTAL=${out% *}; H_FREE=${out#* } ;;
    *) return 1 ;;
  esac
  [ "$H_TOTAL" -gt 0 ] || return 1
  H_OK=1
}

# docker_read — V_OK V_TOTAL V_FREE (the Docker VM: docker info's total minus every running container's usage)
# and STACKS, one "project<US>owner<US>mb" line per labelled stack (marvin.owner present; an empty project label
# reads "-"), sorted. US is \037, never IFS whitespace, so an empty field cannot collapse as a tab's would; the
# labels lose their control characters before the join. Docker missing or unreachable: no VM, no stacks
# (absent = 0). Measured stacks update meter/.
docker_read() {
  local info os tot stats psl out used
  V_OK=0; V_TOTAL=0; V_FREE=0; STACKS=""
  command -v "$DK" >/dev/null 2>&1 || return 0
  info=$(dk info --format '{{.OperatingSystem}}|{{.MemTotal}}') || return 0
  os=${info%|*}; tot=$(printf '%s' "${info##*|}" | tr -d '[:space:]')
  stats=$(dk stats --no-stream --format '{{.ID}}{{"\t"}}{{.MemUsage}}') || stats=""
  psl=$(dk ps --filter label=marvin.owner --format '{{.ID}}{{"\t"}}{{.Label "marvin.project"}}{{"\t"}}{{.Label "marvin.owner"}}{{"\t"}}{{.Label "marvin.checkout"}}' \
    | LC_ALL=C tr -d '\000-\010\013-\037\177') || psl=""
  out=$(printf '%s\n' "$stats" | PSL="$psl" LC_ALL=C awk -F'\t' '
    function mb(s,   v, u) { sub(/ *\/.*/, "", s); gsub(/ /, "", s); v = s + 0; u = s; sub(/^[0-9.]+/, "", u)
      if (u == "B") return v / 1048576;  if (u == "KiB") return v / 1024;   if (u == "kB") return v * 1000 / 1048576
      if (u == "MiB") return v;          if (u == "MB") return v * 1e6 / 1048576
      if (u == "GiB") return v * 1024;   if (u == "GB") return v * 1e9 / 1048576
      if (u == "TiB") return v * 1048576; if (u == "TB") return v * 1e12 / 1048576
      return 0 }
    NF >= 2 && $1 != "" { m = mb($2); used += m; by[substr($1, 1, 12)] = m }
    END { printf "USED\037%d\n", int(used)
      n = split(ENVIRON["PSL"], L, "\n")
      for (i = 1; i <= n; i++) { if (split(L[i], f, "\t") < 3 || f[3] == "") continue
        k = (f[2] == "" ? "-" : f[2]) "\037" f[3]; g[k] += by[substr(f[1], 1, 12)] }
      for (k in g) printf "%s\037%d\n", k, int(g[k]) }')
  STACKS=$(printf '%s\n' "$out" | grep -v "^USED$US" | LC_ALL=C sort)
  if { [ "$OSN" = Darwin ] || case "$os" in *"Docker Desktop"*) true ;; *) false ;; esac; } \
     && printf '%s' "$tot" | grep -Eq '^[0-9]{6,20}$'; then
    V_TOTAL=$((tot / 1048576))
    used=$(printf '%s\n' "$out" | sed -n "s/^USED$US//p"); digits "$used" || used=0
    V_FREE=$((V_TOTAL - used))
    [ "$V_FREE" -ge 0 ] || V_FREE=0
    [ "$V_TOTAL" -gt 0 ] && V_OK=1
  fi
  meter_write
}
meter_write() {
  local p o m t
  [ "$GATE_OK" = 1 ] && [ -n "$STACKS" ] || return 0
  printf '%s\n' "$STACKS" | while IFS="$US" read -r p o m; do
    [ -n "$o" ] && digits "$m" && [ "$m" -gt 0 ] || continue
    t=$(mktemp "$G/meter/.m.XXXXXX" 2>/dev/null) || continue
    printf '%s\n' "$m" > "$t" && mv -f -- "$t" "$G/meter/$(key "$p")--$(key "$o")" || rm -f -- "$t"
  done
}
measure() { mem_host; docker_read; MEASURED=1; }
MEASURED=0
pct() { [ "${2:-0}" -gt 0 ] && echo $(( ($1 > 0 ? $1 : 0) * 100 / $2 )) || echo 0; }

# reserve_mb — what a new copy of this project's stack is expected to take: this worktree's last measured size,
# else the project's largest, else resource_run_max_pct of the host's total.
reserve_mb() {
  local m="" f v
  [ "$GATE_OK" = 1 ] && f="$G/meter/$(key "$P")--$(key "$O")" && [ -f "$f" ] && [ ! -L "$f" ] && m=$(head -c 32 -- "$f" | tr -cd '0-9')
  if [ -z "$m" ] && [ "$GATE_OK" = 1 ]; then
    for f in "$G/meter/$(key "$P")--"*; do
      [ -f "$f" ] && [ ! -L "$f" ] || continue
      v=$(head -c 32 -- "$f" | tr -cd '0-9'); [ -n "$v" ] && { [ -z "$m" ] || [ "$v" -gt "$m" ]; } && m=$v
    done
  fi
  [ -n "$m" ] && echo "$((10#$m))" || echo $(( H_TOTAL * RUNMAX / 100 ))
}
# mem_fits [reserve MB] — rc 0 fits on the host and in the VM · 1 held (HELD_PCT HELD_WHERE) · 2 unreadable
vm_fits() {
  [ $(( (V_FREE - $1) * 100 )) -ge $(( FLOOR * V_TOTAL )) ] && return 0
  HELD_PCT=$(pct $((V_FREE - $1)) "$V_TOTAL"); HELD_WHERE="docker vm"; return 1
}
mem_fits() {  # uses this invocation's reading when there is one; a polling caller sets MEASURED=0 between tries
  local r=${1:-0}
  [ "$MEASURED" = 1 ] || measure
  [ "$H_OK" = 1 ] || return 2
  if [ $(( (H_FREE - r) * 100 )) -lt $(( FLOOR * H_TOTAL )) ]; then HELD_PCT=$(pct $((H_FREE - r)) "$H_TOTAL"); HELD_WHERE=host; return 1; fi
  if [ "$V_OK" = 1 ]; then vm_fits "$r" || return 1; fi
  return 0
}
held_line() { printf 'HELD: free memory %s%% below the %s%% floor (%s)\n' "$HELD_PCT" "$FLOOR" "$HELD_WHERE"; }
ADVISE_MEM="ADVISE: free memory is unreadable here; the gate does not hold what it cannot measure"

# ── the queue: lock/holder, tickets ───────────────────────────────────────────────────────────────────────────
holder_read() {  # rc 0 → HP HS HPR HW HC HT · 1 no lock · 2 a lock without a readable holder record
  local f="$G/lock/holder" body
  HP=; HS=; HPR=; HW=; HC=; HT=
  [ "$GATE_OK" = 1 ] && [ -d "$G/lock" ] && [ ! -L "$G/lock" ] || return 1
  [ -f "$f" ] && [ ! -L "$f" ] || return 2
  body=$(head -c 4096 -- "$f" 2>/dev/null)
  HP=$(printf '%s\n' "$body" | sed -n 's/^pid=//p' | head -n 1)
  HS=$(printf '%s\n' "$body" | sed -n 's/^start=//p' | head -n 1)
  HPR=$(printf '%s\n' "$body" | sed -n 's/^project=//p' | head -n 1)
  HW=$(printf '%s\n' "$body" | sed -n 's/^worktree=//p' | head -n 1)
  HC=$(printf '%s\n' "$body" | sed -n 's/^cmd=//p' | head -n 1)
  HT=$(printf '%s\n' "$body" | sed -n 's/^token=//p' | head -n 1)
  return 0
}
holder_ident() { if [ -n "$HPR$HW$HC" ]; then printf '%s/%s/%s' "$(clean "$HPR")" "$(clean "$HW")" "$(clean "$HC")"; else printf none; fi; }
# holder_state — 0 no lock · 1 a live holder · 2 a stale lock (STALE_WHY): its pid gone, past resource_hold_max_min,
# or no readable record a minute on
holder_state() {
  local r
  holder_read; r=$?
  [ "$r" = 1 ] && return 0
  if [ "$r" = 2 ]; then old "$G/lock" && { STALE_WHY="it has no holder record"; return 2; }; return 1; fi
  alive "$HP" || { STALE_WHY="its process $HP is gone"; return 2; }
  case "$HS" in ''|*[!0-9]*) STALE_WHY="its holder record is unreadable"; return 2 ;; esac
  [ $(( $(date +%s) - 10#$HS )) -gt $(( HOLDMAX * 60 )) ] && { STALE_WHY="held over $HOLDMAX min"; return 2; }
  return 1
}
# Taking the lock when holder_state judged it stale. The lock is renamed away first (atomic), and its token checked
# against the one judged stale, so a lock someone else took meanwhile is put back, never removed.
clear_lock() {
  local tmp="$G/stale.$$.${RANDOM:-0}" t2
  mv -- "$G/lock" "$tmp" 2>/dev/null || return 1
  t2=$(sed -n 's/^token=//p' "$tmp/holder" 2>/dev/null | head -n 1)
  if [ "$t2" != "$HT" ]; then [ -e "$G/lock" ] || mv -- "$tmp" "$G/lock" 2>/dev/null; [ -e "$tmp" ] && rm -rf -- "$tmp"; return 1; fi
  rm -rf -- "$tmp"
  say "cleared a stale queue holder ($(holder_ident)): $STALE_WHY"
}
next_seq() {
  local i=0 n
  while ! mkdir -- "$G/seq.d" 2>/dev/null; do
    i=$((i + 1)); [ "$i" -gt 400 ] && return 1
    [ $((i % 20)) = 0 ] && old "$G/seq.d" && rmdir -- "$G/seq.d" 2>/dev/null
    sleep 0.05
  done
  n=$( { [ -f "$G/seq" ] && [ ! -L "$G/seq" ] && head -c 32 -- "$G/seq"; } 2>/dev/null | tr -cd '0-9')
  n=$(( 10#${n:-0} % 9999999999 + 1 ))
  printf '%s\n' "$n" > "$G/seq.d/next" 2>/dev/null && mv -f -- "$G/seq.d/next" "$G/seq"
  rm -rf -- "$G/seq.d"
  printf '%010d' "$n"
}
ticket_take() {
  local s
  s=$(next_seq) || return 1
  TICKET="$G/queue/$s.$$"
  ( set -C; printf 'project=%s\nworktree=%s\ncmd=%s\n' "$P" "$O" "$CMDS" > "$TICKET" ) 2>/dev/null || { TICKET=""; return 1; }
}
# queue_scan [prune] — QN live tickets, QPOS this run's 1-based place among them (0 without a ticket); with
# prune, an orphan ticket is removed and reported. Orphan: its pid is gone, OR it missed its heartbeat — every
# waiter touches its ticket each poll (POLL is capped at 20 s), so a ticket untouched for over a minute belongs
# to a waiter that was SIGKILLed, even when an unrelated process has since reused its pid.
queue_scan() {
  local f b why LC_ALL=C LC_COLLATE=C
  QN=0; QPOS=0
  [ "$GATE_OK" = 1 ] || return 0
  for f in "$G"/queue/[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9].[0-9]*; do
    [ -e "$f" ] || [ -L "$f" ] || continue
    b=${f##*/}; why=""
    if [ "$f" != "${TICKET:-}" ]; then
      if ! alive "${b#*.}"; then why="its process is gone"; elif old "$f"; then why="it missed its heartbeat for over a minute"; fi
    fi
    if [ -n "$why" ]; then
      [ -n "${1:-}" ] && { rm -f -- "$f"; say "removed an orphan queue ticket ($b): $why"; }
      continue
    fi
    QN=$((QN + 1)); [ "$f" = "${TICKET:-}" ] && QPOS=$QN
  done
}
lock_take() {  # mkdir the lock and write its holder record
  local t
  mkdir -- "$G/lock" 2>/dev/null || return 1
  TOKEN=$(od -An -N12 -tx1 /dev/urandom 2>/dev/null | tr -d ' \n'); [ -n "$TOKEN" ] || TOKEN="$$.$(date +%s).${RANDOM:-0}"
  printf 'pid=%s\nstart=%s\nproject=%s\nworktree=%s\ncmd=%s\ntoken=%s\n' "$$" "$(date +%s)" "$P" "$O" "$CMDS" "$TOKEN" > "$G/lock/.holder" \
    && mv -f -- "$G/lock/.holder" "$G/lock/holder" || { rm -rf -- "$G/lock"; return 1; }
  HAVE_LOCK=1
}
lock_release() {
  [ "$HAVE_LOCK" = 1 ] || return 0
  HAVE_LOCK=0
  holder_read && [ "$HT" = "$TOKEN" ] && rm -rf -- "$G/lock"
}

# ── stack slots ───────────────────────────────────────────────────────────────────────────────────────────────
slot_read() {  # slot_read <n> — SP SC SO SS; rc 1 no slot · 2 a slot without a readable record
  local d="$G/stacks/$1" body
  SP=; SC=; SO=; SS=
  [ -d "$d" ] && [ ! -L "$d" ] || return 1
  [ -f "$d/holder" ] && [ ! -L "$d/holder" ] || return 2
  body=$(head -c 4096 -- "$d/holder" 2>/dev/null)
  SP=$(printf '%s\n' "$body" | sed -n 's/^project=//p' | head -n 1)
  SC=$(printf '%s\n' "$body" | sed -n 's/^checkout=//p' | head -n 1)
  SO=$(printf '%s\n' "$body" | sed -n 's/^owner=//p' | head -n 1)
  SS=$(printf '%s\n' "$body" | sed -n 's/^start=//p' | head -n 1)
}
# slot_stale <n> — rc 0 when no running container carries the slot's checkout + owner labels (docker must answer;
# docker missing or unreachable = cannot tell = not stale), or the slot has had no record for a minute. A YOUNG
# slot is never stale: one claimed under SLOT_GRACE_S ago (its containers may still be starting), or one whose
# project + owner is the live run-lock holder's (its own `up -d` is still running — a pull can take minutes).
SLOT_GRACE_S=120
slot_stale() {
  local r ids
  slot_read "$1"; r=$?
  [ "$r" = 1 ] && return 1
  [ "$r" = 2 ] && { old "$G/stacks/$1"; return; }
  digits "$SS" && [ $(( $(date +%s) - 10#$SS )) -lt "$SLOT_GRACE_S" ] && return 1
  if holder_read && alive "$HP" && [ "$HPR" = "$SP" ] && [ "$HW" = "$SO" ]; then slot_read "$1"; return 1; fi
  slot_read "$1" || return 1   # holder_read is done: SP SC SO SS are re-read as judged
  command -v "$DK" >/dev/null 2>&1 || return 1
  ids=$(dk ps -q --filter "label=marvin.checkout=$SC" --filter "label=marvin.owner=$SO") || return 1
  [ -z "$ids" ]
}
# slot_clear <n> — the slot slot_stale just judged (SC SO SS): renamed away first, then its record compared with the
# judged one; a slot re-claimed meanwhile is put back, never removed (as clear_lock does for the run lock)
slot_clear() {
  local tmp="$G/stale.$$.s$1" body
  mv -- "$G/stacks/$1" "$tmp" 2>/dev/null || return 1
  body=$( { [ -f "$tmp/holder" ] && [ ! -L "$tmp/holder" ] && head -c 4096 -- "$tmp/holder"; } 2>/dev/null)
  if [ "$(printf '%s\n' "$body" | sed -n 's/^checkout=//p' | head -n 1)" != "$SC" ] \
     || [ "$(printf '%s\n' "$body" | sed -n 's/^owner=//p' | head -n 1)" != "$SO" ] \
     || [ "$(printf '%s\n' "$body" | sed -n 's/^start=//p' | head -n 1)" != "$SS" ]; then
    [ -e "$G/stacks/$1" ] || mv -- "$tmp" "$G/stacks/$1" 2>/dev/null; [ -e "$tmp" ] && rm -rf -- "$tmp"; return 1
  fi
  rm -rf -- "$tmp"
  say "stack slot $1 ($(clean "$SP")/$(clean "$SO")) has no running labelled container: cleared"
}
# slot_find — MYSLOT (this worktree's slot) or FREESLOT (a free one, stale ones cleared) or SLOTHELD (the first
# holder's ident); rc 0 when this run can go ahead
slot_find() {
  local n
  MYSLOT=""; FREESLOT=""; SLOTHELD=""
  for n in 1 2 3; do slot_read "$n" && [ "$SC" = "$C" ] && [ "$SO" = "$O" ] && { MYSLOT=$n; return 0; }; done
  for n in 1 2 3; do
    [ "$n" -le "$SLOTS" ] || break
    if [ -d "$G/stacks/$n" ] || [ -L "$G/stacks/$n" ]; then
      slot_stale "$n" && slot_clear "$n"
    fi
    if [ ! -e "$G/stacks/$n" ] && [ ! -L "$G/stacks/$n" ]; then FREESLOT=$n; return 0; fi
    [ -n "$SLOTHELD" ] || { slot_read "$n"; SLOTHELD="$(clean "$SP")/$(clean "$SO")/stack slot $n"; }
  done
  return 1
}
slot_claim() {  # slot_claim <n>
  mkdir -- "$G/stacks/$1" 2>/dev/null || return 1
  printf 'project=%s\ncheckout=%s\nowner=%s\nstart=%s\n' "$P" "$C" "$O" "$(date +%s)" > "$G/stacks/$1/.holder" \
    && mv -f -- "$G/stacks/$1/.holder" "$G/stacks/$1/holder" || { rm -rf -- "$G/stacks/$1"; return 1; }
  NEWSLOT=$1
}
slot_release_mine() {
  local n
  for n in 1 2 3; do
    slot_read "$n" && [ "$SC" = "$C" ] && [ "$SO" = "$O" ] || continue
    rm -rf -- "$G/stacks/$n" && say "released stack slot $n ($P/$O)"
  done
}

# classify <argv…> — detached (a docker start with -d/--detach) · teardown (compose down, docker rm|stop) · plain.
# Leading VAR=value words and the wrappers sudo env command nohup nice time are skipped.
classify() {
  local w prev="" sub="" sub2="" comp=0 det=0
  while [ $# -gt 0 ]; do case "$1" in -*) break ;; *=*) shift ;; sudo|env|command|nohup|nice|time) shift ;; *) break ;; esac; done
  [ $# -gt 0 ] || { echo plain; return; }
  case "${1##*/}" in docker-compose) comp=1 ;; docker) ;; *) echo plain; return ;; esac
  shift
  for w in "$@"; do
    if [ -z "$sub" ]; then
      case "$prev" in -c|--context|-H|--host|--config|-l|--log-level|-f|--file|-p|--project-name|--profile|--env-file|--project-directory|--ansi|--progress|--parallel) prev=""; continue ;; esac
      case "$w" in
        -*) prev=$w; continue ;;
        compose) [ "$comp" = 0 ] && { comp=1; continue; } ;;
        container) [ "$comp" = 0 ] && [ -z "$sub2" ] && { sub2=container; continue; } ;;
      esac
      sub=$w; continue
    fi
    case "$w" in --detach|--detach=true|-[A-Za-z]*) case "$w" in --detach*) det=1 ;; -*d*) det=1 ;; esac ;; esac
  done
  if [ "$comp" = 1 ]; then
    case "$sub" in up) [ "$det" = 1 ] && { echo detached; return; } ;; down) echo teardown; return ;; esac
  else
    case "$sub" in run) [ "$det" = 1 ] && { echo detached; return; } ;; rm|stop) echo teardown; return ;; esac
  fi
  echo plain
}

# ── the snapshot for the panels ───────────────────────────────────────────────────────────────────────────────
snapshot() {
  local now j h n p o m tmp first r
  [ -n "$COMMON" ] && [ -d "$COMMON" ] && [ ! -L "$COMMON/marvin-resource.json" ] || return 0
  [ "$MEASURED" = 1 ] || measure
  now=$(date +%s)
  j="{\"v\":1,\"updated\":$((now * 1000)),\"floor_pct\":$FLOOR,\"run_max_pct\":$RUNMAX,"
  j="$j\"host\":{\"total_mb\":$H_TOTAL,\"free_mb\":$H_FREE,\"free_pct\":$(pct "$H_FREE" "$H_TOTAL")},"
  if [ "$V_OK" = 1 ]; then j="$j\"vm\":{\"total_mb\":$V_TOTAL,\"free_mb\":$V_FREE,\"free_pct\":$(pct "$V_FREE" "$V_TOTAL")},"; else j="$j\"vm\":null,"; fi
  h=null
  holder_state; r=$?
  if [ "$r" = 1 ] && [ -n "$HP" ]; then
    h="{\"project\":$(js "$HPR"),\"worktree\":$(js "$HW"),\"cmd\":$(js "$HC"),\"since\":$(( now - 10#${HS:-$now} ))}"
  fi
  queue_scan
  j="$j\"queue\":{\"holder\":$h,\"waiters\":$QN},\"slots\":$SLOTS,\"stacks\":["
  first=1
  for n in 1 2 3; do
    slot_read "$n" || continue
    case "$SS" in ''|*[!0-9]*) SS=$now ;; esac
    [ "$first" = 1 ] || j="$j,"; first=0
    j="$j{\"project\":$(js "$SP"),\"owner\":$(js "$SO"),\"since\":$(( now - 10#$SS ))}"
  done
  j="$j],\"worktrees\":["; first=1
  if [ -n "$STACKS" ]; then
    while IFS="$US" read -r p o m; do
      [ -n "$o" ] && digits "$m" || continue
      [ "$first" = 1 ] || j="$j,"; first=0
      j="$j{\"project\":$(js "$p"),\"owner\":$(js "$o"),\"mb\":$m,\"pct\":$(pct "$m" "$H_TOTAL"),\"over\":$(over "$m")}"
    done <<EOF
$STACKS
EOF
  fi
  j="$j]}"
  tmp=$(mktemp "$COMMON/marvin-resource.json.XXXXXX" 2>/dev/null) || return 0
  printf '%s\n' "$j" > "$tmp" && mv -f -- "$tmp" "$COMMON/marvin-resource.json" || rm -f -- "$tmp"
}
over() { [ "$H_TOTAL" -gt 0 ] && [ $(( $1 * 100 )) -gt $(( RUNMAX * H_TOTAL )) ] && echo true || echo false; }

# ── subcommands ───────────────────────────────────────────────────────────────────────────────────────────────
TICKET=""; HAVE_LOCK=0; TOKEN=""; NEWSLOT=""; RAN=0
on_exit() {
  [ -n "$TICKET" ] && rm -f -- "$TICKET"
  [ -n "$NEWSLOT" ] && [ "$RAN" = 0 ] && rm -rf -- "$G/stacks/$NEWSLOT"
  lock_release
}
queued_out() {  # queued_out <position> <holder ident>
  printf 'QUEUED: position %s, holder %s\n' "$1" "$2" >&2
  snapshot; exit 75
}

cmd_run() {
  local wait=540 kind rc lastpos="" note="" start=$SECONDS r reserve=0
  while [ $# -gt 0 ]; do
    case "$1" in
      --wait) [ $# -ge 2 ] && printf '%s' "$2" | grep -Eq '^[0-9]{1,6}$' || die 2 "$USAGE"; wait=$((10#$2)); shift 2 ;;
      --) shift; break ;;
      *) die 2 "$USAGE" ;;
    esac
  done
  [ $# -gt 0 ] || die 2 "$USAGE"
  CMDS=$(clean "$*"); CMDS=$(printf '%.120s' "$CMDS")
  if [ "$GATE_OK" != 1 ]; then
    printf 'ADVISE: the resource gate cannot use its state dir here (%s); this command runs ungated\n' "$STATE_WHY" >&2
    snapshot; "$@"; exit $?
  fi
  # nested: run under the live holder's own token
  if [ -n "${MARVIN_GATE_TOKEN:-}" ] && holder_read && [ "$HT" = "$MARVIN_GATE_TOKEN" ] && alive "$HP"; then
    snapshot; "$@"; exit $?
  fi
  kind=$(classify "$@")
  if [ "$kind" = teardown ]; then   # frees memory: never queued
    "$@"; rc=$?
    [ "$rc" = 0 ] && slot_release_mine
    snapshot; exit "$rc"
  fi
  trap on_exit EXIT; trap 'exit 130' INT; trap 'exit 143' TERM; trap 'exit 129' HUP
  while :; do
    if [ "$kind" = detached ] && ! slot_find; then   # wait for a stack slot outside the queue
      [ $((SECONDS - start)) -ge "$wait" ] && queued_out 1 "$SLOTHELD"
      [ "$note" = stack ] || { say "waiting for a stack slot — held by $SLOTHELD"; note=stack; }
      sleep "$POLL"; continue
    fi
    [ -n "$TICKET" ] || ticket_take || { holder_read; queued_out 1 "$(holder_ident)"; }
    queue_scan prune
    [ "$QPOS" = 0 ] && { TICKET=""; continue; }   # our ticket vanished: take a new one
    if [ "$QPOS" = 1 ]; then
      holder_state; r=$?
      [ "$r" = 2 ] && clear_lock
      if lock_take; then
        rm -f -- "$TICKET"; TICKET=""
        if [ "$kind" != detached ]; then break; fi
        if slot_find; then break; fi   # under the lock: nobody else assigns a slot now
        lock_release; continue
      fi
    fi
    if [ "$QPOS" != "$lastpos" ]; then
      holder_read; say "queued — position $QPOS, holder $(holder_ident)"; lastpos=$QPOS
    fi
    if [ $((SECONDS - start)) -ge "$wait" ]; then holder_read; queued_out "$QPOS" "$(holder_ident)"; fi
    touch -- "$TICKET" 2>/dev/null   # the heartbeat queue_scan judges orphans by
    sleep "$POLL"
  done
  # holding the run slot: wait for free memory (a new stack reserves its expected size first)
  [ "$kind" = detached ] && [ -z "$MYSLOT" ] && { measure; reserve=$(reserve_mb); }
  note=""
  while :; do
    mem_fits "$reserve"; r=$?
    [ "$r" = 0 ] && break
    if [ "$r" = 2 ]; then printf '%s\n' "$ADVISE_MEM" >&2; break; fi
    if [ $((SECONDS - start)) -ge "$wait" ]; then held_line >&2; lock_release; snapshot; exit 75; fi
    [ -n "$note" ] || { say "holding the queue slot until free memory reaches the ${FLOOR}% floor ($HELD_WHERE at ${HELD_PCT}%)"; note=1; }
    MEASURED=0; sleep "$POLL"
  done
  [ "$kind" = detached ] && [ -n "$FREESLOT" ] && { slot_claim "$FREESLOT" || say "could not record stack slot $FREESLOT"; }
  snapshot
  export MARVIN_GATE_TOKEN="$TOKEN"
  RAN=1; "$@"; rc=$?
  [ "$rc" != 0 ] && [ -n "$NEWSLOT" ] && rm -rf -- "$G/stacks/$NEWSLOT"   # the start failed: its slot goes back
  lock_release; MEASURED=0; snapshot
  exit "$rc"
}

cmd_check() {
  local nw=0 m p o rc=0 r reserve=0
  while [ $# -gt 0 ]; do case "$1" in --new-worktree) nw=1; shift ;; *) die 2 "$USAGE" ;; esac; done
  measure
  if [ -n "$STACKS" ] && [ "$H_OK" = 1 ]; then
    while IFS="$US" read -r p o m; do
      [ -n "$o" ] && digits "$m" && [ "$(over "$m")" = true ] && printf 'OVER: %s/%s at %s%% of memory (budget %s%%)\n' "$p" "$o" "$(pct "$m" "$H_TOTAL")" "$RUNMAX"
    done <<EOF
$STACKS
EOF
  fi
  if [ "$GATE_OK" != 1 ]; then
    printf 'ADVISE: the resource gate cannot use its state dir here (%s); the queue is not checked\n' "$STATE_WHY"
  elif [ "$nw" = 0 ]; then
    holder_state; r=$?
    if [ "$r" = 1 ] && [ -n "$HP" ] && [ "${MARVIN_GATE_TOKEN:-}" = "$HT" ]; then r=0; fi   # our own holder
    queue_scan
    if [ "$r" = 1 ] || [ "$QN" -gt 0 ]; then
      if [ "$r" = 1 ] && [ -n "$HP" ]; then p=$(holder_ident); else p=none; fi
      printf 'QUEUED: position %s, holder %s\n' "$((QN + 1))" "$p"; snapshot; exit 75
    fi
  fi
  [ "$nw" = 1 ] && [ "$H_OK" = 1 ] && reserve=$(reserve_mb)
  mem_fits "$reserve"; r=$?
  case "$r" in 1) held_line; rc=75 ;; 2) printf '%s\n' "$ADVISE_MEM" ;; esac
  snapshot; exit "$rc"
}

cmd_status() {
  local r now n p o m vm
  [ $# = 0 ] || die 2 "$USAGE"
  measure; now=$(date +%s)
  if [ "$GATE_OK" != 1 ]; then printf 'queue: unavailable (%s)\n' "$STATE_WHY"
  else
    holder_state; r=$?; queue_scan
    if [ "$r" = 1 ] && [ -n "$HP" ]; then printf 'queue: holder %s since %ss, waiters %s\n' "$(holder_ident)" "$(( now - 10#${HS:-$now} ))" "$QN"
    elif [ "$QN" -gt 0 ]; then printf 'queue: free, waiters %s\n' "$QN"
    else echo "queue: free"; fi
  fi
  if [ "$V_OK" = 1 ]; then vm="docker vm $V_FREE/$V_TOTAL MB ($(pct "$V_FREE" "$V_TOTAL")%)"; else vm="docker vm absent"; fi
  if [ "$H_OK" = 1 ]; then printf 'memory: host %s/%s MB (%s%%), %s\n' "$H_FREE" "$H_TOTAL" "$(pct "$H_FREE" "$H_TOTAL")" "$vm"
  else printf 'memory: host unreadable, %s\n' "$vm"; fi
  for n in 1 2 3; do
    [ "$GATE_OK" = 1 ] && slot_read "$n" || continue
    case "$SS" in ''|*[!0-9]*) SS=$now ;; esac
    printf 'stack: %s %s/%s since %ss\n' "$n" "$(clean "$SP")" "$(clean "$SO")" "$(( now - 10#$SS ))"
  done
  if [ -n "$STACKS" ]; then
    while IFS="$US" read -r p o m; do
      [ -n "$o" ] && digits "$m" || continue
      printf 'worktree: %s/%s %s MB %s%%%s\n' "$p" "$o" "$m" "$(pct "$m" "$H_TOTAL")" "$( [ "$(over "$m")" = true ] && echo ' OVER')"
    done <<EOF
$STACKS
EOF
  fi
  snapshot; exit 0
}

SUB=${1:-}; [ $# -gt 0 ] && shift
case "$SUB" in
  run)    cmd_run "$@" ;;
  check)  cmd_check "$@" ;;
  status) cmd_status "$@" ;;
  # hook — the PreToolUse (Bash) entry: added by AOS-388, on this file's settings, identity and queue readers
  *)      die 2 "$USAGE" ;;
esac
