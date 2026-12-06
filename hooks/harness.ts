// Harness enforcement, compaction (AOS-420). A compaction summarises the conversation, and a summary
// written with no sense of what matters drops the orchestration state a Marvin session runs on. In a
// Marvin project's main loop this hook extends what the summarizer is told, so the summary always ends
// with a Marvin state section. The user's own /compact text stays first; the compaction is never
// skipped, and `messages` pass through untouched. Every trigger gets it, `precompute` included.
// Sub-agent loops (agentId), projects without a readable kit core and any error: `next(e)` unchanged.
import type { On } from 'claude-code'

import { readKitCore } from './kitcore'

export const MARVIN_COMPACT_INSTRUCTIONS = `This session is orchestrated by Marvin. Its rules are in .marvin/CLAUDE.marvin.md and its formats for updates to the user are in .marvin/agents/user-updates.md.

End the summary with a section headed **Marvin state** that lists:
- the milestone, the epic and the plan;
- each open task with its key, lifecycle step and persona;
- the agents and sub-sessions in flight;
- the open questions, by Q number;
- the consents and architect decisions still awaiting the user's answer — not granted;
- the last **Next** list.

Leave out chat-style recaps of earlier replies.`

/** The summarizer's instructions: the user's own text (when there is one) first, then Marvin's. */
export function compactInstructions(user?: string): string {
  return user ? `${user}\n\n${MARVIN_COMPACT_INSTRUCTIONS}` : MARVIN_COMPACT_INSTRUCTIONS
}

export const registerHarness = (on: On): void => {
  on('session.compact', async ($, e, next) => {
    try {
      if (e.agentId === undefined && (await readKitCore($)) !== null) {
        // Returned un-awaited on purpose: a rejection from next never reaches the catch, so next is never called twice.
        return next({ ...e, instructions: compactInstructions(e.instructions) })
      }
    } catch {
      // Not a state we can read: the compaction runs as it was asked.
    }
    return next(e)
  })
}
