// The Questions pane: the open questions, oldest first (grouped by epic for a
// fleet master), each expandable to its context, its options and a free-text
// answer. `answer` records the person's answer, then delivers it (route.ts).
// `/marvin-questions` toggles the pane; the list refreshes at session start,
// at each turn's end, when the pane opens, and every 15 s while it is open.
import { atom, read, update } from 'claude-code'
import type { EngineInterface, On, Timer } from 'claude-code'

import type { QuestionsExpanded, QuestionsList, QuestionsRow } from '../../types'
import { deliverAnswer, type RouteHost } from './route'
import { fleetRole, listQuestionsStrict, markAnswered, readQuestion } from './store'

export const PANE = 'marvin-questions'
export const TITLE = 'Questions'
const POLL_MS = 15_000

const list = atom({ plugin: 'marvin', key: 'questions.list' } as const, { isMaster: false, rows: [] }, { shape: 'list-1' })
const expanded = atom({ plugin: 'marvin', key: 'questions.expanded' } as const, null, { shape: 'expanded-1' })
const draft = atom({ plugin: 'marvin', key: 'questions.draft' } as const, null, { shape: 'draft-1' })
const notice = atom({ plugin: 'marvin', key: 'questions.notice' } as const, null, { shape: 'notice-1' })

type $ = EngineInterface

/**
 * Open and gate questions in scope: what the band counts (answered ones wait
 * for Marvin). Read while drawing, it subscribes the band to the list.
 */
export async function pendingCount($: $): Promise<number> {
  return (await read($, list)).rows.filter(r => r.status !== 'answered').length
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

// ── opening, closing, polling ────────────────────────────────────────────────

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

const MARK = {
  gate: 'waiting on you — answer in the question prompt',
  answered: 'answered — waiting for Marvin to resolve',
  untrusted: 'not opened here — read-only',
}

/** A label that already ends with the marker keeps it alone: the pane never doubles it. */
const RECOMMENDED = /\(recommended\)\s*$/i

const markOf = (r: QuestionsRow) => (!r.trusted ? MARK.untrusted : r.status === 'gate' ? MARK.gate : r.status === 'answered' ? MARK.answered : null)

/** Rows in order; for a fleet master, grouped under their epic keys in order of first appearance, `other` last. */
const groupsOf = (value: QuestionsList): { head: string | null; rows: QuestionsRow[] }[] => {
  if (!value.isMaster) return [{ head: null, rows: value.rows }]
  const groups = new Map<string, QuestionsRow[]>()
  for (const r of value.rows.filter(r => r.epic !== undefined)) groups.set(r.epic!, [...(groups.get(r.epic!) ?? []), r])
  const other = value.rows.filter(r => r.epic === undefined)
  return [...[...groups].map(([head, rows]) => ({ head, rows })), ...(other.length > 0 ? [{ head: 'other', rows: other }] : [])]
}

export const registerQuestionsPane = (on: On): void => {
  on('ui.render', { component: 'Pane', requestId: PANE }, async ($, e) => {
    const { Box, Button, Input, Markdown, Text } = $.ui.resolve(e)
    const value = await read($, list)
    const open = await read($, expanded)
    const typed = await read($, draft)
    const said = await read($, notice)

    const detail = (d: QuestionsExpanded) => {
      const canAnswer = d.trusted && d.status === 'open'
      const text = typed?.q === d.q ? typed.text : ''
      return (
        <Box flexDirection="column" paddingLeft={2} marginBottom={1}>
          <Markdown text={d.context.trim() === '' ? '_No context given._' : d.context} />
          {!d.trusted && <Text color="warning">Not opened here: this file is read-only, and none of it is sent as your answer.</Text>}
          {d.trusted && d.status === 'gate' && <Text color="warning">A decision gate: answer it in the question prompt.</Text>}
          {canAnswer &&
            d.options.map((o, i) => (
              <Button key={`opt:${d.q}:${i + 1}`} onPress={() => send($, d.q, o.label)}>
                {o.label}
                {i + 1 === d.suggested && !RECOMMENDED.test(o.label) ? ' (Recommended)' : ''}
                {o.detail === '' ? '' : <Text dimColor> — {o.detail}</Text>}
              </Button>
            ))}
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
          {canAnswer && (
            <Button
              key={`send:${d.q}`}
              label="Send"
              variant="primary"
              onPress={async () => {
                const now = await read($, draft)
                if (now?.q === d.q) await send($, d.q, now.text)
              }}
            />
          )}
        </Box>
      )
    }

    return (
      <Box flexDirection="column">
        {said !== null && <Text color={said.tone === 'ok' ? 'success' : 'warning'}>{said.text}</Text>}
        {value.rows.length === 0 && <Text dimColor>No open questions.</Text>}
        {groupsOf(value).map(g => (
          <Box key={`g:${g.head ?? ''}`} flexDirection="column" marginTop={g.head === null ? 0 : 1}>
            {g.head !== null && <Text weight="semibold">{g.head}</Text>}
            {g.rows.map(r => {
              const mark = markOf(r)
              return (
                <Box key={`row:${r.q}`} flexDirection="column">
                  <Button key={`q:${r.q}`} plain onPress={() => toggle($, r.q)}>
                    {`Q${r.q} ${r.brief}`}
                  </Button>
                  {mark !== null && (
                    <Text dimColor={r.status === 'answered'} color={r.status === 'answered' ? 'subtle' : 'warning'}>
                      {`  ${mark}`}
                    </Text>
                  )}
                  {open?.q === r.q && detail(open)}
                </Box>
              )
            })}
          </Box>
        ))}
      </Box>
    )
  })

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
