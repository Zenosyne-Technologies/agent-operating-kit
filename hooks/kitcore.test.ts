import { expect, test } from 'claude-code/testing'

import { register } from './register'
import { DRIFT_NOTE, KIT_CORE_ID, KIT_CORE_MAX_BYTES, MANIFEST_REL } from './kitcore'

const CORE = '# Marvin — kit core rules\n\nYou are **Marvin**. Kit-core canary line 7731.\n'
const BASE = [
  { id: 'intro', text: 'Intro.', scope: 'shared' as const },
  { id: 'memory', text: 'Memory.', scope: 'session' as const },
]

type File = { text: string; mtimeMs?: number; real?: string; kind?: 'file' | 'dir' | 'other'; size?: number; dangling?: boolean }
type Opts = { repo: string | null; root?: string | null; cwd?: string; files: Record<string, File>; statThrows?: boolean; rootThrows?: boolean; base?: { id: string; text: string; scope: 'shared' | 'session' }[] }

/** Answers the module's `$` calls beneath the plugin, as the engine would, and counts its reads and notes. */
const world = (on: any, o: Opts) => {
  const reads: string[] = []
  const logs: string[] = []
  const cwd = o.cwd ?? o.repo ?? '/nowhere'
  const byReal = (p: string) => Object.entries(o.files).find(([k, f]) => (f.real ?? k) === p)?.[1]
  on('session.repo', () => ({ value: o.repo === null ? null : { root: o.repo, remote: null, internal: false, name: null } }))
  // The session's project root: its own worktree; `root` stands apart from `repo` for a linked worktree.
  on('session.root', () => {
    const root = o.root === undefined ? o.repo : o.root
    if (o.rootThrows || root === null) throw new Error('no session root')
    return { value: root }
  })
  on('session.cwd', () => ({ value: cwd }))
  // A dangling link (`dangling`) reads absent to `exists`, which follows links, and has no `realPath` when resolved.
  on('fs.exists', (_: unknown, e: { path: string }) => ({ value: e.path in o.files && o.files[e.path]?.dangling !== true }))
  on('fs.stat', (_: unknown, e: { path: string; resolve: boolean }) => {
    if (o.statThrows) throw new Error('EIO: stat failed')
    const f = o.files[e.path]
    const where = e.resolve && f?.dangling !== true ? { realPath: f?.real ?? e.path } : {}
    if (f === undefined) return { value: { kind: 'dir', size: 0, mtimeMs: 0, isLink: false, ...where } }
    return { value: { kind: f.kind ?? 'file', size: f.size ?? f.text.length, mtimeMs: f.mtimeMs ?? 1, isLink: f.real !== undefined, ...where } }
  })
  on('fs.read', (_: unknown, e: { path: string }) => {
    reads.push(e.path)
    const f = o.files[e.path] ?? byReal(e.path)
    if (f === undefined) throw new Error(`ENOENT: ${e.path}`)
    return { value: f.text }
  })
  on('ui.log', (_: unknown, e: { text: string }) => {
    logs.push(e.text)
    return { value: undefined }
  })
  on('prompt.compose', () => ({ sections: o.base ?? BASE }))
  return { reads, logs }
}

/** A render as the engine asks for one: the model facts filled, the traits given. */
const compose = ($: any, traits: string[]) =>
  $.prompt.compose({ model: 'claude-haiku-5-5', promptModel: 'claude-haiku-5-5', surfaces: [], tools: [], outputStyle: null, traits }) as Promise<{
    sections: { id: string; text: string; scope: string }[]
  }>

const ids = (r: { sections: readonly { id: string }[] }) => r.sections.map(s => s.id)
const core = (r: { sections: readonly { id: string; text: string; scope: string }[] }) => r.sections.find(s => s.id === KIT_CORE_ID)

test('kit core: present — one session section appended after the composed ones', async ($, on) => {
  const repo = '/repo/present'
  world(on, { repo, cwd: `${repo}/sub`, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE } } })
  const r = await compose($, [])
  expect(ids(r)).toEqual(['intro', 'memory', KIT_CORE_ID])
  expect(core(r)?.scope).toBe('session')
  expect(core(r)?.text).toContain('Kit-core canary line 7731.')
  expect(core(r)?.text).toContain('Marvin kit core (.marvin/CLAUDE.marvin.md)')
  // A lean render (the short body) and an SDK host's sdk-preset render keep the rules too.
  expect(ids(await compose($, ['lean']))).toContain(KIT_CORE_ID)
  expect(ids(await compose($, ['sdk-preset']))).toContain(KIT_CORE_ID)
  expect(ids(await compose($, ['sdk-preset', 'print']))).toContain(KIT_CORE_ID)
})

test('kit core: no session root — the working directory is the root', async ($, on) => {
  const cwd = '/plain/dir'
  world(on, { repo: null, cwd, files: { [`${cwd}/.marvin/CLAUDE.marvin.md`]: { text: CORE } } })
  expect(ids(await compose($, []))).toEqual(['intro', 'memory', KIT_CORE_ID])
})

test('kit core: a linked worktree reads the session root, never the main checkout', async ($, on) => {
  const main = '/repo/wt-main'
  const wt = '/repo/wt-main/.claude/worktrees/feature'
  const files = {
    [`${main}/.marvin/CLAUDE.marvin.md`]: { text: 'MAIN CHECKOUT CORE' },
    [`${wt}/.marvin/CLAUDE.marvin.md`]: { text: CORE },
  }
  world(on, { repo: main, root: wt, cwd: wt, files })
  const text = core(await compose($, []))?.text ?? ''
  expect(text).toContain('Kit-core canary line 7731.')
  expect(text).not.toContain('MAIN CHECKOUT CORE')
})

test('kit core: a core only in the main checkout is not the session\'s — no section', async ($, on) => {
  const main = '/repo/wt-only-main'
  const wt = '/repo/wt-only-main/.claude/worktrees/feature'
  world(on, { repo: main, root: wt, cwd: wt, files: { [`${main}/.marvin/CLAUDE.marvin.md`]: { text: CORE } } })
  expect((await compose($, [])).sections).toEqual(BASE)
})

test('kit core: absent — the composed prompt passes through unchanged', async ($, on) => {
  const { reads } = world(on, { repo: '/repo/absent', files: {} })
  const r = await compose($, [])
  expect(r.sections).toEqual(BASE)
  expect(reads).toEqual([])
})

test('kit core: a bare or teammate render gets no section', async ($, on) => {
  const repo = '/repo/bare'
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE } } })
  expect((await compose($, ['bare'])).sections).toEqual(BASE)
  expect((await compose($, ['teammate'])).sections).toEqual(BASE)
})

test('kit core: oversized — skipped with one transcript note, never read', async ($, on) => {
  const repo = '/repo/big'
  const { reads, logs } = world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE, size: KIT_CORE_MAX_BYTES + 1 } } })
  expect((await compose($, [])).sections).toEqual(BASE)
  expect((await compose($, [])).sections).toEqual(BASE)
  expect(reads).toEqual([])
  expect(logs).toHaveLength(1)
  expect(logs[0]).toContain('over 32 KB')
})

test('kit core: exactly 32 KB still goes in', async ($, on) => {
  const repo = '/repo/edge'
  const text = `${CORE}${'x'.repeat(KIT_CORE_MAX_BYTES - CORE.length)}`
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text } } })
  expect(ids(await compose($, []))).toContain(KIT_CORE_ID)
})

test('kit core: a file that grew past 32 KB after the stat is refused', async ($, on) => {
  const repo = '/repo/grew'
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: 'y'.repeat(KIT_CORE_MAX_BYTES + 10), size: 100 } } })
  expect((await compose($, [])).sections).toEqual(BASE)
})

test('kit core: a symlink out of the repo root is refused', async ($, on) => {
  const repo = '/repo/link'
  const { reads } = world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE, real: '/elsewhere/CLAUDE.marvin.md' } } })
  expect((await compose($, [])).sections).toEqual(BASE)
  expect(reads).toEqual([])
})

test('kit core: a sibling folder that shares the root as a prefix is outside it', async ($, on) => {
  const repo = '/repo/pre'
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE, real: '/repo/prefix/.marvin/CLAUDE.marvin.md' } } })
  expect((await compose($, [])).sections).toEqual(BASE)
})

test('kit core: a symlink that stays inside the root is read from its real path', async ($, on) => {
  const repo = '/repo/inside'
  const real = `${repo}/.marvin/core-real.md`
  const { reads } = world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE, real } } })
  expect(ids(await compose($, []))).toContain(KIT_CORE_ID)
  expect(reads).toEqual([real])
})

test('kit core: not a regular file — refused', async ($, on) => {
  const repo = '/repo/dir'
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: '', kind: 'dir' } } })
  expect((await compose($, [])).sections).toEqual(BASE)
})

test('kit core: an unchanged mtime is served from the cache; a new mtime is read again', async ($, on) => {
  const repo = '/repo/cache'
  const file: File = { text: CORE, mtimeMs: 100 }
  const { reads } = world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: file } })
  for (let i = 0; i < 3; i++) expect(core(await compose($, []))?.text).toContain('canary line 7731')
  expect(reads).toHaveLength(1)
  file.mtimeMs = 200
  file.text = CORE.replace('7731', '8842')
  expect(core(await compose($, []))?.text).toContain('canary line 8842')
  expect(reads).toHaveLength(2)
})

test('kit core: a failed lookup never breaks composition', async ($, on) => {
  const repo = '/repo/fail'
  world(on, { repo, statThrows: true, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE } } })
  expect((await compose($, [])).sections).toEqual(BASE)
})

test('kit core: a failed root lookup falls back to the working directory', async ($, on) => {
  const cwd = '/repo/norepo'
  world(on, { repo: '/unused', cwd, rootThrows: true, files: { [`${cwd}/.marvin/CLAUDE.marvin.md`]: { text: CORE } } })
  expect(ids(await compose($, []))).toContain(KIT_CORE_ID)
})

test('kit core: a section already composed under the id is not added twice', async ($, on) => {
  const repo = '/repo/twice'
  const base = [...BASE, { id: KIT_CORE_ID, text: 'already', scope: 'session' as const }]
  world(on, { repo, base, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE } } })
  const r = await compose($, [])
  expect(r.sections.filter(s => s.id === KIT_CORE_ID)).toHaveLength(1)
})

// ── the SessionStart fallback, kept quiet where the module runs ──────────────

/** What the command hooks beneath see of the module's mark, per SessionStart source. */
const markSeen = (on: any) => {
  const seen: unknown[] = []
  const answer = { additionalContext: ['Marvin user-update rules: ...'], sessionTitle: 'kept' }
  on('classic.SessionStart', (_: unknown, e: Record<string, unknown>) => {
    seen.push([e.source, e.marvin_kit_core])
    return answer
  })
  return { seen, answer }
}

test('fallback: with the core in force the module marks the input the command hooks read, and passes their answer through', async ($, on) => {
  const repo = '/repo/mark'
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE } } })
  const { seen, answer } = markSeen(on)
  for (const source of ['startup', 'resume', 'clear', 'compact']) {
    expect(await $.classic.SessionStart({ source } as never)).toEqual(answer)
  }
  expect(seen).toEqual([['startup', 'module'], ['resume', 'module'], ['clear', 'module'], ['compact', 'module']])
})

test('fallback: no core at the session root — no mark, so the fallback speaks', async ($, on) => {
  const main = '/repo/mark-none'
  const wt = '/repo/mark-none/.claude/worktrees/feature'
  world(on, { repo: main, root: wt, cwd: wt, files: { [`${main}/.marvin/CLAUDE.marvin.md`]: { text: CORE } } })
  const { seen } = markSeen(on)
  await $.classic.SessionStart({ source: 'compact' } as never)
  expect(seen).toEqual([['compact', undefined]])
})

test('fallback: an oversized or unreadable core — no mark', async ($, on) => {
  const repo = '/repo/mark-big'
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE, size: KIT_CORE_MAX_BYTES + 1 } } })
  const { seen } = markSeen(on)
  await $.classic.SessionStart({ source: 'startup' } as never)
  expect(seen).toEqual([['startup', undefined]])
})

test('fallback: a failing lookup leaves the input unmarked and still runs the hooks', async ($, on) => {
  const repo = '/repo/mark-fail'
  world(on, { repo, statThrows: true, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE } } })
  const { seen } = markSeen(on)
  await $.classic.SessionStart({ source: 'resume' } as never)
  expect(seen).toEqual([['resume', undefined]])
})

// The kit integrity manifest (AOS-353): the core's line in .marvin/kit-manifest, hashed as the shell tool
// hashes it (sha256 of the content with every line-ending CR dropped).
const sha256 = async (text: string) => {
  const d = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text))
  return Array.from(new Uint8Array(d), b => b.toString(16).padStart(2, '0')).join('')
}
const manifest = async (coreText: string, eol = '\n') =>
  ['# kit_version: 0.48.0', '# recorded: 2026-12-02T00:00:00Z', `${await sha256(coreText)}  .marvin/CLAUDE.marvin.md`, `${'0'.repeat(64)}  .marvin/agents/briefing.md`, ''].join(eol)

test('kitcore: drift note when hash differs', async ($, on) => {
  const repo = '/repo/drift'
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE }, [`${repo}/${MANIFEST_REL}`]: { text: await manifest('# an older core\n') } } })
  const text = core(await compose($, []))?.text ?? ''
  expect(text.split('\n')[0]).toBe(DRIFT_NOTE)
})

test('kitcore: no note without manifest', async ($, on) => {
  const repo = '/repo/no-manifest'
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE } } })
  const text = core(await compose($, []))?.text ?? ''
  expect(text).toContain('Kit-core canary line 7731.')
  expect(text).not.toContain(DRIFT_NOTE)
})

test('kitcore: still injects on drift', async ($, on) => {
  const repo = '/repo/drift-injects'
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE }, [`${repo}/${MANIFEST_REL}`]: { text: await manifest('tampered') } } })
  const r = await compose($, [])
  expect(ids(r)).toEqual(['intro', 'memory', KIT_CORE_ID])
  expect(core(r)?.text).toContain('Kit-core canary line 7731.')
  expect(core(r)?.text).toContain('Marvin kit core (.marvin/CLAUDE.marvin.md)')
})

test('kitcore: a matching manifest, CRLF core or CRLF manifest — no note', async ($, on) => {
  const repo = '/repo/clean'
  const crlf = CORE.replace(/\n/g, '\r\n')
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: crlf }, [`${repo}/${MANIFEST_REL}`]: { text: `${await manifest(CORE, '\r\n')}\r\n\n` } } })
  const text = core(await compose($, []))?.text ?? ''
  expect(text).toContain('Kit-core canary line 7731.')
  expect(text).not.toContain(DRIFT_NOTE)
})

test('kitcore: a manifest without the core\'s line is drift', async ($, on) => {
  const repo = '/repo/no-line'
  world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE }, [`${repo}/${MANIFEST_REL}`]: { text: '# kit_version: 0.48.0\n' } } })
  expect((core(await compose($, []))?.text ?? '').startsWith(DRIFT_NOTE)).toBe(true)
})

test('kitcore: dangling manifest symlink is drift', async ($, on) => {
  const repo = '/repo/man-dangling'
  const w = world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE }, [`${repo}/${MANIFEST_REL}`]: { text: '', real: `${repo}/gone`, dangling: true } } })
  expect((core(await compose($, []))?.text ?? '').startsWith(DRIFT_NOTE)).toBe(true)
  expect(w.reads).not.toContain(`${repo}/gone`)
})

test('kitcore: a symlinked manifest outside the root is drift, never read', async ($, on) => {
  const repo = '/repo/man-link'
  const w = world(on, { repo, files: { [`${repo}/.marvin/CLAUDE.marvin.md`]: { text: CORE }, [`${repo}/${MANIFEST_REL}`]: { text: await manifest(CORE), real: '/elsewhere/kit-manifest' } } })
  expect((core(await compose($, []))?.text ?? '').startsWith(DRIFT_NOTE)).toBe(true)
  expect(w.reads).not.toContain('/elsewhere/kit-manifest')
})

test('kit core: register hooks prompt.compose and classic.SessionStart once each, and still one session.start', () => {
  const hooked: unknown[] = []
  register(((event: unknown) => (hooked.push(event), { catch: () => undefined })) as never, {})
  expect(hooked.filter(e => e === 'prompt.compose')).toHaveLength(1)
  expect(hooked.filter(e => e === 'classic.SessionStart')).toHaveLength(1)
  expect(hooked.filter(e => e === 'session.start')).toHaveLength(1)
})
