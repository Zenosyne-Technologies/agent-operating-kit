// The prompt band's questions row: `❓ <N> open questions`, a click opening
// the Questions pane. The band is shared with other plugins (marvin-progress
// draws a row there too), and the questions row is always drawn last.
// With no open question, or while a survey holds the band, it draws nothing of its own.
//
// The engine's band changed shape in Claude Code 2.1.330:
// - Before 2.1.330 (verified on 2.1.318), the band is one chain: this hook draws its
//   row after the rows beneath (`next(e)`), which keeps it last.
// - From 2.1.330, the band is one row per plugin, each asked alone. `next(e)` is
//   then only the engine's own node, and an `AbovePromptList` hook orders the rows.
//   That hook moves this plugin's row to the end.
// On 2.1.330 the `next(e)` kept in the row is empty; on older engines no
// `AbovePromptList` is raised. So each engine gets the order from one of the two.
// On 2.1.318 `claude plugin validate` warns that the `AbovePromptList` hook never
// runs: that is expected, not a regression.
import type { On } from 'claude-code'

import { openPane, pendingCount } from './pane'

export const bandText = (n: number) => `❓ ${n} open ${n === 1 ? 'question' : 'questions'}`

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
    const n = await pendingCount($)
    if (n === 0 || e.props.hasSurvey) return next(e)
    const beneath = await next(e)
    const { Box, Button } = $.ui.resolve(e)
    return (
      <Box flexDirection="column">
        {beneath}
        <Button key="questions-band" plain onPress={() => openPane($)}>
          {bandText(n)}
        </Button>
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
