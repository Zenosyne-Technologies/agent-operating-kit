// Marvin's contract: the one place the plugin's own state types are written.
// The Questions sidebar keeps its session state under `marvin`, and the persona
// registry (`marvin.personas`) is the value the optional marvin-progress mod reads.

/** One question as the pane and the band list it: no context body (expanding reads the file). */
export type QuestionsRow = {
  q: number
  brief: string
  status: 'open' | 'gate' | 'answered'
  epic?: string
  trusted: boolean
  /** Where the file lives: 'home', a path relative to home's top level when inside it, else absolute. */
  location: string
  /** Set only when true: a fleet child's epic question, answered at the master, not here. */
  relayOnly?: true
  /** The ISO timestamp the file's `opened` frontmatter holds. */
  opened: string
  /** Where it came from: display-only, set only when the asker gave it. */
  issue?: string
  issueTitle?: string
  issueUrl?: string
  step?: 'plan' | 'build' | 'validate' | 'docs' | 'release'
  agent?: string
  sessionTitle?: string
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

/** A persona's lifecycle gate; declared as in hooks/progress/contract.ts (this file imports nothing). */
export type Gate = 'build' | 'validate-completion' | 'validate-security' | 'validate-visual' | 'document'

/** A persona's tier; declared as in hooks/progress/contract.ts. */
export type Tier = 'orchestrator' | 'heavy' | 'small' | 'micro' | 'ladder' | 'frontier' | 'other'

/** A persona's custom art, inlined: rows of single-character cells and each painted character's colour. */
export type MarvinSprite = { rows: string[]; palette: Record<string, string> }

/** One `marvin:*` persona: tier, model and effort from the active model profile; declared avatar fields only when valid. */
export type MarvinPersona = {
  name: string
  tier: Tier
  model: string
  effort: string
  gate: Gate | null
  avatar?: string
  avatar_color?: string
  avatar_motion?: string
  sprite?: MarvinSprite
}

/** The persona registry marvin's module publishes at session start (`profile` empty when no profile table was read). */
export type MarvinPersonas = {
  version: string
  profile: string
  personas: MarvinPersona[]
  rungs: string[]
  costumes: string[]
  motions: string[]
  step_text: string
}

declare module 'claude-code' {
  interface PluginState {
    marvin: {
      'questions.list': Shaped<QuestionsList>
      'questions.expanded': Shaped<QuestionsExpanded | null>
      /** The full pane's beat: the minute's beat, held while an answer is being typed (the draft itself is in no atom). */
      'questions.paneBeat': Shaped<number>
      /** The pane's last word on an answer (sent, already resolved, refused, not delivered). */
      'questions.notice': Shaped<{ q: number; text: string; tone: 'ok' | 'warn' } | null>
      /** Whether the band's list of questions is unfolded: the person's choice, kept for the session. */
      'questions.bandOpen': Shaped<boolean>
      /** A count moved on once a minute while a question waits or a gate is open, so the ages drawn move on. */
      'questions.beat': Shaped<number>
      /** The persona registry, written by marvin's module only; null when it could not be read. */
      personas: MarvinPersonas | null
    }
  }
}
