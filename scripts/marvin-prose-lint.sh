#!/usr/bin/env bash
# marvin-prose-lint.sh — PostToolUse (Write|Edit|MultiEdit) plain-language advisory on handbook writes (AOS-439).
# Acts only on a Markdown page under <docs_location>/handbooks/ (docs_location via mh_docs_loc, default .docs)
# whose project root — the part of the path before that — is a Marvin project with plain_language not off.
# Both settings come from that project's PROJECT-INFO. The circle (docs_location is needed to find the root) is
# broken in two steps: the session root's docs_location only proposes the root; the root's own docs_location must
# then be the same value, else silence (the page is not in that project's handbooks).
# A sub-agent worktree is its own root, and sub-agent writes are advised too (the documenter is the usual writer).
# Reports ONLY the text this write added: Write measures the whole content (it is the whole file). Edit (new_string)
# and MultiEdit (edits.<i>.new_string, i < 64, all read in one JSON pass by mh_each) place each new text at the first file line holding its first non-blank
# line (grep -F); the FILE is then measured once, in its own context (fences, its real YAML header), and only
# findings inside a placed text's line range are kept, at their file line. A text found nowhere is measured alone
# and reported at line `?`. No shell loop runs per text line (a 500k-line new_string stays inside the timeout). Long sentences (mh_prose_long, 25 words) and long paragraphs (mh_prose_long_para,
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
docs=$(mh_docs_loc "$fm")   # GUARD:docsloc — the session root's value: it only proposes the project root
p=$(mh_path "$fp") || exit 0   # GUARD:winpath
# in scope: a page below /<docs>/handbooks/. No GUARD marker: an out-of-scope path's root below is the file itself,
# which mh_is_marvin always refuses, so reverting this line alone is an equivalent mutant (the suite pins the behaviour).
case "$p" in */"$docs"/handbooks/?*) ;; *) exit 0 ;; esac
proj=${p%%"/$docs/handbooks/"*}
rel="$docs/handbooks/${p#*"/$docs/handbooks/"}"
[ -n "$proj" ] && mh_is_marvin "$proj" || exit 0   # GUARD:marvin
pfm=$(mh_frontmatter "$proj") || pfm=""
[ "$(mh_docs_loc "$pfm")" = "$docs" ] || exit 0   # GUARD:samedocs — the page's project has the same docs_location
mh_plain_on "$pfm" || exit 0   # GUARD:plain
[ -f "$p" ] && [ -r "$p" ] || exit 0   # GUARD:exists
sz=$(wc -c < "$p" 2>/dev/null) || exit 0
[ "${sz// /}" -le 1048576 ] 2>/dev/null || exit 0   # GUARD:size
case "$rel" in *[!A-Za-z0-9._/@+-]*|*/../*|*/..) rel="this page" ;; esac   # GUARD:rel

CAP=10   # GUARD:cap

# fmt <unit> <ranges> — "<line>\t<n>" findings on stdin to "<rel>:<line> — <n> <unit>". <ranges> is `?` (report
# line ?), `all` (keep every line) or "s1 e1 s2 e2 …" (keep a finding whose line falls in one of those ranges)
fmt() {
  awk -F'\t' -v rel="$rel" -v u="$1" -v r="$2" 'BEGIN { nr = split(r, R, " ") }
    $1 != "" { at = $1
      if (r == "?") at = "?"
      else if (r != "all") { keep = 0
        for (i = 1; i < nr; i += 2) if ($1 + 0 >= R[i] + 0 && $1 + 0 <= R[i + 1] + 0) keep = 1
        if (!keep) next   # GUARD:range
      }
      print rel ":" at " — " $2 " " u }'
}
# findings <text> <ranges> — the long sentences, then the long paragraphs, of <text>
findings() { mh_prose_long "$1" | fmt words "$2"; mh_prose_long_para "$1" | fmt "sentences in one paragraph" "$2"; }

ALL=""; RANGES=""
# place <text> — add the file line range an Edit's new text now fills to RANGES, or its own findings at line `?`
place() {
  local t=$1 kn k n first base
  kn=$(printf '%s\n' "$t" | awk '!k && /[^ \t\r]/ { k = NR } END { print k + 0, NR }')
  k=${kn% *}; n=${kn#* }
  [ "$k" -gt 0 ] 2>/dev/null || return 0
  first=$(printf '%s\n' "$t" | sed -n "${k}p")
  base=$(grep -nF -m 1 -e "$first" -- "$p" 2>/dev/null); base=${base%%:*}   # GUARD:lookup
  case "$base" in ''|*[!0-9]*) base="" ;; esac
  [ -n "$base" ] || base='?'   # GUARD:unmatched
  if [ "$base" = '?' ]; then ALL="$ALL$(findings "$t" '?')
"; return 0; fi
  RANGES="$RANGES $((base - k + 1)) $((base - k + n))"
}

if [ "$tool" = Write ]; then
  t=$(printf '%s' "$MH_IN" | mh_get tool_input.content) || exit 0
  ALL=$(findings "$t" all)
else
  if [ "$tool" = MultiEdit ]; then   # one JSON pass for all edits; trailing newlines dropped as $(…) would
    while IFS= read -r -d '' t; do place "${t%"${t##*[!$'\n']}"}"; done < <(printf '%s' "$MH_IN" | mh_each tool_input.edits new_string)   # GUARD:edits
  else
    t=$(printf '%s' "$MH_IN" | mh_get tool_input.new_string) || exit 0
    place "$t"
  fi
  if [ -n "$RANGES" ]; then
    src=$(cat -- "$p" 2>/dev/null)   # GUARD:filectx
    ALL="$(findings "$src" "${RANGES# }")
$ALL"
  fi
fi

# the first CAP findings, then `(+<k> more)`, joined as JSON \n escapes (one awk pass, no loop per finding)
FOUND=$(printf '%s\n' "$ALL" | awk -v cap="$CAP" 'NF { n++; if (n <= cap) s = s "\\n" $0 }
  END { if (n > cap) s = s "\\n(+" (n - cap) " more)"; printf "%s", s }')
[ -n "$FOUND" ] || exit 0
printf '{"hookSpecificOutput":{"hookEventName":"PostToolUse","additionalContext":"%s%s"}}\n' \
  'Marvin plain-language check (.marvin/agents/plain-language.md): the text you just wrote has long sentences or paragraphs. Split what you can; list the rest as note lines in your run report, never as a FAIL.' \
  "$FOUND"
exit 0
