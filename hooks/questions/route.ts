// Answer routing: where the architect's answer to a question goes. The pane
// calls `deliverAnswer` right after the store's `markAnswered` returned 'ok'.
// Branches, in order: the asking session; an orchestrator over sub-sessions
// (`mode=sub`), which sends nothing, the answer being in the sub-session's
// file; a fleet master relaying for its epic's child; a successor session in
// the question's worktree; the current session as an orphan. Text is passed
// through unchanged.
//
// A sub-session (`role=child` + `mode=sub`) picks its answered files up with
// `pickUpAnswers`: only a file whose fingerprint holds (written by mod code, on
// the person's click), answered in that very worktree (`answered_in`), never a
// gate, each answer once; a dropped prompt is not delivered. What was
// delivered is kept in the plugin's store, so neither its own pane's answer nor
// a reload submits one again. No text is ever sent across sessions for it.

import { currentRoot, EPIC, fleetMarker, fleetRole, gitPath, listQuestionsStrict, readQuestion, worktreeTag, type Host, type Question } from './store'

/**
 * What a submit resolves to, as far as routing reads it: the engine's
 * PromptSubmitResult carries `drop: <reason>` when the prompt did not enter (a
 * resolve, not a rejection) and no `drop` string otherwise. Only `drop` is read.
 */
export type SubmitResult = { drop?: string } | undefined

/** The host routing needs: the store's nouns, plus a `prompt.submit` that takes the text to send.
 * Written structurally, not as `Pick<EngineInterface, 'prompt'>`: the prompt noun grew in Claude Code
 * 2.1.330, and asking only for this keeps a test's fake host valid on every engine. */
export type RouteHost = Host & { prompt: { submit: (input: { text: string; asUser?: true }) => Promise<SubmitResult> } }
export type Route = 'current' | 'sub' | 'relay' | 'successor' | 'orphan'

/** Submits as the user, and rejects when the prompt was dropped: a dropped answer is never counted as delivered. */
async function submitOrThrow($: RouteHost, text: string): Promise<void> {
  const result = await $.prompt.submit({ text, asUser: true })
  if (typeof result?.drop === 'string') throw new Error('the prompt was dropped')
}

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
  const submit = (body: string) => submitOrThrow($, body)
  const n = `Q${q.q}`
  const me = await $.session.id()

  if (q.askedBy === me) {
    // Recorded before it is sent: no pickup in this session sends it again.
    await serial(() => recordAnswered($, q.q))
    await submit(`${n} answer: ${text}`)
    return 'current'
  }

  try {
    const marker = await fleetMarker($)
    // The answer is already in the sub-session's file (markAnswered): its own mod submits it there.
    if (marker.role === 'master' && marker.mode === 'sub' && (await currentRoot($)) !== q.worktree) return 'sub'
  } catch {
    // Not provably an orchestrator over sub-sessions: route as before.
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

// ── sub-sessions: each answer delivered once ─────────────────────────────────

/** The most answers the delivered record keeps per worktree. */
export const DELIVERED_MAX = 200

let queue: Promise<unknown> = Promise.resolve()

/**
 * Runs a step after the last one has finished, so this session's pickups and
 * its pane's answers never interleave between reading a file and recording it.
 * No step run under it waits on a submit or a turn.
 */
export function serial<T>(run: () => Promise<T>): Promise<T> {
  const next = queue.then(run, run)
  queue = next.catch(() => undefined)
  return next
}

/**
 * A worktree's delivered record: each answer sent, as `<q>:<fp>` with the
 * answer's signed time (`answered_ms`), and a floor. At most DELIVERED_MAX
 * entries are kept: past that the oldest answers are dropped and the floor
 * rises to the newest of them, so an answer at or below the floor is never
 * picked up, and a dropped entry whose file is still there is not sent again.
 */
type Sent = { e: string; ms: number }
type Delivered = { floor: number; sent: Sent[] }

const hex = (bytes: Uint8Array) => [...bytes].map(b => b.toString(16).padStart(2, '0')).join('')

/** The store key of a worktree's delivered record: `questions.delivered.<sha256(worktree)>`. */
async function deliveredKey(worktree: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(worktree))
  return `questions.delivered.${hex(new Uint8Array(digest))}`
}

const isSent = (x: unknown): x is Sent =>
  typeof x === 'object' && x !== null && typeof (x as Sent).e === 'string' && Number.isSafeInteger((x as Sent).ms)

/** The worktree's delivered record; anything else the store holds there reads as an empty one. */
async function delivered($: Host, worktree: string): Promise<Delivered> {
  const kept = (await $.store.get(await deliveredKey(worktree))) as Partial<Delivered> | undefined
  const floor = typeof kept?.floor === 'number' && Number.isSafeInteger(kept.floor) ? kept.floor : 0
  return { floor, sent: Array.isArray(kept?.sent) ? kept.sent.filter(isSent) : [] }
}

/** Adds entries to the worktree's record (or, with `drop`, takes them out); past DELIVERED_MAX the oldest answers go and raise the floor. */
async function setDelivered($: Host, worktree: string, add: Sent[], drop: string[] = []): Promise<void> {
  const record = await delivered($, worktree)
  const out = new Set([...add.map(s => s.e), ...drop])
  const sent = [...record.sent.filter(s => !out.has(s.e)), ...add].sort((a, b) => a.ms - b.ms)
  const gone = sent.splice(0, Math.max(0, sent.length - DELIVERED_MAX))
  const floor = Math.max(record.floor, ...gone.map(s => s.ms))
  await $.store.set(await deliveredKey(worktree), { floor, sent })
}

/**
 * Records Q<q>'s answer as delivered in its worktree, when its file reads
 * trusted and answered. The pane calls it, under `serial`, right after its own
 * `markAnswered`: no pickup then sends an answer this pane delivered. Never
 * throws; the record only keeps a second send from happening.
 */
export async function recordAnswered($: Host, q: number): Promise<void> {
  try {
    const read = await readQuestion($, q)
    if (read === null || !read.trusted || read.status !== 'answered' || read.fp === '') return
    await setDelivered($, read.worktree, [{ e: `${read.q}:${read.fp}`, ms: read.answeredMs ?? 0 }])
  } catch {
    // Nothing recorded.
  }
}

/**
 * In a sub-session (`role=child` + `mode=sub`), submits each question of this
 * worktree that reads trusted, answered (never a gate), answered IN this
 * worktree (`answered_in`, signed, so a copy from another worktree is never
 * sent), above the record's floor, and not delivered yet, as `Q<n> answer:
 * <text>`: the text is taken from the very read whose fingerprint held. Each is
 * recorded before it is sent; a submit that rejects or is dropped takes its
 * record back, so a later pickup tries again. Returns the numbers submitted;
 * never throws. Never await it on a hook's path (start it detached there): a
 * submit settles only when its prompt enters, and the session may not be idle yet.
 */
export async function pickUpAnswers($: RouteHost): Promise<number[]> {
  type Due = { q: number; sent: Sent; text: string; worktree: string }
  let due: Due[]
  try {
    due = await serial(async (): Promise<Due[]> => {
      const root = await currentRoot($)
      const marker = await fleetMarker($, root)
      if (marker.role !== 'child' || marker.mode !== 'sub') return []
      const tag = await worktreeTag($, root)
      if (tag === null) return []
      const record = await delivered($, root)
      const sent = new Set(record.sent.map(s => s.e))
      const fresh = (await listQuestionsStrict($)).flatMap(r =>
        r.worktree === root &&
        r.trusted &&
        r.status === 'answered' &&
        r.answered !== undefined &&
        r.fp !== '' &&
        r.answeredIn === tag &&
        r.answeredMs !== undefined &&
        r.answeredMs > record.floor &&
        !sent.has(`${r.q}:${r.fp}`)
          ? [{ q: r.q, sent: { e: `${r.q}:${r.fp}`, ms: r.answeredMs }, text: r.answered, worktree: root }]
          : [],
      )
      if (fresh.length > 0) await setDelivered($, root, fresh.map(r => r.sent))
      return fresh
    })
  } catch {
    return []
  }
  const done: number[] = []
  for (const r of due) {
    try {
      await submitOrThrow($, `Q${r.q} answer: ${r.text}`)
      done.push(r.q)
    } catch {
      await serial(() => setDelivered($, r.worktree, [], [r.sent.e])).catch(() => undefined)
    }
  }
  return done
}
