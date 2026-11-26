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
    if (s === '..' && out.length > 0 && out[out.length - 1] !== '..') out.pop()
    else out.push(s)
  }
  return out
}

const resolve = (p: string, cwd: string): string => {
  const abs = isAbs(p) ? p : `${cwd}/${p}`
  return (abs.startsWith('/') ? '/' : '') + squash(abs).join('/')
}

const GLOB = /[*?[]/

/** A path segment equals `name`, or is a glob that could (`q*`, `.m*`). */
const segIs = (seg: string, name: string): boolean => {
  if (seg === name) return true
  if (!GLOB.test(seg)) return false
  try {
    const re = seg.replace(/[.+^${}()|\\]/g, '\\$&').replace(/\*/g, '.*').replace(/\?/g, '.')
    return new RegExp(`^${re}$`).test(name)
  } catch {
    return false
  }
}

/** The adjacent `.marvin`, `questions` segments (the second may be a glob; the first a literal or a dot-glob). */
const hasPair = (segs: string[]) =>
  segs.some((s, i) => i + 1 < segs.length && (s === SEGMENTS[0] || (s.startsWith('.') && segIs(s, SEGMENTS[0]!))) && segIs(segs[i + 1]!, SEGMENTS[1]!))

/** True when the path (the folder itself or anything below it) is in a worktree's questions folder. Case-insensitive. */
const underFolder = (raw: string, cwd: string, worktrees: string[]): boolean => {
  const p = raw.replace(/\\/g, '/').toLowerCase()
  if (p === '') return false
  const full = resolve(p, cwd.replace(/\\/g, '/').toLowerCase())
  for (const wt of worktrees) {
    const folder = `${resolve(wt.replace(/\\/g, '/').toLowerCase(), '/')}/${QUESTIONS_DIR}`
    if (full === folder || full.startsWith(`${folder}/`)) return true
  }
  // An unexpanded variable or substitution next to `questions` cannot be resolved: refuse it.
  if (/[$`]/.test(p) && p.includes('questions')) return true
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

type Mode = { m: 'u' | 's' | 'd' | 'p' | 'b'; from?: number }

/**
 * The command with every heredoc body dropped (a body is text, not commands),
 * plus the text of each `$( … )` and backtick substitution found outside single
 * quotes, so they are checked as commands of their own. Quote-aware: a `<<` inside
 * quotes starts nothing, one inside `$( … )` does.
 */
function prepare(src: string): { text: string; subs: string[] } {
  let out = ''
  const subs: string[] = []
  const stack: Mode[] = [{ m: 'u' }]
  const pending: { delim: string; strip: boolean }[] = []
  const n = src.length
  for (let i = 0; i < n; i++) {
    const c = src[i]!
    const top = stack[stack.length - 1]!
    if (top.m === 's') {
      out += c
      if (c === "'") stack.pop()
      continue
    }
    if (c === '\\' && i + 1 < n) {
      out += c + src[i + 1]
      i++
      continue
    }
    if (c === '$' && src[i + 1] === '(') {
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
    if (c === "'") stack.push({ m: 's' })
    else if (c === '"') stack.push({ m: 'd' })
    else if (c === '(') stack.push({ m: 'p' })
    else if (c === ')' && top.m === 'p') {
      if (top.from !== undefined) subs.push(out.slice(top.from))
      stack.pop()
    } else if (c === '<' && src[i + 1] === '<' && src[i + 2] !== '<') {
      let j = i + 2
      const strip = src[j] === '-'
      if (strip) j++
      while (src[j] === ' ' || src[j] === '\t') j++
      let delim = ''
      while (j < n && !/[\s;&|<>()]/.test(src[j]!)) {
        const q = src[j]!
        if (q === "'" || q === '"') {
          const end = src.indexOf(q, j + 1)
          const stop = end === -1 ? n : end
          delim += src.slice(j + 1, stop)
          j = stop + 1
        } else if (q === '\\' && j + 1 < n) {
          delim += src[j + 1]
          j += 2
        } else {
          delim += q
          j++
        }
      }
      if (delim !== '') pending.push({ delim, strip })
      out += src.slice(i, j)
      i = j - 1
      continue
    } else if (c === '\n' && pending.length > 0) {
      out += c
      let pos = i + 1
      for (const h of pending) {
        let found = false
        while (pos < n && !found) {
          const end = src.indexOf('\n', pos)
          const line = src.slice(pos, end === -1 ? n : end)
          pos = end === -1 ? n : end + 1
          found = (h.strip ? line.replace(/^\t+/, '') : line) === h.delim
        }
      }
      pending.length = 0
      i = pos - 1
      continue
    }
    out += c
  }
  return { text: out, subs }
}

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
    } else if (c === '\n' || c === ';' || c === '(' || c === ')' || c === '`' || (c === '{' && !has)) {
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
function commandWrites(words: string[], cwd: string, wts: string[], depth: number): boolean {
  const w = strip(words)
  if (w.length === 0) return false
  const cmd = base(w[0]!)
  const args = w.slice(1)
  const hit = (p: string) => underFolder(p, cwd, wts)
  const anyHit = (list: string[]) => positional(list).some(hit)
  const anyAncestor = (list: string[]) => positional(list).some(p => isAncestor(p, cwd, wts))

  if (SHELLS.has(cmd)) {
    const i = args.findIndex(a => /^-[A-Za-z]*c$/.test(a))
    return i !== -1 && args[i + 1] !== undefined && depth < 4 && bashWrites(args[i + 1]!, cwd, wts, depth + 1)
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
    const named = (list: string[]) => positional(list).some(p => underFolder(p, c, wts))
    if (sub === 'rm' || sub === 'mv') {
      return named(rest) || ((sub === 'mv' || isRecursive(rest)) && positional(rest).some(p => isAncestor(p, c, wts)))
    }
    if (sub !== undefined && GIT_RESTORERS.has(sub)) return named(rest)
    if (sub === 'reset' && rest.includes('--hard')) return named(rest)
  }
  return false
}

/** The text names the questions folder, a glob that reaches it, or an expansion beside `questions`. */
const namesFolder = (text: string): boolean => {
  const t = text.toLowerCase()
  return /\.marvin[\\/]+(questions|[^\s'"/]*[*?{$`[])/.test(t) || /questions\S*[$`*?{]|[$`*?{]\S*questions/.test(t)
}

/** A command the tokenizer cannot see through: an interpreter, eval, xargs, a shell -c without a string, find -exec. */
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
  return INTERPRETERS.test(cmd)
}

function bashWrites(command: string, cwd: string, wts: string[], depth = 0): boolean {
  const { text, subs } = prepare(command)
  if (depth < 4 && subs.some(s => bashWrites(s, cwd, wts, depth + 1))) return true
  const toks = tokenize(text)
  let words: string[] = []
  let dir = cwd
  let opaque = false
  let writer = false
  const end = () => {
    const done = words
    words = []
    if (done.length > 0 && commandWrites(done, dir, wts, depth)) return true
    if (indirect(done)) opaque = true
    const cmd = strip(done)[0]
    if (cmd !== undefined && (DELETERS.has(base(cmd)) || COPIERS.has(base(cmd)) || base(cmd) === 'tee' || base(cmd) === 'dd')) writer = true
    const head = done.length > 0 ? base(done[0]!) : ''
    if ((head === 'cd' || head === 'pushd') && done[1] !== undefined && !done[1].startsWith('-')) dir = resolve(done[1], dir)
    return false
  }
  for (let i = 0; i < toks.length; i++) {
    const t = toks[i]!
    if (t.kind === 'word') words.push(t.text)
    else if (t.kind === 'sep') {
      if (end()) return true
    } else {
      const target = toks[i + 1]
      if (target?.kind === 'word' && !target.text.startsWith('&') && underFolder(target.text, dir, wts)) return true
    }
  }
  if (end()) return true
  // A substitution can build the path of a write command out of sight: refuse when the text names the folder.
  return (opaque || (subs.length > 0 && writer)) && namesFolder(text)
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

/** Whether a call (or its cwd) mentions the folder at all; anything else never reaches git. */
export const mentionsFolder = (text: string, cwd: string): boolean => /questions|\.marvin/i.test(`${text}\n${cwd}`)

export const registerQuestionsGuard = (on: On): void => {
  on('tool.call', { tool: ['Write', 'Edit', 'MultiEdit', 'Bash'] } as never, async ($: any, e: ToolCallInput, next: any) => {
    let text = ''
    try {
      text = textOf(e)
    } catch {
      return next(e)
    }
    // Its own catch: with no cwd the segment rules alone still apply.
    const cwd: string = await Promise.resolve()
      .then(() => $.session.cwd())
      .then((c: unknown) => (typeof c === 'string' ? c : ''))
      .catch(() => '')
    if (!mentionsFolder(text, cwd)) return next(e)
    try {
      const wts = await everyWorktree($, GIT_TIMEOUT_MS).catch(() => [] as string[])
      if (isQuestionsWrite(e, wts, cwd === '' ? '/' : cwd)) return { deny: GUARD_DENY }
    } catch {
      // The call names the folder and the check failed: refuse rather than guess.
      return { deny: GUARD_DENY }
    }
    return next(e)
  })
}
