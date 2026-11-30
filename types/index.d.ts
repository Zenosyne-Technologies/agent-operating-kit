// Marvin's contract: the one place the plugin's own state types are written.
// The Questions sidebar keeps its session state under `marvin`.

/** One question as the pane and the band list it: no context body (expanding reads the file). */
export type QuestionsRow = {
  q: number
  brief: string
  status: 'open' | 'gate' | 'answered'
  epic?: string
  trusted: boolean
}

/** The listed questions, oldest first, and whether this worktree is a fleet master (rows grouped by epic). */
export type QuestionsList = { isMaster: boolean; rows: QuestionsRow[] }

/** The one expanded question, read from its file when the person opened it. */
export type QuestionsExpanded = {
  q: number
  status: 'open' | 'gate' | 'answered'
  context: string
  options: { label: string; detail: string }[]
  suggested: number
  trusted: boolean
}

declare module 'claude-code' {
  interface PluginState {
    marvin: {
      'questions.list': Shaped<QuestionsList>
      'questions.expanded': Shaped<QuestionsExpanded | null>
      /** The free text being typed for one question; never logged or toasted. */
      'questions.draft': Shaped<{ q: number; text: string } | null>
      /** The pane's last word on an answer (sent, already resolved, refused, not delivered). */
      'questions.notice': Shaped<{ q: number; text: string; tone: 'ok' | 'warn' } | null>
    }
  }
}
