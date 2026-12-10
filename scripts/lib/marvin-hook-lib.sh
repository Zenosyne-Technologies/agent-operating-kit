#!/usr/bin/env bash
# marvin-hook-lib.sh — shared helpers for the marvin plugin's hook scripts (v0.38.0+, extended for AOS-222). Sourced, never run.
# Every helper is read-only and bounded, and fails SILENT: on any doubt it returns 1 with nothing usable
# printed, so the calling hook stays quiet instead of acting on a parse failure. bash 3.2 + POSIX awk
# (mawk-safe), no jq, no python. JSON always arrives on stdin, never through the environment (a 1 MiB
# message would overflow ARG_MAX).

MH_MAX_IN=1048576
MH_DEFAULT_WINDOW_K=1000 # model-profile.md: the orchestrator tier's window (1M) — validate-kit profile-window pins it

# mh_read_stdin — at most MH_MAX_IN bytes of hook stdin into MH_IN; rc 1 when empty or a terminal
mh_read_stdin() {
  MH_IN=""
  [ -t 0 ] && return 1
  MH_IN=$(head -c "$MH_MAX_IN" 2>/dev/null)
  [ -n "$MH_IN" ]
}

# The JSON walker: recursive descent over the whole document. mode=get prints the value at a dotted
# path (object keys and array indexes) — a string decoded to UTF-8, a scalar as its literal; rc 1 when
# the path is absent, holds a container, or the document is malformed. mode=members prints
# "key<TAB>value" per scalar member of the object at the path. A wanted string is decoded by streaming
# runs to stdout, never by growing an awk string, so a 1 MiB message costs one linear pass. The document
# is held in 4 KiB chunks: awk builds that call strlen() per substr() would go quadratic on one long string. Nesting
# deeper than 64 is refused. mode=each (mh_each) prints, for the array at the path, member <ekey> of each element
# object, each value NUL-terminated, in one pass; it stops at the first element without it, and after 64.
IFS= read -r -d '' MH_JSON_AWK <<'AWK' || true
function hx(h,   i, v, d) { v = 0; h = tolower(h)
  for (i = 1; i <= 4; i++) { d = index("0123456789abcdef", substr(h, i, 1)); if (!d) return -1; v = v * 16 + d - 1 }
  return v }
function u8(c) {
  if (c <= 0) return ""
  if (c < 128) return sprintf("%c", c)
  if (c < 2048) return sprintf("%c%c", 192 + int(c / 64), 128 + c % 64)
  if (c < 65536) return sprintf("%c%c%c", 224 + int(c / 4096), 128 + int(c / 64) % 64, 128 + c % 64)
  return sprintf("%c%c%c%c", 240 + int(c / 262144), 128 + int(c / 4096) % 64, 128 + int(c / 64) % 64, 128 + c % 64) }
function ch(p) { return substr(ck[int((p - 1) / CK) + 1], (p - 1) % CK + 1, 1) }
function sb(p, l,   r, t) { r = ""
  while (l > 0) { t = substr(ck[int((p - 1) / CK) + 1], (p - 1) % CK + 1, l); if (t == "") break; r = r t; p += length(t); l -= length(t) }
  return r }
function emit(p, l,   t) {
  while (l > 0) { t = substr(ck[int((p - 1) / CK) + 1], (p - 1) % CK + 1, l); if (t == "") break; printf "%s", t; p += length(t); l -= length(t) } }
function fail() { exit 1 }
function ws() { while (pos <= n && index(" \t\r\n", ch(pos))) pos++ }
function esc(   c, a, b) {
  c = ch(pos + 1); pos += 2
  if (c == "n") return "\n"
  if (c == "t") return "\t"
  if (c == "r") return "\r"
  if (c == "b") return "\b"
  if (c == "f") return "\f"
  if (c != "u") return c
  a = hx(sb(pos, 4)); if (a < 0) fail(); pos += 4
  if (a >= 55296 && a <= 56319 && sb(pos, 2) == "\\u") {
    b = hx(sb(pos + 2, 4))
    if (b >= 56320 && b <= 57343) { pos += 6; a = 65536 + (a - 55296) * 1024 + (b - 56320) }
  }
  return u8(a) }
function skipstr(   c) { pos++
  while (pos <= n) { c = ch(pos)
    if (c == "\\") { pos += 2; continue }
    pos++; if (c == "\"") return }
  fail() }
function emitstr(   c, st) { pos++; st = pos
  while (pos <= n) { c = ch(pos)
    if (c == "\"") { emit(st, pos - st); pos++; return }
    if (c == "\\") { emit(st, pos - st); printf "%s", esc(); st = pos; continue }
    pos++ }
  fail() }
function keystr(   c, k) { pos++; k = ""
  while (pos <= n) { c = ch(pos)
    if (c == "\"") { pos++; return k }
    if (c == "\\") { k = k esc(); continue }
    k = k c; pos++; if (length(k) > 1024) fail() }
  fail() }
function scalar(   st) { st = pos
  while (pos <= n && !index(",}] \t\r\n", ch(pos))) pos++
  if (pos == st) fail()
  return sb(st, pos - st) }
function value(d, m,   c, v) {
  if (d > 64) fail()
  ws(); c = ch(pos)
  if (c == "{") { obj(d, m); return }
  if (c == "[") { arr(d, m); return }
  if (c == "\"") { if (m && d == np && mode == "get") { emitstr(); exit 0 } skipstr(); return }
  v = scalar(); if (m && d == np && mode == "get") { printf "%s", v; exit 0 } }
function member(k,   c) { ws(); c = ch(pos)
  if (c == "{" || c == "[") { value(np + 1, 0); return }
  printf "%s\t", k
  if (c == "\"") emitstr(); else printf "%s", scalar()
  printf "\n" }
function obj(d, m,   k, hit, c) { pos++; ws()
  if (ch(pos) == "}") { pos++; if (m && d == np) exit (mode == "members" ? 0 : 1); return }
  while (1) { ws(); if (ch(pos) != "\"") fail()
    k = keystr(); ws(); if (ch(pos) != ":") fail(); pos++
    hit = m && d < np && seg[d + 1] == k
    if (m && d == np && mode == "members") member(k); else value(d + 1, hit)
    ws(); c = ch(pos); pos++
    if (c == "}") { if (m && d == np) exit (mode == "members" ? 0 : 1); return }
    if (c != ",") fail() } }
function eobj(d,   k, c, got) { pos++; ws(); got = 0   # mode=each: one element object, its <ekey> printed
  if (ch(pos) == "}") { pos++; return 0 }
  while (1) { ws(); if (ch(pos) != "\"") fail()
    k = keystr(); ws(); if (ch(pos) != ":") fail(); pos++; ws(); c = ch(pos)
    if (!got && k == ekey && c != "{" && c != "[") { got = 1; if (c == "\"") emitstr(); else printf "%s", scalar(); printf "%c", 0 }
    else value(d + 1, 0)
    ws(); c = ch(pos); pos++
    if (c == "}") return got
    if (c != ",") fail() } }
function arr(d, m,   i, c) { pos++; ws()
  if (m && d == np && mode == "each") {
    for (i = 0; i < 64 && ch(pos) == "{" && eobj(d + 1); i++) { ws(); c = ch(pos); pos++; if (c != ",") exit 0; ws() }
    exit 0 }
  if (ch(pos) == "]") { pos++; if (m && d == np) exit 1; return }
  i = 0
  while (1) { value(d + 1, m && d < np && seg[d + 1] == i ""); i++
    ws(); c = ch(pos); pos++
    if (c == "]") { if (m && d == np) exit 1; return }
    if (c != ",") fail() } }
BEGIN { CK = 4096 }
{ buf = buf $0 "\n"
  while (length(buf) >= CK) { ck[++nck] = substr(buf, 1, CK); buf = substr(buf, CK + 1) } }
END { if (buf != "") ck[++nck] = buf
  n = nck ? (nck - 1) * CK + length(ck[nck]) : 0; pos = 1; np = split(path, seg, "."); value(0, 1); exit 1 }
AWK

mh_json() { LC_ALL=C awk -v mode="$1" -v path="$2" "$MH_JSON_AWK"; }
mh_get()  { mh_json get "$1"; }
# mh_each <array path> <key> — that key's value from each element of the array, NUL-terminated, one parse (AOS-439:
# a MultiEdit's edits.<i>.new_string, which mh_get would re-parse once per edit). rc 0 also when the path is absent.
mh_each() { LC_ALL=C awk -v mode=each -v path="$1" -v ekey="$2" "$MH_JSON_AWK"; return 0; }

# agent_id marks a sub-agent call; the host emits it before hook_event_name, so only that prefix is
# searched — an agent_id key inside a later tool_input/tool_response must not silence the main thread.
mh_is_subagent_call() {
  local pre=${MH_IN%%\"hook_event_name\"*}
  case "$pre" in
    *\"agent_id\"*) return 0 ;;
  esac
  return 1
}

mh_root() {
  local r="${CLAUDE_PROJECT_DIR:-}"
  [ -n "$r" ] || r=$(printf '%s' "$MH_IN" | mh_get cwd) || r=""
  [ -n "$r" ] || r="$PWD"
  printf '%s' "$r"
}
mh_is_marvin() { [ ! -L "$1/.marvin" ] && [ -d "$1/.marvin" ]; }
# mh_proot — the Marvin project root for a hook that must not fail open, nor let a sub-agent move the root
# (C-D11): the main checkout, i.e. the parent of `git rev-parse --git-common-dir`, so a CLAUDE_PROJECT_DIR that
# is a subdirectory or a linked worktree never becomes the root. From CLAUDE_PROJECT_DIR, then the input's cwd,
# then $PWD (each when it is an existing absolute directory, a drive-letter one through mh_path): the main
# checkout when it is a Marvin root; else
# (no git, or a main checkout without .marvin) the nearest ancestor holding .marvin — CLAUDE_PROJECT_DIR itself
# first. Prints mh_root's answer when none is (the caller's mh_is_marvin then stays silent). Used by the persona
# scope only; mh_root is unchanged.
# mh_proot all (C-D12) — every candidate root of the first usable base, one per line, the git one first: the
# main checkout and EVERY ancestor holding .marvin (a re-pointed git common dir cannot hide the real project;
# the caller applies the stricter setting of them all).
mh_proot() {
  local r="${CLAUDE_PROJECT_DIR:-}" b c g all="${1:-}" out="" nl=$'\n'
  for b in "$r" "$(printf '%s' "${MH_IN:-}" | mh_get cwd 2>/dev/null)" "$PWD"; do
    case "$b" in [A-Za-z]:|[A-Za-z]:[\\/]*) b=$(mh_path "$b") ;; esac   # a Windows spelling (AOS-428)
    case "$b" in /*) [ -d "$b" ] || continue ;; *) continue ;; esac
    g=$(cd "$b" 2>/dev/null && unset GIT_DIR GIT_WORK_TREE GIT_COMMON_DIR && c=$(git rev-parse --git-common-dir 2>/dev/null) \
      && [ -n "$c" ] && cd "$c" 2>/dev/null && pwd -P) && case "$g" in */.git) g=${g%/.git}; mh_is_marvin "$g" && { [ -n "$all" ] || { printf '%s' "$g"; return 0; }; out="$g$nl"; } ;; esac
    c=$b
    while [ -n "$c" ]; do mh_is_marvin "$c" && { [ -n "$all" ] || { printf '%s' "$c"; return 0; }; out="$out$c$nl"; }; c=${c%/*}; done
    [ -n "$out" ] && { printf '%s' "$out"; return 0; }
  done
  mh_root
}

# mh_frontmatter <root> — the lines between PROJECT-INFO.md's opening `---` and its closing one: the whole block,
# bounded at MH_FM_LINES lines and MH_FM_BYTES bytes. awk reads every byte head passes (it never exits early), so
# head never meets a closed pipe: SIGPIPE-safe under pipefail and under an ignored SIGPIPE alike.
MH_FM_LINES=200; MH_FM_BYTES=16384
mh_frontmatter() {
  local pi="$1/.marvin/PROJECT-INFO.md"
  [ ! -L "$pi" ] && [ -f "$pi" ] || return 1
  head -c "$MH_FM_BYTES" -- "$pi" 2>/dev/null | awk -v max="$MH_FM_LINES" '{ sub(/\r$/, "") }
    d || NR > max { next } NR == 1 && $0 == "---" { f = 1; next } f && $0 == "---" { d = 1; next } f'
}
mh_fm_value() {
  printf '%s\n' "$1" | sed -nE "s/^$2:[[:space:]]*//p" | head -n 1 \
    | sed -E 's/(^|[[:space:]]+)#.*$//' \
    | sed -E 's/^[[:space:]"'"'"']+//; s/[[:space:]"'"'"']+$//'
}

# Context size (in thousands) per MESSAGE. MH_SIZES_AWK reads assistant lines that carry an UNESCAPED
# "usage":{ (usage text quoted inside a tool result is escaped, so never counts) and prints one size per
# message, in order; the counters are matched only in the text from the LAST "usage":{ on, so a tool_use
# input holding an input_tokens key earlier on the line is ignored. One size per "id":"msg_…" (last line
# wins); a line without a message id is its own message. mh_sizes keeps the last two of the 400-line tail;
# mh_since_compact runs the same program over the text after the last compaction.
IFS= read -r -d '' MH_SIZES_AWK <<'AWK' || true
{
  key = "L" NR
  if (match($0, /"id":"msg_[^"]*"/)) key = substr($0, RSTART, RLENGTH)
  rest = $0; pos = 0
  while ((i = index(rest, "\"usage\":{")) > 0) { pos += i; rest = substr(rest, i + 1) }
  u = substr($0, pos)
  n = 0
  if (match(u, /"input_tokens":[0-9]+/))                { n += substr(u, RSTART + 15, RLENGTH - 15) }
  if (match(u, /"cache_read_input_tokens":[0-9]+/))     { n += substr(u, RSTART + 26, RLENGTH - 26) }
  if (match(u, /"cache_creation_input_tokens":[0-9]+/)) { n += substr(u, RSTART + 30, RLENGTH - 30) }
  if (!(key in val)) order[++cnt] = key
  val[key] = int(n / 1000)
}
END { for (j = 1; j <= cnt; j++) print val[order[j]] }
AWK
mh_sizes() {
  [ -n "${1:-}" ] && [ -f "$1" ] || return 1
  tail -c 8000000 -- "$1" 2>/dev/null | tail -n 400 \
  | grep '"type":"assistant"' | grep '"usage":{' \
  | awk "$MH_SIZES_AWK" | tail -n 2
}

# A compaction is one main-thread transcript line holding the literal system/compact_boundary pair (a
# sub-agent's carries "isSidechain":true; quoted inside a tool result the quotes are escaped, so no match).
MH_COMPACT_PAT='"type":"system","subtype":"compact_boundary"'
# mh_compactions <transcript> — the number of compactions in the WHOLE file (not the 400-line tail); rc 1
# when the file is unreadable.
mh_compactions() {
  [ -n "${1:-}" ] && [ -f "$1" ] && [ -r "$1" ] || return 1
  LC_ALL=C grep -F -- "$MH_COMPACT_PAT" "$1" 2>/dev/null | LC_ALL=C grep -vc '"isSidechain":true'
  return 0
}
# mh_since_compact <transcript> — "<n> <k>": the messages after the LAST compaction and the context size (k)
# of the first of them, sized exactly as mh_sizes does; nothing when there is no compaction or no message
# after it. rc 1 only when the file is unreadable. Only the first 400 lines / 8 MB after that compaction are
# read (mh_sizes' caps, applied from the front), so n saturates at the window's message count — callers
# need n exact only up to a few — and the cost stays flat however long the session runs afterwards.
mh_since_compact() {
  [ -n "${1:-}" ] && [ -f "$1" ] && [ -r "$1" ] || return 1
  local ln
  ln=$(LC_ALL=C grep -nF -- "$MH_COMPACT_PAT" "$1" 2>/dev/null | LC_ALL=C grep -v '"isSidechain":true' | tail -n 1 | cut -d: -f1)
  [ -n "$ln" ] || return 0
  tail -n "+$((ln + 1))" -- "$1" 2>/dev/null | head -n 400 | head -c 8000000 \
  | LC_ALL=C grep '"type":"assistant"' | LC_ALL=C grep '"usage":{' \
  | awk "$MH_SIZES_AWK" | awk 'NR == 1 { f = $0 } END { if (NR) print NR, f }'
  return 0
}

# mh_ug_ids <text> — the update gate's U1–U5 check (user-updates.md), shared by marvin-update-gate.sh and the
# digest hook: prints the failed ids one per line, nothing when the text passes. rc 0. The awk program is the
# gate's own, moved here verbatim (MH_UG_AWK).
# Byte-level (LC_ALL=C): ✅ \342\234\205 · ❌ \342\235\214 · ⚠ \342\232\240 · ⏳ \342\217\263 · ⏭ \342\217\255.
# "Pictographic" = U+1F000–1FAFF (\360\237[\200-\253]) or U+2600–27BF, U+2B00–2BFF (\342[\230-\236\254-\257]).
IFS= read -r -d '' MH_UG_AWK <<'AWK' || true
function lb(s,   i, k, p) {  # bold labels written with the colon inside (**What:**) -> **What**
  split("What|Impact|Cause|Fix|Needs you?", k, "|")
  for (i = 1; i <= 5; i++) while ((p = index(s, "**" k[i] ":**")) > 0) s = substr(s, 1, p - 1) "**" k[i] "**" substr(s, p + length(k[i]) + 5)
  return s }
function pt(s,   x, p) {  # a table row -> its first cell as a bold point token ("" if no point); other lines are label-normalised
  if (s !~ /^[ \t]*(>[ \t]*)?\|/) return lb(s)
  x = s; sub(/^[ \t]*(>[ \t]*)?\|/, "", x); p = index(x, "|"); if (p) x = substr(x, 1, p - 1)
  gsub(/\*\*/, "", x); sub(/^[ \t]+/, "", x); sub(/[ \t]+$/, "", x); sub(/:$/, "", x); sub(/[ \t]+$/, "", x)
  if (x == "What" || x == "Impact" || x == "Cause" || x == "Fix" || x == "Needs you?") return "**" x "**"
  return "" }  # (English labels only feed the order check; the point count is ispoint)
function hasall(c) { return index(c, "**What**") && index(c, "**Impact**") && index(c, "**Cause**") && index(c, "**Fix**") && index(c, "**Needs you?**") }
function ispoint(s, nx,   x, y, p) {  # 1 if s is a point line (callers pass only ">" lines or table rows): a bold-led (bulleted) blockquote line, or a table row with a first cell
  if (s ~ /^[ \t]*(>[ \t]*)?\|/) {  # table row: first cell non-empty, not a separator row, not the header (the row above a separator)
    y = nx; if (sub(/^[ \t]*(>[ \t]*)?\|/, "", y) && y ~ /^[ \t]*:?-+:?[ \t]*(\|.*)?$/) return 0
    x = s; sub(/^[ \t]*(>[ \t]*)?\|/, "", x); p = index(x, "|"); if (p) x = substr(x, 1, p - 1)
    gsub(/[ \t]/, "", x); return x != "" && x !~ /^:?-+:?$/ }
  x = s; sub(/^[ \t]*>[ \t]*/, "", x); sub(/^[-*][ \t]+/, "", x)
  return x ~ /^\*\*[^*]+\*\*/ }
function inorder(c,   k, p, q, r) {
  split("**What**|**Impact**|**Cause**|**Fix**|**Needs you?**", k, "|"); p = 0
  for (q = 1; q <= 5; q++) { r = index(substr(c, p + 1), k[q]); if (!r) return 0; p += r }
  return 1 }
{ l = $0; sub(/\r$/, "", l)
  if (l ~ /^[ \t]*(```|~~~)/) { fence = !fence; next }
  if (fence) next
  gsub(/`[^`]*`/, "", l)
  L[++n] = l }
END {
  ck = "\342\234\205"; cx = "\342\235\214"; wn = "\342\232\240"; hg = "\342\217\263"; sk = "\342\217\255"
  qm = "\342\235\223"; TQ = "^" qm " [0-9]+ [^ ].* \342\200\224 [^ ].*$"  # the questions tail line: "❓ <N> <words> — <words>"
  for (i = 1; i <= n; i++) { l = L[i]
    if (l ~ TQ) { tl = i; sub("^" qm, "", l) }
    if (tolower(l) ~ /<details/) u1 = 1
    t = l; gsub(ck, "", t); gsub(cx, "", t); gsub(wn, "", t)
    if (t ~ /\360\237[\200-\253]/ || t ~ /\342[\230-\236\254-\257]/) u2 = 1
    if (l ~ /^[ \t]*>[ \t]*\*\*[ \t]*(\342\232\240|\342\235\214)/) {
      c = ""; cnt = 0
      for (j = i + 1; j <= n && L[j] ~ /^[ \t]*>/; j++) { c = c "\n" pt(L[j]); cnt += ispoint(L[j], L[j + 1]) }
      if (!cnt) { while (j <= n && L[j] ~ /^[ \t]*$/) j++
        for (; j <= n && L[j] ~ /^[ \t]*(>[ \t]*)?\|/; j++) { c = c "\n" pt(L[j]); cnt += ispoint(L[j], L[j + 1]) } }
      if (cnt < 5 || (hasall(c) && !inorder(c))) u3 = 1
      st = i }
    if (l ~ /^[ \t]*\|/ && (index(l, ck) || index(l, cx) || index(l, wn) || index(l, hg) || index(l, sk))) st = i
    if (l ~ /^[ \t]*(\*\*[^*]+\*\*:?|#+[ \t]+[^ \t].*)[ \t:]*$/) tl = i }
  if (u1) print "U1"
  if (u2) print "U2"
  if (u3) print "U3"
  if (st && tl <= st) print "U4" }
AWK
# U5 "long prose" (v0.52.0, AOS-437) follows U1–U4: three or more lines from mh_prose_long (two tripped 19.7% of
# final replies in the AOS-438 calibration, three 13.6%), or any from mh_prose_long_para. mh_ug_ids reads no setting — callers filter U5 (update_gate, plain_language).
# mh_ug_ids <text> nou5 — U1–U4 only: U5 is not computed at all (the Stop gate, which never acts on U5).
mh_ug_ids() {
  local l
  printf '%s\n' "${1:-}" | LC_ALL=C awk "$MH_UG_AWK"
  [ "${2:-}" = nou5 ] && return 0
  l=$(mh_prose_long "${1:-}")
  case "$l" in *$'\n'*$'\n'*) echo U5 ;;
    *) [ -z "$(mh_prose_long_para "${1:-}")" ] || echo U5 ;; esac
  return 0
}

# The plain-language measure (plain-language.md; v0.52.0 design §3), shared by U5 and the prose lint.
# mh_prose_long <text> [limit] — one line per sentence over <limit> words (default 25), as "<line>\t<words>",
# <line> being the 1-based line of the sentence's first word in <text>.
# mh_prose_long_para <text> [max] — one line per paragraph with more than <max> sentences (default 5), as
# "<line>\t<sentences>" at the paragraph's first line. A limit that is not a positive integer means the default.
# Both print numbers only (never the text) and return 0 always. One LC_ALL=C POSIX awk pass (MH_PROSE_AWK):
#   skipped    — fenced code, inline code, table rows (a line led by `|`, in a callout too), URLs, headings;
#   callouts   — measured, after the `>` prefix, a list marker and a leading bold label (**What**) are stripped;
#   quotations — "…", “…”, „…“ and «…» within one line count as one word;
#   words      — whitespace tokens holding a letter, a digit or a non-ASCII byte (a lone `-` or `|` is none);
#   boundaries — a token ending in . ! ? 。 ！ ？ (closing ) ] " ' * _ may follow); a blank line, a fence, a
#                heading or a table row; the start of a list item or of a callout line. A plain line break is
#                NOT one: hard-wrapped prose stays one sentence. All but the first also end a paragraph.
#   no-space scripts — a sentence over 60 characters with fewer than 3 spaces (CJK, Thai) is skipped: neither
#                measured nor counted in its paragraph. 。！？ end a sentence anywhere in a token (no space follows
#                them in Japanese or Chinese). A trailing CR is stripped from every line.
#   YAML header — a `---` block opening on line 1 is skipped through its closing `---`; when it never closes,
#                every line after line 1 is measured as usual (the header is buffered and replayed at the end).
#   URLs end before a trailing ) ] . , ; : ! ? so a sentence ending in a link keeps its full stop.
#   long lines — a line over 4096 bytes is not measured (it ends the paragraph, like a table row): the measure is
#                advice, and the cap bounds the work per line. Each per-line step is also linear (AOS-437
#                security fix): URLs (us) and the curly quotations (qs) are stripped by index scans, not by a
#                regex that rescans to the line end from each start; a lone lead byte inside a curly quotation
#                (invalid UTF-8) no longer stops it closing.
IFS= read -r -d '' MH_PROSE_AWK <<'AWK' || true
function cc(t,   n) { n = length(t); return n - gsub(/[\200-\277]/, "", t) }  # UTF-8 characters in t
function fs() {  # end the sentence
  if (sw && !(sc > 60 && sw < 4)) { pc++; if (mode == "long" && sw > lim) print sl "\t" sw }
  sw = 0; sc = 0 }
function fp() {  # end the paragraph
  fs(); if (mode == "para" && pc > lim) print pl "\t" pc
  pc = 0; pl = 0 }
function us(l,   n, C, out, st, i, s, e, x) {  # strip URLs (scheme://tail) in one pass, same matches as the regex
  n = split(l, C, ""); out = ""; st = 1   # scheme [A-Za-z][A-Za-z0-9+.-]*; the tail stops at ] space tab ( ) < >
  for (i = 1; i <= n - 2; i++) {          # and drops a trailing . , ; : ! ?
    if (C[i] != ":" || C[i + 1] != "/" || C[i + 2] != "/") continue
    s = i; while (s > st && index(USCH, C[s - 1])) s--
    while (s < i && !index(UAL, C[s])) s++
    if (s == i) { i += 2; continue }
    e = i + 3; x = 0
    while (e <= n && !index(USTOP, C[e])) { if (!index(UPUN, C[e])) x = e; e++ }
    if (!x) { i += 2; continue }
    out = out substr(l, st, s - st); st = x + 1; i = x }
  return out substr(l, st) }
function qs(l, o, c1, c2,   out, p, a, b, r) {  # each o…closer span (closer c1, or c2 when given, the first after o) → Q
  out = ""
  while ((p = index(l, o))) {
    r = substr(l, p + length(o)); a = index(r, c1); b = (c2 == "") ? 0 : index(r, c2)
    if (!a || (b && b < a)) a = b
    if (!a) break
    out = out substr(l, 1, p - 1) "Q"; l = substr(r, a + length(c1)) }
  return out l }
function tok(t,   e, j) {  # one whitespace token
  if (t ~ /[A-Za-z0-9\200-\377]/) {
    if (!sw) sl = LN
    if (!pl) pl = LN
    sw++; if (sw < 4) sc += cc(t) + (sw > 1) }
  for (j = length(t); j > 0 && index("])\"'*_", substr(t, j, 1)); j--) ; e = substr(t, 1, j)
  if (e ~ /[.!?]$/) fs()
  else if (e ~ /(\343\200\202|\357\274\201|\357\274\237)$/) fs() }
function line(l,   i, n, T) {  # one text line (line number in LN)
  if (l ~ /^[ \t]*(```|~~~)/) { fp(); fence = !fence; return }
  if (fence) return
  if (length(l) > 4096) { fp(); return }
  if (l ~ /^[ \t]*$/ || l ~ /^[ \t]*(#+([ \t]|$)|\|)/) { fp(); return }
  if (l ~ /^[ \t]*>/) { fp(); sub(/^[ \t]*(>[ \t]*)+/, "", l)
    if (l ~ /^\|/) return
    sub(/^([-*+]|[0-9]+[.)])[ \t]+/, "", l)
    sub(/^\*\*[^*]+\*\*:?[ \t]*/, "", l) }
  else if (l ~ /^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/) { fp()
    sub(/^[ \t]*([-*+]|[0-9]+[.)])[ \t]+/, "", l) }
  if (index(l, "`")) gsub(/`[^`]*`/, "", l)
  if (index(l, "://")) l = us(l)
  if (index(l, "\342\200\236")) l = qs(l, "\342\200\236", "\342\200\234", "\342\200\235")
  if (index(l, "\342\200\234")) l = qs(l, "\342\200\234", "\342\200\235", "")
  if (index(l, "\302\253")) l = qs(l, "\302\253", "\302\273", "")
  if (index(l, "\"")) gsub(/"[^"]*"/, "Q", l)
  if (l ~ /\343\200\202|\357\274\201|\357\274\237/) gsub(/\343\200\202|\357\274\201|\357\274\237/, "& ", l)
  n = split(l, T)
  for (i = 1; i <= n; i++) tok(T[i]) }
BEGIN { if (lim !~ /^[0-9]+$/ || lim + 0 < 1) lim = (mode == "para") ? 5 : 25
  lim += 0; UAL = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz"; USCH = UAL "0123456789+.-"
  USTOP = "] \t()<>"; UPUN = ".,;:!?" }
{ l = $0; LN = NR
  sub(/\r$/, "", l)
  if (NR == 1 && l == "---") { yh = 1; next }
  if (yh) { if (l == "---") { yh = 0; split("", H) } else H[NR] = l; next }
  line(l) }
END { if (yh) for (LN = 2; LN <= NR; LN++) line(H[LN])
  fp() }
AWK
mh_prose_long()      { printf '%s\n' "${1:-}" | LC_ALL=C awk -v mode=long -v lim="${2:-}" "$MH_PROSE_AWK"; return 0; }
mh_prose_long_para() { printf '%s\n' "${1:-}" | LC_ALL=C awk -v mode=para -v lim="${2:-}" "$MH_PROSE_AWK"; return 0; }

# mh_plain_on <frontmatter> — rc 0 unless `plain_language` resolves to `off` (absent, empty, `ste` or an unknown
# value = on; case-insensitive, via mh_mode in a subshell so the caller's MH_MODE globals are untouched). Prints nothing.
mh_plain_on() { [ "$(mh_mode "${1:-}" plain_language "ste off" ste)" != off ]; }

# mh_prompt_stats <transcript> — "<typed> <since> <compactions>" from one read of the file: fixed-string greps
# keep the user and compact-boundary lines and drop every line with a tool_result block (never an input, and
# the usual huge line), a grep -o lifts out only the tokens the rule reads (MH_PS_TOKENS, tagged with their
# line number), and one LC_ALL=C awk (MH_PS_AWK) folds them per line — it never holds a whole transcript line.
#   compactions — main-thread compact boundaries;
#   since       — user-role inputs after the last of them (all of them when there is none): a main-thread
#                 "type":"user" line that is not meta or a compact summary, holds no tool_result block, and
#                 has no text led by <command-name>, <local-command-stdout>, <local-command-stderr> or
#                 [Request interrupted;
#   typed       — those inputs the user typed (ruling R6): turnOrigin "human" (else origin.kind "human"; with
#                 neither, a content not led by <task-notification>, <system-reminder> or "Another Claude
#                 session"), and no text block led by <bash-input>, <bash-stdout> or <bash-stderr>.
# A line's type is its FIRST "type":"…" token: real transcripts put the top-level type before message, so
# raw JSON in an assistant's tool input never passes as a prompt or a boundary. rc 1 when unreadable.
MH_PS_TOKENS='"(type|turnOrigin)":"[^"]*"|'"$MH_COMPACT_PAT"'|"(isSidechain|isMeta|isCompactSummary)":true|"origin":\{"kind":"[^"]*"|"(content|text)":(\[\{"type":"text","text":)?"(<command-name>|<local-command-std(out|err)>|\[Request interrupted|<bash-(input|stdout|stderr)>|<task-notification>|<system-reminder>|Another Claude session)'
IFS= read -r -d '' MH_PS_AWK <<'AWK' || true
function flush() {
  if (ln == "" || side) return
  if (ft == cpat) { nc++; since = 0; return }
  if (ft != "\"type\":\"user\"" || meta || summ || nonp) return
  since++
  if (bash) return
  if (hto) { if (to == "human") n++; return }
  if (hok) { if (ok == "human") n++; return }
  if (!lsyn) n++ }
{ i = index($0, ":"); l = substr($0, 1, i - 1); t = substr($0, i + 1)
  if (l != ln) { flush(); ln = l; ft = to = ok = ""; side = meta = summ = nonp = bash = lsyn = hto = hok = 0 } }
t == "\"isSidechain\":true" { side = 1; next }
t == "\"isMeta\":true" { meta = 1; next }
t == "\"isCompactSummary\":true" { summ = 1; next }
t == cpat { if (ft == "") ft = t; next }
substr(t, 1, 8) == "\"type\":\"" { if (ft == "") ft = t; next }
substr(t, 1, 14) == "\"turnOrigin\":\"" { if (!hto) { hto = 1; to = substr(t, 15, length(t) - 15) }; next }
substr(t, 1, 18) == "\"origin\":{\"kind\":\"" { if (!hok) { hok = 1; ok = substr(t, 19, length(t) - 19) }; next }
{ if (substr(t, 1, 11) == "\"content\":\"") m = substr(t, 12); else if (substr(t, 1, 10) == "\"content\":") m = substr(t, 35); else m = substr(t, 9)
  if (m == "<command-name>" || m == "<local-command-stdout>" || m == "<local-command-stderr>" || m == "[Request interrupted") nonp = 1
  else if (substr(m, 1, 6) == "<bash-") bash = 1
  else if (substr(t, 1, 10) == "\"content\":") lsyn = 1 }
END { flush(); print n + 0, since + 0, nc + 0 }
AWK
mh_prompt_stats() {
  [ -n "${1:-}" ] && [ -f "$1" ] && [ -r "$1" ] || return 1
  LC_ALL=C grep -aF -e '"type":"user"' -e '"subtype":"compact_boundary"' -- "$1" 2>/dev/null \
  | LC_ALL=C grep -avF -- '"type":"tool_result"' 2>/dev/null \
  | LC_ALL=C grep -anoE -- "$MH_PS_TOKENS" 2>/dev/null \
  | LC_ALL=C awk -v cpat="$MH_COMPACT_PAT" "$MH_PS_AWK"
  return 0
}

# mh_prompt_typed — rc 0 when the hook input's own prompt (MH_IN) is one the user typed, by mh_prompt_stats'
# rule: a turnOrigin (else origin.kind) other than human is synthetic; so is a prompt led by <bash-input>,
# <bash-stdout>, <bash-stderr>, <task-notification> or "Another Claude session", or made of nothing but
# <system-reminder> blocks (typed text after them is typed). No prompt at all is typed. Prints nothing.
mh_prompt_typed() {
  local o p
  o=$(printf '%s' "$MH_IN" | mh_get turnOrigin) || o=$(printf '%s' "$MH_IN" | mh_get origin.kind) || o=""
  [ -z "$o" ] || [ "$o" = human ] || return 1
  p=$(printf '%s' "$MH_IN" | mh_get prompt 2>/dev/null) || p=""
  printf '%s' "$p" | LC_ALL=C awk '
    { s = s (NR > 1 ? "\n" : "") $0 }
    END { for (;;) { sub(/^[ \t\r\n]+/, "", s)
            if (substr(s, 1, 17) != "<system-reminder>") break
            r = 1; e = index(s, "</system-reminder>"); if (!e) { s = ""; break }
            s = substr(s, e + 18) }
          if (r && s == "") exit 1
          if (s ~ /^<(bash-input|bash-stdout|bash-stderr|task-notification)>/ || index(s, "Another Claude session") == 1) exit 1
          exit 0 }'
}

# mh_last_text <transcript> — the last main-thread assistant text block, decoded. Up to five candidate
# lines are tried from the end, since a tool_use input may itself hold an unescaped "type":"text".
mh_last_text() {
  [ -n "${1:-}" ] && [ ! -L "$1" ] && [ -f "$1" ] || return 1
  local cands j line i t out
  cands=$(tail -c 8000000 -- "$1" 2>/dev/null | tail -n 400 | grep '"type":"assistant"' \
    | grep -v '"isSidechain":true' | grep '"type":"text"' | tail -n 5)
  [ -n "$cands" ] || return 1
  j=$(printf '%s\n' "$cands" | wc -l | tr -d ' ')
  while [ "$j" -ge 1 ]; do
    line=$(printf '%s\n' "$cands" | sed -n "${j}p"); out=""; i=0
    if [ "$(printf '%s' "$line" | mh_get type)" = assistant ]; then
      while [ "$i" -lt 16 ]; do
        t=$(printf '%s' "$line" | mh_get "message.content.$i.type") || break
        [ "$t" = text ] && { out=$(printf '%s' "$line" | mh_get "message.content.$i.text") || out=""; }
        i=$((i + 1))
      done
    fi
    [ -n "$out" ] && { printf '%s' "$out"; return 0; }
    j=$((j - 1))
  done
  return 1
}

# mh_first_user_text <transcript> — the first user message (a sub-agent's brief), first 256 KiB only
mh_first_user_text() {
  [ -n "${1:-}" ] && [ ! -L "$1" ] && [ -f "$1" ] || return 1
  local line
  line=$(head -c 262144 -- "$1" 2>/dev/null | grep -m 1 '"type":"user"') || return 1
  printf '%s' "$line" | mh_get message.content && return 0
  printf '%s' "$line" | mh_get message.content.0.text
}

# mh_budget_init <frontmatter> — the absolute budgets (AOS-187) and the context ladder's window and scale.
# Window precedence: context_window_ktokens > CLAUDE_CODE_AUTO_COMPACT_WINDOW (100000–1000000) >
# CLAUDE_CODE_DISABLE_1M_CONTEXT=1 (200k) > MH_DEFAULT_WINDOW_K. CLAUDE_AUTOCOMPACT_PCT_OVERRIDE (1–100)
# scales every ladder step. Hooks inherit both the shell environment and settings env (spec H16).
mh_budget_init() {
  local fm="$1" s h w e
  MH_SOFT=400; MH_HARD=700
  s=$(mh_fm_value "$fm" session_soft_ktokens)
  printf '%s' "$s" | grep -Eq '^[0-9]{1,5}$' || s=
  h=$(mh_fm_value "$fm" session_hard_ktokens)
  printf '%s' "$h" | grep -Eq '^[0-9]{1,5}$' || h=
  s=${s:-400}; h=${h:-700}
  if [ "$((10#$s))" -gt 0 ] && [ "$((10#$s))" -lt "$((10#$h))" ]; then MH_SOFT=$((10#$s)); MH_HARD=$((10#$h)); fi
  MH_WIN=$MH_DEFAULT_WINDOW_K
  w=$(mh_fm_value "$fm" context_window_ktokens)
  printf '%s' "$w" | grep -Eq '^[0-9]{1,5}$' || w=
  e="${CLAUDE_CODE_AUTO_COMPACT_WINDOW:-}"
  if [ -n "$w" ] && [ "$((10#$w))" -gt 0 ]; then MH_WIN=$((10#$w))
  elif printf '%s' "$e" | grep -Eq '^[0-9]{6,7}$' && [ "$e" -ge 100000 ] && [ "$e" -le 1000000 ]; then MH_WIN=$((e / 1000))
  elif [ "${CLAUDE_CODE_DISABLE_1M_CONTEXT:-}" = 1 ]; then MH_WIN=200
  fi
  MH_SCALE=100
  e="${CLAUDE_AUTOCOMPACT_PCT_OVERRIDE:-}"
  if printf '%s' "$e" | grep -Eq '^[0-9]{1,3}$' && [ "$e" -ge 1 ] && [ "$e" -le 100 ]; then MH_SCALE=$e; fi
}
# mh_fleet_init <frontmatter> — the fleet-mode settings: MH_FLEET_MAX_CHILDREN (1–9, default 3),
# MH_FLEET_MAX_COMPACTIONS (0–9, default 3), MH_FLEET_RESTART_PCT (1–99, default 33). An invalid value
# falls back to its default.
mh_fleet_init() {
  local fm="$1" c m p
  MH_FLEET_MAX_CHILDREN=3; MH_FLEET_MAX_COMPACTIONS=3; MH_FLEET_RESTART_PCT=33
  c=$(mh_fm_value "$fm" fleet_max_children)
  printf '%s' "$c" | grep -Eq '^[0-9]{1,2}$' || c=
  m=$(mh_fm_value "$fm" fleet_max_compactions)
  printf '%s' "$m" | grep -Eq '^[0-9]{1,2}$' || m=
  p=$(mh_fm_value "$fm" fleet_restart_max_pct)
  printf '%s' "$p" | grep -Eq '^[0-9]{1,3}$' || p=
  if [ -n "$c" ] && [ "$((10#$c))" -ge 1 ] && [ "$((10#$c))" -le 9 ]; then MH_FLEET_MAX_CHILDREN=$((10#$c)); fi
  if [ -n "$m" ] && [ "$((10#$m))" -le 9 ]; then MH_FLEET_MAX_COMPACTIONS=$((10#$m)); fi
  if [ -n "$p" ] && [ "$((10#$p))" -ge 1 ] && [ "$((10#$p))" -le 99 ]; then MH_FLEET_RESTART_PCT=$((10#$p)); fi
}
# mh_fleet_role <root> — prints child | master | nothing, and sets the globals MH_FLEET_ROLE (child | master |
# empty) and MH_FLEET_EPIC (child only, else empty); both are reset on every call. Call it in the main shell
# (`mh_fleet_role "$root" >/dev/null`) and read the variables — inside $( ) they are lost. The marker is
# <this worktree's private git dir>/marvin-fleet: lines role=child|master and epic=<KEY>. A role also sets
# MH_FLEET_MODE: `sub` when an exact `mode=sub` line exists (sub-sessions), else `fleet`; empty with no role. Never followed if a
# symlink; first 4 KiB only; read-only, silent, rc 0 always — a hook never blocks. Parsing is strict: `role=` and
# `epic=` must start the line, with no whitespace around the `=` (a hand-edited marker with either is no marker).
mh_fleet_role() {
  local root="$1" gd mk body role epic mode
  MH_FLEET_ROLE=; MH_FLEET_EPIC=; MH_FLEET_MODE=
  gd=$(git -C "$root" rev-parse --git-dir 2>/dev/null) || return 0
  [ -n "$gd" ] || return 0
  gd=$(mh_path "$gd")   # git on Windows gives a linked worktree's git dir as D:/a/...: never relative (AOS-227)
  case "$gd" in /*) ;; *) gd="$root/$gd" ;; esac
  mk="$gd/marvin-fleet"
  [ ! -L "$mk" ] && [ -f "$mk" ] || return 0
  body=$(head -c 4096 -- "$mk" 2>/dev/null | tr -d '\r')
  role=$(printf '%s\n' "$body" | sed -nE 's/^role=//p' | head -n 1)
  mode=fleet; printf '%s\n' "$body" | grep -qx 'mode=sub' && mode=sub
  case "$role" in
    child)
      epic=$(printf '%s\n' "$body" | sed -nE 's/^epic=//p' | head -n 1)
      if printf '%s' "$epic" | grep -Eq '^[A-Za-z][A-Za-z0-9]*-[0-9]+$'; then MH_FLEET_EPIC=$epic; fi
      MH_FLEET_ROLE=child; MH_FLEET_MODE=$mode; echo child ;;
    master) MH_FLEET_ROLE=master; MH_FLEET_MODE=$mode; echo master ;;
  esac
  return 0
}
# mh_win_for <k> — the resolved window, stepped up (→ 200k → 1M → k) when usage exceeds it
mh_win_for() {
  local k=$1 w=$MH_WIN
  if [ "$k" -gt "$w" ]; then
    if [ "$k" -le 200 ]; then w=200; elif [ "$k" -le 1000 ]; then w=1000; else w=$k; fi
  fi
  echo "$w"
}
mh_pct() { local w; w=$(mh_win_for "$1"); echo $(( $1 * 100 / w )); }
# mh_level <k> — 0 none · 1 plan (70 % or soft) · 2 wind down (80 % or hard) · 3 stop (90 %); the owner
# of what each level means is .marvin/agents/session-budget.md
mh_level() {
  local k=$1 p l=0
  [ "$k" -gt 0 ] || { echo 0; return; }
  p=$(mh_pct "$k")
  if [ "$p" -ge $((70 * MH_SCALE / 100)) ] || [ "$k" -ge "$MH_SOFT" ]; then l=1; fi
  if [ "$p" -ge $((80 * MH_SCALE / 100)) ] || [ "$k" -ge "$MH_HARD" ]; then l=2; fi
  if [ "$p" -ge $((90 * MH_SCALE / 100)) ]; then l=3; fi
  echo "$l"
}
# The fleet rest point (Task 0 spike: the host auto-compacts a request that starts near 98 %), scaled like the
# ladder steps. mh_fleet_rest <k> — 1 when k is at or past it, else 0. Fleet sessions only; mh_level is untouched.
MH_FLEET_REST_PCT=94
mh_fleet_rest() {
  if [ "$1" -gt 0 ] && [ "$(mh_pct "$1")" -ge $((MH_FLEET_REST_PCT * MH_SCALE / 100)) ]; then echo 1; else echo 0; fi
}

# mh_q — git core.quotePath-style encoding for anything an agent will parse (the sweep's q())
mh_q() {
  local p="$1" LC_ALL=C LC_COLLATE=C LC_CTYPE=C
  case "$p" in
    *[!ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._/@+-]*) ;;
    *) printf '%s' "$p"; return 0;;
  esac
  printf '%s' "$p" | LC_ALL=C od -An -v -tu1 | awk '
    BEGIN{ printf "\"" }
    { for(i=1;i<=NF;i++){ b=$i+0
        if(b==92) printf "\\\\"
        else if(b==34) printf "\\\""
        else if(b==10) printf "\\n"
        else if(b==9)  printf "\\t"
        else if(b==13) printf "\\r"
        else if(b<32 || b>126) printf "\\%03o", b
        else printf "%c", b } }
    END{ printf "\"" }'
}

# Layout regexes (ERE, for grep -E / [[ =~ ]]) — the single owner of the run-state names (AOS-222).
# MH_KEY_RE matches a ticket key ONLY; the literal folder name `adhoc` is checked separately by callers.
MH_SESSION_RE='^[0-9]{8}T[0-9]{6}Z-[0-9a-f-]{36}$'                                   # a session folder
MH_KEY_RE='^([A-Z][A-Z0-9]*-[0-9]+|[0-9]+)$'                                         # a ticket key or a GitHub issue number (not `adhoc`)
MH_STAMP_RE='^[0-9]{8}T[0-9]{6}Z-'                                                    # a timestamped run file
MH_MARKER_RE='^marvin-owned (marvin:[a-z0-9-]+|orchestrator) ([0-9a-f]{8,40}|-) [0-9]{8}T[0-9]{6}Z$'   # a worktree marker line

# mh_path <path> — one comparable spelling of a path: C:\x\y, C:/x/y and /c/x/y all become /c/x/y.
# Only a drive-letter path is rewritten (cygpath -u when present, else pure bash); POSIX paths pass
# through unchanged. In a rewritten drive-letter path, runs of `/` are squeezed to one. rc 1 on an empty input.
mh_path() {
  local p="${1:-}" d r
  [ -n "$p" ] || return 1
  case "$p" in
    [A-Za-z]:|[A-Za-z]:[\\/]*)
      if command -v cygpath >/dev/null 2>&1 && r=$(cygpath -u -- "$p" 2>/dev/null) && [ -n "$r" ]; then
        p=$r
      else
        d=$(printf '%s' "${p%%:*}" | tr 'A-Z' 'a-z')
        r=${p#?:}; r=${r//\\//}
        p="/$d$r"
      fi
      while :; do case "$p" in *//*) p=${p//\/\//\/} ;; *) break ;; esac; done ;;   # squeeze // runs: cygpath and the fallback agree
  esac
  printf '%s' "$p"
}

# mh_is_key <name> — rc 0 when the name is a ticket key (MH_KEY_RE) or exactly `adhoc`: the whole key rule.
# A single-line string only: grep matches line by line, so a name holding a newline is refused up front.
mh_is_key() {
  case "${1:-}" in *$'\n'*) return 1 ;; esac
  [ "${1:-}" = adhoc ] || printf '%s' "${1:-}" | grep -Eq "$MH_KEY_RE"
}

# mh_marker_in <git admin dir> — rc 0 when it holds `marvin-owned` as a regular file (not a symlink) whose
# FIRST line is a valid marker (MH_MARKER_RE); mh_is_marked <worktree> — the same test on that worktree's
# admin dir. The one marker rule the sweep and the marker script share (AOS-223).
mh_marker_in() {
  local f="${1:-}/marvin-owned"
  [ -n "${1:-}" ] && [ ! -L "$f" ] && [ -f "$f" ] || return 1
  head -n 1 -- "$f" 2>/dev/null | grep -Eq "$MH_MARKER_RE"
}
mh_is_marked() {
  local gd
  gd=$(git -C "${1:-}" rev-parse --absolute-git-dir 2>/dev/null) && [ -n "$gd" ] || return 1
  mh_marker_in "$gd"
}

# mh_mode <frontmatter> <key> <allowed, space-separated> <default> — a keyword setting. Prints the
# resolved value and sets the global MH_MODE to it: the value lower-cased when it is in the allowed list;
# absent, empty or not allowed → <default>. A value that is present but not allowed also sets the global
# MH_MODE_INVALID to it as written (original case, trimmed); both globals are reset on every call. A
# command substitution hides globals from the caller, so to read MH_MODE_INVALID call
# `mh_mode "$fm" key "a b" a >/dev/null; mode=$MH_MODE`.
MH_MODE=""; MH_MODE_INVALID=""
mh_mode() {
  local raw l
  MH_MODE_INVALID=""; MH_MODE=$4
  raw=$(mh_fm_value "$1" "$2")
  if [ -n "$raw" ]; then
    l=$(printf '%s' "$raw" | tr 'A-Z' 'a-z')
    case "$l" in
      *[[:space:]]*) MH_MODE_INVALID=$raw ;;
      *) case " $3 " in *" $l "*) MH_MODE=$l ;; *) MH_MODE_INVALID=$raw ;; esac ;;
    esac
  fi
  printf '%s' "$MH_MODE"
}

# mh_docs_loc <frontmatter> — the docs estate root from `docs_location` (AOS-445): the value when it is a
# bare repo-relative directory (only [A-Za-z0-9._/@+-], no leading `-` or `/`, no trailing `/`, no `//`, no `.` or
# `..` segment, and a first segment that is not `.marvin`, `.claude` or `.git` in any letter case — Marvin's own
# machinery, agent config and git internals are never the docs estate), else `.docs`. Printed with no trailing
# newline, like mh_mode. Callers join it as `<value>/<rest>`; the form rule is what keeps that join from ever
# giving `docs//x` or a path outside the repo, and the reserved-root rule keeps `<docs>/information/` from landing
# inside an area the persona scope exempts (`.marvin/runs`, `.marvin/reports`).
mh_docs_loc() {
  local v
  v=$(mh_fm_value "${1:-}" docs_location)
  case "$v" in
    ''|-*|/*|*/|*//*|.|./*|*/.|*/./*|..|../*|*/..|*/../*) v=.docs ;;
    *) LC_ALL=C grep -Eqx '[A-Za-z0-9._/@+-]+' <<<"$v" || v=.docs ;;
  esac
  case "$(printf '%s' "${v%%/*}" | LC_ALL=C tr 'A-Z' 'a-z')" in .marvin|.claude|.git) v=.docs ;; esac   # reserved roots
  printf '%s' "$v"
}

# mh_runs_root <any checkout dir> — <main checkout>/.marvin/runs, physical. The git common dir is the
# main checkout's .git from a linked worktree too, so every checkout resolves to the one runs folder.
# rc 1 for a bare repo, a non-repo, a git too old for --path-format, or a common dir that is not
# <main>/.git — a separate-git-dir or submodule checkout therefore has no run state (rc 1), by design.
mh_runs_root() {
  local d="${1:-}" c m
  [ -n "$d" ] && [ -d "$d" ] || return 1
  [ "$(git -C "$d" rev-parse --is-bare-repository 2>/dev/null)" = false ] || return 1
  c=$(git -C "$d" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) && [ -n "$c" ] || return 1
  [ "${c##*/}" = .git ] || return 1
  m=$(cd "$c/.." 2>/dev/null && pwd -P) && [ -n "$m" ] || return 1
  printf '%s' "$m/.marvin/runs"
}

# mh_enabled_plugins <project-root> — the effective enabledPlugins, one line per plugin id, sorted by id:
# rank<TAB>id<TAB>value. Ranks: 1 user $cfg/settings.json, 2 project .claude/settings.json, 3 .claude/settings.local.json,
# 9 managed. A later rank wins, managed wins over all; a missing or malformed file counts as absent. cfg is
# ${CLAUDE_CONFIG_DIR:-$HOME/.claude}; the managed path is $MARVIN_MANAGED_SETTINGS (a test seam), else the platform default.
mh_enabled_plugins() {
  local root="${1:-}" cfg managed
  cfg="${CLAUDE_CONFIG_DIR:-${HOME:-}/.claude}"
  if [ -n "${MARVIN_MANAGED_SETTINGS:-}" ]; then managed="$MARVIN_MANAGED_SETTINGS"
  elif [ "$(uname)" = Darwin ]; then managed="/Library/Application Support/ClaudeCode/managed-settings.json"
  else managed=/etc/claude-code/managed-settings.json; fi
  _mh_ep_members() {  # <rank> <file>
    local out
    [ -f "$2" ] || return 0
    out=$(head -c "$MH_MAX_IN" -- "$2" 2>/dev/null | mh_json members enabledPlugins) || return 0
    printf '%s\n' "$out" | awk -v r="$1" -F'\t' 'NF == 2 { print r "\t" $1 "\t" $2 }'
  }
  { _mh_ep_members 1 "$cfg/settings.json"; _mh_ep_members 2 "$root/.claude/settings.json"
    _mh_ep_members 3 "$root/.claude/settings.local.json"; _mh_ep_members 9 "$managed"; } |
    awk -F'\t' '{ if (!($2 in r) || $1 >= r[$2]) { r[$2] = $1; v[$2] = $3 } } END { for (k in r) print r[k] "\t" k "\t" v[k] }' |
    sort -t "$(printf '\t')" -k2,2
  unset -f _mh_ep_members
  return 0
}
