// Who may take a question stranded in another worktree of the repository: the
// one policy `questions_adopt` and an in-place `questions_resolve` both ask.
// The cheap refusals come first and have no side effect (in home, tracked
// there, a fleet child's epic question); only then the asker test, which rings
// the asking session (never this one) and then that worktree's successor.
import { ring, successorOf, type RouteHost } from './route'
import { currentRoot, fleetChildEpic, fleetMarker, norm, trackedIn, type FleetMarker, type Question } from './store'

/** The probe rung at the asker, and then at the successor: delivered means that session is running. */
export const TAKEOVER = (q: number) => `Q${q} is being taken over by another session's Questions sidebar.`

/**
 * true when this session may take Q<n> from the worktree that holds it: it is
 * not in home, untracked there, not a fleet child's epic question (store.ts
 * `fleetChildEpic`: E-relay stays the only route for one, at the master too; a
 * `mode=sub` child's never is one), and either this session
 * asked it, or its asker does not take a ring (an empty `asked_by` is an asker
 * that is gone) and no successor in that worktree does. Otherwise the reason it
 * is refused, naming the session that holds it.
 */
export async function mayTake($: RouteHost, q: Question): Promise<true | string> {
  const n = `Q${q.q}`
  if (norm(q.worktree) === norm(await currentRoot($))) return `${n} is already in home`
  // A read of that worktree's index, never a write: unknown counts as tracked.
  if ((await trackedIn($, q.worktree, q.q)) !== false) return `${n} is tracked in ${q.location}; resolve it from that worktree's session`
  const none: FleetMarker = { role: '', mode: 'fleet' }
  const marker = await fleetMarker($, q.worktree).catch(() => none)
  const childEpic = fleetChildEpic(marker)
  const isEpicOfChild = childEpic !== undefined && childEpic === q.epic
  if (q.relayOnly || isEpicOfChild) return `${n} belongs to epic ${q.epic}; answer it at the fleet master`

  const me = await $.session.id()
  if (q.askedBy !== '' && q.askedBy === me) return true
  if (q.askedBy !== '' && (await ring($, q.askedBy, TAKEOVER(q.q)))) {
    return `${n} is asked by a running session (${q.askedBy}); leave it to that session`
  }
  const successor = await successorOf($, q.worktree)
  if (successor !== null && successor !== me && successor !== q.askedBy && (await ring($, successor, TAKEOVER(q.q)))) {
    return `${n} is held by a running session in ${q.location} (${successor}); leave it to that session`
  }
  return true
}
