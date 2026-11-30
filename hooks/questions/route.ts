// Answer routing: where the architect's answer to a question goes. The pane
// calls `deliverAnswer` right after the store's `markAnswered` returned 'ok'.
// Branches, in order: the asking session; a fleet master relaying for its
// epic's child; a successor session in the question's worktree; the current
// session as an orphan. Text is passed through unchanged.

import { currentRoot, EPIC, fleetRole, gitPath, type Host, type Question } from './store'

/** The host routing needs: the store's nouns, plus a `prompt.submit` that takes the text to send.
 * Written structurally, not as `Pick<EngineInterface, 'prompt'>`: the prompt noun grew in Claude Code
 * 2.1.330, and asking only for this keeps a test's fake host valid on every engine. */
export type RouteHost = Host & { prompt: { submit: (input: { text: string; asUser?: true }) => Promise<unknown> } }
export type Route = 'current' | 'relay' | 'successor' | 'orphan'

const MARKER = 'marvin-session'

/** A marker file's first line; null when absent, a link, or not a plain file (never followed). */
async function readMarker($: Host, gitDir: string): Promise<string | null> {
  const path = `${gitDir}/${MARKER}`
  const stat = await $.fs.stat(path).catch(() => undefined)
  if (stat === undefined || stat.isLink || stat.kind !== 'file') return null
  const body = await $.fs.read(path).catch(() => '')
  const id = (typeof body === 'string' ? body : '').split('\n')[0]!.replace(/\r/g, '').trim()
  return id === '' ? null : id
}

/** The session id the question's worktree last started, from `<its git dir>/marvin-session`; null when none. */
async function successorOf($: Host, worktree: string): Promise<string | null> {
  try {
    const gd = await gitPath($, '--git-dir', worktree)
    return gd === null ? null : await readMarker($, gd)
  } catch {
    return null
  }
}

/**
 * Delivers the answer and says where it went. Routing problems on the relay and
 * successor branches fall through to the orphan branch; only a failure of the
 * final submit surfaces, as a rejection, so the caller can say nothing was delivered.
 */
export async function deliverAnswer($: RouteHost, q: Question, text: string): Promise<Route> {
  const submit = (body: string) => $.prompt.submit({ text: body, asUser: true })
  const n = `Q${q.q}`
  const me = await $.session.id()

  if (q.askedBy === me) {
    await submit(`${n} answer: ${text}`)
    return 'current'
  }

  if (q.epic !== undefined && EPIC.test(q.epic)) {
    try {
      if ((await fleetRole($)) === 'master' && (await currentRoot($)) !== q.worktree) {
        await submit(`${n} answer for epic ${q.epic}: ${text} — relay it per fleet.md E-relay`)
        return 'relay'
      }
    } catch {
      // Not provably the master: fall through to the successor and orphan branches.
    }
  }

  const orphan = `ORPHAN ${n} answer: ${text}`
  const successor = await successorOf($, q.worktree)
  if (successor !== null && successor !== q.askedBy) {
    if (successor === me) {
      await submit(orphan)
      return 'successor'
    }
    try {
      const sent = await $.session.send({ to: { sessionId: successor }, text: orphan })
      if (sent.isDelivered) return 'successor'
    } catch {
      // Not running or not reachable: the current session takes it.
    }
  }

  await submit(orphan)
  return 'orphan'
}

/**
 * Called at session start: records this session's id in `<this worktree's git dir>/marvin-session`
 * (one line, never in the worktree tree, never committed) so the next question
 * answer in this worktree can find a live successor. Never writes through a link; never throws.
 */
export async function writeSessionMarker($: Host): Promise<void> {
  try {
    const gd = await gitPath($, '--git-dir', await currentRoot($))
    if (gd === null) return
    const path = `${gd}/${MARKER}`
    const stat = await $.fs.stat(path).catch(() => undefined)
    if (stat === undefined || (!stat.isLink && stat.kind === 'file')) await $.fs.write(path, `${await $.session.id()}\n`)
  } catch {
    // The marker only helps routing; a session without one routes as an orphan.
  }
}
