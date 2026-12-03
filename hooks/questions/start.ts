// The plugin's one `session.start` hook (the engine takes one unmatched
// session.start hook per plugin): the question tools, the session marker,
// `/marvin-questions`, the first list for the pane and the band (in a
// sub-session it starts, never awaits, a pickup of answers saved meanwhile), then the
// persona registry (`marvin.personas`, hooks/progress/registry.ts; a reload runs
// this hook again, so it is published again). Each step stands alone, so one that
// fails never blocks the others or `next(e)`.
import type { On } from 'claude-code'

import { publishPersonas } from '../progress/registry'
import { refresh, resetPane } from './pane'
import { writeSessionMarker } from './route'
import { registerToolSpecs } from './tools'

export const registerQuestionsStart = (on: On): void => {
  on('session.start', async ($, e, next) => {
    const steps = [
      () => registerToolSpecs($),
      () => writeSessionMarker($),
      // The hint names the one word the command takes: `/marvin-questions widget` opens the pane as a desktop widget.
      () =>
        $.command.register({
          name: 'marvin-questions',
          description: "Show or hide the Questions sidebar (Marvin's open questions)",
          argumentHint: '[widget]',
        }),
      () => resetPane($),
      () => refresh($),
      () => publishPersonas($),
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
