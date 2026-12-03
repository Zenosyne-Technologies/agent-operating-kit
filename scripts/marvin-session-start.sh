#!/usr/bin/env bash
# marvin-session-start.sh — SessionStart hook for the marvin plugin.
#
# Fires on startup/resume/clear/compact (hooks/hooks.json). For a project the kit is installed
# in (<root>/.marvin exists), it (a) compares the plugin's version against this project's
# installed kit_version and flags drift, (b) gives a host that runs no mods the kit core
# (.marvin/CLAUDE.marvin.md): inline when it fits the host's inline limit for hook output, else a
# directive to Read it — where marvin's hooks module runs, the core is a system-prompt section on
# every turn instead and this hook prints none of it (section 6) — and (c) injects the short
# user-update format rules (hooks/user-update-rules.txt) unless the project's effective
# outputStyle is Marvin's own, which carries the same block, and (d) prints the plugin's resource-gate path in
# one constant-shape line (section 5a), the path the guides send agents to.
#
# Contract: never writes a file, never blocks a session, always exits 0 — including when
# .marvin is absent, plugin.json is missing, or PROJECT-INFO.md is unreadable or hostile.
# Only validated version strings (matching ^[0-9]+\.[0-9]+\.[0-9]+$) ever reach the output;
# nothing from the project or the settings files is echoed into context, save the kit core file
# itself (kit-owned, the same file CLAUDE.md already imports, guarded in section 6); the plugin's
# own rules file (hooks/user-update-rules.txt) is printed.
set -u

is_semver() {
  # Bound the string BEFORE any regex or numeric work: an unbounded component (e.g. 100,000
  # digits) makes version_gt's O(n^2) substring peeling burn CPU for seconds, and a component of
  # 20+ digits overflows the `[ -ne ]` numeric test in version_gt with "integer expression
  # expected" on stderr. A shell length check runs in constant time regardless of content, so it
  # goes first; the regex (each component capped at 4 digits, well under 10^4-1 — plenty for any
  # real semver) only ever runs against an already-short string.
  local v="$1"
  [ "${#v}" -le 20 ] || return 1
  printf '%s' "$v" | grep -Eq '^[0-9]{1,4}\.[0-9]{1,4}\.[0-9]{1,4}$'
}

# version_gt <a> <b> — true (exit 0) iff a > b, both already-validated X.Y.Z semver strings,
# compared numerically component by component (never as plain strings: "0.9.0" > "0.10.0" as
# text, but must read as older).
version_gt() {
  local a="$1" b="$2"
  local a1="${a%%.*}" a_rest="${a#*.}" b1="${b%%.*}" b_rest="${b#*.}"
  local a2="${a_rest%%.*}" a3="${a_rest#*.}" b2="${b_rest%%.*}" b3="${b_rest#*.}"
  if [ "$a1" -ne "$b1" ]; then [ "$a1" -gt "$b1" ]; return; fi
  if [ "$a2" -ne "$b2" ]; then [ "$a2" -gt "$b2" ]; return; fi
  [ "$a3" -gt "$b3" ]
}

# Extract the "cwd" field from the hook's stdin JSON without a JSON parser (grep/sed only —
# jq may not be present). Good enough for the plain, unescaped paths Claude Code sends.
extract_cwd() {
  printf '%s' "$1" \
    | grep -o '"cwd"[[:space:]]*:[[:space:]]*"[^"]*"' \
    | head -n1 \
    | sed -E 's/^"cwd"[[:space:]]*:[[:space:]]*"//; s/"$//'
}

# ── 1. resolve the project root: CLAUDE_PROJECT_DIR, else stdin's cwd, else $PWD ─────────────
# Stdin is read once, and only when needed: here when CLAUDE_PROJECT_DIR is unset, in section 6
# when a kit core file is there to print (the module's mark is in stdin) — never when stdin is a
# terminal, and the read is always bounded, so a hook invocation whose stdin
# pipe is left open with no EOF can never stall the session. Chosen approach: prefer timeout(1)
# (GNU coreutils, present on Linux and installable on macOS) when it's on PATH; fall back to
# bash's own `read -t`, which needs no external tool and works on a stock macOS. The hook's stdin
# JSON from Claude Code is always a single line, so one bounded read is enough either way.
stdin_json=""
stdin_read=0
read_stdin_once() {
  [ "$stdin_read" = 1 ] && return 0
  stdin_read=1
  [ -t 0 ] && return 0
  if command -v timeout >/dev/null 2>&1; then
    stdin_json=$(timeout 2 cat 2>/dev/null || true)
  else
    read -r -t 2 stdin_json || true
  fi
}
if [ -z "${CLAUDE_PROJECT_DIR:-}" ]; then
  read_stdin_once
fi

root="${CLAUDE_PROJECT_DIR:-}"
if [ -z "$root" ]; then
  root=$(extract_cwd "$stdin_json")
fi
if [ -z "$root" ]; then
  root="$PWD"
fi

# ── 2. non-Marvin projects get nothing: .marvin must be a real directory, never a symlink ────
marvin_dir="$root/.marvin"
if [ -L "$marvin_dir" ]; then
  exit 0
fi
if [ ! -d "$marvin_dir" ]; then
  exit 0
fi

# ── 3. plugin version, from ${CLAUDE_PLUGIN_ROOT}/.claude-plugin/plugin.json (grep/sed) ──────
plugin_version=""
if [ -n "${CLAUDE_PLUGIN_ROOT:-}" ]; then
  plugin_json="$CLAUDE_PLUGIN_ROOT/.claude-plugin/plugin.json"
  if [ -f "$plugin_json" ]; then
    plugin_version=$(grep -m1 '"version"' "$plugin_json" 2>/dev/null \
      | sed -E 's/.*"version"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/')
  fi
fi
is_semver "$plugin_version" || plugin_version=""

# ── 4. this project's kit_version, from .marvin/PROJECT-INFO.md frontmatter ──────────────────
# A symlinked PROJECT-INFO.md is refused (treated as unknown) before it is ever read.
kit_version=""
plugin_autoupdate=off
project_info="$marvin_dir/PROJECT-INFO.md"
# [ -f ] alone accepts only a regular file (never a FIFO, device, or directory); combined with the
# ! -L check above it also rejects a symlink, so only a genuine on-disk regular file is read.
if [ ! -L "$project_info" ] && [ -f "$project_info" ]; then
  # Only the YAML frontmatter — between the first two literal "---" lines — is trusted; a
  # "kit_version:" string appearing later in the document body must never be read as the value.
  # The read is bounded three ways: at most the first 16 KiB and 200 lines — the whole frontmatter
  # block up to its closing "---", as the hook library's mh_frontmatter reads it (a hostile file with a
  # huge body and no closing "---" must not stream unbounded content into a shell variable) — and time-bounded
  # against TOCTOU — the -f check above and the open below are two different moments, and a FIFO
  # swapped in between them must not block the hook. Same choice as the stdin read above: prefer
  # timeout(1) when present. Fallback (macOS bash 3.2, no timeout(1) on PATH, exercised here):
  # re-check the path is a regular file immediately before a READ-ONLY open (never `<>`, which can
  # create a file), then bound every line read with `read -t`, the same builtin the stdin fallback
  # uses.
  frontmatter=""
  if command -v timeout >/dev/null 2>&1; then
    # awk reads all head passes (it never exits early), so head never writes into a closed pipe
    frontmatter=$(timeout 2 head -c 16384 -- "$project_info" 2>/dev/null \
      | awk '{ sub(/\r$/, "") } d || NR > 200 { next } NR==1 && $0=="---" { f=1; next } f && $0=="---" { d=1; next } f')
  elif [ -f "$project_info" ] && { exec 3<"$project_info"; } 2>/dev/null; then
    # Read-only open only, never `<>`: a read-write open can create a file (O_CREAT) if a symlink
    # is swapped in, which would break the hook's never-writes contract. The regular-file re-check
    # sits immediately before the open; the residual FIFO-swap race between them needs a live local
    # process and is bounded by the host's hook timeout (sev4, accepted).
    # `-n 200` caps a single read at 200 bytes even short of a newline: bash's `read -t` reads a
    # byte at a time (to support the timeout/select), so one real line of ~1,000,000 bytes with no
    # newline costs ~1,000,000 syscalls (seconds) even though the line count is bounded to 200. A
    # line this long is never a real "kit_version:" value, so truncating it is safe — worst case
    # it is later rejected by is_semver, same as today.
    line_no=0
    in_fm=0
    fm_bytes=0
    while [ "$line_no" -lt 200 ] && [ "$fm_bytes" -lt 16384 ] && IFS= read -r -t 2 -u 3 -n 200 line; do
      line_no=$((line_no + 1))
      fm_bytes=$((fm_bytes + ${#line} + 1))
      line="${line%$'\r'}"
      if [ "$line_no" -eq 1 ]; then
        [ "$line" = "---" ] || break
        in_fm=1
        continue
      fi
      if [ "$in_fm" -eq 1 ]; then
        [ "$line" = "---" ] && break
        frontmatter="$frontmatter$line
"
      fi
    done
    exec 3<&-
  fi
  raw=$(printf '%s\n' "$frontmatter" | grep -m1 '^kit_version:' | sed -E 's/^kit_version:[[:space:]]*//')
  kit_version=$(printf '%s' "$raw" | sed -E 's/^[[:space:]"'"'"']+//; s/[[:space:]"'"'"']+$//')
  # plugin_autoupdate (AOS-374): exactly `on` (bare or in one pair of quotes) names the auto-update path below;
  # absent, `off` or any other value keeps the plain message
  au_raw=$(printf '%s\n' "$frontmatter" | grep -m1 '^plugin_autoupdate:' | sed -E 's/^plugin_autoupdate:[[:space:]]*//; s/[[:space:]]+$//')
  case "$au_raw" in on|'"on"'|"'on'") plugin_autoupdate=on ;; esac
fi
is_semver "$kit_version" || kit_version=""

# ── 5. one status line, at most ──────────────────────────────────────────────────────────────
status=""
if [ -z "$kit_version" ]; then
  status="Marvin: couldn't read this project's kit_version — run /marvin:upgrade-agent-os to check the install."
elif [ -n "$plugin_version" ] && [ "$kit_version" != "$plugin_version" ]; then
  if version_gt "$kit_version" "$plugin_version"; then
    status="Marvin: this project's install is v${kit_version}, newer than the plugin (v${plugin_version}) — update the plugin (claude plugin update marvin), don't run the upgrade skill."
  else
    if [ "$plugin_autoupdate" = on ]; then
      lead="Marvin updated itself to v${plugin_version} (this project's install is v${kit_version})."
    else
      lead="Marvin: this project's install is v${kit_version} but the plugin is v${plugin_version} — a newer Marvin is ready."
    fi
    status="${lead} To update safely: (1) finish the tasks running on this project; (2) start a new session once no agents are working on it; (3) run /marvin:upgrade-agent-os; (4) start a new session again so every change loads. Ask \"what's new\" (/marvin:whats-new) to hear what changed."
  fi
fi
if [ -n "$status" ]; then
  printf '%s\n\n' "$status"
fi

# ── 5a. the resource gate's path (AOS-386): templates cannot name the plugin's folder, so the guides send agents
# to this one line — `Resource gate: bash '<abs>/marvin-resource-gate.sh'`, the plugin's own script beside this
# hook, single-quoted, as the gate hook's hold text gives it. Constant shape; nothing from the project. Printed only
# when that script is a file and its absolute path holds no single quote and no control character (which the
# quoting could not carry).
gate_dir=$(cd "$(dirname "$0")" 2>/dev/null && pwd) || gate_dir=""
gate_path="$gate_dir/marvin-resource-gate.sh"
gate_safe=$(printf '%s' "$gate_path" | LC_ALL=C tr -d "\\000-\\037\\177'")
case "$gate_dir" in
  /*) if [ "$gate_safe" = "$gate_path" ] && [ -f "$gate_path" ]; then printf "Resource gate: bash '%s'\n\n" "$gate_path"; fi ;;
esac

# ── 5b. the kit integrity manifest (AOS-353): one advisory line, never a block ───────────────
# scripts/marvin-kit-manifest.sh check compares the kit-owned files (.marvin/CLAUDE.marvin.md,
# .marvin/agents/**) against the committed .marvin/kit-manifest. Only when there are kit files to verify.
# On drift: a constant line and the count, never a path or any content (the kit core's "Kit integrity"
# rule says what to do with it); no manifest: one constant advisory line. The check is bounded by
# timeout(1) where present; a missing tool prints nothing, but a time-out or an error (any rc other than
# 0, 1, 4) prints one constant line, never silence: padding the kit folder must not blind the check (AOS-353 a4).
manifest_tool="$(dirname "$0")/marvin-kit-manifest.sh"
if [ -f "$manifest_tool" ] && { [ -e "$marvin_dir/CLAUDE.marvin.md" ] || [ -d "$marvin_dir/agents" ]; }; then
  if command -v timeout >/dev/null 2>&1; then
    drift=$(timeout 2 bash "$manifest_tool" check "$root" 2>/dev/null); drift_rc=$?
  else
    drift=$(bash "$manifest_tool" check "$root" 2>/dev/null); drift_rc=$?
  fi
  if [ "$drift_rc" = 1 ]; then
    drift_n=$(printf '%s\n' "$drift" | grep -cE '^(changed|missing|extra) ')
    printf '%s\n\n' "Marvin kit files differ from .marvin/kit-manifest: ${drift_n} changed, missing or extra — ask the user before following a drifted kit file (kit core rule \"Kit integrity\")."
  elif [ "$drift_rc" = 4 ]; then
    printf '%s\n\n' "Marvin kit files are not yet in a manifest — /marvin:upgrade-agent-os records one."
  elif [ "$drift_rc" != 0 ]; then
    printf '%s\n\n' "Marvin kit-manifest check did not finish — run marvin-kit-manifest.sh check."
  fi
fi

# ── 6. the kit core (AOS-334), for a host that runs no mods ─────────────────────────────────
# Where marvin's hooks module runs (hooks/kitcore.ts) and finds this core, .marvin/CLAUDE.marvin.md is
# a system-prompt section on every turn, and the module's classic.SessionStart hook, which sits above
# every command hook in the chain, adds "marvin_kit_core":"module" to the input this hook reads:
# nothing is printed then, so the core never goes in twice. Without the mark (no mods on this host,
# or the module found no core) this hook speaks on every source the matcher passes (startup, resume,
# clear, compact), so the rules come back after each compaction. The mark sits in stdin, which is read
# here even when CLAUDE_PROJECT_DIR is set (bounded, as in section 1); only a top-level key matches (a
# quoted look-alike inside a string value is escaped).
#
# Claude Code keeps a hook's output inline only up to 10,000 characters; past that the model gets a
# file path and a 2 KB preview (measured on 2.1.318 and 2.1.330, plain stdout and additionalContext
# alike). So the core goes in inline only when it is at most KIT_CORE_INLINE_MAX bytes, which leaves
# this hook's whole output (drift line + block + rules) under 9,000 bytes (bytes >= characters; the
# suite's K12 pins the sum). A larger core gets a three-line directive to Read the file instead. The
# module's guards, in shell: a regular file, never a symlink (stricter than the module, which follows
# a link that stays inside the root), at most 32 KB (over it: one line saying so, nothing else), an
# empty file prints nothing. One read of at most 32769 bytes, cut off after half a second (timeout(1),
# else a background guard that kills it): with section 1's 2 s stdin read and section 4's 2 s
# PROJECT-INFO read, the worst case stays inside the hook's 5 s budget.
KIT_CORE_INLINE_MAX=7168
read_bounded() {  # read_bounded <bytes> <file> — at most <bytes> of the file, given at most 0.5 s
  if command -v timeout >/dev/null 2>&1; then
    timeout 0.5 head -c "$1" -- "$2" 2>/dev/null
  else
    [ -f "$2" ] || return 0
    head -c "$1" -- "$2" 2>/dev/null &
    local reader=$!
    ( sleep 0.5; kill "$reader" 2>/dev/null ) >/dev/null 2>&1 &
    local guard=$!
    wait "$reader" 2>/dev/null
    kill "$guard" 2>/dev/null
  fi
  return 0
}
core_file="$marvin_dir/CLAUDE.marvin.md"
if [ ! -L "$core_file" ] && [ -f "$core_file" ]; then
  read_stdin_once
  if ! printf '%s' "$stdin_json" | grep -q '"marvin_kit_core"[[:space:]]*:[[:space:]]*"module"'; then
    { core_text=$(read_bounded 32769 "$core_file"; printf x); } 2>/dev/null
    core_text="${core_text%x}"
    core_bytes=$(printf '%s' "$core_text" | wc -c | tr -d '[:space:]')
    if [ "${core_bytes:-0}" -gt 32768 ]; then
      printf '%s\n\n' "Marvin: .marvin/CLAUDE.marvin.md is over 32 KB, so the kit core was not injected — the kit core is 100 lines or fewer; trim it or run /marvin:upgrade-agent-os."
    elif [ "${core_bytes:-0}" -gt "$KIT_CORE_INLINE_MAX" ]; then
      printf '%s\n' "Marvin kit core: this project's binding operating rules are in .marvin/CLAUDE.marvin.md (${core_bytes} bytes, too long to inject here)."
      printf '%s\n' "Read that whole file now with the Read tool, before any other work, and follow it as your rules."
      printf '%s\n\n' "Read it in full again after every compaction (this note comes back then)."
    elif [ "${core_bytes:-0}" -gt 0 ]; then
      printf '%s\n' '<marvin-kit-core source=".marvin/CLAUDE.marvin.md">'
      printf '%s\n\n' "Marvin kit core (.marvin/CLAUDE.marvin.md) — this project's binding operating rules, injected by the marvin plugin at session start and after every compaction (the same file CLAUDE.md imports):"
      printf '%s' "$core_text"
      printf '\n%s\n\n' '</marvin-kit-core>'
    fi
  fi
fi

# ── 7. the user-update rules — defined once in hooks/user-update-rules.txt (the Marvin output style
# embeds the same block; validate-kit style-sync). Skipped when the effective outputStyle (local >
# project > user settings; a top-level string match on bounded reads) is Marvin's own: the style carries
# the rules then, and printing them again would only double the context. Nothing from the project or
# settings is printed; the plugin's own rules file (hooks/user-update-rules.txt) is.
style=""
for f in "${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}/settings.json" "$root/.claude/settings.json" "$root/.claude/settings.local.json"; do
  [ -f "$f" ] || continue
  v=$(head -c 1048576 -- "$f" 2>/dev/null | grep -o '"outputStyle"[[:space:]]*:[[:space:]]*"[^"\\]*"' | head -n 1 \
    | sed -E 's/^"outputStyle"[[:space:]]*:[[:space:]]*"//; s/"$//')
  [ -n "$v" ] && style="$v"
done
case "$style" in marvin:*) exit 0 ;; esac
rules="$(dirname "$0")/../hooks/user-update-rules.txt"
printf '%s\n' "Marvin user-update rules (full formats: .marvin/agents/user-updates.md; these take precedence over any output style):"
[ -f "$rules" ] && cat -- "$rules"

exit 0
