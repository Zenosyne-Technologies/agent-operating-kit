#!/usr/bin/env bash
# marvin-prose-lint.sh — PostToolUse (Write|Edit|MultiEdit) plain-language advisory on handbook writes (AOS-439).
# Acts only on a Markdown page under <docs_location>/handbooks/ (docs_location via mh_docs_loc, default .docs)
# whose project root — the part of the path before that — is a Marvin project with plain_language not off.
# A sub-agent worktree is its own root, and sub-agent writes are advised too (the documenter is the usual writer).
# Measures ONLY the text this write added: Write the whole content (base line 1); Edit each new_string, MultiEdit
# each edits.<i>.new_string (i < 64), placed at the first file line holding the text's first non-blank line
# (grep -F), `?` when none does. Long sentences (mh_prose_long, 25 words) and long paragraphs (mh_prose_long_para,
# 5 sentences) become `<rel>:<line> — <n> words` / `<rel>:<line> — <n> sentences in one paragraph`, <rel> being
# <docs_location>/handbooks/… or `this page` when it fails the path charset. On any finding: one
# hookSpecificOutput.additionalContext (the model-facing PostToolUse field) — a constant lead line, up to 10
# findings, then `(+<k> more)`. Never echoes the text (numbers and the path only), never blocks, never writes,
# always exits 0; a missing file, one over 1 MB, bad JSON or any doubt means silence.
set -u
export LC_ALL=C
. "$(dirname "$0")/lib/marvin-hook-lib.sh" 2>/dev/null || exit 0
mh_read_stdin || exit 0
tool=$(printf '%s' "$MH_IN" | mh_get tool_name) || exit 0
case "$tool" in Write|Edit|MultiEdit) ;; *) exit 0 ;; esac   # GUARD:tool
fp=$(printf '%s' "$MH_IN" | mh_get tool_input.file_path) || exit 0
case "$fp" in *.[mM][dD]) ;; *) exit 0 ;; esac   # GUARD:md
fm=$(mh_frontmatter "$(mh_root)") || fm=""
docs=$(mh_docs_loc "$fm")   # GUARD:docsloc
p=$(mh_path "$fp") || exit 0   # GUARD:winpath
# in scope: a page below /<docs>/handbooks/. No GUARD marker: an out-of-scope path's root below is the file itself,
# which mh_is_marvin always refuses, so reverting this line alone is an equivalent mutant (the suite pins the behaviour).
case "$p" in */"$docs"/handbooks/?*) ;; *) exit 0 ;; esac
proj=${p%%"/$docs/handbooks/"*}
rel="$docs/handbooks/${p#*"/$docs/handbooks/"}"
[ -n "$proj" ] && mh_is_marvin "$proj" || exit 0   # GUARD:marvin
pfm=$(mh_frontmatter "$proj") || pfm=""
mh_plain_on "$pfm" || exit 0   # GUARD:plain
[ -f "$p" ] && [ -r "$p" ] || exit 0   # GUARD:exists
sz=$(wc -c < "$p" 2>/dev/null) || exit 0
[ "${sz// /}" -le 1048576 ] 2>/dev/null || exit 0   # GUARD:size
case "$rel" in *[!A-Za-z0-9._/@+-]*|*/../*|*/..) rel="this page" ;; esac   # GUARD:rel

CAP=10   # GUARD:cap
FOUND=""; NF=0; WS=$' \t\r'
add() { NF=$((NF + 1)); [ "$NF" -le "$CAP" ] && FOUND="$FOUND\\n$1"; return 0; }

# measure <text> <base line> <offset> — file line of text line n is base + n - offset; base `?` stays `?`
measure() {
  local ln n at
  while IFS='	' read -r ln n; do
    [ -n "$ln" ] || continue
    if [ "$2" = '?' ]; then at='?'; else at=$(($2 + ln - $3)); fi
    add "$rel:$at — $n words"
  done <<EOF
$(mh_prose_long "$1")
EOF
  while IFS='	' read -r ln n; do
    [ -n "$ln" ] || continue
    if [ "$2" = '?' ]; then at='?'; else at=$(($2 + ln - $3)); fi
    add "$rel:$at — $n sentences in one paragraph"
  done <<EOF
$(mh_prose_long_para "$1")
EOF
}

# placed <text> — measure an Edit's new text at the file line where its first non-blank line now sits
placed() {
  local t=$1 k=0 first="" l base
  while IFS= read -r l || [ -n "$l" ]; do
    k=$((k + 1))
    case "$l" in *[!"$WS"]*) first=$l; break ;; esac
  done <<EOF
$t
EOF
  [ -n "$first" ] || return 0
  base=$(grep -nF -m 1 -e "$first" -- "$p" 2>/dev/null); base=${base%%:*}   # GUARD:lookup
  case "$base" in ''|*[!0-9]*) base="" ;; esac
  [ -n "$base" ] || base='?'   # GUARD:unmatched
  measure "$t" "$base" "$k"
}

if [ "$tool" = Write ]; then
  t=$(printf '%s' "$MH_IN" | mh_get tool_input.content) || exit 0
  measure "$t" 1 1
elif [ "$tool" = MultiEdit ]; then
  i=0
  while [ "$i" -lt 64 ] && t=$(printf '%s' "$MH_IN" | mh_get "tool_input.edits.$i.new_string"); do
    placed "$t"; i=$((i + 1))
  done
else
  t=$(printf '%s' "$MH_IN" | mh_get tool_input.new_string) || exit 0
  placed "$t"
fi

[ "$NF" -gt 0 ] || exit 0
[ "$NF" -gt "$CAP" ] && FOUND="$FOUND\\n(+$((NF - CAP)) more)"
printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"%s%s"}}\n' \
  'Marvin plain-language check (.marvin/agents/plain-language.md): the text you just wrote has long sentences or paragraphs. Split what you can; list the rest as note lines in your run report, never as a FAIL.' \
  "$FOUND"
exit 0
