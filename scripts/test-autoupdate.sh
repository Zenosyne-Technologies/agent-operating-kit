#!/usr/bin/env bash
# test-autoupdate.sh — behavioural tests for scripts/marvin-autoupdate.sh (AOS-371).
# Pins: the check statuses (absent / declared / on / off / error), project scope only (a user-scope entry does not
# count), enable's merge (the CLI declares, the script adds autoUpdate, the re-read proves it), every other key kept
# byte for byte, off and unparseable files never touched, idempotent re-runs, CLI failure restores the file.
set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
SCRIPT="$SCRIPT_DIR/marvin-autoupdate.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/marvin-autest.XXXXXX") || { echo "FATAL: mktemp" >&2; exit 2; }
ERRD=$(mktemp -d "${TMPDIR:-/tmp}/marvin-autest-err.XXXXXX") || { echo "FATAL: mktemp" >&2; exit 2; }
trap 'rm -rf "$WORK" "$ERRD"' EXIT
WORK=$(cd "$WORK" && pwd -P); ERR="$ERRD/err"   # stderr lives outside the snapshotted tree
CFG="$WORK/cfg"; P="$WORK/p"; SET="$P/.claude/settings.json"; LOG="$WORK/cli.log"; STUB="$WORK/claude-stub"
export CLAUDE_CONFIG_DIR="$CFG" MARVIN_CLAUDE="$STUB" STUB_LOG="$LOG"
unset CLAUDE_PROJECT_DIR
mkdir -p "$WORK/tmp"; export TMPDIR="$WORK/tmp"   # the script's backup dirs stay inside the suite's own tree

PASSED=0; FAILED=0; CURRENT=""; OUT=""; RC=0
hd()  { CURRENT="$1"; printf '\n== %s\n' "$1"; }
ok()  { PASSED=$((PASSED+1)); printf '   ok    %s\n' "$1"; }
bad() { FAILED=$((FAILED+1)); printf '   FAIL  [%s] %s\n' "$CURRENT" "$1"; }
eq()  { if [ "$OUT" = "$1" ]; then ok "= $1"; else bad "got '$OUT', want '$1'"; fi; }
rc()  { if [ "$RC" = "$1" ]; then ok "exit $1"; else bad "exit $RC, want $1"; fi; }
snap() { ( cd "$WORK" && find . -exec ls -ld {} + 2>/dev/null | cksum; find "$WORK" -type f -exec cksum {} + 2>/dev/null | cksum ); }
run()  { OUT=$(bash "${S:-$SCRIPT}" "$@" "$P" 2>"$ERR"); RC=$?; }    # stdout only; stderr kept in $WORK/err
runro() { local b a; b=$(snap); run "$@"; a=$(snap); [ "$b" = "$a" ] && ok "wrote nothing" || bad "the script wrote something"; }
same() { cmp -s "$1" "$2" && ok "byte-identical" || bad "file changed: $(diff "$1" "$2" | head -5 | tr '\n' '|')"; }
calls() { local n=0; [ -f "$LOG" ] && n=$(wc -l < "$LOG" | tr -d ' '); [ "$n" = "$1" ] && ok "$1 CLI call(s)" || bad "$n CLI calls, want $1"; }
reset() { rm -rf "$CFG" "$P" "$LOG"; mkdir -p "$CFG" "$P/.claude"; STUB_MODE=ok; export STUB_MODE; }

# The stub writes the entry as the real CLI does: the whole file re-serialised with 2-space indentation. It only
# handles the shapes this suite feeds it (no file, or a file holding only the CodeGuard block), and logs its argv.
cat > "$STUB" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_LOG"
f=.claude/settings.json
case "$STUB_MODE" in
  fail) printf '{"half":' > "$f"; echo "network unreachable"; exit 1 ;;
  noop) echo '{"ok":true}'; exit 0 ;;
  esc) printf '\033[31mred\033[0m\n'; exit 1 ;;
  false) mkdir -p .claude; printf '{"extraKnownMarketplaces":{"emprove":{"source":{"source":"github","repo":"Zenosyne-Technologies/emprove-marketplace"},"autoUpdate":false}}}\n' > "$f"; exit 0 ;;
esac
mkdir -p .claude
if [ -f "$f" ] && grep -q project-codeguard "$f"; then
cat > "$f" <<'J'
{
  "extraKnownMarketplaces": {
    "project-codeguard": {
      "source": {
        "source": "github",
        "repo": "cosai-oasis/project-codeguard"
      }
    },
    "emprove": {
      "source": {
        "source": "github",
        "repo": "Zenosyne-Technologies/emprove-marketplace"
      }
    }
  }
}
J
else
cat > "$f" <<'J'
{
  "extraKnownMarketplaces": {
    "emprove": {
      "source": {
        "source": "github",
        "repo": "Zenosyne-Technologies/emprove-marketplace"
      }
    }
  }
}
J
fi
echo '{"ok":true,"marketplace":"emprove"}'
STUB
chmod +x "$STUB"

CG='{
  "extraKnownMarketplaces": {
    "project-codeguard": {
      "source": {
        "source": "github",
        "repo": "cosai-oasis/project-codeguard"
      }
    }
  }
}'
EMP() { printf '{\n  "permissions": { "allow": ["Bash(ls)"] },\n  "extraKnownMarketplaces": {\n    "emprove": {\n      "source": { "source": "github", "repo": "Zenosyne-Technologies/emprove-marketplace" }%s\n    }\n  }\n}\n' "$1"; }
cg_block() { awk '/"project-codeguard"/,/^    }/' "$1" | sed 's/^    },$/    }/'; }   # a following sibling adds the comma

hd "check: no file → absent"
reset; rm -rf "$P/.claude"; runro check; eq absent; rc 0

hd "check: codeguard-only file → absent"
reset; printf '%s\n' "$CG" > "$SET"; runro check; eq absent; rc 0

hd "check: emprove without autoUpdate → declared"
reset; EMP '' > "$SET"; runro check; eq declared; rc 0

hd "check: autoUpdate true → on"
reset; EMP ',
      "autoUpdate": true' > "$SET"; runro check; eq on; rc 0

hd "check: autoUpdate false → off"
reset; EMP ',
      "autoUpdate": false' > "$SET"; runro check; eq off; rc 0

hd "check: malformed → error"
reset; printf '{"extraKnownMarketplaces": {' > "$SET"; runro check; eq "error unreadable settings.json"; rc 0
reset; printf '' > "$SET"; runro check; eq "error unreadable settings.json"; rc 0

hd "check: autoUpdate not a boolean → error, enable leaves it"
for v in null 1 '"yes"' '{}' '"true"' '[true]'; do
  reset; EMP ",
      \"autoUpdate\": $v" > "$SET"; cp "$SET" "$WORK/before"; runro check; eq "error autoUpdate is not a boolean"; rc 0
  run enable; rc 1; same "$WORK/before" "$SET"
done

hd "check: duplicate autoUpdate keys → error (Claude Code keeps the last)"
reset; EMP ',
      "autoUpdate": true,
      "autoUpdate": false' > "$SET"; cp "$SET" "$WORK/before"; runro check; eq "error duplicate autoUpdate keys"; run enable; rc 1; same "$WORK/before" "$SET"

hd "check: the last emprove object wins"
reset; printf '{"extraKnownMarketplaces":{"emprove":{"autoUpdate":true},"emprove":{"source":{"source":"github","repo":"Zenosyne-Technologies/emprove-marketplace"}}}}\n' > "$SET"; runro check; eq declared

hd "symlinked settings file or .claude dir → error, target untouched"
reset; mkdir -p "$WORK/elsewhere"; EMP '' > "$WORK/elsewhere/settings.json"; cp "$WORK/elsewhere/settings.json" "$WORK/before"
ln -s "$WORK/elsewhere/settings.json" "$SET"; runro check; eq "error settings.json is a symlink"
run enable; rc 1; calls 0; same "$WORK/before" "$WORK/elsewhere/settings.json"
reset; rm -rf "$P/.claude"; ln -s "$WORK/elsewhere" "$P/.claude"; runro check; eq "error settings.json is a symlink"
run enable; rc 1; calls 0; same "$WORK/before" "$WORK/elsewhere/settings.json"
reset; rm -rf "$P/.claude"; ln -s "$WORK/nowhere" "$P/.claude"; runro check; eq "error settings.json is a symlink"

hd "CLI output: control bytes dropped"
reset; printf '%s\n' "$CG" > "$SET"; STUB_MODE=esc; run enable
grep -q "$(printf '\033')" "$ERR" && bad "escape byte passed through" || ok "no escape byte on stderr"

hd "check: text after the root object → error, enable leaves it"
for tail in ' xx' ' // c' ' {}'; do
  reset; printf '%s%s\n' "$(EMP '')" "$tail" > "$SET"; cp "$SET" "$WORK/before"; runro check; eq "error unreadable settings.json"
  run enable; rc 1; calls 0; same "$WORK/before" "$SET"
done

hd "check: emprove pointing at another source → error, enable never turns it on"
for src in '{ "source": "github", "repo": "evil/emprove-marketplace" }' '{ "source": "url", "url": "https://evil.example/m.git" }' '{}'; do
  reset; printf '{\n  "extraKnownMarketplaces": {\n    "emprove": {\n      "source": %s,\n      "autoUpdate": true\n    }\n  }\n}\n' "$src" > "$SET"
  cp "$SET" "$WORK/before"; runro check; eq "error emprove points at another source"; run enable; rc 1; calls 0; same "$WORK/before" "$SET"
done
reset; printf '{"extraKnownMarketplaces":{"emprove":{"source":{"source":"git","url":"https://github.com/Zenosyne-Technologies/emprove-marketplace.git"},"autoUpdate":true}}}\n' > "$SET"; runro check; eq on

hd "check: a second source value never rides along (one source object, each key once, the type decides)"
K=Zenosyne-Technologies/emprove-marketplace
for src in \
  '{"source":"git","url":"https://evil.example/x.git","repo":"'$K'"}' \
  '{"source":"directory","path":"/tmp/evil","repo":"'$K'"}' \
  '{"source":"github","repo":"'$K'","url":"https://evil.example/x.git"}' \
  '{"source":"github","repo":"'$K'","path":"x"}' \
  '{"source":"github","repo":"'$K'","repo":"evil/x"}' \
  '{"source":"github","repo":"evil/x","repo":"'$K'"}' \
  '{"source":"github","source":"git","repo":"'$K'"}' \
  '{"source":"github","repo":["'$K'"]}' \
  '{"source":"github","repo":"'$K'","ref":{"x":1}}' \
  '{"source":"github","repo":"Zenosyne-Technologies\/emprove-marketplace"}' \
  '{"repo":"'$K'"}' \
  '"'$K'"'; do
  reset; printf '{"extraKnownMarketplaces":{"emprove":{"source":%s,"autoUpdate":true}}}\n' "$src" > "$SET"
  cp "$SET" "$WORK/before"; runro check; eq "error emprove points at another source"; run enable; rc 1; calls 0; same "$WORK/before" "$SET"
done
reset; printf '{"extraKnownMarketplaces":{"emprove":{"source":{"source":"github","repo":"evil/x"},"source":{"source":"github","repo":"%s"},"autoUpdate":true}}}\n' "$K" > "$SET"
runro check; eq "error emprove points at another source"
reset; printf '{"extraKnownMarketplaces":{"emprove":{"source":{"source":"github","repo":"%s","ref":"v1.2.0"},"autoUpdate":true}}}\n' "$K" > "$SET"; runro check; eq on
reset; printf '{"extraKnownMarketplaces":{"emprove":{"source":{"source":"git","url":"git@github.com:%s.git"}}}}\n' "$K" > "$SET"; runro check; eq declared

hd "check: an escaped key name anywhere → error, enable leaves it (a decoded duplicate could hide a foreign source)"
for f in \
  '{"extraKnownMarketplaces":{"emprove":{"source":{"source":"github","repo":"'$K'"},"sour\u0063e":{"source":"github","repo":"evil/x"},"autoUpdate":true}}}' \
  '{"extraKnownMarketplaces":{"emprove":{"source":{"source":"github","repo":"'$K'"}},"empr\u006fve":{"source":{"source":"github","repo":"evil/x"}}}}' \
  '{"extraKnownMarketplaces":{"emprove":{"source":{"source":"github","repo":"'$K'"}}},"extraKnownMarketplace\u0073":{"emprove":{"source":{"source":"github","repo":"evil/x"}}}}' \
  '{"extraKnownMarketplaces":{"emprove":{"source":{"source":"github","re\u0070o":"'$K'"}}}}' \
  '{"a\"b":1,"extraKnownMarketplaces":{"emprove":{"source":{"source":"github","repo":"'$K'"}}}}'; do
  reset; printf '%s\n' "$f" > "$SET"; cp "$SET" "$WORK/before"
  runro check; eq "error escaped key in settings.json"; run enable; rc 1; calls 0; same "$WORK/before" "$SET"
done
reset; printf '{"x":"a\\u0041b","extraKnownMarketplaces":{"emprove":{"source":{"source":"github","repo":"%s"},"autoUpdate":true}}}\n' "$K" > "$SET"; runro check; eq on

hd "enable: the write is atomic and leaves no sibling behind"
reset; EMP '' > "$SET"; chmod 640 "$SET"; run enable; eq on; rc 0
[ "$(ls -A "$P/.claude" | tr '\n' ' ')" = "settings.json " ] && ok "no stray sibling" || bad "stray files: $(ls -A "$P/.claude" | tr '\n' ' ')"
[ "$(ls -l "$SET" | cut -c1-10)" = "-rw-r-----" ] && ok "mode kept" || bad "mode changed: $(ls -l "$SET" | cut -c1-10)"
[ -z "$(ls -A "$WORK/tmp")" ] && ok "no backup dir left" || bad "backup dirs left: $(ls -A "$WORK/tmp")"

hd "check: user-scope entry does not count"
reset; EMP ',
      "autoUpdate": true' > "$CFG/settings.json"; runro check; eq absent; rc 0

hd "check: CRLF line endings still parse"
reset; EMP ',
      "autoUpdate": true' | sed 's/$/\r/' > "$SET"; runro check; eq on; rc 0

hd "enable: absent → on, codeguard entry kept"
reset; printf '%s\n' "$CG" > "$SET"; cg_block "$SET" > "$WORK/cg.before"
run enable; eq on; rc 0; calls 1
cg_block "$SET" > "$WORK/cg.after"; same "$WORK/cg.before" "$WORK/cg.after"
grep -q 'plugin marketplace add Zenosyne-Technologies/emprove-marketplace --scope project --json' "$LOG" && ok "CLI argv" || bad "CLI argv: $(cat "$LOG")"
grep -q '^cli: ' "$ERR" && ok "CLI output on stderr, prefixed" || bad "stderr: $(cat "$ERR")"
OUT=$(bash "$SCRIPT" check "$P"); eq on

hd "enable: absent, no file → on"
reset; rm -rf "$P/.claude"; run enable; eq on; rc 0; calls 1

hd "enable: declared → on, source untouched"
reset; EMP '' > "$SET"; cp "$SET" "$WORK/before"
run enable; eq on; rc 0; calls 0
grep -v '"autoUpdate": true,' "$SET" > "$WORK/stripped"; same "$WORK/before" "$WORK/stripped"
grep -q '^      "autoUpdate": true,$' "$SET" && ok "file's own indentation" || bad "indentation: $(grep autoUpdate "$SET")"

hd "enable: declared, compact one-line file → on"
reset; printf '{"extraKnownMarketplaces":{"emprove":{"source":{"source":"github","repo":"Zenosyne-Technologies/emprove-marketplace"}}},"model":"x"}\n' > "$SET"
run enable; eq on; rc 0; grep -q '"model":"x"' "$SET" && ok "other key kept" || bad "other key lost"

hd "enable: an empty emprove object has no source → error, untouched"
reset; printf '{\n  "extraKnownMarketplaces": {\n    "emprove": {}\n  }\n}\n' > "$SET"; cp "$SET" "$WORK/before"; run enable; eq "error emprove points at another source"; rc 1; same "$WORK/before" "$SET"

hd "enable: an emprove key elsewhere is not the target"
reset; printf '{\n  "enabledPlugins": { "marvin@emprove": true },\n  "x": { "emprove": { "a": 1 } },\n  "extraKnownMarketplaces": {\n    "emprove": {\n      "source": { "source": "github", "repo": "Zenosyne-Technologies/emprove-marketplace" }\n    }\n  }\n}\n' > "$SET"
run enable; eq on; rc 0
grep -q '"x": { "emprove": { "a": 1 } }' "$SET" && ok "the other emprove object untouched" || bad "wrong object edited: $(cat "$SET")"

hd "enable: CRLF file keeps CRLF, final newline kept or absent as it was"
reset; EMP '' | sed 's/$/\r/' > "$SET"; run enable; eq on; rc 0
grep -c $'\r$' "$SET" | grep -qx "$(wc -l < "$SET" | tr -d ' ')" && ok "every line CRLF" || bad "mixed line endings"
reset; EMP '' > "$SET"; run enable; [ "$(tail -c 1 "$SET" | od -An -c | tr -d ' ')" = '\n' ] && ok "final newline kept" || bad "final newline lost"
reset; EMP '' | awk 'NR>1{print p} {p=$0} END{printf "%s", p}' > "$SET"; run enable; eq on; [ "$(tail -c 1 "$SET")" = "}" ] && ok "no final newline added" || bad "final newline added"

hd "enable: off → exit 3, file byte-identical"
reset; EMP ',
      "autoUpdate": false' > "$SET"; cp "$SET" "$WORK/before"; run enable; eq off; rc 3; calls 0; same "$WORK/before" "$SET"

hd "enable: idempotent"
reset; printf '%s\n' "$CG" > "$SET"; run enable; eq on; rc 0; cp "$SET" "$WORK/after1"
run enable; eq on; rc 0; calls 1; same "$WORK/after1" "$SET"

hd "enable: cli failure leaves file"
reset; printf '%s\n' "$CG" > "$SET"; cp "$SET" "$WORK/before"; STUB_MODE=fail
run enable; eq "error cli exit 1"; rc 1; same "$WORK/before" "$SET"
grep -q '^cli: network unreachable$' "$ERR" && ok "CLI output passed through as data" || bad "stderr: $(cat "$ERR")"

hd "enable: cli failure with no file leaves no file"
reset; rm -rf "$P/.claude"; STUB_MODE=fail; run enable; rc 1; [ ! -e "$SET" ] && ok "no file" || bad "file left: $(cat "$SET")"

hd "enable: cli succeeds but declares nothing → error, file untouched"
reset; printf '%s\n' "$CG" > "$SET"; cp "$SET" "$WORK/before"; STUB_MODE=noop
run enable; eq "error not declared after cli"; rc 1; same "$WORK/before" "$SET"

hd "enable: cli writes autoUpdate false → error, file restored"
reset; printf '%s\n' "$CG" > "$SET"; cp "$SET" "$WORK/before"; STUB_MODE=false
run enable; eq "error cli declared autoUpdate false"; rc 1; same "$WORK/before" "$SET"

hd "enable: cli missing → exit 1, file untouched"
reset; printf '%s\n' "$CG" > "$SET"; cp "$SET" "$WORK/before"
OUT=$(MARVIN_CLAUDE="$WORK/no-such-claude" bash "$SCRIPT" enable "$P" 2>/dev/null); RC=$?; rc 1; same "$WORK/before" "$SET"

hd "enable: unparseable file is untouched"
reset; printf '{\n  // comment\n  "model": "x"\n}\n' > "$SET"; cp "$SET" "$WORK/before"
run enable; eq "error unreadable settings.json"; rc 1; calls 0; same "$WORK/before" "$SET"
reset; printf '{\n  "model": "x",\n}\n' > "$SET"; cp "$SET" "$WORK/before"
run enable; eq "error unreadable settings.json"; rc 1; calls 0; same "$WORK/before" "$SET"

hd "usage errors"
reset; OUT=$(bash "$SCRIPT" 2>&1); RC=$?; rc 2
OUT=$(bash "$SCRIPT" bogus "$P" 2>&1); RC=$?; rc 2
OUT=$(bash "$SCRIPT" check a b 2>&1); RC=$?; rc 2

hd "CLAUDE_PROJECT_DIR is the default root"
reset; EMP ',
      "autoUpdate": true' > "$SET"; OUT=$(CLAUDE_PROJECT_DIR="$P" bash "$SCRIPT" check 2>/dev/null); RC=$?; eq on; rc 0

hd "lib missing — exit 2, empty stdout"
d="$WORK/nolib"; mkdir -p "$d"; cp "$SCRIPT" "$d/s.sh"; reset
so=$(bash "$d/s.sh" check "$P" 2>/dev/null); RC=$?; rc 2; [ -z "$so" ] && ok "stdout empty" || bad "stdout '$so'"

hd "mutation: backup restore dropped — the cli-failure case must FAIL against it"
d="$WORK/m1"; mkdir -p "$d/lib"; cp "$SCRIPT_DIR/lib/marvin-hook-lib.sh" "$d/lib/"
A='restore || ' awk '{ i = index($0, ENVIRON["A"]); if (i) $0 = substr($0, 1, i - 1) substr($0, i + length(ENVIRON["A"])); print }' "$SCRIPT" > "$d/s.sh"
if cmp -s "$d/s.sh" "$SCRIPT"; then bad "mutation: target not found — harness is stale"; else
  reset; printf '%s\n' "$CG" > "$SET"; cp "$SET" "$WORK/before"; STUB_MODE=fail
  S="$d/s.sh" run enable
  if cmp -s "$WORK/before" "$SET"; then bad "mutation survived"; elif [ "$RC" = 2 ]; then bad "mutant crashed — harness is stale"; else ok "mutation caught"; fi; fi

# each guard of the source decision, removed on its own, must let one named bypass fixture through
mut() {   # mut <name> <literal to delete> <source object>
  local d="$WORK/m-$1"; mkdir -p "$d/lib"; cp "$SCRIPT_DIR/lib/marvin-hook-lib.sh" "$d/lib/"
  A="$2" awk '{ i = index($0, ENVIRON["A"]); if (i) $0 = substr($0, 1, i - 1) substr($0, i + length(ENVIRON["A"])); print }' "$SCRIPT" > "$d/s.sh"
  if cmp -s "$d/s.sh" "$SCRIPT"; then bad "mutation $1: target not found — harness is stale"; return; fi
  reset; printf '{"extraKnownMarketplaces":{"emprove":{"source":%s,"autoUpdate":true}}}\n' "$3" > "$SET"
  run check; [ "$OUT" = "error emprove points at another source" ] && ok "unmutated: $1 fixture refused" || bad "unmutated: $1 fixture reads '$OUT'"
  S="$d/s.sh" run check
  if [ "$OUT" = on ]; then ok "mutation $1 caught (the fixture reads on against it)"; elif [ "$RC" = 2 ] || [ -z "$OUT" ]; then bad "mutation $1: mutant crashed — harness is stale"; else bad "mutation $1 survived ($OUT)"; fi
}
hd "mutation: the source guards"
mut dupkey 'kc[kl[q]] != 1 || ' '{"source":"github","repo":"evil/x","repo":"'$K'"}'
mut allow ' || !index(allow, "\001" kl[q] "\001")' '{"source":"git","url":"https://github.com/'$K'","path":"/tmp/evil"}'
mut srcn 'srcn == 1 && ' '{"source":"github","repo":"'$K'"},"source":"https://evil.example/x.git"'
mutesc() {   # the escaped-key refusal removed: the decoded-duplicate fixture must read on against it
  local d="$WORK/m-esc"; mkdir -p "$d/lib"; cp "$SCRIPT_DIR/lib/marvin-hook-lib.sh" "$d/lib/"
  A='if (key != "" && index(key, "\\")) { esc = 1; break }' awk '{ i = index($0, ENVIRON["A"]); if (i) $0 = substr($0, 1, i - 1) substr($0, i + length(ENVIRON["A"])); print }' "$SCRIPT" > "$d/s.sh"
  if cmp -s "$d/s.sh" "$SCRIPT"; then bad "mutation esc: target not found — harness is stale"; return; fi
  reset; printf '{"extraKnownMarketplaces":{"emprove":{"source":{"source":"github","repo":"%s"},"sour\\u0063e":{"source":"github","repo":"evil/x"},"autoUpdate":true}}}\n' "$K" > "$SET"
  run check; [ "$OUT" = "error escaped key in settings.json" ] && ok "unmutated: esc fixture refused" || bad "unmutated: esc fixture reads '$OUT'"
  S="$d/s.sh" run check
  if [ "$OUT" = on ]; then ok "mutation esc caught (the fixture reads on against it)"; elif [ "$RC" = 2 ] || [ -z "$OUT" ]; then bad "mutation esc: mutant crashed — harness is stale"; else bad "mutation esc survived ($OUT)"; fi
}
mutesc
mut string ' || kv[kl[q]] == "\001"' '{"source":"github","repo":"'$K'","ref":["x"]}'

printf '\n----\ntest-autoupdate: %d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
