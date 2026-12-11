// The prompt band's questions segment: the compact Questions pane, right above
// the chat. Folded (a new session starts so) it is one line that says what
// waits on the person and a chevron: `❓ <W> waiting · oldest <age> ▸` (W
// waiting cards, the age of the oldest) in the warning colour; with none
// waiting, `❓ <G> gate(s) ▸` in the permission colour. It counts the whole
// repo: every listed open card, whichever worktree holds it. A relay-only card
// (a fleet child's epic question, answered at the fleet master) counts as the
// gate it is drawn as. Answered and untrusted cards are not counted. A press
// unfolds it (`▾`): `open pane` beside the words, then one line per question
// the pane lists, the most pressing first (card.ts `sortCards`): the state's
// mark, `Q<n>` and the brief, where it came from (issue · agent, when known
// and when there is room), the story as five dots and the age. A row opens
// the full pane with that question expanded.
// Five rows at most, never more than the band's rows less two, the rest one
// `+N more — open pane` row. The fold is the person's choice, kept for the
// session (`questions.bandOpen`). The band is shared with other plugins
// (marvin-progress draws its segment there too; progress-panel.md,
// `BAND_ORDER` in hooks/progress/contract.ts), and the questions segment is
// always drawn last. With nothing waiting or gating, or while a survey holds
// the band, `next(e)` is returned unchanged.
//
// Marvin's first line is one row on every engine: what is beneath (`next(e)`)
// first and the questions header last, `[next][mine]`; unfolded, that row is
// the first line of a column and the rows follow under it. Claude Code's own
// placeholder (the engine node) is dropped, never nested: the desktop drops a
// band that nests it. The header never shrinks (`flexShrink={0}`); the segment
// beneath shrinks.
//
// The engine's band changed shape in Claude Code 2.1.330:
// - Before 2.1.330 (verified on 2.1.318), the band is one chain: another
//   plugin's segment arrives in `next(e)` and sits before the header in the
//   same row.
// - From 2.1.330, the band is one row per plugin, each asked alone, stacked by
//   `AbovePromptList`. `next(e)` is then only the engine node, which is
//   dropped, so marvin's row holds this segment alone. The `AbovePromptList`
//   hook below moves this plugin's row to the end; marvin-progress's own list
//   hook moves its row first, and the two compose.
// On older engines no `AbovePromptList` is raised. So each engine gets the
// order from one of the two: the one-row chain on 2.1.318, the list hook from
// 2.1.330. On 2.1.318 `claude plugin validate` warns that the `AbovePromptList`
// hook never runs: that is expected, not a regression.
import { atom, read, update } from 'claude-code'
import type { On } from 'claude-code'

import type { ThemeKey } from 'claude-code'

import type { QuestionsRow } from '../../types'
import { age, breadcrumbs, COLOR, isStale, labelOf, sortCards, stateOf, STORY, storyIndex } from './card'
import { DIMMED, focusQuestion, GLYPH, listRows, openPane, readBeat } from './pane'
import { MINI_SIZE, storyMini } from './story'

/** Whether the band's list is unfolded: the person's choice, kept for the session and never reset by the pane. */
const bandOpen = atom({ plugin: 'marvin', key: 'questions.bandOpen' } as const, false, { shape: 'band-open-1' })

/** The band's words and colour for the rows in scope; null when nothing waits or gates. */
export function bandSummary(rows: readonly QuestionsRow[], nowMs: number): { text: string; color: ThemeKey } | null {
  const waiting = rows.filter(r => stateOf(r) === 'waiting')
  if (waiting.length > 0) {
    const oldest = sortCards(waiting, nowMs)[0]!
    return { text: `❓ ${waiting.length} waiting · oldest ${age(oldest.opened, nowMs)}`, color: COLOR.waiting }
  }
  const gates = rows.filter(r => stateOf(r) === 'gate').length
  return gates > 0 ? { text: `❓ ${gates} ${gates === 1 ? 'gate' : 'gates'}`, color: COLOR.gate } : null
}

/** The most rows the unfolded band lists. */
export const BAND_ROWS = 5

/** How many rows it may list in a band of `maxRows`: its header and the `+N more` row always keep their two. */
export const bandCap = (maxRows: unknown): number =>
  typeof maxRows === 'number' && Number.isFinite(maxRows) ? Math.max(0, Math.min(BAND_ROWS, Math.floor(maxRows) - 2)) : BAND_ROWS

/** The rows sit under the header's words: past the `❓` and its space. */
const INDENT = 3
/** Cells between the parts of a row. */
const GAP = 2
/** The cells a brief keeps before the origin gets any (a shorter brief keeps its own length). */
const BRIEF_CELLS = 24
/** The cells an age is given (`<1m`, `23h`, `12d`, and room to spare where letters are not all one width): ages line up at the row's end. */
const AGE_CELLS = 4

/** Where a question came from, for a one-line row: the issue and the agent as the card words them, either or neither. */
const originOf = (r: QuestionsRow): string[] => {
  const { issueTitle: _title, step: _step, ...bare } = r
  return breadcrumbs(bare)
}

/**
 * The origin a row shows in `room` cells (what the row has left for its brief
 * and its origin): the issue and the agent while the brief keeps its cells,
 * else the issue alone, else nothing. The brief is cut before the origin is.
 */
export const originFor = (r: QuestionsRow, room: number): string => {
  const parts = originOf(r)
  const briefCells = Math.min(r.brief.length, BRIEF_CELLS)
  const fits = (text: string) => text !== '' && room - text.length - GAP >= briefCells
  const whole = parts.join(' · ')
  if (fits(whole)) return whole
  return parts.length > 1 && fits(parts[0]!) ? parts[0]! : ''
}

/** What is beneath, unless it is the engine's own node (`{ type: 'engine' }`) or nothing; another mod's string, number or array stays. */
export const kept = <T,>(drawn: T): T | null =>
  drawn === null || drawn === undefined || drawn === false || (typeof drawn === 'object' && (drawn as { type?: unknown }).type === 'engine') ? null : drawn

/** The band rows `AbovePromptList` hands a hook (2.1.330+): who drew each, and its tree. */
type BandRow = { plugin: string }

/** Whether a band row is this plugin's: its bare name, or the name with an `@<marketplace>`. */
export const isOwnRow = (rowPlugin: string, plugin: string): boolean =>
  rowPlugin === plugin || rowPlugin.startsWith(`${plugin}@`)

/** This plugin's rows moved to the end, every other row kept in the order it came. */
export const questionsLast = <R extends BandRow>(rows: readonly R[], plugin: string): R[] => [
  ...rows.filter(r => !isOwnRow(r.plugin, plugin)),
  ...rows.filter(r => isOwnRow(r.plugin, plugin)),
]

export const registerQuestionsBand = (on: On): void => {
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    // Read together, so the band is drawn as soon as before. Reading the beat draws it again at each one:
    // the ages are taken from the clock as it draws.
    const [all, now, isOpen] = await Promise.all([listRows($), $.clock.now(), read($, bandOpen), readBeat($)])
    const summary = bandSummary(all, now)
    if (summary === null || e.props.hasSurvey) return next(e)
    const beneath = kept(await next(e))
    const els = $.ui.resolve(e)
    const { Box, Button, Text } = els
    // The story is a drawing on the desktop and the mobile apps, text everywhere else (as in the pane, the surface is asked).
    const isRich = e.surface === 'desktop' || e.surface === 'mobile'
    const Svg = isRich && 'Svg' in els ? els.Svg : undefined

    // The header is never cut: its Box does not shrink, and what is beneath (another mod's segment) takes
    // the narrowing. Its press folds and unfolds the list; `open pane` and the rows open the pane.
    const line = (
      <Box flexDirection="row">
        {beneath === null ? null : <Box flexShrink={1}>{beneath}</Box>}
        <Box key="questions-segment" flexShrink={0} flexDirection="row" columnGap={GAP}>
          <Button key="questions-band" plain onPress={() => update($, bandOpen, v => !v)}>
            <Text color={summary.color}>{summary.text}</Text>
            <Text color={summary.color}>{isOpen ? ' ▾' : ' ▸'}</Text>
          </Button>
          {isOpen ? (
            <Button key="questions-open" onPress={() => openPane($)}>
              open pane
            </Button>
          ) : null}
        </Box>
      </Box>
    )
    if (!isOpen) return line

    const cards = sortCards(all, now)
    // One row for the whole band leaves room for the header alone.
    const cap = bandCap(e.props.maxRows)
    const listed = cards.slice(0, cap)
    const hidden = cards.length - listed.length
    const hasMoreRow = hidden > 0 && !(typeof e.props.maxRows === 'number' && e.props.maxRows < 2)
    const cells = typeof e.props.bodyColumns === 'number' && e.props.bodyColumns > 0 ? e.props.bodyColumns : 80
    // What a row spends besides its brief and its origin: the indent, the mark, `Q<n>`, the story, the age, the gaps.
    const spent = (r: QuestionsRow) => INDENT + 2 + `Q${r.q} `.length + (Svg === undefined ? STORY.length : Math.ceil(MINI_SIZE.width / 8)) + AGE_CELLS + 2 * GAP

    const story = (r: QuestionsRow) => {
      const state = stateOf(r)
      const at = storyIndex(state)
      if (Svg !== undefined) {
        const drawn = storyMini(at, COLOR[state], `Step ${at + 1} of ${STORY.length}: ${STORY[at]} — ${labelOf(r)}`)
        return <Svg source={drawn.source} alt={drawn.alt} width={MINI_SIZE.width} height={MINI_SIZE.height} />
      }
      // The same story as text: the steps behind ✓, the current one ● in the state's colour, the steps ahead ·.
      return (
        <Text>
          {at === 0 ? null : <Text dimColor>{'✓'.repeat(at)}</Text>}
          <Text color={COLOR[state]} {...(DIMMED[state] ? { dimColor: true } : {})}>
            ●
          </Text>
          {at === STORY.length - 1 ? null : <Text dimColor>{'·'.repeat(STORY.length - 1 - at)}</Text>}
        </Text>
      )
    }

    // One line, one Button: the mark, `Q<n>` and the brief are the press (a Button takes words only, and
    // only its end can be cut), so the origin, the story and the age sit beside it and keep their room.
    const mini = (r: QuestionsRow) => {
      const state = stateOf(r)
      const color = COLOR[state]
      const dim = DIMMED[state] ? { dimColor: true } : {}
      const origin = originFor(r, cells - spent(r))
      return (
        <Box key={`band-row:${r.q}`} flexDirection="row" justifyContent="space-between" alignItems="center" columnGap={GAP} paddingLeft={INDENT}>
          <Box flexShrink={1} flexDirection="row" alignItems="center" columnGap={GAP}>
            <Box flexShrink={1}>
              <Button key={`band-q:${r.q}`} plain onPress={() => focusQuestion($, r.q)}>
                <Text wrap="truncate-end" {...dim}>
                  <Text color={color} {...dim}>
                    {GLYPH[state]}
                  </Text>
                  <Text weight="semibold">{` Q${r.q} `}</Text>
                  {r.brief}
                </Text>
              </Button>
            </Box>
            {origin === '' ? null : (
              <Box flexShrink={0}>
                <Text dimColor wrap="truncate-end">
                  {origin}
                </Text>
              </Box>
            )}
          </Box>
          <Box flexShrink={0} flexDirection="row" alignItems="center" columnGap={GAP}>
            {story(r)}
            <Box minWidth={AGE_CELLS} justifyContent="flex-end">
              <Text {...(!DIMMED[state] && isStale(r.opened, now) ? { color, weight: 'bold' as const } : { dimColor: true })}>{age(r.opened, now)}</Text>
            </Box>
          </Box>
        </Box>
      )
    }

    return (
      <Box flexDirection="column" rowGap="xs">
        {line}
        {listed.map(mini)}
        {hasMoreRow ? (
          <Box paddingLeft={INDENT}>
            <Button key="questions-more" plain dimColor onPress={() => openPane($)}>
              {`+${hidden} more — open pane`}
            </Button>
          </Box>
        ) : null}
      </Box>
    )
  })

  // `AbovePromptList` exists from 2.1.330, so it is spelled loosely here: an older
  // engine's types do not name it, and an older engine never raises it.
  type ListInput = { props?: { rows?: readonly BandRow[] } }
  on('ui.render', { component: 'AbovePromptList' } as never, (($: any, e: ListInput, next: (e: ListInput) => unknown) => {
    const rows = e?.props?.rows
    const plugin: string = $.plugin.name
    if (!Array.isArray(rows) || !rows.some(r => isOwnRow(r.plugin, plugin))) return next(e)
    return next({ ...e, props: { ...e.props, rows: questionsLast(rows, plugin) } })
  }) as never)
}
