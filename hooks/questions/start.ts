// The plugin's one `session.start` hook (the engine takes one unmatched
// session.start hook per plugin): the question tools, the session marker,
// `/marvin-questions`, then the first list for the pane and the band. Each step
// stands alone, so one that fails never blocks the others or `next(e)`.
import type { On } from 'claude-code'

import { refresh, resetPane } from './pane'
import { writeSessionMarker } from './route'
import { registerToolSpecs } from './tools'

export const registerQuestionsStart = (on: On): void => {
  on('session.start', async ($, e, next) => {
    const steps = [
      () => registerToolSpecs($),
      () => writeSessionMarker($),
      () => $.command.register({ name: 'marvin-questions', description: "Show or hide the Questions sidebar (Marvin's open questions)" }),
      () => resetPane($),
      () => refresh($),
    ]
    for (const step of steps) {
      try {
        await step()
      } catch {
        // The next step runs regardless.
      }
    }
    return next(e)
  })
}
