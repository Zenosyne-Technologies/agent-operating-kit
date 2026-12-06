import type { Register } from 'claude-code'

import { registerHarness } from './harness'
import { registerKitCore } from './kitcore'
import { registerQuestionsBand } from './questions/band'
import { registerQuestionsGuard } from './questions/guard'
import { registerQuestionsPane } from './questions/pane'
import { registerQuestionsStart } from './questions/start'
import { registerQuestionTools } from './questions/tools'

// Marvin's hooks module, named under `modules` beside the command hooks.
// The Questions sidebar: the one session.start hook (tools, marker, command,
// first list, and the persona registry `marvin.personas` for the optional
// marvin-progress mod), the model's four tools, the write guard, the pane and
// the band. And the kit core (hooks/kitcore.ts): .marvin/CLAUDE.marvin.md as a
// system-prompt section on every turn, and the SessionStart fallback kept quiet.
// And the harness (hooks/harness.ts): every main-loop compaction keeps a Marvin state section.
export const register: Register = (on, options) => {
  registerKitCore(on)
  registerHarness(on)
  registerQuestionsStart(on)
  registerQuestionTools(on)
  registerQuestionsGuard(on)
  registerQuestionsPane(on)
  registerQuestionsBand(on)
}
