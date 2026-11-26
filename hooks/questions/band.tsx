// The prompt band's questions segment: `❓ <N> open questions`, a click opening
// the Questions pane. The band is shared (progress-panel.md, `BAND_ORDER` in
// hooks/progress/contract.ts): one row, what is beneath (`next(e)`) first and
// this segment last, `[next][mine]`. Claude Code's own placeholder (the engine
// node) is dropped, never nested: the desktop drops a band that nests it. With no
// open question, or while a survey holds the band, `next(e)` is returned unchanged.
import type { On } from 'claude-code'

import { openPane, pendingCount } from './pane'

export const bandText = (n: number) => `❓ ${n} open ${n === 1 ? 'question' : 'questions'}`

/** What is beneath, unless it is the engine's own node (`{ type: 'engine' }`) or nothing. */
const kept = <T,>(drawn: T): T | null =>
  drawn !== null && typeof drawn === 'object' && (drawn as { type?: unknown }).type !== 'engine' ? drawn : null

export const registerQuestionsBand = (on: On): void => {
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const n = await pendingCount($)
    if (n === 0 || e.props.hasSurvey) return next(e)
    const beneath = kept(await next(e))
    const { Box, Button } = $.ui.resolve(e)
    return (
      <Box flexDirection="row">
        {beneath}
        <Button key="questions-band" plain onPress={() => openPane($)}>
          {bandText(n)}
        </Button>
      </Box>
    )
  })
}
