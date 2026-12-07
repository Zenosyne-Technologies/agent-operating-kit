#!/usr/bin/env bash
# marvin-resource-gate.sh — the machine-wide resource gate (AOS-387, v0.50.0). Rules: .marvin/agents/resource-gate.md
#
#   marvin-resource-gate.sh run [--wait <s>] -- <cmd…>   wait in the machine-wide FIFO queue, check free RAM, run, release
#   marvin-resource-gate.sh check [--new-worktree]       0 when a heavy run (or a new worktree) fits now, else 75
#   marvin-resource-gate.sh status                       the queue, free memory, stack slots, per-worktree meter (DATA)
#   marvin-resource-gate.sh hook                         the PreToolUse (Bash) hook: holds a heavy command run outside the queue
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
# Exit 2: usage, or the hook library missing (hook: always 0, silent on any doubt).
# State: $MARVIN_GATE_DIR (default ~/.marvin/resource-gate/, 0700, never followed through a symlink): lock/holder,
#   queue/<10-digit seq>.<pid>, seq + seq.d/, stacks/<n>/holder, meter/<project>--<owner> (last measured MB).
# Snapshot: <git-common-dir>/marvin-resource.json ("v":1, atomic) on every run, check and status inside git.
# Seams: MARVIN_GATE_DIR MARVIN_GATE_DOCKER MARVIN_GATE_VMSTAT MARVIN_GATE_SYSCTL MARVIN_GATE_MEMINFO MARVIN_GATE_OS
#   MARVIN_GATE_POLL_S MARVIN_GATE_DK_S (each docker call's bound, 1–99 s, default 8) MARVIN_GATE_BOUND (timeout |
#   gtimeout | shell: how that bound is kept). Settings (PROJECT-INFO frontmatter of CLAUDE_PROJECT_DIR, else the git
#   top level, else $PWD; out of range = default): resource_free_min_pct 5–50 (15), resource_run_max_pct 1–50 (10),
#   resource_hold_max_min 10–600 (120), resource_stack_slots 1–3 (1).
# What crosses projects: a holder record keeps only its command's leading words (cmd_words), the names in it and
#   in Docker's marvin.* labels are cut to 64 of [A-Za-z0-9._-] (lbl) — never an argument, a quoted text or a
#   secret pattern of lib/secret-patterns.txt reaches another project's output or snapshot.
set -u

SELF_DIR=$(cd "$(dirname "$0")" 2>/dev/null && pwd)
LIB="$SELF_DIR/lib/marvin-hook-lib.sh"
[ -f "$LIB" ] || { [ "${1:-}" = hook ] && exit 0; printf 'marvin-resource-gate: hook library missing: %s\n' "$LIB" >&2; exit 2; }
# shellcheck source=lib/marvin-hook-lib.sh
. "$LIB"

ME=marvin-resource-gate
USAGE="usage: marvin-resource-gate.sh run [--wait <s>] -- <cmd…> | check [--new-worktree] | status | hook"
say() { printf '%s: %s\n' "$ME" "$1" >&2; }
die() { printf '%s: %s\n' "$ME" "$2" >&2; exit "$1"; }
clean() { printf '%s' "$1" | LC_ALL=C tr -d '\000-\037\177'; }            # control characters dropped
# The UTF-8 forms the progress mod refuses (its UNSAFE check would blank the whole RAM column): the bidi
# embeddings and overrides U+202A–U+202E, the isolates U+2066–U+2069 and the C1 controls U+0080–U+009F. Removed
# until none is left, so bytes a removal joins cannot form a new one.
UNSAFE_SED=":a
s/$(printf '\342\200')[$(printf '\252-\256')]//g
s/$(printf '\342\201')[$(printf '\246-\251')]//g
s/$(printf '\302')[$(printf '\200-\237')]//g
ta"
# js <text> — a JSON string literal: control characters, the forms above, \ and " handled; byte-wise (LC_ALL=C),
# so a multibyte character a %.Ns cut split cannot make sed fail
js() { printf '"%s"' "$(clean "$1" | LC_ALL=C sed "$UNSAFE_SED" | LC_ALL=C sed 's/\\/\\\\/g; s/"/\\"/g')"; }
# lbl <name> — a project, worktree or label name as other projects may see it: 64 of [A-Za-z0-9._-] at most,
# every other byte an underscore, empty as "-"
lbl() { local v; v=$(printf '%.64s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_'); printf '%s' "${v:--}"; }
PATS="$SELF_DIR/lib/secret-patterns.txt"
# secret_hit <text> — rc 0 when a pattern of lib/secret-patterns.txt matches; 2 when the list cannot be read
secret_hit() {
  local line re r n=0 tab
  tab=$(printf '\t')
  [ -f "$PATS" ] && [ -r "$PATS" ] || return 2
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line%$'\r'}   # a CRLF checkout must not end every pattern in a CR (AOS-429)
    case "$line" in ''|'#'*) continue ;; esac
    re=${line#*"$tab"}; [ "$re" = "$line" ] && continue
    n=$((n + 1))
    printf '%s\n' "$1" | LC_ALL=C grep -Eq -e "$re" 2>/dev/null; r=$?
    [ "$r" = 0 ] && return 0
    [ "$r" = 1 ] || return 2
  done < "$PATS"
  [ "$n" -gt 0 ] || return 2
  return 1
}
# cmd_words <argv…> — all a holder record keeps of its command, so all another project ever sees of it: the
# program's base name (a word with an @ reads [redacted]; a : becomes _) and, when the word right after it is a
# plain word (a letter or digit, then up to 31 of A-Za-z0-9._:-), that word — an option there ends the record — never an argument, a path or a quoted text. Leading VAR=value words and options, the
# wrappers sudo doas env command nohup nice time exec and a nested gate prefix (… marvin-resource-gate.sh … --)
# are dropped. A result a secret pattern matches reads [redacted]; with the pattern list unreadable, only the
# program's name is kept.
cmd_words() {
  local p s="" r LC_ALL=C
  while [ $# -gt 0 ]; do
    case "$1" in [A-Za-z_]*=*|-*) shift; continue ;; esac
    case "${1##*/}" in
      sudo|doas|env|command|nohup|nice|time|exec) shift; continue ;;
      bash|sh) if [ $# -ge 2 ] && [ "${2##*/}" = marvin-resource-gate.sh ]; then shift; continue; fi ;;
      marvin-resource-gate.sh) shift; while [ $# -gt 0 ] && [ "$1" != -- ]; do shift; done; [ $# -gt 0 ] && shift; continue ;;
    esac
    break
  done
  [ $# -gt 0 ] || { printf 'none'; return; }
  case "$1" in *@*) printf '[redacted]'; return ;; esac   # user:pass@host is never a program name
  p=$(printf '%.32s' "${1##*/}" | tr -c 'A-Za-z0-9._-' '_'); shift
  # the second word counts only when it is the word right after the program: past an option, a value
  # (`curl -u admin:hunter2`, `redis-cli -a pw`) would read as the subcommand
  if [ $# -gt 0 ] && [ "${#1}" -le 32 ]; then
    case "$1" in ''|[!A-Za-z0-9]*|*[!A-Za-z0-9._:-]*) ;; *) s=" $1" ;; esac
  fi
  secret_hit "$p$s"; r=$?
  case "$r" in 0) printf '[redacted]' ;; 1) printf '%s' "$p$s" ;; *) printf '%s' "$p" ;; esac
}
# safe_cmd <recorded cmd> — a holder record's cmd= as written by any gate version: its words through cmd_words
safe_cmd() {
  [ "$1" = '[redacted]' ] && { printf '%s' "$1"; return; }
  local IFS=' '
  set -f; set -- $(printf '%.512s' "$1" | LC_ALL=C tr -d '\000-\037\177'); set +f
  cmd_words "$@"
}
alive() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; kill -0 "$1" 2>/dev/null || ps -p "$1" >/dev/null 2>&1; }
old() { [ -n "$(find "$1" -maxdepth 0 -mmin +1 2>/dev/null)" ]; }            # older than a minute
# uint <value> <max digits> — the whole value is 1..max digits. A case pattern, never a line-based grep: a value
# with a newline (`1<NL>+x[$(cmd)]`) passes grep's first line, and $(( 10#… )) would run its substitution
uint() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; [ "${#1}" -le "$2" ]; }
int_in() {  # int_in <value> <lo> <hi> <default>
  if uint "$1" 4 && [ "$((10#$1))" -ge "$2" ] && [ "$((10#$1))" -le "$3" ]; then echo "$((10#$1))"; else echo "$4"; fi
}
US=$(printf '\037')                                                         # the STACKS field separator
digits() { case "${1:-}" in ''|*[!0-9]*) return 1 ;; esac; [ "${#1}" -le 12 ]; }   # a bounded unsigned integer
key() { printf '%s' "$1" | LC_ALL=C tr -c 'A-Za-z0-9._-' '_'; }             # a safe file-name part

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

# ── hook — the PreToolUse (Bash) entry (AOS-388) ─────────────────────────────────────────────────────────────
# Holds a heavy command run outside the queue, in a Marvin project (a .marvin dir at mh_root), for the orchestrator
# and every sub-agent alike. resource_gate (PROJECT-INFO frontmatter): block → deny · advise → additionalContext ·
# off → silent; absent, empty or unknown = block. Dispatched before the identity block: the hook reads only its
# input, the frontmatter and (for a held command) the state dir — never docker, vm_stat, sysctl or the queue.
# Parsing: the command's first 64 KiB through lib/marvin-shell-split.awk (the Docker lint's splitter): per simple
# command, the leading word after VAR=value assignments, redirections, the keywords { } ! if then else elif do
# while until and the wrappers sudo doas env command builtin exec time nohup nice timeout stdbuf xargs (with
# their options). A heredoc body is data (skipped) unless the line that opens it runs a shell, eval, xargs or
# source; a shell's -c or +c text or here-string, eval's words and every $( … ) or ` … ` inside a quoted word are
# parsed again as commands, three levels deep (32 texts at most). Heavy: a default form (dflt below — docker
# compose|docker-compose … up|run|build, docker run|build, docker container run, docker image|buildx|builder build,
# npm|pnpm|yarn|bun test (and run test), pytest, python -m pytest, phpunit, pest, go|cargo test, mvn|gradle(w)
# … test, php artisan test) or a resource_heavy_cmds prefix, unless a resource_light_cmds prefix matches (light
# wins); a prefix matches the leading words whole (its first word against the leading word's last path segment
# unless it holds a /). Gated: a simple command led by marvin-resource-gate.sh (any path, optionally after
# bash/sh) — only that one; the gate runs its own argv.
# Known limits: a command built at run time ($CMD, aliases, functions, a script file, env -S, $'…' quoting), a
# runner the defaults do not name (make, npx, jest, vitest, watch — resource_heavy_cmds adds them), a 4th nesting
# level and a heredoc opener inside a quoted string are not seen; a look-alike marvin-resource-gate.sh counts as
# gated (this is a resource guard, not a security boundary — the persona scope checks the gate's argv).
# State dir unwritable (state_init): advise for that session; the line saying so once per session_id (a flag
# file in ${TMPDIR:-/tmp}). Output: constant text plus this script's own absolute path — never the command.
IFS= read -r -d '' HG_HDOC <<'AWK' || true
function opens(s,   i, m, j, d, dash, qc) {
  nd = 0; m = length(s)
  for (i = 1; i < m; i++) {
    if (substr(s, i, 2) != "<<") continue
    if (substr(s, i + 2, 1) == "<") { i += 2; continue }
    j = i + 2; dash = 0
    if (substr(s, j, 1) == "-") { dash = 1; j++ }
    while (substr(s, j, 1) == " " || substr(s, j, 1) == "\t") j++
    qc = substr(s, j, 1); if (qc == "'" || qc == "\"" || qc == "\\") j++
    d = ""; while (j <= m && substr(s, j, 1) ~ /[A-Za-z0-9_.-]/) { d = d substr(s, j, 1); j++ }
    if (d == "") continue
    nd++; DL[nd] = d; DS[nd] = dash; i = j - 1 }
}
{ X[++n] = $0 }
END {
  for (i = 1; i <= n; i++) {
    print X[i]; opens(X[i]); if (!nd) continue
    j = i
    for (k = 1; k <= nd; k++) {
      for (j = j + 1; j <= n; j++) { t = X[j]; if (DS[k]) sub(/^\t+/, "", t); if (t == DL[k]) break }
      if (j > n) break }
    if (j > n) continue   # a body without its terminator: read on as commands
    if (X[i] ~ /(^|[^A-Za-z0-9_.\/-])(bash|sh|zsh|dash|ksh|eval|xargs|source)([^A-Za-z0-9_.-]|$)/) continue
    i = j }               # data: the bodies and their terminators skipped
}
AWK
IFS= read -r -d '' HG_AWK <<'AWK' || true
BEGIN { LIGHT = ENVIRON["HG_LIGHT"]; HEAVY = ENVIRON["HG_HEAVY"] }
function rec(t) { gsub(/\n/, "\036", t); print "T\t" t }   # a command text to parse again
function subs(t,   u, k, d, j, c, n) {   # every $( … ) and ` … ` left inside one word
  u = t
  while ((k = index(t, "$(")) > 0) {
    t = substr(t, k + 2); d = 1; n = length(t)
    for (j = 1; j <= n && d > 0; j++) { c = substr(t, j, 1); if (c == "(") d++; else if (c == ")") d-- }
    rec(substr(t, 1, d > 0 ? n : j - 2)); t = substr(t, j) }
  while ((k = index(u, "`")) > 0) {
    u = substr(u, k + 1); j = index(u, "`")
    if (!j) { rec(u); break }
    rec(substr(u, 1, j - 1)); u = substr(u, j + 1) }
}
function opt(wr, f) {   # a wrapper option that takes the next word
  if (wr == "sudo" || wr == "doas") return f ~ /^-[ughpCDrtUT]$/
  if (wr == "env") return f ~ /^-[uCSP]$/
  if (wr == "nice") return f == "-n"
  if (wr == "time") return f ~ /^-[fo]$/
  if (wr == "exec") return f == "-a"
  if (wr == "timeout") return f ~ /^-[sk]$/
  if (wr == "stdbuf") return f ~ /^-[ioe]$/
  if (wr == "xargs") return f ~ /^-[IELnPsda]$/
  return 0 }
function nonopt(k, e) {   # the next word that is neither an option nor a redirection
  while (k <= e && (tok[k] ~ /^[-+]/ || isredir(tok[k]))) { if (bare(tok[k])) k++; k++ }
  return k }
function pmatch(k, e, list,   n, P, i, m, W, j) {
  n = split(list, P, "\n")
  for (i = 1; i <= n; i++) {
    m = split(P[i], W, " ")
    if (m == 0 || k + m - 1 > e) continue
    if ((index(W[1], "/") ? tok[k] : base(tok[k])) != W[1]) continue
    for (j = 2; j <= m; j++) if (tok[k + j - 1] != W[j]) break
    if (j > m) return 1 }
  return 0 }
function compose(s, e,   k, t) {
  for (k = s; k <= e; k++) {
    t = tok[k]
    if (isredir(t)) { if (bare(t)) k++; continue }
    if (t ~ /^(-f|--file|-p|--project-name|--profile|--env-file|--project-directory|--ansi|--progress|--parallel)$/) { k++; continue }
    if (t ~ /^-/) continue
    break }
  return k <= e && (tok[k] == "up" || tok[k] == "run" || tok[k] == "build") }
function unk(a, z,   i) {   # an option before word z whose argument this parser cannot know
  for (i = a; i < z; i++) if (tok[i] ~ /^-[^=]*$/ && !isredir(tok[i])) return 1
  return 0 }
function later(a, e,   i) { for (i = a; i <= e; i++) if (tok[i] == "test") return 1; return 0 }
function dflt(k, e,   b, j, w) {   # the default heavy forms; a recognised tool whose form will not parse is held
  b = base(tok[k])
  if (b ~ /^(pytest|py\.test|phpunit|pest)$/) return 1
  if (b ~ /^python[0-9.]*$/) {   # -m pytest anywhere: the option words before it may take arguments
    for (j = k + 1; j <= e; j++) {   # every word, not only the leading options
      if (tok[j] ~ /^-[A-Za-z]*m$/ && tok[j + 1] ~ /^(pytest|py\.test)$/) return 1
      if (tok[j] ~ /^-[A-Za-z]*m(pytest|py\.test)$/) return 1 }
    return 0 }
  if (b ~ /^(npm|pnpm|yarn|bun)$/) {
    for (j = k + 1; j <= e; j++) {
      w = tok[j]
      if (w ~ /^(--prefix|--filter|-F|-C|--dir|--cwd|-w|--workspace)$/) { j++; continue }
      if (w ~ /^-/ || isredir(w)) continue
      if (w == "workspace" && b == "yarn") { j++; continue }
      break }
    if (j > e) return 0
    w = tok[j]
    if (w == "test" || ((b == "npm" || b == "pnpm") && (w == "t" || w == "tst"))) return 1
    if (w == "run" || w == "run-script") { j = nonopt(j + 1, e); return j <= e && tok[j] == "test" }
    return unk(k + 1, j) && later(j + 1, e) }
  if (b == "go" || b == "cargo") {
    j = nonopt(k + 1, e); if (j > e) return 0
    return tok[j] == "test" || (unk(k + 1, j) && later(j + 1, e)) }
  if (b ~ /^(mvn|mvnw|gradle|gradlew)$/) { for (j = k + 1; j <= e; j++) if (tok[j] == "test") return 1; return 0 }
  if (b ~ /^php[0-9.]*$/) {   # artisan ... test anywhere: php's own options may take arguments
    for (j = k + 1; j <= e; j++) if (base(tok[j]) == "artisan") return later(j + 1, e)
    return 0 }
  if (b == "docker-compose") return compose(k + 1, e)
  if (b != "docker") return 0
  for (j = k + 1; j <= e; j++) {
    w = tok[j]
    if (w ~ /^-/) { if (w ~ /^(-H|--host|-c|--context|--config|-l|--log-level|--tlscacert|--tlscert|--tlskey)$/) j++; continue }
    break }
  if (j > e) return 0
  w = tok[j]
  if (w == "run" || w == "build") return 1
  if (w == "compose") return compose(j + 1, e)
  j = nonopt(j + 1, e); if (j > e) return 0
  if (w == "container" && tok[j] == "run") return 1
  return (w == "image" || w == "buildx" || w == "builder") && tok[j] == "build" }
function segment(s, e,   k, t, b, wr, j, hc, og) {
  for (k = s; k <= e; k++) if (index(tok[k], "$(") || index(tok[k], "`")) subs(tok[k])
  k = s
  while (k <= e) {
    t = tok[k]
    if (isredir(t)) { k += bare(t) ? 2 : 1; continue }
    if (t ~ /^[A-Za-z_][A-Za-z0-9_]*\+?=/) { k++; continue }
    if (t ~ /^([{}!]|if|then|else|elif|do|while|until)$/) { k++; continue }
    b = base(t)
    if (b ~ /^(sudo|doas|env|command|builtin|exec|time|nohup|nice|timeout|stdbuf|xargs)$/) {
      wr = b; k++
      while (k <= e && tok[k] ~ /^-/) { if (opt(wr, tok[k])) k++; k++ }
      if (wr == "timeout" && k <= e) k++   # the duration
      continue }
    break }
  if (k > e) return
  b = base(tok[k])
  if ((b == "bash" || b == "sh") && k < e && base(tok[k + 1]) == "marvin-resource-gate.sh") b = "marvin-resource-gate.sh"
  if (b == "marvin-resource-gate.sh") return   # run: gated · status, check: light
  if (b ~ /^(bash|sh|zsh|dash|ksh)$/) {
    hc = 0
    for (j = k + 1; j <= e; j++) {
      t = tok[j]
      if (t == "--") { j++; break }
      if (t ~ /^(--rcfile|--init-file)$/) { j++; continue }
      if (t ~ /^--/) continue
      if (t ~ /^[-+][A-Za-z]+$/) {   # c in a - or + group (-c, +c, -ec) means -c text; each o or O (-o, -euo) takes a word
        if (t ~ /^[-+][A-Za-z]*c/) hc = 1
        og = t; j += gsub(/[oO]/, "", og); continue }
      break }
    if (hc && j <= e) rec(tok[j])
    for (j = k + 1; j <= e; j++)   # a here-string a shell reads as its script
      if (tok[j] == "<<<" && j < e) rec(tok[j + 1]); else if (tok[j] ~ /^<<<./) rec(substr(tok[j], 4))
    return }
  if (b == "eval") { t = ""; for (j = k + 1; j <= e; j++) t = t " " tok[j]; rec(t); return }
  if (pmatch(k, e, LIGHT)) return
  if (pmatch(k, e, HEAVY) || dflt(k, e)) held = 1 }
END { if (held) print "H" }
AWK
# hg_list <value> — a YAML flow list of literal command prefixes, one per line (whitespace runs folded to one
# space); anything that is not a flow list gives nothing
hg_list() {
  printf '%s\n' "$1" | head -n 1 | LC_ALL=C awk '{ s = $0
    if (s !~ /^\[.*\]$/) exit
    n = split(substr(s, 2, length(s) - 2), P, ",")
    for (i = 1; i <= n; i++) { t = P[i]; gsub(/^[ \t]+|[ \t]+$/, "", t)
      if (t ~ /^".*"$/ || t ~ /^'\''.*'\''$/) t = substr(t, 2, length(t) - 2)
      gsub(/[ \t]+/, " ", t); sub(/^ /, "", t); sub(/ $/, "", t)
      if (t != "") print t } }'
}
# hg_heavy <text> <depth> — rc 0 when a simple command in it runs heavy outside the gate. At most 32 nested texts
# are parsed per call (HG_N): past that the rest is not seen — the hook never runs past its time-out
hg_heavy() {
  local out line t
  HG_N=$((HG_N + 1)); [ "$HG_N" -le 32 ] || return 1
  out=$(printf '%s\n' "$1" | LC_ALL=C awk "$HG_HDOC" | LC_ALL=C awk "$HG_SPLIT$NL$HG_AWK" 2>/dev/null) || return 1
  case "$out" in H|*"$NL"H) return 0 ;; esac
  [ "$2" -lt 3 ] || return 1
  while IFS= read -r line; do
    case "$line" in T"$TAB"*) ;; *) continue ;; esac
    t=$(printf '%s' "${line#T?}" | LC_ALL=C tr '\036' '\n')
    hg_heavy "$t" $(( $2 + 1 )) && return 0
  done <<EOF
$out
EOF
  return 1
}
cmd_hook() {
  local raw cmd root fm mode flag sid msg q extra=""
  [ -t 0 ] && exit 0
  raw=$(head -c 1048576 2>/dev/null) || exit 0
  MH_IN=$raw
  root=$(mh_root); mh_is_marvin "$root" || exit 0
  [ "$(printf '%s' "$MH_IN" | mh_get tool_name 2>/dev/null)" = Bash ] || exit 0
  cmd=$(printf '%s' "$MH_IN" | mh_get tool_input.command 2>/dev/null | head -c 65536) || exit 0
  [ -n "$cmd" ] || exit 0
  fm=$(mh_frontmatter "$root") || fm=""
  mh_mode "$fm" resource_gate "block advise off" block >/dev/null; mode=$MH_MODE
  [ "$mode" = off ] && exit 0
  HG_SPLIT=$(LC_ALL=C tr -d '\r' 2>/dev/null < "$SELF_DIR/lib/marvin-shell-split.awk") && [ -n "$HG_SPLIT" ] || exit 0   # CRLF-safe (AOS-429)
  NL='
'; TAB=$(printf '\t')
  export HG_HEAVY HG_LIGHT
  HG_HEAVY=$(hg_list "$(mh_fm_value "$fm" resource_heavy_cmds)"); HG_LIGHT=$(hg_list "$(mh_fm_value "$fm" resource_light_cmds)")
  HG_N=0; hg_heavy "$cmd" 0 || exit 0
  if ! state_init; then   # a sandbox that cannot write the state dir: the gate only advises here
    mode=advise
    sid=$(printf '%s' "$MH_IN" | mh_get session_id 2>/dev/null) || sid=""
    sid=$(key "$(printf '%.64s' "${sid:-none}")")
    flag="${TMPDIR:-/tmp}/marvin-gate-unwritable.$sid"
    if [ ! -e "$flag" ] && [ ! -L "$flag" ]; then
      ( set -C; : > "$flag" ) 2>/dev/null
      extra="\\nthe resource gate cannot write its state here; it only advises this session"
    fi
  fi
  # the path single-quoted for the shell (a ' inside it spelt '\''), then JSON-escaped by js below
  q=$(printf '%s' "$SELF_DIR/marvin-resource-gate.sh" | LC_ALL=C sed "s/'/'\\\\''/g")
  msg="Marvin resource gate (.marvin/agents/resource-gate.md): this command starts a heavy run (tests, a Docker build or stack) outside the machine-wide queue. Run the same command after \"bash '$q' run -- \", with this Bash call's timeout at 600000 (the 2-minute default would cut a queued wait short) or in the background. Exit 75 means still queued: re-run it — a wait, never a failed round."
  msg=$(js "$msg"); msg="${msg%\"}$extra\""
  if [ "$mode" = block ]; then
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":%s}}\n' "$msg"
  else
    printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":%s}}\n' "$msg"
  fi
  exit 0
}
[ "${1:-}" = hook ] && cmd_hook

# ── settings, identity, seams ─────────────────────────────────────────────────────────────────────────────────
# The project: CLAUDE_PROJECT_DIR, else the git top level of $PWD (so `cd frontend && … run -- npm test` still
# reads the project's settings), else $PWD
ROOT=${CLAUDE_PROJECT_DIR:-}
[ -n "$ROOT" ] || ROOT=$(git rev-parse --show-toplevel 2>/dev/null) || ROOT=""
[ -n "$ROOT" ] || ROOT=$PWD
FM=$(mh_frontmatter "$ROOT" 2>/dev/null) || FM=""
FLOOR=$(int_in "$(mh_fm_value "$FM" resource_free_min_pct)" 5 50 15)
RUNMAX=$(int_in "$(mh_fm_value "$FM" resource_run_max_pct)" 1 50 10)
HOLDMAX=$(int_in "$(mh_fm_value "$FM" resource_hold_max_min)" 10 600 120)
SLOTS=$(int_in "$(mh_fm_value "$FM" resource_stack_slots)" 1 3 1)
POLL=${MARVIN_GATE_POLL_S:-2}
poll_ok() {  # 1-2 digits, an optional .1-3 digits, not zero
  local i=${1%%.*} f=""
  case "$1" in *.*) f=${1#*.}; [ -n "$f" ] || return 1 ;; esac
  uint "$i" 2 || return 1; [ -z "$f" ] || uint "$f" 3 || return 1
  case "$i$f" in *[!0]*) return 0 ;; esac; return 1
}
poll_ok "$POLL" || POLL=2
[ "${POLL%%.*}" -lt 20 ] || POLL=20   # ≤ 20 s: a waiter's ticket heartbeat must beat queue_scan's one-minute bound
OSN=${MARVIN_GATE_OS:-$(uname -s 2>/dev/null)}
DK=${MARVIN_GATE_DOCKER:-docker}
# Every docker call is bounded at DKS seconds, so a hung Docker never holds the gate (nor, under `run`, the
# machine-wide lock): timeout(1), else gtimeout (Homebrew coreutils), else a shell guard — the call in the
# background, its output in a temp file (a grandchild it leaves cannot hold a pipe open), TERM after DKS seconds
# and KILL one later. Not perl's alarm: SIGALRM does not end a Go program such as the docker CLI. A failure or a
# time-out reads as no Docker: host only, as when docker is missing.
DKS=${MARVIN_GATE_DK_S:-8}; uint "$DKS" 2 && [ "$((10#$DKS))" -gt 0 ] && DKS=$((10#$DKS)) || DKS=8
BOUND=${MARVIN_GATE_BOUND:-}
if [ -z "$BOUND" ]; then
  if command -v timeout >/dev/null 2>&1; then BOUND=timeout; elif command -v gtimeout >/dev/null 2>&1; then BOUND=gtimeout; else BOUND=shell; fi
fi
case "$BOUND" in timeout|gtimeout) command -v "$BOUND" >/dev/null 2>&1 || BOUND=shell ;; *) BOUND=shell ;; esac
# a timeout without -k (BusyBox, old coreutils) cannot be told to KILL after the TERM: use the shell guard
[ "$BOUND" = shell ] || "$BOUND" -k 1 1 true >/dev/null 2>&1 || BOUND=shell
dk() {
  local out pid guard rc
  if [ "$BOUND" != shell ]; then "$BOUND" -k 1 "$DKS" "$DK" "$@" </dev/null 2>/dev/null; return; fi
  out=$(mktemp "${TMPDIR:-/tmp}/marvin-gate-dk.XXXXXX" 2>/dev/null) || return 1
  "$DK" "$@" </dev/null >"$out" 2>/dev/null &
  pid=$!
  # the guard's own sleep is killed with it (TERM trap), so a fast docker leaves nothing behind
  ( sleep "$DKS" & s=$!; trap 'kill $s 2>/dev/null; exit 0' TERM; wait $s; kill -TERM "$pid"; sleep 1; kill -KILL "$pid" ) </dev/null >/dev/null 2>&1 &
  guard=$!
  wait "$pid" 2>/dev/null; rc=$?
  kill "$guard" 2>/dev/null; wait "$guard" 2>/dev/null
  cat -- "$out" 2>/dev/null; rm -f -- "$out"
  return "$rc"
}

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

# ── the state dir: checked and created by state_init (defined above the hook section) ──────────────────────────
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
      uint "$b" 20 && [ "${#b}" -ge 6 ] || return 1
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
    function lb(s) { s = substr(s, 1, 64); gsub(/[^A-Za-z0-9._-]/, "_", s); return s }   # as lbl: 64 safe bytes
    NF >= 2 && $1 != "" { m = mb($2); used += m; by[substr($1, 1, 12)] = m }
    END { printf "USED\037%d\n", int(used)
      n = split(ENVIRON["PSL"], L, "\n")
      for (i = 1; i <= n; i++) { if (split(L[i], f, "\t") < 3 || f[3] == "") continue
        k = (f[2] == "" ? "-" : lb(f[2])) "\037" lb(f[3]); g[k] += by[substr(f[1], 1, 12)] }
      for (k in g) printf "%s\037%d\n", k, int(g[k]) }')
  STACKS=$(printf '%s\n' "$out" | grep -v "^USED$US" | LC_ALL=C sort)
  if { [ "$OSN" = Darwin ] || case "$os" in *"Docker Desktop"*) true ;; *) false ;; esac; } \
     && uint "$tot" 20 && [ "${#tot}" -ge 6 ]; then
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
  [ "$GATE_OK" = 1 ] && f="$G/meter/$(key "$(lbl "$P")")--$(key "$(lbl "$O")")" && [ -f "$f" ] && [ ! -L "$f" ] && m=$(head -c 32 -- "$f" | tr -cd '0-9')
  if [ -z "$m" ] && [ "$GATE_OK" = 1 ]; then
    for f in "$G/meter/$(key "$(lbl "$P")")--"*; do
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
holder_ident() { if [ -n "$HPR$HW$HC" ]; then printf '%s/%s/%s' "$(lbl "$HPR")" "$(lbl "$HW")" "$(safe_cmd "$HC")"; else printf none; fi; }
# holder_state — 0 no lock · 1 a live holder · 2 a stale lock (STALE_WHY): its pid gone, past resource_hold_max_min,
# or no readable record a minute on
holder_state() {
  local r
  holder_read; r=$?
  [ "$r" = 1 ] && return 0
  if [ "$r" = 2 ]; then old "$G/lock" && { STALE_WHY="it has no holder record"; return 2; }; return 1; fi
  alive "$HP" || { STALE_WHY="its process $(printf '%.20s' "$(clean "$HP")") is gone"; return 2; }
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
  say "cleared a stale queue holder ($(holder_ident)): $(clean "$STALE_WHY")"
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
      [ -n "${1:-}" ] && { rm -f -- "$f"; say "removed an orphan queue ticket ($(printf '%.40s' "$(clean "$b")")): $why"; }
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
  say "stack slot $1 ($(lbl "$SP")/$(lbl "$SO")) has no running labelled container: cleared"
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
    [ -n "$SLOTHELD" ] || { slot_read "$n"; SLOTHELD="$(lbl "$SP")/$(lbl "$SO")/stack slot $n"; }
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
    h="{\"project\":$(js "$(lbl "$HPR")"),\"worktree\":$(js "$(lbl "$HW")"),\"cmd\":$(js "$(safe_cmd "$HC")"),\"since\":$(( now - 10#${HS:-$now} ))}"
  fi
  queue_scan
  j="$j\"queue\":{\"holder\":$h,\"waiters\":$QN},\"slots\":$SLOTS,\"stacks\":["
  first=1
  for n in 1 2 3; do
    slot_read "$n" || continue
    case "$SS" in ''|*[!0-9]*) SS=$now ;; esac
    [ "$first" = 1 ] || j="$j,"; first=0
    j="$j{\"project\":$(js "$(lbl "$SP")"),\"owner\":$(js "$(lbl "$SO")"),\"since\":$(( now - 10#$SS ))}"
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
      --wait) [ $# -ge 2 ] && uint "$2" 6 || die 2 "$USAGE"; wait=$((10#$2)); shift 2 ;;
      --) shift; break ;;
      *) die 2 "$USAGE" ;;
    esac
  done
  [ $# -gt 0 ] || die 2 "$USAGE"
  CMDS=$(cmd_words "$@")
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
    printf 'stack: %s %s/%s since %ss\n' "$n" "$(lbl "$SP")" "$(lbl "$SO")" "$(( now - 10#$SS ))"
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
  hook)   cmd_hook ;;   # reached only when the early dispatch above did not exit (it always does)
  *)      die 2 "$USAGE" ;;
esac
