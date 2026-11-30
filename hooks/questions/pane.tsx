// The Questions pane: each question a card that says, without expanding, what
// is asked, where it came from (issue, step, agent, session), what state it is
// in and how long it has waited, with the story of a question as one line
// (card.ts is the model, story.ts the stepper). The most pressing card comes
// first (grouped by epic for a fleet master); a card expands to its context,
// its options and a free-text answer. `answer` records the person's answer,
// then delivers it (route.ts). `/marvin-questions` toggles the pane; the list
// refreshes at session start, at each turn's end, when the pane opens, and
// every 15 s while it is open. While a question waits or a gate is open a
// minute's beat redraws the pane and the band, so their ages move on though
// the list has not changed. `focusQuestion` is where the band's rows land: the
// pane opened with that question expanded.
//
// Desktop and mobile draw the rich card (a frame in the state's colour, the
// story as an Svg); the terminal and VS Code draw the same card as text.
import { atom, read, update } from 'claude-code'
import type { EngineInterface, On, Timer } from 'claude-code'

import type { QuestionsExpanded, QuestionsList, QuestionsRow } from '../../types'
import { age, breadcrumbs, COLOR, isStale, LABEL, sortCards, stateOf, STORY, storyIndex, WEIGHT, type CardState } from './card'
import { deliverAnswer, type RouteHost } from './route'
import { fleetRole, listQuestionsStrict, markAnswered, readQuestion } from './store'
import { STORY_SIZE, storySvg } from './story'

export const PANE = 'marvin-questions'
export const TITLE = 'Questions'
const POLL_MS = 15_000

const list = atom({ plugin: 'marvin', key: 'questions.list' } as const, { isMaster: false, rows: [] }, { shape: 'list-1' })
const expanded = atom({ plugin: 'marvin', key: 'questions.expanded' } as const, null, { shape: 'expanded-1' })
const draft = atom({ plugin: 'marvin', key: 'questions.draft' } as const, null, { shape: 'draft-1' })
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

/** Keeps the beat running exactly while a question waits or a gate is open: with neither, the band draws nothing and no wait is being counted. */
function syncBeat($: $, rows: readonly QuestionsRow[]): void {
  const isPending = rows.some(r => stateOf(r) === 'waiting' || stateOf(r) === 'gate')
  if (!isPending) {
    beating?.cancel()
    beating = undefined
    return
  }
  beating ??= $.clock.every(BEAT_MS, () => void update($, beat, n => n + 1).catch(() => undefined))
}

// ── answering ────────────────────────────────────────────────────────────────

export type Answered = 'delivered' | 'gone' | 'gate' | 'untrusted' | 'refused' | 'failed'

/**
 * Records the answer to Q<q> and delivers it. Re-reads the file first, so a
 * pane drawn before the question was resolved or answered delivers nothing
 * ('gone'); a gate, an untrusted file or a secret leaves the file as it was and
 * delivers nothing; a delivery that fails after the answer was saved is 'failed'.
 */
export async function answer($: RouteHost, q: number, text: string): Promise<Answered> {
  const current = await readQuestion($, q)
  if (current === null || current.status === 'answered') return 'gone'
  const marked = await markAnswered($, q, text)
  if (marked !== 'ok') return marked
  try {
    await deliverAnswer($, current, text)
    return 'delivered'
  } catch {
    return 'failed'
  }
}

const SAID: Record<Answered, (q: number) => string> = {
  delivered: q => `Q${q}: answer sent to Marvin.`,
  gone: q => `Q${q} is already resolved; nothing was sent.`,
  gate: q => `Q${q} is a decision gate: answer in the question prompt.`,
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
    said = { q, text: SAID[out](q), tone: out === 'delivered' ? 'ok' : 'warn' }
    // A refused draft holds what looked like a secret: it is not kept on screen either.
    await update($, draft, () => null)
  } catch {
    said = { q, text: `Q${q}: the answer could not be recorded; nothing was sent.`, tone: 'warn' }
  }
  await update($, notice, () => said)
  await refresh($)
}

// ── the list ─────────────────────────────────────────────────────────────────

/** Re-reads the questions into the list atom; a failure keeps the last list and never throws. */
export async function refresh($: $): Promise<void> {
  try {
    // Both throw when the listing fails (no work tree, the worktree list, the store), so the last list stays.
    const isMaster = (await fleetRole($)) === 'master'
    const rows: QuestionsRow[] = (await listQuestionsStrict($)).map(r => ({
      q: r.q,
      brief: r.brief,
      status: r.status,
      ...(r.epic === undefined ? {} : { epic: r.epic }),
      trusted: r.trusted,
      opened: r.opened,
      ...(r.issue === undefined ? {} : { issue: r.issue }),
      ...(r.issueTitle === undefined ? {} : { issueTitle: r.issueTitle }),
      ...(r.issueUrl === undefined ? {} : { issueUrl: r.issueUrl }),
      ...(r.step === undefined ? {} : { step: r.step }),
      ...(r.agent === undefined ? {} : { agent: r.agent }),
      ...(r.sessionTitle === undefined ? {} : { sessionTitle: r.sessionTitle }),
    }))
    await update($, list, () => ({ isMaster, rows }))
    syncBeat($, rows)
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
  await update($, draft, () => null)
  await update($, notice, () => null)
}

async function toggle($: $, q: number): Promise<void> {
  const open = await read($, expanded)
  if (open?.q === q) {
    await update($, expanded, () => null)
    return
  }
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

/**
 * Opens the pane with Q<q> expanded: where a row of the band lands. A question
 * already expanded stays so (the same row pressed twice never folds it), and
 * one resolved meanwhile is said so in the pane.
 */
export async function focusQuestion($: $, q: number): Promise<void> {
  await openPane($)
  if ((await read($, expanded))?.q !== q) await toggle($, q)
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

/** Opens the pane, refreshes the list, and polls while it stays open. */
export async function openPane($: $): Promise<void> {
  await $.ui.open({ id: PANE, title: TITLE })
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

/** The groups in the order they came (a fleet master: one per epic, `other` last), the cards of each sorted. */
const groupsOf = (value: QuestionsList, now: number): { head: string | null; rows: QuestionsRow[] }[] => {
  if (!value.isMaster) return value.rows.length === 0 ? [] : [{ head: null, rows: sortCards(value.rows, now) }]
  const groups = new Map<string, QuestionsRow[]>()
  for (const r of value.rows.filter(r => r.epic !== undefined)) groups.set(r.epic!, [...(groups.get(r.epic!) ?? []), r])
  const other = value.rows.filter(r => r.epic === undefined)
  return [...[...groups].map(([head, rows]) => ({ head, rows })), ...(other.length > 0 ? [{ head: 'other', rows: other }] : [])].map(g => ({
    head: g.head,
    rows: sortCards(g.rows, now),
  }))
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
    const open = await read($, expanded)
    const typed = await read($, draft)
    const said = await read($, notice)
    // Reading the beat draws the pane again at each one: the ages below are taken from the clock as it draws.
    const [now] = await Promise.all([$.clock.now(), readBeat($)])
    // The stepper at its own size, scaled down where the pane is narrower than it (a cell is about 8px), but
    // never so far that its labels stop being legible.
    const storyWidth = Math.max(STORY_SIZE.minWidth, Math.min(STORY_SIZE.width, (e.props.bodyColumns || 40) * 8 - 48))
    const storyHeight = Math.round((storyWidth * STORY_SIZE.height) / STORY_SIZE.width)

    const header = () => {
      const count = (state: CardState) => value.rows.filter(r => stateOf(r) === state).length
      const chip = (state: CardState) => (
        <Text color={COLOR[state]} {...(DIMMED[state] ? { dimColor: true } : { weight: 'semibold' as const })}>
          {counted(state, count(state))}
        </Text>
      )
      const chips = (states: CardState[]) =>
        states.filter(s => count(s) > 0).flatMap((s, i) => (i === 0 ? [chip(s)] : [<Text dimColor> · </Text>, chip(s)]))
      const isPending = count('waiting') + count('gate') > 0
      // sortCards puts the longest wait first among cards of one state.
      const oldest = sortCards(
        value.rows.filter(r => stateOf(r) === 'waiting'),
        now,
      )[0]
      const rest = chips(STATES.filter(s => DIMMED[s]))
      // No count is ever cut: where the pane is too narrow for one row, the oldest age moves under the counts.
      return (
        <Box key="questions-head" flexDirection="row" flexWrap="wrap" justifyContent="space-between" columnGap={2}>
          <Box flexShrink={1}>{isPending ? <Text>{chips(STATES)}</Text> : <Text dimColor>Nothing waiting on you.</Text>}</Box>
          {isPending && oldest !== undefined && (
            <Box flexShrink={0}>
              <Text {...(isStale(oldest.opened, now) ? { color: COLOR.waiting, weight: 'bold' as const } : { dimColor: true })}>
                {`oldest ${age(oldest.opened, now)}`}
              </Text>
            </Box>
          )}
          {!isPending && rest.length > 0 && (
            <Box flexShrink={0}>
              <Text>{rest}</Text>
            </Box>
          )}
        </Box>
      )
    }

    const story = (state: CardState) => {
      const at = storyIndex(state)
      if (Svg !== undefined) {
        const drawn = storySvg(at, COLOR[state], `Step ${at + 1} of ${STORY.length}: ${STORY[at]} — ${LABEL[state]}`)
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

    const detail = (d: QuestionsExpanded) => {
      const canAnswer = d.trusted && d.status === 'open'
      const text = typed?.q === d.q ? typed.text : ''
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
              onInput={value => update($, draft, () => ({ q: d.q, text: value }))}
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
      const label = `${GLYPH[state]} ${LABEL[state]}`
      const crumbs = breadcrumbs(r)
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
            <Text weight="semibold" wrap="truncate-end">{`Q${r.q} ${r.brief}`}</Text>
          </Button>
          {crumbs.length > 0 && (
            <Text wrap="truncate-end">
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
          {story(state)}
          {open?.q === r.q && detail(open)}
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

  // `/marvin-questions`, registered in start.ts under this literal name.
  on('command.run', { command: 'marvin-questions' }, async $ => {
    try {
      return { text: await togglePane($) }
    } catch {
      return { text: 'The Questions pane could not be toggled.' }
    }
  })
}
