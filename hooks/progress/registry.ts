// The persona registry: at session start (and again on every reload) marvin's module reads its own
// `agents/*.md` frontmatter and the project's active model profile, and publishes `marvin.personas`,
// the one value the optional marvin-progress mod reads (it parses no kit file). Tier, model and effort
// come from the active profile's table; gate and vocabularies from contract.ts; avatar fields only when
// valid, one at a time; a sprite inlined, never as a path. Any failure publishes null.
import type { EngineInterface } from 'claude-code'

import type { MarvinPersona, MarvinPersonas, MarvinSprite } from '../../types'
import { COSTUMES, GATE_OF, MOTIONS, PERSONAS, RUNGS, STEP_TEXT, type Tier } from './contract'

export type RegistryHost = Pick<EngineInterface, 'fs' | 'session' | 'state' | 'plugin'>

export const SPRITE_MAX_W = 30
export const SPRITE_MAX_H = 28
const SPRITE_MAX_BYTES = 8192
const HEX = /^#[0-9A-Fa-f]{6}$/
const NAME = /^[a-z][a-z0-9-]*$/

/** One row of a profile table: its tier (by the label's leading word) and its cells. */
export type ProfileRow = { label: string; tier: Tier; model: string; effort: string; personas: string }

const trimSlash = (p: string) => p.replace(/[\\/]+$/, '')
const norm = (p: string) => trimSlash(p.replace(/\\/g, '/'))
const unquote = (cell: string) => cell.replace(/^`+|`+$/g, '').trim()

// ── frontmatter ──────────────────────────────────────────────────────────────

/** A YAML scalar as these flat keys use it: quoted, or plain up to a ` #` comment (a bare `#...` is a comment). */
const scalar = (raw: string): string => {
  const s = raw.trim()
  const dq = /^"((?:[^"\\]|\\.)*)"\s*(?:#.*)?$/.exec(s)
  if (dq) return dq[1]!.replace(/\\(.)/g, '$1')
  const sq = /^'((?:[^']|'')*)'\s*(?:#.*)?$/.exec(s)
  if (sq) return sq[1]!.replace(/''/g, "'")
  if (s.startsWith('#')) return ''
  return s.replace(/\s+#.*$/, '').trim()
}

/** The flat `key: value` lines between a file's opening `---` and the next; null when there is none. */
export const frontmatter = (text: string): Record<string, string> | null => {
  const lines = text.split(/\r?\n/)
  if (lines[0]?.trim() !== '---') return null
  const out: Record<string, string> = {}
  for (const line of lines.slice(1)) {
    if (line.trim() === '---') return out
    const m = /^([A-Za-z_][A-Za-z0-9_]*):(?:\s(.*))?$/.exec(line)
    if (m && !(m[1]! in out)) out[m[1]!] = scalar(m[2] ?? '')
  }
  return null
}

// ── the model profile ────────────────────────────────────────────────────────

const LABEL_TIER: Readonly<Record<string, Tier>> = { orchestrator: 'orchestrator', heavy: 'heavy', small: 'small', micro: 'micro', frontier: 'frontier' }
const leadingWord = (label: string) => (/[A-Za-z]+/.exec(label)?.[0] ?? '').toLowerCase()

/**
 * Every profile table in model-profile.md, by profile name (the first word after `## Profile:`); a table
 * under no Profile heading (an older single target-set table) is under ''. A table counts when its header
 * names Tier, Model and Personas columns (any order, any case); the first such table of a name stands.
 */
export const parseProfiles = (text: string): Map<string, ProfileRow[]> => {
  const out = new Map<string, ProfileRow[]>()
  let name = ''
  let cols: { tier: number; model: number; effort: number; personas: number } | null = null
  let rows: ProfileRow[] | null = null
  for (const line of text.split(/\r?\n/)) {
    const h = /^##\s+Profile:\s*`?([A-Za-z0-9_-]+)/i.exec(line)
    if (h || /^#{1,2}\s/.test(line)) {
      name = h ? h[1]!.toLowerCase() : ''
      cols = null
      rows = null
      continue
    }
    if (!line.trim().startsWith('|')) {
      cols = null
      rows = null
      continue
    }
    const cells = line.trim().replace(/^\|/, '').replace(/\|$/, '').split('|').map(c => c.trim())
    if (cols === null && rows === null) {
      const head = cells.map(c => c.toLowerCase())
      const at = (word: string) => head.findIndex(c => c.includes(word))
      const found = { tier: at('tier'), model: at('model'), effort: at('effort'), personas: at('persona') }
      if (!out.has(name) && found.tier >= 0 && found.model >= 0 && found.personas >= 0) {
        cols = found
        rows = []
        out.set(name, rows)
      } else {
        rows = [] // a table that is not a profile's: skip its rows
      }
      continue
    }
    if (cols === null || rows === null || cells.every(c => /^:?-+:?$/.test(c))) continue
    const label = cells[cols.tier] ?? ''
    rows.push({
      label,
      tier: LABEL_TIER[leadingWord(label)] ?? 'other',
      model: unquote(cells[cols.model] ?? ''),
      effort: cols.effort >= 0 ? (cells[cols.effort] ?? '') : '',
      personas: cells[cols.personas] ?? '',
    })
  }
  return out
}

/** A Personas cell, with "as in `<profile>`" taken from that profile's row of the same tier. */
const personasCell = (row: ProfileRow, all: Map<string, ProfileRow[]>): string => {
  const ref = /^as in `?([A-Za-z0-9_-]+)`?/i.exec(row.personas)
  if (!ref) return row.personas
  return all.get(ref[1]!.toLowerCase())?.find(r => leadingWord(r.label) === leadingWord(row.label))?.personas ?? ''
}

/** Whether a Personas cell names the persona: `marvin:<name>`, "validators" for `validator-*`, or a rung in prose. */
const names = (cell: string, n: string): boolean => {
  for (const m of cell.matchAll(/marvin:([a-z][a-z0-9-]*[a-z0-9])/g)) if (m[1] === n) return true
  if (n.startsWith('validator-') && /\bvalidators\b/i.test(cell)) return true
  // `escalation-high/-xhigh/-max` names three rungs; `escalation-small-xhigh` one.
  for (const m of cell.matchAll(/`escalation-([a-z0-9-]+(?:\/-[a-z0-9-]+)*)`/g)) {
    if (m[1]!.split('/-').some(r => `escalation-${r}` === n)) return true
  }
  return false
}

/** Tier from a frontmatter model alone: escalation rungs are the ladder, escalation-frontier the frontier. */
export const prefixTier = (n: string, model: string): Tier => {
  if (n === 'escalation-frontier') return 'frontier'
  if (n.startsWith('escalation-')) return 'ladder'
  const m = model.toLowerCase().replace(/^claude-/, '')
  return m.startsWith('opus') ? 'heavy' : m.startsWith('sonnet') ? 'small' : m.startsWith('haiku') ? 'micro' : m.startsWith('fable') ? 'ladder' : 'other'
}

const firstTicked = (cell: string) => /`([^`]+)`/.exec(cell)?.[1] ?? ''
const isNone = (model: string) => /^(none|—|-|)$/i.test(model.trim())

/** Tier, model and effort: from the profile row naming the persona, else from its own frontmatter. */
const resolve = (n: string, fm: Record<string, string>, rows: ProfileRow[] | null, all: Map<string, ProfileRow[]>) => {
  const model = fm.model ?? ''
  const row = rows?.find(r => names(personasCell(r, all), n))
  if (row === undefined) return { tier: prefixTier(n, model), model, effort: fm.effort ?? '' }
  const tier: Tier = n.startsWith('escalation-') && n !== 'escalation-frontier' ? 'ladder' : row.tier
  return { tier, model: isNone(row.model) ? model : row.model, effort: fm.effort || firstTicked(row.effort) }
}

async function readOr($: RegistryHost, path: string): Promise<string | null> {
  try {
    return await $.fs.read(path)
  } catch {
    return null
  }
}

/** The repository root (the main working tree, where `.marvin/` is committed), else the working directory. */
async function projectRoot($: RegistryHost): Promise<string> {
  try {
    const repo = await $.session.repo()
    if (repo?.root) return trimSlash(repo.root)
  } catch {
    // Not in a repository: the working directory.
  }
  return trimSlash(await $.session.cwd())
}

/** The active profile's rows: PROJECT-INFO's `model_profile` (absent = `opus`); none when either file is unreadable. */
async function activeProfile($: RegistryHost): Promise<{ profile: string; rows: ProfileRow[] | null; all: Map<string, ProfileRow[]> }> {
  const none = { profile: '', rows: null, all: new Map<string, ProfileRow[]>() }
  let base: string
  try {
    base = await projectRoot($)
  } catch {
    return none
  }
  const info = await readOr($, `${base}/.marvin/PROJECT-INFO.md`)
  const text = await readOr($, `${base}/.marvin/agents/model-profile.md`)
  if (info === null || text === null) return none
  const want = (frontmatter(info)?.model_profile || 'opus').toLowerCase()
  const all = parseProfiles(text)
  const rows = all.get(want) ?? (all.size === 1 ? all.get('') : undefined)
  return rows === undefined ? none : { profile: want, rows, all }
}

// ── sprites ──────────────────────────────────────────────────────────────────

/**
 * A sprite file: palette lines `<char>: #RRGGBB` first, one blank line, then the rows (one character a cell,
 * a character with no palette line drawn empty). Null past 30 wide or 28 tall, or with any palette line not hex.
 */
export const parseSprite = (text: string): MarvinSprite | null => {
  const lines = text.replace(/\r\n/g, '\n').split('\n')
  while (lines.length > 0 && lines[lines.length - 1] === '') lines.pop()
  const blank = lines.indexOf('')
  if (blank < 1) return null
  const palette: Record<string, string> = {}
  for (const line of lines.slice(0, blank)) {
    const m = /^(\S): (#[0-9A-Fa-f]{6})$/u.exec(line)
    if (!m || m[1]! in palette) return null
    palette[m[1]!] = m[2]!
  }
  const rows = lines.slice(blank + 1)
  if (rows.length === 0 || rows.length > SPRITE_MAX_H) return null
  if (rows.some(r => [...r].length === 0 || [...r].length > SPRITE_MAX_W)) return null
  return { rows, palette }
}

/** A plugin-root-relative sprite, read only when it lands (links resolved) under the plugin root. */
async function loadSprite($: RegistryHost, rel: string, root: string, realRoot: string): Promise<MarvinSprite | null> {
  if (rel === '' || /^([\\/]|[A-Za-z]:)/.test(rel) || rel.split(/[\\/]/).includes('..')) return null
  try {
    const st = await $.fs.stat(`${root}/${rel}`, { resolve: true })
    const real = st.realPath === undefined ? '' : norm(st.realPath)
    if (st.kind !== 'file' || st.size > SPRITE_MAX_BYTES || !real.startsWith(`${realRoot}/`)) return null
    return parseSprite(await $.fs.read(st.realPath!))
  } catch {
    return null
  }
}

// ── the registry ─────────────────────────────────────────────────────────────

async function personaOf(
  $: RegistryHost,
  text: string,
  file: string,
  root: string,
  realRoot: string | null,
  profile: { rows: ProfileRow[] | null; all: Map<string, ProfileRow[]> },
): Promise<MarvinPersona | null> {
  const fm = frontmatter(text)
  const n = fm?.name || file.replace(/\.md$/, '')
  if (fm === null || !NAME.test(n)) return null
  const name = `marvin:${n}`
  const out: MarvinPersona = { name, ...resolve(n, fm, profile.rows, profile.all), gate: GATE_OF[name] ?? null }
  if (fm.avatar !== undefined && COSTUMES.includes(fm.avatar)) out.avatar = fm.avatar
  if (fm.avatar_color !== undefined && HEX.test(fm.avatar_color)) out.avatar_color = fm.avatar_color
  if (fm.avatar_motion !== undefined && MOTIONS.includes(fm.avatar_motion)) out.avatar_motion = fm.avatar_motion
  if (fm.avatar_sprite !== undefined && realRoot !== null) {
    const sprite = await loadSprite($, fm.avatar_sprite, root, realRoot)
    if (sprite !== null) out.sprite = sprite
  }
  return out
}

async function buildPersonas($: RegistryHost): Promise<MarvinPersonas | null> {
  const root = trimSlash($.plugin.root)
  const manifest = await readOr($, `${root}/.claude-plugin/plugin.json`)
  let version = ''
  try {
    const v = manifest === null ? undefined : (JSON.parse(manifest) as { version?: unknown }).version
    if (typeof v === 'string') version = v
  } catch {
    // An unreadable manifest leaves the version empty.
  }
  let realRoot: string | null = null
  try {
    const st = await $.fs.stat(root, { resolve: true })
    realRoot = st.realPath === undefined ? null : norm(st.realPath)
  } catch {
    // No sprite is read without the resolved root.
  }
  const profile = await activeProfile($)
  const files = (await $.fs.list(`${root}/agents`)).filter(f => f.kind === 'file' && f.name.endsWith('.md')).map(f => f.name)
  const personas: MarvinPersona[] = []
  for (const file of files.sort()) {
    const text = await readOr($, `${root}/agents/${file}`)
    const p = text === null ? null : await personaOf($, text, file, root, realRoot, profile)
    if (p !== null && !personas.some(x => x.name === p.name)) personas.push(p)
  }
  if (personas.length === 0) return null
  const rank = (name: string) => (PERSONAS.includes(name) ? PERSONAS.indexOf(name) : PERSONAS.length)
  personas.sort((a, b) => rank(a.name) - rank(b.name) || a.name.localeCompare(b.name))
  return { version, profile: profile.profile, personas, rungs: [...RUNGS], costumes: [...COSTUMES], motions: [...MOTIONS], step_text: STEP_TEXT }
}

/** Builds and publishes `marvin.personas`; null (also published) on any failure. Never throws. */
export async function publishPersonas($: RegistryHost): Promise<MarvinPersonas | null> {
  let value: MarvinPersonas | null = null
  try {
    value = await buildPersonas($)
  } catch {
    value = null
  }
  try {
    await $.state.set({ plugin: 'marvin', key: 'personas' } as const, value)
  } catch {
    // The sidebar goes on without the registry.
  }
  return value
}
