// The Questions pane: each question a card that says, without expanding, what
// is asked, where it came from (issue, step, agent, session), what state it is
// in and how long it has waited, with the story of a question as one line
// (card.ts is the model, story.ts the stepper). Home's cards come first, the
// most pressing first (grouped by epic for a fleet master), then the other
// worktrees' under `Elsewhere`, each saying where it lives. A fleet child's
// epic question seen here is relay-only: drawn read-only as a gate is, it says
// `answer it at the fleet master`, and a save of it is refused. A card expands
// to its context, its options and a free-text answer. `answer` records the
// person's answer, then delivers it (route.ts). `/marvin-questions` toggles
// the pane; the list refreshes at session start, at each turn's end, when the
// pane opens, and every 15 s while it is open or while a question this
// session asked waits; each refresh, and each delivery that reaches the
// session (another session's doorbell), starts a pickup of the answers it is
// due (route.ts). While a question waits or a gate is open a minute's beat
// redraws the pane and the band, so their ages move on though the list has
// not changed. Nothing redraws the pane while the person types an answer: a
// keystroke draws nothing, a poll that finds the same list writes nothing,
// and the pane leaves the beat while the open card's field holds unsent text,
// since a draw gives the field its value again (AOS-457). `focusQuestion` is
// where the band's rows land: the pane opened with that question expanded.
//
// Desktop and mobile draw the rich card (a frame in the state's colour, the
// story as an Svg); the terminal and VS Code draw the same card as text.
//
// Seated as a widget (the desktop app's small form of a pane, in the session
// rail beside the chat or a corner of it; `placement: 'widget'` on the render
// props, from Claude Code 2.1.330) the same hook draws a glance instead: the
// counts, the oldest wait and the three questions that have waited longest,
// one line each, nothing that needs a click. `/marvin-questions widget` opens
// the pane asking for that seat; a surface with no widgets opens the full pane.
// Any other seat, or none named (an older engine), draws the full pane.
import { atom, read, update } from 'claude-code'
import type { EngineInterface, On, Timer } from 'claude-code'

import type { QuestionsExpanded, QuestionsList, QuestionsRow } from '../../types'
import { age, breadcrumbs, COLOR, isStale, LABEL, labelOf, RELAY_LINE, sortCards, stateOf, STORY, storyIndex, WEIGHT, whereOf, type CardState } from './card'
import { deliverAnswer, deliversItself, forgetSent, isPickedUpBy, pickUpAnswers, picker, recordSent, serial, type Picker, type RouteHost } from './route'
import { draftAnswer, fleetMarker, listQuestionsStrict, readQuestion, type Question } from './store'
import { STORY_SIZE, storySvg } from './story'

export const PANE = 'marvin-questions'
export const TITLE = 'Questions'
const POLL_MS = 15_000

const list = atom({ plugin: 'marvin', key: 'questions.list' } as const, { isMaster: false, rows: [] }, { shape: 'list-3' })
const expanded = atom({ plugin: 'marvin', key: 'questions.expanded' } as const, null, { shape: 'expanded-1' })
/**
 * The answer typed into each question's field, by question number. A drawn `Input` value replaces what the person
 * has typed (AOS-457), so the draft lives here, outside every atom the pane reads: a keystroke stores it and draws
 * nothing, and a draw for any other reason gives the field back exactly what was typed.
 */
const drafts = new Map<number, string>()
/**
 * The full pane's own beat: moved on with the minute's beat, except while the open card's field holds unsent text,
 * since a draw gives the field its value again and takes the person's caret (AOS-457). A field emptied by hand
 * moves it at once, so the ages catch up. The band and the widget follow the shared beat, which never waits.
 */
const paneBeat = atom({ plugin: 'marvin', key: 'questions.paneBeat' } as const, 0, { shape: 'paneBeat-1' })

/** Whether the expanded card's answer field holds text not yet sent. */
async function isHolding($: $): Promise<boolean> {
  const open = await read($, expanded)
  return open !== null && (drafts.get(open.q) ?? '') !== ''
}
const notice = atom({ plugin: 'marvin', key: 'questions.notice' } as const, null, { shape: 'notice-1' })

type $ = EngineInterface

/**
 * A count moved on once a minute while a question waits or a gate is open. A
 * drawing that reads it is drawn again at each move, so the ages it shows (taken
 * from the clock as it draws) move on though the list has not changed.
 */
const beat = atom({ plugin: 'marvin', key: 'questions.beat' } as const, 0, { shape: 'beat-1' })
const BEAT_MS = 60_000

/**
 * The rows in scope, as the band counts them. Read while drawing, it subscribes
 * the band to the list.
 */
export async function listRows($: $): Promise<QuestionsRow[]> {
  return (await read($, list)).rows
}

/** Read while drawing, it subscribes the drawing to the minute's beat, so its ages are drawn again as time passes. */
export async function readBeat($: $): Promise<number> {
  return read($, beat)
}

let beating: Timer | undefined

/** Whether a question waits on the person: one waiting for an answer, or a gate open in the prompt. */
const isPending = (r: QuestionsRow): boolean => stateOf(r) === 'waiting' || stateOf(r) === 'gate'

/** Keeps the beat running exactly while a question waits or a gate is open: with neither, the band draws nothing and no wait is being counted. */
function syncBeat($: $, rows: readonly QuestionsRow[]): void {
  if (!rows.some(isPending)) {
    beating?.cancel()
    beating = undefined
    return
  }
  beating ??= $.clock.every(BEAT_MS, () => void tickBeat($).catch(() => undefined))
}

/** One minute's beat: the band and the widget always; the full pane only while no answer is being typed. */
async function tickBeat($: $): Promise<void> {
  await update($, beat, n => n + 1)
  if (!(await isHolding($))) await update($, paneBeat, n => n + 1)
}

// ── answering ────────────────────────────────────────────────────────────────

export type Answered = 'delivered' | 'asker' | 'gone' | 'gate' | 'relay' | 'untrusted' | 'refused' | 'failed'

/**
 * Records the answer to Q<q> and delivers it. Re-reads the file first, so a
 * pane drawn before the question was resolved or answered delivers nothing
 * ('gone'); a gate, a relay-only question ('relay': a fleet child's epic
 * question, answered at the fleet master), an untrusted file or a secret
 * leaves the file as it was and delivers nothing; a delivery that fails after the answer was saved is 'failed'.
 * Another live session's question (a sub-session's included) is saved and its
 * asker's doorbell rung ('asker'): that session's own mod picks it up from the
 * file and submits it there.
 */
export async function answer($: RouteHost, q: number, text: string): Promise<Answered> {
  const saved = await saveAnswer($, q, text)
  if (typeof saved === 'string') return saved
  try {
    return (await deliverAnswer($, saved.question, text, saved.picker)) === 'asker' ? 'asker' : 'delivered'
  } catch {
    return 'failed'
  }
}

const SAID: Record<Answered, (q: number) => string> = {
  delivered: q => `Q${q}: answer sent to Marvin.`,
  asker: q => `Q${q}: answer sent to the asking session; its mod delivers it.`,
  gone: q => `Q${q} is already resolved; nothing was sent.`,
  gate: q => `Q${q} is a decision gate: answer in the question prompt.`,
  relay: q => `Q${q} is read-only here: ${RELAY_LINE}; nothing was sent.`,
  untrusted: q => `Q${q} was not opened here; it is read-only and nothing was sent.`,
  refused: () => 'that answer looks like it contains a secret; it was not saved',
  failed: q => `Q${q}: answer saved but not delivered — tell Marvin \`Q${q} answer: …\` in the prompt`,
}

/** The pane's send: never echoes the text; an empty or blank answer is ignored. */
async function send($: $, q: number, text: string): Promise<void> {
  if (text.trim() === '') return
  let said: { q: number; text: string; tone: 'ok' | 'warn' }
  try {
    const out = await answer($, q, text)
    said = { q, text: SAID[out](q), tone: out === 'delivered' || out === 'asker' ? 'ok' : 'warn' }
    // A refused draft holds what looked like a secret: it is not kept on screen either.
    drafts.delete(q)
  } catch {
    said = { q, text: `Q${q}: the answer could not be recorded; nothing was sent.`, tone: 'warn' }
  }
  await update($, notice, () => said)
  await refresh($)
}

/**
 * The save of an answer, as one route.ts `serial` step: re-reads Q<q>, refuses
 * a relay-only one ('relay', writing nothing: the card is read-only, and this
 * holds when a save comes past it, or the card was drawn before the question
 * became relay-only), and records the answer. When this session delivers it
 * itself (route.ts `deliversItself`: its own question, its worktree's in a
 * sub-session, or a fleet master's relay) the answer is recorded as delivered
 * first, from its signed fingerprint, and only then written (taken back if the
 * write fails), all in that one step: no pickup in any session finds it written
 * and not recorded. Never merely because the file is in this worktree: the
 * record is shared by every session, and another asker in the same folder picks
 * its answer up from it. `answer` runs it, then `deliverAnswer` with the same
 * reading of this session (`picker`, null when it could not be read), so the
 * save and the delivery always decide by one read.
 */
export function saveAnswer(
  $: RouteHost,
  q: number,
  text: string,
): Promise<{ question: Question; picker: Picker | null } | 'gone' | 'gate' | 'relay' | 'untrusted' | 'refused'> {
  return serial(async () => {
    const current = await readQuestion($, q)
    if (current === null || current.status === 'answered') return 'gone'
    if (current.relayOnly) return 'relay'
    const draft = await draftAnswer($, q, text)
    if (typeof draft === 'string') return draft
    const me = await picker($).catch(() => null)
    const isRecorded = me !== null && deliversItself(current, me)
    if (isRecorded) await recordSent($, draft.worktree, q, draft.fp, draft.answeredMs)
    try {
      await draft.write()
    } catch (error) {
      if (isRecorded) await forgetSent($, draft.worktree, q, draft.fp).catch(() => undefined)
      throw error
    }
    return { question: current, picker: me }
  })
}

// ── the list ─────────────────────────────────────────────────────────────────

/**
 * Re-reads the questions into the list atom; a failure keeps the last list and
 * never throws. In every session it also starts a pickup of the answers this
 * session is due (route.ts `pickUpAnswers`: its own questions in any worktree,
 * and in a sub-session its worktree's; each sent once), so every refresh, at
 * session start, at a turn's end, on either poll and on a doorbell's arrival,
 * picks them up. The pickup is never awaited: a submit settles only when its
 * prompt enters, and a session.start or turn.complete hook that waited on it could hang.
 */
export async function refresh($: $): Promise<void> {
  try {
    void pickUpAnswers($)
    // Both throw when the listing fails (no work tree, the worktree list, the store), so the last list stays.
    const me = await picker($)
    const isMaster = (await fleetMarker($, me.root)).role === 'master'
    const found = await listQuestionsStrict($)
    const rows: QuestionsRow[] = found.map(r => ({
      q: r.q,
      brief: r.brief,
      status: r.status,
      ...(r.epic === undefined ? {} : { epic: r.epic }),
      trusted: r.trusted,
      location: r.location,
      ...(r.relayOnly ? { relayOnly: true as const } : {}),
      opened: r.opened,
      ...(r.issue === undefined ? {} : { issue: r.issue }),
      ...(r.issueTitle === undefined ? {} : { issueTitle: r.issueTitle }),
      ...(r.issueUrl === undefined ? {} : { issueUrl: r.issueUrl }),
      ...(r.step === undefined ? {} : { step: r.step }),
      ...(r.agent === undefined ? {} : { agent: r.agent }),
      ...(r.sessionTitle === undefined ? {} : { sessionTitle: r.sessionTitle }),
    }))
    // A poll that finds the same list writes nothing, so nothing is drawn again (AOS-457). The rows are built
    // in one key order, so their JSON is equal exactly when they are.
    const next = { isMaster, rows }
    const last = await read($, list)
    if (JSON.stringify(last) !== JSON.stringify(next)) await update($, list, () => next)
    syncBeat($, rows)
    // Polled while an answer this session is due may still come: one of its own questions, anywhere, waits.
    syncPickup($, found.some(r => r.trusted && r.status === 'open' && isPickedUpBy(r, me)))
    // The expanded detail follows its row: gone, it closes; answered or re-trusted, it shows so (no stale options).
    const open = await read($, expanded)
    const row = open === null ? undefined : rows.find(r => r.q === open.q)
    if (open !== null && row === undefined) await update($, expanded, () => null)
    else if (open !== null && row !== undefined && (row.status !== open.status || row.trusted !== open.trusted)) {
      await update($, expanded, d => (d === null || d.q !== row.q ? d : { ...d, status: row.status, trusted: row.trusted }))
    }
  } catch {
    // Keep what the pane shows.
  }
}

/** Clears what the last session left in the pane (an expanded row, a draft, a notice). */
export async function resetPane($: $): Promise<void> {
  await update($, expanded, () => null)
  drafts.clear()
  await update($, notice, () => null)
}

/**
 * Keeps the person's typing for Q<q>, drawing nothing. Only a field emptied by hand draws: once, so the pane's
 * ages catch up with the beats it let pass.
 */
function keepDraft($: $, q: number, text: string): void {
  const had = (drafts.get(q) ?? '') !== ''
  if (text === '') drafts.delete(q)
  else drafts.set(q, text)
  if (had && text === '') void update($, paneBeat, n => n + 1).catch(() => undefined)
}

/**
 * Expands Q<q>: reads its file and shows its context, its options and the
 * answer field (any other question folds, one is expanded at a time). One
 * resolved meanwhile is said so in the pane. It never folds Q<q>.
 */
async function expand($: $, q: number): Promise<void> {
  const found = await readQuestion($, q).catch(() => null)
  if (found === null) {
    await update($, notice, () => ({ q, text: SAID.gone(q), tone: 'warn' as const }))
    await refresh($)
    return
  }
  const { status, context, options, suggested, trusted } = found
  const detail: QuestionsExpanded = { q, status, context, options, suggested, trusted }
  await update($, expanded, () => detail)
  await update($, notice, () => null)
}

/** A card's own press: folds Q<q> when it is the one expanded, else expands it. */
async function toggle($: $, q: number): Promise<void> {
  if ((await read($, expanded))?.q === q) {
    await update($, expanded, () => null)
    return
  }
  await expand($, q)
}

/**
 * Opens the pane with Q<q> expanded: where a row of the band lands. It only
 * ever expands: the same row pressed twice, however close together, leaves the
 * question expanded (a press never reads the fold to decide), and one resolved
 * meanwhile is said so in the pane.
 */
export async function focusQuestion($: $, q: number): Promise<void> {
  await openPane($)
  await expand($, q)
}

// ── opening, closing, polling ────────────────────────────────────────────────

/** Blank as a surface reads a tab's label: nothing but whitespace and zero-width marks. */
const BLANK = /^(?:\s|\u200c|\u200d|\u200e|\u200f|\u061c|\ufe0e|\ufe0f)*$/

/**
 * An open of the pane with its tab's title in place: a missing or blank title,
 * or the bare id (what the engine labels an untitled pane with), becomes
 * `Questions`; a title someone chose is handed back untouched.
 */
export const withTitle = <E extends { id: string; title?: string }>(e: E): E =>
  typeof e.title !== 'string' || BLANK.test(e.title) || e.title === e.id ? { ...e, title: TITLE } : e

let poll: Timer | undefined
let picking: Timer | undefined

/**
 * Keeps a session's pickup poll running exactly while a question it is due the
 * answer of waits (its own, in any worktree; in a sub-session, its worktree's),
 * whether the pane is open or not: every POLL_MS a refresh, which starts a
 * pickup of what another session's pane saved (route.ts `pickUpAnswers`). The
 * doorbell's arrival starts one at once; this poll is what remains when the
 * engine has no such event or the doorbell was not delivered.
 */
function syncPickup($: $, isWanted: boolean): void {
  if (!isWanted) {
    picking?.cancel()
    picking = undefined
    return
  }
  picking ??= $.clock.every(POLL_MS, () => void refresh($))
}

const stopPoll = () => {
  poll?.cancel()
  poll = undefined
}

async function isOpen($: $): Promise<boolean> {
  return (await $.ui.panes()).some(p => p.id === PANE)
}

async function tick($: $): Promise<void> {
  try {
    if (!(await isOpen($))) {
      stopPoll()
      return
    }
  } catch {
    // The engine's record could not be read: keep polling until the pane's close says otherwise.
  }
  await refresh($)
}

/** How the pane is opened: `widget` asks the surface to start it in a widget's seat. */
export type Opening = { widget?: boolean }

/**
 * What an open of the pane hands the engine: its id and its tab's title, and
 * for a widget `placement: 'widget'` (from Claude Code 2.1.330). That is a
 * request the surface decides: the desktop app starts the pane as a widget, a
 * surface with no widgets opens the full pane, and an older engine drops the
 * word. A surface reads it when it first shows the pane, so asked of a pane
 * already seated it may change nothing; no call moves a widget.
 */
export const opening = (how: Opening = {}): { id: string; title: string; placement?: 'widget' } => ({
  id: PANE,
  title: TITLE,
  ...(how.widget === true ? { placement: 'widget' as const } : {}),
})

/** Opens the pane (as a widget when asked), refreshes the list, and polls while it stays open. */
export async function openPane($: $, how: Opening = {}): Promise<void> {
  // Held in a name of its own: an engine before 2.1.330 has no `placement` in its types, and takes the open all the same.
  const pane = opening(how)
  await $.ui.open(pane)
  await refresh($)
  poll ??= $.clock.every(POLL_MS, () => void tick($))
}

async function togglePane($: $): Promise<string> {
  if (await isOpen($).catch(() => false)) {
    stopPoll()
    await $.ui.close({ id: PANE })
    return 'Questions pane closed.'
  }
  await openPane($)
  return 'Questions pane opened.'
}

/**
 * `/marvin-questions widget`: opens the pane asking for the widget seat. An
 * open pane is asked again and never closed (the plain command closes it).
 */
async function openWidget($: $): Promise<string> {
  const wasOpen = await isOpen($).catch(() => false)
  await openPane($, { widget: true })
  return wasOpen
    ? 'Questions pane is already open: asked again for the widget seat. If it did not move, minimize it in the app, or close it with /marvin-questions and run /marvin-questions widget.'
    : 'Questions pane opened as a widget (the desktop app; a surface without widgets shows the full pane).'
}

// ── drawing ──────────────────────────────────────────────────────────────────

/** The states, most pressing first. */
const STATES = (Object.keys(WEIGHT) as CardState[]).sort((a, b) => WEIGHT[a] - WEIGHT[b])

/** A state's mark, so the label never rests on colour alone. */
export const GLYPH: Record<CardState, string> = { waiting: '●', gate: '◆', answered: '✓', untrusted: '!' }

/** The states that wait on nobody's answer here are drawn dimmed. */
export const DIMMED: Record<CardState, boolean> = { waiting: false, gate: false, answered: true, untrusted: true }

/** A state's count in the header: `2 waiting`, `1 gate`, `2 gates`. */
const counted = (state: CardState, n: number): string =>
  state === 'gate' ? `${n} ${n === 1 ? 'gate' : 'gates'}` : state === 'untrusted' ? `${n} ${LABEL.untrusted}` : `${n} ${state}`

/** The most questions a widget's glance lists. */
const GLANCE_ROWS = 3

const EDGES = ['top', 'right', 'bottom', 'left'] as const
type Edge = (typeof EDGES)[number]

/**
 * The edges of the chat area a widget is anchored on, as the render props say
 * them (`anchoredEdges`): `["bottom", "right"]` in that corner, `["right"]`
 * stacked on another widget there, none in the session rail (the column beside
 * the chat). Anything that is not one of the four edges is ignored, and no list
 * at all reads as the rail.
 */
const anchoredOn = (edges: unknown): Edge[] => (Array.isArray(edges) ? EDGES.filter(edge => edges.includes(edge)) : [])

/** A label that already ends with the marker keeps it alone: the pane never doubles it. */
const RECOMMENDED = /\(recommended\)\s*$/i

const SEP = ' › '

/** The story as one line of text, in three parts: the steps behind, the current one, the steps to come. */
const storyText = (at: number): { before: string; now: string; after: string } => ({
  before: STORY.slice(0, at)
    .map(step => `${step} ✓${SEP}`)
    .join(''),
  now: `${STORY[at]} ●`,
  after: STORY.slice(at + 1)
    .map(step => `${SEP}${step}`)
    .join(''),
})

/** The heading of the other worktrees' cards. */
const ELSEWHERE = 'Elsewhere'

/**
 * The groups in the order they came, the cards of each sorted. Home's cards
 * first, under no heading (a fleet master: one group per epic, then `other`;
 * an epic's questions group under it wherever they live, as a child asks in its
 * own worktree); then the other worktrees' cards under `Elsewhere`.
 */
const groupsOf = (value: QuestionsList, now: number): { head: string | null; rows: QuestionsRow[] }[] => {
  const isHere = (r: QuestionsRow) => whereOf(r) === null || (value.isMaster && r.epic !== undefined)
  const here = value.rows.filter(isHere)
  const away = value.rows.filter(r => !isHere(r))
  const groups: { head: string | null; rows: QuestionsRow[] }[] = []
  if (!value.isMaster) {
    if (here.length > 0) groups.push({ head: null, rows: here })
  } else {
    const epics = new Map<string, QuestionsRow[]>()
    for (const r of here.filter(r => r.epic !== undefined)) epics.set(r.epic!, [...(epics.get(r.epic!) ?? []), r])
    groups.push(...[...epics].map(([head, rows]) => ({ head, rows })))
    const other = here.filter(r => r.epic === undefined)
    if (other.length > 0) groups.push({ head: 'other', rows: other })
  }
  if (away.length > 0) groups.push({ head: ELSEWHERE, rows: away })
  return groups.map(g => ({ head: g.head, rows: sortCards(g.rows, now) }))
}

export const registerQuestionsPane = (on: On): void => {
  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const els = $.ui.resolve(e)
    const { Box, Button, Input, Link, Markdown, Text } = els
    // The rich card is the desktop's and the mobile apps'. Every other surface gets the text card, VS Code
    // included (its table has an Svg; the terminal's constructor draws an empty Box), so the surface is asked.
    const isRich = e.surface === 'desktop' || e.surface === 'mobile'
    const Svg = isRich && 'Svg' in els ? els.Svg : undefined
    const value = await read($, list)

    // A state's count as a chip in its colour (what waits on the person stands out, the rest is dimmed), and a
    // row of them for the states that have any.
    const count = (state: CardState) => value.rows.filter(r => stateOf(r) === state).length
    const chip = (state: CardState) => (
      <Text color={COLOR[state]} {...(DIMMED[state] ? { dimColor: true } : { weight: 'semibold' as const })}>
        {counted(state, count(state))}
      </Text>
    )
    const chips = (states: CardState[]) =>
      states.filter(s => count(s) > 0).flatMap((s, i) => (i === 0 ? [chip(s)] : [<Text dimColor> · </Text>, chip(s)]))
    /** `oldest <age>` for the question that has waited longest (sortCards puts it first among the waiting), highlighted from a day on. */
    const oldestWait = (now: number) => {
      const oldest = sortCards(
        value.rows.filter(r => stateOf(r) === 'waiting'),
        now,
      )[0]
      return oldest === undefined ? null : (
        <Text {...(isStale(oldest.opened, now) ? { color: COLOR.waiting, weight: 'bold' as const } : { dimColor: true })}>
          {`oldest ${age(oldest.opened, now)}`}
        </Text>
      )
    }

    /**
     * What a widget draws: read in one look, and whole without a click (a click may not reach a widget, so
     * there is no Button, no Input and no Link). The counts and the oldest wait, then the questions that
     * have waited longest, one line each: the state's mark, `Q<n>`, the brief cut at its end, the age.
     *
     * One skeleton in every seat, so it reads the same wherever the person moves it: the counts that wait
     * on them at the start of the first line and the oldest wait at its end, the rows under it, each age at
     * its row's end. The seat sets how much room it takes. In the session rail (no anchored edge) it is a
     * tile in a column of its own: a gap under the counts, and a last quiet line for how many more wait and
     * for the counts that wait on nobody (answered, not opened here). Anchored on an edge of the chat area
     * (a corner, or stacked on another widget there) it lies over the chat, so it is as short as it can
     * be: no gap, no last line, only what waits on the person.
     */
    const glance = (now: number, isRail: boolean) => {
      // sortCards puts the waiting before the gates and the longest wait first: gates fill the rows the waiting leave.
      const pending = sortCards(value.rows.filter(isPending), now)
      if (pending.length === 0) {
        return (
          <Box key="questions-glance" flexDirection="column">
            <Text dimColor>Nothing waiting on you.</Text>
          </Box>
        )
      }
      const listed = pending.slice(0, GLANCE_ROWS)
      const more = pending.length - listed.length
      const oldest = oldestWait(now)
      const rest = chips(STATES.filter(s => DIMMED[s]))
      const line = (r: QuestionsRow) => {
        const state = stateOf(r)
        return (
          <Box key={`glance-row:${r.q}`} flexDirection="row" justifyContent="space-between" columnGap={2}>
            <Box flexShrink={1}>
              <Text wrap="truncate-end">
                <Text color={COLOR[state]}>{GLYPH[state]}</Text>
                <Text weight="semibold">{` Q${r.q} `}</Text>
                {r.brief}
              </Text>
            </Box>
            <Box flexShrink={0}>
              <Text {...(isStale(r.opened, now) ? { color: COLOR[state], weight: 'bold' as const } : { dimColor: true })}>{age(r.opened, now)}</Text>
            </Box>
          </Box>
        )
      }
      return (
        <Box key="questions-glance" flexDirection="column" {...(isRail ? { rowGap: 'sm' as const } : {})}>
          {/* The counts are never cut: where the seat is too narrow for one line, the oldest wait moves under them. */}
          <Box key="glance-head" flexDirection="row" flexWrap="wrap" justifyContent="space-between" columnGap={2}>
            <Box flexShrink={1}>
              <Text>{chips(STATES.filter(s => !DIMMED[s]))}</Text>
            </Box>
            {oldest !== null && <Box flexShrink={0}>{oldest}</Box>}
          </Box>
          <Box flexDirection="column">{listed.map(line)}</Box>
          {isRail && (more > 0 || rest.length > 0) && (
            <Box key="glance-foot" flexDirection="row" flexWrap="wrap" justifyContent="space-between" columnGap={2}>
              {more > 0 && (
                <Box key="glance-more" flexShrink={0}>
                  <Text dimColor>{`+${more} more`}</Text>
                </Box>
              )}
              {rest.length > 0 && (
                <Box key="glance-rest" flexShrink={1}>
                  <Text wrap="truncate-end">{rest}</Text>
                </Box>
              )}
            </Box>
          )}
        </Box>
      )
    }

    // The seat, as the engine names it (from 2.1.330; before it `dock`, `inline` or no word at all). Only
    // `widget` draws the glance: a missing word and any other value draw the full pane, as a dock.
    const seat = e.props as { placement?: unknown; anchoredEdges?: unknown }
    if (seat.placement === 'widget') {
      // Reading the beat draws the glance again at each one: its ages are taken from the clock as it draws.
      const [now] = await Promise.all([$.clock.now(), readBeat($)])
      return glance(now, anchoredOn(seat.anchoredEdges).length === 0)
    }

    const open = await read($, expanded)
    const said = await read($, notice)
    // Reading the pane's beat draws the pane again at each one: the ages below are taken from the clock as it
    // draws. That beat waits while the open card's field holds unsent text (AOS-457).
    const [now] = await Promise.all([$.clock.now(), read($, paneBeat)])
    // The stepper at its own size, scaled down where the pane is narrower than it (a cell is about 8px), but
    // never so far that its labels stop being legible.
    const storyWidth = Math.max(STORY_SIZE.minWidth, Math.min(STORY_SIZE.width, (e.props.bodyColumns || 40) * 8 - 48))
    const storyHeight = Math.round((storyWidth * STORY_SIZE.height) / STORY_SIZE.width)

    const header = () => {
      const hasPending = count('waiting') + count('gate') > 0
      const oldest = oldestWait(now)
      const rest = chips(STATES.filter(s => DIMMED[s]))
      // No count is ever cut: where the pane is too narrow for one row, the oldest age moves under the counts.
      return (
        <Box key="questions-head" flexDirection="row" flexWrap="wrap" justifyContent="space-between" columnGap={2}>
          <Box flexShrink={1}>{hasPending ? <Text>{chips(STATES)}</Text> : <Text dimColor>Nothing waiting on you.</Text>}</Box>
          {hasPending && oldest !== null && <Box flexShrink={0}>{oldest}</Box>}
          {!hasPending && rest.length > 0 && (
            <Box flexShrink={0}>
              <Text>{rest}</Text>
            </Box>
          )}
        </Box>
      )
    }

    const story = (r: QuestionsRow) => {
      const state = stateOf(r)
      const at = storyIndex(state)
      if (Svg !== undefined) {
        const drawn = storySvg(at, COLOR[state], `Step ${at + 1} of ${STORY.length}: ${STORY[at]} — ${labelOf(r)}`)
        return <Svg source={drawn.source} alt={drawn.alt} width={storyWidth} height={storyHeight} />
      }
      const told = storyText(at)
      return (
        <Text wrap="truncate-end">
          {told.before === '' ? null : <Text dimColor>{told.before}</Text>}
          <Text color={COLOR[state]} weight="semibold">
            {told.now}
          </Text>
          {told.after === '' ? null : <Text dimColor>{told.after}</Text>}
        </Text>
      )
    }

    // A relay-only question is read-only here, as a gate is: no options and no field (its save is refused too).
    const detail = (d: QuestionsExpanded, r: QuestionsRow) => {
      const canAnswer = d.trusted && d.status === 'open' && r.relayOnly !== true
      const text = drafts.get(d.q) ?? ''
      return (
        <Box flexDirection="column" marginTop="sm" paddingLeft={isRich ? 0 : 2}>
          <Markdown text={d.context.trim() === '' ? '_No context given._' : d.context} />
          {!d.trusted && <Text color={COLOR.untrusted}>This file is read-only: none of it is sent as your answer.</Text>}
          {canAnswer &&
            d.options.map((o, i) => (
              <Button key={`opt:${d.q}:${i + 1}`} onPress={() => send($, d.q, o.label)}>
                {o.label}
                {i + 1 === d.suggested && !RECOMMENDED.test(o.label) ? ' (Recommended)' : ''}
                {o.detail === '' ? '' : <Text dimColor> — {o.detail}</Text>}
              </Button>
            ))}
          {/* The one send control on every surface: Enter in the field, which the surface labels `send`. */}
          {canAnswer && (
            <Input
              key={`answer:${d.q}`}
              placeholder="Or type your answer"
              submitLabel="send"
              value={text}
              rows={2}
              onInput={value => keepDraft($, d.q, value)}
              onSubmit={value => send($, d.q, value)}
            />
          )}
        </Box>
      )
    }

    const card = (r: QuestionsRow) => {
      const state = stateOf(r)
      const color = COLOR[state]
      const isDim = DIMMED[state]
      const label = `${GLYPH[state]} ${labelOf(r)}`
      const crumbs = breadcrumbs(r)
      const where = whereOf(r)
      // Only a file written here, and only an https address, is ever a link: a hand-edited file may carry any.
      const isLinked = r.trusted && Boolean(r.issue) && typeof r.issueUrl === 'string' && r.issueUrl.startsWith('https://')
      // The frame's padding is a step name: each rich surface sizes it on its own spacing scale.
      const frame = isRich
        ? { borderStyle: 'round', borderColor: color, ...(isDim ? { borderDimColor: true } : {}), paddingX: 'md' as const, paddingY: 'sm' as const }
        : {}
      return (
        <Box key={`row:${r.q}`} flexDirection="column" {...frame}>
          <Box flexDirection="row" justifyContent="space-between" columnGap={2}>
            <Box flexShrink={1}>
              {state === 'waiting' ? (
                <Text backgroundColor={color} color="inverseText" weight="semibold" wrap="truncate-end">{` ${label} `}</Text>
              ) : (
                <Text color={color} wrap="truncate-end" {...(isDim ? { dimColor: true } : { weight: 'semibold' as const })}>
                  {label}
                </Text>
              )}
            </Box>
            <Box flexShrink={0}>
              <Text {...(!isDim && isStale(r.opened, now) ? { color, weight: 'bold' as const } : { dimColor: true })}>{age(r.opened, now)}</Text>
            </Box>
          </Box>
          <Button key={`q:${r.q}`} plain onPress={() => toggle($, r.q)}>
            <Text weight="semibold">{`Q${r.q} ${r.brief}`}</Text>
          </Button>
          {crumbs.length > 0 && (
            <Text>
              {crumbs.flatMap((crumb, i) => [
                ...(i === 0 ? [] : [<Text dimColor>{SEP}</Text>]),
                i === 0 && isLinked ? <Link href={r.issueUrl!}>{crumb}</Link> : crumb,
              ])}
            </Text>
          )}
          {r.sessionTitle !== undefined && r.sessionTitle !== '' && (
            <Text dimColor wrap="truncate-end">
              {r.sessionTitle}
            </Text>
          )}
          {where !== null && (
            <Text dimColor wrap="truncate-end">
              {where}
            </Text>
          )}
          {story(r)}
          {open?.q === r.q && detail(open, r)}
        </Box>
      )
    }

    return (
      <Box flexDirection="column" gap="md">
        {said !== null && <Text color={said.tone === 'ok' ? 'success' : 'warning'}>{said.text}</Text>}
        {header()}
        {groupsOf(value, now).map(g => (
          <Box key={`g:${g.head ?? ''}`} flexDirection="column" gap="md">
            {g.head !== null && <Text weight="semibold">{g.head}</Text>}
            {g.rows.map(card)}
          </Box>
        ))}
      </Box>
    )
  })

  // Every open of the pane reaches the engine titled, whoever made it (withTitle); a failure passes the open on.
  on('ui.open', { id: PANE }, ($, e, next) => next(withTitle(e))).catch(($, e, next) => next(e))

  // Never keeps the pane open: it only stops the poll, and on a failure the close goes on.
  on('ui.close', { id: PANE }, ($, e, next) => {
    stopPoll()
    return next(e)
  }).catch(($, e, next) => next(e))

  on('turn.complete', async ($, e, next) => {
    await refresh($)
    return next(e)
  })

  // A delivery reaching this session (another session's doorbell among them): queued as it came, then a
  // pickup starts, never awaited (a hook that waits on its own submit inside the receiver's turn hangs). The
  // pickup reads only signed files this session is due, so what the delivery says is never trusted for it.
  // On a failure the delivery goes on unchanged.
  on('session.receive', async ($, e, next) => {
    const queued = await next(e)
    void pickUpAnswers($)
    return queued
  }).catch(($, e, next) => next(e))

  // `/marvin-questions`, registered in start.ts under this literal name: plain, it toggles the pane; with
  // `widget` after the name it opens the pane asking for the widget seat. Anything else typed there changes
  // nothing and says so.
  on('command.run', { command: 'marvin-questions' }, async ($, e) => {
    const typed = typeof e.args === 'string' ? e.args.trim() : ''
    const isWidget = typed.toLowerCase() === 'widget'
    if (typed !== '' && !isWidget) {
      const shown = typed.length > 40 ? typed.slice(0, 40) : typed
      return { text: `Unknown argument "${shown}": /marvin-questions toggles the pane; /marvin-questions widget opens it as a widget.` }
    }
    try {
      return { text: isWidget ? await openWidget($) : await togglePane($) }
    } catch {
      return { text: isWidget ? 'The Questions pane could not be opened as a widget.' : 'The Questions pane could not be toggled.' }
    }
  })
}
