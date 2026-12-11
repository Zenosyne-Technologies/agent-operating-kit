import { expect, test } from 'claude-code/testing'

import type { MarvinPersona, MarvinPersonas } from '../../types'
import { register } from '../register'
import { COSTUMES, MOTIONS, RUNGS, STEP_TEXT } from './contract'
import { parseProfiles, parseSprite, publishPersonas } from './registry'

const ROOT = '/plug/marvin'
const REPO = '/repo/main'

// The two profile tables as model-profile.md writes them; the fable heavy row names its own model so a test can
// tell which table was read.
const PROFILE = (fableHeavy = 'Opus 5.6') => `---
doc: Model profile
---

# Model profile

## Profile: opus (default)

| Tier | Model | Window | Default effort | Resolves | Personas |
|---|---|---|---|---|---|
| orchestrator | Opus 5.5 | 1M | \`medium\`; raise to \`high\` when the task needs it | \`ORCHESTRATOR_MODEL\` | the main session |
| heavy worker | Opus 5.5 | 1M | \`medium\` (pinned — the ladder's base rung) | \`ESCALATION_MODEL\` | \`marvin:developer\`, \`marvin:researcher\`, the three validators; the ladder's \`escalation-high/-xhigh/-max\` rungs raise effort on this model |
| small worker | Sonnet 5.5 | 1M | \`high\` (pinned) | \`WORKER_MODEL\` | \`marvin:developer-small\`, \`marvin:documenter\`, \`marvin:codex\` (the Codex forwarder); the ladder's \`escalation-small-xhigh\` rung raises it to \`xhigh\` |
| micro | Haiku 5.5 | 1M | \`high\` (pinned — rule 2) | \`MICRO_MODEL\` | \`marvin:ponytail\`, \`marvin:developer-micro\` |
| frontier | Fable 5.2 | 1M | inherits the session's (opt-in only) | \`FRONTIER_MODEL\` | \`marvin:escalation-frontier\`, reached only through the max gate |

## Profile: fable

| Tier | Model | Window | Default effort | Resolves | Personas |
|---|---|---|---|---|---|
| orchestrator | Fable 5.2 | 1M | \`medium\` | \`ORCHESTRATOR_MODEL\` | the main session |
| heavy worker | ${fableHeavy} | 1M | \`medium\` (pinned) | \`ESCALATION_MODEL\` | as in \`opus\` |
| small worker | Sonnet 5.5 | 1M | \`high\` (pinned) | \`WORKER_MODEL\` | as in \`opus\` |
| micro | Haiku 5.5 | 1M | \`high\` (pinned — rule 2) | \`MICRO_MODEL\` | as in \`opus\` |
| frontier | none | — | — | \`FRONTIER_MODEL\` (renders \`none\`) | none — rule 4 |

## Phrases

| Placeholder | opus | fable |
|---|---|---|
| \`FRONTIER_SWAP_OPTION\` | heavy worker | micro |
`

const INFO = (profile?: string) =>
  ['---', 'project: "Fixture"', 'pm_tool: local', ...(profile === undefined ? [] : [`model_profile: ${profile}`]), 'telemetry: off', '---', '', '# Fixture'].join('\n')

const persona = (name: string, model: string, effort?: string, extra: string[] = []) =>
  [
    '---',
    `name: ${name}`,
    `description: Marvin's ${name} persona — one task: to its DoD.`,
    `model: ${model}`,
    ...(effort === undefined ? [] : [`effort: ${effort}`]),
    ...extra,
    '---',
    '',
    `You are ${name}.`,
  ].join('\n')

const SHIPPED: [string, string, string | undefined][] = [
  ['developer', 'opus', 'medium'],
  ['developer-small', 'sonnet', 'high'],
  ['developer-micro', 'haiku', 'high'],
  ['researcher', 'opus', 'medium'],
  ['validator-completion', 'opus', 'medium'],
  ['validator-security', 'opus', 'medium'],
  ['validator-visual', 'opus', 'medium'],
  ['documenter', 'sonnet', 'high'],
  ['ponytail', 'haiku', 'high'],
  ['codex', 'sonnet', 'high'],
  ['escalation-small-xhigh', 'sonnet', 'xhigh'],
  ['escalation-high', 'opus', 'high'],
  ['escalation-xhigh', 'opus', 'xhigh'],
  ['escalation-max', 'opus', 'max'],
  ['escalation-frontier', 'fable', undefined],
]

/** An in-memory plugin folder and project, answering the registry's `$` calls. */
class Fake {
  files = new Map<string, string>()
  /** Where a path really lands (a link), for `stat({ resolve })`. */
  real = new Map<string, string>()
  sets: { ref: unknown; value: unknown }[] = []
  repo: string | null = REPO
  cwd = `${REPO}/sub`

  constructor(over: Record<string, string> = {}) {
    this.files.set(`${ROOT}/.claude-plugin/plugin.json`, '{ "name": "marvin", "version": "9.8.7" }')
    for (const [n, m, e] of SHIPPED) this.files.set(`${ROOT}/agents/${n}.md`, persona(n, m, e))
    this.files.set(`${ROOT}/agents/notes.txt`, 'not a persona')
    this.files.set(`${REPO}/.marvin/PROJECT-INFO.md`, INFO())
    this.files.set(`${REPO}/.marvin/agents/model-profile.md`, PROFILE())
    for (const [k, v] of Object.entries(over)) this.files.set(k, v)
  }

  isDir(p: string): boolean {
    return [...this.files.keys()].some(f => f.startsWith(`${p}/`))
  }

  host() {
    const read = async (p: string) => {
      const t = this.files.get(p)
      if (t === undefined) throw new Error(`ENOENT: ${p}`)
      return t
    }
    return {
      plugin: { name: 'marvin', root: ROOT },
      fs: {
        read,
        exists: async (p: string) => this.files.has(p) || this.isDir(p),
        list: async (dir: string) => {
          if (!this.isDir(dir)) throw new Error(`ENOENT: ${dir}`)
          const names = new Set([...this.files.keys()].filter(f => f.startsWith(`${dir}/`)).map(f => f.slice(dir.length + 1).split('/')[0]!))
          return [...names].map(name => ({ name, kind: this.files.has(`${dir}/${name}`) ? 'file' : 'dir', size: 0, mtimeMs: 0, isLink: false }))
        },
        stat: async (p: string, o?: { resolve?: boolean }) => {
          const where = o?.resolve ? { realPath: this.real.get(p) ?? p } : {}
          if (this.files.has(p)) return { kind: 'file', size: this.files.get(p)!.length, mtimeMs: 0, isLink: this.real.has(p), ...where }
          if (this.isDir(p)) return { kind: 'dir', size: 0, mtimeMs: 0, isLink: false, ...where }
          throw new Error(`ENOENT: ${p}`)
        },
      },
      session: {
        repo: async () => (this.repo === null ? null : { root: this.repo, remote: null, internal: false, name: null }),
        cwd: async () => this.cwd,
      },
      state: {
        set: async (ref: unknown, value: unknown) => {
          this.sets.push({ ref, value })
          return { isSet: true, version: this.sets.length }
        },
      },
    } as never
  }
}

const byName = (reg: MarvinPersonas | null, n: string): MarvinPersona => {
  const p = reg?.personas.find(x => x.name === `marvin:${n}`)
  if (p === undefined) throw new Error(`no marvin:${n} in the registry`)
  return p
}

const facts = (p: MarvinPersona) => [p.tier, p.model, p.effort]

test('registry: opus profile', async () => {
  const f = new Fake()
  const reg = await publishPersonas(f.host())
  expect(reg?.profile).toBe('opus')
  expect(reg?.version).toBe('9.8.7')
  expect(facts(byName(reg, 'developer'))).toEqual(['heavy', 'Opus 5.5', 'medium'])
  expect(facts(byName(reg, 'researcher'))).toEqual(['heavy', 'Opus 5.5', 'medium'])
  expect(facts(byName(reg, 'validator-security'))).toEqual(['heavy', 'Opus 5.5', 'medium'])
  expect(facts(byName(reg, 'developer-small'))).toEqual(['small', 'Sonnet 5.5', 'high'])
  expect(facts(byName(reg, 'codex'))).toEqual(['small', 'Sonnet 5.5', 'high'])
  expect(facts(byName(reg, 'ponytail'))).toEqual(['micro', 'Haiku 5.5', 'high'])
  expect(facts(byName(reg, 'developer-micro'))).toEqual(['micro', 'Haiku 5.5', 'high'])
  expect(facts(byName(reg, 'escalation-high'))).toEqual(['ladder', 'Opus 5.5', 'high'])
  expect(facts(byName(reg, 'escalation-max'))).toEqual(['ladder', 'Opus 5.5', 'max'])
  expect(facts(byName(reg, 'escalation-small-xhigh'))).toEqual(['ladder', 'Sonnet 5.5', 'xhigh'])
  expect(facts(byName(reg, 'escalation-frontier'))).toEqual(['frontier', 'Fable 5.2', ''])
  expect(byName(reg, 'validator-visual').gate).toBe('validate-visual')
  expect(byName(reg, 'escalation-small-xhigh').gate).toBe('build')
  expect(byName(reg, 'ponytail').gate).toBe(null)
  // One entry per persona file, in the contract's order; the .txt beside them is not a persona.
  expect(reg?.personas.map(p => p.name)).toEqual([
    'marvin:developer', 'marvin:developer-small', 'marvin:developer-micro', 'marvin:escalation-small-xhigh',
    'marvin:escalation-high', 'marvin:escalation-xhigh', 'marvin:escalation-max', 'marvin:escalation-frontier',
    'marvin:validator-completion', 'marvin:validator-security', 'marvin:validator-visual', 'marvin:documenter',
    'marvin:ponytail', 'marvin:researcher', 'marvin:codex',
  ])
  expect(reg?.rungs).toEqual([...RUNGS])
  expect(reg?.costumes).toEqual([...COSTUMES])
  expect(reg?.motions).toEqual([...MOTIONS])
  expect(reg?.step_text).toBe(STEP_TEXT)
  // Written once, under marvin.personas.
  expect(f.sets).toEqual([{ ref: { plugin: 'marvin', key: 'personas' }, value: reg }])
})

test('registry: fable profile', async () => {
  const f = new Fake({ [`${REPO}/.marvin/PROJECT-INFO.md`]: INFO('fable') })
  const reg = await publishPersonas(f.host())
  expect(reg?.profile).toBe('fable')
  // "as in `opus`" takes the opus row's personas; the model is the fable row's own.
  expect(facts(byName(reg, 'developer'))).toEqual(['heavy', 'Opus 5.6', 'medium'])
  expect(facts(byName(reg, 'validator-completion'))).toEqual(['heavy', 'Opus 5.6', 'medium'])
  expect(facts(byName(reg, 'escalation-xhigh'))).toEqual(['ladder', 'Opus 5.6', 'xhigh'])
  expect(facts(byName(reg, 'documenter'))).toEqual(['small', 'Sonnet 5.5', 'high'])
  // The fable frontier row is `none`: the persona's own frontmatter model stands.
  expect(facts(byName(reg, 'escalation-frontier'))).toEqual(['frontier', 'fable', ''])
})

test('registry: unreadable profile', async () => {
  const want = (reg: MarvinPersonas | null) => {
    expect(reg?.profile).toBe('')
    expect(facts(byName(reg, 'developer'))).toEqual(['heavy', 'opus', 'medium'])
    expect(facts(byName(reg, 'developer-small'))).toEqual(['small', 'sonnet', 'high'])
    expect(facts(byName(reg, 'ponytail'))).toEqual(['micro', 'haiku', 'high'])
    expect(facts(byName(reg, 'escalation-high'))).toEqual(['ladder', 'opus', 'high'])
    expect(facts(byName(reg, 'escalation-small-xhigh'))).toEqual(['ladder', 'sonnet', 'xhigh'])
    expect(facts(byName(reg, 'escalation-frontier'))).toEqual(['frontier', 'fable', ''])
    expect(byName(reg, 'developer').gate).toBe('build')
  }
  const noProfile = new Fake()
  noProfile.files.delete(`${REPO}/.marvin/agents/model-profile.md`)
  want(await publishPersonas(noProfile.host()))

  const noInfo = new Fake()
  noInfo.files.delete(`${REPO}/.marvin/PROJECT-INFO.md`)
  want(await publishPersonas(noInfo.host()))

  const garbled = new Fake({ [`${REPO}/.marvin/agents/model-profile.md`]: '# no tables here\n' })
  want(await publishPersonas(garbled.host()))

  const unknown = new Fake({ [`${REPO}/.marvin/PROJECT-INFO.md`]: INFO('mystery') })
  want(await publishPersonas(unknown.host()))

  // Not a Marvin project (no .marvin/), and not in a repository: still published, from the frontmatter.
  const bare = new Fake()
  for (const k of [...bare.files.keys()]) if (k.startsWith(`${REPO}/`)) bare.files.delete(k)
  bare.repo = null
  want(await publishPersonas(bare.host()))

  // A model the prefix rule does not know is `other`.
  const odd = new Fake({ [`${ROOT}/agents/developer.md`]: persona('developer', 'inherit', 'medium') })
  odd.files.delete(`${REPO}/.marvin/PROJECT-INFO.md`)
  expect(facts(byName(await publishPersonas(odd.host()), 'developer'))).toEqual(['other', 'inherit', 'medium'])
})

test('registry: the profile is read from the session repository root, else the working directory', async () => {
  const f = new Fake()
  f.repo = null
  f.cwd = '/elsewhere'
  f.files.set('/elsewhere/.marvin/PROJECT-INFO.md', INFO('fable'))
  f.files.set('/elsewhere/.marvin/agents/model-profile.md', PROFILE('Opus 7'))
  const reg = await publishPersonas(f.host())
  expect(reg?.profile).toBe('fable')
  expect(byName(reg, 'developer').model).toBe('Opus 7')
})

test('registry: tolerant profile parse', () => {
  const text = [
    '| Personas | Tier | Model | Default effort |',
    '|:--|:-:|--|--|',
    '|  `marvin:developer`  |  Heavy (worker tier)  |  `Opus 5.5`  | `medium` |',
    '| `marvin:ponytail` | micro | Haiku 5.5 | `high` |',
  ].join('\n')
  const all = parseProfiles(text)
  // A single table with no `## Profile:` heading stands under the empty name.
  expect([...all.keys()]).toEqual([''])
  expect(all.get('')?.map(r => [r.tier, r.model, r.effort])).toEqual([
    ['heavy', 'Opus 5.5', '`medium`'],
    ['micro', 'Haiku 5.5', '`high`'],
  ])
  const f = new Fake({ [`${REPO}/.marvin/agents/model-profile.md`]: text })
  return publishPersonas(f.host()).then(reg => {
    expect(reg?.profile).toBe('opus')
    expect(facts(byName(reg, 'developer'))).toEqual(['heavy', 'Opus 5.5', 'medium'])
    expect(facts(byName(reg, 'ponytail'))).toEqual(['micro', 'Haiku 5.5', 'high'])
    // Not in the table: from its frontmatter.
    expect(facts(byName(reg, 'developer-small'))).toEqual(['small', 'sonnet', 'high'])
  })
})

const SPRITE = (palette = ['a: #112233', 'b: #445566'], rows = ['ab', 'ba']) => [...palette, '', ...rows, ''].join('\n')
const DECLARED = ['avatar: engineer', 'avatar_color: "#D85A30"', 'avatar_motion: turn', 'avatar_sprite: assets/avatars/dev.txt']
const SPRITE_PATH = `${ROOT}/assets/avatars/dev.txt`

/** The developer persona with `lines` in place of the declared avatar keys, and the sprite file's text. */
const declared = async (lines: string[], sprite = SPRITE(), setup?: (f: Fake) => void) => {
  const f = new Fake({ [`${ROOT}/agents/developer.md`]: persona('developer', 'opus', 'medium', lines), [SPRITE_PATH]: sprite })
  setup?.(f)
  return byName(await publishPersonas(f.host()), 'developer')
}

const keys = (p: MarvinPersona) => ['avatar', 'avatar_color', 'avatar_motion', 'sprite'].filter(k => k in p)

test('registry: avatar fields', async () => {
  const all = await declared(DECLARED)
  expect([all.avatar, all.avatar_color, all.avatar_motion]).toEqual(['engineer', '#D85A30', 'turn'])
  expect(keys(all)).toEqual(['avatar', 'avatar_color', 'avatar_motion', 'sprite'])

  const swap = (i: number, line: string) => DECLARED.map((l, j) => (j === i ? line : l))
  // Each invalid field is dropped alone; the other three stay.
  expect(keys(await declared(swap(0, 'avatar: wizard')))).toEqual(['avatar_color', 'avatar_motion', 'sprite'])
  expect(keys(await declared(swap(1, 'avatar_color: red')))).toEqual(['avatar', 'avatar_motion', 'sprite'])
  expect(keys(await declared(swap(1, 'avatar_color: "#D85A3"')))).toEqual(['avatar', 'avatar_motion', 'sprite'])
  // Unquoted, YAML reads `#...` as a comment: no colour.
  expect(keys(await declared(swap(1, 'avatar_color: #D85A30')))).toEqual(['avatar', 'avatar_motion', 'sprite'])
  expect(keys(await declared(swap(2, 'avatar_motion: moonwalk')))).toEqual(['avatar', 'avatar_color', 'sprite'])
  const noSprite = ['avatar', 'avatar_color', 'avatar_motion']
  expect(keys(await declared(swap(3, 'avatar_sprite: ../x')))).toEqual(noSprite)
  expect(keys(await declared(swap(3, 'avatar_sprite: assets/../../x.txt')))).toEqual(noSprite)
  expect(keys(await declared(swap(3, `avatar_sprite: ${SPRITE_PATH}`)))).toEqual(noSprite)
  expect(keys(await declared(swap(3, 'avatar_sprite: assets/avatars/missing.txt')))).toEqual(noSprite)
  expect(keys(await declared(DECLARED, SPRITE(['a: #112233'], ['a'.repeat(31)])))).toEqual(noSprite)
  expect(keys(await declared(DECLARED, SPRITE(['a: #112233'], Array.from({ length: 29 }, () => 'a'))))).toEqual(noSprite)
  expect(keys(await declared(DECLARED, SPRITE(['x: blue'], ['xx'])))).toEqual(noSprite)
  expect(keys(await declared(DECLARED, SPRITE([], ['ab'])))).toEqual(noSprite)
  // A link out of the plugin root resolves outside it.
  const escaped = await declared(DECLARED, SPRITE(), f => {
    f.files.set('/etc/sprite.txt', SPRITE())
    f.real.set(SPRITE_PATH, '/etc/sprite.txt')
  })
  expect(keys(escaped)).toEqual(noSprite)
  // Declaring nothing is allowed.
  expect(keys(await declared([]))).toEqual([])
})

test('registry: sprite inlined', async () => {
  const p = await declared(DECLARED)
  expect(p.sprite).toEqual({ rows: ['ab', 'ba'], palette: { a: '#112233', b: '#445566' } })
  expect(JSON.stringify(p)).not.toContain('assets/avatars')
  expect(parseSprite(SPRITE(['a: #112233'], ['a'.repeat(30)]))?.rows[0]).toHaveLength(30)
  expect(parseSprite(SPRITE(['a: #112233'], Array.from({ length: 28 }, () => 'a.')))?.rows).toHaveLength(28)
})

test('registry: a failure publishes null', async () => {
  const f = new Fake()
  for (const k of [...f.files.keys()]) if (k.startsWith(`${ROOT}/agents/`)) f.files.delete(k)
  expect(await publishPersonas(f.host())).toBe(null)
  expect(f.sets).toEqual([{ ref: { plugin: 'marvin', key: 'personas' }, value: null }])
})

/** Answers the module's `$` calls by path suffix, beneath the plugin in an engine test. */
const engineWorld = (on: any, failAgents: boolean) => {
  const registered: string[] = []
  const files: [string, string][] = [
    ['/.claude-plugin/plugin.json', '{ "version": "1.2.3" }'],
    ['/agents/developer.md', persona('developer', 'opus', 'medium', ['avatar: engineer'])],
    [`${REPO}/.marvin/PROJECT-INFO.md`, INFO()],
    [`${REPO}/.marvin/agents/model-profile.md`, PROFILE()],
  ]
  const find = (p: string) => files.find(([k]) => (k.startsWith('/repo') ? p === k : p.endsWith(k)))?.[1]
  on('fs.read', (_: unknown, e: { path: string }) => {
    const t = find(e.path)
    if (t === undefined) throw new Error(`ENOENT: ${e.path}`)
    return { value: t }
  })
  on('fs.list', (_: unknown, e: { path: string }) => {
    if (failAgents || !e.path.endsWith('/agents')) throw new Error(`ENOENT: ${e.path}`)
    return { value: [{ name: 'developer.md', kind: 'file', size: 1, mtimeMs: 0, isLink: false }] }
  })
  on('fs.stat', (_: unknown, e: { path: string }) => ({ value: { kind: 'dir', size: 0, mtimeMs: 0, isLink: false, realPath: e.path } }))
  on('fs.exists', () => ({ value: false }))
  on('fs.write', () => ({ value: undefined }))
  on('session.repo', () => ({ value: { root: REPO, remote: null, internal: false, name: null } }))
  on('session.cwd', () => ({ value: REPO }))
  on('session.id', () => ({ value: 'session-A' }))
  on('process.run', () => ({ value: { exitCode: 128, stdout: '', stderr: 'fatal: not a git repository', isStdoutTruncated: false, isStderrTruncated: false } }))
  on('store.get', () => ({ value: undefined }))
  on('store.set', () => ({ value: undefined }))
  on('tool.register', (_: unknown, e: { name: string }) => (registered.push(e.name), { value: { tool: `mcp__marvin__${e.name}` } }))
  on('command.register', (_: unknown, e: { name: string }) => ({ value: { command: e.name } }))
  on('session.start', (_: unknown, e: { cwd: string }) => ({ cwd: e.cwd }))
  // What marvin writes to its state, seen on the way to the kit's own store beneath.
  const published: unknown[] = []
  on('state.set', (_: unknown, e: { plugin: string; key: string; value: unknown }, next: (e: unknown) => unknown) => {
    if (e.plugin === 'marvin' && e.key === 'personas') published.push(e.value)
    return next(e)
  })
  return { registered, published }
}

test('registry: session start publishes marvin.personas', async ($, on) => {
  const { published } = engineWorld(on, false)
  await $.session.start({ cwd: REPO, surface: 'terminal', isInteractive: true })
  expect(published).toHaveLength(1)
  const value = published[0] as MarvinPersonas | null
  expect(value?.version).toBe('1.2.3')
  expect(value?.profile).toBe('opus')
  expect(value?.personas).toEqual([{ name: 'marvin:developer', tier: 'heavy', model: 'Opus 5.5', effort: 'medium', gate: 'build', avatar: 'engineer' }])
})

test('registry: a failed read publishes null and the questions sidebar still starts', async ($, on) => {
  const { registered, published } = engineWorld(on, true)
  await $.session.start({ cwd: REPO, surface: 'terminal', isInteractive: true })
  expect(published).toEqual([null])
  expect(registered).toEqual(['questions_open', 'questions_get', 'questions_list', 'questions_resolve', 'questions_adopt'])
})

test('registry: register still hooks one session.start', () => {
  const hooked: unknown[] = []
  register(((event: unknown) => (hooked.push(event), { catch: () => undefined })) as never, {})
  expect(hooked.filter(e => e === 'session.start')).toHaveLength(1)
})
