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
const [MARVIN, QUESTIONS] = SEGMENTS as [string, string]

// One opaque expansion (`$V`, `${…}`, `$(…)`, a backtick) once masked: it may stand for anything, slashes included.
const OPQ = '\u0001'
const hasExp = (s: string) => s.includes(OPQ)

const isAbs = (p: string) => p.startsWith('/') || /^[A-Za-z]:\//.test(p)

/** Segments of a masked path with `.` and empty ones dropped; `..` pops when it can, else stays (relative). */
const squash = (p: string): string[] => {
  const out: string[] = []
  for (const s of p.split('/')) {
    if (s === '' || s === '.') continue
    if (s === '..' && out.length > 0 && out[out.length - 1] !== '..') {
      // The parent of an expansion is unknown (`$X/..` may be `.marvin`): keep an unknown segment, never pop it.
      if (hasExp(out[out.length - 1]!)) out[out.length - 1] = OPQ
      else out.pop()
    } else out.push(s)
  }
  return out
}

const resolve = (p: string, cwd: string): string => {
  const abs = isAbs(p) ? p : `${cwd}/${p}`
  return (abs.startsWith('/') ? '/' : '') + squash(abs).join('/')
}

/** Regex source for a masked segment once the shell has expanded it: a glob, an expansion or a brace list stands for what it could become. */
const segRe = (s: string): string => {
  let re = ''
  for (let i = 0; i < s.length; i++) {
    const c = s[i]!
    if (c === OPQ || c === '*') re += '.*'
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
    } else re += c.replace(/[.+^$()|\\}{]/g, '\\$&')
  }
  return re
}

/** A masked segment equals `name`, or could once expanded (`q*`, `.m*`, `{questions,x}`, an expansion). */
const couldBe = (seg: string, name: string): boolean => {
  if (seg === name) return true
  if (!/[\u0001*?[{]/.test(seg)) return false
  try {
    return new RegExp(`^${segRe(seg)}$`).test(name)
  } catch {
    return true
  }
}

/**
 * The LAST path component this segment expands to could be `name`. An expansion may hold
 * slashes, so only what follows the last one is pinned (`a$X` may end in `.marvin`). A plain
 * glob must open with a dot to match a dot-name; a brace list beside an expansion could be anything.
 */
const endsAs = (s: string, name: string): boolean => {
  const k = s.lastIndexOf(OPQ)
  if (k === -1) return s === name || ((s.startsWith('.') || s.includes('{')) && couldBe(s, name))
  return s.includes('{') || couldBe(s.slice(k), name)
}

/** The FIRST path component this segment expands to could be `name`: only what precedes the first expansion is pinned. */
const startsAs = (s: string, name: string): boolean => {
  const k = s.indexOf(OPQ)
  if (k === -1) return couldBe(s, name)
  return s.includes('{') || couldBe(s.slice(0, k + 1), name)
}

/** A segment that is nothing but expansions: it stands for anything, so beside another one it says nothing. */
const bare = (s: string) => s !== '' && [...s].every(c => c === OPQ)

/**
 * Adjacent segments that could expand to `.marvin` then `questions`. Where the first ends in an
 * expansion and the second opens with one (`$D/$F`, `$D/${N}s`) nothing is pinned, so it is not a
 * pair: only a `.marvin` or a `questions` written out (or glob- or brace-shaped) on one side makes one.
 */
const hasPair = (segs: string[]) =>
  segs.some((a, i) => {
    const b = segs[i + 1]
    if (pairWithin(a)) return true
    return b !== undefined && !(a.endsWith(OPQ) && b.startsWith(OPQ)) && endsAs(a, MARVIN) && startsAs(b, QUESTIONS)
  })

/**
 * One segment that holds an expansion could hold the pair itself: a written-out `questions`
 * between expansions or after one (`"$D"questions`, `"$A"questions"$B"`: the first ending in
 * `.marvin/`), or a dot-name an expansion could finish as `.marvin` before going on (`.mar$X`,
 * `.marvin$X`). A bare expansion alone says nothing.
 */
const pairWithin = (s: string): boolean => {
  if (!hasExp(s) || bare(s)) return false
  const [head, ...after] = s.split(OPQ)
  return after.some(p => p !== '' && couldBe(p, QUESTIONS)) || (head!.length >= 2 && head!.startsWith('.') && couldBe(head + OPQ, MARVIN))
}

// ── expansions ───────────────────────────────────────────────────────────────

/** What the command itself binds, and what it names: the context a path is expanded in. */
type Ctx = {
  /** Literal values a variable is assigned (`V=x`, `for V in x y`), each a candidate. */
  values: Map<string, string[]>
  /** Variables bound by a form whose value cannot be read (`read V`, `printf -v V`, `V+=`, `${V:=x}`, arrays, namerefs). */
  unknown: Set<string>
  /** The command mentions `marvin` or `questions`, or a glob that could be one. */
  mentions: boolean
  /** A word names the `.marvin` directory or the questions folder itself (`ls .marvin`). */
  namesDir: boolean
}

const EMPTY: Ctx = { values: new Map(), unknown: new Set(), mentions: false, namesDir: false }
const IDENT = /^[A-Za-z_][A-Za-z0-9_]*$/
const ASSIGN = /^([A-Za-z_][A-Za-z0-9_]*)(\[[^\]]*\])?(\+?)=/
const MAX_VARIANTS = 64

/** End (exclusive) of the expansion at `s[i]` (a `$` or a backtick); nested `${ }`, `$( )`, backticks and quotes honoured; unbalanced runs to the end. */
const expEnd = (s: string, i: number): number => {
  if (s[i] === '`') {
    for (let j = i + 1; j < s.length; j++) {
      if (s[j] === '\\') j++
      else if (s[j] === '`') return j + 1
    }
    return s.length
  }
  const open = s[i + 1]
  if (open !== '(' && open !== '{') {
    if (/[A-Za-z_]/.test(open ?? '')) {
      let j = i + 2
      while (j < s.length && /[A-Za-z0-9_]/.test(s[j]!)) j++
      return j
    }
    return /[0-9@*#?$!_-]/.test(open ?? '') ? i + 2 : i + 1
  }
  const close = open === '(' ? ')' : '}'
  let depth = 0
  for (let j = i + 1; j < s.length; j++) {
    const c = s[j]!
    if (c === '\\') j++
    else if (c === "'" || c === '"') {
      const e = s.indexOf(c, j + 1)
      if (e === -1) return s.length
      j = e
    } else if (c === '`' || (c === '$' && (s[j + 1] === '(' || s[j + 1] === '{'))) j = expEnd(s, j) - 1
    else if (c === open) depth++
    else if (c === close && --depth === 0) return j + 1
  }
  return s.length
}

/** The text could name `marvin` or `questions`: the words, or a glob segment that could be either. */
const mentions = (text: string): boolean =>
  /marvin|questions/i.test(text) ||
  splitTokens(text).some(tok =>
    squash(mask(tok).toLowerCase()).some(s => !hasExp(s) && /[*?[{]/.test(s) && (endsAs(s, MARVIN) || couldBe(s, QUESTIONS))),
  )

/** Whether a `$( … )` or backtick substitution is hot: its own text could hold the folder. */
type SubHot = (inner: string) => boolean

/**
 * What a word could become once the shell expands it: every variant, an unknown expansion
 * masked as OPQ, an assigned variable also tried with each value it is given. `hot` when an
 * expansion could hold the folder on its own (a special or unreadably-bound variable in a
 * command that mentions it, an operator expansion or substitution whose text names it).
 */
function expand(word: string, ctx: Ctx, subHot: SubHot, depth = 0): { variants: string[]; hot: boolean } {
  // `~+` (the cwd), `~-` (the previous one) and `~user` are expansions too; a bare `~` is home.
  const raw = word.replace(/^~(?=[+-]|[A-Za-z_])[^/]*/, OPQ)
  let variants = ['']
  let hot = false
  const add = (alts: string[]) => {
    const next = [...new Set(variants.flatMap(v => alts.map(a => v + a)))]
    if (next.length <= MAX_VARIANTS) variants = next
    else {
      // Too many to try: refuse rather than guess.
      hot = true
      variants = [...new Set(variants.map(v => v + OPQ))]
    }
  }
  let lit = ''
  for (let i = 0; i < raw.length; i++) {
    const c = raw[i]!
    if (c !== '$' && c !== '`') {
      lit += c
      continue
    }
    const end = expEnd(raw, i)
    add([lit])
    lit = ''
    const r = expansion(raw.slice(i, end), ctx, subHot, depth)
    hot ||= r.hot
    add(r.alts)
    i = end - 1
  }
  add([lit])
  return { variants, hot }
}

function expansion(text: string, ctx: Ctx, subHot: SubHot, depth: number): { alts: string[]; hot: boolean } {
  if (text.startsWith('`')) return { alts: [OPQ], hot: subHot(text.slice(1, text.endsWith('`') && text.length > 1 ? -1 : undefined)) }
  if (text.startsWith('$(')) return { alts: [OPQ], hot: subHot(text.slice(2, text.endsWith(')') ? -1 : undefined)) }
  let name = text.slice(1)
  let op = ''
  if (text.startsWith('${')) {
    const inner = text.slice(2, text.endsWith('}') ? -1 : undefined)
    const m = /^([#!]?)([A-Za-z_][A-Za-z0-9_]*|[0-9]+|[@*#?$!_-])?([\s\S]*)$/.exec(inner)!
    // `${#V}` is a number; `${!V}` reads another variable by name, as unknown as a special.
    if (m[1] === '#' && m[2] !== undefined && m[3] === '') return { alts: [OPQ], hot: false }
    if (m[1] === '!') return { alts: [OPQ], hot: ctx.mentions || /marvin|questions/i.test(inner) }
    name = m[2] ?? ''
    op = m[3]!
    if (name === '') return { alts: [OPQ], hot: /marvin|questions/i.test(inner) }
  }
  if (name === '') return { alts: [OPQ], hot: false }
  // `$1`, `$@`, `$_` (the last word of the previous command) and the like are bound outside any assignment.
  const unknown = !IDENT.test(name) || name === '_' || ctx.unknown.has(name)
  const vals = ctx.values.get(name) ?? []
  // `${V%/}`, `${V:-word}`, `${V/a/b}`: derived from the value or a word the text spells; refuse when either could hold the folder.
  if (op !== '') return { alts: [OPQ], hot: /marvin|questions/i.test(op) || (unknown && ctx.mentions) || vals.some(v => /marvin|questions/i.test(v)) }
  if (unknown) return { alts: [OPQ], hot: ctx.mentions }
  const alts = [OPQ]
  let hot = false
  for (const v of vals) {
    if (depth >= 3) {
      hot ||= /marvin|questions/i.test(v)
      continue
    }
    const r = expand(v, ctx, subHot, depth + 1)
    alts.push(...r.variants)
    hot ||= r.hot
  }
  return { alts, hot }
}

/**
 * A `$( … )` or backtick in a write target is hot when its text names the folder, or names the
 * `.marvin` directory itself (`$(cd .marvin && pwd)`). A mere mention (`$(ls .marvin/runs)`) is not.
 */
const subNames: SubHot = inner =>
  namesFolder(inner) ||
  splitTokens(inner).some(tok => {
    const segs = squash(norm(mask(tok)))
    const last = segs[segs.length - 1]
    if (last === undefined) return false
    // The name in pieces: a whole `questions` path part (`vin/questions`), or a word ending in a stem of `.marvin` (`.mar`).
    if (segs.includes(QUESTIONS)) return true
    return !hasExp(last) && (endsAs(last, MARVIN) || (last.length >= 2 && MARVIN.startsWith(last)))
  })

/** The word with every expansion masked as OPQ (no context: each one could be anything). */
const mask = (raw: string): string => expand(raw, EMPTY, () => false).variants[0]!

const norm = (s: string) => s.replace(/\\/g, '/').toLowerCase()

/** Tokens of a text split at shell separators, an expansion (spaces and all) kept whole. */
function splitTokens(text: string): string[] {
  const out: string[] = []
  let cur = ''
  for (let i = 0; i < text.length; i++) {
    const c = text[i]!
    if (c === '$' || c === '`') {
      const end = expEnd(text, i)
      cur += text.slice(i, end)
      i = end - 1
    } else if (/[\s'"=<>|&;()]/.test(c)) {
      if (cur !== '') out.push(cur)
      cur = ''
    } else cur += c
  }
  if (cur !== '') out.push(cur)
  return out
}

// A write target that is nothing but variables (`$X`, `"$D/$F"`): it can be anything.
const WHOLLY_VAR = /^(?:\$(?:\{[^}]*\}|[A-Za-z_][A-Za-z0-9_]*|[0-9@*#?$!_-])|\/)+$/
const VAR_NAMES = /\$(?:\{[#!]?([A-Za-z_][A-Za-z0-9_]*|[0-9]+|[@*#?$!_-])|([A-Za-z_][A-Za-z0-9_]*)|([0-9@*#?$!_-]))/g

/** A path of nothing but variables, one of them not assigned by the command itself (the environment's, or bound unreadably). */
const unboundVars = (raw: string, ctx: Ctx): boolean => {
  const p = raw.replace(/^(\.\/)+/, '')
  if (!WHOLLY_VAR.test(p)) return false
  return [...p.matchAll(VAR_NAMES)].some(m => {
    const name = m[1] ?? m[2] ?? m[3]!
    return !IDENT.test(name) || name === '_' || ctx.unknown.has(name) || !ctx.values.has(name)
  })
}

/** True when the path (the folder itself or anything below it) is in a worktree's questions folder, or could be once expanded. Case-insensitive. */
const underFolder = (raw: string, cwd: string, worktrees: string[], ctx: Ctx = EMPTY): boolean => {
  if (raw === '') return false
  // The command names the directory and writes to a path that is only unassigned variables: refuse it.
  if (ctx.namesDir && unboundVars(raw, ctx)) return true
  const { variants, hot } = expand(raw, ctx, subNames)
  if (hot) return true
  const c = norm(cwd)
  return variants.some(v => {
    const p = norm(v)
    if (p === '') return false
    const full = resolve(p, c)
    for (const wt of worktrees) {
      const folder = `${resolve(norm(wt), '/')}/${QUESTIONS_DIR}`
      if (full === folder || full.startsWith(`${folder}/`)) return true
    }
    // An expansion or glob is refused only where it could stand for `.marvin` or `questions` of the pair.
    return hasPair(squash(p)) || hasPair(squash(full))
  })
}

/** True when the path is the folder's parent `.marvin`, a worktree root, or anything above one. */
const isAncestor = (raw: string, cwd: string, worktrees: string[], ctx: Ctx = EMPTY): boolean => {
  if (raw === '') return false
  const { variants, hot } = expand(raw, ctx, subNames)
  if (hot) return true
  return variants.some(v => {
    const p = norm(v)
    if (p === '') return false
    const full = resolve(p, norm(cwd))
    for (const wt of worktrees) {
      let dir = resolve(norm(wt), '/')
      if (full === `${dir}/.marvin`) return true
      for (;;) {
        if (full === dir) return true
        const up = dir.slice(0, dir.lastIndexOf('/'))
        if (up === dir || dir === '' || dir === '/') break
        dir = up === '' ? '/' : up
      }
    }
    const last = squash(p).pop()
    return last !== undefined && !hasExp(last) && endsAs(last, MARVIN)
  })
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
  const segs: { words: string[]; pipe: boolean; docs: number }[] = []
  let cur: string[] = []
  let docs = 0
  const toks = tokenize(header)
  toks.forEach((t, k) => {
    // A heredoc's delimiter is the redirect's target, not a word of the command.
    if (t.kind === 'word' && !(toks[k - 1]?.kind === 'redir' && toks[k - 1]!.text.startsWith('<<'))) cur.push(t.text)
    else if (t.kind === 'redir' && (t.text === '<<' || t.text === '<<-')) docs++
    else if (t.kind === 'sep') {
      segs.push({ words: cur, pipe: t.text === '|', docs })
      cur = []
      docs = 0
    }
  })
  segs.push({ words: cur, pipe: false, docs })
  const flags: boolean[] = []
  segs.forEach((seg, i) => {
    for (let d = 0; d < seg.docs; d++) {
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
    } else if (c === '(') {
      // A process substitution `<( … )` / `>( … )` is a command of its own, like `$( … )`.
      stack.push(/[<>]$/.test(out) ? { m: 'p', from: out.length + 1 } : { m: 'p' })
    } else if (c === ')' && top.m === 'p') {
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
      // Inside an open `$( … )`, backtick or `<( … )`, the heredoc's command starts where that substitution does.
      const lineStart = out.lastIndexOf('\n', out.length - 2) + 1
      const subStart = (top.m === 'p' || top.m === 'b') && top.from !== undefined ? top.from : 0
      const header = out.slice(Math.max(lineStart, subStart), -1)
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

/** The `$( … )` and backtick substitutions of an unquoted heredoc body, which bash expands; quote-aware (`expEnd`: a `")"` does not close one). */
function bodySubs(body: string): string[] {
  const found: string[] = []
  for (let i = 0; i < body.length; i++) {
    if (body[i] === '`' || (body[i] === '$' && body[i + 1] === '(')) {
      const end = expEnd(body, i)
      const open = body[i] === '`' ? 1 : 2
      found.push(body.slice(i + open, end > i + open && body[end - 1] === (open === 1 ? '`' : ')') ? end - 1 : end))
      i = end - 1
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

const REDIRS = ['&>>', '&>', '>>', '>&', '>|', '>']
// Input redirects; `<>` opens its target for writing too.
const IN_REDIRS = ['<<<', '<<-', '<<', '<>', '<&', '<']

/** End of the double-quoted string opening at `s[i]`: a `"` inside `$( … )` or a backtick does not close it. */
const dqEnd = (s: string, i: number): number => {
  for (let j = i + 1; j < s.length; j++) {
    const c = s[j]!
    if (c === '\\') j++
    else if (c === '"') return j
    else if (c === '`' || (c === '$' && (s[j + 1] === '(' || s[j + 1] === '{'))) j = expEnd(s, j) - 1
  }
  return s.length
}

/**
 * Words, command separators and redirects of a command string; quotes and backslashes honoured.
 * Only an unquoted `<` or `>` is a redirect. An expansion (`$( … )`, `${ … }`, a backtick) or a
 * process substitution (`<( … )`, `>( … )`) stays inside its word, nested ones included.
 * `split` is the other reading: `$(`, `<(`, `>(` and `)` cut the command, and a backtick is a
 * plain character, as a parser that miscounts a `case x in x)` would. A command is judged on
 * both readings; either finding a write refuses it.
 */
const tokenize = (src: string, split = false): Tok[] => {
  const toks: Tok[] = []
  let word = ''
  let has = false
  let digits = true
  // A quote or a backslash ends a variable name (`"$D"questions` is `$D` then `questions`): brace it so the name stays whole.
  let seam = false
  const join = (chunk: string) => {
    if (/^[A-Za-z0-9_]/.test(chunk)) word = word.replace(/\$([A-Za-z_][A-Za-z0-9_]*)$/, '$${$1}')
    word += chunk
  }
  const flush = () => {
    if (has) toks.push({ kind: 'word', text: word })
    word = ''
    has = false
    digits = true
    seam = false
    dollar = false
  }
  // The last character added was a bare `$`: a quote after it is `$'…'` (ANSI-C, escapes decoded) or `$"…"` (a plain string).
  let dollar = false
  for (let i = 0; i < src.length; i++) {
    const c = src[i]!
    if (c === "'" && dollar) {
      let j = i + 1
      while (j < src.length && src[j] !== "'") j += src[j] === '\\' ? 2 : 1
      word = word.slice(0, -1)
      join(ansiC(src.slice(i + 1, Math.min(j, src.length))))
      has = true
      digits = false
      seam = true
      dollar = false
      i = j
    } else if (c === "'" || c === '"') {
      const end = c === '"' ? dqEnd(src, i) : src.indexOf(c, i + 1)
      const stop = end === -1 ? src.length : end
      let body = src.slice(i + 1, stop)
      if (c === '"') body = body.replace(/\\(["\\$`])/g, '$1')
      if (dollar) word = word.slice(0, -1)
      join(body)
      has = true
      digits = false
      seam = true
      dollar = false
      i = stop
    } else if (c === '\\' && i + 1 < src.length) {
      if (src[i + 1] !== '\n') {
        join(src[i + 1]!)
        has = true
        digits = false
        seam = true
      }
      dollar = false
      i++
    } else if (
      (c === '$' && src[i + 1] === '{') ||
      (!split && (c === '`' || (c === '$' && src[i + 1] === '(') || ((c === '<' || c === '>') && src[i + 1] === '(')))
    ) {
      // One word, not a separator: the substitution's own commands are checked from `prepare`'s list.
      const end = expEnd(src, i)
      word += src.slice(i, end)
      has = true
      digits = false
      seam = false
      dollar = false
      i = end - 1
    } else if (c === ' ' || c === '\t' || c === '\r') {
      flush()
    } else if (c === '<') {
      // `0<file`, `0<&-`: the file descriptor digit belongs to the redirect, not to a word.
      if (has && digits) {
        word = ''
        has = false
      }
      flush()
      const redir = IN_REDIRS.find(r => src.startsWith(r, i))!
      toks.push({ kind: 'redir', text: redir })
      i += redir.length - 1
    } else if (c === '\n' || c === ';' || c === '(' || c === ')' || (c === '{' && !has && /\s/.test(src[i + 1] ?? ' '))) {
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
      if (seam) join(c)
      else word += c
      seam = false
      dollar = c === '$'
      has = true
      if (!/[0-9]/.test(c)) digits = false
    }
  }
  flush()
  return toks
}

const ANSI: Record<string, string> = { a: '\x07', b: '\b', e: '\x1b', E: '\x1b', f: '\f', n: '\n', r: '\r', t: '\t', v: '\v' }

/** The text of an ANSI-C `$'…'` string: `\x2e`, `\056`, `.` and the letter escapes decoded. */
const ansiC = (s: string): string =>
  s.replace(/\\(x[0-9a-fA-F]{1,2}|u[0-9a-fA-F]{1,4}|U[0-9a-fA-F]{1,8}|[0-7]{1,3}|c[\s\S]|[\s\S])/g, (_, e: string) => {
    if (/^[xuU]/.test(e)) {
      const n = parseInt(e.slice(1), 16)
      return n <= 0x10ffff ? String.fromCodePoint(n) : ''
    }
    if (/^[0-7]/.test(e)) return String.fromCharCode(parseInt(e, 8) & 0xff)
    // `\cX` is a control character: read it as an expansion (anything) rather than guess.
    if (e[0] === 'c' && e.length === 2) return OPQ
    return ANSI[e] ?? e
  })


const WRAPPERS = new Set(['sudo', 'command', 'env', 'nohup', 'time', 'exec', 'builtin', 'nice', 'doas'])
// Reserved words that open a compound command or a pipeline: the real command follows them.
const KEYWORDS = new Set(['!', 'do', 'then', 'else', 'elif', 'if', 'while', 'until', 'coproc', '{', '}'])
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

/** The words of a simple command without leading keywords (`do`, `then`, `!` …), `VAR=x` assignments and wrappers (sudo, env, time -p …). */
const strip = (words: string[]): string[] => {
  let w = words
  while (w.length > 0 && (KEYWORDS.has(w[0]!) || ASSIGN.test(w[0]!) || WRAPPERS.has(base(w[0]!)))) {
    const head = w[0]!
    w = w.slice(1)
    if (head === 'time') while (w[0] === '-p' || w[0] === '--') w = w.slice(1)
  }
  return w
}

/** What the command binds and names, on top of what an enclosing command (a `bash -c`, a substitution) already did. */
function context(toks: Tok[], text: string, parent: Ctx): Ctx {
  const values = new Map([...parent.values].map(([k, v]) => [k, [...v]] as [string, string[]]))
  const unknown = new Set(parent.unknown)
  const bareWords = new Set<string>()
  const give = (name: string, v: string) => values.set(name, [...(values.get(name) ?? []), v])
  const words = toks.filter(t => t.kind === 'word').map(t => t.text)
  let cmd: string[] = []
  const flush = (next?: Tok) => {
    let ws = cmd
    cmd = []
    while (ws.length > 0 && KEYWORDS.has(ws[0]!)) ws = ws.slice(1)
    if ((ws[0] === 'for' || ws[0] === 'select') && ws[1] !== undefined && IDENT.test(ws[1])) {
      if (ws[2] === 'in') for (const v of ws.slice(3)) give(ws[1], v)
      else unknown.add(ws[1])
      return
    }
    const head = strip(ws)[0]
    const nameref = head !== undefined && /^(declare|typeset|local)$/.test(head) && ws.some(w => /^-[A-Za-z]*n/.test(w))
    ws.forEach((w, k) => {
      const m = ASSIGN.exec(w)
      if (m) {
        // `V=(a b)` is an array, `V+=x` appends, `V[i]=x` an element, `declare -n V=x` a nameref: none is a plain value.
        const array = k === ws.length - 1 && w === m[0] && next?.kind === 'sep' && next.text === '('
        if (m[2] || m[3] || nameref || array) unknown.add(m[1]!)
        else give(m[1]!, w.slice(m[0].length))
      } else if (IDENT.test(w)) bareWords.add(w)
      for (const d of w.matchAll(/\$\{([A-Za-z_][A-Za-z0-9_]*):?=/g)) unknown.add(d[1]!)
    })
  }
  for (const t of toks) {
    if (t.kind === 'word') cmd.push(t.text)
    else if (t.kind === 'sep') flush(t)
  }
  flush()
  // A name used as a bare word (`read V`, `printf -v V`, `mapfile V`, `getopts o V`) may be bound by it.
  for (const w of bareWords) if (!values.has(w)) unknown.add(w)
  const namesDir = words.some(w =>
    w.split('=').some(piece => {
      const segs = squash(norm(mask(piece)))
      const last = segs[segs.length - 1]
      const prev = segs[segs.length - 2]
      if (last === undefined || hasExp(last)) return false
      return endsAs(last, MARVIN) || (prev !== undefined && !hasExp(prev) && endsAs(prev, MARVIN) && startsAs(last, QUESTIONS))
    }),
  )
  return { values, unknown, mentions: parent.mentions || mentions(text), namesDir: parent.namesDir || namesDir }
}

/** Whether one simple command (its words) writes into a questions folder. */
function commandWrites(words: string[], cwd: string, wts: string[], depth: number, ctx: Ctx): boolean {
  const w = strip(words)
  if (w.length === 0) return false
  const cmd = base(w[0]!)
  const args = w.slice(1)
  const hit = (p: string) => underFolder(p, cwd, wts, ctx)
  const anyHit = (list: string[]) => positional(list).some(hit)
  const anyAncestor = (list: string[]) => positional(list).some(p => isAncestor(p, cwd, wts, ctx))

  if (SHELLS.has(cmd)) {
    const i = args.findIndex(a => /^-[A-Za-z]*c$/.test(a))
    return i !== -1 && args[i + 1] !== undefined && depth < 4 && bashWrites(args[i + 1]!, cwd, wts, depth + 1, ctx)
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
    return cmd === 'mv' && paths.slice(0, -1).some(p => hit(p) || isAncestor(p, cwd, wts, ctx))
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
      if (a === '-C' && args[i + 1] !== undefined) c = resolve(norm(mask(args[++i]!)), c)
      else if (a === '-c' || a === '--git-dir' || a === '--work-tree' || a === '--namespace') i++
    }
    const sub = args[i]
    const rest = args.slice(i + 1)
    const named = (list: string[]) => positional(list).some(p => underFolder(p, c, wts, ctx))
    if (sub === 'rm' || sub === 'mv') {
      return named(rest) || ((sub === 'mv' || isRecursive(rest)) && positional(rest).some(p => isAncestor(p, c, wts, ctx)))
    }
    if (sub !== undefined && GIT_RESTORERS.has(sub)) return named(rest)
    if (sub === 'reset' && rest.includes('--hard')) return named(rest)
  }
  return false
}

/**
 * The text names the questions folder, or a glob, brace list or expansion that could reach it:
 * `.marvin/` followed by one, a `.marvin`/`questions` pair (read from each directory the text
 * runs in, so `questions/x` inside `.marvin` counts), or a glob segment that spells part of `questions`.
 * A path or file name that merely contains `questions` (`hooks/questions/*.tsx`, `$D/questions-notes.md`) does not.
 */
const namesFolder = (text: string, dirs: string[] = [], ctx: Ctx = EMPTY): boolean => {
  if (/\.marvin[\\/]+(questions|[^\s'"/]*[*?{$`[])/i.test(text)) return true
  // Both readings: expansions kept whole, and the plain split at every separator.
  const toks = [...splitTokens(text), ...text.split(/[\s'"=<>|&;()]+/)]
  return toks.some(tok => {
    if (tok === '') return false
    // A pipeline's words have lost their quotes (`awk '{print $1}'`): only a substitution or an assigned value can be hot here.
    const { variants, hot } = expand(tok, { ...ctx, mentions: false }, inner => namesFolder(inner))
    if (hot) return true
    return variants.some(v => {
      const p = norm(v)
      const segs = squash(p)
      if (hasPair(segs)) return true
      if (segs.some(s => /[*?[{]/.test(s) && !hasExp(s) && s.includes('ques') && couldBe(s, QUESTIONS))) return true
      // A pattern for a tool, not the shell (`find -path '*/questions/*'`, `-regex '.*questions.*'`): `*` crosses
      // slashes and dots, so it reads as an expansion; `questions` beside one, as a whole component, could be the folder.
      const loose = p.replace(/\*/g, OPQ)
      if (hasPair(squash(loose)) || /(?:[?\]}\u0001]|\.\u0001)\/?questions(?:$|\/|[?[{\u0001]|\.\u0001)/.test(loose)) return true
      return !isAbs(p) && dirs.some(d => hasPair(squash(resolve(p, norm(d)))))
    })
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

const MAX_DIRS = 16

/**
 * The directories a `cd`/`pushd`/`popd` could land in, from each current one. A target that could
 * hold the folder lands in it. A step back (`cd -`, `popd`, a bare `pushd`, `pushd +N`) or a bare
 * `cd` could be any directory the command has been in: every one of them. (`cd ~-` and
 * `cd "$OLDPWD"` are expansions: an opaque directory, so a relative `questions/…` pairs with it.)
 */
const cdTo = (head: string, target: string | undefined, dirs: string[], seen: Set<string>, ctx: Ctx): string[] => {
  if (target === undefined || target === '-' || /^[+-][0-9]+$/.test(target)) {
    // Too many to follow: keep the newest, and refuse rather than guess about the rest.
    const all = [...seen]
    return all.length <= MAX_DIRS ? all : [...all.slice(-(MAX_DIRS - 1)), `${dirs[0]}/${QUESTIONS_DIR}`]
  }
  const { variants, hot } = expand(target, ctx, subNames)
  const next = dirs.flatMap(d => [...variants.map(v => resolve(norm(v), d)), ...(hot ? [`${d}/${QUESTIONS_DIR}`] : [])])
  const unique = [...new Set(next)]
  return unique.length <= MAX_DIRS ? unique : [...unique.slice(0, MAX_DIRS - 1), `${dirs[0]}/${QUESTIONS_DIR}`]
}

function bashWrites(command: string, cwd: string, wts: string[], depth = 0, parent: Ctx = EMPTY): boolean {
  const { text, subs, bodies } = prepare(command)
  const toks = tokenize(text)
  const ctx = context(toks, text, parent)
  // Substitutions and heredoc bodies run in a directory the scan below may change: read them from every one it reaches.
  const inner = (dirs: string[]) => {
    if (depth < 4 && subs.some(s => dirs.some(d => bashWrites(s, d, wts, depth + 1, ctx)))) return true
    for (const b of bodies) {
      if (b.exec && namesFolder(dequote(b.text), dirs, ctx)) return true
      // An unquoted delimiter lets bash run the body's substitutions.
      if (!b.quoted && bodySubs(b.text).some(s => namesFolder(dequote(s), dirs, ctx) || (depth < 4 && dirs.some(d => bashWrites(s, d, wts, depth + 1, ctx))))) return true
    }
    return false
  }
  if (inner([cwd])) return true
  // Both readings: substitutions kept whole, and cut at `$(`, a backtick and `)` (a `case x in x)` inside
  // one is where the two part ways). Either one finding a write refuses the command.
  const whole = scan(toks, ctx, cwd, wts, depth)
  if (whole.hit) return true
  const cutToks = tokenize(text, true)
  const cut = scan(cutToks, context(cutToks, text, parent), cwd, wts, depth)
  if (cut.hit) return true
  const seen = new Set([...whole.seen, ...cut.seen])
  if (inner([...seen].filter(d => d !== norm(cwd)))) return true
  // A substitution can build the path of a write command out of sight: refuse when it names the folder.
  return (whole.writer || cut.writer) && subs.some(s => namesFolder(dequote(s), [...seen], ctx))
}

/** One reading of a command's tokens: whether a simple command or a redirect writes into the folder, the directories it reaches, whether it holds a writer. */
function scan(toks: Tok[], ctx: Ctx, cwd: string, wts: string[], depth: number): { hit: boolean; seen: Set<string>; writer: boolean } {
  let words: string[] = []
  let dirs = [norm(cwd)]
  const seen = new Set(dirs)
  let writer = false
  // The pipeline being read: its words, and whether one of its commands is opaque.
  let pipeline: string[] = []
  let opaque = false
  const close = () => {
    const names = namesFolder(pipeline.join(' '), dirs, ctx) || dirs.some(d => underFolder('.', d, wts))
    const refuse = opaque && names
    pipeline = []
    opaque = false
    return refuse
  }
  const end = () => {
    const done = words
    words = []
    if (done.length > 0 && dirs.some(d => commandWrites(done, d, wts, depth, ctx))) return true
    pipeline.push(...done)
    if (indirect(done)) opaque = true
    if (isWriter(done)) writer = true
    const w = strip(done)
    const head = w.length > 0 ? base(w[0]!) : ''
    if (head === 'cd' || head === 'pushd' || head === 'popd') {
      dirs = cdTo(head, positional(w.slice(1))[0], dirs, seen, ctx)
      for (const d of dirs) seen.add(d)
    }
    return false
  }
  const hit = (): { hit: boolean; seen: Set<string>; writer: boolean } => ({ hit: true, seen, writer })
  for (let i = 0; i < toks.length; i++) {
    const t = toks[i]!
    if (t.kind === 'word') words.push(t.text)
    else if (t.kind === 'sep') {
      if (end()) return hit()
      if (t.text !== '|' && close()) return hit()
    } else {
      const target = toks[i + 1]
      if (target?.kind === 'word') {
        // An output redirect (and `<>`, which opens for writing) writes its target; a `<`, `<<<`, `<&`, heredoc only reads it.
        // An fd dup (`>&2`) is inside the redirect token, so a target that opens with `&` came from a quote: a path.
        const writes = !t.text.startsWith('<') || t.text === '<>'
        if (writes && dirs.some(d => underFolder(target.text, d, wts, ctx))) return hit()
        // The redirect's target is not an argument: `cp x .marvin/questions/Q 2>/dev/null` still copies into the folder.
        i++
      }
    }
  }
  if (end() || close()) return hit()
  return { hit: false, seen, writer }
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
