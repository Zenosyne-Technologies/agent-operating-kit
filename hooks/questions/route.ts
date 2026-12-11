// Answer routing: where the architect's answer to a question goes. The pane
// calls `deliverAnswer` right after its save (pane.tsx `saveAnswer`) wrote the answer.
// Branches, in order: the asking session; a fleet master relaying for its
// epic's child; another live asking session, rung with a doorbell that carries
// no answer text (any session's sidebar, a sub-session's orchestrator
// included); a successor session in the question's worktree; the current
// session as an orphan. Text is passed through unchanged.
//
// Every session picks up the answered files it is due with `pickUpAnswers`: its
// own questions in any worktree, and a sub-session (`role=child` + `mode=sub`)
// every question of its own worktree. Only a file whose fingerprint holds
// (written by mod code, on the person's click), answered in the worktree it is
// in (`answered_in`), never a gate, each answer once; a dropped prompt is not
// delivered. What was delivered is kept in the plugin's store, shared by every
// session on the machine, so no pane's answer, no other route and no reload
// submits one again. No answer text is sent across sessions for it.

import { currentRoot, fleetMarker, gitPath, listQuestionsStrict, norm, readQuestion, worktreeTag, type FleetMarker, type Host, type Question } from './store'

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
export type Route = 'current' | 'asker' | 'relay' | 'successor' | 'orphan'

/** The doorbell rung at the asker: the question's number only, never its answer. */
export const DOORBELL = (q: number) => `Q${q} was answered in the Questions sidebar; your mod delivers it.`

/**
 * Sends `text` to the session `sessionId`; true only when it was delivered (queued
 * there, which says nothing about when that session reads it). A refusal or a
 * rejection is false.
 */
export async function ring($: RouteHost, sessionId: string, text: string): Promise<boolean> {
  try {
    const sent = await $.session.send({ to: { sessionId }, text })
    return sent?.isDelivered === true
  } catch {
    return false
  }
}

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
export async function successorOf($: Host, worktree: string): Promise<string | null> {
  try {
    const gd = await gitPath($, '--git-dir', worktree)
    return gd === null ? null : await readMarker($, gd)
  } catch {
    return null
  }
}

/**
 * Delivers the answer and says where it went. Routing problems (a marker that
 * cannot be read, a doorbell or a successor send not delivered) fall through to
 * the next branch and at last the orphan branch; a failed submit surfaces, as a
 * rejection, so the caller can say nothing was delivered.
 *
 * Every branch but `asker` records the answer as delivered (under `serial`,
 * before it submits or sends): each answer is delivered once repo-wide, so the
 * asker's own pickup never sends one the relay, a successor or an orphan
 * already took. On `asker` nothing is recorded: the asker's pickup takes it.
 * The doorbell is rung only when this session does not deliver the answer
 * itself (`deliversItself`, the rule the pane's save records by). `p` is the
 * save's own reading of this session (null when it could not be read: no relay,
 * and this session does not deliver it itself), never read again here: a second
 * read that failed would ring the asker for an answer the save already recorded.
 */
export async function deliverAnswer($: RouteHost, q: Question, text: string, p: Picker | null): Promise<Route> {
  const submit = (body: string) => submitOrThrow($, body)
  const delivered = () => serial(() => recordAnswered($, q.q))
  const n = `Q${q.q}`
  const me = p?.me ?? (await $.session.id())

  if (q.askedBy === me) {
    // Recorded before it is sent: no pickup in this session sends it again.
    await delivered()
    await submit(`${n} answer: ${text}`)
    return 'current'
  }

  if (p !== null && isRelayFor(q, p)) {
    // Recorded first (the pane's save already did), and a failed submit surfaces: once recorded, no other branch may take it.
    await delivered()
    await submit(`${n} answer for epic ${q.epic}: ${text} — relay it per fleet.md E-relay`)
    return 'relay'
  }

  // Another session asked: ring its doorbell (no answer text); its own mod picks the answer up from the file.
  // Never when this session delivers the answer itself: its save already recorded it, so no pickup would.
  const isMine = p !== null && deliversItself(q, p)
  if (!isMine && q.askedBy !== '' && (await ring($, q.askedBy, DOORBELL(q.q)))) return 'asker'

  const orphan = `ORPHAN ${n} answer: ${text}`
  const successor = await successorOf($, q.worktree)
  if (successor !== null && successor !== q.askedBy) {
    await delivered()
    if (successor === me) {
      await submit(orphan)
      return 'successor'
    }
    if (await ring($, successor, orphan)) return 'successor'
  }

  await delivered()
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

// ── pickup: each answer delivered once ───────────────────────────────────────

/** The most answers the delivered record keeps per worktree. */
export const DELIVERED_MAX = 200

let queue: Promise<unknown> = Promise.resolve()

/** A queue steps run on: `serial` is this process's. */
export type Step = <T>(run: () => Promise<T>) => Promise<T>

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
 * trusted and answered. The record is the plugin store's, shared by every
 * session: `deliverAnswer` calls it on every route but `asker` (the pane's save
 * has already recorded, with `recordSent`, an answer this session delivers
 * itself), so no pickup anywhere sends an answer already delivered. Never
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
 * Records Q<q>'s answer as delivered in `worktree` from its signed fingerprint
 * and time, before its file holds it (the pane's save, store.ts `draftAnswer`):
 * no pickup in any session can find the answer written and not yet recorded.
 * `forgetSent` takes it back when the write then fails.
 */
export async function recordSent($: Host, worktree: string, q: number, fp: string, ms: number): Promise<void> {
  await setDelivered($, worktree, [{ e: `${q}:${fp}`, ms }])
}

export async function forgetSent($: Host, worktree: string, q: number, fp: string): Promise<void> {
  await setDelivered($, worktree, [], [`${q}:${fp}`])
}

/**
 * This session as routing and pickup read it: its id, its root's worktree, whether it is a sub-session
 * (`role=child` + `mode=sub`) there, and whether it is a fleet master (`role=master`, not `mode=sub`).
 */
export type Picker = { me: string; root: string; isSub: boolean; isFleetMaster: boolean }

/** Who this session is for routing and pickup; throws outside git. A marker that cannot be read counts as none. */
export async function picker($: Host): Promise<Picker> {
  const root = await currentRoot($)
  const none: FleetMarker = { role: '', mode: 'fleet' }
  const marker = await fleetMarker($, root).catch(() => none)
  return {
    me: await $.session.id(),
    root,
    isSub: marker.role === 'child' && marker.mode === 'sub',
    isFleetMaster: marker.role === 'master' && marker.mode !== 'sub',
  }
}

type Routed = Pick<Question, 'askedBy' | 'worktree' | 'epic' | 'fleetEpic'>

/**
 * Whether this session's pickup is due a question's answer: its own question in
 * any worktree (`asked_by` is this session), or, in a sub-session, any question
 * of its own worktree (a predecessor's, as its successor).
 */
export const isPickedUpBy = (q: Pick<Question, 'askedBy' | 'worktree'>, p: Picker): boolean =>
  (p.me !== '' && q.askedBy === p.me) || (p.isSub && norm(q.worktree) === norm(p.root))

/**
 * Whether a fleet master relays this answer to its own session (fleet.md E-relay): a fleet child's epic
 * question (its `epic` is the `fleetEpic` of the worktree that holds it) in another worktree. An epic-tagged
 * question anywhere else is routed to its asker like any other.
 */
export const isRelayFor = (q: Routed, p: Picker): boolean =>
  p.isFleetMaster && q.epic !== undefined && q.epic === q.fleetEpic && norm(q.worktree) !== norm(p.root)

/**
 * The one rule of who delivers an answer given in this session's pane: true
 * when this session delivers it itself (its own question, its worktree's in a
 * sub-session, or a fleet master's relay), so the pane's save records it as
 * delivered in the same step as the answer, and `deliverAnswer` never rings the
 * asker for it. False: the asker's own pickup takes it, after the doorbell.
 */
export const deliversItself = (q: Routed, p: Picker): boolean =>
  (p.me !== '' && q.askedBy === p.me) || isPickedUpBy(q, p) || isRelayFor(q, p)

/**
 * Submits each answered question this session is due (`isPickedUpBy`) that
 * reads trusted, answered (never a gate), answered IN the worktree its file is
 * in (`answered_in`, signed, so a copy in another worktree is never sent), above
 * that worktree's floor, and not delivered yet, as `Q<n> answer: <text>`: the
 * text is taken from the very read whose fingerprint held. Each is recorded, in
 * its worktree's record, before it is sent; a submit that rejects or is dropped
 * takes its record back, so a later pickup tries again. Returns the numbers
 * submitted; never throws. Never await it on a hook's path (start it detached
 * there): a submit settles only when its prompt enters, and the session may not be idle yet.
 * `step` is the queue its reads and records run on: this process's `serial`; a
 * test passes one that runs at once to stand for another process's session.
 */
export async function pickUpAnswers($: RouteHost, step: Step = serial): Promise<number[]> {
  type Due = { q: number; sent: Sent; text: string; worktree: string }
  let due: Due[]
  try {
    due = await step(async (): Promise<Due[]> => {
      const p = await picker($)
      // Each worktree's tag and record, read once per pickup.
      const tags = new Map<string, string | null>()
      const records = new Map<string, Delivered>()
      const fresh: Due[] = []
      for (const r of await listQuestionsStrict($)) {
        if (!isPickedUpBy(r, p) || !r.trusted || r.status !== 'answered' || r.answered === undefined || r.fp === '' || r.answeredMs === undefined) continue
        if (!tags.has(r.worktree)) tags.set(r.worktree, await worktreeTag($, r.worktree))
        const tag = tags.get(r.worktree)
        if (tag === null || tag === undefined || r.answeredIn !== tag) continue
        if (!records.has(r.worktree)) records.set(r.worktree, await delivered($, r.worktree))
        const record = records.get(r.worktree)!
        const e = `${r.q}:${r.fp}`
        if (r.answeredMs <= record.floor || record.sent.some(s => s.e === e)) continue
        fresh.push({ q: r.q, sent: { e, ms: r.answeredMs }, text: r.answered, worktree: r.worktree })
      }
      for (const worktree of new Set(fresh.map(r => r.worktree))) {
        await setDelivered($, worktree, fresh.filter(r => r.worktree === worktree).map(r => r.sent))
      }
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
      await step(() => setDelivered($, r.worktree, [], [r.sent.e])).catch(() => undefined)
    }
  }
  return done
}
