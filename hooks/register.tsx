import type { Register } from 'claude-code'

import { registerQuestionsGuard } from './questions/guard'
import { registerQuestionTools } from './questions/tools'

// Marvin's hooks module, named under `modules` beside the command hooks.
// The Questions sidebar: the question store and the model's four tools.
export const register: Register = (on, options) => {
  registerQuestionTools(on)
  registerQuestionsGuard(on)
}
