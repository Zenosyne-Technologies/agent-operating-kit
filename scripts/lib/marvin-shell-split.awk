# marvin-shell-split.awk — the shell word and simple-command splitter of scripts/marvin-docker-lint.sh, copied
# verbatim (AOS-388, v0.50.0); the Docker lint moves onto this file in a later release. POSIX awk.
# Input: the command text. Words are read as the shell reads them: quotes and backslash escapes removed, line
# continuations joined, # comments dropped. Simple commands split at ; & && | || ( ) ` and newlines, so the text
# of an unquoted $( … ), <( … ) or ` … ` is a simple command of its own. The program this file is concatenated
# with defines segment(s, e) — called once per simple command with the index range of its words in tok[] — and
# an END block of its own for its output (awk runs END blocks in order: this one first).
# Known limits: a heredoc body is read as commands; a quoted string run by another program (bash -c '…') or a
# $( … ) inside double quotes stays one word, never split.
function flush() { if (inw) { tok[++nt] = w; w = ""; inw = 0 } }
function brk() { flush(); if (nt && tok[nt] != SEP) tok[++nt] = SEP }
function isredir(t) { return t ~ /^[0-9]*[<>]/ }
function bare(t) { return t ~ /^[0-9]*[<>]+&?$/ }
function base(t,   i) {  # the last path segment, by index(): sub(/.*\//) goes quadratic in some awks
  while ((i = index(t, "/")) > 0) t = substr(t, i + 1)
  return t }
BEGIN { SEP = "\001" }
{ L = length($0); cmt = 0; pc = ""
  for (o = 1; o <= L; o += 512) { chunk = substr($0, o, 512); cl = length(chunk)
    for (i = 1; i <= cl; i++) { c = substr(chunk, i, 1)
      if (cmt) break
      if (esc) { esc = 0; w = w c; inw = 1 }
      else if (q == 1) { if (c == "'") q = 0; else w = w c }
      else if (q == 2) { if (c == "\\") esc = 1; else if (c == "\"") q = 0; else w = w c }
      else if (c == "\\") { esc = 1; inw = 1 }
      else if (c == "'") { q = 1; inw = 1 }
      else if (c == "\"") { q = 2; inw = 1 }
      else if (c == " " || c == "\t" || c == "\r") flush()
      else if (c == "#" && !inw) cmt = 1
      else if (c == "&" && (pc == ">" || pc == "<")) { w = w c; inw = 1 }
      else if (index(";&|()`", c)) brk()
      else { w = w c; inw = 1 }
      pc = c }
    if (cmt) break }
  if (esc) { esc = 0; if (w == "") inw = 0 }
  else if (q) w = w " "
  else brk() }
END { flush()
  for (i = 1; i <= nt; i = j + 1) { for (j = i; j <= nt && tok[j] != SEP; j++); if (j > i) segment(i, j - 1) } }
