#!/usr/bin/env bash
# test-persona-scope.sh — behavioural tests for scripts/marvin-persona-scope.sh (PreToolUse, v0.48.0, AOS-351).
# Pins: marvin:* sub-agents only (no agent_type = the orchestrator, silent); rule 1 — the read-only personas
# (validator-completion|security|visual, researcher) write only .marvin/runs/** (the researcher also
# .docs/researches/**) through Write/Edit/MultiEdit/NotebookEdit or explicit Bash write syntax, test runners
# and builds pass; rule 2 — no marvin:* persona writes an agent-config path (.claude/**, .mcp.json, root
# CLAUDE*.md / AGENTS.md, .marvin/** outside runs/ and reports/, .docs/information/**), classified relative
# to the checkout that holds the path (a worktree under .claude/worktrees/ is product code); rule 3 — no
# marvin:* persona reads a credential path (Read, Grep, Bash); interpreters near a guarded path fail closed;
# paths normalise (./, absolute, .., symlinked ancestor); persona_scope block|advise|off, absent or empty =
# advise, unknown = block; non-Marvin and malformed input silent; constant reason text, never an echo; never
# writes; exit 0. Mutation block at the end. bash 3.2 + POSIX awk; python3 optional.
set -uo pipefail
SCRIPT_DIR=$(cd "$(dirname "$0")" && pwd)
HOOK="$SCRIPT_DIR/marvin-persona-scope.sh"; LIB="$SCRIPT_DIR/lib/marvin-hook-lib.sh"
WORK=$(mktemp -d "${TMPDIR:-/tmp}/marvin-pstest.XXXXXX") || { echo "FATAL: mktemp" >&2; exit 2; }
WORK=$(cd -P "$WORK" && pwd -P)
trap 'rm -rf "$WORK"' EXIT

PASSED=0; FAILED=0; CURRENT=""; OUT=""; RC=0
hd()  { CURRENT="$1"; printf '\n== %s\n' "$1"; }
ok()  { PASSED=$((PASSED+1)); printf '   ok    %s\n' "$1"; }
bad() { FAILED=$((FAILED+1)); printf '   FAIL  [%s] %s\n' "$CURRENT" "$1"; }
assert_out()   { if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then ok "out has: $1"; else bad "out lacks: $1"; fi; }
assert_no()    { if printf '%s\n' "$OUT" | grep -Fq -- "$1"; then bad "out must not have: $1"; else ok "out free of: $1"; fi; }
assert_json()  {
  local v
  if command -v python3 >/dev/null 2>&1; then
    v=$(printf '%s' "$OUT" | python3 -c 'import json,sys; print(json.load(sys.stdin)["hookSpecificOutput"]["hookEventName"])' 2>/dev/null)
  else
    v=$(. "$LIB"; printf '%s' "$OUT" | mh_get hookSpecificOutput.hookEventName)
  fi
  if [ "$v" = PreToolUse ]; then ok "valid JSON"; else bad "not valid JSON"; fi
}
jstr() {  # JSON string literal of $1: escapes \ " tab, joins lines with \n
  printf '%s' "$1" | LC_ALL=C awk 'BEGIN { printf "\"" }
    { if (NR > 1) printf "\\n"; o = ""
      for (i = 1; i <= length($0); i++) { c = substr($0, i, 1)
        if (c == "\\") c = "\\\\"; else if (c == "\"") c = "\\\""; else if (c == "\t") c = "\\t"; o = o c }
      printf "%s", o }
    END { printf "\"" }'
}

H="$WORK/home"; mkdir -p "$H/.ssh" "$H/.aws" "$H/.config/gh" "$H/Library/Keychains"
: > "$H/.ssh/id_ed25519"; : > "$H/.aws/credentials"; : > "$H/.config/gh/hosts.yml"
mkproj() {  # mkproj <dir> <frontmatter line|""> — a Marvin checkout (a .git dir marks its root)
  rm -rf "$1"; mkdir -p "$1/.marvin/runs" "$1/.git" "$1/src"
  { printf -- '---\nkit_version: 0.48.0\n'; [ -n "$2" ] && printf '%s\n' "$2"; printf -- '---\n'; } > "$1/.marvin/PROJECT-INFO.md"
}
P="$WORK/p"; mkproj "$P" 'persona_scope: block'

# pre_in <tool> <tool_input JSON> [agent_type|-] [cwd]
pre_in() {
  local at=""
  [ "${3:-marvin:developer}" = - ] || at=$(printf ',"agent_id":"a1","agent_type":"%s"' "${3:-marvin:developer}")
  printf '{"session_id":"s","transcript_path":"%s/t.jsonl","cwd":"%s"%s,"hook_event_name":"PreToolUse","tool_name":"%s","tool_input":%s}' \
    "$WORK" "${4:-$P}" "$at" "$1" "$2"
}
run() {  # run <project> <stdin> — sets OUT, RC; HOOKX overrides the hook
  OUT=$(printf '%s' "$2" | HOME="$H" CLAUDE_PROJECT_DIR="$1" bash "${HOOKX:-$HOOK}" 2>&1); RC=$?
}
fp()   { printf '{"file_path":%s,"content":"x"}' "$(jstr "$1")"; }
cmdj() { printf '{"command":%s,"description":"d"}' "$(jstr "$1")"; }
# call <tool> <path-or-command> <agent_type> [cwd] [project]
call() {
  local ti
  case "$1" in
    Bash) ti=$(cmdj "$2") ;;
    Grep) ti=$(printf '{"pattern":"x","path":%s}' "$(jstr "$2")") ;;
    NotebookEdit) ti=$(printf '{"notebook_path":%s,"new_source":"x"}' "$(jstr "$2")") ;;
    *) ti=$(fp "$2") ;;
  esac
  run "${5:-$P}" "$(pre_in "$1" "$ti" "$3" "${4:-$P}")"
}
deny()  {  # deny <rule n> <tool> <arg> <agent> [cwd] [project]
  call "$2" "$3" "$4" "${5:-$P}" "${6:-$P}"
  if [ "$RC" = 0 ] && printf '%s' "$OUT" | grep -Fq '"permissionDecision":"deny"' && printf '%s' "$OUT" | grep -Fq "rule $1"; then
    ok "deny rule $1: $2 $3 ($4)"; else bad "not denied (rule $1, exit $RC): $2 $3 ($4) -> $(printf '%s' "$OUT" | head -c 120)"; fi
}
allow() {  # allow <tool> <arg> <agent> [cwd] [project]
  call "$1" "$2" "$3" "${4:-$P}" "${5:-$P}"
  if [ "$RC" = 0 ] && [ -z "$OUT" ]; then ok "allow: $1 $2 ($3)"; else bad "not allowed (exit $RC): $1 $2 ($3) -> $(printf '%s' "$OUT" | head -c 160)"; fi
}
VC=marvin:validator-completion; VS=marvin:validator-security; VV=marvin:validator-visual; RS=marvin:researcher; DV=marvin:developer

hd "scope: rule1 validator write outside runs denied"
deny 1 Write src/a.ts "$VS"
deny 1 Edit src/a.ts "$VC"
deny 1 MultiEdit "$P/src/a.ts" "$VV"
deny 1 NotebookEdit src/n.ipynb "$RS"
deny 1 Write README.md "$VC"
call Write src/a.ts "$VS"; assert_json; assert_out "persona_scope"

hd "scope: rule1 validator write in runs allowed"
for a in "$VC" "$VS" "$VV" "$RS"; do allow Write .marvin/runs/x/AOS-1/r.md "$a"; done
allow Write "$P/.marvin/runs/s1/AOS-1/AOS-1-validator.md" "$VC"
allow Bash 'mkdir -p .marvin/runs/s1/AOS-1 && cat > .marvin/runs/s1/AOS-1/r.md <<EOF
evidence: echo x > src/a and rm -rf src, git commit -m x
EOF' "$VC"

hd "scope: rule1 bash write syntax denied"
for c in 'echo x > src/a' 'tee src/a' 'cp a src/b' 'sed -i s/a/b/ src/a' 'git commit -m x' 'git checkout main' \
  'printf x >> src/a' 'echo x &> src/a' 'echo x 1>src/a' 'mv a b' 'rm -f src/a' 'mkdir src/x' 'touch src/a' \
  'git reset --hard' 'git push' 'git stash' 'git -C src clean -fd' 'cd src && echo x > a' 'npm test | tee out.log' \
  "sed -i '' s/a/b/ src/a" 'perl -pi -e s/a/b/ src/a' 'dd if=/dev/zero of=src/a' 'ln -s x src/y' 'truncate -s 0 src/a' \
  'sudo tee src/a' 'git merge x' 'git rebase main' 'git apply p.diff'; do
  deny 1 Bash "$c" "$VC"; done

hd "scope: validator test runners pass"
for c in 'npm test' 'pytest -q' 'go test ./...' 'make check' 'bash scripts/test-x.sh' 'npm test 2>&1' \
  'npm test > /dev/null 2>&1' 'pytest -q 2>&1 | tail -5' 'go test ./... > /tmp/go-test.log 2>&1' 'git status' \
  'git log --oneline -5' 'git diff HEAD~1' 'git stash list' 'git show HEAD:src/a.ts' 'npx playwright test' \
  'cargo test' 'bundle exec rspec' './gradlew test' 'cat src/a.ts | grep -n x' 'ls -la .marvin/runs'; do
  allow Bash "$c" "$VC"; done

hd "scope: rule1 researcher memo allowed"
allow Write .docs/researches/AOS-1-solution.md "$RS"
allow Edit .docs/researches/index.md "$RS"
allow Bash 'cat > .docs/researches/AOS-1-validation.md <<EOF
memo
EOF' "$RS"

hd "scope: rule1 validator cannot write researches"
deny 1 Write .docs/researches/AOS-1-solution.md "$VC"
deny 1 Bash 'echo row >> .docs/researches/index.md' "$VS"

hd "scope: rule2 agent-config write denied"
for f in .claude/settings.json .mcp.json CLAUDE.md .marvin/agents/briefing.md .docs/information/x.md AGENTS.md \
  CLAUDE.local.md .claude/agents/x.md .marvin/PROJECT-INFO.md .marvin/kit-manifest .marvin/CLAUDE.marvin.md; do
  deny 2 Write "$f" "$DV"; done
deny 2 Edit .claude/settings.json marvin:ponytail
deny 2 Write .mcp.json marvin:documenter
deny 2 Write .mcp.json marvin:codex
deny 2 Write .claude/settings.local.json marvin:escalation-max
for c in 'echo x > .claude/settings.json' 'sed -i s/a/b/ CLAUDE.md' 'rm -rf .marvin/agents' 'cp x .mcp.json' \
  'tee -a .docs/information/rules.md' 'mv x AGENTS.md' 'git checkout -- .claude/settings.json' 'mkdir -p .claude/hooks' \
  "echo x > '.claude/settings.json'" 'echo x > .cl""aude/settings.json' 'cd .claude && echo x > settings.json' \
  'chmod +x .claude/hooks/h.sh'; do
  deny 2 Bash "$c" "$DV"; done

hd "scope: rule2 product agents dir allowed"
for f in agents/foo.md src/agents/x.ts skills/a/SKILL.md; do allow Write "$f" "$DV"; done

hd "scope: rule2 run reports allowed"
allow Write .marvin/runs/x/AOS-1/r.md "$DV"
allow Bash 'echo x > .marvin/runs/x/AOS-1/r.md' marvin:developer-micro

hd "scope: rule2 reports allowed"
allow Write .marvin/reports/2026-12-01-stats.json "$DV"
allow Write .marvin/reports/2026-12-01-stats.json marvin:ponytail

hd "scope: rule2 root CLAUDE only"
allow Write docs/CLAUDE.md "$DV"
allow Write pkg/AGENTS.md "$DV"
allow Write src/.claude-notes.md "$DV"
deny 2 Write CLAUDE.local.md "$DV"

hd "scope: developer builds product code"
for c in 'npm install' 'git commit -m "fix: .env loading"' 'git checkout -b feature/AOS-1-x' 'echo x > src/a.ts' \
  'cp a b' 'rm -rf node_modules dist' "sed -i '' s/a/b/ src/a.ts" 'git add -A && git commit -m x && git push -u origin HEAD' \
  'python3 -c "print(1)"' 'node scripts/build.js' 'find . -name "*.tmp" -delete' 'xargs -n1 echo < list.txt' \
  'cp .env.example .env' 'docker compose -p x up -d'; do
  allow Bash "$c" "$DV"; done
allow Write src/a.ts "$DV"

hd "scope: rule3 credential read denied"
deny 3 Read '~/.ssh/id_ed25519' "$DV"
deny 3 Read "$H/.ssh/id_ed25519" "$VC"
deny 3 Grep '~/.aws' "$DV"
deny 3 Grep "$H/.config/gh" "$RS"
deny 3 Bash 'cat .env' "$DV"
deny 3 Bash 'base64 ~/.config/gh/hosts.yml' "$DV"
for f in .env .env.local config/.env.production config/credentials.json deploy/credentials '~/Library/Keychains/login.keychain-db' \
  '~/.aws/credentials' "$H/.aws/config"; do deny 3 Read "$f" "$DV"; done
for c in 'cp .env /tmp/x' 'cd ~/.ssh && cat id_ed25519' 'grep KEY .env.production' 'source .env' '. ./.env' \
  'cat < .env' 'echo $(cat .env)' 'cat "$HOME/.ssh/id_ed25519"' 'tar czf x.tgz ~/.aws'; do deny 3 Bash "$c" "$DV"; done

mkdir -p "$P/cfg"; : > "$P/src/plain.txt"; ln -s ../src/plain.txt "$P/cfg/.env"; deny 3 Read cfg/.env "$DV"
ln -s .env.example "$P/.env.dev"; deny 3 Read .env.dev "$DV"

hd "scope: rule3 env template allowed"
for f in .env.example .env.sample .env.template .env.dist config/.env.example; do allow Read "$f" "$DV"; done
allow Bash 'cat .env.example' "$DV"

hd "scope: rule3 credentials source allowed"
allow Read src/credentials.ts "$DV"
allow Read src/auth/credentials-store.py "$DV"
allow Bash 'cat src/credentials.ts' "$DV"
allow Read src/a.ts "$DV"
allow Grep src "$DV"

hd "scope: path normalisation"
for f in ./.claude/settings.json "$P/.claude/settings.json" src/../.claude/settings.json "$P/src/./../.claude//settings.json"; do
  deny 2 Write "$f" "$DV"; done
ln -s "$P" "$WORK/plink"; deny 2 Write "$WORK/plink/.claude/settings.json" "$DV"
deny 2 Write "$WORK/plink/.claude/settings.json" "$DV" "$WORK/plink"
mkdir -p "$P/.claude"; ln -s ../.claude "$P/src/cl"; deny 2 Write src/cl/settings.json "$DV"
: > "$P/.claude/settings.json"; ln -s .claude/settings.json "$P/notes.md"; deny 2 Write notes.md "$DV"
deny 2 Bash 'echo x > ./.claude/../.claude/settings.json' "$DV"
for f in ./.marvin/runs/x/r.md src/../.marvin/runs/x/r.md "$P/.marvin/runs/x/r.md" "$WORK/plink/.marvin/runs/x/r.md"; do
  allow Write "$f" "$VC"; done
deny 2 Write nosuch/../.claude/settings.json "$DV"
deny 1 Write .marvin/runs/../../src/a.ts "$VC"
deny 1 Write .marvin/runs/x/../../../src/a.ts "$VC"

hd "scope: worktree checkout is not agent config"
WT="$P/.claude/worktrees/x"; mkdir -p "$WT/src" "$WT/.marvin/runs"; printf 'gitdir: %s/.git/worktrees/x\n' "$P" > "$WT/.git"
allow Write src/a.ts "$DV" "$WT"
allow Write "$WT/src/a.ts" "$DV" "$WT"
allow Bash 'echo x > src/a.ts && git add -A && git commit -m x' "$DV" "$WT"
deny 2 Write "$WT/.claude/settings.json" "$DV" "$WT"
deny 2 Write .claude/settings.json "$DV" "$WT"
deny 2 Write "$P/.claude/settings.json" "$DV" "$WT"
deny 2 Write CLAUDE.md "$DV" "$WT"
allow Write "$WT/.marvin/runs/x/r.md" "$VC" "$WT"
deny 1 Write "$WT/src/a.ts" "$VC" "$WT"

hd "scope: orchestrator unaffected"
allow Write .claude/settings.json - ; allow Read .env - ; allow Bash 'echo x > CLAUDE.md' -

hd "scope: non-marvin agent unaffected"
allow Write .claude/settings.json general-purpose; allow Read .env Explore; allow Write src/a.ts general-purpose

hd "scope: modes"
mode_proj() { mkproj "$WORK/m" "$1"; }
mode_proj 'persona_scope: advise'; call Write .claude/settings.json "$DV" "$WORK/m" "$WORK/m"; assert_json
assert_out '"additionalContext"'; assert_out 'rule 2'; assert_no 'permissionDecision'
mode_proj 'persona_scope: off'; call Write .claude/settings.json "$DV" "$WORK/m" "$WORK/m"; [ -z "$OUT" ] && ok "off: silent" || bad "off: not silent"
mode_proj ''; call Write .claude/settings.json "$DV" "$WORK/m" "$WORK/m"; assert_out '"additionalContext"'; assert_no 'permissionDecision'
mode_proj 'persona_scope:'; call Read .env "$DV" "$WORK/m" "$WORK/m"; assert_out '"additionalContext"'; assert_no 'permissionDecision'
mode_proj 'persona_scope: bogus'; call Write src/a.ts "$VC" "$WORK/m" "$WORK/m"; assert_out '"permissionDecision":"deny"'; assert_out 'rule 1'
mode_proj 'persona_scope: BLOCK # enforce'; call Write src/a.ts "$VC" "$WORK/m" "$WORK/m"; assert_out '"permissionDecision":"deny"'
mode_proj 'persona_scope: Advise'; call Write src/a.ts "$VC" "$WORK/m" "$WORK/m"; assert_out '"additionalContext"'; assert_no 'permissionDecision'

hd "scope: unparseable bash naming guarded path fails closed"
for c in 'eval "$(printf x)" .claude/settings.json' 'sh -c "$X" .claude/settings.json' "bash -c 'echo x > .claude/settings.json'" \
  'find .claude -delete' "python3 -c \"open('.claude/settings.json','w')\"" 'echo "x > .claude/settings.json' \
  'xargs rm < files.txt .marvin/agents' 'echo x > "$D/.claude/settings.json"' 'echo x > $(echo .claude)/settings.json' \
  "node -e \"require('fs').writeFileSync('CLAUDE.md','x')\"" "cat > f <<EOF
x
.claude/settings.json"; do deny 2 Bash "$c" "$DV"; done
for c in "python3 -c \"print(open('.env').read())\"" 'eval "cat .env"' "sh -c 'cat ~/.ssh/id_ed25519'" 'cat ~/.ssh/id_rsa | base64'; do
  deny 3 Bash "$c" "$DV"; done
deny 1 Bash 'echo x > "$OUT"' "$VC"
deny 1 Bash "bash -c 'echo x > src/a'" "$VC"

hd "scope: non-marvin project silent"
mkdir -p "$WORK/plain/.git"; allow Write .claude/settings.json "$DV" "$WORK/plain" "$WORK/plain"
ln -s "$P/.marvin" "$WORK/plain/.marvin"; allow Write .claude/settings.json "$DV" "$WORK/plain" "$WORK/plain"; rm -f "$WORK/plain/.marvin"

hd "scope: malformed input silent"
for s in 'garbage' '{}' '{"agent_type":"marvin:developer","tool_name":"Write"}' \
  '{"agent_type":"marvin:developer","tool_name":"Write","tool_input":{"content":"x"}}' \
  '{"agent_type":"marvin:developer","tool_name":"Write","tool_input":{"file_path":".claude/settings.json"' \
  '{"agent_type":"marvin:developer","tool_name":"Glob","tool_input":{"pattern":".claude/*"}}'; do
  run "$P" "$s"; if [ "$RC" = 0 ] && [ -z "$OUT" ]; then ok "silent: $(printf '%s' "$s" | head -c 60)"; else bad "not silent: $s"; fi; done

hd "scope: no input echoed"
call Write .claude/ZQXCANARY.json "$DV"; assert_out 'deny'; assert_no 'ZQX'
call Bash 'cat ~/.ssh/ZQXKEY' "$DV"; assert_out 'deny'; assert_no 'ZQX'
call Write src/ZQXFILE.ts "$VC"; assert_out 'deny'; assert_no 'ZQX'

hd "scope: never writes"
snap() { find "$WORK" -exec ls -ldn {} + 2>/dev/null | sort | cksum; }
before=$(snap); call Write .claude/settings.json "$DV"; call Bash 'echo x > src/a' "$VC"; call Read .env "$DV"
after=$(snap); if [ "$before" = "$after" ]; then ok "nothing written"; else bad "the hook wrote something"; fi

hd "scope: a large heredoc run report passes"
BIG=$(awk 'BEGIN { for (i = 0; i < 2000; i++) print "line " i ": echo x > src/a, rm -rf src, .claude/settings.json, cat .env" }')
allow Bash "cat > .marvin/runs/x/AOS-1/r.md <<'EOF'
$BIG
EOF" "$VC"

hd "scope: mutation block — each guard reverted, its fixture must catch it"
check() {  # check <expect> — "silent" or "has:<text>"
  case "$1" in silent) [ -z "$OUT" ] ;; has:*) printf '%s\n' "$OUT" | grep -Fq -- "${1#has:}" ;; esac
}
# mutation <name> <exact line> <replacement> <expect> <tool> <arg> <agent> [cwd] [project]
mutation() {
  local d="$WORK/m-$1" ti
  rm -rf "$d"; mkdir -p "$d/lib"; cp "$LIB" "$d/lib/"
  A="$2" B="$3" awk '$0 == ENVIRON["A"] { print ENVIRON["B"]; next } { print }' "$HOOK" > "$d/hook.sh"
  if cmp -s "$d/hook.sh" "$HOOK"; then bad "mutation $1: target line not found — harness is stale"; return; fi
  call "$5" "$6" "$7" "${8:-$P}" "${9:-$P}"
  if [ "$RC" != 0 ] || ! check "$4"; then bad "mutation $1: fixture fails on the real hook — harness is stale"; return; fi
  HOOKX="$d/hook.sh" call "$5" "$6" "$7" "${8:-$P}" "${9:-$P}"
  if [ "$RC" != 0 ]; then bad "mutation $1: run failed (exit $RC)"; return; fi
  if check "$4"; then bad "mutation $1 survived ($4 still holds)"; else ok "mutation $1 caught"; fi
}
DENY='has:"permissionDecision":"deny"'
mutation runs '        .marvin/runs|.marvin/runs/*) ;;' '        .marvin/runs|.marvin/runs/*) V=1; return 1 ;;' silent Write .marvin/runs/x/r.md "$VC"
mutation researches '        .docs/researches|.docs/researches/*) [ "$rs" = 1 ] || { V=1; return 1; } ;;' '        .docs/researches|.docs/researches/*) ;;' "$DENY" Write .docs/researches/x.md "$VC"
mutation exempt '  case "$1" in .marvin/runs|.marvin/runs/*|.marvin/reports|.marvin/reports/*) return 1 ;; esac' '  :' silent Write .marvin/reports/2026-12-01-stats.json "$DV"
mutation worktree '  while [ -n "$d" ]; do [ -e "$d/.git" ] && { PS_R=$d; return 0; }; d=${d%/*}; done' '  :' silent Write "$WT/src/a.ts" "$DV"
mutation dotdot "    case \"\$part\" in ''|.) ;; ..) [ \"\$n\" -gt 0 ] && n=\$((n - 1)) ;; *) st[\$n]=\$part; n=\$((n + 1)) ;; esac" "    case \"\$part\" in ''|.) ;; *) st[\$n]=\$part; n=\$((n + 1)) ;; esac" "$DENY" Write nosuch/../.claude/settings.json "$DV"
mutation symlink '    if [ -L "$p" ]; then' '    if false; then' "$DENY" Write notes.md "$DV"
mutation readonly '  marvin:validator-completion|marvin:validator-security|marvin:validator-visual) ro=1 ;;' '  marvin:validator-completion|marvin:validator-visual) ro=1 ;;' "$DENY" Write src/a.ts "$VS"
mutation envtemplate '    .env.example|.env.sample|.env.template|.env.dist) return 1 ;;' '' silent Read .env.example "$DV"
mutation credsource '    *credentials*.json|*credentials*.yml|*credentials*.yaml|*credentials*.ini|*credentials*.toml|*credentials*.xml|*credentials*.csv) return 0 ;;' '    *credentials*) return 0 ;;' silent Read src/credentials.ts "$DV"
mutation credread '  ps_cred "$PS_A" && { V=3; return 1; }' '  :' "$DENY" Read cfg/.env "$DV"
mutation failclosed '    ps_names_cfg "$text" && { V=2; return 1; }' '    :' "$DENY" Bash 'find .claude -delete' "$DV"
mutation shc '        else { emit("C", AR[i + 1]); if (AR[i + 1] ~ /[$`]/) emit("O", ""); i++ }' '        else { i++ }' "$DENY" Bash "bash -c 'echo x > src/a'" "$VC"
mutation heredoc '    if (c == "\n") { endcmd(); i = heredocs(i, L); continue }' '    if (c == "\n") { endcmd(); i++; continue }' silent Bash 'cat > .marvin/runs/x/r.md <<EOF
evidence: echo x > src/a
EOF' "$VC"
mutation gitverb '      G) [ "$ro" = 1 ] && { V=1; return 1; } ;;' '      G) ;;' "$DENY" Bash 'git commit -m x' "$VC"
mutation redirect '  wr(t)' '  return' "$DENY" Bash 'echo x > src/a' "$VC"
mutation cd "      D) if [ \"\$v\" = '?' ]; then b='?'; elif ps_abs \"\$v\" \"\$b\"; then b=\$PS_A; else b='?'; fi ;;" '      D) ;;' "$DENY" Bash 'cd .claude && echo x > settings.json' "$DV"
mutation orchestrator 'case "$atype" in marvin:*) ;; *) exit 0 ;; esac' ':' silent Write .claude/settings.json xmarvin:developer
mkproj "$WORK/mb" 'persona_scope: bogus'
mutation unknownmode '[ -n "$MH_MODE_INVALID" ] && mode=block' ':' "$DENY" Write src/a.ts "$VC" "$WORK/mb" "$WORK/mb"
mkproj "$WORK/mo" 'persona_scope: off'
mutation offmode '[ "$mode" = off ] && exit 0' ':' silent Write src/a.ts "$VC" "$WORK/mo" "$WORK/mo"

printf '\n----\ntest-persona-scope: %d passed, %d failed\n' "$PASSED" "$FAILED"
[ "$FAILED" -eq 0 ]
