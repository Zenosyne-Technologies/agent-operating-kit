// The question store: one file per question, `<worktree>/.marvin/questions/Q<n>.md`,
// a fixed frontmatter key set this module writes and parses itself, then the
// context body. Numbers are project-wide; a fingerprint (HMAC-SHA256 under a key
// kept in this plugin's store, never in the repo) says the file is as written.
import type { EngineInterface } from 'claude-code'

export type Host = Pick<EngineInterface, 'fs' | 'process' | 'store' | 'session' | 'clock'>

export type Option = { label: string; detail: string }

/** The lifecycle steps a question can come from, in order. */
export const STEPS = ['plan', 'build', 'validate', 'docs', 'release'] as const

/** Where a question came from: display-only, nothing routes on it. */
export type Origin = {
  issue?: string
  issueTitle?: string
  issueUrl?: string
  step?: (typeof STEPS)[number]
  agent?: string
  sessionTitle?: string
}

export type Question = Origin & {
  q: number
  status: 'open' | 'gate' | 'answered'
  brief: string
  askedBy: string
  epic?: string
  opened: string
  options: Option[]
  suggested: number
  answered?: string
  answeredAt?: string
  /** On an answered file only: `worktreeTag` of the worktree it was answered in, and the answer's time in ms. */
  answeredIn?: string
  answeredMs?: number
  fp: string
  context: string
  worktree: string
  /** Where the file lives: 'home' (the session's worktree), a path relative to home's top level when inside it, else absolute. */
  location: string
  /**
   * The epic of the fleet child whose worktree holds the file (`fleetChildEpic` of that worktree's marker), else
   * absent. A question whose `epic` is it is a fleet child's epic question: E-relay at the master is its only route.
   */
  fleetEpic?: string
  /** A fleet child's epic question seen from a session that is neither that child nor a fleet master: answered at the master. */
  relayOnly: boolean
  trusted: boolean
}

export type OpenInput = Origin & {
  brief: string
  context: string
  options: Option[]
  suggested: number
  epic?: string
  gate?: boolean
}

export const QUESTIONS_DIR = '.marvin/questions'
// At most six digits: a number stays a safe integer below MAX_Q.
const FILE = /^Q([1-9][0-9]{0,5})\.md$/
const CLAIM = /^Q([1-9][0-9]{0,5})$/
const MAX_Q = 999999
const CLAIM_DIR = 'marvin-questions'
const FP_KEY = 'questions.fpKey'
const STATUSES = ['open', 'gate', 'answered'] as const
export const EPIC = /^[A-Za-z][A-Za-z0-9]*-[0-9]+$/
/** A display-only issue: a tracker key (AOS-291) or a bare issue number (GitHub: 42). `epic` routes, so it keeps EPIC. */
export const ISSUE = /^([A-Za-z][A-Za-z0-9]*-)?[0-9]+$/
const CLAIM_TRIES = 20

/**
 * The secret patterns a question's text is refused on: [id, the name a refusal reports, pattern].
 * The ids are scripts/lib/secret-patterns.txt's, which the agentic lint reads; the patterns are its EREs
 * in JS syntax. Change both together: the store test and scripts/test-agentic-lint.sh compare the ids.
 */
const SECRETS: readonly (readonly [string, string, RegExp])[] = [
  ['sk-', 'sk-', /sk-[A-Za-z0-9]{16,}/],
  ['ghp_', 'ghp_', /ghp_[A-Za-z0-9]{20,}/],
  ['github_pat_', 'github_pat_', /github_pat_[A-Za-z0-9_]{22,}/],
  ['glpat-', 'glpat-', /glpat-[A-Za-z0-9_-]{20,}/],
  ['xox', 'xox', /xox[abeoprs]-[A-Za-z0-9]/],
  ['AKIA', 'AKIA', /AKIA[0-9A-Z]{16}/],
  ['AIza', 'AIza', /AIza[0-9A-Za-z_-]{35}/],
  ['jwt', 'jwt', /eyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}/],
  ['pem', 'private key', /-----BEGIN [A-Z ]*PRIVATE KEY-----/],
  ['assign', 'password|secret|token', /(password|secret|token)\s*[:=]\s*\S+/i],
]

/** The ids of the secret patterns, in order: the same set as scripts/lib/secret-patterns.txt. */
export const SECRET_IDS: readonly string[] = SECRETS.map(([id]) => id)

export const AGENT = /^(orchestrator|marvin:[a-z0-9][a-z0-9-]*)$/
export const AGENT_MAX = 40
/**
 * The longest brief questions_open takes (questions.md says the same; scripts/test-agentic-lint.sh pins the two).
 * A brief is the card's title line, `Q<n> <brief>`: the narrowest Questions pane seen in use held about 45
 * characters on that line, and `Q<n> ` takes 4 or 5 of them. The longer "what" belongs in the context.
 */
export const BRIEF_MAX = 40
const URL_MAX = 300
const ISSUE_TITLE_MAX = 80
const SESSION_TITLE_MAX = 60

/** Why an origin is refused, else null: a tracker key, an https url, a known step and agent, bounded titles. */
export function originProblem(o: Origin): string | null {
  if (o.issue !== undefined && !ISSUE.test(o.issue)) return 'issue must be a tracker key (AOS-291) or an issue number (42)'
  if (o.issueUrl !== undefined && !(o.issueUrl.length <= URL_MAX && /^https:\/\/[^\s\x00-\x1f\x7f]+$/.test(o.issueUrl))) {
    return `issue_url must be an https URL of at most ${URL_MAX} characters`
  }
  if (o.issueUrl !== undefined && /^https:\/\/[^/?#]*@/.test(o.issueUrl)) return 'issue_url must not carry userinfo (user:pass@host)'
  if (o.step !== undefined && !STEPS.includes(o.step)) return `step must be one of ${STEPS.join(', ')}`
  if (o.agent !== undefined && !(o.agent.length <= AGENT_MAX && AGENT.test(o.agent))) {
    return `agent must be orchestrator or marvin:<persona> (at most ${AGENT_MAX} characters)`
  }
  if (o.issueTitle !== undefined && o.issueTitle.length > ISSUE_TITLE_MAX) return `issue_title must be at most ${ISSUE_TITLE_MAX} characters`
  if (o.sessionTitle !== undefined && o.sessionTitle.length > SESSION_TITLE_MAX) {
    return `session_title must be at most ${SESSION_TITLE_MAX} characters`
  }
  return null
}

/** The origin keys a value has set, nothing else of it. */
export const originOf = ({ issue, issueTitle, issueUrl, step, agent, sessionTitle }: Origin): Origin => ({
  ...(issue === undefined ? {} : { issue }),
  ...(issueTitle === undefined ? {} : { issueTitle }),
  ...(issueUrl === undefined ? {} : { issueUrl }),
  ...(step === undefined ? {} : { step }),
  ...(agent === undefined ? {} : { agent }),
  ...(sessionTitle === undefined ? {} : { sessionTitle }),
})

/** The name of the first secret pattern the text matches, else null; never the match. */
export const secretHit = (text: string): string | null => SECRETS.find(([, , re]) => re.test(text))?.[1] ?? null

// ── git and the worktrees ────────────────────────────────────────────────────

const isAbsolute = (p: string) => p.startsWith('/') || p.startsWith('\\\\') || /^[A-Za-z]:[\\/]/.test(p)
/** The one path normaliser every comparison of worktree paths goes through: forward slashes, no trailing slash. */
export const norm = (p: string) => p.replace(/\\/g, '/').replace(/\/+$/, '')

/** A question number from a name match: a safe integer from 1 to MAX_Q, else null. */
const numberIn = (m: RegExpExecArray | null): number | null => {
  const n = m ? Number(m[1]) : Number.NaN
  return Number.isSafeInteger(n) && n >= 1 && n <= MAX_Q ? n : null
}

function git($: Host, args: string[], cwd?: string, timeoutMs?: number) {
  const init = { ...(cwd === undefined ? {} : { cwd }), ...(timeoutMs === undefined ? {} : { timeoutMs }) }
  return $.process.run(['git', ...args], Object.keys(init).length === 0 ? undefined : init)
}

export async function currentRoot($: Host, timeoutMs?: number): Promise<string> {
  // Anchored to the session's root, never the shell's cwd: a `cd` must not move the questions folder.
  const from = norm(await $.session.root())
  const r = await git($, ['rev-parse', '--show-toplevel'], from, timeoutMs)
  const root = r.stdout.trim()
  if (r.exitCode !== 0 || root === '') throw new Error(`not inside a git work tree: ${from}`)
  return root
}

/** `git rev-parse <flag>` run in the root, a relative answer resolved against it; null when git fails. */
export async function gitPath($: Host, flag: string, root: string): Promise<string | null> {
  const r = await git($, ['rev-parse', flag], root)
  const p = r.stdout.trim()
  if (r.exitCode !== 0 || p === '') return null
  return isAbsolute(p) ? p : `${root}/${p}`
}

/** A worktree's marker: its role, a child's epic, and whether it runs sub-sessions (`sub`) or a fleet. */
export type FleetMarker = { role: 'master' | 'child' | ''; epic?: string; mode: 'fleet' | 'sub' }

/**
 * The fleet marker, read as `mh_fleet_role` in scripts/lib/marvin-hook-lib.sh reads it:
 * `<git-dir>/marvin-fleet`, never followed when a symlink, its first 4 KiB, CR dropped;
 * `role=` and `epic=` start the line with no whitespace around `=`, the first match
 * wins, and a child's epic must look like a tracker key or there is none. A `mode=sub`
 * line exactly, on ANY line (`grep -qx`, as the kit and the progress contract read it),
 * is sub-session mode; no such line is fleet, whatever other `mode=` lines say.
 */
async function fleet($: Host, root: string): Promise<FleetMarker> {
  const none: FleetMarker = { role: '', mode: 'fleet' }
  const gd = await gitPath($, '--git-dir', root)
  if (gd === null) return none
  const marker = `${gd}/marvin-fleet`
  const stat = await $.fs.stat(marker).catch(() => undefined)
  if (stat === undefined || stat.isLink || stat.kind !== 'file') return none
  const body = await $.fs.read(marker).catch(() => '')
  const head = new TextDecoder().decode(new TextEncoder().encode(typeof body === 'string' ? body : '').slice(0, 4096))
  const lines = head.replace(/\r/g, '').split('\n')
  const value = (key: string) => lines.find(l => l.startsWith(`${key}=`))?.slice(key.length + 1)
  const role = value('role')
  const mode = lines.some(l => l === 'mode=sub') ? 'sub' : 'fleet'
  if (role === 'master') return { role, mode }
  if (role !== 'child') return { role: '', mode }
  const epic = value('epic')
  return epic !== undefined && EPIC.test(epic) ? { role, epic, mode } : { role, mode }
}

/** A worktree's marker (the current one when no root is given), from `<git-dir>/marvin-fleet`; throws outside git when no root is given. */
export async function fleetMarker($: Host, root?: string): Promise<FleetMarker> {
  return fleet($, root ?? (await currentRoot($)))
}

/** This worktree's fleet role, from `<git-dir>/marvin-fleet`; '' when none. */
export async function fleetRole($: Host): Promise<'master' | 'child' | ''> {
  return (await fleet($, await currentRoot($))).role
}

/**
 * The one rule for a fleet child's epic: the epic a `role=child` marker carries in a FLEET
 * (`mode=fleet`), else undefined. A question carrying it is a fleet child's epic question,
 * answered only by E-relay at the master; a `mode=sub` child has none (sub-sessions have no E-relay).
 */
export const fleetChildEpic = (m: FleetMarker): string | undefined => (m.role === 'child' && m.mode === 'fleet' ? m.epic : undefined)

/** Every worktree of the repository (`git worktree list --porcelain`), bare ones left out. */
async function allWorktrees($: Host, root: string, timeoutMs?: number): Promise<string[]> {
  const r = await git($, ['worktree', 'list', '--porcelain'], root, timeoutMs)
  if (r.exitCode !== 0) return [root]
  const found: string[] = []
  for (const block of r.stdout.replace(/\r/g, '').split(/\n\n+/)) {
    const lines = block.split('\n')
    const path = lines.find(l => l.startsWith('worktree '))?.slice('worktree '.length)
    if (path !== undefined && path !== '' && !lines.includes('bare')) found.push(path)
  }
  return found.length > 0 ? found : [root]
}

/** Every worktree of the repository this session runs in (the guard protects all of them); throws outside git. */
export async function everyWorktree($: Host, timeoutMs?: number): Promise<string[]> {
  return allWorktrees($, await currentRoot($, timeoutMs), timeoutMs)
}

/**
 * A worktree in scope. `childEpic` is the epic of a child's marker (it picks the copy to show);
 * `location` is how a row names it (see `locationOf`); `fleetEpic` is the marker's `fleetChildEpic`
 * (a fleet child's, never a mode=sub child's), which every question read there carries; `isRelayOnly`,
 * set only off home and when this session is no fleet master, makes that epic's questions read-only
 * here (answered only at the master).
 */
type Place = { worktree: string; location: string; childEpic?: string; fleetEpic?: string; isRelayOnly?: true }

/** 'home' for home itself, the path relative to home's top level when inside it, else the normalised absolute path. */
const locationOf = (home: string, worktree: string): string => {
  const at = norm(worktree)
  if (at === home) return 'home'
  return at.startsWith(`${home}/`) ? at.slice(home.length + 1) : at
}

const homePlace = (root: string): Place => ({ worktree: root, location: 'home' })

/**
 * The worktrees whose questions this session lists and reads: home (the
 * session root's worktree) first, then every other non-bare worktree of the
 * repository. Each marker is read once here; one that cannot be read counts as
 * none, so a removed or broken worktree never fails the listing.
 */
async function scope($: Host): Promise<{ root: string; places: Place[] }> {
  const root = await currentRoot($)
  const home = norm(root)
  const none: FleetMarker = { role: '', mode: 'fleet' }
  const others = (await allWorktrees($, root)).filter(w => norm(w) !== home)
  const [own, ...markers] = await Promise.all([root, ...others].map(w => fleet($, w).catch(() => none)))
  const isMaster = own!.role === 'master'
  const places: Place[] = [root, ...others].map((worktree, i) => {
    const marker = i === 0 ? own! : markers[i - 1]!
    const childEpic = marker.role === 'child' ? marker.epic : undefined
    const place: Place = { worktree, location: locationOf(home, worktree) }
    if (childEpic === undefined) return place
    const fleetEpic = fleetChildEpic(marker)
    if (fleetEpic === undefined) return { ...place, childEpic }
    // Relay-only: a fleet child's epic (never a mode=sub child's), seen off home by a session that is no master.
    return i === 0 || isMaster ? { ...place, childEpic, fleetEpic } : { ...place, childEpic, fleetEpic, isRelayOnly: true }
  })
  return { root, places }
}

/** The worktrees whose questions this session lists and reads (see `scope`). */
export async function worktrees($: Host): Promise<string[]> {
  return (await scope($)).places.map(p => p.worktree)
}

/**
 * Of the copies of one question (numbers are claim-unique, so two files of one
 * number are copies), the one to show and act on: the child worktree whose
 * marker epic is the question's epic; else the current root; else the first.
 */
function preferred<T extends { worktree: string; epic?: string | undefined }>(copies: T[], places: Place[], root: string): T {
  const epicOf = new Map(places.map(p => [p.worktree, p.childEpic]))
  return (
    copies.find(c => c.epic !== undefined && epicOf.get(c.worktree) === c.epic) ??
    copies.find(c => c.worktree === root) ??
    copies[0]!
  )
}

const folder = (worktree: string) => `${worktree}/${QUESTIONS_DIR}`
const fileOf = (worktree: string, q: number) => `${folder(worktree)}/Q${q}.md`

/**
 * The worktree's questions folder and where it really is, when `.marvin` and
 * `.marvin/questions` are each a real directory (no link) landing exactly at
 * `<the worktree's real path>/…`, or are not there yet; null otherwise, so no
 * read, write or delete follows a link out of the worktree.
 */
async function safeFolder($: Host, worktree: string): Promise<{ dir: string; real: string } | null> {
  const root = await $.fs.stat(worktree, { resolve: true }).catch(() => undefined)
  if (root?.realPath === undefined || root.kind !== 'dir') return null
  const realRoot = norm(root.realPath)
  const found = { dir: folder(worktree), real: `${realRoot}/${QUESTIONS_DIR}` }
  for (const rel of ['.marvin', QUESTIONS_DIR]) {
    const s = await $.fs.stat(`${worktree}/${rel}`, { resolve: true }).catch(() => undefined)
    if (s === undefined) return found
    if (s.isLink || s.kind !== 'dir' || s.realPath === undefined || norm(s.realPath) !== `${realRoot}/${rel}`) return null
  }
  return found
}

async function numbersIn($: Host, worktree: string): Promise<number[]> {
  const safe = await safeFolder($, worktree)
  const entries = safe === null ? [] : await $.fs.list(safe.dir).catch(() => [])
  return entries.flatMap(e => {
    const n = e.kind === 'file' ? numberIn(FILE.exec(e.name)) : null
    return n === null ? [] : [n]
  })
}

/**
 * The project's number claims: `<git common dir>/marvin-questions/Q<n>`, one
 * folder every worktree of the repository shares, never committed. A number is
 * claimed there before its file is written, and a claimed number is never reused.
 */
async function claimFolder($: Host, root: string): Promise<string> {
  const common = await gitPath($, '--git-common-dir', root)
  if (common === null) throw new Error('git has no common dir here')
  const dir = `${common}/${CLAIM_DIR}`
  const s = await $.fs.stat(dir).catch(() => undefined)
  if (s !== undefined && (s.isLink || s.kind !== 'dir')) throw new Error(`${CLAIM_DIR} in the git dir is not a plain folder`)
  return dir
}

/** One past the highest number claimed, in any worktree's folder, or in HEAD. */
async function nextNumber($: Host, root: string, claims: string): Promise<number> {
  const seen = (await Promise.all((await allWorktrees($, root)).map(w => numbersIn($, w)))).flat()
  for (const e of await $.fs.list(claims).catch(() => [])) {
    const n = e.kind === 'file' ? numberIn(CLAIM.exec(e.name)) : null
    if (n !== null) seen.push(n)
  }
  const head = await git($, ['ls-tree', '--name-only', 'HEAD', `${QUESTIONS_DIR}/`], root)
  if (head.exitCode === 0) {
    for (const line of head.stdout.split(/\r?\n/)) {
      const n = numberIn(FILE.exec(line.slice(line.lastIndexOf('/') + 1)))
      if (n !== null) seen.push(n)
    }
  }
  return Math.max(0, ...seen) + 1
}

type Located = { worktree: string; place: Place; path: string; real: string }

/** Where Q<q> is among the places, a plain file in a safe folder; of several copies, the preferred one. */
async function locateIn($: Host, q: number, places: Place[], root: string): Promise<Located | null> {
  if (!Number.isSafeInteger(q) || q < 1 || q > MAX_Q) return null
  const copies: (Located & { epic?: string | undefined })[] = []
  for (const place of places) {
    const { worktree } = place
    const safe = await safeFolder($, worktree)
    if (safe === null) continue
    const path = `${safe.dir}/Q${q}.md`
    const stat = await $.fs.stat(path).catch(() => undefined)
    if (stat !== undefined && stat.kind === 'file' && !stat.isLink) copies.push({ worktree, place, path, real: `${safe.real}/Q${q}.md` })
  }
  if (copies.length <= 1) return copies[0] ?? null
  for (const c of copies) {
    const text = await $.fs.read(c.path).catch(() => undefined)
    c.epic = typeof text === 'string' ? parse(text).fields.epic : undefined
  }
  const { epic: _epic, ...at } = preferred(copies, places, root)
  return at
}

async function locate($: Host, q: number): Promise<Located | null> {
  const { root, places } = await scope($)
  return locateIn($, q, places, root)
}

// ── frontmatter ──────────────────────────────────────────────────────────────

/** A YAML double-quoted scalar: escapes keep it on one line and round-trip every string. */
const quote = (s: string): string => {
  let out = '"'
  for (let i = 0; i < s.length; i++) {
    const c = s.charCodeAt(i)
    const ch = s[i]!
    const isLead = c >= 0xd800 && c <= 0xdbff
    const isTrail = c >= 0xdc00 && c <= 0xdfff
    if (isLead && i + 1 < s.length && s.charCodeAt(i + 1) >= 0xdc00 && s.charCodeAt(i + 1) <= 0xdfff) {
      out += ch + s[++i]
    } else if (ch === '\\') out += '\\\\'
    else if (ch === '"') out += '\\"'
    else if (ch === '\n') out += '\\n'
    else if (ch === '\t') out += '\\t'
    else if (ch === '\r') out += '\\r'
    else if (c < 0x20 || c === 0x7f || c === 0x85) out += `\\x${c.toString(16).padStart(2, '0')}`
    else if (c === 0x2028 || c === 0x2029 || c === 0xfeff || isLead || isTrail) out += `\\u${c.toString(16).padStart(4, '0')}`
    else out += ch
  }
  return `${out}"`
}

const SIMPLE: Record<string, string> = {
  '0': '\0', a: '\x07', b: '\b', t: '\t', '\t': '\t', n: '\n', v: '\v', f: '\f', r: '\r', e: '\x1b',
  ' ': ' ', '"': '"', '/': '/', '\\': '\\', N: '\x85', _: '\xa0', L: ' ', P: ' ',
}
const HEX_LEN: Record<string, number> = { x: 2, u: 4, U: 8 }

/** Reads a double-quoted scalar back; null when it is not one. */
const unquote = (raw: string): string | null => {
  const s = raw.trimEnd()
  if (s.length < 2 || s[0] !== '"' || s[s.length - 1] !== '"') return null
  let out = ''
  for (let i = 1; i < s.length - 1; i++) {
    const ch = s[i]!
    if (ch === '"') return null
    if (ch !== '\\') {
      out += ch
      continue
    }
    const esc = s[++i]
    if (esc === undefined || i >= s.length - 1) return null
    const len = HEX_LEN[esc]
    if (len !== undefined) {
      const hex = s.slice(i + 1, i + 1 + len)
      if (!/^[0-9A-Fa-f]+$/.test(hex) || hex.length !== len) return null
      const code = parseInt(hex, 16)
      // Past the last code point `fromCodePoint` throws: the scalar is not one this module wrote.
      if (code > 0x10ffff) return null
      out += code <= 0xffff ? String.fromCharCode(code) : String.fromCodePoint(code)
      i += len
    } else if (SIMPLE[esc] !== undefined) out += SIMPLE[esc]
    else return null
  }
  return out
}

type Fields = Omit<Question, 'fp' | 'context' | 'worktree' | 'location' | 'fleetEpic' | 'relayOnly' | 'trusted'>

const frontmatter = (f: Fields, fp?: string): string => {
  const lines = [`q: ${f.q}`, `status: ${f.status}`, `brief: ${quote(f.brief)}`, `asked_by: ${quote(f.askedBy)}`]
  if (f.epic !== undefined) lines.push(`epic: ${quote(f.epic)}`)
  if (f.issue !== undefined) lines.push(`issue: ${quote(f.issue)}`)
  if (f.issueTitle !== undefined) lines.push(`issue_title: ${quote(f.issueTitle)}`)
  if (f.issueUrl !== undefined) lines.push(`issue_url: ${quote(f.issueUrl)}`)
  if (f.step !== undefined) lines.push(`step: ${quote(f.step)}`)
  if (f.agent !== undefined) lines.push(`agent: ${quote(f.agent)}`)
  if (f.sessionTitle !== undefined) lines.push(`session_title: ${quote(f.sessionTitle)}`)
  lines.push(`opened: ${quote(f.opened)}`, 'options:')
  for (const o of f.options) lines.push(`  - label: ${quote(o.label)}`, `    detail: ${quote(o.detail)}`)
  lines.push(`suggested: ${f.suggested}`)
  if (f.answered !== undefined) lines.push(`answered: ${quote(f.answered)}`)
  if (f.answeredAt !== undefined) lines.push(`answered_at: ${quote(f.answeredAt)}`)
  if (f.answeredIn !== undefined) lines.push(`answered_in: ${quote(f.answeredIn)}`)
  if (f.answeredMs !== undefined) lines.push(`answered_ms: ${f.answeredMs}`)
  if (fp !== undefined) lines.push(`fp: ${quote(fp)}`)
  return `---\n${lines.join('\n')}\n---\n`
}

type Parsed = { fields: Partial<Fields>; fp: string; unsigned: string | null; context: string; isWhole: boolean }

/** Parses what `frontmatter` writes; never throws. `isWhole` is false for anything else. */
const parse = (text: string): Parsed => {
  const lines = text.split('\n')
  const fields: Partial<Fields> = {}
  let fp = ''
  let unsigned: string | null = null
  if (lines[0]?.replace(/\r$/, '') !== '---') return { fields, fp, unsigned, context: text, isWhole: false }
  const close = lines.findIndex((l, i) => i > 0 && l.replace(/\r$/, '') === '---')
  if (close < 0) return { fields, fp, unsigned, context: text, isWhole: false }
  let isWhole = true
  const options: Option[] = []
  let inOptions = false
  for (let i = 1; i < close; i++) {
    const line = lines[i]!.replace(/\r$/, '')
    const label = /^  - label: (.*)$/.exec(line)
    const detail = /^    detail: (.*)$/.exec(line)
    if (inOptions && label) {
      const v = unquote(label[1]!)
      if (v === null) isWhole = false
      options.push({ label: v ?? '', detail: '' })
      continue
    }
    if (inOptions && detail && options.length > 0) {
      const v = unquote(detail[1]!)
      if (v === null) isWhole = false
      options[options.length - 1]!.detail = v ?? ''
      continue
    }
    inOptions = false
    const kv = /^([a-z_]+):(?: (.*))?$/.exec(line)
    if (!kv) {
      isWhole = false
      continue
    }
    const [, key, raw = ''] = kv
    const str = () => {
      const v = unquote(raw)
      if (v === null) isWhole = false
      return v ?? undefined
    }
    const int = () => (/^[0-9]+$/.test(raw.trim()) ? Number(raw.trim()) : ((isWhole = false), undefined))
    if (key === 'q') fields.q = int()
    else if (key === 'status') {
      const s = raw.trim() as Question['status']
      if (STATUSES.includes(s)) fields.status = s
      else isWhole = false
    } else if (key === 'brief') fields.brief = str()
    else if (key === 'asked_by') fields.askedBy = str()
    else if (key === 'epic') fields.epic = str()
    else if (key === 'issue') fields.issue = str()
    else if (key === 'issue_title') fields.issueTitle = str()
    else if (key === 'issue_url') fields.issueUrl = str()
    else if (key === 'step') {
      const s = str() as Question['step']
      if (s !== undefined && STEPS.includes(s)) fields.step = s
      else isWhole = false
    } else if (key === 'agent') fields.agent = str()
    else if (key === 'session_title') fields.sessionTitle = str()
    else if (key === 'opened') fields.opened = str()
    else if (key === 'options' && raw.trim() === '') inOptions = true
    else if (key === 'suggested') fields.suggested = int()
    else if (key === 'answered') fields.answered = str()
    else if (key === 'answered_at') fields.answeredAt = str()
    else if (key === 'answered_in') fields.answeredIn = str()
    else if (key === 'answered_ms') fields.answeredMs = int()
    else if (key === 'fp') {
      fp = str() ?? ''
      unsigned = [...lines.slice(0, i), ...lines.slice(i + 1)].join('\n')
    } else isWhole = false
  }
  fields.options = options
  const required = [fields.q, fields.status, fields.brief, fields.askedBy, fields.opened, fields.suggested]
  if (required.includes(undefined)) isWhole = false
  return { fields, fp, unsigned, context: lines.slice(close + 1).join('\n'), isWhole }
}

// ── fingerprint ──────────────────────────────────────────────────────────────

const hex = (bytes: Uint8Array) => [...bytes].map(b => b.toString(16).padStart(2, '0')).join('')
const concat = (a: Uint8Array, b: Uint8Array) => {
  const out = new Uint8Array(a.length + b.length)
  out.set(a)
  out.set(b, a.length)
  return out
}
const sha256 = async (data: Uint8Array) => new Uint8Array(await crypto.subtle.digest('SHA-256', data))

/** HMAC-SHA256 (RFC 2104) over the text's UTF-8, built on digest, the one subtle call the module has. */
export const hmacSha256Hex = async (key: Uint8Array, text: string): Promise<string> => {
  const block = new Uint8Array(64)
  block.set(key.length > 64 ? await sha256(key) : key)
  const pad = (byte: number) => block.map(b => b ^ byte)
  const inner = await sha256(concat(pad(0x36), new TextEncoder().encode(text)))
  return hex(await sha256(concat(pad(0x5c), inner)))
}

async function fpKey($: Host): Promise<Uint8Array> {
  const stored = await $.store.get(FP_KEY)
  if (typeof stored === 'string' && /^[0-9a-f]{64}$/.test(stored)) {
    return new Uint8Array(stored.match(/../g)!.map(b => parseInt(b, 16)))
  }
  const key = crypto.getRandomValues(new Uint8Array(32))
  await $.store.set(FP_KEY, hex(key))
  return key
}

/** The fingerprint of a question file's text less its `fp:` line. */
export async function fingerprint($: Host, body: string): Promise<string> {
  return hmacSha256Hex(await fpKey($), body)
}

async function signed($: Host, f: Fields, context: string): Promise<string> {
  return frontmatter(f, await fingerprint($, frontmatter(f) + context)) + context
}

/** A question file read in a place: its worktree, location and fleet epic, and relay-only when it carries that epic where the place is relay-only. */
async function toQuestion($: Host, text: string, place: Place, n: number): Promise<Question> {
  const p = parse(text)
  const f = p.fields
  const trusted =
    p.isWhole && f.q === n && p.fp !== '' && p.unsigned !== null && (await fingerprint($, p.unsigned)) === p.fp
  const question: Question = {
    q: n,
    status: f.status ?? 'open',
    brief: f.brief ?? '',
    askedBy: f.askedBy ?? '',
    opened: f.opened ?? '',
    options: f.options ?? [],
    suggested: f.suggested ?? 0,
    fp: p.fp,
    context: p.context,
    worktree: place.worktree,
    location: place.location,
    relayOnly: place.isRelayOnly === true && f.epic !== undefined && f.epic === place.fleetEpic,
    trusted,
  }
  if (place.fleetEpic !== undefined) question.fleetEpic = place.fleetEpic
  if (f.epic !== undefined) question.epic = f.epic
  if (f.issue !== undefined) question.issue = f.issue
  if (f.issueTitle !== undefined) question.issueTitle = f.issueTitle
  if (f.issueUrl !== undefined) question.issueUrl = f.issueUrl
  if (f.step !== undefined) question.step = f.step
  if (f.agent !== undefined) question.agent = f.agent
  if (f.sessionTitle !== undefined) question.sessionTitle = f.sessionTitle
  if (f.answered !== undefined) question.answered = f.answered
  if (f.answeredAt !== undefined) question.answeredAt = f.answeredAt
  if (f.answeredIn !== undefined) question.answeredIn = f.answeredIn
  if (f.answeredMs !== undefined) question.answeredMs = f.answeredMs
  return question
}

const tagOf = async (realRoot: string) => hex(await sha256(new TextEncoder().encode(norm(realRoot))))

/**
 * A worktree's tag: sha256 of where its root really is (links resolved), as
 * `markAnswered` signs it into an answer (`answered_in`); null when it cannot be resolved.
 */
export async function worktreeTag($: Host, worktree: string): Promise<string | null> {
  const s = await $.fs.stat(worktree, { resolve: true }).catch(() => undefined)
  return s?.realPath === undefined || s.kind !== 'dir' ? null : tagOf(s.realPath)
}

async function minute($: Host): Promise<string> {
  return `${new Date(await $.clock.now()).toISOString().slice(0, 16)}Z`
}

// ── the store's operations ───────────────────────────────────────────────────

/**
 * Every question in every worktree of the repository (home first), oldest
 * (lowest number) first, each with its location. Throws when the listing
 * itself fails (no git work tree, the worktree list, the fingerprint key in the
 * store), so a caller can keep what it had. A worktree or file that cannot be
 * read is left out; a file that does not parse lists as untrusted.
 */
export async function listQuestionsStrict($: Host): Promise<Question[]> {
  const { root, places } = await scope($)
  const copies = new Map<number, Question[]>()
  for (const place of places) {
    for (const n of await numbersIn($, place.worktree)) {
      const text = await $.fs.read(fileOf(place.worktree, n)).catch(() => undefined)
      if (typeof text === 'string') copies.set(n, [...(copies.get(n) ?? []), await toQuestion($, text, place, n)])
    }
  }
  return [...copies.values()].map(all => preferred(all, places, root)).sort((a, b) => a.q - b.q)
}

/** `listQuestionsStrict` for the model's tools: never throws, an empty list on failure. */
export async function listQuestions($: Host): Promise<Question[]> {
  try {
    return await listQuestionsStrict($)
  } catch {
    return []
  }
}

/** The question file's whole text and whether its fingerprint holds, or null when no worktree of the repository holds it. */
export async function readQuestionFile($: Host, q: number): Promise<{ text: string; trusted: boolean } | null> {
  const at = await locate($, q)
  const text = at === null ? undefined : await $.fs.read(at.path).catch(() => undefined)
  if (typeof text !== 'string') return null
  return { text, trusted: (await toQuestion($, text, at!.place, q)).trusted }
}

export async function readQuestion($: Host, q: number): Promise<Question | null> {
  const at = await locate($, q)
  const text = at === null ? undefined : await $.fs.read(at.path).catch(() => undefined)
  return typeof text === 'string' ? toQuestion($, text, at!.place, q) : null
}

/**
 * Claims number n project-wide, false when another session holds it.
 *
 * `$.fs.write` is not exclusive, so a temporary file in the shared claim folder
 * is hard-linked to `Q<n>` with `ln`: a link fails when the name exists,
 * atomically, so two sessions in any two worktrees cannot both win one number.
 * Where `ln` cannot start, the claim falls back to an existence check and a
 * plain write, which is not atomic.
 */
async function claim($: Host, claims: string, n: number, root: string): Promise<boolean> {
  const target = `${claims}/Q${n}`
  if (await $.fs.exists(target)) return false
  const nonce = hex(crypto.getRandomValues(new Uint8Array(6)))
  const tmp = `${claims}/.Q${n}.${nonce}.tmp`
  await $.fs.write(tmp, `${root}\n`)
  let linked: Awaited<ReturnType<Host['process']['run']>> | undefined
  try {
    linked = await $.process.run(['ln', '--', tmp, target])
  } catch {
    linked = undefined
  }
  await $.process.run(['rm', '-f', '--', tmp]).catch(() => undefined)
  if (linked === undefined) {
    if (await $.fs.exists(target)) return false
    await $.fs.write(target, `${root}\n`)
    return true
  }
  if (linked.exitCode === 0) return true
  if (await $.fs.exists(target)) return false
  throw new Error(`could not claim question ${n}: ${linked.stderr.trim()}`)
}

/** Writes a new question in the current worktree; refuses, writing nothing, when a text holds a secret. */
export async function openQuestion($: Host, input: OpenInput, askedBy: string): Promise<{ q: number } | { refused: string }> {
  if (input.epic !== undefined && !EPIC.test(input.epic)) return { refused: 'epic must look like a tracker key (AOS-288)' }
  const problem = originProblem(input)
  if (problem !== null) return { refused: problem }
  const texts = [input.brief, input.context, input.epic ?? '', ...Object.values(originOf(input)), ...input.options.flatMap(o => [o.label, o.detail])]
  for (const text of texts) {
    const hit = secretHit(text)
    if (hit !== null) return { refused: hit }
  }
  const root = await currentRoot($)
  if ((await safeFolder($, root)) === null) {
    throw new Error(`${QUESTIONS_DIR} is a link or lies outside the worktree; nothing was written`)
  }
  const claims = await claimFolder($, root)
  const role = await fleet($, root)
  const epic = input.epic ?? (role.role === 'child' ? role.epic : undefined)
  const base = {
    status: input.gate === true ? ('gate' as const) : ('open' as const),
    brief: input.brief,
    askedBy,
    ...(epic === undefined ? {} : { epic }),
    ...(input.issue === undefined ? {} : { issue: input.issue }),
    ...(input.issueTitle === undefined ? {} : { issueTitle: input.issueTitle }),
    ...(input.issueUrl === undefined ? {} : { issueUrl: input.issueUrl }),
    ...(input.step === undefined ? {} : { step: input.step }),
    ...(input.agent === undefined ? {} : { agent: input.agent }),
    ...(input.sessionTitle === undefined ? {} : { sessionTitle: input.sessionTitle }),
    opened: await minute($),
    options: input.options.map(o => ({ label: o.label, detail: o.detail })),
    suggested: input.suggested,
  }
  let tried = 0
  for (let attempt = 0; attempt < CLAIM_TRIES; attempt++) {
    const q = Math.max(await nextNumber($, root, claims), tried + 1)
    if (q > MAX_Q) break
    tried = q
    if (!(await claim($, claims, q, root))) continue
    // A file left by an older claim-less writer keeps its number; the claim is spent.
    if (await $.fs.exists(fileOf(root, q))) continue
    await $.fs.write(fileOf(root, q), await signed($, { q, ...base }, input.context))
    return { q }
  }
  throw new Error(`no free question number after ${CLAIM_TRIES} tries`)
}

/** An answer signed and ready to write: its fingerprint, its time (`answered_ms`), the worktree its file is in, and the write itself. */
export type AnswerDraft = { fp: string; answeredMs: number; worktree: string; write: () => Promise<void> }

/**
 * `markAnswered` but for the write: the answered file's signed text, with the
 * same refusals, so a caller can record the answer (its fp and time) before the
 * file holds it. Nothing is written until `write` runs.
 */
export async function draftAnswer($: Host, q: number, text: string): Promise<AnswerDraft | 'gone' | 'gate' | 'untrusted' | 'refused'> {
  const at = await locate($, q)
  const raw = at === null ? undefined : await $.fs.read(at.path).catch(() => undefined)
  if (typeof raw !== 'string') return 'gone'
  const question = await toQuestion($, raw, at!.place, q)
  if (question.status === 'gate') return 'gate'
  if (!question.trusted) return 'untrusted'
  if (secretHit(text) !== null) return 'refused'
  const { fp: _fp, context, worktree: _w, location: _l, fleetEpic: _e, relayOnly: _r, trusted: _t, ...fields } = question
  // Signed with the answer: the worktree it belongs to (a copy elsewhere is never picked up) and its exact time.
  const realRoot = at!.real.slice(0, -`/${QUESTIONS_DIR}/Q${q}.md`.length)
  const next = {
    ...fields,
    status: 'answered' as const,
    answered: text,
    answeredAt: await minute($),
    answeredIn: await tagOf(realRoot),
    answeredMs: await $.clock.now(),
  }
  const fp = await fingerprint($, frontmatter(next) + context)
  const body = frontmatter(next, fp) + context
  return { fp, answeredMs: next.answeredMs, worktree: at!.worktree, write: () => $.fs.write(at!.path, body) }
}

/**
 * Records the person's answer and re-signs. A gate or an unsigned file is left
 * untouched, and so is every file when the answer holds a secret ('refused').
 */
export async function markAnswered($: Host, q: number, text: string): Promise<'ok' | 'gone' | 'gate' | 'untrusted' | 'refused'> {
  const draft = await draftAnswer($, q, text)
  if (typeof draft === 'string') return draft
  await draft.write()
  return 'ok'
}

/** Throws unless the file is still a plain file (no link) whose real path is `real`. */
async function assertPlain($: Host, q: number, path: string, real: string): Promise<void> {
  const stat = await $.fs.stat(path, { resolve: true }).catch(() => undefined)
  if (stat === undefined || stat.isLink || stat.kind !== 'file' || norm(stat.realPath ?? '') !== real) {
    throw new Error(`Q${q}.md is not a plain file inside the worktree; nothing was removed`)
  }
}

/**
 * Whether Q<q>'s file is tracked in a worktree's index: a READ (`git ls-files
 * --error-unmatch`, run there), never a write to that index. true or false as
 * git says; null when git could not tell (not a work tree, git failed).
 */
export async function trackedIn($: Host, worktree: string, q: number): Promise<boolean | null> {
  const r = await git($, ['ls-files', '--error-unmatch', '--', `${QUESTIONS_DIR}/Q${q}.md`], worktree).catch(() => null)
  return r === null ? null : r.exitCode === 0 ? true : r.exitCode === 1 ? false : null
}

/**
 * Removes Q<q>'s file from a worktree, home or not, with a plain `rm`: never
 * `git rm`, so another worktree's index, where a lane may be mid-commit, is
 * never touched. It must be a plain file where that worktree's safe folder
 * really is, and untracked there; otherwise it throws and removes nothing.
 * 'gone' when there is no such file.
 */
export async function removeUntracked($: Host, q: number, worktree: string): Promise<'ok' | 'gone'> {
  const safe = await safeFolder($, worktree)
  if (safe === null) throw new Error(`${QUESTIONS_DIR} in ${worktree} is a link or lies outside it; nothing was removed`)
  const path = `${safe.dir}/Q${q}.md`
  if ((await $.fs.stat(path).catch(() => undefined)) === undefined) return 'gone'
  await assertPlain($, q, path, `${safe.real}/Q${q}.md`)
  const tracked = await trackedIn($, worktree, q)
  if (tracked !== false) {
    throw new Error(`Q${q}.md is ${tracked === true ? 'tracked' : 'perhaps tracked (git could not tell)'} in ${worktree}; nothing was removed`)
  }
  const r = await $.process.run(['rm', '--', path])
  if (r.exitCode !== 0) throw new Error(`could not remove ${path}: ${r.stderr.trim()}`)
  return 'ok'
}

/**
 * Why Q<n> cannot be adopted whoever asks, else null: home already holds a
 * copy (whichever copy `locate` prefers), it is answered (its answer is bound
 * to its worktree), or it is a gate (the host's). `adoptQuestion`'s own guard;
 * the adopt tool asks it before `mayTake`, so a refused adopt rings nobody.
 */
export async function adoptBlocker($: Host, question: Pick<Question, 'q' | 'status' | 'location'>): Promise<string | null> {
  const n = `Q${question.q}`
  if (await $.fs.exists(fileOf(await currentRoot($), question.q))) return `${n} is already in home`
  if (question.status === 'answered') {
    return `${n} is answered: its answer belongs to ${question.location}, so act on it and resolve it in place (questions_resolve)`
  }
  if (question.status === 'gate') return `${n} is a gate: answer it in the host's question tool`
  return null
}

/**
 * Moves Q<q> from another worktree into home, byte for byte. Refused unless it
 * is found in another worktree only, `open` (an answered one's answer is bound
 * to its worktree; a gate is the host's), and home's folder is safe; a question
 * no worktree holds (its worktree removed, say) is gone, never a throw. The copy
 * must read back as written, and as trusted when the original was; otherwise the
 * copy is deleted and the original stays. Then the original goes by
 * `removeUntracked`; if it cannot, the copy is taken back (a refusal says when
 * the copy could not be removed and is left in home). An untrusted file is
 * adopted untrusted: trust is recomputed on read, never granted by the move.
 * Who may adopt (take.ts `mayTake`) is the caller's check.
 */
export async function adoptQuestion($: Host, q: number): Promise<{ adopted: string } | { refused: string }> {
  const gone = { refused: `Q${q} is gone` }
  const root = await currentRoot($)
  const home = fileOf(root, q)
  const at = await locate($, q)
  if (at === null) return gone
  const text = await $.fs.read(at.path).catch(() => undefined)
  if (typeof text !== 'string') return gone
  const original = await toQuestion($, text, at.place, q)
  const blocked = await adoptBlocker($, original)
  if (blocked !== null) return { refused: blocked }
  if ((await safeFolder($, root)) === null) return { refused: `${QUESTIONS_DIR} is a link or lies outside this worktree; nothing was moved` }

  // true only when the copy is really gone again: a failed rm says so, never that it was taken back.
  const takeBack = async () => (await $.process.run(['rm', '--', home]).catch(() => undefined))?.exitCode === 0
  await $.fs.write(home, text)
  const copy = await $.fs.read(home).catch(() => undefined)
  const copied = typeof copy === 'string' ? await toQuestion($, copy, homePlace(root), q) : null
  if (copied === null || copy !== text || (original.trusted && !copied.trusted)) {
    const where = at.place.location
    return (await takeBack())
      ? { refused: `the copy of Q${q} did not read back as written; it was removed and the original stays in ${where}` }
      : { refused: `the copy of Q${q} did not read back as written and could not be removed from home; the original stays in ${where}` }
  }
  try {
    // 'gone': the original went meanwhile, so the copy is the question now.
    await removeUntracked($, q, at.worktree)
  } catch (error) {
    const copyIs = (await takeBack()) ? 'the copy was taken back' : 'the copy could not be taken back and is left in home'
    return { refused: `${error instanceof Error ? error.message : String(error)}; ${copyIs}` }
  }
  return { adopted: at.place.location }
}

/**
 * Deletes a resolved question in home: a tracked file as a staged `git rm`
 * that rides the next commit (`-f`, since an answer written after `git add`
 * leaves the index differing from both HEAD and the file), an untracked one
 * with `rm`. The file must still be a plain file where its folder really is.
 * Not in home: `elsewhere` with the location of the worktree that holds it, or
 * `gone` when none does. With `inPlace` (the caller's `mayTake` said yes), an
 * untracked file elsewhere is removed there by `removeUntracked`; a tracked one
 * stays `elsewhere`: no session stages anything in another worktree's index.
 */
export async function resolveQuestion(
  $: Host,
  q: number,
  opts: { inPlace?: boolean } = {},
): Promise<{ resolved: 'ok' | 'gone' } | { resolved: 'elsewhere'; location: string }> {
  const root = await currentRoot($)
  const at = await locateIn($, q, [homePlace(root)], root)
  if (at === null) {
    const other = await locate($, q)
    if (other === null) return { resolved: 'gone' }
    if (opts.inPlace === true && (await trackedIn($, other.worktree, q)) === false) {
      return { resolved: await removeUntracked($, q, other.worktree) }
    }
    return { resolved: 'elsewhere', location: other.place.location }
  }
  await assertPlain($, q, at.path, at.real)
  const rel = `${QUESTIONS_DIR}/Q${q}.md`
  const isTracked = (await git($, ['ls-files', '--error-unmatch', '--', rel], at.worktree)).exitCode === 0
  const r = isTracked ? await git($, ['rm', '-q', '-f', '--', rel], at.worktree) : await $.process.run(['rm', '--', at.path])
  if (r.exitCode !== 0) throw new Error(`could not remove ${rel}: ${r.stderr.trim()}`)
  return { resolved: 'ok' }
}
