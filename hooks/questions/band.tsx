// The prompt band's questions row: `❓ <N> open questions`, a click opening
// the Questions pane. The band is shared (another plugin may draw a row there):
// the rows beneath (`next(e)`) are kept and this row is drawn last. With no
// open question, or while a survey holds the band, it draws nothing of its own.
import type { On } from 'claude-code'

import { openPane, pendingCount } from './pane'

export const bandText = (n: number) => `❓ ${n} open ${n === 1 ? 'question' : 'questions'}`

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
}
