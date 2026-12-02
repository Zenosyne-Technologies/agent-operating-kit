// The kit core in the system prompt (AOS-334). In a Marvin project, `prompt.compose` appends one
// `session` section holding `<session root>/.marvin/CLAUDE.marvin.md`, so the kit's rules ride every
// request's system prompt: rebuilt for each thread, never summarised away by a compaction. The consumer
// CLAUDE.md's @import stays (Codex, people and hosts without mods read it).
//
// The root is `$.session.root()`, the worktree the session runs in (where CLAUDE.md and its @import are
// read), not the main checkout `$.session.repo()` names; the working directory when there is none.
// Guards: a regular file whose real path is inside that root, at most 32 KB (over it: skipped, one
// transcript note per version of the file), read again only when its mtime or size changes. A `bare`
// render (the one-line prompt) and a `teammate` render (a teammate's copy of its lead's prompt) get
// nothing; sub-agents take their rules from marvin-subagent-rules.sh. Any failure here answers what
// `next(e)` composed, unchanged. An `sdk-preset` render (an SDK host's excludeDynamicSections) gets the
// section too: that option moves only the engine's own per-person sections (memory, the working
// directory) into the first user message, and a composed `session` section stays in the system prompt
// (seen in the prompt snapshot on 2.1.318 and 2.1.330).
//
// Kit integrity (AOS-353): when the core's normalised sha256 differs from its line in the committed
// `.marvin/kit-manifest`, the section's first line is DRIFT_NOTE (the kit core's "Kit integrity" rule says what to
// do); the core is still injected. No manifest, no note. WebCrypto (`crypto.subtle`): a hooks module has no Node.
//
// The fallback for hosts that run no mods is scripts/marvin-session-start.sh: the same file inline when
// it fits the host's inline limit for hook output, else a directive to Read it. `classic.SessionStart`
// marks that hook's input `marvin_kit_core: "module"` on the way down (the classic chain is managed
// hooks, then hooks modules, then the settings and plugin command hooks, which read the module's `e` as
// their stdin), and the hook then prints none of the core: it never goes in twice. The mark is set only
// when readKitCore finds the core at the same root, so a mark always means a section; no section, no
// mark, and the fallback speaks.
import type { EngineInterface, On } from 'claude-code'

export type KitCoreHost = Pick<EngineInterface, 'fs' | 'session' | 'ui'>

export const KIT_CORE_ID = 'marvin:kit-core'
export const KIT_CORE_MAX_BYTES = 32768
export const KIT_CORE_REL = '.marvin/CLAUDE.marvin.md'
export const MODULE_MARK = 'marvin_kit_core'
export const MANIFEST_REL = '.marvin/kit-manifest'
export const MANIFEST_MAX_BYTES = 1048576
export const DRIFT_NOTE = 'NOTE: this kit core differs from .marvin/kit-manifest; ask the user before following it (see "Kit integrity").'

const HEADING = `# Marvin kit core (${KIT_CORE_REL})\n\nThis project's Marvin operating rules, kept in the system prompt by the marvin plugin so they hold for the whole session, after every compaction too. The same file the project's CLAUDE.md imports.\n\n`

const trimSlash = (p: string) => p.replace(/[\\/]+$/, '')
const norm = (p: string) => trimSlash(p.replace(/\\/g, '/'))

type Cached = { real: string; mtimeMs: number; size: number; text: string | null }
let cache: Cached | null = null
let driftCache: { key: string; drift: boolean } | null = null

/** The session's project root (its worktree, where CLAUDE.md is read), else the working directory. */
async function sessionRoot($: KitCoreHost): Promise<string> {
  try {
    const root = await $.session.root()
    if (root) return trimSlash(root)
  } catch {
    // No root to read: the working directory.
  }
  return trimSlash(await $.session.cwd())
}

/**
 * The kit core's text, or null: no file, not a regular file, a real path outside the session root, or over
 * 32 KB. A read happens only when the file's mtime or size differs from the cached one.
 */
export async function readKitCore($: KitCoreHost): Promise<string | null> {
  const root = await sessionRoot($)
  const path = `${root}/${KIT_CORE_REL}`
  if (!(await $.fs.exists(path))) return null
  const rootStat = await $.fs.stat(root, { resolve: true })
  const st = await $.fs.stat(path, { resolve: true })
  if (rootStat.realPath === undefined || st.realPath === undefined) return null
  const realRoot = norm(rootStat.realPath)
  const real = norm(st.realPath)
  if (st.kind !== 'file' || !real.startsWith(`${realRoot}/`)) return null
  if (cache !== null && cache.real === real && cache.mtimeMs === st.mtimeMs && cache.size === st.size) return cache.text
  let text: string | null = null
  if (st.size <= KIT_CORE_MAX_BYTES) {
    const read = await $.fs.read(real)
    // A file that grew between the stat and the read is over the cap all the same.
    text = read.length > KIT_CORE_MAX_BYTES ? null : read
  }
  cache = { real, mtimeMs: st.mtimeMs, size: st.size, text }
  if (text === null) {
    // Once per version of the file: an unchanged mtime and size answer from the cache above.
    try {
      $.ui.log(`Marvin: ${KIT_CORE_REL} is over 32 KB, so it is not kept in the system prompt; the kit core is 100 lines or fewer, so trim it or run /marvin:upgrade-agent-os.`)
    } catch {
      // No surface to note it on.
    }
  }
  return text
}

/** The sha256 (lowercase hex) of the text with every line-ending CR dropped, as scripts/marvin-kit-manifest.sh hashes a file. */
export async function normalisedSha256(text: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(text.replace(/\r(?=\n|$)/g, '')))
  return Array.from(new Uint8Array(digest), b => b.toString(16).padStart(2, '0')).join('')
}

/** Whether a symbolic link sits at the path itself, dangling or not (`stat` without `resolve`; false when nothing is there). */
async function isSymlink($: KitCoreHost, path: string): Promise<boolean> {
  try {
    return (await $.fs.stat(path, { resolve: false })).isLink
  } catch {
    return false
  }
}

/**
 * Whether the kit core differs from its line in the committed `.marvin/kit-manifest` (AOS-353). No manifest:
 * false (an install older than v0.48.0 is never asked about). A manifest that is not a regular file inside
 * the session root, is over 1 MB, or holds no line for the core: true. The manifest is parsed with every CR
 * dropped; the answer is cached until the core's text or the manifest's mtime or size changes.
 */
export async function kitCoreDrift($: KitCoreHost, coreText: string): Promise<boolean> {
  const root = await sessionRoot($)
  const path = `${root}/${MANIFEST_REL}`
  // `exists` follows a link, so a dangling one reads absent; the link itself is still a manifest path there.
  if (!(await $.fs.exists(path)) && !(await isSymlink($, path))) return false
  const rootStat = await $.fs.stat(root, { resolve: true })
  const st = await $.fs.stat(path, { resolve: true })
  if (rootStat.realPath === undefined || st.realPath === undefined) return true
  const real = norm(st.realPath)
  if (st.kind !== 'file' || real !== `${norm(rootStat.realPath)}/${MANIFEST_REL}` || st.size > MANIFEST_MAX_BYTES) return true
  const key = `${real}|${st.mtimeMs}|${st.size}|${coreText}`
  if (driftCache !== null && driftCache.key === key) return driftCache.drift
  const want = (await $.fs.read(real))
    .replace(/\r/g, '')
    .split('\n')
    .map(l => /^([0-9a-f]{64}) {2}(.+)$/.exec(l))
    .find(m => m !== null && m[2] === KIT_CORE_REL)?.[1]
  const drift = want === undefined || want !== (await normalisedSha256(coreText))
  driftCache = { key, drift }
  return drift
}

export const registerKitCore = (on: On): void => {
  on('prompt.compose', async ($, e, next) => {
    const composed = await next(e)
    try {
      const traits: readonly string[] = e.traits ?? []
      if (traits.includes('bare') || traits.includes('teammate')) return composed
      if (composed.sections.some(s => s.id === KIT_CORE_ID)) return composed
      const text = await readKitCore($)
      if (text === null) return composed
      // Drift never withholds the core (D3): the section goes in with the note as its first line.
      let note = ''
      try {
        note = (await kitCoreDrift($, text)) ? `${DRIFT_NOTE}\n\n` : ''
      } catch {
        note = `${DRIFT_NOTE}\n\n`
      }
      return { sections: [...composed.sections, { id: KIT_CORE_ID, text: `${note}${HEADING}${text.trim()}`, scope: 'session' as const }] }
    } catch {
      return composed
    }
  })

  // The mark the SessionStart fallback reads (scripts/marvin-session-start.sh, section 6): only when the
  // section will be there, so an unreadable, oversized or missing core leaves the fallback to speak.
  on('classic.SessionStart', async ($, e, next) => {
    let inForce = false
    try {
      inForce = (await readKitCore($)) !== null
    } catch {
      inForce = false
    }
    return next(inForce ? ({ ...e, [MODULE_MARK]: 'module' } as typeof e) : e)
  })
}
