#!/usr/bin/env bash
# validate-kit.sh — deterministic static release gate for the agent-operating-kit repo.
# Run from the repo root: bash scripts/validate-kit.sh
# Exit 0 = all checks pass. Each failure prints "FAIL [check] reason".
set -u
cd "$(dirname "$0")/.." || exit 2
fails=0
fail() { echo "FAIL [$1] $2"; fails=$((fails+1)); }
pass() { echo "ok   [$1]"; }

# ── 1. placeholders: every {{NAME}} used in templates/ must be in the maintained known-set
# (v1: maintained list — extend it when a template legitimately introduces a new placeholder)
KNOWN=" APP_TYPE AREA_1 AREA_2 AREA_3 AUDIENCE CONFLUENCE_SPACE_KEY CONVENTIONS_THAT_BITE DELETE_THIS_LINE_TO_KEEP_DEFAULT_ATTRIBUTION DEV_COMMAND_AND_PORTS DOCS_ISSUE_LOG_PATH DOCS_LOCATION ESCALATION_MODEL FRONTIER_MODEL FRONTIER_SWAP_OPTION GITHUB_REPO INSTALL_DATE JIRA_SITE_URL KIT_VERSION LABEL_SYNTAX_VERSION LANGUAGES_FRAMEWORKS_DATASTORES LEVELS MICRO_MODEL MODEL_PROFILE MONOREPO_OR_SINGLE ONE_PARAGRAPH_PROJECT_FACTS ONE_SENTENCE_DESCRIPTION ORCHESTRATOR_MODEL OWNER_ORG_OR_PERSON PERIOD_DAYS PLUGIN_AUTOUPDATE PM_TOOL PROJECT_BRIEF PROJECT_KEY PROJECT_KEY_OR_NA PROJECT_NAME PROJECT_SIZE SCOPE SCREENS_GUIDE SECURITY_RULES TEAM_KEY TEAM_NAME TELEMETRY TRACKER_COORDINATES TRACKER_GUIDE_URL VISUAL_VALIDATION WORKER_MODEL "
unknown=""
for p in $(grep -rhoE '\{\{[A-Z_0-9]+' templates/ | sed 's/{{//' | sort -u); do
  case "$KNOWN" in *" $p "*) ;; *) unknown="$unknown $p";; esac
done
[ -z "$unknown" ] && pass placeholders || fail placeholders "unknown placeholder(s):$unknown"

# ── 2. line-budget: every templates/**/*.md ≤ 60 lines; the always-loaded kit core ≤ 100, the
# consumer CLAUDE.md stub ≤ 15
over=""
while IFS= read -r f; do
  lim=60
  case "$f" in templates/marvin/CLAUDE.marvin.md) lim=100;; templates/CLAUDE.project.md) lim=15;; esac
  n=$(wc -l < "$f"); [ "$n" -gt "$lim" ] && over="$over $f($n)"
done < <(find templates -name '*.md' -type f)
[ -z "$over" ] && pass line-budget || fail line-budget "over budget (60, CLAUDE.marvin.md 100, CLAUDE.project.md 15):$over (split into the cascade)"

# ── 3. json: manifests parse; plugin version is semver
ok=1
for j in .claude-plugin/*.json; do
  python3 -m json.tool "$j" > /dev/null 2>&1 || { fail json "$j does not parse"; ok=0; }
done
ver=$(python3 -c "import json;print(json.load(open('.claude-plugin/plugin.json'))['version'])" 2>/dev/null || echo "")
echo "$ver" | grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' || { fail json "plugin version '$ver' is not semver"; ok=0; }
[ "$ok" = 1 ] && pass json

# ── 4. registry: label-syntax H1 version equals newest changelog row
REG=templates/marvin/agents/label-syntax.md
# the H1 is no longer line 1 — a reduced document header precedes it (document-standard.md)
h1=$(grep -m1 '^# ' "$REG" | grep -oE 'v[0-9]+\.[0-9]+\.[0-9]+' | tr -d v)
newest=$(grep -E '^\| [0-9]+\.[0-9]+\.[0-9]+ \|' "$REG" | head -1 | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)
[ -n "$h1" ] && [ "$h1" = "$newest" ] && pass registry || fail registry "H1 v$h1 != newest changelog row $newest"

# ── 5. inventory: README inventory block ↔ tracked templates/ files (by basename, both directions)
# basenames are .md/.json OR an extensionless kit file the payload legitimately ships (LICENSE)
inv=$(awk '
  /^## Inventory$/ { inventory=1; next }
  inventory && /^```$/ { if (!fence) { fence=1; next }; exit }
  inventory && fence { print }
' README.md | grep -oE '[A-Za-z0-9._-]+\.(md|json)|LICENSE' | sort -u)
miss_repo=""; miss_inv=""
for f in $(git ls-files templates/); do
  b=$(basename "$f"); echo "$inv" | grep -qx "$b" || miss_inv="$miss_inv $b"
done
for b in $inv; do
  case "$b" in README.md|BOOTSTRAP.md|CHANGELOG.md) continue;; esac
  git ls-files --error-unmatch -- "output-styles/$b" >/dev/null 2>&1 && continue  # plugin-level output styles are factory files, not payload
  git ls-files templates/ | grep -qE "/$b\$|^templates/$b\$" || miss_repo="$miss_repo $b"
done
[ -z "$miss_inv" ] && [ -z "$miss_repo" ] && pass inventory || fail inventory "not in README:$miss_inv | in README but not tracked:$miss_repo"

# ── 6. tracker-folders: every templates/pm/<tracker>/ ships the full required set
req="intake-structure-brief.md tracker-config.md stats-collection-brief.md"
bad=""
for d in templates/pm/*/; do
  [ -d "$d" ] || continue                       # skip non-directories (e.g. templates/pm/INSTALL.md)
  for r in $req; do [ -f "$d$r" ] || bad="$bad $d$r"; done
done
[ -z "$bad" ] && pass tracker-folders || fail tracker-folders "missing:$bad"

# ── 7. plugin-root-leak: installed payload must be self-contained
if grep -rn 'CLAUDE_PLUGIN_ROOT' templates/ > /dev/null 2>&1; then
  fail plugin-root-leak "\${CLAUDE_PLUGIN_ROOT} found under templates/ (payload must be self-contained)"
else
  pass plugin-root-leak
fi

# ── 8. upgrade-files: the current version's upgrades/v<version>.md must exist
[ -f "upgrades/v$ver.md" ] && pass upgrade-files || fail upgrade-files "upgrades/v$ver.md missing (add it — see CLAUDE.md extension rule 9)"

# ── 9. doc-headers: every consumer-bound template document carries its standard's header keys
# (templates/marvin/agents/document-standard.md — full under templates/docs/, reduced for the cascade)
FULL_KEYS="doc type status summary keywords level created updated"
RED_KEYS="doc type status summary updated"
# Headerless by exception, listed one exact path at a time: files with their own machine format,
# and briefs that are dispatched from the plugin rather than installed. EVERY other templates/**/*.md
# is treated as consumer-bound and MUST carry a header — a new file is classified here deliberately
# or it fails (extension rule 2 adds per-tracker files; extend this list in the same PR).
NOHDR=" templates/marvin/CLAUDE.marvin.md templates/CLAUDE.project.md templates/marvin/PROJECT-INFO.md templates/marvin/MEMORY.md templates/pm/INSTALL.md templates/pm/github/intake-structure-brief.md templates/pm/jira/intake-structure-brief.md templates/pm/linear/intake-structure-brief.md templates/pm/local/intake-structure-brief.md "
missing=""
while IFS= read -r f; do
  case "$NOHDR" in *" $f "*) continue;; esac
  # default is the reduced header: anything consumer-bound that is not a .docs/ document
  case "$f" in
    templates/docs/*) keys="$FULL_KEYS";;
    *) keys="$RED_KEYS";;
  esac
  if [ "$(head -1 "$f")" != "---" ]; then missing="$missing $f(no-header)"; continue; fi
  hdr=$(awk 'NR==1{next} /^---$/{exit} {print}' "$f")
  for k in $keys; do
    printf '%s\n' "$hdr" | grep -qE "^$k:" || missing="$missing $f($k)"
  done
done < <(find templates -name '*.md' -type f | sort)
[ -z "$missing" ] && pass doc-headers || fail doc-headers "missing header key(s):$missing"

# ── 10. release-note: this repo runs its own payload's release cut, so the current version
# owes docs/release-notes/v<version>.md — the text the annotated tag carries (git-strategy.md,
# cut step 4). Its scope: header is what release-scoped rollups resolve against, so an empty
# one is not a complete note (templates/docs/release-notes/index.md).
RN="docs/release-notes/v$ver.md"
if [ ! -f "$RN" ]; then
  fail release-note "$RN missing (the release cut writes it — templates/marvin/agents/git-strategy.md step 4)"
elif [ "$(head -1 "$RN")" != "---" ]; then
  fail release-note "$RN has no YAML header"
else
  rnhdr=$(awk 'NR==1{next} /^---$/{exit} {print}' "$RN")
  rnbad=""
  printf '%s\n' "$rnhdr" | grep -qE '^type: *release-note *$' || rnbad="$rnbad type:(must be release-note)"
  # scope: may be a flow list on one line or a block list on the lines under it — either way it
  # must resolve to at least one issue key; anything less is a note a release rollup cannot use.
  scopeval=$(printf '%s\n' "$rnhdr" | awk '/^scope:/{s=1;print;next} s&&/^[a-z_]+:/{exit} s{print}')
  printf '%s\n' "$scopeval" | grep -qE '[A-Z][A-Z0-9]*-[0-9]+' \
    || rnbad="$rnbad scope:(missing or empty — derive it per git-strategy.md cut step 4)"
  [ -z "$rnbad" ] && pass release-note || fail release-note "$RN:$rnbad"
fi

# ── 11. docs-self-contained: the .docs/ estate is tool-agnostic and must ship without Marvin,
# so nothing under templates/docs/ may reference .marvin/ or name the orchestrator. The dependency
# runs ONE WAY (.marvin → .docs); an agent reaches the document standard via the cascade, not via a
# pointer embedded in a doc (templates/marvin/agents/document-standard.md). {{...}} placeholders are
# fine — only .marvin and the word Marvin are forbidden.
hits=$(grep -rnE '\.marvin|\bMarvin\b' templates/docs/ 2>/dev/null)
if [ -z "$hits" ]; then
  pass docs-self-contained
else
  fail docs-self-contained "templates/docs/ must not reference .marvin or name Marvin:"
  printf '%s\n' "$hits" | sed 's/^/       /'
fi

# ── 12. no-local-paths: no tracked file may embed a contributor's local home path
# (/Users/<name>, /home/<name>); the intended doc placeholders /Users/me and /home/user are
# allowed. Keeps a local username out of the published repo. Scans the WHOLE repo, not just
# templates/, and excludes this script (which necessarily names the patterns).
lp=$(git grep -hoIE '/(Users|home)/[A-Za-z0-9._-]+' -- . ':(exclude)scripts/validate-kit.sh' 2>/dev/null \
  | grep -vxE '/Users/me|/home/user' | sort -u)
if [ -z "$lp" ]; then
  pass no-local-paths
else
  fail no-local-paths "local home path(s) in tracked files (use ~ or the /Users/me placeholder):"
  printf '%s\n' "$lp" | sed 's/^/       /'
fi

# ── 13. model-names: concrete model names live ONLY in the version's model profile
# (templates/marvin/agents/model-profile.md and model-profile-codex.md — CLAUDE.md "The division"); every other template names
# tiers and cites the profile. Whole-word, case-insensitive, so words that merely contain a name
# (e.g. "spoofable") never match. No allowlist: a hit outside the profile moves into it. The Codex
# names count too: astra|luna as whole words, and gpt-<digit> anywhere. The skill `/marvin:codex-astra`
# and the flag `--astra` are not model names — those two literal tokens are stripped before matching, as are
# the profile values `opus`/`fable` in profile context only: "`opus` profile", "in `fable`", the "`opus` | `fable`"
# value list and "model_profile: opus" (the setting's values, not models) — "runs `opus` 5.5" still fails.
MP=templates/marvin/agents/model-profile.md
MPC=templates/marvin/agents/model-profile-codex.md
[ -d templates ] || fail model-names "templates/ missing"
mncand=$(grep -rniE 'opus|sonnet|haiku|fable|astra|luna|gpt-[0-9]' templates/ | awk -F: -v mp="$MP" -v mpc="$MPC" '$1 != mp && $1 != mpc' | sed -E 's/codex-astra//g; s/--astra//g; s/`(opus|fable)` profile//g; s/in `(opus|fable)`//g; s/`opus` \| `fable`//g; s/model_profile: (opus|fable)//g')
mn=$( { printf '%s\n' "$mncand" | grep -iwE 'opus|sonnet|haiku|fable|astra|luna'; printf '%s\n' "$mncand" | grep -iE 'gpt-[0-9]'; } | sort -u )
if [ -z "$mn" ]; then
  pass model-names
else
  fail model-names "model name(s) outside $MP and $MPC (name the tier and cite the profile):"
  printf '%s\n' "$mn" | sed 's/^/       /'
fi

# ── 14. kit-core-split: the kit core (.marvin/CLAUDE.marvin.md, kit-owned, refreshed by upgrade 4b)
# and the consumer stub (seeds CLAUDE.md, never refreshed) keep one owner per line (AOS-165).
# (a) the kit core holds only placeholders upgrade 4b can render from its authorities;
# (b) the kit core imports nothing — an `@token` outside code would be a nested import;
# (c) the stub carries no kit rule: no cascade path, no persona token, no line of the kit core;
# (d) the stub's last non-blank line is the bare import, so project rules read before the kit's.
KC=templates/marvin/CLAUDE.marvin.md; ST=templates/CLAUDE.project.md; ks=""
if [ ! -f "$KC" ] || [ ! -f "$ST" ]; then
  ks=" missing $KC or $ST"
else
  for p in $(grep -oE '\{\{[A-Z_0-9]+' "$KC" | sed 's/{{//' | sort -u); do
    case " ESCALATION_MODEL ORCHESTRATOR_MODEL WORKER_MODEL MICRO_MODEL FRONTIER_MODEL FRONTIER_SWAP_OPTION DOCS_ISSUE_LOG_PATH DOCS_LOCATION " in
      *" $p "*) ;; *) ks="$ks (a) $KC: placeholder {{$p}} is not 4b-renderable;";; esac
  done
  nested=$(awk '/^[ ]{0,3}(```|~~~)/ { f = !f; next } !f { gsub(/`[^`]*`/, ""); if ($0 ~ /(^|[[:space:]])@[^[:space:]]/) print FNR }' "$KC")
  [ -z "$nested" ] || ks="$ks (b) $KC: @-import outside code at line(s) $(echo $nested);"
  grep -qF '.marvin/agents/' "$ST" && ks="$ks (c) $ST names a .marvin/agents/ path;"
  grep -qE 'marvin:[a-z]' "$ST" && ks="$ks (c) $ST names a marvin: persona;"
  dup=$(awk 'NR == FNR { if ($0 != "") k[$0] = 1; next } ($0 != "" && ($0 in k)) { print FNR }' "$KC" "$ST")
  [ -z "$dup" ] || ks="$ks (c) $ST repeats kit-core line(s) at $(echo $dup);"
  last=$(awk 'NF { l = $0 } END { print l }' "$ST")
  [ "$last" = "@.marvin/CLAUDE.marvin.md" ] || ks="$ks (d) $ST: last non-blank line is not the bare import @.marvin/CLAUDE.marvin.md;"
fi
[ -z "$ks" ] && pass kit-core-split || fail kit-core-split "$ks"

# ── 15. personas: every shipped persona (agents/*.md) is in the install skill's persona list AND is a
# legal relevance: value — a persona missing from either is invisible to installs or to briefs.
IG=templates/marvin/agents/information-guide.md; IS=skills/install-agent-os/SKILL.md; pm=""
rel=$(awk '/^## Relevance values/ { f = 1; next } f && NF { print; exit }' "$IG")
lst=$(grep -o 'sub-agent personas the dispatch rules reference ([^)]*)' "$IS")
[ -n "$lst" ] || pm=" $IS: persona list sentence not found;"
for f in agents/*.md; do
  n=$(basename "$f" .md)
  printf '%s' "$rel" | grep -qF "\`$n\`" || pm="$pm $n: not a relevance: value in $IG;"
  printf '%s' "$lst" | grep -Eq "(\(| )$n(,|\))" || pm="$pm $n: missing from $IS persona list;"
done
[ -z "$pm" ] && pass personas || fail personas "$pm"

# ── 16. changelog: CHANGELOG.md carries the current version's brief, in the fixed category set, and
# every line inside a version section is a heading, a one-line "- " bullet under a "###" category
# or blank (whats-new.sh refuses anything else in range; this refuses it file-wide, before a release
# can ship it). The legacy "## [≤0.21.x]" section is not numeric, so it may keep a bare bullet.
CL=CHANGELOG.md; cl=""
if [ ! -f "$CL" ]; then
  cl=" missing"
else
  vre=$(printf '%s' "$ver" | sed 's/\./\\./g')
  grep -Eq "^## \[$vre\] — [0-9]{4}-[0-9]{2}-[0-9]{2}\$" "$CL" || cl="$cl no '## [$ver] — YYYY-MM-DD' section;"
  badcat=$(grep -nE '^### ' "$CL" | grep -vE '^[0-9]+:### (Action needed|Added|Changed|Fixed|Removed|Security)$' | cut -d: -f1)
  [ -z "$badcat" ] || cl="$cl unknown category heading at line(s) $(echo $badcat);"
  badline=$(awk '/^## / { s = 1; c = 0; num = ($0 ~ /^## \[[0-9]/); next } s && /^### / { c = 1; next } s && NF && !/^- / { print FNR; next } s && /^- / && num && !c { print FNR }' "$CL")
  [ -z "$badline" ] || cl="$cl line(s) $(echo $badline) are not a heading, a '- ' bullet under a category, or blank;"
fi
[ -z "$cl" ] && pass changelog || fail changelog "$CL:$cl"

# ── 17. style-sync: the user-update rules block is defined ONCE (hooks/user-update-rules.txt); the
# SessionStart hook prints that file and the Marvin output style embeds it verbatim between markers
RF=hooks/user-update-rules.txt; OS=output-styles/marvin.md; ss=""
[ -s "$RF" ] || ss="$ss $RF missing or empty;"
[ -f "$OS" ] || ss="$ss $OS missing;"
if [ -z "$ss" ]; then
  emb=$(awk '/<!-- user-update-rules:end/ { f = 0 } f { print } /<!-- user-update-rules:begin/ { f = 1 }' "$OS")
  [ "$emb" = "$(cat "$RF")" ] || ss="$ss $OS's embedded block differs from $RF;"
  grep -q '^keep-coding-instructions: true$' "$OS" || ss="$ss $OS lacks keep-coding-instructions: true;"
  grep -q 'force-for-plugin' "$OS" && ss="$ss $OS must never set force-for-plugin;"
fi
grep -qF 'hooks/user-update-rules.txt' scripts/marvin-session-start.sh || ss="$ss marvin-session-start.sh does not print $RF;"
[ -z "$ss" ] && pass style-sync || fail style-sync "$ss"

# ── 18. harness-sync: the harness digest (hooks/harness-digest.txt) stays true to the kit core and the rules block —
# within 1500 bytes, its embedded user-update rules equal hooks/user-update-rules.txt, every `(kit core: X)` names a
# `## X` heading of the kit core (an exact match, or X followed by " (" and a parenthetical), it holds no
# backslash and no control byte but LF (the hook's JSON escaper then has nothing to get wrong on any awk), the
# compaction instructions constant exists in hooks/harness.ts and the reminder hook is registered in hooks/hooks.json
HD=hooks/harness-digest.txt; KC=templates/marvin/CLAUDE.marvin.md; hs=""
if [ ! -f "$HD" ]; then hs="$hs $HD missing;"; else
  [ "$(LC_ALL=C wc -c < "$HD" | tr -d ' ')" -le 1500 ] || hs="$hs $HD is over 1500 bytes;"
  [ "$(LC_ALL=C tr -d '\000-\011\013-\037\177\\' < "$HD" | LC_ALL=C wc -c | tr -d ' ')" = "$(LC_ALL=C wc -c < "$HD" | tr -d ' ')" ] \
    || hs="$hs $HD holds a backslash or a control byte other than LF;"
  if grep -qxF '<!-- user-update-rules:begin -->' "$HD" && grep -qxF '<!-- user-update-rules:end -->' "$HD"; then
    hemb=$(awk '$0 == "<!-- user-update-rules:end -->" { f = 0 } f { print } $0 == "<!-- user-update-rules:begin -->" { f = 1 }' "$HD")
    [ -s "$RF" ] && [ "$hemb" = "$(cat "$RF")" ] || hs="$hs $HD's embedded rules block differs from $RF;"
  else hs="$hs $HD lacks a user-update-rules begin or end marker;"; fi
  hrefs=$(grep -o '(kit core: [^)]*)' "$HD" | sed 's/^(kit core: //; s/)$//' | sort -u)
  [ -n "$hrefs" ] || hs="$hs $HD names no kit core section;"
  while IFS= read -r hr; do
    [ -n "$hr" ] || continue
    awk -v t="$hr" '/^## / { h = substr($0, 4); if (h == t || index(h, t " (") == 1) ok = 1 } END { exit !ok }' "$KC" \
      || hs="$hs $HD names kit core section '$hr' with no matching ## heading in $KC;"
  done <<EOF2
$hrefs
EOF2
fi
grep -q 'MARVIN_COMPACT_INSTRUCTIONS' hooks/harness.ts 2>/dev/null || hs="$hs hooks/harness.ts lacks MARVIN_COMPACT_INSTRUCTIONS;"
grep -qF 'marvin-harness-reminder.sh' hooks/hooks.json || hs="$hs hooks/hooks.json does not register marvin-harness-reminder.sh;"
[ -z "$hs" ] && pass harness-sync || fail harness-sync "$hs"

# ── 19. plain-language: the plain-language guide is shipped, the kit core names it as
# `.marvin/agents/plain-language.md`, the user-update rules name it, and hooks/hooks.json registers the prose lint
# (marvin-prose-lint.sh) under PostToolUse. The guide's header is doc-headers' job, not this check's.
PL=templates/marvin/agents/plain-language.md; PLK=templates/marvin/CLAUDE.marvin.md; PLR=hooks/user-update-rules.txt; pl=""
[ -s "$PL" ] || pl="$pl $PL missing or empty;"
grep -qF '.marvin/agents/plain-language.md' "$PLK" 2>/dev/null || pl="$pl $PLK does not name .marvin/agents/plain-language.md;"
grep -qF 'plain-language.md' "$PLR" 2>/dev/null || pl="$pl $PLR does not name plain-language.md;"
IFS= read -r -d '' PL_PY <<'PY' || true
import json
h = json.load(open("hooks/hooks.json"))["hooks"]
if not any("/scripts/marvin-prose-lint.sh" in x.get("command", "") for g in h.get("PostToolUse", []) for x in g.get("hooks", [])):
    print("hooks/hooks.json does not register marvin-prose-lint.sh under PostToolUse;")
PY
plh=$(python3 -c "$PL_PY" 2>&1)
[ -z "$plh" ] || pl="$pl $(printf '%s' "$plh" | tr '\n' ' ')"
[ -z "$pl" ] && pass plain-language || fail plain-language "${pl# }"

# ── 20. hooks-registered: every hook script runs under its event in hooks/hooks.json, the sub-agent
# hooks scoped to the marvin:* personas, the brief lint to the Agent tool, the Docker lint and the resource gate to Bash, the
# ticket lint to the tracker-write tools, the persona scope hook to the write, Bash and read tools and the prose lint
# to Write|Edit|MultiEdit
IFS= read -r -d '' HR_PY <<'PY' || true
import json
want = {"SessionStart": ["marvin-session-start.sh", "marvin-worktree-sweep.sh", "marvin-docker-sweep.sh", "marvin-runs-sync.sh --session-start"],
        "PostToolUse": ["marvin-context-budget.sh", "marvin-runs-sync.sh --post-tool", "marvin-prose-lint.sh"],
        "UserPromptSubmit": ["marvin-context-budget.sh", "marvin-update-gate.sh", "marvin-harness-reminder.sh"],
        "Stop": ["marvin-update-gate.sh", "marvin-runs-sync.sh --stop"], "SubagentStart": ["marvin-subagent-rules.sh"],
        "SubagentStop": ["marvin-subagent-gate.sh", "marvin-worktree-mark.sh", "marvin-runs-sync.sh --subagent-stop"], "PreToolUse": ["marvin-brief-lint.sh", "marvin-docker-lint.sh", "marvin-resource-gate.sh hook", "marvin-ticket-lint.sh", "marvin-persona-scope.sh"]}
matcher = {"SubagentStart": "^marvin:", "SubagentStop": "^marvin:", "marvin-brief-lint.sh": "Agent|Task",
           "marvin-docker-lint.sh": "Bash", "marvin-resource-gate.sh hook": "Bash", "marvin-runs-sync.sh --post-tool": "Write|Edit|MultiEdit", "marvin-prose-lint.sh": "Write|Edit|MultiEdit",
           "marvin-ticket-lint.sh": "^mcp__.*__(createJiraIssue|editJiraIssue|save_issue|create_issue|update_issue|issue_write)$|^Bash$|^Write$",
           "marvin-persona-scope.sh": "Write|Edit|MultiEdit|NotebookEdit|Bash|Read|Grep|Glob"}
h = json.load(open("hooks/hooks.json"))["hooks"]
for ev, scripts in want.items():
    for sc in scripts:
        groups = [g for g in h.get(ev, []) if any(("/scripts/" + sc) in x.get("command", "") for x in g.get("hooks", []))]
        if not groups:
            print(ev + " does not run " + sc + ";")
        else:
            m = matcher.get(sc, matcher.get(ev))
            if m and any(g.get("matcher") != m for g in groups):
                print(ev + " runs " + sc + " without matcher " + m + ";")
PY
hr=$(python3 -c "$HR_PY" 2>&1)
[ -z "$hr" ] && pass hooks-registered || fail hooks-registered "$(echo $hr)"

# ── 21. profile-window: the hook lib's default context window is the orchestrator window of EVERY
# `## Profile:` table in the model profile (the hook cannot tell which profile a project runs)
lw=$(sed -nE 's/^MH_DEFAULT_WINDOW_K=([0-9]+).*/\1/p' scripts/lib/marvin-hook-lib.sh)
# One line per `## Profile:` heading — the window is empty when the section has no orchestrator row, so
# that profile fails as unreadable instead of going unchecked. Cells are trimmed, like profile-parity's.
pwr=$(awk -F'|' 'function flush() { if (p != "") print p "\t" v; p = ""; v = "" }
  /^## / { flush() } /^## Profile: / { p = $0; sub(/^## Profile: */, "", p); got = 0 }
  p != "" && /^\|/ && !got { c = $2; gsub(/^[ \t]+|[ \t]+$/, "", c)
    if (c == "orchestrator") { v = $4; gsub(/[ \t]/, "", v); got = 1 } }
  END { flush() }' "$MP")
pwf=""
[ -z "$pwr" ] && pwf="no '## Profile:' table in model-profile.md;"
while IFS="$(printf '\t')" read -r pn pw; do
  [ -n "$pn" ] || continue
  raw=$pw
  case "$pw" in *M) pw=${pw%M}; m=1000 ;; *K|*k) pw=${pw%[Kk]}; m=1 ;; *) pw=""; m=1 ;; esac
  case "$pw" in ""|*[!0-9]*) pw="" ;; *) pw=$(( pw * m )) ;; esac
  if [ -z "$raw" ]; then pwf="$pwf profile '$pn' has no orchestrator row with a readable window;"
  elif [ -z "$pw" ] || [ "$pw" != "$lw" ]; then
    pwf="$pwf profile '$pn' orchestrator window '$raw' (${pw:-unreadable}k) differs from marvin-hook-lib.sh MH_DEFAULT_WINDOW_K '${lw:-unreadable}';"; fi
done <<EOF
$pwr
EOF
[ -z "$pwf" ] && pass profile-window || fail profile-window "${pwf# }"

# ── 22. profile-parity: every `## Profile:` table in the model profile has the same column header and the
# same five tier rows, so a profile can never silently lack a tier (or a column) another one resolves
PP_PY=$(cat <<'PY'
import re, sys
tiers = ["orchestrator", "heavy worker", "small worker", "micro", "frontier"]
cells = lambda l: [c.strip() for c in l.strip().strip("|").split("|")]
profs, cur = [], None
for line in open(sys.argv[1], encoding="utf-8"):
    if line.startswith("## "):
        m = re.match(r"## Profile: *(.+?)\s*$", line)
        cur = {"name": m.group(1), "header": None, "rows": []} if m else None
        if cur: profs.append(cur)
    elif cur is not None and line.startswith("|"):
        c = cells(line)
        if cur["header"] is None: cur["header"] = c
        elif not all(re.fullmatch(r":?-+:?", x) for x in c): cur["rows"].append(c[0])
out = []
if len(profs) < 2: out.append("%d '## Profile:' table(s) in model-profile.md, need at least 2;" % len(profs))
ref = profs[0]["header"] if profs else None
for p in profs:
    h = p["header"] or []
    if ref is not None and h != ref:
        miss = [c for c in ref if c not in h]; extra = [c for c in h if c not in ref]
        out.append("profile '%s' column header differs from '%s'%s%s%s;" % (p["name"], profs[0]["name"],
            " — missing column(s) " + ", ".join(miss) if miss else "", " — extra column(s) " + ", ".join(extra) if extra else "",
            " — column order differs" if not miss and not extra else ""))
    miss = [t for t in tiers if t not in p["rows"]]; extra = [r for r in p["rows"] if r not in tiers]
    dup = sorted({r for r in p["rows"] if p["rows"].count(r) > 1})
    if miss: out.append("profile '%s' lacks tier row(s) %s;" % (p["name"], ", ".join(miss)))
    if extra: out.append("profile '%s' has unknown row(s) %s;" % (p["name"], ", ".join(extra)))
    if dup: out.append("profile '%s' repeats row(s) %s;" % (p["name"], ", ".join(dup)))
print(" ".join(out))
PY
)
pp=$(python3 -c "$PP_PY" "$MP" 2>&1)
[ -z "$pp" ] && pass profile-parity || fail profile-parity "$pp"

# ── 23. runs-layout: the briefing template carries the per-session run layout literal. The SessionStart
# run-state hook (marvin-runs-sync.sh --session-start) creates a project's session folder only when the
# installed briefing.md carries it, so a template that lost it would silently switch every install back
# to the flat, checkout-local layout (AOS-224).
BR=templates/marvin/agents/briefing.md
if grep -qF '.marvin/runs/<session>/' "$BR" 2>/dev/null; then pass runs-layout
else fail runs-layout "$BR lacks the per-session layout literal .marvin/runs/<session>/ (the run-state hook gates on it)"; fi

# ── 24. run-patterns: the prune allowlist in briefing.md item 11 quotes the hook lib's session and key
# regexes verbatim. The orchestrator validates prune targets by the briefing's copy and the hooks carry by
# the lib's, so a copy that drifted would prune what the hooks never carry, or refuse what they do (AOS-224).
rp=""
for c in MH_SESSION_RE MH_KEY_RE; do
  v=$(sed -nE "s/^$c='([^']*)'.*/\\1/p" scripts/lib/marvin-hook-lib.sh)
  if [ -z "$v" ]; then rp="$rp $c unreadable in marvin-hook-lib.sh;"
  elif ! grep -qF -- "\`$v\`" "$BR" 2>/dev/null; then rp="$rp $BR lacks $c \`$v\` verbatim;"; fi
done
[ -z "$rp" ] && pass run-patterns || fail run-patterns "${rp# }"

# ── 25. fleet-pairs: every routed fleet event has both halves — the child's sending half in
# fleet-child.md and the master's receiving half in fleet.md, each marked by its **E-<event>** tag
# exactly once per guide (the kit's dominant defect is a rule written in one half and not the other)
fp=""
for f in templates/marvin/agents/fleet.md templates/marvin/agents/fleet-child.md; do
  if [ ! -f "$f" ]; then fp="$fp $f missing;"; continue; fi
  for t in E-cross E-scope E-done E-blocked E-successor E-question E-relay; do
    n=$(grep -oF "**$t**" "$f" | wc -l | tr -d ' ')
    case "$n" in 1) ;; 0) fp="$fp **$t** missing from $f;" ;; *) fp="$fp **$t** ${n}x in $f (want 1);" ;; esac
  done
done
# set-equality: a tag in ONE guide that the other (or the list above) lacks is a half-written event
tc=$(grep -oE '\*\*E-[a-z]+\*\*' templates/marvin/agents/fleet-child.md 2>/dev/null | sort -u)
tm=$(grep -oE '\*\*E-[a-z]+\*\*' templates/marvin/agents/fleet.md 2>/dev/null | sort -u)
[ "$tc" = "$tm" ] || fp="$fp E-* tag sets differ (fleet-child.md vs fleet.md): $(printf '%s\n%s\n' "$tc" "$tm" | sort | uniq -u | tr '\n' ' ');"
for t in $tc; do
  case " **E-cross** **E-scope** **E-done** **E-blocked** **E-successor** **E-question** **E-relay** " in *" $t "*) ;; *) fp="$fp $t not in the fleet-pairs list;" ;; esac
done
[ -z "$fp" ] && pass fleet-pairs || fail fleet-pairs "$fp"

# ── 26. frontmatter-quoting: the free-text PROJECT-INFO keys are quoted scalars in the template, so a
# value holding ": " or " #" cannot break the YAML frontmatter (the installer escapes \ and ")
fq=""
for k in project description brief owner tracker_coordinates stack dev_command; do
  grep -qE "^$k: \"\{\{[A-Z_]+\}\}\"\$" templates/marvin/PROJECT-INFO.md || fq="$fq $k unquoted in PROJECT-INFO.md;"
done
[ -z "$fq" ] && pass frontmatter-quoting || fail frontmatter-quoting "${fq# }"

# ── 27. marketplace: every `claude plugin marketplace add` that names a Zenosyne-Technologies repo names
# the emprove marketplace, the one whose marketplace.json lists marvin and its companions (AOS-297: the
# install skill's telemetry advice named the kit repo, which has none). Third-party marketplaces are not checked.
# The docs site counts too: every *.html under docs/ (the local docs/superpowers/ aside) and everything under site/.
mk=$(grep -rnoiE 'marketplace add +zenosyne-technologies/[A-Za-z0-9._-]+' skills templates commands README.md BOOTSTRAP.md site \
  $(find docs -name '*.html' -not -path 'docs/superpowers/*' 2>/dev/null | sort) 2>/dev/null \
  | grep -vE ':marketplace add +Zenosyne-Technologies/emprove-marketplace$' | tr '\n' ' ')
[ -z "$mk" ] && pass marketplace || fail marketplace "marketplace add must name Zenosyne-Technologies/emprove-marketplace: ${mk% }"

# ── 28. codeguard-grading: the one sentence that grades a CodeGuard rule violation is owned by codeguard.md
# and repeated byte-identical by the Claude security stage and the Codex security lane, so both validators
# grade a violation alike (AOS-257). A copy that drifted would let one validator FAIL what the other notes.
CG_SENTENCE="A CodeGuard rule violation is FAIL only when it is itself an exploitable security defect at this stage's must-fix bar; a hygiene-only violation is a note."
cg=""
for f in templates/marvin/agents/codeguard.md templates/marvin/agents/validation-agent.md templates/marvin/agents/codex/security.md; do
  if [ ! -f "$f" ]; then cg="$cg $f missing;"
  elif ! grep -qF -- "$CG_SENTENCE" "$f"; then cg="$cg $f lacks the grading sentence verbatim;"; fi
done
[ -z "$cg" ] && pass codeguard-grading || fail codeguard-grading "${cg# }"

# ── 29. progress-contract: the progress-panel contract has one machine-readable owner (hooks/progress/contract.ts)
# and one prose owner (progress-panel.md). PERSONAS must equal the agents/*.md `name:` set, each persona's GATE_OF
# value must appear as the same `| marvin:<name> | <gate> |` row of the markdown table (null = `none`), and every
# table row must be in contract.ts (AOS-276). The state contract (types/index.d.ts, which imports nothing) declares
# `Gate` and `Tier` byte-identical to contract.ts's (AOS-278).
IFS= read -r -d '' PC_PY <<'PY' || true
import re, sys
ctr, mp = open(sys.argv[1]).read(), open(sys.argv[2]).read()
blk = re.search(r"export const PERSONAS[^=]*=\s*\[(.*?)\n\]", ctr, re.S)
personas = re.findall(r"'marvin:([a-z-]+)'", blk.group(1)) if blk else []
HEAD = ['Tier', 'Model', 'Window', 'Default effort', 'Resolves', 'Personas']
profs, name, tbl = {}, None, None
for line in mp.splitlines():
    h = re.match(r"##\s+Profile:\s*`?([A-Za-z0-9_-]+)", line)
    if h: name, tbl = h.group(1).lower(), None; continue
    if not line.strip().startswith('|'): tbl = None; continue
    cells = [c.strip() for c in line.strip().strip('|').split('|')]
    if name and name not in profs: profs[name] = {'head': cells, 'rows': []}; tbl = profs[name]; continue
    if tbl is not None and not all(re.fullmatch(r":?-+:?", c) for c in cells): tbl['rows'].append(cells)
lead = lambda l: (re.search(r"[A-Za-z]+", l) or [''])[0].lower()
def cell(row, tier_rows):
    m = re.match(r"as in `?([A-Za-z0-9_-]+)`?", row[5], re.I)
    if not m: return row[5]
    ref = profs.get(m.group(1).lower(), {'rows': []})['rows']
    return next((r[5] for r in ref if lead(r[0]) == lead(row[0])), '')
def names(c, n):
    if n in re.findall(r"marvin:([a-z][a-z0-9-]*[a-z0-9])", c): return True
    if n.startswith('validator-') and re.search(r"\bvalidators\b", c, re.I): return True
    return any(f"escalation-{r}" == n for m in re.finditer(r"`escalation-([a-z0-9-]+(?:/-[a-z0-9-]+)*)`", c) for r in m.group(1).split('/-'))
out = []
if not personas or not profs: out.append(' profile table or PERSONAS unreadable;')
for pn, t in profs.items():
    if t['head'] != HEAD: out.append(f" profile {pn} table header is not {HEAD};"); continue
    frontier_none = any(lead(r[0]) == 'frontier' and re.fullmatch(r"(none|—|-|)", r[1].strip(), re.I) for r in t['rows'])
    for n in personas:
        if n == 'escalation-frontier' and frontier_none: continue
        if not any(names(cell(r, t['rows']), n) for r in t['rows']): out.append(f" profile {pn}: no row names marvin:{n};")
print(''.join(out))
PY
pc=hooks/progress/contract.ts; pm=templates/marvin/agents/progress-panel.md; pcf=""
if [ ! -f "$pc" ] || [ ! -f "$pm" ]; then pcf="missing $pc or $pm"; else
  cp_names=$(sed -n '/^export const PERSONAS/,/^]/p' "$pc" | grep -oE "'marvin:[a-z-]+'" | tr -d "'" | sort)
  ag_names=$(sed -n 's/^name: *//p' agents/*.md | sed 's/^/marvin:/' | sort)
  [ -n "$cp_names" ] && [ "$cp_names" = "$ag_names" ] || pcf="$pcf PERSONAS differs from agents/*.md names;"
  gate_rows=$(sed -n '/^export const GATE_OF/,/^}/p' "$pc" | sed -nE "s/^ *'(marvin:[a-z-]+)': *(null|'[a-z-]+'),?.*/\1 \2/p" | tr -d "'" | sed 's/ null$/ none/' | sort)
  md_rows=$(sed -nE 's/^\| (marvin:[a-z-]+) \| ([a-z-]+) \|$/\1 \2/p' "$pm" | sort)
  for ty in Gate Tier; do
    l=$(grep -E "^export type $ty = " "$pc"); [ -n "$l" ] && grep -qxF -- "$l" types/index.d.ts || pcf="$pcf types/index.d.ts does not declare $ty as $pc does;"
  done
  [ -n "$gate_rows" ] && [ "$gate_rows" = "$md_rows" ] || pcf="$pcf GATE_OF differs from progress-panel.md table (contract-only: $(comm -23 <(printf '%s\n' "$gate_rows") <(printf '%s\n' "$md_rows") | tr '\n' ',') table-only: $(comm -13 <(printf '%s\n' "$gate_rows") <(printf '%s\n' "$md_rows") | tr '\n' ','));"
  # VERDICTS (contract.ts) must equal the values the sub-agent gate enforces per persona (its `case` lines; empty extraction fails closed).
  vg=scripts/marvin-subagent-gate.sh
  gate_v=$(sed -nE "s/^ *(marvin:[a-z|:-]+)\) vre='([A-Z|]+)'.*/\1 \2/p" "$vg" | while read -r ps vs; do for one in ${ps//|/ }; do echo "$one ${vs//|/,}"; done; done | sort)
  ctr_v=$(sed -n '/^export const VERDICTS/,/^}/p' "$pc" | sed -nE "s/^ *'(marvin:[a-z-]+)': *\[(.*)\],?.*/\1 \2/p" | tr -d "'" | sed 's/, */,/' | sort)
  [ -n "$gate_v" ] && [ -n "$ctr_v" ] && [ "$gate_v" = "$ctr_v" ] || pcf="$pcf VERDICTS differs from $vg per-persona values;"
  # model-profile.md: the table header registry.ts's parser reads, and every PERSONAS entry resolving to a row (mirrors registry.ts names()/personasCell(); python mirror, not the TS).
  pcf="$pcf$(python3 -I -c "$PC_PY" "$pc" templates/marvin/agents/model-profile.md)"
fi
[ -z "$pcf" ] && pass progress-contract || fail progress-contract "${pcf# }"

# ── 30. persona-avatars: every avatar key a persona declares is one marvin's module would publish (AOS-278):
# `avatar` in contract.ts COSTUMES, `avatar_motion` in MOTIONS, `avatar_color` a quoted "#RRGGBB" (unquoted, YAML
# reads the `#` as a comment), `avatar_sprite` a plugin-root-relative file (no `..`, not absolute, no link out of
# the root) of `<char>: #RRGGBB` palette lines, a blank line, then 1-28 rows of 1-30 cells. Declaring nothing is
# allowed. The frontmatter is read as hooks/progress/registry.ts reads it.
pav=$(python3 -I - "$pc" <<'PY' 2>&1
import glob, os, re, sys
src = open(sys.argv[1], encoding="utf-8").read()
def vocab(name):
    m = re.search(r"^export const %s\b[^=]*=\s*\[(.*?)\]" % name, src, re.M | re.S)
    return re.findall(r"'([a-z-]+)'", m.group(1)) if m else []
costumes, motions = vocab("COSTUMES"), vocab("MOTIONS")
out = [] if costumes and motions else ["cannot read COSTUMES/MOTIONS from " + sys.argv[1]]
root = os.path.realpath(".")
HEX = re.compile(r"^#[0-9A-Fa-f]{6}$")
def scalar(raw):
    s = raw.strip()
    m = re.match(r'^"((?:[^"\\]|\\.)*)"\s*(?:#.*)?$', s)
    if m: return re.sub(r"\\(.)", r"\1", m.group(1))
    m = re.match(r"^'((?:[^']|'')*)'\s*(?:#.*)?$", s)
    if m: return m.group(1).replace("''", "'")
    return "" if s.startswith("#") else re.sub(r"\s+#.*$", "", s).strip()
def sprite(rel):
    if rel == "" or rel[0] in "/\\" or re.match(r"^[A-Za-z]:", rel) or ".." in re.split(r"[\\/]", rel):
        return "must be plugin-root-relative, without .."
    path = os.path.join(root, rel)
    if not os.path.isfile(path): return "does not exist"
    real = os.path.realpath(path)
    if not real.startswith(root + os.sep): return "lands outside the plugin root"
    if os.path.getsize(real) > 8192: return "is over 8192 bytes"
    ls = open(real, encoding="utf-8").read().replace("\r\n", "\n").split("\n")
    while ls and ls[-1] == "": ls.pop()
    if "" not in ls or ls.index("") < 1: return "needs palette lines, a blank line, then the rows"
    b, keys = ls.index(""), set()
    for p in ls[:b]:
        m = re.match(r"^(\S): (#[0-9A-Fa-f]{6})$", p)
        if not m or m.group(1) in keys: return "palette line %r is not `<char>: #RRGGBB`" % p
        keys.add(m.group(1))
    rows = ls[b + 1:]
    if not 1 <= len(rows) <= 28: return "has %d rows (1-28)" % len(rows)
    if any(not 1 <= len(r) <= 30 for r in rows): return "has a row empty or wider than 30"
    return None
for f in sorted(glob.glob("agents/*.md")):
    lines, fm = open(f, encoding="utf-8").read().split("\n"), {}
    if not lines or lines[0].strip() != "---": continue
    for line in lines[1:]:
        if line.strip() == "---": break
        m = re.match(r"^([A-Za-z_][A-Za-z0-9_]*):(?:\s(.*))?$", line)
        if m and m.group(1) not in fm: fm[m.group(1)] = scalar(m.group(2) or "")
    if "avatar" in fm and fm["avatar"] not in costumes: out.append("%s: avatar %r not in COSTUMES" % (f, fm["avatar"]))
    if "avatar_motion" in fm and fm["avatar_motion"] not in motions: out.append("%s: avatar_motion %r not in MOTIONS" % (f, fm["avatar_motion"]))
    if "avatar_color" in fm and not HEX.match(fm["avatar_color"]): out.append('%s: avatar_color %r is not a quoted "#RRGGBB"' % (f, fm["avatar_color"]))
    if "avatar_sprite" in fm:
        err = sprite(fm["avatar_sprite"])
        if err: out.append("%s: avatar_sprite %r %s" % (f, fm["avatar_sprite"], err))
print("; ".join(out))
PY
)
[ -z "$pav" ] && pass persona-avatars || fail persona-avatars "$pav"

# ── 31. docs-site: the GitHub Pages site in docs/ is exactly what site/ builds to (AOS-299) — no stale,
# missing or orphan output. Fix by running `bash scripts/build-docs.sh` and committing docs/.
ds=$(bash scripts/build-docs.sh --check 2>&1) && pass docs-site || fail docs-site "$(printf '%s' "$ds" | tr '\n' ' ')"

# ── 32. agentic-lint: the kit dogfoods its own agent-surface lint (AOS-354) — hidden content, secrets,
# runtime fetches, unpinned sources and risky settings across everything the plugin ships. Only git-TRACKED
# files are linted (the gitignored, engine-generated .claude-plugin/types/ is not ours), listed NUL-separated
# so no name is split; --strict-allow makes a stale allow entry fail too. A deliberate hit goes in
# scripts/lib/agentic-lint-allow.txt with its justification; the finding lines name file:line only.
al_files=()
while IFS= read -r -d '' f; do [ -e "$f" ] && al_files+=("$f"); done \
  < <(git ls-files -z -- skills agents commands output-styles templates hooks .claude-plugin)
if [ "${#al_files[@]}" -eq 0 ]; then fail agentic-lint "no tracked agent-surface files found (not a git checkout?)"
else
  al=$(bash scripts/marvin-agentic-lint.sh --allow scripts/lib/agentic-lint-allow.txt --strict-allow -- "${al_files[@]}" 2>&1) \
    && pass agentic-lint || fail agentic-lint "findings or stale entries (scripts/lib/agentic-lint-allow.txt): $(printf '%s' "$al" | tr '\n' ' ')"
fi

# ── 33. persona-tools: every shipped persona declares its least-privilege key (AOS-351) — a `tools:` or
# `disallowedTools:` line in its frontmatter (spec C1: read-only personas use disallowedTools). Failure
# lists the files.
pt=""
for f in agents/*.md; do
  awk 'NR == 1 && $0 == "---" { f = 1; next } f && $0 == "---" { exit } f && /^(tools|disallowedTools):[[:space:]]*[^[:space:]]/ { found = 1 } END { exit !found }' "$f" || pt="$pt $f"
done
[ -z "$pt" ] && pass persona-tools || fail persona-tools "no tools:/disallowedTools: in$pt"

# ── 34. docs-paths: every kit path into the docs estate is written {{DOCS_LOCATION}}/<rest> (AOS-445), so an
# install or upgrade renders it with the project's docs_location. FAILs on a literal `.docs/` anywhere in
# templates/ outside the exemption list below, on a bare `.docs` (no `/` after it), on {{DOCS_LOCATION}} followed by
# anything but ONE `/` (a `//` or a glued suffix renders `docs//x` or `docsx`; the end of a line is fine —
# PROJECT-INFO's own key), and on a path character glued before it (`.{{DOCS_LOCATION}}/x` renders `..docs/x`).
# Exemptions: <file><TAB><exact text that keeps its literal .docs/><TAB><reason>. An entry whose text is gone
# fails too, so the list cannot go stale.
DP_EXEMPT='templates/marvin/agents/token-economics.md	(`.marvin/`, else `.docs/`)	the telemetry plugin'"'"'s own fixed lookup order (a pre-v0.21.0 PROJECT-INFO location), not this project'"'"'s estate'
dp=""
while IFS= read -r f; do
  [ -f "$f" ] || { dp="$dp exemption names a missing file $f;"; continue; }
  out=$(DP_EXEMPT="$DP_EXEMPT" F="$f" LC_ALL=C awk '
    BEGIN { n = split(ENVIRON["DP_EXEMPT"], rows, "\n")
            for (i = 1; i <= n; i++) { split(rows[i], c, "\t"); if (c[1] == ENVIRON["F"]) { k++; ex[k] = c[2]; seen[k] = 0 } } }
    { t = $0
      for (j = 1; j <= k; j++) while ((p = index(t, ex[j])) > 0) { seen[j] = 1; t = substr(t, 1, p - 1) substr(t, p + length(ex[j])) }
      if (index(t, ".docs/")) print "literal .docs/ at " ENVIRON["F"] ":" NR
      else if (t ~ /\.docs([^A-Za-z0-9_-]|$)/) print "bare .docs at " ENVIRON["F"] ":" NR
      r = $0; pre = ""
      while ((p = index(r, "{{DOCS_LOCATION}}")) > 0) {
        pre = pre substr(r, 1, p - 1); r = substr(r, p + 17)
        if (substr(pre, length(pre), 1) ~ /[A-Za-z0-9._@+-]/) print "glued {{DOCS_LOCATION}} at " ENVIRON["F"] ":" NR
        if (r != "" && (substr(r, 1, 1) != "/" || substr(r, 2, 1) == "/")) print "malformed {{DOCS_LOCATION}} at " ENVIRON["F"] ":" NR
        pre = pre "{{DOCS_LOCATION}}"
      } }
    END { for (j = 1; j <= k; j++) if (!seen[j]) print "stale exemption in " ENVIRON["F"] ": " ex[j] }' "$f")
  [ -n "$out" ] && dp="$dp $out;"
done < <({ find templates -type f; printf '%s\n' "$DP_EXEMPT" | cut -f1; } | LC_ALL=C sort -u)
dp=$(printf '%s' "$dp" | tr '\n' ' ')
[ -z "$dp" ] && pass docs-paths || fail docs-paths "write {{DOCS_LOCATION}}/<rest>, or add the literal to the exemption list with a reason:$dp"

echo "----"
[ "$fails" -eq 0 ] && echo "validate-kit: ALL CHECKS PASSED" || echo "validate-kit: $fails check(s) FAILED"
exit "$((fails>0))"
