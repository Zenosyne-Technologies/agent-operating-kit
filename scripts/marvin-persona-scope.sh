#!/usr/bin/env bash
# marvin-persona-scope.sh — PreToolUse hook for the marvin plugin (v0.48.0, AOS-351; OWASP AST03/AST06).
# Matcher: Write|Edit|MultiEdit|NotebookEdit|Bash|Read|Grep|Glob. Acts ONLY on a marvin:* sub-agent's call (the
# input's agent_type; absent = the orchestrator, which is never scoped). Reads only agent_type, tool_name,
# tool_input and cwd — fields every supported CLI (2.1.318+) sends. Three rules, owned elsewhere and enforced
# here (decision D9: no brief reservation — the orchestrator makes these edits itself):
#   rule 1 — a read-only persona (validator-completion|security|visual, researcher) writes only under
#            .marvin/runs/ (the researcher also <docs_location>/researches/, its memo home — planning-research.md), or
#            outside the project in a temp dir or /dev — a $(mktemp …) or `mktemp …` dir too, whatever its
#            options or template, unless TMPDIR is assigned in the same command; owner: guardrails.md
#            per-persona rows. Bash counts explicit write syntax only (spec C2, C-D8): redirects, tee, cp/mv/
#            install/rsync/ln/ditto, rm/rmdir/unlink/shred/truncate/touch/mkdir/mkfifo/mknod, chmod/chown/chgrp,
#            dd of=, sed -i, perl -i, sort -o, sponge, uniq OUT, tar -c/-x, zip, cpio -o/-i/-p, find -delete,
#            downloads and unpackers, the git write verbs (tag/branch/config/update-ref/notes/init/clone/
#            worktree/submodule too), git's output files (--output, format-patch/archive -o, bundle create) and
#            editors or db shells with a file argument (ex/vi/vim/nvim/ed/nano/emacs, sqlite3 — C-D17); test
#            runners and builds pass.
#   rule 2 — no marvin:* persona writes an agent-config path (security.md *Agent configuration*: .claude/ and
#            .marvin/ at any depth, the user-level ~/.claude/ and ~/.codex/ too; git internals — a .git gitfile
#            or anything under .git/, of every worktree of the project (C-D12, C-D16) — and the user-level git
#            config ~/.gitconfig, ~/.config/git/, $XDG_CONFIG_HOME/git/, $GIT_CONFIG_GLOBAL) outside the
#            sub-agent write areas .marvin/runs/ and .marvin/reports/ — a ledger.md or build-brief*.md under .marvin/runs/ is the orchestrator's
#            (briefing.md item 11) — guardrails.md agent-config-edit. Git's own verbs (add, commit, checkout,
#            merge, rebase, stash, pull) still write .git; a git config write (`git config` set/unset/edit/
#            section ops, -c, --config-env, clone -c) is allowed only for an inert key (C-D15: user.name/email,
#            color.*, commit.gpgsign=false, init.defaultbranch, pull.rebase/ff, push.default/autosetupremote,
#            fetch.prune, merge.conflictstyle, core.autocrlf/filemode/ignorecase), GIT_CONFIG_KEY_n/PARAMETERS
#            never; git init/clone --template or --separate-git-dir, GIT_TEMPLATE_DIR/GIT_CONFIG_GLOBAL and a
#            git subcommand only known at run time never (C-D16), git sparse-checkout never (C-D17);
#            marvin-kit-manifest.sh record denies too.
#   rule 3 — no marvin:* persona reads or overwrites a credential path (security.md *Credential hygiene*;
#            guardrails.md credential-read), and no Grep or Glob searches from $HOME, / or an ancestor of $HOME.
# Two guarantee tiers (C-D8, C-D11). Tier A (Write/Edit/MultiEdit/NotebookEdit/Read/Grep/Glob) is complete: a
# path is normalised (~ expanded, a Windows drive-letter spelling — C:\x, C:/x on a Windows host only, and in
# the cwd, HOME and the root candidates too — turned into /c/x by mh_path (AOS-428), ./ and .. collapsed,
# every symlink resolved; a Glob pattern's /, ~, drive letter or .. prefix folded into its root), case-folded
# (ASCII, and non-ASCII through python3 casefold + NFC; without python3 a non-ASCII name that could fold to a
# guarded name denies, and is unresolvable for a read-only persona), and
# classified relative to the PROJECT root — the main checkout, the parent of the git common dir (mh_proot:
# CLAUDE_PROJECT_DIR only when it is that, or there is no git), else the part before /.claude/worktrees/; a
# path under .claude/worktrees/<name>/ re-roots at that worktree; a nested .git inside the project is never a
# root; every other candidate root (a re-pointed git common dir, each .marvin ancestor of CLAUDE_PROJECT_DIR)
# classifies too, and persona_scope is read from all of them: the stricter applies (block > advise > off; a
# PROJECT-INFO.md that is not a readable regular file is block).
# Tier B (Bash) is best-effort: words are split (quotes and escapes removed, $'..' decoded, {a,b} and {a..b}
# expanded, heredocs, $( ) and backticks recursed, cd followed, VAR=value substituted left to right — the
# longest name, as the shell reads it — to a true fixed point, sh -c / +c text (it inherits the shell's stdin:
# an opaque part makes the whole command text-checked), zip -TT text, a shell reading stdin (its here-strings
# and heredocs are commands) recursed; the resource gate (AOS-388) only ADDS checks: every word named
# marvin-resource-gate.sh, or holding a $ or backtick, followed by `run` (any position, no option parse) has its
# run's tail checked as a command — cmd_run's parse mirrored, `--wait <1-6 digits>` pairs then `--`, any other
# shape every tail (fail closed) — with the command's here-strings and heredocs as commands too; an opaque tail
# makes the caller text-checked (the gate's stdin is in that text), where the one waiver applies: the gate word
# of each run confirmed at a command position (the command word after wrappers whose every option is known, or a
# bash/sh script word under a full option parse; never a word with a $ or backtick, never in a text that can
# rebind a command name) that resolves physically to the gate beside this hook is masked as a whole word, in that
# text check only, and only when its whole-word occurrences number exactly its confirmed runs (else none is);
# a look-alike gets no waiver) and every write and read position checked as in tier A (a path through an
# existing symlink resolved physically); a credential name in any position denies — here-strings and heredoc
# bodies too, unless cat/tee/sponge only copy them, and a read/mapfile target takes their text as its value. A
# link (ln, cp -s/-l) never points at a guarded path, $HOME or above, or the project or above: its source is
# resolved against the cwd and the link's own directory; an unresolvable source denies. An interpreter or
# opaque command (eval, env -S, xargs, source, find -exec, python/node/…), a parse failure or a target it
# cannot resolve falls back to a text check: the command, case-folded with quotes removed, $'..' decoded,
# braces expanded and the project and worktree prefixes stripped — as written and again with ., .. and //
# collapsed — must name no guarded path;
# for a read-only persona an unresolvable write target denies. A git write verb counts as a temp-fixture write
# only when the de-quoted command overrides no repo location or config (GIT_DIR/WORK_TREE/COMMON/CONFIG/INDEX,
# core.worktree, core.bare, include.*, --config-env, .git/config, `git config` setting core.*/include.*) and
# that git call takes no -c or --config-env at all. A heredoc or here-string is exempt from the name check only
# when cat/tee/sponge copy it into a file that resolves, unpiped; a name-checked body over 16 KiB cannot be
# checked, nor a write or read word over 4 KiB that holds $, `, {, a quote or ~ (C-D16). Past 64 $'..'
# strings the text check fails closed.
# Residual: names built at run time inside an interpreter or a decoder (python -c, node -e, base64 -d, printf
# '\x..'), env-only targets naming nothing guarded, a script written to a file then run, and a link to a
# guarded dir that an arbitrary program (tar -x, unzip, git checkout, an interpreter) creates inside a temp
# dir and the same command then writes through (C-D10).
# Mode = persona_scope in .marvin/PROJECT-INFO.md frontmatter: block → permissionDecision deny · advise
# (absent or empty too) → additionalContext · off → silent; any other value → block; a PROJECT-INFO.md that git
# tracks but that is missing on disk → block (C-D17).
# Input past the 16 MiB read cap, a Bash command past 128 KiB or a name-checked heredoc or here-string body
# past 16 KiB cannot be checked; nor can a Bash command
# whose check passes PS_MAXREC splitter records or PS_MAXSEC seconds (C-D13: the hook decides before the host's
# 10 s time-out could): a marvin:* call is then denied (block) or advised whole — the host never decides.
# Contract: Marvin projects only; never writes; always exits 0; output is constant text naming the rule
# and the setting — never input, never a path.
set -u
[ -t 0 ] && exit 0
PS_CAP=16777216
RAW=$(head -c $((PS_CAP + 1)) 2>/dev/null) || exit 0
# a reader that stops early (grep -q, head -c) ends the pipe: where the host ignores SIGPIPE, printf then
# reports a write error — silenced, so a large call's hook output stays empty or JSON
printf '%s' "$RAW" 2>/dev/null | grep -q '"agent_type"[[:space:]]*:[[:space:]]*"marvin:' || exit 0
BIG=0; [ "$(printf '%s' "$RAW" | wc -c)" -gt "$PS_CAP" ] && BIG=1
. "$(dirname "$0")/lib/marvin-hook-lib.sh" 2>/dev/null || exit 0
atype=""; tool=""; val=""; pat=""
if [ "$BIG" = 1 ]; then
  MH_IN=""
else
  case "$(printf '%s' "$RAW" | tail -c 64 | tr -d ' \t\r\n')" in *'}') ;; *) exit 0 ;; esac   # truncated = malformed
  MH_IN=$RAW
  # The host sends agent_type, tool_name and cwd before tool_input: parse that prefix (a quoted
  # "tool_input" cannot sit inside a JSON string) and the whole document only when it lacks a key.
  PS_PRE=$(printf '%s' "$RAW" 2>/dev/null | head -c 65536)
  case "$PS_PRE" in *'"tool_input"'*) PS_PRE="${PS_PRE%%\"tool_input\"*}\"_\":0}" ;; *) PS_PRE="" ;; esac
  ps_get() { [ -n "$PS_PRE" ] && printf '%s' "$PS_PRE" | mh_get "$1" || printf '%s' "$MH_IN" | mh_get "$1"; }
  atype=$(ps_get agent_type) || exit 0
  case "$atype" in marvin:*) ;; *) exit 0 ;; esac
  tool=$(ps_get tool_name) || exit 0
  case "$tool" in
    Write|Edit|MultiEdit|Read) val=$(printf '%s' "$MH_IN" | mh_get tool_input.file_path) || exit 0 ;;
    NotebookEdit) val=$(printf '%s' "$MH_IN" | mh_get tool_input.notebook_path) || exit 0 ;;
    Bash) val=$(printf '%s' "$MH_IN" | mh_get tool_input.command) || exit 0
          [ "$(printf '%s' "$val" | wc -c)" -gt 131072 ] && { BIG=1; tool=""; val=""; MH_IN=""; } ;;
    Grep|Glob) pat=$(printf '%s' "$MH_IN" | mh_get tool_input.pattern) || exit 0
          val=$(printf '%s' "$MH_IN" | mh_get tool_input.path) || val="" ;;
    *) exit 0 ;;
  esac
  [ -n "$val" ] || [ "$tool" = Grep ] || [ "$tool" = Glob ] || [ "$BIG" = 1 ] || exit 0
fi
# PS_WINHOST=1 on a Windows host (Git Bash, MSYS, Cygwin): only there is a drive-letter word (C:\x, C:/x) an
# absolute path. Elsewhere the shell reads C:/../x as a relative path, so it stays joined to its base (AOS-428).
PS_WINHOST=0; case "${OSTYPE:-}" in msys*|cygwin*|win32*) PS_WINHOST=1 ;; esac
PS_ROOTS=$(mh_proot all); root=${PS_ROOTS%%$'\n'*}
# ps_trackmiss <dir> — prints the main checkout of <dir>'s repo when git tracks its .marvin/PROJECT-INFO.md but
# the file is missing on disk (C-D17: a sparse checkout or a deletion hides the setting; it fails closed)
ps_trackmiss() {
  local g c b=$1
  case "$b" in [A-Za-z]:|[A-Za-z]:[\\/]*) b=$(mh_path "$b") ;; esac
  case "$b" in /*) [ -d "$b" ] || return 2 ;; *) return 2 ;; esac   # 2: not a usable base, try the next
  g=$(cd "$b" 2>/dev/null && unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE && c=$(git rev-parse --git-common-dir 2>/dev/null) \
    && [ -n "$c" ] && cd "$c" 2>/dev/null && pwd -P) || return 2
  case "$g" in */.git) g=${g%/.git} ;; *) return 1 ;; esac
  if [ -e "$g/.marvin/PROJECT-INFO.md" ] || [ -L "$g/.marvin/PROJECT-INFO.md" ]; then return 1; fi
  (cd "$g" 2>/dev/null && unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR GIT_INDEX_FILE \
    && git ls-files --error-unmatch -- .marvin/PROJECT-INFO.md >/dev/null 2>&1) || return 1
  printf '%s' "$g"
}
PS_MISS=""; for g in "${CLAUDE_PROJECT_DIR:-}" "$( [ "$BIG" = 1 ] || ps_get cwd 2>/dev/null)" "$PWD"; do
  PS_MISS=$(ps_trackmiss "$g"); [ $? = 2 ] || break; done
[ -n "$PS_MISS" ] && [ "$PS_MISS" != "$root" ] && { mh_is_marvin "$root" || { root=$PS_MISS; PS_ROOTS="$PS_MISS"$'\n'"$PS_ROOTS"; }; }
[ -n "$PS_MISS" ] || mh_is_marvin "$root" || exit 0
# the stricter persona_scope of every candidate root applies (C-D12): block > advise > off; a PROJECT-INFO.md
# that exists but is not a readable regular file, or an unknown value, is block; a tracked one missing is block
mode=off
while IFS= read -r g; do
  [ -n "$g" ] && mh_is_marvin "$g" || continue
  pi="$g/.marvin/PROJECT-INFO.md"
  if [ -L "$pi" ] || { [ -e "$pi" ] && ! { [ -f "$pi" ] && [ -r "$pi" ]; }; }; then mode=block; break; fi
  fm=$(mh_frontmatter "$g") || fm=""
  mh_mode "$fm" persona_scope "block advise off" advise >/dev/null
  [ -n "$MH_MODE_INVALID" ] && { mode=block; break; }
  case "$MH_MODE" in block) mode=block; break ;; advise) mode=advise ;; esac
done <<EOF
$PS_ROOTS
EOF
[ -n "$PS_MISS" ] && mode=block
[ "$mode" = off ] && exit 0
# the docs estate root (AOS-445): PROJECT-INFO's docs_location through mh_docs_loc (.docs when absent or refused),
# case-folded like every path compared here — the researcher's memo home and the protected information/ live under it
PS_DL=$(mh_docs_loc "$(mh_frontmatter "$root" 2>/dev/null)" | LC_ALL=C tr 'A-Z' 'a-z')
[ -n "$PS_DL" ] || PS_DL=.docs

ro=0; rs=0
case "$atype" in
  marvin:validator-completion|marvin:validator-security|marvin:validator-visual) ro=1 ;;
  marvin:researcher) ro=1; rs=1 ;;
esac
cwd=""; [ "$BIG" = 1 ] || cwd=$(ps_get cwd) || cwd=""
case "$cwd" in [A-Za-z]:|[A-Za-z]:[\\/]*) cwd=$(mh_path "$cwd") ;; esac   # AOS-428
case "$cwd" in /*) ;; *) cwd=$root ;; esac
case "${HOME:-}" in [A-Za-z]:|[A-Za-z]:[\\/]*) HOME=$(mh_path "$HOME") ;; esac
V=""   # the rule a call breaks: 1 | 2 | 3 (0 too large, T too complex)
# the Bash time budget (C-D13): PS_MAXREC path resolutions (ps_tick) or splitter records x 1/8, else
# PS_MAXSEC seconds — calibrated so the costliest resolution kind stops near 2.5 s on a laptop (run report)
PS_NREC=0; PS_MAXREC=300; PS_MAXSEC=6
# ps_tick [weight] — one costly path resolution; past the budget the call is too complex to check (V=T)
ps_tick() {
  PS_NREC=$((PS_NREC + ${1:-8}))
  if [ "$PS_NREC" -gt $((PS_MAXREC * 8)) ] || [ "$SECONDS" -ge "$PS_MAXSEC" ]; then V=T; return 1; fi
}
# PS_TMPX=1 when a Bash command assigns TMPDIR itself, PS_GITX=1 when it overrides git's config or repo
# location (both computed on the de-quoted words, below the awk library)
PS_TMPX=0; PS_GITX=0

# Unicode folding (C-D11): APFS/NTFS fold case beyond ASCII (U+017F long s → s, U+212A Kelvin → k), so a
# non-ASCII character is folded with python3's casefold + NFC (ASCII is left for tr). PS_PYOK: '' untested,
# 1 python3 usable, 0 not (or MARVIN_PERSONA_SCOPE_NOPY set) — then ps_skel decides on the unfolded name.
PS_PYOK=""; [ -n "${MARVIN_PERSONA_SCOPE_NOPY:-}" ] && PS_PYOK=0
PS_PYF='import sys,unicodedata as u
s=u.normalize("NFC",sys.stdin.buffer.read().decode("utf-8","surrogateescape"))
o="".join(c if ord(c)<128 or 0xdc80<=ord(c)<=0xdcff else c.casefold() for c in s)
sys.stdout.buffer.write(u.normalize("NFC",o).encode("utf-8","surrogateescape")+b"#")'
PS_FIN=""; PS_FC=""
# ps_fold <text> → PS_F: every non-ASCII character case-folded (NFC); the text unchanged when it is ASCII or
# python3 is unusable (PS_PYOK=0)
ps_fold() {
  local o
  case "$1" in *[![:ascii:]]*) ;; *) PS_F=$1; return 0 ;; esac
  if [ -n "$PS_FIN" ] && [ "$1" = "$PS_FIN" ]; then PS_F=$PS_FC; return 0; fi
  PS_F=$1
  if [ "$PS_PYOK" != 0 ] && o=$(printf '%s' "$1" | python3 -I -c "$PS_PYF" 2>/dev/null) && [ "${o%#}" != "$o" ]; then
    PS_PYOK=1; PS_F=${o%#}
  else PS_PYOK=0; fi
  PS_FIN=$1; PS_FC=$PS_F
}
# ps_lc <text> → PS_LC, case-folded (every path comparison here is case-insensitive: APFS/NTFS default)
ps_lc() { ps_fold "$1"; PS_LC=$(printf '%s' "$PS_F" | LC_ALL=C tr 'A-Z' 'a-z'); }
# Without python3 (C-D11): a non-ASCII segment whose ASCII letters match a guarded name, each non-ASCII run
# standing for any letters, could fold to that name. Credential and agent-config segment names:
PS_SKC=' .ssh .aws gh keychains .netrc .git-credentials .npmrc .pypirc .gnupg .azure gcloud .docker .kube .env .envrc .env.local .env.production .env.development .env.test credentials credentials.json credentials.yml credentials.yaml .credentials.json auth.json '
PS_SKG=' .claude .marvin .codex .docs .git .gitconfig .mcp.json agents.md claude.md claude.local.md information ledger.md build-brief.md '
PS_SKG="$PS_SKG$(printf '%s' "$PS_DL" | LC_ALL=C tr '/' ' ') "   # the docs root's own segments (AOS-445)
# ps_skel <case-folded text> <names> — python3 unusable and some non-ASCII segment of the text could fold to
# one of the names
ps_skel() {
  local t s g n IFS
  [ "$PS_PYOK" = 0 ] || return 1
  case "$1" in *[![:ascii:]]*) ;; *) return 1 ;; esac
  t=$(printf '%s' "$1" | LC_ALL=C tr ' \t\n;|&()<>='"'"'"`' '/')   # tr: linear (a bash ${//} is not)
  IFS=/; set -f
  for s in $t; do
    case "$s" in *[![:ascii:]]*) ;; *) continue ;; esac
    g=${s//\\/\\\\}; g=${g//\*/\\*}; g=${g//\?/\\?}; g=${g//\[/\\[}; g=${g//[![:ascii:]]/*}
    IFS=' '; for n in $2; do case "$n" in $g) set +f; return 0 ;; esac; done; IFS=/
  done
  set +f; return 1
}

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

# ps_abs <path> <base dir|?|@tmp> [lit] → PS_A absolute, lexical. rc 1 when it cannot be resolved: a shell
# word with an expansion other than ~, $HOME, $TMPDIR, or a relative path against an unknown base. lit = a
# tool's literal path (only a leading ~ is expanded).
ps_abs() {
  local p=$1 t=${TMPDIR:-/tmp}
  case "$p" in
    '~') p=$HOME ;; '~/'*) p="$HOME/${p#??}" ;;
    [A-Za-z]:|[A-Za-z]:[\\/]*) [ "$PS_WINHOST" = 1 ] && p=$(mh_path "$p") ;;   # absolute on a Windows host only (AOS-428)
  esac
  if [ -z "${3:-}" ]; then
    case "$p" in
      '$HOME'|'${HOME}') p=$HOME ;; '$HOME/'*) p="$HOME/${p:6}" ;; '${HOME}/'*) p="$HOME/${p:8}" ;;
    esac
    [ "$PS_TMPX" = 1 ] || case "$p" in
      '$TMPDIR'|'${TMPDIR}'|'${TMPDIR:-/tmp}') p=$t ;; '$TMPDIR/'*) p="$t/${p:8}" ;; '${TMPDIR}/'*) p="$t/${p:10}" ;;
      '${TMPDIR:-/tmp}/'*) p="$t/${p:16}" ;;
    esac
    case "$p" in *'$'*|*'`'*|'~'*) return 1 ;; esac
  fi
  case "$p" in /*) ;; *) case "$2" in '?'|'@tmp') return 1 ;; esac; p="$2/$p" ;; esac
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

# ps_haslink <absolute lexical path> — some existing prefix of the path is a symlink (shell builtins only)
ps_haslink() {
  local s q="" IFS=/
  set -f
  for s in $1; do
    [ -n "$s" ] || continue
    q="$q/$s"
    if [ -L "$q" ]; then set +f; return 0; fi
    [ -e "$q" ] || break
  done
  set +f; return 1
}

# ps_root <physical path> → PS_R, the nearest ancestor (the path itself excluded) with a .git entry, else empty.
# Used only outside the project (another repo, an external worktree) and for the cwd's checkout.
ps_root() {
  local d=${1%/*}
  while [ -n "$d" ]; do [ -e "$d/.git" ] && { PS_R=$d; return 0; }; d=${d%/*}; done
  PS_R=""
}
ps_phys "$cwd" && PS_CWDP=$PS_P || PS_CWDP=$cwd
ps_root "$PS_CWDP/x"; ps_lc "$PS_R"; PS_CWDRL=$PS_LC
PS_ROOTP=$root; ps_phys "$root" && PS_ROOTP=$PS_P
ps_lc "$PS_ROOTP"; PS_ROOTL=$PS_LC
# The classification roots, never derived from a written path or from the cwd (so a nested `git init .marvin`
# cannot move them): the project root PS_PROJ — the main checkout of CLAUDE_PROJECT_DIR, the parent of its git
# common dir unless that is an ancestor of the root other than through .claude/worktrees/ (a rewritten .git
# file cannot widen it), else the part of the root before /.claude/worktrees/, else the root — and the root
# itself (PS_RXL) when it lies outside the project (an external worktree).
PS_PROJ=$PS_ROOTP
if g=$(cd "$PS_ROOTP" 2>/dev/null && unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR && git rev-parse --git-common-dir 2>/dev/null) && [ -n "$g" ]; then
  case "$g" in /*) ;; *) g="$PS_ROOTP/$g" ;; esac
  ps_lex "$g"
  if ps_phys "$PS_L"; then
    case "$PS_P" in */.git) g=${PS_P%/.git}; ps_lc "$g"
      case "$PS_ROOTL" in "$PS_LC"|"$PS_LC"/.claude/worktrees/?*) PS_PROJ=$g ;; "$PS_LC"/*) ;; *) PS_PROJ=$g ;; esac ;; esac
  fi
fi
if [ "$PS_PROJ" = "$PS_ROOTP" ]; then
  case "$PS_ROOTL" in */.claude/worktrees/?*) g=${PS_ROOTL%%/.claude/worktrees/*}; PS_PROJ=${PS_ROOTP:0:${#g}} ;; esac
fi
ps_lc "$PS_PROJ"; PS_PROJL=$PS_LC
PS_RXL=""; case "$PS_ROOTL" in "$PS_PROJL"|"$PS_PROJL"/*) ;; *) PS_RXL=$PS_ROOTL ;; esac
# the session's own checkout (CLAUDE_PROJECT_DIR, else the cwd) is a classification root too when it lies
# outside the project — an external linked worktree, now that the root is the main checkout
if [ -z "$PS_RXL" ]; then
  g=${CLAUDE_PROJECT_DIR:-}; case "$g" in /*) [ -d "$g" ] || g=$cwd ;; *) g=$cwd ;; esac
  if g=$(cd "$g" 2>/dev/null && unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR && git rev-parse --show-toplevel 2>/dev/null) && [ -n "$g" ] && ps_phys "$g"; then
    ps_lc "$PS_P"; case "$PS_LC" in "$PS_PROJL"|"$PS_PROJL"/*) ;; *) PS_RXL=$PS_LC ;; esac
  fi
fi
PS_HOMEL=""; PS_HOMEPL=""
if [ -n "${HOME:-}" ]; then
  ps_lex "$HOME"; ps_lc "$PS_L"; PS_HOMEL=$PS_LC
  g=$(cd -P "$HOME" 2>/dev/null && pwd -P) && { ps_lc "$g"; PS_HOMEPL=$PS_LC; }
fi
# the user-level git config files and dirs (C-D16), case-folded, as written and physically resolved
PS_GUC=(); PS_NG=0
for g in "${HOME:-}/.gitconfig" "${HOME:-}/.config/git" "${XDG_CONFIG_HOME:-}/git" "${GIT_CONFIG_GLOBAL:-}" /etc/gitconfig; do
  case "$g" in /.gitconfig|/.config/git|/git|/|/dev/*) continue ;; /*) ;; *) continue ;; esac
  ps_lex "$g"; ps_lc "$PS_L"; PS_GUC[$PS_NG]=$PS_LC; PS_NG=$((PS_NG + 1))
  ps_phys "$PS_L" && { ps_lc "$PS_P"; PS_GUC[$PS_NG]=$PS_LC; PS_NG=$((PS_NG + 1)); }
done
# every other candidate root (C-D12: a re-pointed git common dir, a .marvin ancestor) classifies the paths the
# project root and an external checkout do not hold — never $HOME or above it, never one inside those two
# — and every worktree `git worktree list` names for the project (C-D16: an external worktree's gitfile and
# .marvin/ are agent config, so a session rooted elsewhere cannot re-point them for a later session there)
PS_XR=(); PS_NX=0
PS_WTS=""; [ -e "$PS_PROJ/.git" ] && PS_WTS=$(cd "$PS_PROJ" 2>/dev/null && unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR \
  && git worktree list --porcelain 2>/dev/null | sed -n 's/^worktree //p')
while IFS= read -r g; do
  case "$g" in [A-Za-z]:[\\/]*) g=$(mh_path "$g") ;; esac   # git on Windows lists a worktree as D:/a/... (AOS-227)
  case "$g" in /*) ;; *) continue ;; esac
  ps_phys "$g" || continue
  ps_lc "$PS_P"; x=$PS_LC
  case "$x" in "$PS_PROJL"|"$PS_PROJL"/*) continue ;; esac
  [ -n "$PS_RXL" ] && case "$x" in "$PS_RXL"|"$PS_RXL"/*) continue ;; esac
  for h in "$PS_HOMEL" "$PS_HOMEPL"; do [ -n "$h" ] && case "$h/" in "$x"/*) continue 2 ;; esac; done
  PS_XR[$PS_NX]=$x; PS_NX=$((PS_NX + 1))
done <<EOF
$PS_ROOTS
$PS_WTS
EOF
PS_TMPL=""; [ -n "${TMPDIR:-}" ] && g=$(cd -P "$TMPDIR" 2>/dev/null && pwd -P) && { ps_lc "${g%/}"; PS_TMPL=$PS_LC; }
# /tmp as ps_phys resolves it, when that is not /tmp itself (Git Bash on Windows maps it to the user's temp
# folder); a path under /tmp resolves through the same function, so it lands under this prefix (AOS-227)
PS_TMPPL=""; if ps_phys /tmp; then ps_lc "${PS_P%/}"; case "$PS_LC" in ""|/|/tmp|/private/tmp) ;; *) PS_TMPPL=$PS_LC ;; esac; fi

# ps_istmp <case-folded physical path> — a system temp dir ($TMPDIR, /tmp, /var/folders)
ps_istmp() {
  case "$1" in /tmp|/tmp/*|/private/tmp|/private/tmp/*|/var/folders/*|/private/var/folders/*) return 0 ;; esac
  if [ -n "$PS_TMPL" ]; then case "$1" in "$PS_TMPL"|"$PS_TMPL"/*) return 0 ;; esac; fi
  if [ -n "$PS_TMPPL" ]; then case "$1" in "$PS_TMPPL"|"$PS_TMPPL"/*) return 0 ;; esac; fi
  return 1
}

# ps_rel <physical path> → PS_PL case-folded, PS_REL case-folded and relative to its classification root (.
# for the root itself; empty outside every root): an external CLAUDE_PROJECT_DIR, the project root, a worktree
# under their .claude/worktrees/ (re-rooted there), else — outside them and outside temp dirs — the nearest
# checkout holding it.
ps_rel() {
  local r c
  ps_lc "$1"; PS_PL=$PS_LC; PS_REL=""
  for c in "$PS_RXL" "$PS_PROJL" ${PS_XR[@]+"${PS_XR[@]}"}; do
    [ -n "$c" ] || continue
    case "$PS_PL" in
      "$c") PS_REL=.; return 0 ;;
      "$c"/*) r=${PS_PL#"$c"/}
        case "$r" in .claude/worktrees/?*/*) r=${r#.claude/worktrees/*/} ;; .claude/worktrees/?*) r=. ;; esac
        PS_REL=$r; return 0 ;;
    esac
  done
  ps_istmp "$PS_PL" && return 0
  ps_root "$1"; [ -n "$PS_R" ] || return 0
  case "$1" in "$PS_R") PS_REL=. ;; "$PS_R"/*) PS_REL=${PS_PL:$((${#PS_R} + 1))} ;; esac
}

# ps_cfg <case-folded root-relative path> — an agent-config path (security.md *Agent configuration*)
ps_cfg() {
  case "$1" in .marvin/runs/*) case "${1##*/}" in ledger.md|build-brief*.md) return 0 ;; esac ;; esac
  case "$1" in .marvin/runs|.marvin/runs/*|.marvin/reports|.marvin/reports/*) return 1 ;; esac
  case "$1" in "$PS_DL"/information|"$PS_DL"/information/*) return 0 ;; esac   # docs_location's information/ (AOS-445)
  case "$1" in
    .claude|.claude/*|.mcp.json|agents.md|.marvin|.marvin/*|.docs/information|.docs/information/*) return 0 ;;
    */.claude|*/.claude/*|*/.marvin|*/.marvin/*) return 0 ;;   # at any depth (C-D11)
    .git|.git/*|*/.git|*/.git/*) return 0 ;;   # git internals: a gitfile, config, commondir, hooks, markers (C-D12)
    */*) return 1 ;;
    claude*.md) return 0 ;;
  esac
  return 1
}

# ps_cred <absolute path, any case> — a credential path (security.md *Credential hygiene*)
ps_cred() {
  local h l b
  ps_lc "$1"; l=$PS_LC
  for h in "$PS_HOMEL" "$PS_HOMEPL"; do
    [ -n "$h" ] || continue
    case "$l" in
      "$h"/.ssh|"$h"/.ssh/*|"$h"/.aws|"$h"/.aws/*|"$h"/.config/gh|"$h"/.config/gh/*|"$h"/library/keychains|"$h"/library/keychains/*) return 0 ;;
      "$h"/.netrc|"$h"/.git-credentials|"$h"/.docker/config.json|"$h"/.npmrc|"$h"/.pypirc|"$h"/.kube/config) return 0 ;;
      "$h"/.gnupg|"$h"/.gnupg/*|"$h"/.config/gcloud|"$h"/.config/gcloud/*|"$h"/.azure|"$h"/.azure/*) return 0 ;;
      "$h"/.codex/auth.json|"$h"/.claude/.credentials.json) return 0 ;;
    esac
  done
  if [ "${#l}" -gt 4096 ]; then   # ${l##*/} is quadratic in bash: split on / instead (C-D16)
    local -a sg; local IFS=/; set -f; sg=($l); set +f; b=${sg[${#sg[@]}-1]:-}; case "$l" in */) b="" ;; esac
  else b=${l##*/}; fi
  case "$b" in
    .env.example|.env.sample|.env.template|.env.dist) return 1 ;;
    .env|.env.*|.envrc|credentials) return 0 ;;
    *credentials*.json|*credentials*.yml|*credentials*.yaml|*credentials*.ini|*credentials*.toml|*credentials*.xml|*credentials*.csv) return 0 ;;
  esac
  # no python3: a non-ASCII name in a credential position (.env*, *credential*) cannot be folded — it denies
  if [ "$PS_PYOK" = 0 ]; then case "$b" in *[![:ascii:]]*) case "$b" in .env*|*credential*) return 0 ;; esac ;; esac; fi
  ps_skel "$l" "$PS_SKC"
}

# ps_ucfg <case-folded physical path> — user-level agent config: ~/.claude/**, ~/.codex/**, and the user-level
# git config (C-D16: ~/.gitconfig, ~/.config/git/**, $XDG_CONFIG_HOME/git/**, the $GIT_CONFIG_GLOBAL file, each
# as written and resolved; /etc/gitconfig) — it can point every repo's hooks anywhere (security.md)
ps_ucfg() {
  local h
  for h in "$PS_HOMEL" "$PS_HOMEPL"; do
    [ -n "$h" ] || continue
    case "$1" in "$h"/.claude|"$h"/.claude/*|"$h"/.codex|"$h"/.codex/*) return 0 ;; esac
  done
  for h in ${PS_GUC[@]+"${PS_GUC[@]}"}; do case "$1" in "$h"|"$h"/*) return 0 ;; esac; done
  return 1
}
# ps_home_out <case-folded physical path> — under $HOME but outside the cwd's checkout, the project root and
# CLAUDE_PROJECT_DIR
ps_home_out() {
  local h c
  for c in "$PS_CWDRL" "$PS_PROJL" "$PS_ROOTL"; do
    [ -n "$c" ] || continue
    case "$1" in "$c"|"$c"/*) return 1 ;; esac
  done
  for h in "$PS_HOMEL" "$PS_HOMEPL"; do
    [ -n "$h" ] || continue
    case "$1" in "$h"/*) return 0 ;; esac
  done
  return 1
}
# ps_wide <case-folded physical path> — $HOME, / or an ancestor of $HOME: too wide a search root (rule 3)
ps_wide() {
  local h p=${1%/}
  [ -n "$p" ] || return 0
  for h in "$PS_HOMEL" "$PS_HOMEPL"; do
    [ -n "$h" ] || continue
    case "$h/" in "$p"/*) return 0 ;; esac
  done
  return 1
}
# ps_sroot <path> — a Grep/Glob search root: rule 3 when too wide or under $HOME outside every checkout
ps_sroot() {
  if ps_abs "$1" "$cwd" lit && ps_phys "$PS_A"; then ps_lc "$PS_P"; ps_wide "$PS_LC" && V=3; ps_home_out "$PS_LC" && V=3; else V=3; fi
}
# ps_globroot <Glob pattern> <path> → PS_GR: the pattern's literal leading segments (a leading / or ~ replaces
# the path) joined to the path, one level up for each .. after the first wildcard segment
ps_globroot() {
  local p=$1 r seg up=0 lit=1 IFS=/
  [ "$PS_WINHOST" = 1 ] && case "$p" in [A-Za-z]:|[A-Za-z]:[\\/]*) p=$(mh_path "$p") ;; esac   # AOS-428
  case "$p" in /*) r="" ;; '~') r=$HOME; p="" ;; '~/'*) r=$HOME; p=${p:1} ;; *) r=$2 ;; esac
  set -f
  for seg in $p; do
    case "$seg" in ''|.) continue ;; esac
    if [ "$lit" = 1 ]; then case "$seg" in *'*'*|*'?'*|*'['*|*'{'*) lit=0 ;; *) r="$r/$seg"; continue ;; esac; fi
    [ "$seg" = .. ] && up=$((up + 1))
  done
  set +f
  while [ "$up" -gt 0 ]; do r="$r/.."; up=$((up - 1)); done
  PS_GR=${r:-/}
}

# The shared awk library: ansid <body of $'..'> → its bash ANSI-C decoding
IFS= read -r -d '' PS_ALIB <<'AWK' || true
function chr(v) { return (v > 0 && v < 256) ? sprintf("%c", v) : "" }
function ansid(b,   o, i, n, c, v, k, d, H) {
  H = "0123456789abcdef"; o = ""; n = length(b)
  for (i = 1; i <= n; i++) {
    c = substr(b, i, 1)
    if (c != "\\" || i == n) { o = o c; continue }
    c = substr(b, ++i, 1)
    if (c == "n") o = o "\n"
    else if (c == "t") o = o "\t"
    else if (index("abeEfrv", c)) o = o " "
    else if (c ~ /[0-7]/) { v = 0; for (k = 0; k < 3 && i <= n && (d = substr(b, i, 1)) ~ /[0-7]/; k++) { v = v * 8 + d; i++ } i--; o = o chr(v) }
    else if (c == "x" || c == "u" || c == "U") {
      v = 0; for (k = 0; k < (c == "x" ? 2 : c == "u" ? 4 : 8) && i < n && index(H, d = tolower(substr(b, i + 1, 1))) > 0; k++) { v = v * 16 + index(H, d) - 1; i++ }
      o = o (v < 256 ? chr(v) : "?")
    }
    else if (c == "c") { i++; o = o "?" }
    else o = o c
  }
  return o
}
AWK

# The de-quoting check of a Bash command ($'..' decoded, quotes and backslashes removed, case kept): prints
# two flags — TMPDIR named other than as a $TMPDIR, ${TMPDIR}, ${TMPDIR:-…} or ${TMPDIR-…} read (so
# ${TMPDIR:=…}, ${TMPDIR=…}, ${TMPDIR?}, export T"MPDIR"=… count); and, case-folded, a git config or
# repo-location override (GIT_DIR/WORK_TREE/COMMON/CONFIG/INDEX/OBJECT*, core.worktree, core.bare, include.*,
# --config-env, .git/config, `git config` setting core.* or include.*)
IFS= read -r -d '' PS_DQAWK <<'AWK' || true
{ S = (NR > 1) ? S "\n" $0 : $0 }
END {
  out = ""; n = 0
  while ((k = index(S, "$'")) > 0) {
    if (n++ >= 64) { printf "1111"; exit }   # past the decode cap: fail closed (every flag set)
    out = out substr(S, 1, k - 1); S = substr(S, k + 2); L = length(S)
    for (j = 1; j <= L && substr(S, j, 1) != "'"; j++) if (substr(S, j, 1) == "\\") j++
    out = out ansid(substr(S, 1, j - 1)); S = substr(S, j + 1)
  }
  S = out S; gsub(/['"\\]/, "", S)
  t = 0; R = S
  while ((k = index(R, "TMPDIR")) > 0) {
    p = (k > 1) ? substr(R, k - 1, 1) : ""; pp = (k > 2) ? substr(R, k - 2, 1) : ""; R = substr(R, k + 6); q = substr(R, 1, 1)
    if (p ~ /[A-Za-z0-9_-]/ || q ~ /[A-Za-z0-9_]/) continue
    if (p == "$") continue
    if (p == "{" && pp == "$" && (q == "}" || q == "-" || substr(R, 1, 2) == ":-")) continue
    t = 1
  }
  L = tolower(S); g = 0
  if (L ~ /git_(dir|work_tree|common|config|index|object|alternate)|core\.(worktree|bare)|include(if)?\.|config-env|\.git\/config/) g = 1
  if (L ~ /(^|[^a-z0-9_.-])config[ \t]+([^;&|\n]*[ \t])?(core|include)/) g = 1
  # re-recording the kit manifest writes .marvin/kit-manifest (rule 2)
  m = (index(L, "marvin-kit-manifest") > 0 && L ~ /(^|[^a-z0-9_-])record([^a-z0-9_-]|$)/)
  # a config key that runs code or moves the repo, set through git's environment (rule 2)
  d = (L ~ /git_config_(key|parameters|global|system)|git_template_dir/)   # git config or templates through the environment: no allowlist check, fails closed
  printf "%d%d%d%d", t, g, m, d
}
AWK
PS_MANX=0; PS_GENVX=0
if [ "$tool" = Bash ]; then g=$(printf '%s' "$val" | LC_ALL=C awk "$PS_ALIB$PS_DQAWK" 2>/dev/null) || g=""; case "$g" in [01][01][01][01]) ;; *) g=1111 ;; esac
  PS_TMPX=${g:0:1}; PS_GITX=${g:1:1}; PS_MANX=${g:2:1}; PS_GENVX=${g:3:1}; fi

# The text normaliser for the fallback name checks: $'..' decoded, quotes and backslashes removed, case-folded,
# {a,b} and {a..b} words expanded (appended); then printed twice — as written, and with ., .. and // collapsed
# in every path word — each time with an external CLAUDE_PROJECT_DIR replaced by @wt, the project's worktree
# paths (<project>/.claude/worktrees/<name>, also relative; never a name of . or .., never one followed by
# /..) replaced by @wt and the project prefix by nothing — so a worktree path never reads as .claude/…, and
# a .claude/worktrees/../x spelling cannot hide x (a check denies when either copy names a guarded path)
IFS= read -r -d '' PS_NAWK <<'AWK' || true
# wscan <word> <replace> — the whole-word occurrences of the word in S (start or end of text, or one of
# \t\n;|&()<> on both sides), each found from the next character on: their number, and with replace set, S
# with each one as @gate (AOS-388)
function wscan(m, rep,   d, L, p, k, n, o, nc) {
  d = " \t\n;|&()<>"; L = length(m); p = 1; n = 0; o = ""
  while ((k = index(substr(S, p), m)) > 0) {
    k += p - 1; nc = substr(S, k + L, 1)
    if ((k == 1 || index(d, substr(S, k - 1, 1))) && (nc == "" || index(d, nc))) { n++; o = o substr(S, p, k - p) "@gate"; p = k + L }
    else { o = o substr(S, p, k - p + 1); p = k + 1 }
  }
  if (rep) S = o substr(S, p)
  return n
}
function seq(mid, pre, post,   R, a, b, st, k, L, ia, ib) {
  split(mid, R, /[.][.]/); a = R[1]; b = R[2]; st = (R[3] == "") ? 1 : R[3] + 0; if (st < 0) st = -st; if (st == 0) st = 1
  L = "abcdefghijklmnopqrstuvwxyz"
  if (a ~ /^[a-z]$/ && b ~ /^[a-z]$/) { ia = index(L, a); ib = index(L, b)
    if (ia <= ib) { for (k = ia; k <= ib && nn < 64; k += st) NX[++nn] = pre substr(L, k, 1) post }
    else { for (k = ia; k >= ib && nn < 64; k -= st) NX[++nn] = pre substr(L, k, 1) post }
    return 1 }
  if (a ~ /^-?[0-9]+$/ && b ~ /^-?[0-9]+$/) { a += 0; b += 0
    if (a <= b) { for (k = a; k <= b && nn < 64; k += st) NX[++nn] = pre k post }
    else { for (k = a; k >= b && nn < 64; k -= st) NX[++nn] = pre k post }
    return 1 }
  return 0
}
function bexp(t,   CU, nc, k, j, ni, IT, pre, mid, post, pass, ch, s, out) {
  nc = 1; CU[1] = t
  for (pass = 0; pass < 8; pass++) {
    ch = 0; nn = 0
    for (k = 1; k <= nc; k++) {
      s = CU[k]
      if (match(s, /[{][^{}]*,[^{}]*[}]/)) {
        pre = substr(s, 1, RSTART - 1); mid = substr(s, RSTART + 1, RLENGTH - 2); post = substr(s, RSTART + RLENGTH)
        ni = split(mid, IT, ","); ch = 1
        for (j = 1; j <= ni; j++) if (nn < 64) NX[++nn] = pre IT[j] post
      } else if (match(s, /[{]([a-z]|-?[0-9]+)[.][.]([a-z]|-?[0-9]+)([.][.]-?[0-9]+)?[}]/)) {
        pre = substr(s, 1, RSTART - 1); mid = substr(s, RSTART + 1, RLENGTH - 2); post = substr(s, RSTART + RLENGTH)
        if (seq(mid, pre, post)) ch = 1; else if (nn < 64) NX[++nn] = s
      } else if (nn < 64) NX[++nn] = s
    }
    nc = nn; for (k = 1; k <= nc; k++) CU[k] = NX[k]
    if (!ch) break
  }
  out = ""; for (k = 1; k <= nc; k++) out = out " " CU[k]
  return out
}
# lexc <word> — the word with ., .. and empty path segments collapsed (a leading .. of a relative word kept)
function lexc(t,   n, PT, k, m, o, ab, ST) {
  if (index(t, "/") == 0) return t
  ab = (substr(t, 1, 1) == "/"); n = split(t, PT, "/"); m = 0
  for (k = 1; k <= n; k++) {
    if (PT[k] == "" || PT[k] == ".") continue
    if (PT[k] == "..") { if (m > 0 && ST[m] != "..") { m--; continue } if (ab) continue }
    ST[++m] = PT[k]
  }
  o = ""; for (k = 1; k <= m; k++) o = o (k > 1 ? "/" : "") ST[k]
  return (ab ? "/" : "") o
}
# wtr <text> — the external root and worktree paths replaced by @wt, the project prefix removed
function wtr(S,   X, P, out, k, lp, pre, m, nm) {
  X = ENVIRON["PSN_R"]; if (X != "") { out = ""; while ((k = index(S, X)) > 0) { out = out substr(S, 1, k - 1) "@wt"; S = substr(S, k + length(X)) } S = out S }
  P = ENVIRON["PSN_P"]; out = ""; lp = length(P) + 1
  while (match(S, /\.claude\/worktrees\/[^\/ \t\n;|&()<>]+/)) {
    pre = substr(S, 1, RSTART - 1); m = substr(S, RSTART, RLENGTH); S = substr(S, RSTART + RLENGTH)
    nm = substr(m, 19)
    if (nm == "." || nm == ".." || substr(S, 1, 3) == "/..") { out = out pre m; continue }
    if (P != "" && length(pre) >= lp && substr(pre, length(pre) - lp + 1) == P "/") pre = substr(pre, 1, length(pre) - lp)
    out = out pre "@wt"
  }
  S = out S
  if (P != "" && P != "/") { out = ""; while ((k = index(S, P "/")) > 0) { out = out substr(S, 1, k - 1); S = substr(S, k + length(P)) } S = out S }
  return S
}
{ S = (NR > 1) ? S "\n" $0 : $0 }
END {
  out = ""; n = 0
  while ((k = index(S, "$'")) > 0) {
    if (n++ >= 64) { printf " .env .claude/ "; exit }   # past the decode cap: names every guarded kind (fail closed)
    out = out substr(S, 1, k - 1); S = substr(S, k + 2); L = length(S)
    for (j = 1; j <= L && substr(S, j, 1) != "'"; j++) if (substr(S, j, 1) == "\\") j++
    out = out ansid(substr(S, 1, j - 1)); S = substr(S, j + 1)
  }
  S = out S
  gsub(/\036/, "\n", S)   # a splitter record's newlines (N bodies arrive as records)
  gsub(/\\\n/, "", S)   # a line continuation joins, as the shell (and the splitter) joins it (AOS-388)
  gsub(/['"\\]/, "", S); S = tolower(S)
  # PSN_G (AOS-388): one line per run of the plugin's own gate that ps_bash confirmed at a command position, its
  # word case-folded. All or nothing: the whole-word occurrences are masked as @gate only when, for every such
  # word, they number exactly its confirmed runs; any other occurrence (an argument, a redirect target, text an
  # interpreter or eval reads) leaves every occurrence in the check
  ng = split(ENVIRON["PSN_G"], GM, "\n"); split("", GN); mk = 0
  for (g = 1; g <= ng; g++) if (GM[g] != "") { GN[GM[g]]++; mk = 1 }
  for (m in GN) if (wscan(m, 0) != GN[m]) mk = 0
  if (mk) for (m in GN) wscan(m, 1)
  nt = split(S, T, /[ \t\n;|&()<>]+/); x = ""; y = ""
  for (k = 1; k <= nt; k++) if (T[k] ~ /[{][^{}]*,[^{}]*[}]/ || T[k] ~ /[{]([a-z]|-?[0-9]+)[.][.]([a-z]|-?[0-9]+)([.][.]-?[0-9]+)?[}]/) x = x bexp(T[k])
  S = S x
  nt = split(S, T, /[ \t\n;|&()<>]+/)
  for (k = 1; k <= nt; k++) if (index(T[k], "/") && (c = lexc(T[k])) != T[k]) y = y " " c
  printf "%s\n%s", wtr(S), wtr(y)
}
AWK
PS_NIN=""; PS_N=""; PS_GM=""; PS_TAINT=0; PS_TGM=""
# ps_norm <text> → PS_N, the normalised text (cached for a repeated text and the same PS_GM, the gate words
# masked — set only around ps_bash's own text check)
ps_norm() {
  [ -n "$PS_NIN" ] && [ "$PS_GM|$1" = "$PS_NIN" ] && return 0
  PS_NIN="$PS_GM|$1"; ps_fold "$1"
  PS_N=$(printf '%s' "$PS_F" | PSN_G="$PS_GM" PSN_P="$PS_PROJL" PSN_R="$PS_RXL" LC_ALL=C awk "$PS_ALIB$PS_NAWK" 2>/dev/null) || { ps_lc "$1"; PS_N=$PS_LC; }
}

# Text checks for what cannot be resolved: does it NAME a credential (3) or agent-config (2) path?
# (each strip by sed, only when present: a bash ${t//x/} copies the text once per match — quadratic)
ps_names_cred() {
  ps_norm "$1"; local t=$PS_N
  case "$t" in *.env.example*|*.env.sample*|*.env.template*|*.env.dist*|*process.env*)
    t=$(printf '%s' "$t" | LC_ALL=C sed -e 's/\.env\.example//g; s/\.env\.sample//g; s/\.env\.template//g; s/\.env\.dist//g; s/process\.env//g') ;; esac
  case "$t" in *.ssh*|*.aws*|*.config/gh*|*keychains*|*.env|*.env[!a-z0-9_]*|*.envrc*|*credentials*) return 0 ;; esac
  case "$t" in *.netrc*|*.docker/config.json*|*.npmrc*|*.pypirc*|*.kube/config*|*.gnupg*|*.config/gcloud*|*.azure*|*.codex/auth.json*) return 0 ;; esac
  ps_skel "$t" "$PS_SKC"
}
ps_names_cfg() {
  ps_norm "$1"; local t=$PS_N
  case "$t" in *.marvin/runs/*ledger.md*|*.marvin/runs/*build-brief*) return 0 ;; esac
  case "$t" in *.marvin/runs*|*.marvin/reports*) t=$(printf '%s' "$t" | LC_ALL=C sed -e 's#\.marvin/runs##g; s#\.marvin/reports##g') ;; esac
  # git internals and user-level git config (C-D12, C-D16): .git as a whole path segment — never .gitignore,
  # .github, .gitattributes, .gitkeep, .gitmodules, nor a repo.git URL
  case "$t" in
    .git|.git[!a-z0-9_.-]*|*[!a-z0-9_.-].git|*[!a-z0-9_.-].git[!a-z0-9_.-]*) return 0 ;;
    *.gitconfig*|*.config/git/*|*.config/git|*.config/git[!a-z0-9_.-]*|*xdg_config_home*) return 0 ;;
  esac
  case "$t" in
    *.claude/*|*.claude|*.claude[!a-z0-9_-]*|*.codex/*|*.codex|*.codex[!a-z0-9_-]*|*.mcp.json*|*claude.md*|*claude.local.md*|*agents.md*) return 0 ;;
    *.marvin/*|*.marvin|*.marvin[!a-z0-9_-]*|*.docs/information*) return 0 ;;
    *"$PS_DL"/information*) return 0 ;;   # docs_location's information/ (AOS-445)
  esac
  ps_skel "$t" "$PS_SKG"
}

# ps_ok_write <physical path> — rule 1, rule 3 (a credential overwritten) then rule 2 for one resolved write
# target; sets V on a breach
ps_ok_write() {
  ps_rel "$1"
  if [ "$ro" = 1 ]; then
    if [ -n "$PS_REL" ]; then
      case "$PS_REL" in
        .marvin/runs|.marvin/runs/*) ;;
        "$PS_DL"/researches|"$PS_DL"/researches/*) [ "$rs" = 1 ] || { V=1; return 1; } ;;
        *) V=1; return 1 ;;
      esac
    else
      case "$PS_PL" in /dev/*) ;; *) ps_istmp "$PS_PL" || { V=1; return 1; } ;; esac
    fi
    # no python3: a non-ASCII name cannot be folded, so it is unresolvable for a read-only persona (C-D11)
    if [ "$PS_PYOK" = 0 ]; then case "${PS_REL:-$PS_PL}" in *[![:ascii:]]*) V=1; return 1 ;; esac; fi
  fi
  ps_cred "$1" && { V=3; return 1; }
  ps_ucfg "$PS_PL" && { V=2; return 1; }
  [ -n "$PS_REL" ] && ps_cfg "$PS_REL" && { V=2; return 1; }
  ps_skel "$PS_PL" "$PS_SKG" && { V=2; return 1; }
  return 0
}

# ps_tmpdir <word> — a mktemp directory or absolute template naming a system temp dir (or a path under one,
# without ..), resolved physically
ps_tmpdir() {
  case "/$1/" in */../*) return 1 ;; esac
  ps_abs "$1" '?' && ps_phys "$PS_A" || return 1
  ps_lc "$PS_P"; ps_istmp "$PS_LC"
}
# ps_tmpword <word> <base> — a write into a temp dir the command itself made: $(mktemp …) or `mktemp …` (quotes
# removed; -d/-q/-u, -t/--tmpdir, -p DIR/--tmpdir=DIR with DIR a temp dir, a bare template after -t/-p, an
# absolute template in a temp dir; nothing else) plus a tail without .., or a relative path without .. after a
# cd into one (base @tmp). Never when the command assigns TMPDIR (PS_TMPX). PS_TR = the tail ('' or /…).
ps_tmpword() {
  local v=$1 r a w t=0 nx="" IFS=$' \t\n'
  case "$v" in '`mktemp'*) a=${v#?}; case "$a" in *'`'*) r=${a#*\`}; a=${a%%\`*}; v="\$($a)$r" ;; *) return 1 ;; esac ;; esac
  case "$v" in
    '$(mktemp'*')'*)
      [ "$PS_TMPX" = 0 ] || return 1
      r=${v#*)}; a=${v%%)*}; a=${a:8}
      case "$a" in ''|[' 	']*) ;; *) return 1 ;; esac
      case "$a" in *'$('*|*'`'*) return 1 ;; esac
      a=${a//\"/}; a=${a//\'/}
      set -f
      for w in $a; do
        if [ -n "$nx" ]; then ps_tmpdir "$w" || { set +f; return 1; }; nx=""; t=1; continue; fi
        case "$w" in
          --directory|--quiet|--dry-run) ;;
          -t|--tmpdir) t=1 ;;
          --tmpdir=*) ps_tmpdir "${w#--tmpdir=}" || { set +f; return 1; }; t=1 ;;
          --suffix=*) case "$w" in */*) set +f; return 1 ;; esac ;;
          -*) case "${w#-}" in ''|*[!dqutp]*|*p?*) set +f; return 1 ;; esac
              case "$w" in *t*) t=1 ;; esac
              case "$w" in *p) nx=1 ;; esac ;;
          /*|'$'*) ps_tmpdir "$w" || { set +f; return 1; } ;;
          */*) set +f; return 1 ;;
          *) [ "$t" = 1 ] || { set +f; return 1; } ;;
        esac
      done
      set +f
      [ -z "$nx" ] || return 1 ;;
    *) [ "$2" = '@tmp' ] || return 1
       case "$v" in /*|'~'*|*'$'*|*'`'*) return 1 ;; esac
       r="/$v" ;;
  esac
  case "$r" in ''|/*) ;; *) return 1 ;; esac
  case "$r/" in */../*) return 1 ;; esac
  PS_TR=$r
  return 0
}

# VAR=value assignments seen earlier in the command line: name PS_VN, value PS_VV, PS_VU=1 when the
# assignment is not a plain top-level one (in a function, subshell, if/case/loop body, local, +=, for)
PS_NV=0
ps_setvar() { PS_VN[$PS_NV]=$1; PS_VV[$PS_NV]=$2; PS_VU[$PS_NV]=$3; PS_NV=$((PS_NV + 1)); }
# ps_sub1 <word> → PS_S1[@]: one left-to-right pass, as the shell reads the word: each $NAME / ${NAME} (NAME
# the longest name there) that names a recorded, plainly resolvable variable is replaced by each of its
# recorded values (one result per combination) — inserted text is never re-read in the same pass, so $A$B
# never becomes $Ash. PS_SC=1 when anything was replaced; PS_SO=1 past 16 results. A name recorded in a block,
# subshell, local, += or for list sets PS_U and adds its values to PS_UV (left in place).
PS_VRB='^[{]([A-Za-z_][A-Za-z0-9_]*)(\[[^]]*\])?[}](.*)$'; PS_VRN='^([A-Za-z_][A-Za-z0-9_]*)(.*)$'
ps_sub1() {
  local s=$1 pre n rest lit j k u c x
  local -a cur nxt vals
  cur=(""); PS_SC=0; PS_SO=0
  while :; do
    case "$s" in *'$'*) ;; *) break ;; esac
    pre=${s%%\$*}; s=${s#*\$}; n=""
    if [[ $s =~ $PS_VRB ]]; then n=${BASH_REMATCH[1]}; rest=${BASH_REMATCH[3]}; lit="\${$n${BASH_REMATCH[2]}}"
    elif [[ $s =~ $PS_VRN ]]; then n=${BASH_REMATCH[1]}; rest=${BASH_REMATCH[2]}; lit="\$$n"
    else rest=$s; lit='$'; fi
    vals=(); u=0
    if [ -n "$n" ]; then
      j=$PS_NV
      while [ "$j" -gt 0 ]; do
        j=$((j - 1)); [ "${PS_VN[$j]}" = "$n" ] || continue
        [ "${PS_VU[$j]}" = 1 ] && u=1; vals[${#vals[@]}]=${PS_VV[$j]}
      done
      [ "$u" = 1 ] && { PS_U=1; PS_UV="$PS_UV ${vals[*]}"; vals=(); }
    fi
    if [ "${#vals[@]}" = 0 ]; then
      k=0; while [ "$k" -lt "${#cur[@]}" ]; do cur[$k]="${cur[$k]}$pre$lit"; k=$((k + 1)); done
    else
      PS_SC=1; nxt=()
      for c in "${cur[@]}"; do for x in "${vals[@]}"; do nxt[${#nxt[@]}]="$c$pre$x"; done; done
      [ "${#nxt[@]}" -gt 16 ] && { PS_SO=1; return 0; }
      cur=("${nxt[@]}")
    fi
    s=$rest
  done
  k=0; while [ "$k" -lt "${#cur[@]}" ]; do cur[$k]="${cur[$k]}$s"; k=$((k + 1)); done
  PS_S1=("${cur[@]}")
}
# ps_cands <word> → PS_C[0..PS_NC-1]: the word with every recorded value of each variable it names
# substituted (ps_sub1), pass after pass until a pass changes nothing — a value that names another variable is
# expanded in turn. PS_U=1 (PS_UV then also holds every recorded value) when it names a variable that is not
# plainly resolvable, when the combinations pass 16, or when 8 passes reach no fixed point (a self-reference).
ps_cands() {
  local pass=0 c ch
  local -a all
  PS_C=("$1"); PS_NC=1; PS_U=0; PS_UV=""
  case "$1" in *'$'*) ;; *) return 0 ;; esac
  while :; do
    [ "$pass" -ge 8 ] && { PS_U=1; PS_UV="$PS_UV ${PS_VV[*]-}"; return 0; }
    pass=$((pass + 1)); ch=0; all=()
    for c in "${PS_C[@]}"; do
      ps_sub1 "$c"
      [ "$PS_SO" = 1 ] && { PS_U=1; PS_UV="$PS_UV ${PS_VV[*]-}"; return 0; }
      [ "$PS_SC" = 1 ] && ch=1
      all=(${all[@]+"${all[@]}"} "${PS_S1[@]}")
    done
    [ "${#all[@]}" -gt 16 ] && { PS_U=1; PS_UV="$PS_UV ${PS_VV[*]-}"; return 0; }
    PS_C=("${all[@]}"); PS_NC=${#PS_C[@]}
    [ "$ch" = 1 ] || return 0
  done
}

# ps_range <from> <to> [step] → PS_RG[@], a bash sequence brace's words ({1..5}, {a..e}, {9..1..2}); rc 1 when
# it is no sequence (mixed ends) or past 64 words
PS_ASC='ABCDEFGHIJKLMNOPQRSTUVWXYZ[\]^_`abcdefghijklmnopqrstuvwxyz'
ps_range() {
  local a=$1 b=$2 st=${3:-1} x i=0
  PS_RG=()
  case "$st" in -*) st=${st#-} ;; esac
  [ "$st" -gt 0 ] 2>/dev/null || st=1
  case "$a$b" in
    [A-Za-z][A-Za-z]) x=${PS_ASC%%"$a"*}; a=${#x}; x=${PS_ASC%%"$b"*}; b=${#x}
      while :; do PS_RG[$i]=${PS_ASC:$a:1}; i=$((i + 1)); [ "$i" -gt 64 ] && return 1
        if [ "$a" -lt "$b" ]; then a=$((a + st)); [ "$a" -le "$b" ] || break
        elif [ "$a" -gt "$b" ]; then a=$((a - st)); [ "$a" -ge "$b" ] || break; else break; fi; done ;;
    *[!0-9-]*) return 1 ;;
    *) [ "$a" -eq "$a" ] 2>/dev/null && [ "$b" -eq "$b" ] 2>/dev/null || return 1
      while :; do PS_RG[$i]=$a; i=$((i + 1)); [ "$i" -gt 64 ] && return 1
        if [ "$a" -lt "$b" ]; then a=$((a + st)); [ "$a" -le "$b" ] || break
        elif [ "$a" -gt "$b" ]; then a=$((a - st)); [ "$a" -ge "$b" ] || break; else break; fi; done ;;
  esac
  return 0
}
# ps_brace <word> → PS_B[@]: the word with every simple {a,b} list and {a..b} sequence expanded (innermost
# first; at most 64 words, 8 passes — past that PS_BU=1 and the word counts as unresolvable)
PS_BRE='^(.*)[{]([^{}]*,[^{}]*)[}](.*)$'
PS_BRR='^(.*)[{]([A-Za-z]|-?[0-9]+)[.][.]([A-Za-z]|-?[0-9]+)([.][.](-?[0-9]+))?[}](.*)$'
ps_brace() {
  local w pre post mid it n=0 ch=1
  local -a cur nxt its
  PS_BU=0; PS_B=("$1")
  case "$1" in *'{'*','*'}'*|*'{'*'..'*'}'*) ;; *) return 0 ;; esac
  cur=("$1")
  while [ "$ch" = 1 ]; do
    ch=0; nxt=()
    for w in "${cur[@]}"; do
      if [[ $w =~ $PS_BRE ]]; then
        pre=${BASH_REMATCH[1]}; mid=${BASH_REMATCH[2]}; post=${BASH_REMATCH[3]}; ch=1
        IFS=, read -r -a its <<< "$mid,"
        for it in ${its[@]+"${its[@]}"}; do nxt[${#nxt[@]}]="$pre$it$post"; done
      elif [[ $w =~ $PS_BRR ]]; then
        pre=${BASH_REMATCH[1]}; post=${BASH_REMATCH[6]}
        if ps_range "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" "${BASH_REMATCH[5]}"; then
          ch=1; for it in "${PS_RG[@]}"; do nxt[${#nxt[@]}]="$pre$it$post"; done
        else
          [ "${#PS_RG[@]}" -gt 64 ] && { PS_BU=1; break 2; }
          nxt[${#nxt[@]}]=$w
        fi
      else
        nxt[${#nxt[@]}]=$w
      fi
    done
    cur=("${nxt[@]}"); n=$((n + 1))
    if [ "${#cur[@]}" -gt 64 ] || [ "$n" -gt 8 ]; then PS_BU=1; break; fi
  done
  PS_B=("${cur[@]}")
}

# ps_long <word> — longer than any path the OS opens (4 KiB; bash's own pattern operators are quadratic on it):
# charged by size (C-D16). One holding an expansion, a quote or ~ ($ ` { ' " ~) is uncheckable: V=0, rc 2 (fail
# closed). A plain literal is name-checked (linear) and resolved lexically by the caller — no symlink walk: the
# OS refuses a path that long (ENAMETOOLONG).
ps_long() {
  [ "${#1}" -gt 4096 ] || return 1
  ps_tick $((1 + ${#1} / 1024)) || return 2
  case "$1" in *'$'*|*'`'*|*'{'*|*\'*|*'"'*|*'~'*|*'*'*|*'?'*|*'['*) V=0; return 2 ;; esac   # expansion, quote, ~ or glob: uncheckable at this size, fails closed
  return 0
}
# ps_w <path or word> <base> [lit] — a write target: every candidate (ps_cands, ps_brace) is checked
ps_w() {
  local k=0 c
  [ -n "$1" ] || return 0
  if [ -z "${3:-}" ]; then
    ps_long "$1"; case $? in
      2) return 1 ;;
      0) ps_names_cred "$1" && { V=3; return 1; }
         ps_names_cfg "$1" && { V=2; return 1; }
         ps_abs "$1" "$2" || { [ "$ro" = 1 ] && V=1; return $((ro)); }
         ps_ok_write "$PS_A"; return ;;
    esac
  fi
  [ "$V" = T ] && return 1
  if [ -n "${3:-}" ]; then ps_w1 "$1" "$2" "$3"; return; fi
  ps_cands "$1"
  if [ "$PS_U" = 1 ]; then
    [ "$ro" = 1 ] && { V=1; return 1; }
    ps_names_cred "$1 ${PS_C[*]} $PS_UV" && { V=3; return 1; }
    ps_names_cfg "$1 ${PS_C[*]} $PS_UV" && { V=2; return 1; }
  fi
  while [ "$k" -lt "$PS_NC" ]; do
    ps_brace "${PS_C[$k]}"
    if [ "$PS_BU" = 1 ]; then
      [ "$ro" = 1 ] && { V=1; return 1; }
      ps_names_cred "${PS_C[$k]}" && { V=3; return 1; }
      ps_names_cfg "${PS_C[$k]}" && { V=2; return 1; }
    fi
    for c in "${PS_B[@]}"; do ps_w1 "$c" "$2" || return 1; done
    k=$((k + 1))
  done
  return 0
}
ps_w1() {
  local v=$1 m IFS
  [ -n "$v" ] || return 0
  ps_tick || return 1
  case "$v" in /dev/*) return 0 ;; esac
  if [ -z "${3:-}" ] && ps_tmpword "$v" "$2"; then   # lifts rule 1 only: the names are still checked
    ps_names_cred "$v" && { V=3; return 1; }
    ps_names_cfg "$v" && { V=2; return 1; }
    return 0
  fi
  if ! ps_abs "$v" "$2" "${3:-}"; then
    [ "$ro" = 1 ] && { V=1; return 1; }
    m=$v; [ "$PS_TMPX" = 1 ] && m="$v $PS_TOP"   # a temp dir under a TMPDIR the command chose
    ps_names_cred "$m" && { V=3; return 1; }
    ps_names_cfg "$m" && { V=2; return 1; }
    return 0
  fi
  ps_cred "$PS_A" && { V=3; return 1; }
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
  local k=0 c
  [ -n "$1" ] || return 0
  if [ -z "${3:-}" ]; then
    ps_long "$1"; case $? in
      2) return 1 ;;
      0) ps_names_cred "$1" && { V=3; return 1; }
         ps_abs "$1" "$2" && ps_cred "$PS_A" && { V=3; return 1; }
         return 0 ;;
    esac
  fi
  [ "$V" = T ] && return 1
  if [ -n "${3:-}" ]; then ps_r1 "$1" "$2" "$3"; return; fi
  ps_cands "$1"
  [ "$PS_U" = 1 ] && ps_names_cred "$1 ${PS_C[*]} $PS_UV" && { V=3; return 1; }
  while [ "$k" -lt "$PS_NC" ]; do
    ps_brace "${PS_C[$k]}"
    [ "$PS_BU" = 1 ] && ps_names_cred "${PS_C[$k]}" && { V=3; return 1; }
    for c in "${PS_B[@]}"; do ps_r1 "$c" "$2" || return 1; done
    k=$((k + 1))
  done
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
      *[![:ascii:]]*) ;;   # a non-ASCII name may fold to a guarded one: checked in full
      *) # names nothing guarded: only a path through an existing symlink can still reach a credential
         ps_abs "$v" "$2" && ps_haslink "$PS_A" && ps_phys "$PS_A" && ps_cred "$PS_P" && { V=3; return 1; }
         return 0 ;;
    esac
  fi
  ps_tick || return 1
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

# ps_lnchk <absolute lexical path> — a link source that must not resolve to a credential or agent-config path,
# $HOME or an ancestor of it, or the project root or CLAUDE_PROJECT_DIR or an ancestor of them
ps_lnchk() {
  local r
  ps_phys "$1" || { V=2; return 1; }
  ps_cred "$PS_P" && { V=3; return 1; }
  ps_rel "$PS_P"
  ps_ucfg "$PS_PL" && { V=2; return 1; }
  [ -n "$PS_REL" ] && ps_cfg "$PS_REL" && { V=2; return 1; }
  ps_wide "$PS_PL" && { V=2; return 1; }
  for r in "$PS_PROJL" "$PS_ROOTL" ${PS_XR[@]+"${PS_XR[@]}"}; do case "$r/" in "${PS_PL%/}"/*) V=2; return 1 ;; esac; done
  return 0
}
# ps_lnsrc <source word> <destination word> <1 = the destination is the link's directory> <base> — a link (ln,
# cp -s/-l) never reaches a guarded path (rule 3, else rule 2; rule 1 for a read-only persona when the source
# cannot be resolved). A relative source is resolved against the cwd (a hard link) and against the link's own
# directory (a symlink); when that directory lies in a $(mktemp) dir it is resolved inside it and must not
# climb out; an unresolvable source denies.
ps_lnsrc() {
  local k=0 c d='?' tr=""
  ps_names_cred "$1" && { V=3; return 1; }
  ps_names_cfg "$1" && { V=2; return 1; }
  ps_cands "$2"
  if [ "$PS_U" = 0 ] && [ "$PS_NC" = 1 ]; then
    if ps_tmpword "${PS_C[0]}" "$4"; then
      d='@tmp'; tr=$PS_TR; [ "$3" = 1 ] || tr=${tr%/*}
    elif ps_abs "${PS_C[0]}" "$4"; then
      if [ "$3" = 1 ] || [ -d "$PS_A" ]; then d=$PS_A; else d=${PS_A%/*}; [ -n "$d" ] || d=/; fi
    fi
  fi
  ps_cands "$1"
  [ "$PS_U" = 1 ] && { V=2; [ "$ro" = 1 ] && V=1; return 1; }
  while [ "$k" -lt "$PS_NC" ]; do
    c=${PS_C[$k]}; k=$((k + 1)); ps_tick 16 || return 1
    case "$c" in
      /*|'~'|'~/'*|'$HOME'|'${HOME}'|'$HOME/'*|'${HOME}/'*|'$TMPDIR'*|'${TMPDIR'*)
        ps_abs "$c" / || { V=2; [ "$ro" = 1 ] && V=1; return 1; }
        ps_lnchk "$PS_A" || return 1; continue ;;
      *'$'*|*'`'*|'~'*) V=2; [ "$ro" = 1 ] && V=1; return 1 ;;
    esac
    case "$d" in
      '?') case "/$c/" in */../*) V=2; [ "$ro" = 1 ] && V=1; return 1 ;; esac ;;
      '@tmp') ps_lex "/@tmp$tr/$c"; case "$PS_L" in /@tmp|/@tmp/*) ;; *) V=2; [ "$ro" = 1 ] && V=1; return 1 ;; esac ;;
      *) ps_abs "$c" "$d" && { ps_lnchk "$PS_A" || return 1; } ;;
    esac
    case "$4" in '?'|'@tmp') ;; *) ps_abs "$c" "$4" && { ps_lnchk "$PS_A" || return 1; } ;; esac
  done
  return 0
}

# ps_gtmp <git dir word> <base> — the repo a git write verb acts on is a temp fixture outside the project
ps_gtmp() {
  ps_cands "$1"; [ "$PS_U" = 0 ] && [ "$PS_NC" = 1 ] || return 1
  ps_tmpword "${PS_C[0]}" "$2" && return 0
  ps_abs "${PS_C[0]}" "$2" && ps_phys "$PS_A" || return 1
  ps_rel "$PS_P"; [ -z "$PS_REL" ] && ps_istmp "$PS_PL"
}

# The Bash splitter: prints one record per line — D<TAB>cd target (? = unknown), W<TAB>write target,
# A<TAB>read candidate, L<TAB>link source \037 link destination \037 1 when that is the link's directory,
# C<TAB>substituted, sh -c or stdin-shell heredoc text (newlines as \036), G<TAB>the
# repo dir of a git write verb, S<TAB>NAME=value assignment (U<TAB> one in a block, subshell, local, +=, for
# list, or read/mapfile/readarray from a here-string or heredoc), N<TAB>a here-string or heredoc body fed to a
# command other than cat/tee/sponge (name-checked, C-D11), M<TAB>copy target \037 body (name-checked unless the
# target resolves), Z<TAB> / Y<TAB>copy target: such a body past 16 KiB (C-D16), K<TAB> a git config write
# outside the allowlist, X<TAB> a git -c, O<TAB> an opaque command, E<TAB> a parse failure.
IFS= read -r -d '' PS_AWK <<'AWK' || true
function emit(t, v) { gsub(/\t/, " ", v); gsub(/\n/, "\036", v); print t "\t" v }
function base(t,   i) { while ((i = index(t, "/")) > 0) t = substr(t, i + 1); return t }
function wr(t) { if (t != "") { emit("W", t); if (CWT == "") CWT = t } }
# rq <word> — the word double-quoted for the shell again: \ and " escaped, $ and ` left live (an expansion the
# outer shell made is made again: the check over-approximates, never under)
function rq(t,   o, i, n, c) { n = length(t); o = ""; for (i = 1; i <= n; i++) { c = substr(t, i, 1); if (c == "\\" || c == "\"") o = o "\\"; o = o c } return "\"" o "\"" }
function rqt(a,   j, v) { v = ""; for (j = a; j <= nw; j++) v = v (v == "" ? "" : " ") rq(CW[j]); return v }   # words a.. re-quoted
function rd(t,   k, v) {
  if (t == "") return
  if (t ~ /^-/) {
    if ((k = index(t, "=")) > 0) { v = substr(t, k + 1); if (v != "") emit("A", v) }
    else if (t ~ /^-[A-Za-z][^-]/ && t ~ /[\/~.]/) emit("A", substr(t, 3))
    return
  }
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
# gcol <first index> <n> <value options> — git: non-option args into GA[1..na], options seen into GO
function gcol(st, n, vo,   j, t) {
  na = 0; GO = " "; split("", GA)
  for (j = st; j <= n; j++) {
    t = AR[j]
    if (t == "--" || t == "") continue
    if (t ~ /^-/) { GO = GO t " "; if (index(" " vo " ", " " t " ")) j++; continue }
    GA[++na] = t
  }
}
# gkey <key[=value]> [value] — a git config write a sub-agent may make only for an inert key (C-D15 allowlist:
# user.name/email, color.*, commit.gpgsign=false, init.defaultbranch, pull.rebase/ff, push.default/
# autosetupremote, fetch.prune, merge.conflictstyle, core.autocrlf/filemode/ignorecase); any other key, or one
# with an expansion, is a K record (rule 2)
function gkey(k, v) {
  k = tolower(k); if (index(k, "=")) { v = substr(k, index(k, "=") + 1); sub(/=.*/, "", k) }
  if (k ~ /^(user\.(name|email)|init\.defaultbranch|pull\.(rebase|ff)|push\.(default|autosetupremote)|fetch\.prune|merge\.conflictstyle|core\.(autocrlf|filemode|ignorecase))$/) return
  if (k ~ /^color\.[a-z0-9.-]+$/) return
  if (k == "commit.gpgsign" && tolower(v) == "false") return
  emit("K", "")
}
# lopt <word> <long option> <shortest unambiguous prefix length> — the word is that option (git accepts any
# unambiguous prefix of a long option), with or without =value
function lopt(t, full, mn,   k) { k = index(t, "="); if (k) t = substr(t, 1, k - 1); return length(t) >= mn && index(full, t) == 1 }
# gtpl <first index> <n> — git init/clone: --template or --separate-git-dir plants hooks or moves the repo
# (C-D16): a K record for every persona
function gtpl(st, n,   j) { for (j = st; j <= n; j++) if (lopt(AR[j], "--template", 3) || lopt(AR[j], "--separate-git-dir", 4)) { emit("K", ""); return } }
# gout <first index> <n> <subcommand> — git's own output-file options are writes (C-D17): --output[=] in any
# unambiguous prefix (--out…) on every verb, -o / --output-directory on format-patch, -o on archive, and the
# file of bundle create; each lands relative to -C (gp)
function gout(st, n, sb,   j, t, v) {
  for (j = st; j <= n; j++) {
    t = AR[j]; if (t == "--") break
    if (lopt(t, "--output", 5) || lopt(t, "--output-directory", 5)) { if (index(t, "=")) v = substr(t, index(t, "=") + 1); else { v = AR[j + 1]; j++ } wr(gp(v)); continue }
    if ((sb == "format-patch" || sb == "archive") && t ~ /^-[A-Za-z0-9]*o/) { v = substr(t, index(t, "o") + 1); if (v == "") { v = AR[j + 1]; j++ } wr(gp(v)) }
  }
  if (sb == "bundle" && AR[st] == "create") for (j = st + 1; j <= n; j++) { t = AR[j]; if (t == "--version") { j++; continue } if (t ~ /^-./) continue; if (t != "-") wr(gp(t)); break }
}
function has(re,   k, m, OP) { m = split(GO, OP, " "); for (k = 1; k <= m; k++) if (OP[k] ~ re) return 1; return 0 }
function gp(t) { return (gd != "" && t !~ /^[\/~]/) ? gd "/" t : t }
function redir(op, t) {
  if (op == ">&" || op == "<&") { if (t ~ /^[0-9]+-?$/ || t == "-" || op == "<&") return; wr(t); return }
  if (op == "<") { rd(t); return }
  if (op == "<<<") { HS[++nhs] = t; return }
  wr(t)
}
function flushw() {
  if (!inw) return
  if (rop != "") { redir(rop, w); rop = "" }
  else if (hdp) { hdn++; HD[hdn] = w; HQ[hdn] = wq; HT[hdn] = hdt; HX[hdn] = 0; hdp = 0 }
  else CW[++nw] = w
  w = ""; inw = 0; wq = 0
}
function endcmd(pip,   k, sink) {
  flushw()
  if (rop != "" || hdp) { err = 1; rop = ""; hdp = 0 }
  CONS = ""; RV = ""
  if (nw > 0) sem()
  # here-strings and heredocs: name-checked unless cat, tee or sponge copy them verbatim into a file and the
  # command is not piped (an M record: exempt only when that target resolves); a read/mapfile target takes
  # the text as its value
  if (nhs > 0 || hdn > CMDH) {
    sink = ((CONS == "cat" || CONS == "tee" || CONS == "sponge") && CWT != "" && !pip) ? CWT : ""
    for (k = 1; k <= nhs; k++) {   # past HCAP bytes a name-checked body cannot be checked: Z, or Y naming the sink (C-D16)
      if (length(HS[k]) > HCAP) { if (sink == "") emit("Z", ""); else emit("Y", sink) }
      else if (sink == "") emit("N", HS[k]); else emit("M", sink "\037" HS[k])
      rvset(RV, HS[k]) }
    for (k = CMDH + 1; k <= hdn; k++) { HN[k] = (sink == ""); HM[k] = sink; HR[k] = RV }
  }
  nhs = 0; nw = 0; CMDH = hdn; CWT = ""
}
# rvset <variable names> <value> — each name (read, mapfile) takes the value: U records
function rvset(l, val,   m, k, VN) { m = split(l, VN, " "); for (k = 1; k <= m; k++) emit("U", VN[k] "=" val) }
# stdin <> — this command is a shell reading its script from stdin: its here-strings and heredocs are command text
function stdin(   k) { emit("O", ""); for (k = 1; k <= nhs; k++) emit("C", HS[k]); for (k = CMDH + 1; k <= hdn; k++) HX[k] = 1 }
# The gate mask's command position (AOS-388) — a closed allowlist, feeding the mask only (never recognition).
# kstd <word> — its name when it is a bare name or sits in a standard bin dir, else "" (a path elsewhere is a
# program of its own, never one of the wrappers or shells below)
function kstd(t) {
  if (!index(t, "/")) return t
  return (t ~ /^\/(usr\/(local\/)?)?s?bin\/[^\/]+$/ || t ~ /^\/opt\/homebrew\/bin\/[^\/]+$/) ? base(t) : ""
}
# kopt <wrapper> <option> — the words a known option takes, -1 when the option is not known or re-routes the
# command (env -S/-C/-P, sudo -s/-i/-D/-R/-h, …): a wrapper option outside this list confers no command position
function kopt(b, o) {
  if (b == "sudo") return (o ~ /^-[AbEHknPS]$/) ? 0 : ((o ~ /^-[ugpCrtUT]$/) ? 1 : -1)
  if (b == "env") return (o ~ /^-[i0v]$/) ? 0 : ((o == "-u") ? 1 : -1)
  if (b == "command" || b == "time") return (o == "-p") ? 0 : -1
  if (b == "exec") return (o ~ /^-[cl]$/) ? 0 : ((o == "-a") ? 1 : -1)
  if (b == "nice") return (o ~ /^-[0-9]+$/) ? 0 : ((o == "-n") ? 1 : -1)
  if (b == "timeout") return (o ~ /^(-[vfp]|--foreground|--preserve-status|--verbose)$/) ? 0 : ((o ~ /^-[sk]$/) ? 1 : -1)
  if (b == "stdbuf") return (o ~ /^-[ioe].+$/) ? 0 : ((o ~ /^-[ioe]$/) ? 1 : -1)
  return -1
}
# kpos <> — the index of this segment's command word after sudo, env, command, exec, nohup, time, nice, timeout
# and stdbuf with every option known (kopt), or 0. xargs, find -exec, eval, su, watch, script, doas … are the
# command word themselves: a word they run is never at the command position
function kpos(   i, b, a, wr) {
  i = 1; wr = 0
  while (i <= nw) {
    b = CW[i]
    if (b ~ /^[A-Za-z_][A-Za-z0-9_]*\+?=/) { i++; continue }
    if (!wr && (b == "if" || b == "while" || b == "until" || b == "{" || b == "then" || b == "do" || b == "else" || b == "elif" || b == "!")) { i++; continue }
    b = kstd(b)
    if (b != "sudo" && b != "env" && b != "command" && b != "exec" && b != "nohup" && b != "time" && b != "nice" && b != "timeout" && b != "stdbuf") return i
    wr = 1; i++
    while (i <= nw && CW[i] ~ /^-/) {
      if (CW[i] == "--") { i++; break }
      if ((a = kopt(b, CW[i])) < 0) return 0
      i += 1 + a
    }
    if (b == "timeout") { if (i > nw || CW[i] ~ /^-/) return 0; i++ }   # its duration
  }
  return 0
}
# spos <k> — bash or sh at k: the index of its script word under a full option parse, or 0. A c or s in an
# option group means no script word; i, l and --login read startup files first and D runs nothing, so they, and
# any option not listed, confer no position; each o or O takes a word, --rcfile/--init-file one; - and -- end
function spos(k,   i, t, og) {
  for (i = k + 1; i <= nw; i++) {
    t = CW[i]
    if (t == "--" || t == "-") return (i < nw) ? i + 1 : 0
    if (t == "--rcfile" || t == "--init-file") { i++; continue }
    if (t ~ /^--(noprofile|norc|posix|noediting|restricted|verbose)$/) continue
    if (t ~ /^[-+][abefhkmnoprtuvxBCEHOPT]+$/) { og = t; i += gsub(/[oO]/, "", og); continue }
    return (t ~ /^[-+]/) ? 0 : i
  }
  return 0
}
# asg <word> [u] — a VAR=value word: S plain, U when inside a block or subshell, a += or u (local, for)
function asg(t, u) {
  if (t ~ /^[A-Za-z_][A-Za-z0-9_]*\+=/) { sub(/\+=/, "=", t); emit("U", t); return }
  if (t ~ /^[A-Za-z_][A-Za-z0-9_]*=/) emit((u || blk > 0 || par > 0) ? "U" : "S", t)
}
function sem(   gi, gt, og, k0, kw, kb, sp, ps, ro, lk, s, b, c, n, i, j, k, t, v, tgt, inpl, scr, sb, mv, hc, cs, op, ext, cre, arch, dir, out, seen, nf, F, gw, wt, gdir, del, nr, FR) {
  # a word that can rebind what a command name runs (PATH, BASH_ENV, zsh's function/command/alias tables): F —
  # the gate mask trusts no command position in this text (AOS-388)
  for (i = 1; i <= nw; i++) if (CW[i] ~ /^(PATH|path|FPATH|fpath|BASH_ENV|ENV|functions|commands|aliases|galiases)(\[[^]]*\])?\+?=/) { emit("F", ""); break }
  s = 1
  while (s <= nw) {
    t = CW[s]
    if (t ~ /^[A-Za-z_][A-Za-z0-9_]*\+?=/) { s++; continue }
    b = t
    if (b == "if" || b == "while" || b == "until" || b == "{") { blk++; s++; continue }
    if (b == "fi" || b == "done" || b == "esac" || b == "}") { if (blk > 0) blk--; s++; continue }
    if (b == "then" || b == "do" || b == "else" || b == "elif" || b == "!") { s++; continue }
    if (b == "function") { emit("F", ""); s += 2; continue }   # function NAME: its body is a block of commands (AOS-388)
    b = base(t)
    if (b == "sudo" || b == "doas" || b == "command" || b == "env" || b == "nohup" || b == "time" || b == "exec" || b == "builtin" || b == "nice" || b == "stdbuf" || b == "timeout" || b == "busybox") {
      s++
      while (s <= nw && CW[s] ~ /^-/) {
        # env -S (--split-string) splits a string into the command it runs: opaque (AOS-388)
        if (b == "env" && (CW[s] ~ /^-[A-Za-z0-9]*S/ || CW[s] ~ /^--s/)) emit("O", "")
        if ((b == "sudo" && CW[s] ~ /^-[ughpCDrtUT]$/) || (b == "env" && CW[s] ~ /^-[uCSP]$/) || (b == "nice" && CW[s] == "-n") || (b == "timeout" && CW[s] ~ /^-[sk]$/)) s++
        s++
      }
      if (b == "timeout" && s <= nw) s++
      continue
    }
    break
  }
  if (s > nw) { for (i = 1; i <= nw; i++) asg(CW[i]); return }
  c = base(CW[s]); n = 0; split("", AR); CONS = c
  for (i = s + 1; i <= nw; i++) AR[++n] = CW[i]
  if (c == "alias" || c == "hash" || c == "enable" || c == "autoload" || c == "eval" || c == "source" || c == ".") emit("F", "")
  # the resource gate (AOS-388) only adds checks: every word named marvin-resource-gate.sh in any letter case (a
  # case-insensitive filesystem runs it), or holding a $ or a backtick (a gate held in a variable), and followed
  # by `run`, in any position, goes out as an R record — the command-position flag, the word, then the run's tail
  # re-quoted — and this command's here-strings and heredocs are command text too (they may be the gate's stdin,
  # which the tail can run). Nothing returns: the branch for c below runs as ever. The flag is 1 only for a word
  # literally named marvin-resource-gate.sh, with no $ or backtick, that is this segment's command word (a path,
  # not a PATH lookup) or a bash/sh script word, by the closed parse above (kpos, spos); such a word at that
  # position goes out even without `run` (status, check), since the mask counts every run. The flag feeds the
  # mask alone
  kw = kpos(); sp = 0; kb = (kw ? kstd(CW[kw]) : ""); if (kb == "bash" || kb == "sh") sp = spos(kw)
  for (gi = 1; gi <= nw; gi++) {
    gt = CW[gi]; if (index(gt, "\037")) continue
    ps = (base(gt) == "marvin-resource-gate.sh" && gt !~ /[$`]/ && ((gi == kw && index(gt, "/")) || gi == sp)) ? 1 : 0
    if (gi == nw || CW[gi + 1] != "run" || (tolower(base(gt)) != "marvin-resource-gate.sh" && gt !~ /[$`]/)) { if (ps) emit("R", "1" gt "\037"); continue }
    # cmd_run's parse, mirrored: any number of `--wait` + a whole word of 1-6 digits (awk's ^…$ spans the whole
    # word, newlines too, as cmd_run's case pattern does), then `--`; that shape runs the words after `--`. Any
    # other shape cmd_run refuses, and it fails closed here: the words after `run`, after the valid --wait pairs
    # and after the first `--` are each checked as a command
    k0 = gi + 2; k = k0; while (k < nw && CW[k] == "--wait" && CW[k + 1] ~ /^[0-9][0-9]?[0-9]?[0-9]?[0-9]?[0-9]?$/) k += 2
    if (k <= nw && CW[k] == "--") v = rqt(k + 1)
    else { for (j = k; j <= nw && CW[j] != "--"; j++); v = rqt(k0); if (k > k0) v = v "\n" rqt(k); if (j <= nw) v = v "\n" rqt(j + 1) }
    emit("R", ps gt "\037" v)
    for (k = 1; k <= nhs; k++) emit("C", HS[k])
    for (k = CMDH + 1; k <= hdn; k++) HX[k] = 1
  }
  if (c == "read") {
    for (i = 1; i <= n; i++) {
      t = AR[i]
      if (t ~ /^-[A-Za-z]*[adinNptu]$/) { if (t ~ /a$/) RV = RV " " AR[i + 1]; i++; continue }
      if (t !~ /^-/) RV = RV " " t
    }
    return
  }
  if (c == "mapfile" || c == "readarray") {
    v = "MAPFILE"; for (i = 1; i <= n; i++) { t = AR[i]; if (t ~ /^-[A-Za-z]*[dnOsuCc]$/) { i++; continue } if (t !~ /^-/) v = t }
    RV = v; return
  }
  if (c == "export" || c == "readonly") { for (i = 1; i <= n; i++) asg(AR[i]); return }
  if (c == "declare" || c == "typeset" || c == "local") { for (i = 1; i <= n; i++) asg(AR[i], 1); return }
  if (c == "for" || c == "select" || c == "case") {
    blk++
    if (c != "case" && n >= 1) for (i = 3; i <= n; i++) if (AR[2] == "in") asg(AR[1] "=" AR[i], 1)
    return
  }
  if (c == "cd" || c == "pushd") { collect(n, ""); if (np == 0 || PS[1] == "-") emit("D", "?"); else emit("D", PS[1]); return }
  if (c == "tee" || c == "sponge") { collect(n, ""); for (i = 1; i <= np; i++) wr(PS[i]); return }
  if (c == "cp" || c == "mv" || c == "install" || c == "rsync" || c == "ln" || c == "ditto") {
    tgt = ""; mv = (c == "mv" || c == "ln")   # a hard link's source counts as written (a write through the link reaches it)
    if (c == "ln") for (i = 1; i <= n; i++) if (AR[i] ~ /^(-[A-Za-z]*s[A-Za-z]*|--symbolic)$/) mv = 0
    if (c == "cp") for (i = 1; i <= n; i++) if (AR[i] ~ /^(-[A-Za-z]*l[A-Za-z]*|--link)$/) mv = 1
    for (i = 1; i <= n; i++) {
      if (AR[i] == "-t" || AR[i] == "--target-directory") tgt = AR[i + 1]
      else if (AR[i] ~ /^--target-directory=/) tgt = substr(AR[i], 20)
    }
    collect(n, "-t --target-directory -S -m -o -g --arch --bom")
    lk = (c == "ln"); if (c == "cp") for (i = 1; i <= n; i++) if (AR[i] ~ /^(--link|--symbolic-link|-[A-Za-z]*[sl][A-Za-z]*)$/) lk = 1
    if (lk) {
      if (tgt != "") { for (i = 1; i <= np; i++) if (PS[i] != tgt) emit("L", PS[i] "\037" tgt "\0371") }
      else if (np == 1) emit("L", PS[1] "\037.\0371")
      else for (i = 1; i < np; i++) emit("L", PS[i] "\037" PS[np] "\037" (np > 2 ? 1 : 0))
    }
    if (tgt != "") { wr(tgt); for (i = 1; i <= np; i++) if (PS[i] != tgt) { if (mv) wr(PS[i]); rd(PS[i]) } }
    else { for (i = 1; i < np; i++) { if (mv) wr(PS[i]); rd(PS[i]) } if (np) wr(PS[np]) }
    return
  }
  if (c == "rm" || c == "rmdir" || c == "unlink" || c == "shred" || c == "truncate" || c == "touch" || c == "mkdir" || c == "mkfifo") {
    collect(n, c == "truncate" ? "-s -r --size --reference" : c == "touch" ? "-t -d -r" : (c == "mkdir" || c == "mkfifo") ? "-m --mode -Z --context" : c == "shred" ? "-n -s" : "")
    for (i = 1; i <= np; i++) wr(PS[i]); return
  }
  if (c == "mknod") { collect(n, "-m --mode -Z --context"); if (np >= 1) wr(PS[1]); return }
  if (c == "zip") {
    out = ""
    for (i = 1; i <= n; i++) {
      if (AR[i] == "-O" || AR[i] == "--out") out = AR[i + 1]; else if (AR[i] ~ /^--out=/) out = substr(AR[i], 7)
      # -TT / --unzip-command: the archive test runs this shell command — recursed like sh -c
      if (AR[i] == "-TT" || AR[i] == "--unzip-command") { v = AR[i + 1]; emit("C", v); if (v ~ /[$`]/) emit("O", "") }
      else if (AR[i] ~ /^--unzip-command=/) { v = substr(AR[i], length("--unzip-command=") + 1); emit("C", v); if (v ~ /[$`]/) emit("O", "") }
    }
    collect(n, "-b -n -t -tt -TT --unzip-command -O --out -P --password -Z --compression-method -s --split-size -sp -x -i")
    if (np >= 1 && PS[1] != "-") { if (out != "") { rd(PS[1]); wr(out) } else wr(PS[1]) }
    for (i = 2; i <= np; i++) rd(PS[i]); return
  }
  if (c == "cpio") {
    op = ""; dir = ""; arch = ""; seen = 0
    for (i = 1; i <= n; i++) {
      t = AR[i]
      if (t == "--extract") op = "i"; else if (t == "--create") op = "o"; else if (t == "--pass-through") op = "p"; else if (t == "--list") seen = 1
      else if (t == "-D" || t == "--directory") { dir = AR[i + 1]; i++ }
      else if (t ~ /^--directory=/) dir = substr(t, 13)
      else if (t == "-I") { rd(AR[i + 1]); i++ }
      else if (t == "-F" || t == "-O" || t == "--file") { arch = AR[i + 1]; i++ }
      else if (t ~ /^--file=/) arch = substr(t, 8)
      else if (t ~ /^-[A-Za-z0-9]+$/) { if (t ~ /i/) op = "i"; if (t ~ /o/) op = "o"; if (t ~ /p/) op = "p"; if (t ~ /t/) seen = 1 }
    }
    collect(n, "-D --directory -F -O -I --file -E -H -M -R -C --block-size --format --pattern-file --rename-batch-file --owner")
    if (op == "o") { if (arch != "") wr(arch) }
    else if (op == "i") { if (arch != "") rd(arch); if (!seen) wr(dir != "" ? dir : ".") }
    else if (op == "p") { if (np >= 1) wr(PS[np]) }
    else if (arch != "") rd(arch)
    return
  }
  if (c == "printf") { for (i = 1; i < n; i++) if (AR[i] == "-v") { v = ""; for (j = i + 2; j <= n; j++) v = v AR[j]; emit("U", AR[i + 1] "=" v); break } }
  if (c == "chmod" || c == "chown" || c == "chgrp") {
    collect(n, ""); j = 2; for (i = 1; i <= n; i++) if (AR[i] ~ /^--reference=/) j = 1
    for (i = j; i <= np; i++) wr(PS[i]); return
  }
  if (c == "dd") { for (i = 1; i <= n; i++) { if (AR[i] ~ /^of=/) wr(substr(AR[i], 4)); else if (AR[i] ~ /^if=/) rd(substr(AR[i], 4)) } return }
  if (c == "sort") {
    for (i = 1; i <= n; i++) {
      t = AR[i]; if (t ~ /^--/) { if (t == "--output") { wr(AR[i + 1]); AR[i + 1] = ""; i++ } else if (t ~ /^--output=/) wr(substr(t, 10)); continue }
      if (t ~ /^-[A-Za-z]*o/) { k = index(t, "o"); v = substr(t, k + 1); if (v == "") { v = AR[i + 1]; AR[i + 1] = ""; i++ } wr(v); AR[i] = "" }
    }
    collect(n, "-k -t -S -T --key --field-separator --buffer-size --temporary-directory"); for (i = 1; i <= np; i++) rd(PS[i]); return
  }
  if (c == "uniq") { collect(n, "-f -s -w --skip-fields --skip-chars --check-chars"); if (np >= 1) rd(PS[1]); if (np >= 2) wr(PS[2]); return }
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
    gd = ""; wt = ""
    for (i = 1; i <= n && AR[i] ~ /^-/; i++) {
      t = AR[i]
      if (t == "-C") { gd = (gd != "" && AR[i + 1] !~ /^\//) ? gd "/" AR[i + 1] : AR[i + 1]; i++ }
      else if (t == "--git-dir" || t == "--work-tree") { if (t == "--work-tree" || wt == "") wt = AR[i + 1]; i++ }
      else if (t ~ /^--(git-dir|work-tree)=/) { if (t ~ /^--work-tree/ || wt == "") wt = substr(t, index(t, "=") + 1) }
      else if (t == "-c") { v = AR[i + 1]; if (tolower(v) ~ /^core\.worktree=/) wt = substr(v, index(v, "=") + 1); emit("X", ""); gkey(v); i++ }
      else if (t == "--config-env") { emit("X", ""); gkey(AR[i + 1]); i++ }
      else if (t ~ /^--config-env=/) { emit("X", ""); gkey(substr(t, 14)) }
      else if (t == "--namespace") i++
    }
    gdir = (wt != "") ? gp(wt) : (gd != "" ? gd : ".")
    sb = (i <= n) ? AR[i] : ""; gw = 0
    if (sb ~ /[$`]/) { emit("O", ""); emit("K", ""); emit("G", gdir) }   # a subcommand only known at run time may set config (C-D16)
    if (sb ~ /^(apply|am|merge|pull)$/) { dir = "."; for (j = i + 1; j <= n; j++) if (AR[j] ~ /^--directory=/) dir = substr(AR[j], 13)
      wr(gd != "" && dir !~ /^\// ? gd "/" dir : dir) }
    if (sb ~ /^(commit|checkout|reset|push|stash|apply|merge|rebase|clean|switch|restore|rm|mv|pull|cherry-pick|revert|am|add|update-ref|init|clone)$/ \
        && !(sb == "stash" && (AR[i + 1] == "list" || AR[i + 1] == "show"))) gw = 1
    if (sb == "tag") { gcol(i + 1, n, "-m -F -u --cleanup --sort --format --color --column --points-at --contains --no-contains --merged --no-merged")
      gw = has("^(-[dasfmFue]|--delete|--annotate|--sign|--force|--edit)$") || (na > 0 && !has("^(-l|--list|-n[0-9]*|--contains|--no-contains|--points-at|--merged|--no-merged|-v|--verify)$")) }
    if (sb == "branch") { gcol(i + 1, n, "--contains --no-contains --merged --no-merged --points-at --sort --format --color --column -u --set-upstream-to")
      gw = has("^(-[dDmMcCfut]|--delete|--move|--copy|--force|--set-upstream-to.*|--unset-upstream|--edit-description|--track.*)$") \
        || (na > 0 && !has("^(-l|--list|-a|--all|-r|--remotes|--show-current|-vv?|--contains|--no-contains|--merged|--no-merged|--points-at)$")) }
    if (sb == "config") { gcol(i + 1, n, "-f --file --blob --type --default --comment")
      gw = has("^(--unset|--unset-all|--add|--replace-all|--rename-section|--remove-section|-e|--edit)$") || GA[1] ~ /^(set|unset|rename-section|remove-section|edit)$/ \
        || (na >= 2 && GA[1] !~ /^(get|list)$/ && !has("^(--get.*|-l|--list)$"))
      if (gw) { if (has("^(-e|--edit|--rename-section|--remove-section)$") || GA[1] ~ /^(edit|rename-section|remove-section)$/) emit("K", "")
        else if (GA[1] ~ /^(set|unset)$/) gkey(GA[2], GA[3]); else gkey(GA[1], GA[2]) }
      if (gw) for (j = i + 1; j <= n; j++) {   # the file a config write lands in
        if (AR[j] == "--global") wr("~/.gitconfig"); else if (AR[j] == "--system") wr("/etc/gitconfig")
        else if (AR[j] == "-f" || AR[j] == "--file") wr(AR[j + 1]); else if (AR[j] ~ /^--file=/) wr(substr(AR[j], 8)) } }
    if (sb == "notes") { gcol(i + 1, n, "-m -F -C -c --ref"); gw = (na > 0 && GA[1] !~ /^(list|show|get-ref)$/) }
    if (sb == "worktree") { gcol(i + 1, n, "-b -B --reason --orphan"); gw = (na > 0 && GA[1] !~ /^list$/)
      if (GA[1] == "add" && na >= 2) wr(gp(GA[2])); if ((GA[1] == "remove" || GA[1] == "move") && na >= 2) wr(gp(GA[2])); if (GA[1] == "move" && na >= 3) wr(gp(GA[3])) }
    if (sb == "init" || sb == "clone") gtpl(i + 1, n)
    gout(i + 1, n, sb)
    if (sb == "sparse-checkout") emit("K", "")   # hides .marvin/ from the working tree, any subcommand (C-D17)
    if (sb == "init") { gcol(i + 1, n, "--template -b --initial-branch --object-format --ref-format --separate-git-dir")
      for (j = i + 1; j <= n; j++) if (AR[j] == "--separate-git-dir") wr(gp(AR[j + 1])); else if (AR[j] ~ /^--separate-git-dir=/) wr(gp(substr(AR[j], 20)))
      if (na >= 1) gdir = gp(GA[1]); wr(gdir) }
    if (sb == "clone") for (j = i + 1; j <= n; j++) { if (AR[j] == "-c" || AR[j] == "--config") gkey(AR[j + 1]); else if (AR[j] ~ /^--config=/) gkey(substr(AR[j], 10)) }
    if (sb == "clone") { gcol(i + 1, n, "-b --branch -o --origin -u --upload-pack --reference --reference-if-able --separate-git-dir -c --config --depth --shallow-since --shallow-exclude -j --jobs --filter --template --server-option --bundle-uri")
      if (na >= 1) { rd(GA[1]); if (na >= 2) gdir = gp(GA[2]); else { t = GA[1]; sub(/\/+$/, "", t); t = base(t); sub(/\.git$/, "", t); gdir = gp(t) } wr(gdir) } }
    if (sb == "submodule") { gcol(i + 1, n, "-b --branch --name --reference --depth -j --jobs")
      gw = (na > 0 && GA[1] !~ /^(status|summary|foreach)$/); if (GA[1] == "foreach") emit("O", "")
      if (GA[1] == "add" && na >= 2) { if (na >= 3) t = GA[3]; else { t = GA[2]; sub(/\/+$/, "", t); t = base(t); sub(/\.git$/, "", t) } wr(gp(t)) } }
    if (gw && wt != "") wr(gdir)
    if (gw) emit("G", gdir)
    if (sb ~ /^(init|clone|worktree|submodule)$/) return
    for (j = i + 1; j <= n; j++) {
      t = AR[j]; if (t ~ /^-/ || t == "") continue
      t = gp(t)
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
    ext = 0; cre = 0; arch = ""; dir = ""; nf = 0
    for (i = 1; i <= n; i++) {
      t = AR[i]
      if (i == 1 && t ~ /^[A-Za-z]+$/) { if (t ~ /x/) ext = 1; if (t ~ /[cruA]/) cre = 1; if (index(t, "f")) { arch = AR[i + 1]; i++ } continue }
      if (t == "--extract" || t == "--get" || (t ~ /^-[A-Za-z]+$/ && t ~ /x/)) ext = 1
      if (t == "--create" || t == "--append" || t == "--update" || t == "--catenate" || (t ~ /^-[A-Za-z]+$/ && t ~ /[cruA]/)) cre = 1
      if (t == "-C" || t == "--directory") { dir = AR[i + 1]; i++; continue }
      if (t ~ /^--directory=/) { dir = substr(t, 13); continue }
      if (t == "--file") { arch = AR[i + 1]; i++; continue }
      if (t ~ /^--file=/) { arch = substr(t, 8); continue }
      if (t ~ /^-[A-Za-z]+$/ && (k = index(t, "f")) > 0) { v = substr(t, k + 1); if (v == "") { v = AR[i + 1]; i++ } arch = v; continue }
      if (t ~ /^-/) continue
      F[++nf] = t
    }
    if (arch != "" && arch != "-") { if (cre) wr(arch); else rd(arch) }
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
    del = 0; nr = 0
    for (i = 1; i <= n; i++) {
      t = AR[i]
      if (t ~ /^-(exec|execdir|ok|okdir)$/) emit("O", "")
      if (t == "-delete") del = 1
      if (t ~ /^-(fprint|fprint0|fprintf|fls)$/) wr(AR[i + 1])
    }
    for (i = 1; i <= n && AR[i] !~ /^[-(!]/; i++) FR[++nr] = AR[i]
    for (i = 1; i <= n; i++) if (AR[i] !~ /^-/) rd(AR[i])
    if (del) { if (nr == 0) wr("."); else for (i = 1; i <= nr; i++) wr(FR[i]) }
    return
  }
  # editors and db shells with a file argument are writers (C-D17); their commands (-c, +cmd, --eval, SQL)
  # can write anywhere, so the whole command also takes the text check; sqlite3 -readonly only reads
  if (c ~ /^(ex|vi|vim|nvim|view|vimdiff|nano|ed|red|emacs|sqlite3)$/) {
    emit("O", ""); ro = 0
    if (c == "sqlite3") {   # the database is the first operand; the rest is SQL, left to the text check
      for (i = 1; i <= n; i++) if (AR[i] == "-readonly" || AR[i] == "--readonly") ro = 1
      collect(n, "-cmd -init -separator -newline -nullvalue -vfs -mmap -pagecache -lookaside -heap -maxsize -nonce -escape -A")
      if (np >= 1) { if (ro) rd(PS[1]); else wr(PS[1]) }
      return
    }
    for (i = 1; i <= n; i++) { t = AR[i]; if (t == "" || t ~ /^[-+]/) continue; wr(t) }
    return
  }
  if (c == "xargs" || c == "eval" || c == "source" || c == "." || c ~ /^python[0-9.]*$/ || c == "node" || c == "nodejs" || c == "ruby" || c == "php" || c == "deno" || c == "bun" || c == "lua" || c == "osascript" || c == "pwsh" || c == "powershell") {
    emit("O", "")
    for (i = 1; i <= n; i++) rd(AR[i])
    return
  }
  if (c == "bash" || c == "sh" || c == "zsh" || c == "dash" || c == "ksh") {
    # options first (an option group holding c — -c, -ec, -xc, -lc — takes the first non-option word as
    # its command text, after an optional --); then a script path, or nothing (stdin)
    hc = 0; cs = 0; scr = 0; inpl = 0; op = 1
    for (i = 1; i <= n; i++) {
      t = AR[i]
      if (op) {
        if (t == "--" || t == "-") { op = 0; if (t == "-") inpl = 1; continue }
        if (t == "--rcfile" || t == "--init-file") { i++; continue }
        if (t ~ /^--/) continue
        if (t ~ /^[-+][A-Za-z]+$/) {   # c or s in a - or + group (-c, +c, -es, +s); each o or O (-o, -euo, -xO) takes a word
          if (t ~ /^[-+][A-Za-z]*c/) hc = 1; if (t ~ /^[-+][A-Za-z]*s/) inpl = 1
          og = t; i += gsub(/[oO]/, "", og); continue }
        op = 0
      }
      # the -c text inherits this shell's stdin (bash -c bash <<< …): an R record with no gate word, so an opaque
      # part of it makes this command text-checked, stdin included
      if (hc && !cs) { cs = 1; emit("R", "0\037" t); if (t ~ /[$`]/) emit("O", ""); continue }
      if (!hc && !inpl) scr = 1
      rd(t)
    }
    if (hc && !cs) emit("O", "")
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
# heredocs <i at the newline> — skips every pending body; the index after the last delimiter line. A body only
# name-checked is kept to HCAP + 1 bytes (linear; past HCAP it cannot be checked: Z, or Y naming the sink)
function heredocs(i, L,   k, d, dl, j, m, ok, body, bl, full, need) {
  i++
  while (hdd < hdn) {
    hdd++; d = HD[hdd]; dl = length(d); ok = 0; body = ""; bl = 0
    full = (HX[hdd] || HR[hdd] != ""); need = (full || HN[hdd] || HM[hdd] != "")
    while (i <= L) {
      k = i; if (HT[hdd]) while (k <= L && C[k] == "\t") k++
      m = (substr(S, k, dl) == d && (k + dl > L || C[k + dl] == "\n"))
      for (j = i; j <= L && C[j] != "\n"; j++) if (!HQ[hdd] && (C[j] == "`" || (C[j] == "$" && C[j + 1] == "("))) emit("O", "")
      if (!m && need) { bl += j - k + 1; if (full || bl <= HCAP + 1) body = body substr(S, k, j - k) "\n" }
      i = j + 1
      if (m) { ok = 1; break }
    }
    if (!ok) { err = 1; return L + 1 }
    if (HX[hdd]) emit("C", body)
    if (HN[hdd]) { if (bl > HCAP) emit("Z", ""); else emit("N", body) }
    if (HM[hdd] != "") { if (bl > HCAP) emit("Y", HM[hdd]); else emit("M", HM[hdd] "\037" body) }
    if (HR[hdd] != "") { sub(/\n$/, "", body); rvset(HR[hdd], body) }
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
    if (c == "$" && C[i + 1] == "'") {   # ANSI-C quoting, decoded into the word
      for (j = i + 2; j <= L && C[j] != "'"; j++) if (C[j] == "\\") j++
      if (j > L) { err = 1; break }
      w = w ansid(substr(S, i + 2, j - i - 2)); inw = 1; wq = 1; i = j + 1; continue
    }
    if (c == "$" && C[i + 1] == "\"") { i++; continue }
    if ((c == "$" || c == "<" || c == ">") && C[i + 1] == "(") {
      j = subst(i + 2, L); if (!j) { err = 1; break }
      emit("C", SUB); if (c != "$") flushw(); w = w "$(" SUB ")"; inw = 1; i = j + 1; continue
    }
    if (c == "`") { j = bq(i + 1, L); if (!j) { err = 1; break } emit("C", SUB); w = w "`" SUB "`"; inw = 1; i = j + 1; continue }
    if (c == " " || c == "\t") { flushw(); i++; continue }
    if (c == "#" && !inw) { while (i <= L && C[i] != "\n") i++; continue }
    if (c == "\n") { endcmd(); i = heredocs(i, L); continue }
    if (c == ";" || c == "(" || c == ")") {
      if (c == "(") { for (j = i + 1; j <= L && (C[j] == " " || C[j] == "\t"); j++); if (j <= L && C[j] == ")") emit("F", "") }   # name(): a function (AOS-388)
      endcmd(); if (c == "(") par++; else if (c == ")" && par > 0) par--; i++; continue
    }
    if (c == "|") { i++; if (C[i] == "|") { endcmd(); i++ } else { endcmd(1); if (C[i] == "&") i++ } continue }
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
END { HCAP = 16384; L = split(S, C, ""); parse(L) }
AWK

PS_TAB=$(printf '\t'); PS_RS=$(printf '\036'); PS_US=$(printf '\037'); PS_TOP=""
# PS_GATE — this plugin's own resource gate, physical: marvin-resource-gate.sh beside this hook, every symlink on
# its path resolved (AOS-388); empty when it is missing, so no word is ever the gate
PS_GATE=""; g=$(cd -P "$(dirname "$0")" 2>/dev/null && pwd -P) && [ -f "$g/marvin-resource-gate.sh" ] \
  && ps_phys "$g/marvin-resource-gate.sh" && PS_GATE=$PS_P
# ps_isgate <word> <base> — the word, one plain spelling resolved against the base, is physically PS_GATE
ps_isgate() {
  [ -n "$PS_GATE" ] || return 1
  ps_cands "$1"; [ "$PS_U" = 0 ] && [ "$PS_NC" = 1 ] || return 1
  ps_abs "${PS_C[0]}" "$2" && ps_phys "$PS_A" && [ "$PS_P" = "$PS_GATE" ]
}
# ps_bash <command> <base> <depth> — walks the splitter's records in order; sets V on a breach. On success it
# sets PS_TAINT=1 when this text, or a text nested in it, could not be fully checked (opaque, parse error), and
# PS_TGM to the confirmed command-position runs of the plugin's own gate in it, one word per run (AOS-388): an R
# record's tail hands both to its caller when it is tainted
ps_bash() {
  local text=$1 b=$2 depth=$3 recs line t v f opq=0 err=0 gx=0 sub=0 rb=0 gm="" NL='
'
  recs=$(printf '%s' "$text" | LC_ALL=C awk "$PS_ALIB$PS_AWK" 2>/dev/null) || err=1
  while IFS= read -r line; do
    [ -n "$line" ] || continue
    ps_tick 1 || return 1   # the time budget (C-D13): every record counts a little
    t=${line%%"$PS_TAB"*}; v=${line#*"$PS_TAB"}
    case "$t" in
      D) if [ "$v" = '?' ]; then b='?'
         else
           ps_cands "$v"; [ "$PS_U" = 0 ] && [ "$PS_NC" = 1 ] && v=${PS_C[0]}
           if ps_tmpword "$v" "$b"; then b='@tmp'; elif ps_abs "$v" "$b"; then b=$PS_A; else b='?'; fi
         fi ;;
      W) ps_w "$v" "$b" || return 1 ;;
      A) ps_r "$v" "$b" || return 1 ;;
      R) f=${v:0:1}; v=${v:1}; t=${v%%"$PS_US"*}; v=${v#*"$PS_US"}   # the position flag, a gate word (or none:
         # a -c text), then the text it runs (AOS-388). Added checks only: the text runs with this command's stdin,
         # so its taint is ours, and a tainted text hands up its confirmed runs. A word at the command position
         # costs a path resolution (ps_isgate below); a -c text costs what its C record did
         if [ "$f" = 1 ]; then ps_tick || return 1; fi
         case "$v" in *"$PS_RS"*) v=$(printf '%s' "$v" | LC_ALL=C tr '\036' '\n') ;; esac
         if [ -z "$v" ]; then :
         elif [ "$depth" -lt 3 ]; then
           PS_TAINT=0; PS_TGM=""; ps_bash "$v" "$b" $((depth + 1)) || return 1
           [ "$PS_TAINT" = 1 ] && { opq=1; gm="$gm$PS_TGM"; }
         else opq=1; fi
         [ "$f" = 1 ] && ps_isgate "$t" "$b" && { ps_lc "$t"; gm="$gm$NL$PS_LC"; } ;;
      F) rb=1 ;;
      L) t=${v#*"$PS_US"}; ps_lnsrc "${v%%"$PS_US"*}" "${t%"$PS_US"*}" "${t##*"$PS_US"}" "$b" || return 1 ;;
      G) [ "$ro" = 1 ] || continue
         # a repo-location or config override (de-quoted, PS_GITX; any -c/--config-env, X) can point the repo
         # anywhere: no temp-fixture exemption
         [ "$PS_GITX" = 1 ] || [ "$gx" = 1 ] && { V=1; return 1; }
         ps_gtmp "$v" "$b" || { V=1; return 1; } ;;
      S) if [ "$depth" = 0 ]; then ps_setvar "${v%%=*}" "${v#*=}" 0; else ps_setvar "${v%%=*}" "${v#*=}" 1; fi ;;
      U) ps_setvar "${v%%=*}" "${v#*=}" 1 ;;
      C) case "$v" in *"$PS_RS"*) v=$(printf '%s' "$v" | LC_ALL=C tr '\036' '\n') ;; esac   # tr: a bash ${//} is quadratic
         if [ "$depth" -lt 3 ]; then PS_TAINT=0; ps_bash "$v" "$b" $((depth + 1)) || return 1; [ "$PS_TAINT" = 1 ] && sub=1; else opq=1; fi ;;
      N) ps_tick $((1 + ${#v} / 1024)) || return 1   # a body's scan is charged by size (C-D16; ps_norm reads \036 as a newline)
         ps_names_cred "$v" && { V=3; return 1; } ;;   # a here-string or heredoc body fed to a non-copying command
      M) t=${v%%"$PS_US"*}; ps_cands "$t"   # copied verbatim into a file: exempt only when that file resolves
         if [ "$PS_U" = 0 ] && [ "$PS_NC" = 1 ] && { ps_tmpword "${PS_C[0]}" "$b" || ps_abs "${PS_C[0]}" "$b"; }; then :
         else ps_tick $((1 + ${#v} / 1024)) || return 1; ps_names_cred "${v#*"$PS_US"}" && { V=3; return 1; }; fi ;;
      Z) V=H; return 1 ;;   # a name-checked body past 16 KiB cannot be checked (C-D16)
      Y) ps_cands "$v"   # past 16 KiB too: exempt only when the copy target resolves
         if [ "$PS_U" = 0 ] && [ "$PS_NC" = 1 ] && { ps_tmpword "${PS_C[0]}" "$b" || ps_abs "${PS_C[0]}" "$b"; }; then :; else V=H; return 1; fi ;;
      K) V=2; return 1 ;;   # a git config key that runs code or moves the repo
      X) gx=1 ;;
      O) opq=1 ;;
      E) err=1 ;;
    esac
  done <<EOF
$recs
EOF
  # a text that can rebind a command name (a function, alias, hash, eval, source, PATH …: F) confers no command
  # position: none of its runs is confirmed, here or for its caller (AOS-388)
  [ "$rb" = 1 ] && gm=""
  if [ "$opq" = 1 ] || [ "$err" = 1 ]; then
    ps_tick $((1 + ${#text} / 1024)) || return 1
    PS_GM=$gm   # the one waiver (AOS-388): the confirmed runs' gate words, masked in this text check only (PS_NAWK)
    ps_names_cred "$text" && { V=3; PS_GM=""; return 1; }
    ps_names_cfg "$text" && { V=2; PS_GM=""; return 1; }
    PS_GM=""
  fi
  PS_TAINT=0; PS_TGM=$gm; [ "$opq" = 1 ] || [ "$err" = 1 ] || [ "$sub" = 1 ] && PS_TAINT=1
  return 0
}

case "$tool" in
  Write|Edit|MultiEdit|NotebookEdit) ps_w "$val" "$cwd" lit ;;
  Read) ps_r "$val" "$cwd" lit ;;
  Grep) [ -n "$val" ] && ps_r "$val" "$cwd" lit
        [ -n "$V" ] || ps_sroot "${val:-$cwd}"
        if [ -z "$V" ]; then g=$(printf '%s' "$MH_IN" | mh_get tool_input.glob) && ps_names_cred "$g" && V=3; fi ;;
  Glob) ps_brace "$pat"
        for g in "${PS_B[@]}"; do
          [ -z "$V" ] || break
          ps_globroot "$g" "${val:-$cwd}"; ps_r "$PS_GR" "$cwd" lit; [ -n "$V" ] || ps_sroot "$PS_GR"
        done
        if [ -z "$V" ] && [ "$PS_BU" = 1 ]; then ps_names_cred "$pat" && V=3; fi ;;
  Bash) PS_TOP=$val
        if [ "$PS_MANX" = 1 ]; then V=2   # marvin-kit-manifest.sh record rewrites .marvin/kit-manifest
        elif [ "$PS_GENVX" = 1 ]; then V=2
        else ps_bash "$val" "$cwd" 0; fi ;;
esac
[ "$BIG" = 1 ] && V=0
[ -n "$V" ] || exit 0

SET="setting: persona_scope in .marvin/PROJECT-INFO.md (block | advise | off)"
case "$V" in
  0) R="Marvin persona scope: this tool call is larger than the hook can check (16 MiB input, 128 KiB Bash command, 16 KiB heredoc or here-string body); split it into smaller calls. $SET." ;;
  H) R="Marvin persona scope: a heredoc or here-string body in this command is larger than the hook can check (16 KiB); write the script to a file and run it. $SET." ;;
  T) R="Marvin persona scope: this command is too complex to check in time; split it into smaller calls. $SET." ;;
  1) R="Marvin persona scope, rule 1: a read-only persona (validator, researcher) writes only its run folder under .marvin/runs/ (the researcher also its memo under <docs_location>/researches/); report what should change instead (.marvin/agents/guardrails.md per-persona rows). $SET." ;;
  2) R="Marvin persona scope, rule 2: a sub-agent never writes an agent-config path; report the need for the orchestrator (.marvin/agents/guardrails.md agent-config-edit; .marvin/agents/security.md Agent configuration). $SET." ;;
  *) R="Marvin persona scope, rule 3: a sub-agent never reads or overwrites a credential path, nor searches from the home folder or above it; report the need for the orchestrator (.marvin/agents/guardrails.md credential-read; .marvin/agents/security.md Credential hygiene). $SET." ;;
esac
if [ "$mode" = block ]; then
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"%s"}}\n' "$R"
else
  printf '{"hookSpecificOutput":{"hookEventName":"PreToolUse","additionalContext":"%s"}}\n' "$R"
fi
exit 0
