import { expect, test } from 'claude-code/testing'

import { openQuestion, readQuestion, type Question } from './store'
import { mayTake, TAKEOVER } from './take'
import { World } from './test-world'

const MAIN = '/repo/main'
const LANE = '/repo/wt-e'

const ASK = {
  brief: 'Which cache?',
  context: 'The cache needs a store.\n',
  options: [
    { label: 'Redis', detail: 'Fast.' },
    { label: 'SQLite', detail: 'No service.' },
  ],
  suggested: 2,
}

/** `$.session.send` as it answers while `gone` is not running: not delivered to it, delivered to any other session. */
const goneIs = (...gone: string[]) => (input: { to: unknown }) =>
  gone.includes((input.to as { sessionId?: string }).sessionId ?? '') ? { isDelivered: false, reason: 'session not running' } : { isDelivered: true }

/** A stray: Q<n> opened in the lane by `askedBy`, read back from home (this session, session-A, rooted in main). */
async function stray(w: World, askedBy: string, epic?: string): Promise<Question> {
  w.current = w.root = LANE
  const { q } = (await openQuestion(w.host(), { ...ASK, ...(epic === undefined ? {} : { epic }) }, askedBy)) as { q: number }
  w.current = w.root = MAIN
  return (await readQuestion(w.host(), q))!
}

test('take: my own stray is mine', async () => {
  const w = new World([MAIN, LANE])
  const q = await stray(w, 'session-A')
  expect(q.worktree).toBe(LANE)
  expect(await mayTake(w.host(), q)).toBe(true)
  // Never rung: this session asked it.
  expect(w.sends).toEqual([])
})

test('take: a live asker keeps its question', async () => {
  const w = new World([MAIN, LANE])
  const q = await stray(w, 'session-B')
  const reason = await mayTake(w.host(), q)
  expect(reason).toBe(`Q${q.q} is asked by a running session (session-B); leave it to that session`)
  expect(w.sends).toEqual([{ to: { sessionId: 'session-B' }, text: TAKEOVER(q.q) }])
  // Only that the asker was checked, and that nothing changes while it runs: no answer text, no claim of a takeover.
  expect(TAKEOVER(86)).toBe("Another session checked whether Q86's asker is still running; nothing changes while it is.")
})

test('take: a gone asker with no successor gives the question up', async () => {
  const w = new World([MAIN, LANE])
  w.sendResult = goneIs('session-B')
  const q = await stray(w, 'session-B')
  expect(await mayTake(w.host(), q)).toBe(true)
  expect(w.sends.map(s => s.to)).toEqual([{ sessionId: 'session-B' }])
})

test('take: a gone asker whose live successor in that worktree takes a ring keeps it there', async () => {
  const w = new World([MAIN, LANE])
  w.sendResult = goneIs('session-B')
  w.sessionMarker(LANE, 'session-S\n')
  const q = await stray(w, 'session-B')
  expect(await mayTake(w.host(), q)).toBe(`Q${q.q} is held by a running session in ${LANE} (session-S); leave it to that session`)
  expect(w.sends).toEqual([
    { to: { sessionId: 'session-B' }, text: TAKEOVER(q.q) },
    { to: { sessionId: 'session-S' }, text: TAKEOVER(q.q) },
  ])

  // A successor that is not running either: the question is given up.
  w.sends = []
  w.sendResult = goneIs('session-B', 'session-S')
  expect(await mayTake(w.host(), q)).toBe(true)
})

test('take: a successor that is this session, or the asker itself, is not rung again', async () => {
  const w = new World([MAIN, LANE])
  w.sendResult = goneIs('session-B')
  const q = await stray(w, 'session-B')
  for (const successor of ['session-A', 'session-B']) {
    w.sessionMarker(LANE, `${successor}\n`)
    w.sends = []
    expect(await mayTake(w.host(), q)).toBe(true)
    expect(w.sends.map(s => s.to)).toEqual([{ sessionId: 'session-B' }])
  }
})

test('take: an empty asked_by counts as a gone asker, and is never rung', async () => {
  const w = new World([MAIN, LANE])
  const q = await stray(w, '')
  expect(q.askedBy).toBe('')
  expect(await mayTake(w.host(), q)).toBe(true)
  expect(w.sends).toEqual([])
})

test('take: a tracked stray is refused', async () => {
  const w = new World([MAIN, LANE])
  const q = await stray(w, 'session-A')
  w.tracked.add(w.q(LANE, q.q))
  const reason = await mayTake(w.host(), q)
  expect(reason).toContain('tracked')
  expect(reason).toBe(`Q${q.q} is tracked in ${LANE}; resolve it from that worktree's session`)
  // A read, never a write in that worktree's index; and nobody is rung.
  expect(w.runs.some(r => r.argv[0] === 'git' && (r.argv[1] === 'rm' || r.argv[1] === 'add'))).toBe(false)
  expect(w.sends).toEqual([])
})

test('take: a question in home is not taken', async () => {
  const w = new World([MAIN, LANE])
  const { q } = (await openQuestion(w.host(), ASK, 'session-A')) as { q: number }
  expect(await mayTake(w.host(), (await readQuestion(w.host(), q))!)).toBe(`Q${q} is already in home`)
})

test('take: a fleet epic question is refused outside master and child', async () => {
  const w = new World([MAIN, LANE])
  w.marker(LANE, 'role=child\nepic=AOS-7\n')
  // Asked by this very session: the epic rule comes before the asker test.
  const q = await stray(w, 'session-A')
  expect(q.epic).toBe('AOS-7')
  const refusal = `Q${q.q} belongs to epic AOS-7; answer it at the fleet master`

  // A session that is neither the master nor the child: the question reads relay-only.
  expect(q.relayOnly).toBe(true)
  expect(await mayTake(w.host(), q)).toBe(refusal)

  // The master: relay-only is false there, and the child's marker still refuses it (E-relay stays the only route),
  // saying what the master itself does with it.
  w.marker(MAIN, 'role=master\n')
  const atMaster = (await readQuestion(w.host(), q.q))!
  expect(atMaster.relayOnly).toBe(false)
  expect(await mayTake(w.host(), atMaster)).toBe(`Q${q.q} belongs to epic AOS-7 of a fleet child; relay its answer per fleet.md E-relay, or answer it in that child's session`)
  // A sub-session orchestrator is no fleet master: it gets the plain refusal.
  w.marker(MAIN, 'role=master\nmode=sub\n')
  expect(await mayTake(w.host(), atMaster)).toBe(refusal)
  expect(w.sends).toEqual([])

  // Another epic's question in that child's worktree is no epic question of it.
  const other = await stray(w, 'session-A', 'AOS-8')
  expect(await mayTake(w.host(), other)).toBe(true)
})

test('take: a worktree whose index git cannot read counts as tracked', async () => {
  const w = new World([MAIN, LANE])
  const q = await stray(w, 'session-A')
  // Not a git work tree any more (the lane was removed under the question): unknown is never untracked.
  const lost = { ...q, worktree: '/gone/wt-e', location: '/gone/wt-e' }
  expect(await mayTake(w.host(), lost)).toBe(`Q${q.q} is tracked in /gone/wt-e; resolve it from that worktree's session`)
  expect(w.sends).toEqual([])
})

test("take: the fleet-epic refusal reads the question's fleet epic, never a marker of its own", async () => {
  const w = new World([MAIN, LANE])
  const q = await stray(w, 'session-A', 'AOS-7')
  expect(q.fleetEpic).toBeUndefined()
  expect(await mayTake(w.host(), q)).toBe(true)
  expect(await mayTake(w.host(), { ...q, fleetEpic: 'AOS-7' })).toBe(`Q${q.q} belongs to epic AOS-7; answer it at the fleet master`)
  expect(await mayTake(w.host(), { ...q, fleetEpic: 'AOS-8' })).toBe(true)
})

test('take: a gone asker\'s stray in a mode=sub child lane may be taken (sub-sessions have no E-relay)', async () => {
  const w = new World([MAIN, LANE])
  w.marker(LANE, 'role=child\nepic=AOS-7\nmode=sub\n')
  w.sendResult = goneIs('session-B')
  const q = await stray(w, 'session-B')
  expect(q.epic).toBe('AOS-7')
  expect(q.relayOnly).toBe(false)
  expect(await mayTake(w.host(), q)).toBe(true)

  // From the sub-session orchestrator (role=master, mode=sub) too.
  w.marker(MAIN, 'role=master\nmode=sub\n')
  expect(await mayTake(w.host(), (await readQuestion(w.host(), q.q))!)).toBe(true)
})
