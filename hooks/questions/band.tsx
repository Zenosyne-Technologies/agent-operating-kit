// The prompt band's questions segment, a click opening the Questions pane. It
// says what waits on the person: `❓ <W> waiting · oldest <age>` (W waiting
// cards, the age of the oldest) in the warning colour; with none waiting,
// `❓ <G> gate(s)` in the permission colour. Answered and untrusted cards are not
// counted. The band is shared with other plugins (marvin-progress
// draws its segment there too; progress-panel.md, `BAND_ORDER` in
// hooks/progress/contract.ts), and the questions segment is always drawn last.
// With no open question, or while a survey holds the band, `next(e)` is returned unchanged.
//
// Marvin's row is one row on every engine: what is beneath (`next(e)`) first and
// this segment last, `[next][mine]`. Claude Code's own placeholder (the engine
// node) is dropped, never nested: the desktop drops a band that nests it. This
// segment never shrinks (`flexShrink={0}`); the segment beneath shrinks.
//
// The engine's band changed shape in Claude Code 2.1.330:
// - Before 2.1.330 (verified on 2.1.318), the band is one chain: another plugin's
//   segment arrives in `next(e)` and sits before this one in the same row.
// - From 2.1.330, the band is one row per plugin, each asked alone, stacked by
//   `AbovePromptList`. `next(e)` is then only the engine node, which is dropped, so
//   marvin's row holds this segment alone. The `AbovePromptList` hook below moves
//   this plugin's row to the end; marvin-progress's own list hook moves its row
//   first, and the two compose.
// On older engines no `AbovePromptList` is raised. So each engine gets the order from one of the two:
// the one-row chain on 2.1.318, the list hook from 2.1.330.
// On 2.1.318 `claude plugin validate` warns that the `AbovePromptList` hook never
// runs: that is expected, not a regression.
import type { On } from 'claude-code'

import type { ThemeKey } from 'claude-code'

import type { QuestionsRow } from '../../types'
import { age, COLOR, stateOf } from './card'
import { listRows, openPane } from './pane'

/** The band's words and colour for the rows in scope; null when nothing waits or gates. */
export function bandSummary(rows: readonly QuestionsRow[], nowMs: number): { text: string; color: ThemeKey } | null {
  const waiting = rows.filter(r => stateOf(r) === 'waiting')
  if (waiting.length > 0) {
    const oldest = waiting.reduce((a, b) => (Date.parse(b.opened) < Date.parse(a.opened) ? b : a))
    return { text: `❓ ${waiting.length} waiting · oldest ${age(oldest.opened, nowMs)}`, color: COLOR.waiting }
  }
  const gates = rows.filter(r => stateOf(r) === 'gate').length
  return gates > 0 ? { text: `❓ ${gates} ${gates === 1 ? 'gate' : 'gates'}`, color: COLOR.gate } : null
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
    const summary = bandSummary(await listRows($), await $.clock.now())
    if (summary === null || e.props.hasSurvey) return next(e)
    const beneath = kept(await next(e))
    const { Box, Button, Text } = $.ui.resolve(e)
    // The questions segment is never cut: its Box does not shrink, and what is
    // beneath (another mod's segment) takes the narrowing.
    return (
      <Box flexDirection="row">
        {beneath === null ? null : <Box flexShrink={1}>{beneath}</Box>}
        <Box key="questions-segment" flexShrink={0}>
          <Button key="questions-band" plain onPress={() => openPane($)}>
            <Text color={summary.color}>{summary.text}</Text>
          </Button>
        </Box>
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
