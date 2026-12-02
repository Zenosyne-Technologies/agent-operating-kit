#!/usr/bin/env bash
# marvin-persona-scope.sh — PreToolUse hook for the marvin plugin (v0.48.0, AOS-351; OWASP AST03/AST06).
# Matcher: Write|Edit|MultiEdit|NotebookEdit|Bash|Read|Grep (Glob handled when registered). Acts ONLY on a marvin:* sub-agent's call (the
# input's agent_type; absent = the orchestrator, which is never scoped). Reads only agent_type, tool_name,
# tool_input and cwd — fields every supported CLI (2.1.318+) sends. Three rules, owned elsewhere and enforced
# here (decision D9: no brief reservation — the orchestrator makes these edits itself):
#   rule 1 — a read-only persona (validator-completion|security|visual, researcher) writes only under
#            .marvin/runs/ (the researcher also .docs/researches/, its memo home — planning-research.md),
#            or outside every checkout in a temp dir or /dev; owner: guardrails.md per-persona rows.
#            Bash counts explicit write syntax only (spec C2): redirects, tee, cp/mv/install/rsync/ln,
#            rm/rmdir/unlink/shred/truncate/touch/mkdir, chmod/chown/chgrp, dd of=, sed -i, perl -i and
#            the git write verbs; test runners and builds pass.
#   rule 2 — no marvin:* persona writes an agent-config path (security.md *Agent configuration*, the
#            user-level ~/.claude/ and ~/.codex/ too) outside the sub-agent write areas .marvin/runs/ and
#            .marvin/reports/ — a ledger.md or build-brief*.md under .marvin/runs/ is the orchestrator's
#            (briefing.md item 11) — guardrails.md agent-config-edit.
#   rule 3 — no marvin:* persona reads a credential path (security.md *Credential hygiene*; guardrails.md
#            credential-read) through Read, Grep or any Bash word (read globs expanded), and no Grep or Glob
#            searches from $HOME, / or an ancestor of $HOME.
# A path is normalised (~ and $HOME expanded, ./ and .. collapsed, symlinked ancestors and a final symlink
# resolved) and classified relative to the checkout that holds it (nearest ancestor with a .git entry), so a
# worktree under .claude/worktrees/<n>/ is product code and its own .claude/ is agent config. Bash is split
# into words and simple commands (quotes, escapes, comments, heredocs, $( ) and backticks recursed, cd
# followed, VAR=value assignments substituted, a shell reading stdin recursed into its heredoc; curl/wget
# outputs, tar -x/unzip/patch targets and git apply|am|merge|pull count as writes). Fail closed: an interpreter or opaque command (sh -c "$x", eval, xargs, source, find -exec or
# -delete, python/node/ruby/perl/…), a parse failure, or a write target it cannot resolve denies when the
# command names a guarded path — for a read-only persona any unresolvable write target denies.
# Mode = persona_scope in .marvin/PROJECT-INFO.md frontmatter: block → permissionDecision deny · advise
# (absent or empty too) → additionalContext · off → silent; any other value → block.
# Input past the 16 MiB read cap, or a Bash command past 4 MiB (the splitter's time budget), cannot be
# checked: a marvin:* call is then denied (block) or advised whole.
# Contract: Marvin projects only; never writes; always exits 0; output is constant text naming the rule
# and the setting — never input, never a path.
set -u
[ -t 0 ] && exit 0
PS_CAP=16777216
RAW=$(head -c $((PS_CAP + 1)) 2>/dev/null) || exit 0
printf '%s' "$RAW" | grep -q '"agent_type"[[:space:]]*:[[:space:]]*"marvin:' || exit 0
BIG=0; [ "$(printf '%s' "$RAW" | wc -c)" -gt "$PS_CAP" ] && BIG=1
. "$(dirname "$0")/lib/marvin-hook-lib.sh" 2>/dev/null || exit 0
atype=""; tool=""; val=""
if [ "$BIG" = 1 ]; then
  MH_IN=""
else
  case "$(printf '%s' "$RAW" | tail -c 64 | tr -d ' \t\r\n')" in *'}') ;; *) exit 0 ;; esac   # truncated = malformed
  MH_IN=$RAW
  # The host sends agent_type, tool_name and cwd before tool_input: parse that prefix (a quoted
  # "tool_input" cannot sit inside a JSON string) and the whole document only when it lacks a key.
  PS_PRE=$(printf '%s' "$RAW" | head -c 65536)
  case "$PS_PRE" in *'"tool_input"'*) PS_PRE="${PS_PRE%%\"tool_input\"*}\"_\":0}" ;; *) PS_PRE="" ;; esac
  ps_get() { [ -n "$PS_PRE" ] && printf '%s' "$PS_PRE" | mh_get "$1" || printf '%s' "$MH_IN" | mh_get "$1"; }
  atype=$(ps_get agent_type) || exit 0
  case "$atype" in marvin:*) ;; *) exit 0 ;; esac
  tool=$(ps_get tool_name) || exit 0
  case "$tool" in
    Write|Edit|MultiEdit|Read) val=$(printf '%s' "$MH_IN" | mh_get tool_input.file_path) || exit 0 ;;
    NotebookEdit) val=$(printf '%s' "$MH_IN" | mh_get tool_input.notebook_path) || exit 0 ;;
    Bash) val=$(printf '%s' "$MH_IN" | mh_get tool_input.command) || exit 0
          [ "$(printf '%s' "$val" | wc -c)" -gt 4194304 ] && { BIG=1; tool=""; val=""; MH_IN=""; } ;;
    Grep|Glob) printf '%s' "$MH_IN" | mh_get tool_input.pattern >/dev/null || exit 0
          val=$(printf '%s' "$MH_IN" | mh_get tool_input.path) || val="" ;;
    *) exit 0 ;;
  esac
  [ -n "$val" ] || [ "$tool" = Grep ] || [ "$tool" = Glob ] || [ "$BIG" = 1 ] || exit 0
fi
root=$(mh_root); mh_is_marvin "$root" || exit 0
fm=$(mh_frontmatter "$root") || fm=""
mh_mode "$fm" persona_scope "block advise off" advise >/dev/null; mode=$MH_MODE
[ -n "$MH_MODE_INVALID" ] && mode=block
[ "$mode" = off ] && exit 0

ro=0; rs=0
case "$atype" in
  marvin:validator-completion|marvin:validator-security|marvin:validator-visual) ro=1 ;;
  marvin:researcher) ro=1; rs=1 ;;
esac
cwd=""; [ "$BIG" = 1 ] || cwd=$(ps_get cwd) || cwd=""
case "$cwd" in /*) ;; *) cwd=$root ;; esac
V=""   # the rule a call breaks: 1 | 2 | 3

ps_lc() { PS_LC=$(printf '%s' "$1" | tr 'A-Z' 'a-z'); }

# ps_lex <absolute path> → PS_L, with . and .. collapsed and empty segments dropped
ps_lex() {
  local IFS=/ part n=0 i=0 out=""
  local -a parts st
  set -f; parts=($1); set +f
  for part in ${parts[@]+"${parts[@]}"}; do
    case "$part" in ''|.) ;; ..) [ "$n" -gt 0 ] && n=$((n - 1)) ;; *) st[$n]=$part; n=$((n + 1)) ;; esac
  done
  while [ "$i" -lt "$n" ]; do out="$out/${st[$i]}"; i=$((i + 1)); done
  PS_L=${out:-/}
}

# ps_abs <path> <base dir|?> [lit] → PS_A absolute, lexical. rc 1 when it cannot be resolved: a shell word
# with an expansion other than ~, $HOME, $TMPDIR, or a relative path against an unknown base. lit = a tool's
# literal path (only a leading ~ is expanded).
ps_abs() {
  local p=$1 t=${TMPDIR:-/tmp}
  case "$p" in
    '~') p=$HOME ;; '~/'*) p="$HOME/${p#??}" ;;
  esac
  if [ -z "${3:-}" ]; then
    case "$p" in
      '$HOME'|'${HOME}') p=$HOME ;; '$HOME/'*) p="$HOME/${p#\$HOME/}" ;; '${HOME}/'*) p="$HOME/${p#\$\{HOME\}/}" ;;
      '$TMPDIR'|'${TMPDIR}') p=$t ;; '$TMPDIR/'*) p="$t/${p#\$TMPDIR/}" ;; '${TMPDIR}/'*) p="$t/${p#\$\{TMPDIR\}/}" ;;
    esac
    case "$p" in *'$'*|*'`'*|'~'*) return 1 ;; esac
  fi
  case "$p" in /*) ;; *) [ "$2" = '?' ] && return 1; p="$2/$p" ;; esac
  ps_lex "$p"; PS_A=$PS_L
}

# ps_phys <absolute lexical path> → PS_P physical: every symlink on the path (the last one too) resolved;
# the part that does not exist yet is kept as written. rc 1 on a symlink loop.
ps_phys() {
  local p=$1 rest="" n=0 t d
  while :; do
    if [ -L "$p" ]; then
      n=$((n + 1)); [ "$n" -gt 16 ] && return 1
      t=$(readlink "$p") || return 1
      case "$t" in /*) ;; *) t="${p%/*}/$t" ;; esac
      ps_lex "$t"; p=$PS_L; continue
    fi
    if [ -d "$p" ]; then p=$(cd -P "$p" 2>/dev/null && pwd -P) || return 1; break; fi
    if [ -e "$p" ]; then d=$(cd -P "${p%/*}/" 2>/dev/null && pwd -P) || return 1; p="${d%/}/${p##*/}"; break; fi
    [ "$p" = / ] && break
    rest="/${p##*/}$rest"; p=${p%/*}; [ -n "$p" ] || p=/
  done
  PS_P="${p%/}$rest"; [ -n "$PS_P" ] || PS_P=/
}

# ps_root <physical path> → PS_R the checkout that holds it: the nearest ancestor (the path itself excluded)
# with a .git entry, else the checkout of cwd / the project root
ps_root() {
  local d=${1%/*}
  while [ -n "$d" ]; do [ -e "$d/.git" ] && { PS_R=$d; return 0; }; d=${d%/*}; done
  PS_R=$PS_FALLBACK
}
ps_phys "$cwd" && PS_FALLBACK=$PS_P || PS_FALLBACK=$cwd
ps_root "$PS_FALLBACK/x"   # the checkout of cwd; without one, the project root
if [ -e "$PS_R/.git" ]; then PS_FALLBACK=$PS_R; elif ps_phys "$root"; then PS_FALLBACK=$PS_P; fi
PS_ROOTP=""; ps_phys "$root" && PS_ROOTP=$PS_P

# ps_rel <physical path> → PS_REL, lower-cased and relative to its checkout (. for its root); empty outside
ps_rel() {
  ps_root "$1"
  case "$1" in "$PS_R") PS_REL=. ;; "$PS_R"/*) ps_lc "${1#"$PS_R"/}"; PS_REL=$PS_LC ;; *) PS_REL="" ;; esac
}

# ps_cfg <lower-cased checkout-relative path> — an agent-config path (security.md *Agent configuration*)
ps_cfg() {
  case "$1" in .marvin/runs/*) case "${1##*/}" in ledger.md|build-brief*.md) return 0 ;; esac ;; esac
  case "$1" in .marvin/runs|.marvin/runs/*|.marvin/reports|.marvin/reports/*) return 1 ;; esac
  case "$1" in
    .claude|.claude/*|.mcp.json|agents.md|.marvin|.marvin/*|.docs/information|.docs/information/*) return 0 ;;
    */*) return 1 ;;
    claude*.md) return 0 ;;
  esac
  return 1
}

# ps_cred <absolute path> — a credential path (security.md *Credential hygiene*)
ps_cred() {
  local h b
  for h in "$HOME" "$PS_HOMEP"; do
    [ -n "$h" ] || continue
    case "$1" in
      "$h"/.ssh|"$h"/.ssh/*|"$h"/.aws|"$h"/.aws/*|"$h"/.config/gh|"$h"/.config/gh/*|"$h"/Library/Keychains|"$h"/Library/Keychains/*) return 0 ;;
      "$h"/.netrc|"$h"/.git-credentials|"$h"/.docker/config.json|"$h"/.npmrc|"$h"/.pypirc|"$h"/.kube/config) return 0 ;;
      "$h"/.gnupg|"$h"/.gnupg/*|"$h"/.config/gcloud|"$h"/.config/gcloud/*|"$h"/.azure|"$h"/.azure/*) return 0 ;;
      "$h"/.codex/auth.json|"$h"/.claude/.credentials.json) return 0 ;;
    esac
  done
  ps_lc "${1##*/}"; b=$PS_LC
  case "$b" in
    .env.example|.env.sample|.env.template|.env.dist) return 1 ;;
    .env|.env.*|.envrc|credentials) return 0 ;;
    *credentials*.json|*credentials*.yml|*credentials*.yaml|*credentials*.ini|*credentials*.toml|*credentials*.xml|*credentials*.csv) return 0 ;;
  esac
  return 1
}
PS_HOMEP=""; [ -n "${HOME:-}" ] && PS_HOMEP=$(cd -P "$HOME" 2>/dev/null && pwd -P)

# ps_ucfg <physical path> — user-level agent config: ~/.claude/**, ~/.codex/** (security.md *Agent configuration*)
ps_ucfg() {
  local h
  for h in "${HOME:-}" "$PS_HOMEP"; do
    [ -n "$h" ] || continue
    case "$1" in "$h"/.claude|"$h"/.claude/*|"$h"/.codex|"$h"/.codex/*) return 0 ;; esac
  done
  return 1
}
# ps_home_out <physical path> — under $HOME but outside both the checkout of cwd and the project root
ps_home_out() {
  local h c
  for c in "$PS_FALLBACK" "$PS_ROOTP"; do
    [ -n "$c" ] || continue
    case "$1" in "$c"|"$c"/*) return 1 ;; esac
  done
  for h in "${HOME:-}" "$PS_HOMEP"; do
    [ -n "$h" ] || continue
    case "$1" in "$h"/*) return 0 ;; esac
  done
  return 1
}
# ps_wide <physical path> — $HOME, / or an ancestor of $HOME: too wide a search root (rule 3)
ps_wide() {
  local h p=${1%/}
  [ -n "$p" ] || return 0
  for h in "${HOME:-}" "$PS_HOMEP"; do
    [ -n "$h" ] || continue
    case "$h/" in "$p"/*) return 0 ;; esac
  done
  return 1
}

# Text checks for what cannot be resolved: does it NAME a credential (3) or agent-config (2) path?
ps_names_cred() {
  ps_lc "$1"; local t=$PS_LC
  t=${t//.env.example/}; t=${t//.env.sample/}; t=${t//.env.template/}; t=${t//.env.dist/}
  case "$t" in *.ssh*|*.aws*|*.config/gh*|*keychains*|*.env*|*credentials*) return 0 ;; esac
  case "$t" in *.netrc*|*.docker/config.json*|*.npmrc*|*.pypirc*|*.kube/config*|*.gnupg*|*.config/gcloud*|*.azure*|*.codex/auth.json*) return 0 ;; esac
  return 1
}
ps_names_cfg() {
  ps_lc "$1"; local t=$PS_LC
  case "$t" in *.marvin/runs/*ledger.md*|*.marvin/runs/*build-brief*) return 0 ;; esac
  t=${t//.marvin\/runs/}; t=${t//.marvin\/reports/}
  case "$t" in
    *.claude/*|*.claude|*.claude[!a-z0-9_-]*|*.codex/*|*.codex|*.codex[!a-z0-9_-]*|*.mcp.json*|*claude.md*|*claude.local.md*|*agents.md*) return 0 ;;
    *.marvin/*|*.marvin|*.marvin[!a-z0-9_-]*|*.docs/information*) return 0 ;;
  esac
  return 1
}

# ps_ok_write <physical path> — rule 1 then rule 2 for one resolved write target; sets V on a breach
ps_ok_write() {
  ps_rel "$1"
  if [ "$ro" = 1 ]; then
    if [ -n "$PS_REL" ]; then
      case "$PS_REL" in
        .marvin/runs|.marvin/runs/*) ;;
        .docs/researches|.docs/researches/*) [ "$rs" = 1 ] || { V=1; return 1; } ;;
        *) V=1; return 1 ;;
      esac
    else
      case "$1" in
        /dev/*|/tmp/*|/private/tmp/*|/var/folders/*|/private/var/folders/*) ;;
        *) [ -n "$PS_TMPP" ] || { V=1; return 1; }
           case "$1" in "$PS_TMPP"/*) ;; *) V=1; return 1 ;; esac ;;
      esac
    fi
  fi
  ps_ucfg "$1" && { V=2; return 1; }
  [ -n "$PS_REL" ] && ps_cfg "$PS_REL" && { V=2; return 1; }
  return 0
}
PS_TMPP=""; [ "$ro" = 1 ] && [ -n "${TMPDIR:-}" ] && PS_TMPP=$(cd -P "$TMPDIR" 2>/dev/null && pwd -P)

# VAR=value assignments seen earlier in the command line: name PS_VN, value PS_VV, PS_VU=1 when the
# assignment is not a plain top-level one (in a function, subshell, if/case/loop body, local, +=, for)
PS_NV=0
ps_setvar() { PS_VN[$PS_NV]=$1; PS_VV[$PS_NV]=$2; PS_VU[$PS_NV]=$3; PS_NV=$((PS_NV + 1)); }
# ps_rep <text> <from> <to> → PS_RP, every <from> replaced; a $NAME occurrence followed by a name
# character is a longer name and kept (no ${//}: bash 5.2 treats & in its replacement specially)
ps_rep() {
  local s=$1 out="" post
  while :; do
    case "$s" in
      *"$2"*) out="$out${s%%"$2"*}"; post=${s#*"$2"}
              case "$2" in '${'*) out="$out$3" ;; *) case "$post" in [A-Za-z0-9_]*) out="$out$2" ;; *) out="$out$3" ;; esac ;; esac
              s=$post ;;
      *) PS_RP="$out$s"; return 0 ;;
    esac
  done
}
# ps_cands <word> → PS_C[0..PS_NC-1]: the word with every recorded value of each variable it names
# substituted, one candidate per combination (at most 16); PS_U=1 when it names a variable that is not
# plainly resolvable (or the combinations overflow), PS_UV then holds those variables' recorded values
ps_cands() {
  local w=$1 i=$PS_NV j n c k seen=" " u
  local -a nw
  PS_C=("$w"); PS_NC=1; PS_U=0; PS_UV=""
  case "$w" in *'$'*) ;; *) return 0 ;; esac
  while [ "$i" -gt 0 ]; do
    i=$((i - 1)); n=${PS_VN[$i]}
    case "$seen" in *" $n "*) continue ;; esac
    seen="$seen$n "
    ps_rep "$w" "\${$n}" ""; ps_rep "$PS_RP" "\$$n" ""; [ "$PS_RP" = "$w" ] && continue
    u=0; j=0
    while [ "$j" -lt "$PS_NV" ]; do
      [ "${PS_VN[$j]}" = "$n" ] && { [ "${PS_VU[$j]}" = 1 ] && u=1; PS_UV="$PS_UV ${PS_VV[$j]}"; }
      j=$((j + 1))
    done
    [ "$u" = 1 ] && { PS_U=1; continue; }
    nw=(); k=0
    while [ "$k" -lt "$PS_NC" ]; do
      c=${PS_C[$k]}; j=$PS_NV
      while [ "$j" -gt 0 ]; do
        j=$((j - 1)); [ "${PS_VN[$j]}" = "$n" ] || continue
        ps_rep "$c" "\${$n}" "${PS_VV[$j]}"; ps_rep "$PS_RP" "\$$n" "${PS_VV[$j]}"; nw[${#nw[@]}]=$PS_RP
      done
      k=$((k + 1))
    done
    [ "${#nw[@]}" -gt 16 ] && { PS_U=1; return 0; }
    PS_C=("${nw[@]}"); PS_NC=${#nw[@]}
  done
}

# ps_w <path or word> <base> [lit] — a write target: every candidate of the word (ps_cands) is checked
ps_w() {
  local k=0
  [ -n "$1" ] || return 0
  if [ -n "${3:-}" ]; then ps_w1 "$1" "$2" "$3"; return; fi
  ps_cands "$1"
  if [ "$PS_U" = 1 ]; then
    [ "$ro" = 1 ] && { V=1; return 1; }
    ps_names_cfg "$1 $PS_UV" && { V=2; return 1; }
  fi
  while [ "$k" -lt "$PS_NC" ]; do ps_w1 "${PS_C[$k]}" "$2" || return 1; k=$((k + 1)); done
  return 0
}
ps_w1() {
  local v=$1 m IFS
  [ -n "$v" ] || return 0
  case "$v" in /dev/*) return 0 ;; esac
  if ! ps_abs "$v" "$2" "${3:-}"; then
    [ "$ro" = 1 ] && { V=1; return 1; }
    ps_names_cfg "$v" && { V=2; return 1; }
    return 0
  fi
  ps_phys "$PS_A" || { V=2; [ "$ro" = 1 ] && V=1; return 1; }
  ps_ok_write "$PS_P" || return 1
  if [ -z "${3:-}" ]; then
    case "$v" in
      *'*'*|*'?'*|*'['*)
        IFS='
'
        for m in $PS_A; do
          [ "$m" = "$PS_A" ] && continue
          ps_phys "$m" && ps_ok_write "$PS_P" || { [ -n "$V" ] || V=2; return 1; }
        done ;;
    esac
  fi
  return 0
}

# ps_r <path or word> <base> [lit] — a read candidate (rule 3), every candidate of the word checked
ps_r() {
  local k=0
  [ -n "$1" ] || return 0
  if [ -n "${3:-}" ]; then ps_r1 "$1" "$2" "$3"; return; fi
  ps_cands "$1"
  [ "$PS_U" = 1 ] && ps_names_cred "$1 $PS_UV" && { V=3; return 1; }
  while [ "$k" -lt "$PS_NC" ]; do ps_r1 "${PS_C[$k]}" "$2" || return 1; k=$((k + 1)); done
  return 0
}
ps_r1() {
  local v=$1 m IFS hit=0
  [ -n "$v" ] || return 0
  if [ -z "${3:-}" ]; then
    case "$v $2" in
      *.[Ss][Ss][Hh]*|*.[Aa][Ww][Ss]*|*.[Cc][Oo][Nn][Ff][Ii][Gg]*|*[Kk][Ee][Yy][Cc][Hh][Aa][Ii][Nn]*|*.[Ee][Nn][Vv]*|*[Cc][Rr][Ee][Dd][Ee][Nn][Tt][Ii][Aa][Ll][Ss]*|*'~'*|*'$'*) ;;
      *.[Nn][Ee][Tt][Rr][Cc]*|*.[Dd][Oo][Cc][Kk][Ee][Rr]*|*.[Nn][Pp][Mm][Rr][Cc]*|*.[Pp][Yy][Pp][Ii][Rr][Cc]*|*.[Kk][Uu][Bb][Ee]*|*.[Gg][Nn][Uu][Pp][Gg]*|*.[Aa][Zz][Uu][Rr][Ee]*|*.[Cc][Oo][Dd][Ee][Xx]*|*.[Cc][Ll][Aa][Uu][Dd][Ee]*) ;;
      *'*'*|*'?'*|*'['*) ;;
      *) return 0 ;;
    esac
  fi
  if ! ps_abs "$v" "$2" "${3:-}"; then ps_names_cred "$v" && { V=3; return 1; }; return 0; fi
  ps_cred "$PS_A" && { V=3; return 1; }
  ps_phys "$PS_A" && ps_cred "$PS_P" && { V=3; return 1; }
  if [ -z "${3:-}" ]; then
    case "$v" in
      *'*'*|*'?'*|*'['*)
        IFS='
'
        for m in $PS_A; do
          [ "$m" = "$PS_A" ] && continue
          hit=1
          { ps_cred "$m" || { ps_phys "$m" && ps_cred "$PS_P"; }; } && { V=3; return 1; }
        done
        [ "$hit" = 1 ] || ! ps_names_cred "$v" || { V=3; return 1; } ;;
    esac
  fi
  return 0
}

# The Bash splitter: prints one record per line — D<TAB>cd target (? = unknown), W<TAB>write target,
# A<TAB>read candidate, C<TAB>substituted, sh -c or stdin-shell heredoc text (newlines as \036), G<TAB>git
# write verb, S<TAB>NAME=value assignment (U<TAB> one in a block, subshell, local, += or for list),
# O<TAB> an opaque command, E<TAB> a parse failure.
IFS= read -r -d '' PS_AWK <<'AWK' || true
function emit(t, v) { gsub(/\t/, " ", v); gsub(/\n/, "\036", v); print t "\t" v }
function base(t,   i) { while ((i = index(t, "/")) > 0) t = substr(t, i + 1); return t }
function wr(t) { if (t != "") emit("W", t) }
function rd(t,   k, v) {
  if (t == "") return
  if (t ~ /^-/) { if ((k = index(t, "=")) > 0) { v = substr(t, k + 1); if (v != "") emit("A", v) } return }
  emit("A", t)
}
function collect(n, vo,   i, t, ended) {
  np = 0; ended = 0
  for (i = 1; i <= n; i++) {
    t = AR[i]
    if (!ended && t == "--") { ended = 1; continue }
    if (!ended && t ~ /^-./) { if (index(" " vo " ", " " t " ")) i++; continue }
    if (t == "") continue
    PS[++np] = t
  }
}
function redir(op, t) {
  if (op == ">&" || op == "<&") { if (t ~ /^[0-9]+-?$/ || t == "-" || op == "<&") return; wr(t); return }
  if (op == "<") { rd(t); return }
  if (op == "<<<") return
  wr(t)
}
function flushw() {
  if (!inw) return
  if (rop != "") { redir(rop, w); rop = "" }
  else if (hdp) { hdn++; HD[hdn] = w; HQ[hdn] = wq; HT[hdn] = hdt; HX[hdn] = 0; hdp = 0 }
  else CW[++nw] = w
  w = ""; inw = 0; wq = 0
}
function endcmd() {
  flushw()
  if (rop != "" || hdp) { err = 1; rop = ""; hdp = 0 }
  if (nw > 0) sem()
  nw = 0; CMDH = hdn
}
# stdin <> — this command is a shell reading its script from stdin: its heredocs are command text
function stdin(   k) { emit("O", ""); for (k = CMDH + 1; k <= hdn; k++) HX[k] = 1 }
# asg <word> [u] — a VAR=value word: S plain, U when inside a block or subshell, a += or u (local, for)
function asg(t, u) {
  if (t ~ /^[A-Za-z_][A-Za-z0-9_]*\+=/) { sub(/\+=/, "=", t); emit("U", t); return }
  if (t ~ /^[A-Za-z_][A-Za-z0-9_]*=/) emit((u || blk > 0 || par > 0) ? "U" : "S", t)
}
function sem(   s, b, c, n, i, j, k, t, v, tgt, inpl, scr, gd, sb, mv, hc, ext, dir, out, seen, nf, F) {
  s = 1
  while (s <= nw) {
    t = CW[s]
    if (t ~ /^[A-Za-z_][A-Za-z0-9_]*\+?=/) { s++; continue }
    b = t
    if (b == "if" || b == "while" || b == "until" || b == "{") { blk++; s++; continue }
    if (b == "fi" || b == "done" || b == "esac" || b == "}") { if (blk > 0) blk--; s++; continue }
    if (b == "then" || b == "do" || b == "else" || b == "elif" || b == "!") { s++; continue }
    b = base(t)
    if (b == "sudo" || b == "doas" || b == "command" || b == "env" || b == "nohup" || b == "time" || b == "exec" || b == "builtin" || b == "nice" || b == "stdbuf" || b == "timeout") {
      s++
      while (s <= nw && CW[s] ~ /^-/) {
        if ((b == "sudo" && CW[s] ~ /^-[ughpCDrtUT]$/) || (b == "env" && CW[s] ~ /^-[uCSP]$/) || (b == "nice" && CW[s] == "-n") || (b == "timeout" && CW[s] ~ /^-[sk]$/)) s++
        s++
      }
      if (b == "timeout" && s <= nw) s++
      continue
    }
    break
  }
  if (s > nw) { for (i = 1; i <= nw; i++) asg(CW[i]); return }
  c = base(CW[s]); n = 0; split("", AR)
  for (i = s + 1; i <= nw; i++) AR[++n] = CW[i]
  if (c == "export" || c == "readonly") { for (i = 1; i <= n; i++) asg(AR[i]); return }
  if (c == "declare" || c == "typeset" || c == "local") { for (i = 1; i <= n; i++) asg(AR[i], 1); return }
  if (c == "for" || c == "select" || c == "case") {
    blk++
    if (c != "case" && n >= 1) for (i = 3; i <= n; i++) if (AR[2] == "in") asg(AR[1] "=" AR[i], 1)
    return
  }
  if (c == "cd" || c == "pushd") { collect(n, ""); if (np == 0 || PS[1] == "-") emit("D", "?"); else emit("D", PS[1]); return }
  if (c == "tee") { collect(n, ""); for (i = 1; i <= np; i++) wr(PS[i]); return }
  if (c == "cp" || c == "mv" || c == "install" || c == "rsync" || c == "ln") {
    tgt = ""; mv = (c == "mv" || c == "ln")
    for (i = 1; i <= n; i++) {
      if (AR[i] == "-t" || AR[i] == "--target-directory") tgt = AR[i + 1]
      else if (AR[i] ~ /^--target-directory=/) tgt = substr(AR[i], 20)
    }
    collect(n, "-t --target-directory -S -m -o -g")
    if (tgt != "") { wr(tgt); for (i = 1; i <= np; i++) if (PS[i] != tgt) { if (mv) wr(PS[i]); else rd(PS[i]) } }
    else { for (i = 1; i < np; i++) { if (mv) wr(PS[i]); else rd(PS[i]) } if (np) wr(PS[np]) }
    return
  }
  if (c == "rm" || c == "rmdir" || c == "unlink" || c == "shred" || c == "truncate" || c == "touch" || c == "mkdir") {
    collect(n, c == "truncate" ? "-s -r --size --reference" : c == "touch" ? "-t -d -r" : c == "mkdir" ? "-m --mode" : c == "shred" ? "-n -s" : "")
    for (i = 1; i <= np; i++) wr(PS[i]); return
  }
  if (c == "chmod" || c == "chown" || c == "chgrp") {
    collect(n, ""); j = 2; for (i = 1; i <= n; i++) if (AR[i] ~ /^--reference=/) j = 1
    for (i = j; i <= np; i++) wr(PS[i]); return
  }
  if (c == "dd") { for (i = 1; i <= n; i++) { if (AR[i] ~ /^of=/) wr(substr(AR[i], 4)); else if (AR[i] ~ /^if=/) rd(substr(AR[i], 4)) } return }
  if (c == "sed") {
    inpl = 0; scr = 0
    for (i = 1; i <= n; i++) {
      if (AR[i] ~ /^-[A-Za-z]*i/ || AR[i] ~ /^--in-place/) inpl = 1
      if (AR[i] == "-e" || AR[i] == "-f" || AR[i] ~ /^--(expression|file)/) scr = 1
    }
    collect(n, "-e -f -l --expression --file")
    for (i = scr ? 1 : 2; i <= np; i++) { if (inpl) wr(PS[i]); else rd(PS[i]) }
    return
  }
  if (c == "perl") {
    emit("O", ""); inpl = 0; scr = 0
    for (i = 1; i <= n; i++) { if (AR[i] ~ /^-[A-Za-z0-9]*i/) inpl = 1; if (AR[i] ~ /^-[A-Za-z0-9]*[eE]$/) scr = 1 }
    for (i = 1; i <= n; i++) if (AR[i] ~ /^-[A-Za-z0-9]*[eE]$/) AR[i + 1] = ""
    collect(n, "-I -M -m")
    for (i = scr ? 1 : 2; i <= np; i++) { if (inpl) wr(PS[i]); else rd(PS[i]) }
    return
  }
  if (c == "awk" || c == "gawk") {
    for (i = 1; i <= n; i++) if (AR[i] ~ /inplace/ || AR[i] ~ /system\(|[>|]|getline/) emit("O", "")
    collect(n, "-f -v -F -i"); for (i = 2; i <= np; i++) rd(PS[i]); return
  }
  if (c == "git") {
    gd = ""
    for (i = 1; i <= n && AR[i] ~ /^-/; i++) {
      t = AR[i]
      if (t == "-C") { gd = AR[i + 1]; i++ }
      else if (t == "-c" || t == "--git-dir" || t == "--work-tree" || t == "--namespace") i++
    }
    sb = (i <= n) ? AR[i] : ""
    if (sb ~ /^(apply|am|merge|pull)$/) { dir = "."; for (j = i + 1; j <= n; j++) if (AR[j] ~ /^--directory=/) dir = substr(AR[j], 13)
      wr(gd != "" && dir !~ /^\// ? gd "/" dir : dir) }
    if (sb ~ /^(commit|checkout|reset|push|stash|apply|merge|rebase|clean|switch|restore|rm|mv|pull|cherry-pick|revert|am|add)$/ \
        && !(sb == "stash" && (AR[i + 1] == "list" || AR[i + 1] == "show"))) emit("G", sb)
    for (j = i + 1; j <= n; j++) {
      t = AR[j]; if (t ~ /^-/ || t == "") continue
      if (gd != "" && t !~ /^\//) t = gd "/" t
      if (sb ~ /^(checkout|restore|rm|mv|clean)$/) wr(t); else rd(t)
    }
    return
  }
  if (c == "curl") {
    seen = 0; dir = ""
    for (i = 1; i <= n; i++) {
      t = AR[i]
      if (t == "--output" || t == "--cookie-jar" || t == "--dump-header" || t == "--trace" || t == "--trace-ascii" || t == "--stderr" || t == "--libcurl" || t == "-c" || t == "-D") { wr(AR[i + 1]); i++; continue }
      if (t ~ /^--output=/) { wr(substr(t, 10)); continue }
      if (t == "--output-dir") { dir = AR[i + 1]; i++; continue }
      if (t == "--remote-name" || t == "--remote-name-all") { seen = 1; continue }
      if (t ~ /^-[A-Za-z]+$/ && index(t, "o")) { k = index(t, "o"); v = substr(t, k + 1); if (v == "") { v = AR[i + 1]; i++ } wr(v); continue }
      if (t ~ /^-[A-Za-z]*O/) { seen = 1; continue }
      if (t ~ /^-[A-Za-z]+$/ && t ~ /[HdXuAebKFTEw]$/) { if (t ~ /[dKTF]$/) { v = AR[i + 1]; sub(/^[^@]*@/, "", v); sub(/^@/, "", v); rd(v) } i++; continue }
      if ((k = index(t, "@")) > 0) t = substr(t, k + 1)
      rd(t)
    }
    if (seen) wr(dir != "" ? dir : ".")
    return
  }
  if (c == "wget") {
    seen = 0; out = ""; dir = ""
    for (i = 1; i <= n; i++) {
      t = AR[i]
      if (t == "--output-document") { out = AR[i + 1]; seen = 1; i++; continue }
      if (t ~ /^--output-document=/) { out = substr(t, 19); seen = 1; continue }
      if (t == "--directory-prefix") { dir = AR[i + 1]; i++; continue }
      if (t ~ /^--directory-prefix=/) { dir = substr(t, 20); continue }
      if (t == "--output-file" || t == "--append-output") { wr(AR[i + 1]); i++; continue }
      if (t ~ /^-[A-Za-z]+/ && t !~ /^--/) {
        if ((k = index(t, "O")) > 0) { v = substr(t, k + 1); if (v == "") { v = AR[i + 1]; i++ } out = v; seen = 1; continue }
        if ((k = index(t, "P")) > 0) { v = substr(t, k + 1); if (v == "") { v = AR[i + 1]; i++ } dir = v; continue }
        if (t ~ /[oa]$/) { wr(AR[i + 1]); i++ }
        continue
      }
      rd(t)
    }
    if (seen) { if (out != "-") wr(out) } else wr(dir != "" ? dir : ".")
    return
  }
  if (c == "tar" || c == "gtar" || c == "bsdtar") {
    ext = 0; dir = ""; nf = 0
    for (i = 1; i <= n; i++) {
      t = AR[i]
      if (i == 1 && t ~ /^[A-Za-z]+$/) { if (t ~ /x/) ext = 1; continue }
      if (t == "--extract" || t == "--get" || (t ~ /^-[A-Za-z]+$/ && t ~ /x/)) ext = 1
      if (t == "-C" || t == "--directory") { dir = AR[i + 1]; i++; continue }
      if (t ~ /^--directory=/) { dir = substr(t, 13); continue }
      if (t ~ /^-/) continue
      F[++nf] = t
    }
    for (i = 1; i <= nf; i++) { rd(F[i]); if (dir != "" && F[i] !~ /^\//) rd(dir "/" F[i]) }
    if (ext) wr(dir != "" ? dir : ".")
    return
  }
  if (c == "unzip") {
    dir = ""; seen = 1
    for (i = 1; i <= n; i++) {
      t = AR[i]
      if (t == "-d") { dir = AR[i + 1]; i++; continue }
      if (t ~ /^-d./) { dir = substr(t, 3); continue }
      if (t ~ /^-[A-Za-z0-9]*[lptvZz]/) seen = 0
      rd(t)
    }
    if (seen) wr(dir != "" ? dir : ".")
    return
  }
  if (c == "patch") {
    dir = ""; out = 0; nf = 0
    for (i = 1; i <= n; i++) {
      t = AR[i]
      if (t == "-o" || t == "--output" || t == "-r" || t == "--reject-file") { wr(AR[i + 1]); out = 1; i++; continue }
      if (t ~ /^--output=/) { wr(substr(t, 10)); out = 1; continue }
      if (t == "-d" || t == "--directory") { dir = AR[i + 1]; i++; continue }
      if (t ~ /^--directory=/) { dir = substr(t, 13); continue }
      if (t == "-i" || t == "--input") { rd(AR[i + 1]); i++; continue }
      if (t == "-p" || t == "-F" || t == "-B" || t == "-D" || t == "-V" || t == "-Y" || t == "-z") { i++; continue }
      if (t ~ /^-/) continue
      F[++nf] = t
    }
    if (nf == 0 && !out) wr(dir != "" ? dir : ".")
    else if (nf >= 1 && !out) wr(dir != "" && F[1] !~ /^\// ? dir "/" F[1] : F[1])
    else if (nf >= 1) rd(F[1])
    for (i = 2; i <= nf; i++) rd(F[i])
    return
  }
  if (c == "find") {
    for (i = 1; i <= n; i++) if (AR[i] ~ /^-(delete|exec|execdir|ok|okdir|fprint|fprint0|fprintf|fls)$/) emit("O", "")
    for (i = 1; i <= n; i++) if (AR[i] !~ /^-/) rd(AR[i]); return
  }
  if (c == "xargs" || c == "eval" || c == "source" || c == "." || c ~ /^python[0-9.]*$/ || c == "node" || c == "nodejs" || c == "ruby" || c == "php" || c == "deno" || c == "bun" || c == "lua" || c == "osascript" || c == "pwsh" || c == "powershell") {
    emit("O", ""); for (i = 1; i <= n; i++) rd(AR[i]); return
  }
  if (c == "bash" || c == "sh" || c == "zsh" || c == "dash" || c == "ksh") {
    hc = 0; scr = 0; inpl = 0
    for (i = 1; i <= n; i++) {
      t = AR[i]
      if (t ~ /^-[A-Za-z]*c$/) {
        hc = 1
        if (i == n) emit("O", "")
        else { emit("C", AR[i + 1]); if (AR[i + 1] ~ /[$`]/) emit("O", ""); i++ }
        continue
      }
      if (!scr && !inpl) {
        if (t == "-o" || t == "+o" || t == "-O" || t == "+O" || t == "--rcfile" || t == "--init-file") { i++; continue }
        if (t == "-") { inpl = 1; continue }
        if (t ~ /^[-+]/) { if (t ~ /^-[A-Za-z]*s/) inpl = 1; continue }
        scr = 1
      }
      rd(t)
    }
    if (!hc && !scr) stdin()
    return
  }
  for (i = 1; i <= n; i++) rd(AR[i])
}
# subst <i after "$(" or "<(" > — the index of the matching ")" (0 = none); its text in SUB
function subst(i, L,   d, c, q, st) {
  d = 1; q = 0; st = i
  for (; i <= L; i++) {
    c = C[i]
    if (q == 1) { if (c == "'") q = 0; continue }
    if (c == "\\") { i++; continue }
    if (q == 2) { if (c == "\"") q = 0; continue }
    if (c == "'") q = 1
    else if (c == "\"") q = 2
    else if (c == "(") d++
    else if (c == ")") { if (--d == 0) { SUB = substr(S, st, i - st); return i } }
  }
  return 0
}
function bq(i, L,   st) {
  st = i
  for (; i <= L; i++) { if (C[i] == "\\") { i++; continue } if (C[i] == "`") { SUB = substr(S, st, i - st); return i } }
  return 0
}
# heredocs <i at the newline> — skips every pending body; the index after the last delimiter line
function heredocs(i, L,   k, d, dl, j, m, ok, body) {
  i++
  while (hdd < hdn) {
    hdd++; d = HD[hdd]; dl = length(d); ok = 0; body = ""
    while (i <= L) {
      k = i; if (HT[hdd]) while (k <= L && C[k] == "\t") k++
      m = (substr(S, k, dl) == d && (k + dl > L || C[k + dl] == "\n"))
      for (j = i; j <= L && C[j] != "\n"; j++) if (!HQ[hdd] && (C[j] == "`" || (C[j] == "$" && C[j + 1] == "("))) emit("O", "")
      if (!m && HX[hdd]) body = body substr(S, k, j - k) "\n"
      i = j + 1
      if (m) { ok = 1; break }
    }
    if (!ok) { err = 1; return L + 1 }
    if (HX[hdd]) emit("C", body)
  }
  return i
}
function parse(L,   i, c, j, op) {
  i = 1
  while (i <= L) {
    c = C[i]
    if (q == 1) { for (j = i; j <= L && C[j] != "'"; j++); w = w substr(S, i, j - i); if (j <= L) q = 0; i = j + 1; continue }
    if (q == 2) {
      if (c == "\"") { q = 0; i++; continue }
      if (c == "\\") { if (i < L && index("\"\\$`", C[i + 1])) { w = w C[i + 1]; i += 2; continue } if (C[i + 1] == "\n") { i += 2; continue } }
      if (c == "$" && C[i + 1] == "(") { j = subst(i + 2, L); if (!j) { err = 1; break } emit("C", SUB); w = w "$(" SUB ")"; i = j + 1; continue }
      if (c == "`") { j = bq(i + 1, L); if (!j) { err = 1; break } emit("C", SUB); w = w "`" SUB "`"; i = j + 1; continue }
      for (j = i + 1; j <= L && C[j] != "\"" && C[j] != "\\" && C[j] != "$" && C[j] != "`"; j++);
      w = w substr(S, i, j - i); i = j; continue
    }
    if (c == "\\") { if (i < L && C[i + 1] != "\n") { w = w C[i + 1]; inw = 1; wq = 1 } i += 2; continue }
    if (c == "'") { q = 1; inw = 1; wq = 1; i++; continue }
    if (c == "\"") { q = 2; inw = 1; wq = 1; i++; continue }
    if ((c == "$" || c == "<" || c == ">") && C[i + 1] == "(") {
      j = subst(i + 2, L); if (!j) { err = 1; break }
      emit("C", SUB); if (c != "$") flushw(); w = w "$(" SUB ")"; inw = 1; i = j + 1; continue
    }
    if (c == "`") { j = bq(i + 1, L); if (!j) { err = 1; break } emit("C", SUB); w = w "`" SUB "`"; inw = 1; i = j + 1; continue }
    if (c == " " || c == "\t") { flushw(); i++; continue }
    if (c == "#" && !inw) { while (i <= L && C[i] != "\n") i++; continue }
    if (c == "\n") { endcmd(); i = heredocs(i, L); continue }
    if (c == ";" || c == "(" || c == ")") { endcmd(); if (c == "(") par++; else if (c == ")" && par > 0) par--; i++; continue }
    if (c == "|") { endcmd(); i++; if (C[i] == "|" || C[i] == "&") i++; continue }
    if (c == "&") {
      if (C[i + 1] == ">") { flushw(); i += 2; op = "&>"; if (C[i] == ">") { op = "&>>"; i++ } rop = op; continue }
      endcmd(); i++; if (C[i] == "&") i++; continue
    }
    if (c == ">" || c == "<") {
      if (inw && !wq && w ~ /^[0-9]+$/) { w = ""; inw = 0 } else flushw()
      op = c; i++
      if (c == ">") { if (C[i] == ">" || C[i] == "|" || C[i] == "&") { op = op C[i]; i++ } }
      else if (C[i] == "<") { op = "<<"; i++; if (C[i] == "<") { op = "<<<"; i++ } else if (C[i] == "-") { op = "<<-"; i++ } }
      else if (C[i] == ">" || C[i] == "&") { op = op C[i]; i++ }
      if (op == "<<" || op == "<<-") { hdp = 1; hdt = (op == "<<-") } else rop = op
      continue
    }
    for (j = i + 1; j <= L && index(" \t\n;&|()<>'\"\\`$#", C[j]) == 0; j++);
    w = w substr(S, i, j - i); inw = 1; i = j
  }
  if (q) err = 1
  endcmd()
  if (hdn > hdd) err = 1
  if (err) emit("E", "")
}
{ S = (NR > 1) ? S "\n" $0 : $0 }
END { L = split(S, C, ""); parse(L) }
AWK

PS_TAB=$(printf '\t'); PS_RS=$(printf '\036')
# ps_bash <command> <base> <depth> — walks the splitter's records in order; sets V on a breach
ps_bash() {
  local text=$1 b=$2 depth=$3 recs line t v opq=0 err=0 NL='
'
  recs=$(printf '%s' "$text" | LC_ALL=C awk "$PS_AWK" 2>/dev/null) || err=1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    t=${line%%"$PS_TAB"*}; v=${line#*"$PS_TAB"}
    case "$t" in
      D) if [ "$v" = '?' ]; then b='?'; elif ps_abs "$v" "$b"; then b=$PS_A; else b='?'; fi ;;
      W) ps_w "$v" "$b" || return 1 ;;
      A) ps_r "$v" "$b" || return 1 ;;
      G) [ "$ro" = 1 ] && { V=1; return 1; } ;;
      S) if [ "$depth" = 0 ]; then ps_setvar "${v%%=*}" "${v#*=}" 0; else ps_setvar "${v%%=*}" "${v#*=}" 1; fi ;;
      U) ps_setvar "${v%%=*}" "${v#*=}" 1 ;;
      C) v=${v//"$PS_RS"/$NL}
         if [ "$depth" -lt 3 ]; then ps_bash "$v" "$b" $((depth + 1)) || return 1; else opq=1; fi ;;
      O) opq=1 ;;
      E) err=1 ;;
    esac
  done <<EOF
$recs
EOF
  if [ "$opq" = 1 ] || [ "$err" = 1 ]; then
    ps_names_cred "$text" && { V=3; return 1; }
    ps_names_cfg "$text" && { V=2; return 1; }
  fi
  return 0
}

case "$tool" in
  Write|Edit|MultiEdit|NotebookEdit) ps_w "$val" "$cwd" lit ;;
  Read) ps_r "$val" "$cwd" lit ;;
  Grep|Glob)
        [ -n "$val" ] && ps_r "$val" "$cwd" lit
        if [ -z "$V" ]; then
          g=$val; [ -n "$g" ] || g=$cwd
          if ps_abs "$g" "$cwd" lit && ps_phys "$PS_A"; then ps_wide "$PS_P" && V=3; ps_home_out "$PS_P" && V=3; else V=3; fi
        fi
        if [ -z "$V" ] && [ "$tool" = Grep ]; then g=$(printf '%s' "$MH_IN" | mh_get tool_input.glob) && ps_names_cred "$g" && V=3; fi ;;
  Bash) ps_bash "$val" "$cwd" 0 ;;
esac
[ "$BIG" = 1 ] && V=0
[ -n "$V" ] || exit 0

SET="setting: persona_scope in .marvin/PROJECT-INFO.md (block | advise | off)"
case "$V" in
  0) R="Marvin persona scope: this tool call is larger than the hook can check (16 MiB input, 4 MiB Bash command); split it into smaller calls. $SET." ;;
  1) R="Marvin persona scope, rule 1: a read-only persona (validator, researcher) writes only its run folder under .marvin/runs/ (the researcher also its memo under .docs/researches/); report what should change instead (.marvin/agents/guardrails.md per-persona rows). $SET." ;;
  2) R="Marvin persona scope, rule 2: a sub-agent never writes an agent-config path; report the need for the orchestrator (.marvin/agents/guardrails.md agent-config-edit; .marvin/agents/security.md Agent configuration). $SET." ;;
  *) R="Marvin persona scope, rule 3: a sub-agent never reads a credential path, nor searches from the home folder or above it; report the need for the orchestrator (.marvin/agents/guardrails.md credential-read; .marvin/agents/security.md Credential hygiene). $SET." ;;
esac
if [ "$mode" = block ]; then
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$R"
else
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"%s"}}\n' "$R"
fi
exit 0
