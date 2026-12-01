// The write guard: question files are written only by this mod's own code
// (`$.fs` and `$.process`, which never pass a `tool.call` hook). A model's Write,
// Edit, MultiEdit or Bash call that would write into `.marvin/questions/` is
// refused. `isQuestionsWrite` is pure: the tool call and the worktrees in, a
// verdict out. The Bash check is a careful tokenizer, not a shell parser; where
// it cannot see through a command (an interpreter, `eval`, `xargs`, an expansion)
// that also names the folder, it refuses.
import type { On, ToolCallInput } from 'claude-code'

import { everyWorktree, QUESTIONS_DIR } from './store'

export const GUARD_DENY =
  'Question files are written only by the Marvin questions mod; use mcp__marvin__questions_open / ' +
  'mcp__marvin__questions_resolve (see questions.md). .marvin/questions/ is read-only to Write, Edit and Bash.'

const GIT_TIMEOUT_MS = 3000
const SEGMENTS = QUESTIONS_DIR.split('/')

const isAbs = (p: string) => p.startsWith('/') || /^[A-Za-z]:\//.test(p)

/** Segments of a path with `.` and empty ones dropped; `..` pops when it can, else stays (relative). */
const squash = (p: string): string[] => {
  const out: string[] = []
  for (const s of p.split('/')) {
    if (s === '' || s === '.') continue
    if (s === '..' && out.length > 0 && out[out.length - 1] !== '..') {
      // The parent of an expansion is unknown (`$X/..` may be `.marvin`): keep an unknown segment, never pop it.
      if (hasExp(out[out.length - 1]!)) out[out.length - 1] = '$'
      else out.pop()
    } else out.push(s)
  }
  return out
}

const hasExp = (s: string) => /[$`]/.test(s)

const resolve = (p: string, cwd: string): string => {
  const abs = isAbs(p) ? p : `${cwd}/${p}`
  return (abs.startsWith('/') ? '/' : '') + squash(abs).join('/')
}

/** Regex source for a segment once the shell has expanded it: a glob, a variable, a substitution or a brace list stands for what it could become. */
const segRe = (s: string): string => {
  let re = ''
  for (let i = 0; i < s.length; i++) {
    const c = s[i]!
    if (c === '$' || c === '`') {
      if (c === '`') i = s.indexOf('`', i + 1) === -1 ? s.length : s.indexOf('`', i + 1)
      else if (s[i + 1] === '{' || s[i + 1] === '(') {
        const e = s.indexOf(s[i + 1] === '{' ? '}' : ')', i)
        i = e === -1 ? s.length : e
      } else while (i + 1 < s.length && /[a-z0-9_@#!]/.test(s[i + 1]!)) i++
      re += '.*'
    } else if (c === '*') re += '.*'
    else if (c === '?') re += '.'
    else if (c === '[') {
      const e = s.indexOf(']', i + 1)
      re += e === -1 ? '\\[' : '.'
      if (e !== -1) i = e
    } else if (c === '{') {
      const parts: string[] = []
      let depth = 0
      let start = i + 1
      let closed = -1
      for (let j = i; j < s.length && closed === -1; j++) {
        if (s[j] === '{') depth++
        else if (s[j] === '}' && --depth === 0) closed = j
        else if (s[j] === ',' && depth === 1) (parts.push(s.slice(start, j)), (start = j + 1))
      }
      if (closed === -1 || parts.length === 0) re += '\\{'
      else {
        parts.push(s.slice(start, closed))
        re += `(?:${parts.map(segRe).join('|')})`
        i = closed
      }
    } else re += c.replace(/[.+^()|\\}{]/g, '\\$&')
  }
  return re
}

/** A path segment equals `name`, or could once expanded (`q*`, `.m*`, `$Q`, `{questions,x}`). */
const couldBe = (seg: string, name: string): boolean => {
  if (seg === name) return true
  if (!/[$`*?[{]/.test(seg)) return false
  try {
    return new RegExp(`^${segRe(seg)}$`).test(name)
  } catch {
    return false
  }
}

/** A segment that is nothing but an expansion: it stands for anything, so beside another one it says nothing. */
const bare = (s: string) => s === '$' || /^\$(\{[^}]*\}|\([^)]*\)|[a-z0-9_@#!]+)$/.test(s) || /^`[^`]*`$/.test(s)

/**
 * The adjacent `.marvin`, `questions` segments. Either may be a glob or a brace list; the
 * first a literal, a dot-glob or an expansion, the second an expansion too. Two bare
 * expansions side by side (`$D/$F`) are not a pair: only a `.marvin` or a `questions`
 * that is written out, or glob-shaped, makes one.
 */
const hasPair = (segs: string[]) =>
  segs.some((a, i) => {
    const b = segs[i + 1]
    if (b === undefined || (bare(a) && bare(b))) return false
    const first = a === SEGMENTS[0] || ((a.startsWith('.') || /[$`{]/.test(a)) && couldBe(a, SEGMENTS[0]!))
    return first && couldBe(b, SEGMENTS[1]!)
  })

// A path that opens with a variable can be anything, an absolute path into the folder included.
const OPEN_VAR = /^\$(\{|[a-z0-9_@#!])/

/** True when the path (the folder itself or anything below it) is in a worktree's questions folder. Case-insensitive. */
const underFolder = (raw: string, cwd: string, worktrees: string[], tainted = false): boolean => {
  const p = raw.replace(/\\/g, '/').toLowerCase()
  if (p === '') return false
  const full = resolve(p, cwd.replace(/\\/g, '/').toLowerCase())
  for (const wt of worktrees) {
    const folder = `${resolve(wt.replace(/\\/g, '/').toLowerCase(), '/')}/${QUESTIONS_DIR}`
    if (full === folder || full.startsWith(`${folder}/`)) return true
  }
  // A path that is a variable (or opens with one) cannot be resolved: when the command also names `.marvin`, refuse it.
  if (tainted && OPEN_VAR.test(p)) return true
  // An expansion or glob is refused only where it could stand for `.marvin` or `questions` of the pair.
  return hasPair(squash(p)) || hasPair(squash(full))
}

/** True when the path is the folder's parent `.marvin`, a worktree root, or anything above one. */
const isAncestor = (raw: string, cwd: string, worktrees: string[]): boolean => {
  const p = raw.replace(/\\/g, '/').toLowerCase()
  if (p === '') return false
  const full = resolve(p, cwd.replace(/\\/g, '/').toLowerCase())
  for (const wt of worktrees) {
    let dir = resolve(wt.replace(/\\/g, '/').toLowerCase(), '/')
    if (full === `${dir}/.marvin`) return true
    for (;;) {
      if (full === dir) return true
      const up = dir.slice(0, dir.lastIndexOf('/'))
      if (up === dir || dir === '' || dir === '/') break
      dir = up === '' ? '/' : up
    }
  }
  const last = squash(p).pop()
  return last !== undefined && last === SEGMENTS[0]
}

// ── Bash ─────────────────────────────────────────────────────────────────────

type Mode = { m: 'u' | 's' | 'd' | 'p' | 'b' | 'a'; from?: number; depth?: number }
type Body = { text: string; exec: boolean; quoted: boolean }

const EXECUTORS = /^(python[0-9.]*|node(js)?|ruby|perl|php|deno|bun|lua|eval|source|\.)$/
const isExecutor = (words: string[]) => {
  const w = strip(words)
  return w.length > 0 && (SHELLS.has(base(w[0]!)) || EXECUTORS.test(base(w[0]!)))
}

/** For each heredoc on a header line, in order: whether its body is executed (fed to a shell or interpreter, here or down the pipe). */
function executedFlags(header: string): boolean[] {
  const segs: { words: string[]; pipe: boolean }[] = []
  let cur: string[] = []
  for (const t of tokenize(header)) {
    if (t.kind === 'word') cur.push(t.text)
    else if (t.kind === 'sep') {
      segs.push({ words: cur, pipe: t.text === '|' })
      cur = []
    }
  }
  segs.push({ words: cur, pipe: false })
  const flags: boolean[] = []
  segs.forEach((seg, i) => {
    for (const w of seg.words) {
      if (!w.startsWith('<<') || w.startsWith('<<<')) continue
      let j = i
      let run = isExecutor(segs[j]!.words)
      while (!run && segs[j]!.pipe && j + 1 < segs.length) run = isExecutor(segs[++j]!.words)
      flags.push(run)
    }
  })
  return flags
}

/**
 * The command with every heredoc body dropped (a body is text, not commands),
 * comments and arithmetic dropped, plus the text of each `$( … )` and backtick
 * substitution found outside single quotes (checked as commands of their own) and
 * each heredoc body with whether it is executed. Quote-aware: a `<<` inside quotes,
 * a comment, arithmetic or `<<<` starts nothing; one inside `$( … )` does.
 */
function prepare(src: string): { text: string; subs: string[]; bodies: Body[] } {
  let out = ''
  const subs: string[] = []
  const bodies: Body[] = []
  const stack: Mode[] = [{ m: 'u' }]
  const pending: { delim: string; strip: boolean; quoted: boolean }[] = []
  const n = src.length
  const atCommandStart = () => /(^|[\n;&|(])\s*$/.test(out)
  for (let i = 0; i < n; i++) {
    const c = src[i]!
    const top = stack[stack.length - 1]!
    if (top.m === 's') {
      out += c
      if (c === "'") stack.pop()
      continue
    }
    if (top.m === 'a') {
      if (c === '$' && src[i + 1] === '(') {
        out += '$('
        i++
        stack.push({ m: 'p', from: out.length })
      } else if (c === '`') stack.push({ m: 'b', from: out.length + 1 }), (out += c)
      else if (c === '(') top.depth = (top.depth ?? 0) + 1
      else if (c === ')' && --top.depth! <= 0) stack.pop()
      continue
    }
    if (c === '\\' && i + 1 < n) {
      out += c + src[i + 1]
      i++
      continue
    }
    if (c === '$' && src[i + 1] === '(') {
      if (src[i + 2] === '(') {
        out += '0'
        i += 2
        stack.push({ m: 'a', depth: 2 })
        continue
      }
      out += '$('
      i++
      stack.push({ m: 'p', from: out.length })
      continue
    }
    if (c === '`') {
      if (top.m === 'b') {
        subs.push(out.slice(top.from))
        stack.pop()
      } else stack.push({ m: 'b', from: out.length + 1 })
      out += c
      continue
    }
    if (top.m === 'd') {
      out += c
      if (c === '"') stack.pop()
      continue
    }
    if (c === '#' && (out === '' || /[\s;&|()]$/.test(out))) {
      while (i + 1 < n && src[i + 1] !== '\n') i++
      continue
    }
    if (c === "'") stack.push({ m: 's' })
    else if (c === '"') stack.push({ m: 'd' })
    else if (c === '(' && src[i + 1] === '(' && atCommandStart()) {
      out += '0'
      i++
      stack.push({ m: 'a', depth: 2 })
      continue
    } else if (c === '(') stack.push({ m: 'p' })
    else if (c === ')' && top.m === 'p') {
      if (top.from !== undefined) subs.push(out.slice(top.from))
      stack.pop()
    } else if (c === '<' && src[i + 1] === '<' && src[i + 2] === '<') {
      out += '<<<'
      i += 2
      continue
    } else if (c === '<' && src[i + 1] === '<') {
      const lineStart = Math.max(out.lastIndexOf('\n'), out.lastIndexOf(';'), out.lastIndexOf('&'), out.lastIndexOf('|'), out.lastIndexOf('(')) + 1
      if (/^\s*let\s/.test(out.slice(lineStart))) {
        out += '<<'
        i++
        continue
      }
      let j = i + 2
      const strip = src[j] === '-'
      if (strip) j++
      while (src[j] === ' ' || src[j] === '\t') j++
      let delim = ''
      let quoted = false
      while (j < n && !/[\s;&|<>()]/.test(src[j]!)) {
        const q = src[j]!
        if (q === "'" || q === '"') {
          quoted = true
          const end = src.indexOf(q, j + 1)
          const stop = end === -1 ? n : end
          delim += src.slice(j + 1, stop)
          j = stop + 1
        } else if (q === '\\' && j + 1 < n) {
          quoted = true
          delim += src[j + 1]
          j += 2
        } else {
          delim += q
          j++
        }
      }
      if (delim !== '') pending.push({ delim, strip, quoted })
      out += src.slice(i, j)
      i = j - 1
      continue
    } else if (c === '\n' && pending.length > 0) {
      out += c
      const header = out.slice(out.lastIndexOf('\n', out.length - 2) + 1, -1)
      const flags = executedFlags(header)
      let pos = i + 1
      pending.forEach((h, k) => {
        const lines: string[] = []
        let found = false
        while (pos < n && !found) {
          const end = src.indexOf('\n', pos)
          const line = src.slice(pos, end === -1 ? n : end)
          pos = end === -1 ? n : end + 1
          found = (h.strip ? line.replace(/^\t+/, '') : line) === h.delim
          if (!found) lines.push(line)
        }
        bodies.push({ text: lines.join('\n'), exec: flags[k] ?? false, quoted: h.quoted })
      })
      pending.length = 0
      i = pos - 1
      continue
    }
    out += c
  }
  return { text: out, subs, bodies }
}

/** The `$( … )` and backtick substitutions of an unquoted heredoc body, which bash expands. */
function bodySubs(body: string): string[] {
  const found: string[] = []
  for (let i = 0; i < body.length; i++) {
    if (body[i] === '$' && body[i + 1] === '(') {
      let depth = 1
      let j = i + 2
      while (j < body.length && depth > 0) {
        if (body[j] === '(') depth++
        else if (body[j] === ')') depth--
        j++
      }
      found.push(body.slice(i + 2, depth === 0 ? j - 1 : j))
      i = j - 1
    } else if (body[i] === '`') {
      const k = body.indexOf('`', i + 1)
      const stop = k === -1 ? body.length : k
      found.push(body.slice(i + 1, stop))
      i = stop
    }
  }
  return found
}

const dequote = (s: string) => s.replace(/['"\\]/g, '')

/** A Bash command as the tokenizer reads it: quotes, backslashes and comments gone, words joined by a space. */
export const dequoted = (command: string): string =>
  tokenize(prepare(command).text)
    .filter(t => t.kind === 'word')
    .map(t => t.text)
    .join(' ')

type Tok = { kind: 'word' | 'sep' | 'redir'; text: string }

const REDIRS = ['&>>', '&>', '>>', '>|', '>']

/** Words, command separators and output redirects of a command string; quotes and backslashes honoured. */
const tokenize = (src: string): Tok[] => {
  const toks: Tok[] = []
  let word = ''
  let has = false
  let digits = true
  const flush = () => {
    if (has) toks.push({ kind: 'word', text: word })
    word = ''
    has = false
    digits = true
  }
  for (let i = 0; i < src.length; i++) {
    const c = src[i]!
    if (c === "'" || c === '"') {
      const end = src.indexOf(c, i + 1)
      const stop = end === -1 ? src.length : end
      let body = src.slice(i + 1, stop)
      if (c === '"') body = body.replace(/\\(["\\$`])/g, '$1')
      word += body
      has = true
      digits = false
      i = stop
    } else if (c === '\\' && i + 1 < src.length) {
      if (src[i + 1] !== '\n') {
        word += src[i + 1]
        has = true
        digits = false
      }
      i++
    } else if (c === ' ' || c === '\t' || c === '\r') {
      flush()
    } else if (c === '\n' || c === ';' || c === '(' || c === ')' || c === '`' || (c === '{' && !has && /\s/.test(src[i + 1] ?? ' '))) {
      flush()
      toks.push({ kind: 'sep', text: c })
    } else if (c === '|' || c === '&') {
      const redir = REDIRS.find(r => src.startsWith(r, i))
      if (redir !== undefined && c === '&') {
        flush()
        toks.push({ kind: 'redir', text: redir })
        i += redir.length - 1
      } else {
        flush()
        const two = src.slice(i, i + 2)
        toks.push({ kind: 'sep', text: two === '&&' || two === '||' ? two : c })
        if (two === '&&' || two === '||') i++
      }
    } else if (c === '>') {
      // `2>file`: the file descriptor digit belongs to the redirect, not to a word.
      if (has && digits) {
        word = ''
        has = false
      }
      flush()
      const redir = REDIRS.find(r => src.startsWith(r, i))!
      toks.push({ kind: 'redir', text: redir })
      i += redir.length - 1
    } else {
      word += c
      has = true
      if (!/[0-9]/.test(c)) digits = false
    }
  }
  flush()
  return toks
}

const WRAPPERS = new Set(['sudo', 'command', 'env', 'nohup', 'time', 'exec', 'builtin', 'nice', 'doas'])
const SHELLS = new Set(['bash', 'sh', 'zsh', 'dash', 'ksh'])
const DELETERS = new Set(['rm', 'rmdir', 'truncate', 'unlink', 'shred'])
const COPIERS = new Set(['cp', 'mv', 'ln', 'install', 'rsync'])
const INTERPRETERS = /^(python[0-9.]*|node(js)?|ruby|perl|php|deno|bun|lua|awk|gawk|osascript|eval|xargs|pwsh|powershell)$/
const FIND_ACTS = ['-delete', '-exec', '-execdir', '-ok', '-okdir', '-fprint', '-fprintf']
// Git commands that rewrite files in the work tree from the index or a commit.
const GIT_RESTORERS = new Set(['checkout', 'restore', 'clean', 'switch'])

const base = (w: string) => w.replace(/\\/g, '/').split('/').pop()!
const positional = (args: string[]) => {
  const out: string[] = []
  let ended = false
  for (const a of args) {
    if (!ended && a === '--') ended = true
    else if (ended || !a.startsWith('-') || a === '-') out.push(a)
  }
  return out
}
const isRecursive = (args: string[]) => args.some(a => a === '--recursive' || /^-[A-Za-z]*[rR]/.test(a))

/** The words of a simple command without leading `VAR=x` assignments and wrappers (sudo, env, …). */
const strip = (words: string[]): string[] => {
  let w = words
  while (w.length > 0 && (/^[A-Za-z_][A-Za-z0-9_]*=/.test(w[0]!) || WRAPPERS.has(base(w[0]!)))) w = w.slice(1)
  return w
}

/** Whether one simple command (its words) writes into a questions folder. */
function commandWrites(words: string[], cwd: string, wts: string[], depth: number, tainted: boolean): boolean {
  const w = strip(words)
  if (w.length === 0) return false
  const cmd = base(w[0]!)
  const args = w.slice(1)
  const hit = (p: string) => underFolder(p, cwd, wts, tainted)
  const anyHit = (list: string[]) => positional(list).some(hit)
  const anyAncestor = (list: string[]) => positional(list).some(p => isAncestor(p, cwd, wts))

  if (SHELLS.has(cmd)) {
    const i = args.findIndex(a => /^-[A-Za-z]*c$/.test(a))
    return i !== -1 && args[i + 1] !== undefined && depth < 4 && bashWrites(args[i + 1]!, cwd, wts, depth + 1, tainted)
  }
  if (DELETERS.has(cmd)) return anyHit(args) || ((cmd === 'rmdir' || (cmd === 'rm' && isRecursive(args))) && anyAncestor(args))
  if (cmd === 'tee') return anyHit(args)
  if (cmd === 'dd') return args.some(a => a.startsWith('of=') && hit(a.slice(3)))
  if (cmd === 'find') {
    const acts = args.some(a => FIND_ACTS.includes(a))
    return acts && args.some(a => !a.startsWith('-') && hit(a))
  }
  if (COPIERS.has(cmd)) {
    const dir = args.findIndex(a => a === '-t' || a === '--target-directory')
    const long = args.find(a => a.startsWith('--target-directory='))
    if (long !== undefined && hit(long.slice('--target-directory='.length))) return true
    if (dir !== -1 && args[dir + 1] !== undefined && hit(args[dir + 1]!)) return true
    const paths = positional(args.filter((a, i) => a !== '-t' && a !== '--target-directory' && args[i - 1] !== '-t' && args[i - 1] !== '--target-directory'))
    // A link into the folder, either way round, is a write vector.
    if (cmd === 'ln') return paths.some(hit)
    const target = paths[paths.length - 1]
    if (target !== undefined && hit(target)) return true
    // A moved-away source removes the question file (or its parent) as surely as rm does.
    return cmd === 'mv' && paths.slice(0, -1).some(p => hit(p) || isAncestor(p, cwd, wts))
  }
  if (cmd === 'sed' || cmd === 'perl') {
    const inPlace = args.some(a => (cmd === 'sed' ? /^-[A-Za-z]*i/.test(a) || a.startsWith('--in-place') : /^-[A-Za-z0-9]*i/.test(a)))
    return inPlace && args.some(a => !a.startsWith('-') && hit(a))
  }
  if (cmd === 'git') {
    let c = cwd
    let i = 0
    for (; i < args.length && args[i]!.startsWith('-'); i++) {
      const a = args[i]!
      if (a === '-C' && args[i + 1] !== undefined) c = resolve(args[++i]!, c)
      else if (a === '-c' || a === '--git-dir' || a === '--work-tree' || a === '--namespace') i++
    }
    const sub = args[i]
    const rest = args.slice(i + 1)
    const named = (list: string[]) => positional(list).some(p => underFolder(p, c, wts, tainted))
    if (sub === 'rm' || sub === 'mv') {
      return named(rest) || ((sub === 'mv' || isRecursive(rest)) && positional(rest).some(p => isAncestor(p, c, wts)))
    }
    if (sub !== undefined && GIT_RESTORERS.has(sub)) return named(rest)
    if (sub === 'reset' && rest.includes('--hard')) return named(rest)
  }
  return false
}

/**
 * The text names the questions folder, or a glob, brace list or expansion that could reach it:
 * `.marvin/` followed by one, a `.marvin`/`questions` pair, or a glob segment that spells part of `questions`.
 * A path or file name that merely contains `questions` (`hooks/questions/*.tsx`, `$D/questions-notes.md`) does not.
 */
const namesFolder = (text: string): boolean => {
  const t = text.toLowerCase()
  if (/\.marvin[\\/]+(questions|[^\s'"/]*[*?{$`[])/.test(t)) return true
  return t.split(/[\s'"=<>|&;()]+/).some(tok => {
    const segs = squash(tok.replace(/\\/g, '/'))
    return hasPair(segs) || segs.some(s => /[*?[{]/.test(s) && !hasExp(s) && s.includes('ques') && couldBe(s, SEGMENTS[1]!))
  })
}

const sedInPlace = (cmd: string, args: string[]) =>
  args.some(a => (cmd === 'sed' ? /^-[A-Za-z]*i/.test(a) || a.startsWith('--in-place') : /^-[A-Za-z0-9]*i/.test(a)))

/** A command that writes, moves or removes files named on its command line. */
const isWriter = (words: string[]): boolean => {
  const w = strip(words)
  if (w.length === 0) return false
  const cmd = base(w[0]!)
  const args = w.slice(1)
  if (DELETERS.has(cmd) || COPIERS.has(cmd) || cmd === 'tee' || cmd === 'dd') return true
  if (cmd === 'sed' || cmd === 'perl') return sedInPlace(cmd, args)
  if (cmd === 'git') {
    const sub = args.find(a => !a.startsWith('-'))
    return sub !== undefined && (sub === 'rm' || sub === 'mv' || GIT_RESTORERS.has(sub))
  }
  return false
}

/** A command the tokenizer cannot see through: an interpreter, eval, a writer behind xargs, an awk that writes, a shell -c without a string, find -exec. */
const indirect = (words: string[]): boolean => {
  const w = strip(words)
  if (w.length === 0) return false
  const cmd = base(w[0]!)
  const args = w.slice(1)
  if (SHELLS.has(cmd)) {
    const i = args.findIndex(a => /^-[A-Za-z]*c$/.test(a))
    return i !== -1 && (args[i + 1] === undefined || /[$`]/.test(args[i + 1]!))
  }
  if (cmd === 'find') return args.some(a => FIND_ACTS.includes(a))
  if (cmd === 'xargs') return args.some((_, i) => isWriter(args.slice(i)) || indirect(args.slice(i)))
  if (cmd === 'awk' || cmd === 'gawk') {
    const inplace = args.some((a, i) => /^-i.*inplace/.test(a) || a === '--inplace' || (a === '-i' && args[i + 1] === 'inplace'))
    return inplace || args.some(a => !a.startsWith('-') && /[>|]|system\(/.test(a) && namesFolder(a))
  }
  return INTERPRETERS.test(cmd)
}

function bashWrites(command: string, cwd: string, wts: string[], depth = 0, inherited = false): boolean {
  const { text, subs, bodies } = prepare(command)
  // A command that names `.marvin` anywhere makes a bare variable as a write target unresolvable: refuse it.
  const tainted = inherited || tokenize(text).some(t => t.kind === 'word' && /\.marvin/i.test(t.text))
  if (depth < 4 && subs.some(s => bashWrites(s, cwd, wts, depth + 1, tainted))) return true
  for (const b of bodies) {
    if (b.exec && namesFolder(dequote(b.text))) return true
    // An unquoted delimiter lets bash run the body's substitutions.
    if (!b.quoted && bodySubs(b.text).some(s => namesFolder(dequote(s)) || (depth < 4 && bashWrites(s, cwd, wts, depth + 1, tainted)))) return true
  }
  const toks = tokenize(text)
  let words: string[] = []
  let dir = cwd
  let writer = false
  // The pipeline being read: its words, and whether one of its commands is opaque.
  let pipeline: string[] = []
  let opaque = false
  const close = () => {
    const names = namesFolder(pipeline.join(' ')) || underFolder('.', dir, wts)
    const refuse = opaque && names
    pipeline = []
    opaque = false
    return refuse
  }
  const end = () => {
    const done = words
    words = []
    if (done.length > 0 && commandWrites(done, dir, wts, depth, tainted)) return true
    pipeline.push(...done)
    if (indirect(done)) opaque = true
    const cmd = strip(done)[0]
    if (cmd !== undefined && isWriter(done)) writer = true
    const head = done.length > 0 ? base(done[0]!) : ''
    if ((head === 'cd' || head === 'pushd') && done[1] !== undefined && !done[1].startsWith('-')) dir = resolve(done[1], dir)
    return false
  }
  for (let i = 0; i < toks.length; i++) {
    const t = toks[i]!
    if (t.kind === 'word') words.push(t.text)
    else if (t.kind === 'sep') {
      if (end()) return true
      if (t.text !== '|' && close()) return true
    } else {
      const target = toks[i + 1]
      if (target?.kind === 'word' && !target.text.startsWith('&') && underFolder(target.text, dir, wts, tainted)) return true
    }
  }
  if (end() || close()) return true
  // A substitution can build the path of a write command out of sight: refuse when it names the folder.
  return writer && subs.some(s => namesFolder(dequote(s)))
}

// ── the verdict ──────────────────────────────────────────────────────────────

/** Whether the model's tool call would write into a questions folder of any listed worktree. */
export function isQuestionsWrite(e: ToolCallInput, worktrees: string[], cwd = '/'): boolean {
  const input = e as unknown as Record<string, unknown>
  if (e.tool === 'Bash') return typeof input.command === 'string' && bashWrites(input.command, cwd, worktrees)
  if (e.tool === 'Write' || e.tool === 'Edit' || (e.tool as string) === 'MultiEdit') {
    return typeof input.file_path === 'string' && underFolder(input.file_path, cwd, worktrees)
  }
  return false
}

/** The text a call could name the folder in: its path or its command. */
const textOf = (e: ToolCallInput): string => {
  const input = e as unknown as Record<string, unknown>
  const v = e.tool === 'Bash' ? input.command : input.file_path
  return typeof v === 'string' ? v : ''
}

/** Whether a call (or its cwd) mentions the folder at all; only then is git asked for the worktrees. */
export const mentionsFolder = (text: string, cwd: string): boolean => /questions|\.marvin/i.test(`${text}\n${cwd}`)

export const registerQuestionsGuard = (on: On): void => {
  on('tool.call', { tool: ['Write', 'Edit', 'MultiEdit', 'Bash'] } as never, async ($: any, e: ToolCallInput, next: any) => {
    let text = ''
    try {
      text = textOf(e)
      // The pre-filter reads the words as the shell does: quotes and backslashes cannot hide the name.
      if (e.tool === 'Bash') text += `\n${dequoted(text)}`
    } catch {
      return next(e)
    }
    // Its own catch: with no cwd the segment rules alone still apply.
    const cwd: string = await Promise.resolve()
      .then(() => $.session.cwd())
      .then((c: unknown) => (typeof c === 'string' ? c : ''))
      .catch(() => '')
    // The pre-filter gates only the git spawn: the checks themselves always run.
    const named = mentionsFolder(text, cwd)
    try {
      const wts = named ? await everyWorktree($, GIT_TIMEOUT_MS).catch(() => [] as string[]) : []
      if (isQuestionsWrite(e, wts, cwd === '' ? '/' : cwd)) return { deny: GUARD_DENY }
    } catch {
      // The call names the folder and the check failed: refuse rather than guess.
      if (named) return { deny: GUARD_DENY }
    }
    return next(e)
  })
}
