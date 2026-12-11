// Test-only: an in-memory repo of worktrees that answers the `$` calls the
// question store makes (fs, git and the other commands, store, session id,
// clock). `install(on)` answers them beneath the plugin in an engine test;
// `host()` hands the same world to the store's functions directly.
// The hooks module never imports this file.
import type { On } from 'claude-code'

import type { SubmitResult } from './route'
import type { Host } from './store'

type Ran = { exitCode: number; stdout: string; stderr: string; isStdoutTruncated: boolean; isStderrTruncated: boolean }
type Run = { argv: string[]; cwd: string }

const done = (stdout = ''): Ran => ({ exitCode: 0, stdout, stderr: '', isStdoutTruncated: false, isStderrTruncated: false })
const failed = (stderr: string, exitCode = 1): Ran => ({ exitCode, stdout: '', stderr, isStdoutTruncated: false, isStderrTruncated: false })

export const QDIR = '.marvin/questions'

export class World {
  files = new Map<string, string>()
  /** Paths that are themselves symbolic links (files or folders). */
  links = new Set<string>()
  /** Where a path really lands, for a link or a mount: a prefix map `stat({ resolve })` applies. */
  realPaths = new Map<string, string>()
  worktrees: string[]
  current: string
  /** The session's root (`$.session.root()`): fixed at launch, unlike `current`, which a shell `cd` moves. */
  root: string
  gitDirs = new Map<string, string>()
  head: string[] = []
  tracked = new Set<string>()
  runs: Run[] = []
  writes: string[] = []
  storeData = new Map<string, unknown>()
  registered: { name: string; description: string; inputSchema: Record<string, unknown>; isDeferred?: unknown }[] = []
  sessionId = 'session-A'
  now = Date.UTC(2026, 10, 26, 14, 3, 27)
  /** What `$.prompt.submit` was given, and what `$.session.send` was given. */
  submits: { text: string; asUser?: true }[] = []
  sends: { to: unknown; text: string }[] = []
  /** What `$.session.send` answers, or a function of the send that answers per call; rejects when an Error. */
  sendResult: unknown = { isDelivered: true }
  /** Makes `$.prompt.submit` reject, as a final delivery failure would. */
  submitFails = false
  /** What `$.prompt.submit` resolves to: `{ drop: '…' }` is a prompt that did not enter. */
  submitResult: unknown = { turnId: 't1' }
  /** Runs just before `ln` claims a target: a second writer winning the race. */
  onLink?: (target: string) => void
  /** Paths whose next write lands corrupted (a disk or a rival writer changed it): each is taken out once used. */
  corruptWrites = new Set<string>()
  /** Paths whose reads fail while listed (a worktree removed between a look and a read). */
  failReads = new Set<string>()
  /** Paths an `rm` cannot remove while listed (a permission, a busy file). */
  failRemoves = new Set<string>()
  /** Paths whose writes through `host()` fail while listed (a full disk, a folder gone). */
  failWrites = new Set<string>()
  /** Run by `host()`'s write just before, and just after, a path is written: another session acting at that moment. */
  beforeWrite?: (path: string) => Promise<void>
  afterWrite?: (path: string) => Promise<void>

  constructor(worktrees: string[] = ['/repo/main'], current?: string) {
    this.worktrees = worktrees
    this.current = current ?? worktrees[0]!
    this.root = this.current
  }

  /**
   * A second session on the same machine: the same repository (files, links, git dirs, index) and the
   * same plugin store (so the same fingerprint key), in its own worktree, with its own session id, prompt
   * and record of what it ran and wrote.
   */
  session(current: string, sessionId: string): World {
    const other = new World(this.worktrees, current)
    Object.assign(other, {
      files: this.files,
      links: this.links,
      realPaths: this.realPaths,
      gitDirs: this.gitDirs,
      tracked: this.tracked,
      head: this.head,
      storeData: this.storeData,
      now: this.now,
      sessionId,
    })
    return other
  }

  /** The git common dir every worktree shares (the main worktree's `.git`). */
  get common(): string {
    return `${this.worktrees[0]}/.git`
  }

  claim(n: number): string {
    return `${this.common}/marvin-questions/Q${n}`
  }

  q(root: string, n: number): string {
    return `${root}/${QDIR}/Q${n}.md`
  }

  marker(root: string, body: string): string {
    const gd = this.gitDirs.get(root) ?? `${root}/.git`
    const path = `${gd.startsWith('/') ? gd : `${root}/${gd}`}/marvin-fleet`
    this.files.set(path, body)
    return path
  }

  /** Seeds `<git-dir>/marvin-session` of a worktree, as the mod writes it at session start. */
  sessionMarker(root: string, body: string): string {
    const gd = this.gitDirs.get(root) ?? `${root}/.git`
    const path = `${gd.startsWith('/') ? gd : `${root}/${gd}`}/marvin-session`
    this.files.set(path, body)
    return path
  }

  read(path: string): string {
    if (this.failReads.has(path)) throw new Error(`EIO: ${path}`)
    const text = this.files.get(path)
    if (text === undefined) throw new Error(`ENOENT: ${path}`)
    return text
  }

  write(path: string, text: string): void {
    // A corrupted write lands once, with a byte that was not given: the next read differs from what was written.
    const corrupt = this.corruptWrites.delete(path)
    this.files.set(path, corrupt ? `${text}corrupted\n` : text)
    this.writes.push(path)
  }

  isDir(path: string): boolean {
    return this.worktrees.includes(path) || this.realPaths.has(path) || [...this.files.keys()].some(f => f.startsWith(`${path}/`))
  }

  real(path: string): string {
    let best = ''
    for (const p of this.realPaths.keys()) {
      if ((path === p || path.startsWith(`${p}/`)) && p.length > best.length) best = p
    }
    return best === '' ? path : this.realPaths.get(best)! + path.slice(best.length)
  }

  list(dir: string) {
    if (!this.isDir(dir)) throw new Error(`ENOENT: ${dir}`)
    const names = new Set<string>()
    for (const f of this.files.keys()) {
      if (!f.startsWith(`${dir}/`)) continue
      names.add(f.slice(dir.length + 1).split('/')[0]!)
    }
    return [...names].map(name => {
      const path = `${dir}/${name}`
      const isFile = this.files.has(path)
      const isLink = this.links.has(path)
      return {
        name,
        kind: isLink ? ('other' as const) : isFile ? ('file' as const) : ('dir' as const),
        size: isFile ? this.files.get(path)!.length : 0,
        mtimeMs: 0,
        isLink,
      }
    })
  }

  exists(path: string): boolean {
    return this.files.has(path) || this.isDir(path)
  }

  stat(path: string, resolve = false) {
    const where = resolve ? { realPath: this.real(path) } : {}
    const isLink = this.links.has(path)
    if (this.files.has(path)) return { kind: 'file' as const, size: this.files.get(path)!.length, mtimeMs: 0, isLink, ...where }
    if (this.isDir(path)) return { kind: 'dir' as const, size: 0, mtimeMs: 0, isLink, ...where }
    throw new Error(`ENOENT: ${path}`)
  }

  rootOf(cwd: string): string | undefined {
    return this.worktrees
      .filter(w => cwd === w || cwd.startsWith(`${w}/`))
      .sort((a, b) => b.length - a.length)[0]
  }

  run(argv: readonly string[], cwd = this.current): Ran {
    this.runs.push({ argv: [...argv], cwd })
    const [cmd, ...rest] = argv
    const args = rest.join(' ')
    if (cmd === 'git') {
      const root = this.rootOf(cwd)
      if (root === undefined) return failed('fatal: not a git repository', 128)
      if (args === 'rev-parse --show-toplevel') return done(`${root}\n`)
      if (args === 'rev-parse --git-dir') return done(`${this.gitDirs.get(root) ?? `${root}/.git`}\n`)
      // As git answers: relative in the main worktree, absolute in a linked one.
      if (args === 'rev-parse --git-common-dir') return done(root === this.worktrees[0] ? '.git\n' : `${this.common}\n`)
      if (args === 'worktree list --porcelain') {
        return done(this.worktrees.map(w => `worktree ${w}\nHEAD 0123abcd\nbranch refs/heads/x\n`).join('\n'))
      }
      if (args === `ls-tree --name-only HEAD ${QDIR}/`) return done(this.head.map(n => `${QDIR}/${n}\n`).join(''))
      const rel = rest[rest.length - 1]!
      if (args === `ls-files --error-unmatch -- ${rel}`) {
        return this.tracked.has(`${root}/${rel}`) ? done(`${rel}\n`) : failed(`error: pathspec '${rel}' did not match`)
      }
      if (args === `rm -q -f -- ${rel}`) {
        if (!this.tracked.has(`${root}/${rel}`)) return failed('fatal: pathspec did not match', 128)
        this.files.delete(`${root}/${rel}`)
        this.tracked.delete(`${root}/${rel}`)
        return done()
      }
      return failed(`unknown git command: ${args}`, 129)
    }
    if (cmd === 'ln') {
      const [src, dst] = rest.filter(a => a !== '--')
      this.onLink?.(dst!)
      if (this.exists(dst!)) return failed(`ln: ${dst}: File exists`)
      this.files.set(dst!, this.read(src!))
      return done()
    }
    if (cmd === 'rm') {
      const path = rest[rest.length - 1]!
      if (this.failRemoves.has(path)) return failed(`rm: ${path}: Operation not permitted`)
      if (!this.files.has(path)) return rest.includes('-f') ? done() : failed(`rm: ${path}: No such file`)
      this.files.delete(path)
      return done()
    }
    return failed(`${cmd}: command not found`, 127)
  }

  /** Answers the store's `$` calls beneath the plugin, in an engine test. */
  install(on: On): void {
    const o = on as unknown as (event: string, hook: (_: unknown, e: any) => unknown) => void
    o('fs.read', (_, e) => ({ value: this.read(e.path) }))
    o('fs.write', (_, e) => (this.write(e.path, e.text), { value: undefined }))
    o('fs.list', (_, e) => ({ value: this.list(e.path) }))
    o('fs.exists', (_, e) => ({ value: this.exists(e.path) }))
    o('fs.stat', (_, e) => ({ value: this.stat(e.path, e.resolve) }))
    o('process.run', (_, e) => ({ value: this.run(e.argv, e.init?.cwd) }))
    o('store.get', (_, e) => ({ value: this.storeData.get(e.key) }))
    o('store.set', (_, e) => (this.storeData.set(e.key, e.value), { value: undefined }))
    o('session.id', () => ({ value: this.sessionId }))
    o('session.cwd', () => ({ value: this.current }))
    o('session.root', () => ({ value: this.root }))
    // An event, not a noun: its hook answers the result itself. The engine spells the plugin's `{ sessionId }` as a string.
    o('session.send', (_, e) => this.host().session.send({ to: e.to, text: e.text }))
    o('clock.now', () => ({ value: this.now }))
    o('tool.register', (_, e) => (this.registered.push(e), { value: { tool: `mcp__marvin__${e.name}` } }))
  }

  /** The same world as the `$` the store's functions take. */
  host(): Host & { prompt: { submit: (input: { text: string; asUser?: true }) => Promise<SubmitResult> } } {
    const host = {
      fs: {
        read: async (path: string) => this.read(path),
        write: async (path: string, text: string) => {
          await this.beforeWrite?.(path)
          if (this.failWrites.has(path)) throw new Error(`EIO: ${path}`)
          this.write(path, text)
          await this.afterWrite?.(path)
        },
        list: async (path: string) => this.list(path),
        exists: async (path: string) => this.exists(path),
        stat: async (path: string, options?: { resolve?: boolean }) => this.stat(path, options?.resolve === true),
      },
      process: { run: async (argv: readonly string[], init?: { cwd?: string }) => this.run(argv, init?.cwd) },
      store: {
        get: async (key: string) => this.storeData.get(key),
        set: async (key: string, value: unknown) => void this.storeData.set(key, JSON.parse(JSON.stringify(value))),
      },
      session: {
        id: async () => this.sessionId,
        root: async () => this.root,
        send: async (input: { to: unknown; text: string }) => {
          this.sends.push(input)
          const result = typeof this.sendResult === 'function' ? (this.sendResult as (i: typeof input) => unknown)(input) : this.sendResult
          if (result instanceof Error) throw result
          return result
        },
      },
      prompt: {
        submit: async (input: { text: string; asUser?: true }) => {
          if (this.submitFails) throw new Error('submit failed')
          this.submits.push(input)
          return this.submitResult
        },
      },
      clock: { now: async () => this.now },
    }
    return host as never
  }
}
