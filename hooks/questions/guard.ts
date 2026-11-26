// The write guard: question files are written only by this mod's own code
// (`$.fs` and `$.process`, which never pass a `tool.call` hook). A model's Write,
// Edit, MultiEdit or Bash call that would write into `.marvin/questions/` is
// refused. `isQuestionsWrite` is pure: the tool call and the worktrees in, a
// verdict out. The Bash check is a careful tokenizer, not a shell parser.
import type { On, ToolCallInput } from 'claude-code'

import { everyWorktree, QUESTIONS_DIR } from './store'

export const GUARD_DENY =
  'Question files are written only by the Marvin questions mod; use mcp__marvin__questions_open / ' +
  'mcp__marvin__questions_resolve (see questions.md). .marvin/questions/ is read-only to Write, Edit and Bash.'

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
  const lead = abs.startsWith('/') ? '/' : ''
  return lead + squash(abs).join('/')
}

const hasPair = (segs: string[]) => segs.some((s, i) => s === SEGMENTS[0] && segs[i + 1] === SEGMENTS[1])

/** True when the path (the folder itself or anything below it) is in a worktree's questions folder. */
const underFolder = (raw: string, cwd: string, worktrees: string[]): boolean => {
  const p = raw.replace(/\\/g, '/')
  if (p === '') return false
  const full = resolve(p, cwd)
  for (const wt of worktrees) {
    const folder = `${resolve(wt.replace(/\\/g, '/'), '/')}/${QUESTIONS_DIR}`
    if (full === folder || full.startsWith(`${folder}/`)) return true
  }
  return !isAbs(p) && hasPair(squash(p))
}

// ── Bash ─────────────────────────────────────────────────────────────────────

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
    } else if (c === '\n' || c === ';' || c === '(' || c === ')' || c === '`' || c === '{' && !has) {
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

/** Whether one simple command (its words) writes into a questions folder. */
function commandWrites(words: string[], cwd: string, wts: string[], depth: number): boolean {
  let w = words
  while (w.length > 0 && (/^[A-Za-z_][A-Za-z0-9_]*=/.test(w[0]!) || WRAPPERS.has(base(w[0]!)))) w = w.slice(1)
  if (w.length === 0) return false
  const cmd = base(w[0]!)
  const args = w.slice(1)
  const hit = (p: string) => underFolder(p, cwd, wts)
  const anyHit = (list: string[]) => positional(list).some(hit)

  if (SHELLS.has(cmd)) {
    const i = args.findIndex(a => /^-[A-Za-z]*c$/.test(a))
    return i !== -1 && args[i + 1] !== undefined && depth < 4 && bashWrites(args[i + 1]!, cwd, wts, depth + 1)
  }
  if (DELETERS.has(cmd)) return anyHit(args)
  if (cmd === 'tee') return anyHit(args)
  if (cmd === 'dd') return args.some(a => a.startsWith('of=') && hit(a.slice(3)))
  if (cmd === 'find') {
    const acts = args.some(a => ['-delete', '-exec', '-execdir', '-ok', '-okdir', '-fprint', '-fprintf'].includes(a))
    return acts && args.some(a => !a.startsWith('-') && hit(a))
  }
  if (COPIERS.has(cmd)) {
    const dir = args.findIndex(a => a === '-t' || a === '--target-directory')
    const long = args.find(a => a.startsWith('--target-directory='))
    if (long !== undefined && hit(long.slice('--target-directory='.length))) return true
    if (dir !== -1 && args[dir + 1] !== undefined && hit(args[dir + 1]!)) return true
    const paths = positional(args.filter((a, i) => a !== '-t' && a !== '--target-directory' && args[i - 1] !== '-t' && args[i - 1] !== '--target-directory'))
    const target = paths[paths.length - 1]
    if (target !== undefined && hit(target)) return true
    // A moved-away source removes the question file as surely as rm does.
    return cmd === 'mv' && paths.slice(0, -1).some(hit)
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
    if (sub === 'rm' || sub === 'mv') return positional(args.slice(i + 1)).some(p => underFolder(p, c, wts))
  }
  return false
}

function bashWrites(command: string, cwd: string, wts: string[], depth = 0): boolean {
  const toks = tokenize(command)
  let words: string[] = []
  let dir = cwd
  const end = () => {
    const done = words
    words = []
    if (done.length > 0 && commandWrites(done, dir, wts, depth)) return true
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
  return end()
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

export const registerQuestionsGuard = (on: On): void => {
  on('tool.call', { tool: ['Write', 'Edit', 'MultiEdit', 'Bash'] } as never, async ($: any, e: ToolCallInput, next: any) => {
    try {
      const wts = await everyWorktree($).catch(() => [] as string[])
      if (isQuestionsWrite(e, wts, await $.session.cwd())) return { deny: GUARD_DENY }
    } catch {
      // A guard failure never blocks an unrelated call.
    }
    return next(e)
  })
}
