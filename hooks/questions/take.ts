// Who may take a question stranded in another worktree of the repository: the
// one policy `questions_adopt` and an in-place `questions_resolve` both ask.
// The cheap refusals come first and have no side effect (in home, tracked
// there, a fleet child's epic question); only then the asker test, which rings
// the asking session (never this one) and then that worktree's successor.
import { ring, successorOf, type RouteHost } from './route'
import { currentRoot, fleetMarker, norm, trackedIn, type FleetMarker, type Question } from './store'

/**
 * The probe rung at the asker, and then at the successor: delivered means that session is running, and then
 * the take is refused, so it says only that the asker was checked and that nothing changes while it runs.
 */
export const TAKEOVER = (q: number) => `Another session checked whether Q${q}'s asker is still running; nothing changes while it is.`

/**
 * true when this session may take Q<n> from the worktree that holds it: it is
 * not in home, untracked there, not a fleet child's epic question (its `epic`
 * is its `fleetEpic`, store.ts `fleetChildEpic`: E-relay stays the only route
 * for one, at the master too; a `mode=sub` child's never is one), and either this session
 * asked it, or its asker does not take a ring (an empty `asked_by` is an asker
 * that is gone) and no successor in that worktree does. Otherwise the reason it
 * is refused, naming the session that holds it.
 */
export async function mayTake($: RouteHost, q: Question): Promise<true | string> {
  const n = `Q${q.q}`
  if (norm(q.worktree) === norm(await currentRoot($))) return `${n} is already in home`
  // A read of that worktree's index, never a write: unknown counts as tracked.
  if ((await trackedIn($, q.worktree, q.q)) !== false) return `${n} is tracked in ${q.location}; resolve it from that worktree's session`
  if (q.epic !== undefined && q.epic === q.fleetEpic) {
    const none: FleetMarker = { role: '', mode: 'fleet' }
    const own = await fleetMarker($).catch(() => none)
    // At the fleet master itself, "answer it at the fleet master" points nowhere: say what the master does.
    if (own.role === 'master' && own.mode !== 'sub') {
      return `${n} belongs to epic ${q.epic} of a fleet child; relay its answer per fleet.md E-relay, or answer it in that child's session`
    }
    return `${n} belongs to epic ${q.epic}; answer it at the fleet master`
  }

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
