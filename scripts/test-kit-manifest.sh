#!/usr/bin/env bash
# test-kit-manifest.sh — behavioural suite for scripts/marvin-kit-manifest.sh (AOS-353, OWASP AST01/AST07/AST09).
#
# Each fixture pins one contract point of the committed kit integrity manifest (.marvin/kit-manifest):
# record writes the plan's format (header lines, `sha256  <path>` sorted, never itself), refuses any
# symlink with rc 3; check prints only `changed|missing|extra <path>` or `no-manifest`, rc 0/1/4, and
# never prints file content. Review Focus 3 (a pulled upgrade, a fresh clone, a worktree) and 4 (CRLF
# kit files, a CRLF manifest with a trailing newline) read as clean.
#
# The mutation section at the bottom reverts one guard at a time in a throwaway copy of the script and
# requires its named fixture to fail: a mutation the suite survives is a hole, not a pass.
#
# Run from anywhere: bash scripts/test-kit-manifest.sh — exit 0 = every fixture and mutation passed.
set -uo pipefail

SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
TOOL="$SCRIPT_DIR/marvin-kit-manifest.sh"

WORK=$(mktemp -d "${TMPDIR:-/tmp}/marvin-kitman.XXXXXX") || WORK=""
if [ -z "${WORK:-}" ] || [ ! -d "${WORK:-}" ]; then
  printf 'test-kit-manifest: FATAL — scratch directory unavailable (mktemp failed)\n' >&2
  exit 2
fi
trap 'rm -rf "$WORK"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.invalid GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.invalid

PASSED=0; FAILED=0; CURRENT=""; OUT=""; RC=0
hd()  { CURRENT="$1"; printf '\n== %s\n' "$1"; }
ok()  { PASSED=$((PASSED+1)); printf '   ok    %s\n' "$1"; }
bad() { FAILED=$((FAILED+1)); printf '   FAIL  [%s] %s\n' "$CURRENT" "$1"; }
chk() { if [ "$1" = 0 ]; then ok "$2"; else bad "$2"; fi; }
assert_rc()     { if [ "$RC" = "$1" ]; then ok "exit $1${2:+ — $2}"; else bad "exit $RC, want $1${2:+ — $2}"; fi; }
assert_out()    { printf '%s\n' "$OUT" | grep -Fxq -- "$1"; chk $? "output line: $1"; }
assert_no_out() { if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then bad "output must not contain: $1"; else ok "output free of: $1"; fi; }
assert_empty()  { if [ -z "$OUT" ]; then ok "no output${1:+ — $1}"; else bad "expected no output${1:+ — $1}, got: $(printf '%s' "$OUT" | head -1)"; fi; }

# run <tool> <args...> — stdout and stderr together into OUT, rc into RC
run() { local t="$1"; shift; OUT=$(bash "$t" "$@" 2>&1); RC=$?; }

CANARY="kit-canary-content-5521"
# mk_kit <dir> — a kit install as install step 5 lays it down: the core plus a cascade with a subfolder
mk_kit() {
  rm -rf "$1"; mkdir -p "$1/.marvin/agents/codex"
  printf '# Marvin — kit core rules\n%s core\n' "$CANARY" > "$1/.marvin/CLAUDE.marvin.md"
  printf '# Briefing\n%s briefing\n' "$CANARY" > "$1/.marvin/agents/briefing.md"
  printf '# Guardrails\n%s guardrails\n' "$CANARY" > "$1/.marvin/agents/guardrails.md"
  printf '# Codex lane\n%s codex\n' "$CANARY" > "$1/.marvin/agents/codex/lane.md"
  printf -- '---\nkit_version: 0.48.0\n---\n' > "$1/.marvin/PROJECT-INFO.md"
}
mk_repo() {  # mk_repo <dir> — mk_kit, recorded and committed
  mk_kit "$1"
  bash "$TOOL" record "$1" 0.48.0 >/dev/null 2>&1
  git -C "$1" init -q && git -C "$1" add -A && git -C "$1" commit -qm kit
}

# ── record ─────────────────────────────────────────────────────────────────────────────────────
hd "manifest: record then check clean"
mk_kit "$WORK/a"
run "$TOOL" record "$WORK/a" 0.48.0; assert_rc 0 "record"
M="$WORK/a/.marvin/kit-manifest"
if [ -f "$M" ]; then ok "manifest written"; else bad "no manifest written"; fi
[ "$(sed -n 1p "$M")" = "# kit_version: 0.48.0" ]; chk $? "line 1 is the kit_version header"
sed -n 2p "$M" | grep -Eq '^# recorded: [0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$'; chk $? "line 2 is the UTC recorded header"
body=$(sed -n '3,$p' "$M")
[ "$(printf '%s\n' "$body" | grep -cEv '^[0-9a-f]{64}  \.marvin/')" = 0 ]; chk $? "every body line is 'sha256  <repo-relative path>'"
paths=$(printf '%s\n' "$body" | cut -c67-)
want=".marvin/CLAUDE.marvin.md
.marvin/agents/briefing.md
.marvin/agents/codex/lane.md
.marvin/agents/guardrails.md"
[ "$paths" = "$want" ]; chk $? "covers the core and .marvin/agents/** (subfolders too), sorted, nothing else"
printf '%s\n' "$paths" | grep -q 'kit-manifest'; [ $? = 1 ]; chk $? "never lists itself"
printf '%s\n' "$paths" | grep -q 'PROJECT-INFO'; [ $? = 1 ]; chk $? "never lists a project-owned file"
sha() { if command -v shasum >/dev/null 2>&1; then shasum -a 256; else sha256sum; fi | cut -d' ' -f1; }   # Git Bash has no shasum (AOS-227)
hascr() { [ "$(LC_ALL=C tr -dc '\r' < "$1" | wc -c | tr -d ' ')" != 0 ]; }   # not grep: Git Bash's drops each line's CR
case "$(uname -s)" in MINGW*|MSYS*|CYGWIN*) IS_WIN=1 ;; *) IS_WIN=0 ;; esac
core_hash=$(printf '# Marvin — kit core rules\n%s core\n' "$CANARY" | sha)
grep -Fxq "$core_hash  .marvin/CLAUDE.marvin.md" "$M"; chk $? "the core's line is its sha256"
grep -Fq "$CANARY" "$M"; [ $? = 1 ]; chk $? "the manifest holds no file content"
run "$TOOL" check "$WORK/a"; assert_rc 0 "check right after record"; assert_empty "clean"
cp "$M" "$WORK/first"; sleep 1
run "$TOOL" record "$WORK/a" 0.48.0
[ "$(sed '2d' "$M")" = "$(sed '2d' "$WORK/first")" ]; chk $? "stable: a second record differs only in its recorded line"

hd "manifest: changed file"
mk_repo "$WORK/c"
printf 'tampered\n' >> "$WORK/c/.marvin/agents/guardrails.md"
run "$TOOL" check "$WORK/c"; assert_rc 1; assert_out "changed .marvin/agents/guardrails.md"
[ "$(printf '%s\n' "$OUT" | wc -l | tr -d ' ')" = 1 ]; chk $? "only the drifted file is listed"
printf 'core edit\n' >> "$WORK/c/.marvin/CLAUDE.marvin.md"
run "$TOOL" check "$WORK/c"; assert_rc 1; assert_out "changed .marvin/CLAUDE.marvin.md"

hd "manifest: missing file"
mk_repo "$WORK/m"; rm "$WORK/m/.marvin/agents/briefing.md"
run "$TOOL" check "$WORK/m"; assert_rc 1; assert_out "missing .marvin/agents/briefing.md"

hd "manifest: extra file"
mk_repo "$WORK/e"; printf 'planted\n' > "$WORK/e/.marvin/agents/planted.md"
run "$TOOL" check "$WORK/e"; assert_rc 1; assert_out "extra .marvin/agents/planted.md"

hd "manifest: no manifest → rc 4"
mk_kit "$WORK/n"
run "$TOOL" check "$WORK/n"; assert_rc 4; [ "$OUT" = "no-manifest" ]; chk $? "prints exactly: no-manifest"
run "$TOOL" check "$WORK/not-a-project"; assert_rc 4 "no .marvin at all"

hd "manifest: symlink refused"
for case in agents-file agents-dir core marvin-dir subdir manifest; do
  mk_kit "$WORK/s"
  case "$case" in
    agents-file) printf 'x\n' > "$WORK/s/elsewhere.md"; ln -s "$WORK/s/elsewhere.md" "$WORK/s/.marvin/agents/link.md" ;;
    agents-dir) mv "$WORK/s/.marvin/agents" "$WORK/s/real-agents"; ln -s "$WORK/s/real-agents" "$WORK/s/.marvin/agents" ;;
    core) mv "$WORK/s/.marvin/CLAUDE.marvin.md" "$WORK/s/core.md"; ln -s "$WORK/s/core.md" "$WORK/s/.marvin/CLAUDE.marvin.md" ;;
    marvin-dir) mv "$WORK/s/.marvin" "$WORK/s/real-marvin"; ln -s "$WORK/s/real-marvin" "$WORK/s/.marvin" ;;
    subdir) mv "$WORK/s/.marvin/agents/codex" "$WORK/s/real-codex"; ln -s "$WORK/s/real-codex" "$WORK/s/.marvin/agents/codex" ;;
    manifest) printf 'x\n' > "$WORK/s/target"; ln -s "$WORK/s/target" "$WORK/s/.marvin/kit-manifest" ;;
  esac
  run "$TOOL" record "$WORK/s" 0.48.0; assert_rc 3 "a symlinked $case"
  if [ "$case" = manifest ]; then
    [ "$(cat "$WORK/s/target")" = x ]; chk $? "the symlink's target is never written"
  elif [ -e "$WORK/s/.marvin/kit-manifest" ]; then bad "a manifest was written despite the refusal"; else ok "no manifest written"; fi
done
mk_repo "$WORK/s2"; rm "$WORK/s2/.marvin/agents/briefing.md"; ln -s "$WORK/s2/.marvin/agents/guardrails.md" "$WORK/s2/.marvin/agents/briefing.md"
run "$TOOL" check "$WORK/s2"; assert_rc 1 "check: a covered file swapped for a symlink"; assert_out "changed .marvin/agents/briefing.md"

hd "manifest: never prints content"
mk_repo "$WORK/p"
printf '%s tampered\n' "$CANARY" >> "$WORK/p/.marvin/agents/briefing.md"; printf '%s\n' "$CANARY" > "$WORK/p/.marvin/agents/new.md"
rm "$WORK/p/.marvin/agents/guardrails.md"
run "$TOOL" check "$WORK/p"; assert_rc 1; assert_no_out "$CANARY"
[ "$(printf '%s\n' "$OUT" | grep -cEv '^(changed|missing|extra) \.marvin/')" = 0 ]; chk $? "every line is changed|missing|extra <path>"
mkfifo "$WORK/p/.marvin/agents/fifo.md"
start=$(date +%s); run "$TOOL" check "$WORK/p"; end=$(date +%s)
[ $((end - start)) -lt 3 ]; chk $? "a FIFO among the kit files is never opened"
run "$TOOL" record "$WORK/p" 0.48.0; assert_rc 3 "record refuses a FIFO (the manifest cannot represent it)"; assert_no_out "$CANARY"

hd "manifest: symlink swapped in is drift"
mk_repo "$WORK/sw"; printf 'x\n' > "$WORK/sw/outside.md"
ln -s "$WORK/sw/outside.md" "$WORK/sw/.marvin/agents/linked.md"
run "$TOOL" check "$WORK/sw"; assert_rc 1 "an uncovered symlink"; assert_out "extra .marvin/agents/linked.md"
mk_repo "$WORK/sw2"; rm "$WORK/sw2/.marvin/CLAUDE.marvin.md"; ln -s "$WORK/sw2/.marvin/agents/briefing.md" "$WORK/sw2/.marvin/CLAUDE.marvin.md"
run "$TOOL" check "$WORK/sw2"; assert_rc 1 "the core swapped for a symlink"; assert_out "changed .marvin/CLAUDE.marvin.md"
mk_repo "$WORK/sw3"; mkdir "$WORK/sw3/elsewhere"; printf 'x\n' > "$WORK/sw3/elsewhere/a.md"; ln -s "$WORK/sw3/elsewhere" "$WORK/sw3/.marvin/agents/linkdir"
run "$TOOL" check "$WORK/sw3"; assert_rc 1 "a symlinked folder, never followed"; assert_out "extra .marvin/agents/linkdir"; assert_no_out "linkdir/a.md"

hd "manifest: fifo is drift"
mk_repo "$WORK/ff"; mkfifo "$WORK/ff/.marvin/agents/pipe.md"
start=$(date +%s); run "$TOOL" check "$WORK/ff"; end=$(date +%s)
assert_rc 1 "an uncovered FIFO"; assert_out "extra .marvin/agents/pipe.md"; [ $((end - start)) -lt 3 ]; chk $? "never opened"
mk_repo "$WORK/ff2"; rm "$WORK/ff2/.marvin/agents/briefing.md"; mkfifo "$WORK/ff2/.marvin/agents/briefing.md"
run "$TOOL" check "$WORK/ff2"; assert_rc 1 "a covered file swapped for a FIFO"; assert_out "changed .marvin/agents/briefing.md"

hd "manifest: newline name is drift"
mk_repo "$WORK/nl"; printf 'x\n' > "$WORK/nl/.marvin/agents/evil
name.md"
run "$TOOL" check "$WORK/nl"; assert_rc 1 "a file name holding a newline"; assert_out "extra .marvin/agents"
[ "$(printf '%s\n' "$OUT" | grep -cEv '^(changed|missing|extra) \.marvin/')" = 0 ]; chk $? "no split fragment printed"
mk_repo "$WORK/nl2"; mkdir "$WORK/nl2/.marvin/agents/bad
dir"; printf 'x\n' > "$WORK/nl2/.marvin/agents/bad
dir/f.md"
run "$TOOL" check "$WORK/nl2"; assert_rc 1 "a folder name holding a newline"; assert_out "extra .marvin/agents"
run "$TOOL" record "$WORK/nl2" 0.48.0; assert_rc 3 "record refuses it"

hd "manifest: pulled upgrade is clean"
mk_repo "$WORK/A"
git clone -q "$WORK/A" "$WORK/B"
run "$TOOL" check "$WORK/B"; assert_rc 0 "a fresh clone"; assert_empty
printf 'upgraded rule\n' >> "$WORK/A/.marvin/agents/briefing.md"; printf 'new guide\n' > "$WORK/A/.marvin/agents/new-guide.md"
bash "$TOOL" record "$WORK/A" 0.49.0 >/dev/null 2>&1
git -C "$WORK/A" add -A && git -C "$WORK/A" commit -qm upgrade
git -C "$WORK/B" pull -q
run "$TOOL" check "$WORK/B"; assert_rc 0 "files and manifest pulled in one commit"; assert_empty

hd "manifest: line endings"
mk_repo "$WORK/l"
sed $'s/$/\r/' "$WORK/l/.marvin/agents/briefing.md" > "$WORK/crlf" && cat "$WORK/crlf" > "$WORK/l/.marvin/agents/briefing.md"
hascr "$WORK/l/.marvin/agents/briefing.md"; chk $? "fixture: the kit file now has CRLF endings"
run "$TOOL" check "$WORK/l"; assert_rc 0 "a CRLF copy of a kit file"; assert_empty
REAL_GREP=$(command -v grep); NOU="$WORK/no-u"; mkdir -p "$NOU"   # a grep with no -U (rc 2), as some builds lack it
printf '#!/bin/sh
for a; do case "$a" in -*U*) exit 2 ;; esac; done
exec "%s" "$@"
' "$REAL_GREP" > "$NOU/grep"; chmod +x "$NOU/grep"
if [ "$IS_WIN" = 1 ]; then ok "skipped: Git Bash's grep has -U, and one without it reads text mode and never sees a CR (AOS-227)"
else OUT=$(PATH="$NOU:$PATH" bash "$TOOL" check "$WORK/l" 2>&1); RC=$?
assert_rc 0 "a CRLF copy, with a grep that has no -U"; assert_empty; fi
{ sed $'s/$/\r/' "$WORK/l/.marvin/kit-manifest"; printf '\r\n\n'; } > "$WORK/crlfm" && cat "$WORK/crlfm" > "$WORK/l/.marvin/kit-manifest"
run "$TOOL" check "$WORK/l"; assert_rc 0 "a CRLF manifest with trailing newlines"; assert_empty
mk_kit "$WORK/l2"; printf 'one\r\ntwo\r' > "$WORK/l2/.marvin/agents/briefing.md"
bash "$TOOL" record "$WORK/l2" 0.48.0 >/dev/null 2>&1
h=$(printf 'one\ntwo' | sha)
grep -Fxq "$h  .marvin/agents/briefing.md" "$WORK/l2/.marvin/kit-manifest"; chk $? "recorded hash is the LF-normalised content's (a final CR too)"
printf 'one\ntwo' > "$WORK/l2/.marvin/agents/briefing.md"
run "$TOOL" check "$WORK/l2"; assert_rc 0 "the LF copy matches the CRLF recording"

hd "manifest: worktree checkout"
mk_repo "$WORK/w"
git -C "$WORK/w" worktree add -q "$WORK/w-tree" -b wt 2>/dev/null
run "$TOOL" check "$WORK/w-tree"; assert_rc 0 "a git worktree"; assert_empty

hd "manifest: hash tool fallback (shasum else sha256sum)"
mk_kit "$WORK/h"
for hide in shasum sha256sum; do
  bin="$WORK/bin-no-$hide"; mkdir -p "$bin"
  for f in /bin/* /usr/bin/* /usr/sbin/* /sbin/* /usr/local/bin/* /opt/homebrew/bin/*; do
    [ -x "$f" ] || continue; b=${f##*/}; [ "$b" = "$hide" ] && continue
    [ -e "$bin/$b" ] || ln -s "$f" "$bin/$b" 2>/dev/null
  done
  other=sha256sum; [ "$hide" = sha256sum ] && other=shasum
  if ! PATH="$bin" command -v "$other" >/dev/null 2>&1; then ok "no $other on this host — the $hide-hidden leg is skipped"; continue; fi
  OUT=$(PATH="$bin" bash "$TOOL" record "$WORK/h" 0.48.0 2>&1); RC=$?
  assert_rc 0 "record with $other only"
  sed '2d' "$WORK/h/.marvin/kit-manifest" > "$WORK/h-$hide"
done
if [ -f "$WORK/h-shasum" ] && [ -f "$WORK/h-sha256sum" ]; then cmp -s "$WORK/h-shasum" "$WORK/h-sha256sum"; chk $? "both tools record the same manifest"; fi

hd "manifest: unreadable file refuses record"
mk_repo "$WORK/ur"
chmod 000 "$WORK/ur/.marvin/agents/briefing.md"
if [ -r "$WORK/ur/.marvin/agents/briefing.md" ]; then
  ok "this host reads a mode-000 file (root, or no POSIX modes) — the unreadable fixtures are skipped"; UNREADABLE_OK=0
else
  UNREADABLE_OK=1
  cp "$WORK/ur/.marvin/kit-manifest" "$WORK/ur-before"
  run "$TOOL" record "$WORK/ur" 0.49.0; assert_rc 3 "an unreadable covered file"
  [ "$OUT" = "marvin-kit-manifest: a covered file is unreadable; nothing recorded" ]; chk $? "constant refusal text, no path and no content"
  cmp -s "$WORK/ur-before" "$WORK/ur/.marvin/kit-manifest"; chk $? "the existing manifest is untouched"
  [ -z "$(ls -A "$WORK/ur/.marvin" | grep -F kit-manifest. )" ]; chk $? "no temp file left behind"
  mk_kit "$WORK/ur2"; chmod 000 "$WORK/ur2/.marvin/agents/briefing.md"
  run "$TOOL" record "$WORK/ur2" 0.48.0; assert_rc 3 "a first record"
  if [ -e "$WORK/ur2/.marvin/kit-manifest" ]; then bad "a manifest was written despite the refusal"; else ok "no manifest written"; fi
  chmod 644 "$WORK/ur/.marvin/agents/briefing.md" "$WORK/ur2/.marvin/agents/briefing.md"
fi

hd "manifest: unreadable file names only itself"
if [ "$UNREADABLE_OK" = 1 ]; then
  mk_repo "$WORK/un"
  chmod 000 "$WORK/un/.marvin/agents/briefing.md"
  run "$TOOL" check "$WORK/un"; assert_rc 1
  [ "$OUT" = "changed .marvin/agents/briefing.md" ]; chk $? "exactly that path, as changed — the later files' hashes did not shift"
  chmod 644 "$WORK/un/.marvin/agents/briefing.md"
  run "$TOOL" check "$WORK/un"; assert_rc 0 "readable again, clean"; assert_empty
else ok "skipped on this host"; fi

# An unreadable folder: find cannot list the files under it, so they must not vanish from the manifest silently.
# Skipped where mode 000 stays readable (root, or no POSIX modes), as the unreadable-file fixtures are.
hd "manifest: unreadable subdirectory refuses record"
mk_repo "$WORK/ud"; chmod 000 "$WORK/ud/.marvin/agents/codex"
if [ -r "$WORK/ud/.marvin/agents/codex" ] && [ -x "$WORK/ud/.marvin/agents/codex" ]; then
  ok "this host reads a mode-000 folder (root, or no POSIX modes) — the unreadable-folder fixtures are skipped"; UNREADABLE_DIR_OK=0
else
  UNREADABLE_DIR_OK=1
  cp "$WORK/ud/.marvin/kit-manifest" "$WORK/ud-before"
  run "$TOOL" record "$WORK/ud" 0.49.0; assert_rc 3 "an unreadable covered folder"
  [ "$OUT" = "marvin-kit-manifest: a covered file is unreadable; nothing recorded" ]; chk $? "constant refusal text, no path and no content"
  cmp -s "$WORK/ud-before" "$WORK/ud/.marvin/kit-manifest"; chk $? "the existing manifest is untouched, its files not dropped"
  [ -z "$(ls -A "$WORK/ud/.marvin" | grep -F kit-manifest. )" ]; chk $? "no temp file left behind"
fi
chmod 755 "$WORK/ud/.marvin/agents/codex"

hd "manifest: unreadable subdirectory is drift"
if [ "$UNREADABLE_DIR_OK" = 1 ]; then
  mk_repo "$WORK/udd"; chmod 000 "$WORK/udd/.marvin/agents/codex"
  run "$TOOL" check "$WORK/udd"; assert_rc 1 "an unreadable covered folder"
  [ "$OUT" = "changed .marvin/agents/codex" ]; chk $? "exactly that folder as changed; its files are not listed missing"
  chmod 755 "$WORK/udd/.marvin/agents/codex"
  run "$TOOL" check "$WORK/udd"; assert_rc 0 "readable again, clean"; assert_empty
else ok "skipped on this host"; fi

hd "manifest: unreadable agents dir is drift"
if [ "$UNREADABLE_DIR_OK" = 1 ]; then
  mk_repo "$WORK/uda"; chmod 000 "$WORK/uda/.marvin/agents"
  run "$TOOL" check "$WORK/uda"; assert_rc 1 "an unreadable .marvin/agents"
  [ "$OUT" = "changed .marvin/agents" ]; chk $? "exactly the agents folder as changed"
  run "$TOOL" record "$WORK/uda" 0.49.0; assert_rc 3 "record refuses it"
  chmod 755 "$WORK/uda/.marvin/agents"
  run "$TOOL" check "$WORK/uda"; assert_rc 0 "readable again, clean"; assert_empty
else ok "skipped on this host"; fi

hd "manifest: a non-regular manifest path is drift"
for case in dir fifo symlink; do
  mk_repo "$WORK/nm"; rm -f "$WORK/nm/.marvin/kit-manifest"
  case "$case" in
    dir) mkdir "$WORK/nm/.marvin/kit-manifest" ;;
    fifo) mkfifo "$WORK/nm/.marvin/kit-manifest" ;;
    symlink) printf 'x\n' > "$WORK/nm/target"; ln -s "$WORK/nm/target" "$WORK/nm/.marvin/kit-manifest" ;;
  esac
  start=$(date +%s); run "$TOOL" check "$WORK/nm"; end=$(date +%s)
  assert_rc 1 "a $case at .marvin/kit-manifest"; [ "$OUT" = "changed .marvin/kit-manifest" ]; chk $? "reported as changed, matching kitcore's NOTE"
  [ $((end - start)) -lt 3 ]; chk $? "never opened"
done

hd "manifest: CRLF normalisation runs only for files that hold a CR"
mk_repo "$WORK/cr"
REAL_SED=$(command -v sed); SHIM="$WORK/shim"; mkdir -p "$SHIM"
printf '#!/bin/sh\necho x >> "%s"\nexec "%s" "$@"\n' "$WORK/sed.log" "$REAL_SED" > "$SHIM/sed"; chmod +x "$SHIM/sed"
: > "$WORK/sed.log"
OUT=$(PATH="$SHIM:$PATH" bash "$TOOL" check "$WORK/cr" 2>&1); RC=$?
assert_rc 0 "an all-LF kit"; [ ! -s "$WORK/sed.log" ]; chk $? "sed never ran"
printf 'one\r\ntwo\r\n' > "$WORK/cr/.marvin/agents/guardrails.md"; : > "$WORK/sed.log"
OUT=$(PATH="$SHIM:$PATH" bash "$TOOL" check "$WORK/cr" 2>&1); RC=$?
assert_rc 1 "one file changed to CRLF content"; [ "$(wc -l < "$WORK/sed.log" | tr -d ' ')" = 1 ]; chk $? "sed ran once, for that file only"

hd "manifest: an all-CRLF kit of 42 files checks well inside the hook's 2 s"
mk_kit "$WORK/big"
for i in $(seq 1 41); do printf '# f%s\r\nline\r\nmore text here\r\n' "$i" > "$WORK/big/.marvin/agents/f$i.md"; done
printf 'core\r\nrules\r\n' > "$WORK/big/.marvin/CLAUDE.marvin.md"
bash "$TOOL" record "$WORK/big" 0.48.0 >/dev/null 2>&1
TIMEFORMAT=%R; secs=$( { time bash "$TOOL" check "$WORK/big" >/dev/null 2>&1; } 2>&1 )
printf '   (%s s)\n' "$secs"
if [ "$IS_WIN" = 1 ]; then ok "skipped: every fork is slow on Windows; the 2 s hook budget there is a follow-up, not this check (AOS-227)"
else awk -v t="$secs" 'BEGIN { exit !(t + 0 < 1.2) }'; chk $? "under 1.2 s (the hook's timeout is 2 s)"; fi
run "$TOOL" check "$WORK/big"; assert_rc 0 "and clean"

hd "manifest: usage and hostile input"
run "$TOOL"; assert_rc 2 "no arguments"
run "$TOOL" record "$WORK/a"; assert_rc 2 "record without a version"
run "$TOOL" record "$WORK/a" $'0.48.0\n# injected'; assert_rc 2 "a version that is not X.Y.Z"
mk_repo "$WORK/x"
printf '%s  ../../etc/passwd\n%s  .marvin/agents/../../outside.md\n' "$(printf 'a%.0s' $(seq 64))" "$(printf 'b%.0s' $(seq 64))" >> "$WORK/x/.marvin/kit-manifest"
run "$TOOL" check "$WORK/x"; assert_rc 0 "out-of-scope manifest lines are ignored, never followed"; assert_empty

# AOS-353 a4: names before hashing, and no hashing of an oversized file.
# hashlog_shim <dir> <log> [sleep] — a shasum stand-in that logs the byte count it was fed, optionally stalls, then hashes
hashlog_shim() {
  local real; real=$(command -v shasum || command -v sha256sum)
  mkdir -p "$1"
  { printf '#!/bin/sh\ncat > "%s/buf.$$"\nwc -c < "%s/buf.$$" >> "%s"\n' "$1" "$1" "$2"
    [ -n "${3:-}" ] && printf 'sleep %s\n' "$3"
    printf '"%s" "$@" < "%s/buf.$$"\nrm -f "%s/buf.$$"\n' "$real" "$1" "$1"; } > "$1/shasum"
  chmod +x "$1/shasum"; cp "$1/shasum" "$1/sha256sum"
}
big_file() { head -c 1100000 /dev/zero | tr '\0' 'a' > "$1"; }   # just over the 1 MiB cap

hd "manifest: oversized file is drift without hashing"
mk_repo "$WORK/ov"; big_file "$WORK/ov/.marvin/agents/planted-big.md"
hashlog_shim "$WORK/ovshim" "$WORK/ov.log"; : > "$WORK/ov.log"
OUT=$(PATH="$WORK/ovshim:$PATH" bash "$TOOL" check "$WORK/ov" 2>&1); RC=$?
assert_rc 1 "an unrecorded oversized file"; assert_out "extra .marvin/agents/planted-big.md"
[ "$(grep -c 1100000 "$WORK/ov.log")" = 0 ]; chk $? "the oversized file was never fed to the hash tool"
[ "$(wc -l < "$WORK/ov.log" | tr -d ' ')" -ge 1 ]; chk $? "the ordinary files were still hashed (the shim is live)"
mk_repo "$WORK/ov2"; big_file "$WORK/ov2/.marvin/agents/guardrails.md"; : > "$WORK/ov.log"
OUT=$(PATH="$WORK/ovshim:$PATH" bash "$TOOL" check "$WORK/ov2" 2>&1); RC=$?
assert_rc 1 "a recorded file grown past the cap"; assert_out "changed .marvin/agents/guardrails.md"
[ "$(grep -c 1100000 "$WORK/ov.log")" = 0 ]; chk $? "grown file never fed to the hash tool"
mk_kit "$WORK/ov3"; big_file "$WORK/ov3/.marvin/agents/guardrails.md"
run "$TOOL" record "$WORK/ov3" 0.48.0; assert_rc 3 "record refuses an oversized covered file"
[ ! -e "$WORK/ov3/.marvin/kit-manifest" ]; chk $? "nothing written"

hd "manifest: extra reported before hashing"
mk_repo "$WORK/xb"; printf 'planted\n' > "$WORK/xb/.marvin/agents/planted.md"; rm "$WORK/xb/.marvin/agents/briefing.md"
hashlog_shim "$WORK/slowshim" "$WORK/slow.log" 5
start=$(date +%s)
OUT=$(PATH="$WORK/slowshim:$PATH" timeout 2 bash "$TOOL" check "$WORK/xb" 2>&1); RC=$?
end=$(date +%s)
[ "$RC" = 124 ]; chk $? "the slow hash path really timed out (rc $RC)"
assert_out "extra .marvin/agents/planted.md"; assert_out "missing .marvin/agents/briefing.md"

# ── mutations: each guard reverted alone; its fixture must fail ─────────────────────────────────
mutate() {  # mutate <name> <exact-line> <replacement> — writes $WORK/mut.sh, rc 1 when the line is absent
  MUT_T="$2" MUT_R="$3" awk '$0 == ENVIRON["MUT_T"] { print ENVIRON["MUT_R"]; n++; next } { print } END { exit(n ? 0 : 1) }' "$TOOL" > "$WORK/mut.sh" \
    || { bad "mutation $1: target line not found — fix this harness"; return 1; }
}
caught() { if [ "$1" = 0 ]; then ok "mutation $2 caught"; else bad "mutation $2 survived"; fi; }

hd "MUT1 the symlink refusal is dropped — 'symlink refused' must catch it"
if mutate symlink '  refuse_links || exit 3' '  :'; then
  mk_kit "$WORK/u1"; mv "$WORK/u1/.marvin/agents" "$WORK/u1/real-agents"; ln -s "$WORK/u1/real-agents" "$WORK/u1/.marvin/agents"
  run "$WORK/mut.sh" record "$WORK/u1" 0.48.0; [ "$RC" != 3 ]; caught $? MUT1-symlink
fi

hd "MUT2 the CRLF normalisation is dropped — 'line endings' must catch it"
if mutate crlf '    norm=$( { set -o pipefail; { LC_ALL=C sed "s/$CR\$//" | $HASH; } < "$1"; } 2>/dev/null ) || norm=""' '    norm=$( { set -o pipefail; $HASH < "$1"; } 2>/dev/null ) || norm=""'; then
  mk_repo "$WORK/u2"; sed $'s/$/\r/' "$WORK/u2/.marvin/agents/briefing.md" > "$WORK/crlf2" && cat "$WORK/crlf2" > "$WORK/u2/.marvin/agents/briefing.md"
  run "$WORK/mut.sh" check "$WORK/u2"; [ "$RC" != 0 ]; caught $? MUT2-crlf
fi

hd "MUT3 the manifest's CR stripping is dropped — 'line endings' must catch it"
if [ "$IS_WIN" = 1 ]; then ok "skipped MUT3: Git Bash's \$( ) already drops a CR before a LF, so the tool's own strip cannot be told apart"
elif mutate manifest-cr '  want=$(head -c "$MAX_MANIFEST" -- "$MANIFEST_REL" 2>/dev/null | tr -d "$CR" | scope_filter)' '  want=$(head -c "$MAX_MANIFEST" -- "$MANIFEST_REL" 2>/dev/null | scope_filter)'; then
  mk_repo "$WORK/u3"; sed $'s/$/\r/' "$WORK/u3/.marvin/kit-manifest" > "$WORK/crlf3" && cat "$WORK/crlf3" > "$WORK/u3/.marvin/kit-manifest"
  run "$WORK/mut.sh" check "$WORK/u3"; [ "$RC" != 0 ]; caught $? MUT3-manifest-cr
fi

hd "MUT4 the scope filter admits any path — 'hostile input' must catch it"
if mutate scope '    p != core && (index(p, agents) != 1 || p ~ /(^|\/)\.\.?(\/|$)/) { next }' '    0 { next }'; then
  run "$WORK/mut.sh" check "$WORK/x"; [ "$RC" != 0 ]; caught $? MUT4-scope
fi

hd "MUT5 the sort is dropped — 'record then check clean' must catch it"
if mutate sort '  } | LC_ALL=C sort' '  } | cat'; then
  mk_kit "$WORK/u5"; printf 'z\n' > "$WORK/u5/.marvin/agents/Zeta.md"   # NTFS lists it last (case-folded); C order puts it before briefing.md (AOS-227)
  bash "$WORK/mut.sh" record "$WORK/u5" 0.48.0 >/dev/null 2>&1
  b=$(sed -n '3,$p' "$WORK/u5/.marvin/kit-manifest" | cut -c67-)
  [ "$b" != "$(printf '%s\n' "$b" | LC_ALL=C sort)" ]; caught $? MUT5-sort
fi

hd "MUT7 the newline-name test is dropped from check — 'newline name is drift' must catch it"
if mutate newline '  [ -n "$(newline_names)" ] && pre=$(printf '"'"'%s\nextra %s'"'"' "$pre" "$AGENTS_REL")' '  :'; then
  run "$WORK/mut.sh" check "$WORK/nl2"; [ "$RC" != 1 ]; caught $? MUT7-newline
fi

hd "MUT8 check lists regular files only — 'fifo is drift' must catch it"
if mutate nondir '    if [ -d "$AGENTS_REL" ] && [ ! -L "$AGENTS_REL" ]; then find "$AGENTS_REL" ! -type d ! -path "*$NL*" -print 2>/dev/null; fi' '    if [ -d "$AGENTS_REL" ] && [ ! -L "$AGENTS_REL" ]; then find "$AGENTS_REL" -type f ! -path "*$NL*" -print 2>/dev/null; fi'; then
  run "$WORK/mut.sh" check "$WORK/ff"; [ "$RC" != 1 ]; caught $? MUT8-nondir
fi

hd "MUT6 a path reached only through a symlinked agents folder reads as missing, not changed — the check leg must catch it"
mk_repo "$WORK/u6"; mv "$WORK/u6/.marvin/agents" "$WORK/u6/real-agents"; ln -s "$WORK/u6/real-agents" "$WORK/u6/.marvin/agents"
run "$TOOL" check "$WORK/u6"; assert_rc 1 "fixture: a symlinked agents folder is drift"; assert_out "changed .marvin/agents/briefing.md"
if mutate nonreg '      if [ -e "$p" ] || [ -L "$p" ]; then kind=changed; fi' '      :'; then
  run "$WORK/mut.sh" check "$WORK/u6"; printf '%s\n' "$OUT" | grep -Fxq "changed .marvin/agents/briefing.md"; [ $? != 0 ]; caught $? MUT6-nonregular
fi

hd "MUT9 the unreadable refusal is dropped — 'unreadable file refuses record' must catch it"
if [ "$UNREADABLE_OK" = 1 ]; then
  if mutate unreadable '  if grep -q -- "^$NONREG  " "$tmp"; then rm -f -- "$tmp"; printf '"'"'%s\n'"'"' "marvin-kit-manifest: a covered file is unreadable; nothing recorded" >&2; exit 3; fi' '  :'; then
    mk_kit "$WORK/u9"; chmod 000 "$WORK/u9/.marvin/agents/briefing.md"
    run "$WORK/mut.sh" record "$WORK/u9" 0.48.0; [ "$RC" != 3 ]; caught $? MUT9-unreadable
    chmod 644 "$WORK/u9/.marvin/agents/briefing.md"
  fi
else ok "skipped on this host"; fi

hd "MUT10 a non-regular manifest reads as no manifest — 'a non-regular manifest path is drift' must catch it"
if mutate manifest-nonreg '  if [ -L "$MANIFEST_REL" ] || { [ -e "$MANIFEST_REL" ] && [ ! -f "$MANIFEST_REL" ]; }; then printf '"'"'changed %s\n'"'"' "$MANIFEST_REL"; exit 1; fi' '  if [ -L "$MANIFEST_REL" ]; then printf '"'"'changed %s\n'"'"' "$MANIFEST_REL"; exit 1; fi'; then
  mk_repo "$WORK/u10"; rm -f "$WORK/u10/.marvin/kit-manifest"; mkdir "$WORK/u10/.marvin/kit-manifest"
  run "$WORK/mut.sh" check "$WORK/u10"; [ "$RC" != 1 ]; caught $? MUT10-manifest-nonreg
fi

hd "MUT11 every file is normalised, CR or not — 'CRLF normalisation runs only for files that hold a CR' must catch it"
if mutate always-sed '  if [ "$2" = 1 ]; then' '  if :; then'; then
  mk_repo "$WORK/u11"; : > "$WORK/sed.log"
  OUT=$(PATH="$SHIM:$PATH" bash "$WORK/mut.sh" check "$WORK/u11" 2>&1); RC=$?
  [ -s "$WORK/sed.log" ]; caught $? MUT11-always-sed
fi

hd "MUT12 the unreadable-folder refusal is dropped from record — 'unreadable subdirectory refuses record' must catch it"
if [ "$UNREADABLE_DIR_OK" = 1 ]; then
  if mutate unreadable-dir-record '  [ -z "$(unreadable_dirs)" ] || { printf '"'"'%s\n'"'"' "marvin-kit-manifest: a covered file is unreadable; nothing recorded" >&2; exit 3; }' '  :'; then
    mk_kit "$WORK/u12"; chmod 000 "$WORK/u12/.marvin/agents/codex"
    run "$WORK/mut.sh" record "$WORK/u12" 0.48.0; [ "$RC" != 3 ]; caught $? MUT12-unreadable-dir-record
    chmod 755 "$WORK/u12/.marvin/agents/codex"
  fi
else ok "skipped on this host"; fi

hd "MUT13 check no longer names an unreadable folder — 'unreadable subdirectory is drift' must catch it"
if [ "$UNREADABLE_DIR_OK" = 1 ]; then
  if mutate unreadable-dir-check '  unread=$(unreadable_dirs)' '  unread=""'; then
    mk_repo "$WORK/u13"; chmod 000 "$WORK/u13/.marvin/agents/codex"
    run "$WORK/mut.sh" check "$WORK/u13"; [ "$OUT" != "changed .marvin/agents/codex" ]; caught $? MUT13-unreadable-dir-check
    chmod 755 "$WORK/u13/.marvin/agents/codex"
  fi
else ok "skipped on this host"; fi

hd "MUT14 the size cap is dropped — 'oversized file is drift without hashing' must catch it"
if mutate size-cap '    case "$NL$big$NL" in *"$NL$p$NL"*) printf '"'"'%s  %s\n'"'"' "$NONREG" "$p"; continue ;; esac  # over the cap: never opened' '    :'; then
  mk_repo "$WORK/u14"; big_file "$WORK/u14/.marvin/agents/guardrails.md"; : > "$WORK/ov.log"
  OUT=$(PATH="$WORK/ovshim:$PATH" bash "$WORK/mut.sh" check "$WORK/u14" 2>&1); RC=$?
  [ "$(grep -c 1100000 "$WORK/ov.log")" = 0 ]; caught $([ $? = 0 ] && echo 1 || echo 0) MUT14-size-cap
fi

hd "MUT15 names are reported only after hashing — 'extra reported before hashing' must catch it"
if mutate names-first '  if emit_drift "$pre"; then drift=1; fi' '  :'; then
  mk_repo "$WORK/u15"; printf 'planted\n' > "$WORK/u15/.marvin/agents/planted.md"
  OUT=$(PATH="$WORK/slowshim:$PATH" timeout 2 bash "$WORK/mut.sh" check "$WORK/u15" 2>&1); RC=$?
  printf '%s\n' "$OUT" | grep -Fxq "extra .marvin/agents/planted.md"; [ $? != 0 ]; caught $? MUT15-names-first
fi

printf '\n----\ntest-kit-manifest: %d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ] || exit 1
exit 0
