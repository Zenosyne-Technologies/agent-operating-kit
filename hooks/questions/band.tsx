// The prompt band's questions segment: `❓ <N> open questions`, a click opening
// the Questions pane. The band is shared (progress-panel.md, `BAND_ORDER` in
// hooks/progress/contract.ts): one row, what is beneath (`next(e)`) first and
// this segment last, `[next][mine]`. Claude Code's own placeholder (the engine
// node) is dropped, never nested: the desktop drops a band that nests it. This
// segment never shrinks (`flexShrink={0}`); the segment beneath shrinks. With no
// open question, or while a survey holds the band, `next(e)` is returned unchanged.
import type { On } from 'claude-code'

import { openPane, pendingCount } from './pane'

export const bandText = (n: number) => `❓ ${n} open ${n === 1 ? 'question' : 'questions'}`

/** What is beneath, unless it is the engine's own node (`{ type: 'engine' }`) or nothing; another mod's string, number or array stays. */
export const kept = <T,>(drawn: T): T | null =>
  drawn === null || drawn === undefined || drawn === false || (typeof drawn === 'object' && (drawn as { type?: unknown }).type === 'engine') ? null : drawn

export const registerQuestionsBand = (on: On): void => {
  on('ui.render', { component: 'AbovePrompt' }, async ($, e, next) => {
    const n = await pendingCount($)
    if (n === 0 || e.props.hasSurvey) return next(e)
    const beneath = kept(await next(e))
    const { Box, Button } = $.ui.resolve(e)
    // The questions segment is never cut: its Box does not shrink, and what is
    // beneath (another mod's segment) takes the narrowing.
    return (
      <Box flexDirection="row">
        {beneath === null ? null : <Box flexShrink={1}>{beneath}</Box>}
        <Box key="questions-segment" flexShrink={0}>
          <Button key="questions-band" plain onPress={() => openPane($)}>
            {bandText(n)}
          </Button>
        </Box>
      </Box>
    )
  })
}
