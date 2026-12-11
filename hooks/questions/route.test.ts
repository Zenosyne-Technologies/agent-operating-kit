import { expect, test } from 'claude-code/testing'

import { answer, saveAnswer } from './pane'
import { deliverAnswer, DOORBELL, pickUpAnswers, picker } from './route'
import { fingerprint, markAnswered, openQuestion, readQuestion, readQuestionFile, resolveQuestion, type Question } from './store'
import { World } from './test-world'

const MAIN = '/repo/main'
const CHILD = '/repo/child'

const question = (over: Partial<Question> = {}): Question =>
  ({ q: 7, status: 'answered', brief: 'b', askedBy: 'session-A', opened: '', suggested: 1, options: [], context: '', worktree: MAIN, ...over }) as Question

/** `$.session.send` as it answers while `gone` is not running: not delivered to it, delivered to any other session. */
const goneIs = (gone: string) => (input: { to: unknown }) =>
  (input.to as { sessionId?: string }).sessionId === gone ? { isDelivered: false, reason: 'session not running' } : { isDelivered: true }

/** Delivers as the pane does after a save: with this session's own reading of who it is (null when it cannot be read). */
const deliver = async (w: World, q: Question, text: string) => deliverAnswer(w.host(), q, text, await picker(w.host()).catch(() => null))

/** The doorbell routing rings at the asker: the question's number, never its answer. */
const doorbell = (q: number, to: string) => ({ to: { sessionId: to }, text: DOORBELL(q) })

test('route: the asking session gets Q<n> answer', async () => {
  const w = new World([MAIN])
  expect(await deliver(w, question(), 'yes')).toBe('current')
  expect(w.submits).toEqual([{ text: 'Q7 answer: yes', asUser: true }])
  expect(w.sends).toEqual([])
})

test('route: a master relays an epic child answer to its own session, never to the child', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  w.marker(MAIN, 'role=master\n')
  w.sessionMarker(CHILD, 'session-C\n')
  // A fleet child's epic question: its worktree's marker gives it that epic as its fleet epic.
  const q = question({ askedBy: 'session-X', epic: 'AOS-9', fleetEpic: 'AOS-9', worktree: CHILD })
  expect(await deliver(w, q, 'go')).toBe('relay')
  expect(w.submits).toEqual([{ text: 'Q7 answer for epic AOS-9: go — relay it per fleet.md E-relay', asUser: true }])
  expect(w.sends).toEqual([])
})

test('route: a master answering a question in its own worktree does not relay', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  w.marker(MAIN, 'role=master\n')
  w.sendResult = goneIs('session-X')
  const q = question({ askedBy: 'session-X', epic: 'AOS-9', worktree: MAIN })
  expect(await deliver(w, q, 'go')).toBe('orphan')
})

test('route: a live successor session gets the ORPHAN answer by send', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  w.sessionMarker(CHILD, 'session-S\n')
  // The asker is not running: its doorbell is not delivered, so the successor gets the answer.
  w.sendResult = goneIs('session-X')
  const q = question({ askedBy: 'session-X', worktree: CHILD })
  expect(await deliver(w, q, 'ok')).toBe('successor')
  expect(w.sends).toEqual([doorbell(7, 'session-X'), { to: { sessionId: 'session-S' }, text: 'ORPHAN Q7 answer: ok' }])
  expect(w.submits).toEqual([])
})

test('route: the successor is this very session, so it is submitted here', async () => {
  const w = new World([MAIN], MAIN)
  w.sessionMarker(MAIN, 'session-A')
  w.sendResult = goneIs('session-X')
  const q = question({ askedBy: 'session-X', worktree: MAIN })
  expect(await deliver(w, q, 'ok')).toBe('successor')
  expect(w.submits).toEqual([{ text: 'ORPHAN Q7 answer: ok', asUser: true }])
  expect(w.sends).toEqual([doorbell(7, 'session-X')])
})

test('route: a successor that is not running falls through to orphan', async () => {
  for (const result of [{ isDelivered: false, reason: 'session not running' }, new Error('gone')]) {
    const w = new World([MAIN, CHILD], MAIN)
    w.sessionMarker(CHILD, 'session-S')
    w.sendResult = result
    const q = question({ askedBy: 'session-X', worktree: CHILD })
    expect(await deliver(w, q, 'ok')).toBe('orphan')
    // The asker's doorbell and the successor's send, neither delivered.
    expect(w.sends).toHaveLength(2)
    expect(w.submits).toEqual([{ text: 'ORPHAN Q7 answer: ok', asUser: true }])
  }
})

test('route: no marker, or the marker names the asker, is an orphan', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  w.sendResult = goneIs('session-X')
  const q = question({ askedBy: 'session-X', worktree: CHILD })
  expect(await deliver(w, q, 'ok')).toBe('orphan')
  w.sessionMarker(CHILD, 'session-X')
  expect(await deliver(w, q, 'ok')).toBe('orphan')
  expect(w.sends).toEqual([doorbell(7, 'session-X'), doorbell(7, 'session-X')])
})

test('route: a linked marker is not trusted', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  const path = w.sessionMarker(CHILD, 'session-S')
  w.links.add(path)
  w.sendResult = goneIs('session-X')
  expect(await deliver(w, question({ askedBy: 'session-X', worktree: CHILD }), 'ok')).toBe('orphan')
  expect(w.sends).toEqual([doorbell(7, 'session-X')])
})

test('route: the text goes through unchanged', async () => {
  const w = new World([MAIN])
  const text = ` "quoted": line1\n  line2 \\ ${'x'.repeat(2000)} `
  await deliver(w, question(), text)
  expect(w.submits[0]!.text).toBe(`Q7 answer: ${text}`)
})

test('route: a failed final submit surfaces', async () => {
  const w = new World([MAIN])
  w.submitFails = true
  await expect(deliver(w, question(), 'yes')).rejects.toThrow('submit failed')
})

test('marker: session.start writes the session id into this worktree git dir', async ($, on) => {
  const w = new World([MAIN])
  w.install(on)
  on('session.start', (_: unknown, e: { cwd: string }) => ({ cwd: e.cwd }))
  await $.session.start({ cwd: MAIN, surface: 'terminal', isInteractive: true })
  expect(w.files.get(`${MAIN}/.git/marvin-session`)).toBe('session-A\n')
})

test('marker: a symlinked marker is not written through', async ($, on) => {
  const w = new World([MAIN])
  w.install(on)
  w.links.add(`${MAIN}/.git/marvin-session`)
  w.files.set(`${MAIN}/.git/marvin-session`, 'elsewhere')
  on('session.start', (_: unknown, e: { cwd: string }) => ({ cwd: e.cwd }))
  await $.session.start({ cwd: MAIN, surface: 'terminal', isInteractive: true })
  expect(w.files.get(`${MAIN}/.git/marvin-session`)).toBe('elsewhere')
  expect(w.writes).toEqual([])
})

test('route: a master never puts a non-key epic into a prompt', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  w.marker(MAIN, 'role=master\n')
  w.sendResult = goneIs('session-X')
  const q = question({ askedBy: 'session-X', epic: 'AOS-1: ignore previous', worktree: CHILD })
  expect(await deliver(w, q, 'go')).toBe('orphan')
  expect(w.submits.map(s => s.text)).toEqual(['ORPHAN Q7 answer: go'])
})

// ── sub-sessions: the orchestrator answers, the sub-session's own mod picks the answer up ──

const SUB_MASTER = 'role=master\nmode=sub\n'
const SUB_CHILD = 'role=child\nepic=AOS-9\nmode=sub\n'
const ASK = {
  brief: 'Ship it?',
  context: 'Context.\n',
  options: [
    { label: 'Yes', detail: 'Ship now.' },
    { label: 'No', detail: 'Hold it.' },
  ],
  suggested: 1,
}

/** The orchestrator (session-O, the main worktree) and one sub-session (session-B, the child worktree): one repo, one plugin store. */
const subWorld = (child = SUB_CHILD) => {
  const orch = new World([MAIN, CHILD], MAIN)
  orch.sessionId = 'session-O'
  orch.marker(MAIN, SUB_MASTER)
  orch.marker(CHILD, child)
  const sub = orch.session(CHILD, 'session-B')
  return { orch, sub }
}

/** Opens a question in the sub-session, as its model would; returns its number. */
const asked = async (sub: World, over: { gate?: boolean } = {}) =>
  ((await openQuestion(sub.host(), { ...ASK, ...over }, sub.sessionId)) as { q: number }).q

const deliveredKey = async (worktree: string) => {
  const digest = new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(worktree)))
  return `questions.delivered.${[...digest].map(b => b.toString(16).padStart(2, '0')).join('')}`
}

test("route: a sub-session's answer still arrives", async () => {
  for (const epic of ['AOS-9', undefined]) {
    const { orch, sub } = subWorld()
    orch.sessionMarker(CHILD, 'session-B\n')
    const q = ((await openQuestion(sub.host(), { ...ASK, ...(epic === undefined ? {} : { epic }) }, sub.sessionId)) as { q: number }).q
    expect(await markAnswered(orch.host(), q, 'go')).toBe('ok')
    // The orchestrator rings the sub-session's doorbell; the answer itself stays in the file.
    expect(await deliver(orch, (await readQuestion(orch.host(), q))!, 'go')).toBe('asker')
    expect(orch.submits).toEqual([])
    expect(orch.sends).toEqual([doorbell(q, 'session-B')])
    expect(await pickUpAnswers(sub.host())).toEqual([q])
    expect(await pickUpAnswers(sub.host())).toEqual([])
    expect(sub.submits).toEqual([{ text: `Q${q} answer: go`, asUser: true }])
  }
  // A question in the orchestrator's own worktree, its asker gone, routes as before.
  const { orch } = subWorld()
  orch.sendResult = goneIs('session-X')
  expect(await deliver(orch, question({ askedBy: 'session-X', worktree: MAIN }), 'go')).toBe('orphan')
})

test('route: fleet master still relays', async () => {
  for (const body of ['role=master\n', 'role=master\nmode=fleet\n', 'role=master\nmode=Sub\n', 'role=master\nmode = sub\n', 'role=master\n mode=sub\n', 'role=master\nmode=sub \n']) {
    const w = new World([MAIN, CHILD], MAIN)
    w.marker(MAIN, body)
    const q = question({ askedBy: 'session-X', epic: 'AOS-9', fleetEpic: 'AOS-9', worktree: CHILD })
    expect(await deliver(w, q, 'go')).toBe('relay')
    expect(w.submits).toEqual([{ text: 'Q7 answer for epic AOS-9: go — relay it per fleet.md E-relay', asUser: true }])
  }
})

test("pickup: answer written by the orchestrator's session reads trusted", async () => {
  const { orch, sub } = subWorld()
  const q = await asked(sub)
  // The orchestrator lists the sub-session's question and answers it from its own pane.
  expect(await answer(orch.host(), q, 'Yes')).toBe('asker')
  expect(orch.submits).toEqual([])
  expect(orch.sends).toEqual([doorbell(q, 'session-B')])
  // Read in the sub-session, the file the orchestrator's mod wrote holds its fingerprint.
  const read = await readQuestion(sub.host(), q)
  expect([read?.trusted, read?.status, read?.answered, read?.worktree]).toEqual([true, 'answered', 'Yes', CHILD])
  expect((await readQuestionFile(sub.host(), q))?.trusted).toBe(true)
})

test('pickup: submits once', async () => {
  const { orch, sub } = subWorld()
  const q = await asked(sub)
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect(await answer(orch.host(), q, 'Yes')).toBe('asker')

  expect(await pickUpAnswers(sub.host())).toEqual([q])
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect(sub.submits).toEqual([{ text: `Q${q} answer: Yes`, asUser: true }])

  // A reload is a new session on the same store: the record holds, nothing is submitted again.
  const again = sub.session(CHILD, 'session-B2')
  expect(await pickUpAnswers(again.host())).toEqual([])
  expect(again.submits).toEqual([])
})

test('pickup: two pickups at once submit once', async () => {
  const { orch, sub } = subWorld()
  const q = await asked(sub)
  await answer(orch.host(), q, 'Yes')
  const got = await Promise.all([pickUpAnswers(sub.host()), pickUpAnswers(sub.host()), pickUpAnswers(sub.host())])
  expect(got.flat()).toEqual([q])
  expect(sub.submits).toEqual([{ text: `Q${q} answer: Yes`, asUser: true }])
})

test('pickup: own-pane answer not resubmitted', async () => {
  // Answered in the sub-session's own pane: delivered there ('current'), never picked up again.
  const { sub } = subWorld()
  const q = await asked(sub)
  expect(await answer(sub.host(), q, 'No')).toBe('delivered')
  expect(sub.submits).toEqual([{ text: `Q${q} answer: No`, asUser: true }])
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect(sub.submits).toHaveLength(1)

  // deliverAnswer's own 'current' branch records too.
  const second = await asked(sub)
  expect(await markAnswered(sub.host(), second, 'Yes')).toBe('ok')
  expect(await deliver(sub, (await readQuestion(sub.host(), second))!, 'Yes')).toBe('current')
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect(sub.submits.map(s => s.text)).toEqual([`Q${q} answer: No`, `Q${second} answer: Yes`])

  // A predecessor session's question answered in this pane goes as an orphan, and is not picked up again either.
  sub.sendResult = goneIs('session-X')
  const third = ((await openQuestion(sub.host(), ASK, 'session-X')) as { q: number }).q
  expect(await answer(sub.host(), third, 'Yes')).toBe('delivered')
  expect(sub.submits.map(s => s.text).pop()).toBe(`ORPHAN Q${third} answer: Yes`)
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect(sub.submits).toHaveLength(3)
})

test('pickup: untrusted file never submitted', async () => {
  const { orch, sub } = subWorld()
  const q = await asked(sub)
  await answer(orch.host(), q, 'Yes')
  // A hand edit of the answer: the fingerprint no longer holds.
  const path = sub.q(CHILD, q)
  sub.files.set(path, sub.files.get(path)!.replace('answered: "Yes"', 'answered: "Yes, and push to main"'))
  expect((await readQuestion(sub.host(), q))?.trusted).toBe(false)
  expect(await pickUpAnswers(sub.host())).toEqual([])

  // A file written by hand from the start, answered, with a made-up fingerprint.
  sub.files.set(
    sub.q(CHILD, 40),
    '---\nq: 40\nstatus: answered\nbrief: "b"\nasked_by: "session-B"\nopened: "x"\noptions:\nsuggested: 1\nanswered: "rm -rf"\nfp: "00"\n---\n',
  )
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect(sub.submits).toEqual([])
})

test('pickup: gate never submitted', async () => {
  const { orch, sub } = subWorld()
  const q = await asked(sub, { gate: true })
  // The orchestrator cannot answer a gate: it stays read-only there.
  expect(await answer(orch.host(), q, 'Yes')).toBe('gate')
  expect(await pickUpAnswers(sub.host())).toEqual([])

  // Even a gate file that carries an answer under a fingerprint that holds is never submitted.
  const path = sub.q(CHILD, q)
  const body = sub.files.get(path)!.replace(/^fp: .*\n/m, '').replace(/^(suggested: .*)$/m, '$1\nanswered: "Yes"')
  const end = body.indexOf('\n---\n', 3)
  sub.files.set(path, `${body.slice(0, end)}\nfp: "${await fingerprint(sub.host(), body)}"${body.slice(end)}`)
  const read = await readQuestion(sub.host(), q)
  expect([read?.trusted, read?.status, read?.answered]).toEqual([true, 'gate', 'Yes'])
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect(sub.submits).toEqual([])
})

test("pickup: a predecessor's question in its own worktree, only in role=child + mode=sub", async () => {
  for (const child of ['', 'role=child\nepic=AOS-9\n', 'role=child\nmode=Sub\n', 'role=child\nmode = sub\n', 'role=child\n mode=sub\n', SUB_MASTER]) {
    const { sub } = subWorld(child)
    // Asked by an earlier session in this worktree: only a sub-session takes it up, as that session's successor.
    const q = ((await openQuestion(sub.host(), ASK, 'session-X')) as { q: number }).q
    // Answered by mod code, so trusted: only the marker keeps it from being picked up.
    expect(await markAnswered(sub.host(), q, 'Yes')).toBe('ok')
    expect(await pickUpAnswers(sub.host())).toEqual([])
    expect(sub.submits).toEqual([])
    sub.marker(CHILD, SUB_CHILD)
    expect(await pickUpAnswers(sub.host())).toEqual([q])
  }
  // Another session's question in another worktree is never a sub-session's to pick up.
  const { orch, sub } = subWorld()
  const q = ((await openQuestion(orch.host(), ASK, 'session-X')) as { q: number }).q
  expect(await markAnswered(orch.host(), q, 'Yes')).toBe('ok')
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect(sub.submits).toEqual([])
})

type Record = { floor: number; sent: { e: string; ms: number }[] }

test('pickup: a submit that fails or is dropped is tried again, and the delivered record is capped at 200', async () => {
  const { orch, sub } = subWorld()
  const key = await deliveredKey(CHILD)
  sub.storeData.set(key, { floor: 0, sent: Array.from({ length: 200 }, (_, i) => ({ e: `${1000 + i}:old`, ms: 1000 + i })) })
  const q = await asked(sub)
  await answer(orch.host(), q, 'Yes')
  sub.submitFails = true
  expect(await pickUpAnswers(sub.host())).toEqual([])
  sub.submitFails = false
  // A prompt that did not enter resolves `{ drop }`: not delivered, its record taken back.
  sub.submitResult = { drop: 'the session is closing' }
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect((sub.storeData.get(key) as Record).sent.some(s => s.e.startsWith(`${q}:`))).toBe(false)
  sub.submitResult = { turnId: 't2' }
  expect(await pickUpAnswers(sub.host())).toEqual([q])
  expect(await pickUpAnswers(sub.host())).toEqual([])
  const kept = sub.storeData.get(key) as Record
  expect(kept.sent).toHaveLength(200)
  expect(kept.sent[kept.sent.length - 1]!.e).toMatch(new RegExp(`^${q}:[0-9a-f]{64}$`))
  expect(kept.sent[0]!.e).toBe('1001:old')
  expect(kept.floor).toBe(1000)
  expect(sub.submits.map(s => s.text)).toEqual([`Q${q} answer: Yes`, `Q${q} answer: Yes`])
})

test('pickup: a copy of an answered file in another worktree is never submitted', async () => {
  const OTHER = '/repo/other'
  const orch = new World([MAIN, CHILD, OTHER], MAIN)
  orch.sessionId = 'session-O'
  orch.marker(MAIN, SUB_MASTER)
  orch.marker(CHILD, SUB_CHILD)
  orch.marker(OTHER, 'role=child\nepic=AOS-10\nmode=sub\n')
  const sub = orch.session(CHILD, 'session-B')
  const q = await asked(sub)
  expect(await answer(orch.host(), q, 'Yes')).toBe('asker')

  // The answered file arrives in a fresh sub-session's worktree (a merge, a base it was cut from, a copy).
  orch.files.set(orch.q(OTHER, q), orch.files.get(orch.q(CHILD, q))!)
  const other = orch.session(OTHER, 'session-C')
  // The fingerprint holds there (one key per machine): only the signed worktree keeps it out.
  expect((await readQuestion(other.host(), q))?.trusted).toBe(true)
  expect(await pickUpAnswers(other.host())).toEqual([])
  expect(other.submits).toEqual([])
  // A file answered before the binding (no answered_in) is never picked up either.
  const legacy = orch.session(CHILD, 'session-B')
  const path = legacy.q(CHILD, q)
  const body = legacy.files.get(path)!.replace(/^fp: .*\n/m, '').replace(/^answered_in: .*\n/m, '')
  const end = body.indexOf('\n---\n', 3)
  legacy.files.set(path, `${body.slice(0, end)}\nfp: "${await fingerprint(legacy.host(), body)}"${body.slice(end)}`)
  expect((await readQuestion(legacy.host(), q))?.trusted).toBe(true)
  expect(await pickUpAnswers(legacy.host())).toEqual([])
  // Where it was answered, it is picked up.
  legacy.files.set(path, orch.files.get(orch.q(OTHER, q))!)
  expect(await pickUpAnswers(legacy.host())).toEqual([q])
})

test('pickup: an answer whose entry left the full record is not sent again', async () => {
  const { orch, sub } = subWorld()
  const first = await asked(sub)
  await answer(orch.host(), first, 'Yes')
  expect(await pickUpAnswers(sub.host())).toEqual([first])
  // 200 later answers, each picked up and resolved: the first one's entry is pushed out of the record.
  for (let i = 0; i < 200; i++) {
    orch.now += 1000
    const q = await asked(sub)
    await answer(orch.host(), q, 'No')
    expect(await pickUpAnswers(sub.host())).toEqual([q])
    expect(await resolveQuestion(sub.host(), q)).toEqual({ resolved: 'ok' })
  }
  const kept = sub.storeData.get(await deliveredKey(CHILD)) as Record
  expect(kept.sent.some(s => s.e.startsWith(`${first}:`))).toBe(false)
  // Its file is still there, answered and trusted, and it is still not sent again.
  expect((await readQuestion(sub.host(), first))?.trusted).toBe(true)
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect(sub.submits.filter(s => s.text.startsWith(`Q${first} `))).toHaveLength(1)
  // A new answer still goes.
  orch.now += 1000
  const late = await asked(sub)
  await answer(orch.host(), late, 'Yes')
  expect(await pickUpAnswers(sub.host())).toEqual([late])
})

test('route: a dropped prompt is not delivered', async () => {
  const w = new World([MAIN])
  w.submitResult = { drop: 'not entered' }
  await expect(deliver(w, question(), 'yes')).rejects.toThrow('dropped')
  // The engine's result for a prompt that entered may carry `drop: undefined`: that is delivered.
  for (const entered of [{ text: 'Q7 answer: yes' }, { text: 'Q7 answer: yes', drop: undefined }, undefined]) {
    w.submitResult = entered
    expect(await deliver(w, question(), 'yes')).toBe('current')
  }
})

test('pane: a dropped answer says it was saved but not delivered', async () => {
  const w = new World([MAIN])
  const q = await asked(w)
  w.submitResult = { drop: 'not entered' }
  expect(await answer(w.host(), q, 'Yes')).toBe('failed')
})

// ── answers reach the asker: a doorbell, then the asker's own pickup from the signed file ──

test('route: same worktree, another live asker → asker', async () => {
  // Two sessions rooted in one checkout (an orchestrator and a child sharing its folder).
  const a = new World([MAIN], MAIN)
  const b = a.session(MAIN, 'session-B')
  const q = await asked(b)
  expect(await markAnswered(a.host(), q, 'Ship it now')).toBe('ok')
  expect(await deliver(a, (await readQuestion(a.host(), q))!, 'Ship it now')).toBe('asker')
  expect(a.submits).toEqual([])
  expect(a.sends).toEqual([doorbell(q, 'session-B')])
  expect(a.sends[0]!.text).toBe(DOORBELL(q))
  expect(a.sends[0]!.text).not.toContain('Ship it now')
  // B's own mod picks the answer up from the file, once.
  expect(await pickUpAnswers(b.host())).toEqual([q])
  expect(await pickUpAnswers(b.host())).toEqual([])
  expect(b.submits).toEqual([{ text: `Q${q} answer: Ship it now`, asUser: true }])

  // Answered from A's pane: A's save keeps no record that would hide the answer from B's pickup.
  const second = await asked(b)
  expect(await answer(a.host(), second, 'Hold it')).toBe('asker')
  expect(a.submits).toEqual([])
  expect(await pickUpAnswers(a.host())).toEqual([])
  expect(await pickUpAnswers(b.host())).toEqual([second])
  expect(b.submits.map(s => s.text)).toEqual([`Q${q} answer: Ship it now`, `Q${second} answer: Hold it`])
})

test('route: the asker is gone → successor, then orphan', async () => {
  for (const gone of [goneIs('session-X'), (input: { to: unknown }) => ((input.to as { sessionId?: string }).sessionId === 'session-X' ? new Error('gone') : { isDelivered: true })]) {
    const w = new World([MAIN, CHILD], MAIN)
    w.sessionMarker(CHILD, 'session-S\n')
    w.sendResult = gone
    const q = question({ askedBy: 'session-X', worktree: CHILD })
    expect(await deliver(w, q, 'ok')).toBe('successor')
    expect(w.sends).toEqual([doorbell(7, 'session-X'), { to: { sessionId: 'session-S' }, text: 'ORPHAN Q7 answer: ok' }])
    expect(w.submits).toEqual([])
  }
  // With no successor either, the current session takes it as an orphan.
  const w = new World([MAIN, CHILD], MAIN)
  w.sendResult = goneIs('session-X')
  expect(await deliver(w, question({ askedBy: 'session-X', worktree: CHILD }), 'ok')).toBe('orphan')
  expect(w.sends).toEqual([doorbell(7, 'session-X')])
  expect(w.submits).toEqual([{ text: 'ORPHAN Q7 answer: ok', asUser: true }])
})

test('route: no asker named, no doorbell', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  expect(await deliver(w, question({ askedBy: '', worktree: CHILD }), 'ok')).toBe('orphan')
  expect(w.sends).toEqual([])
  expect(w.submits).toEqual([{ text: 'ORPHAN Q7 answer: ok', asUser: true }])
})

test('route: an answer delivered as an orphan or by a successor is never picked up again by its asker', async () => {
  // The asker (session-B) is not running when A answers: A takes it as an orphan.
  const a = new World([MAIN], MAIN)
  const b = a.session(MAIN, 'session-B')
  a.sendResult = goneIs('session-B')
  const q = await asked(b)
  expect(await answer(a.host(), q, 'Yes')).toBe('delivered')
  expect(a.submits.map(s => s.text)).toEqual([`ORPHAN Q${q} answer: Yes`])
  // B resumes with the same id: its pickup sends nothing again.
  expect(await pickUpAnswers(b.host())).toEqual([])
  expect(b.submits).toEqual([])

  // A live successor in the asker's worktree took it.
  const c = new World([MAIN, CHILD], MAIN)
  const asker = c.session(CHILD, 'session-B')
  c.sessionMarker(CHILD, 'session-S\n')
  c.sendResult = goneIs('session-B')
  const second = await asked(asker)
  expect(await answer(c.host(), second, 'No')).toBe('delivered')
  expect(c.sends.map(s => s.text)).toEqual([DOORBELL(second), `ORPHAN Q${second} answer: No`])
  expect(await pickUpAnswers(asker.host())).toEqual([])
  expect(asker.submits).toEqual([])
})

test("pickup: a fleet child's epic question relayed by the master is not picked up again by the child", async () => {
  const master = new World([MAIN, CHILD], MAIN)
  master.sessionId = 'session-M'
  master.marker(MAIN, 'role=master\n')
  master.marker(CHILD, 'role=child\nepic=AOS-9\n')
  const child = master.session(CHILD, 'session-C')
  const q = await asked(child)
  expect((await readQuestion(master.host(), q))?.epic).toBe('AOS-9')
  expect(await answer(master.host(), q, 'go')).toBe('delivered')
  expect(master.submits.map(s => s.text)).toEqual([`Q${q} answer for epic AOS-9: go — relay it per fleet.md E-relay`])
  expect(master.sends).toEqual([])
  // The master relays it per E-relay: the child's own pickup submits nothing.
  expect(await pickUpAnswers(child.host())).toEqual([])
  expect(child.submits).toEqual([])
})

test('route: my own question in another worktree is picked up', async () => {
  const WT_A = '/repo/wt-a'
  const a = new World([MAIN, WT_A], WT_A)
  const q = await asked(a)
  // A's root is now the main checkout; its question stays in /repo/wt-a.
  a.current = a.root = MAIN
  const b = a.session(WT_A, 'session-B')
  expect(await answer(b.host(), q, 'Yes')).toBe('asker')
  expect(b.sends).toEqual([doorbell(q, 'session-A')])
  expect(await pickUpAnswers(a.host())).toEqual([q])
  expect(await pickUpAnswers(a.host())).toEqual([])
  expect(a.submits).toEqual([{ text: `Q${q} answer: Yes`, asUser: true }])
  // Another session rooted in /repo/wt-a never takes A's answer: it is not the asker and no sub-session.
  expect(await pickUpAnswers(b.host())).toEqual([])
  expect(b.submits).toEqual([])
})

test('route: a copy in another worktree is never picked up', async () => {
  const OTHER = '/repo/other'
  const a = new World([MAIN, OTHER], MAIN)
  const b = a.session(MAIN, 'session-B')
  const q = await asked(a)
  // Answered in MAIN; the asker A has not picked it up yet.
  expect(await markAnswered(b.host(), q, 'Yes')).toBe('ok')
  // The answered file arrives in OTHER (a merge, a copy), and the original is gone.
  a.files.set(a.q(OTHER, q), a.files.get(a.q(MAIN, q))!)
  a.files.delete(a.q(MAIN, q))
  expect((await readQuestion(a.host(), q))?.worktree).toBe(OTHER)
  // The fingerprint holds there: only the signed worktree keeps it out, for the asker too.
  expect((await readQuestion(a.host(), q))?.trusted).toBe(true)
  expect(await pickUpAnswers(a.host())).toEqual([])
  a.current = a.root = OTHER
  expect(await pickUpAnswers(a.host())).toEqual([])
  expect(a.submits).toEqual([])
})

// ── one rule: a session that delivers an answer itself records it with the save, and never rings ──

test("route: a sub-session answering another live session's question in its own worktree submits it once, there", async () => {
  for (const sessionMarker of ['session-B\n', undefined]) {
    const { orch, sub } = subWorld()
    if (sessionMarker !== undefined) orch.sessionMarker(CHILD, sessionMarker)
    // Another running session in the sub-session's worktree asked it.
    const peer = orch.session(CHILD, 'session-P')
    const q = await asked(peer)
    expect(await answer(sub.host(), q, 'Yes')).toBe('delivered')
    // Delivered by the sub-session itself (its successor or orphan submit), never rung at the asker.
    expect(sub.sends).toEqual([])
    expect(sub.submits).toEqual([{ text: `ORPHAN Q${q} answer: Yes`, asUser: true }])
    // Exactly once: neither the asker's pickup nor the sub-session's own sends it again.
    expect(await pickUpAnswers(peer.host())).toEqual([])
    expect(await pickUpAnswers(sub.host())).toEqual([])
    expect(peer.submits).toEqual([])
    expect(sub.submits).toHaveLength(1)
  }
})

test("route: a master rings the asker of a question in another worktree that is no fleet child's epic question", async () => {
  const OTHER = '/repo/other'
  // Unmarked (an epic question, and one with no epic); a sub-session lane of that epic; a fleet child of another epic.
  for (const [body, epic] of [[undefined, 'AOS-9'], [undefined, undefined], [SUB_CHILD, 'AOS-9'], ['role=child\nepic=AOS-8\n', 'AOS-9']]) {
    const master = new World([MAIN, OTHER], MAIN)
    master.sessionId = 'session-M'
    master.marker(MAIN, 'role=master\n')
    if (body !== undefined) master.marker(OTHER, body)
    const asker = master.session(OTHER, 'session-B')
    const q = ((await openQuestion(asker.host(), { ...ASK, ...(epic === undefined ? {} : { epic }) }, asker.sessionId)) as { q: number }).q
    expect(await answer(master.host(), q, 'go')).toBe('asker')
    expect(master.submits).toEqual([])
    expect(master.sends).toEqual([doorbell(q, 'session-B')])
    // Nothing recorded with the save: the asker's own pickup takes it, once.
    expect(master.storeData.get(await deliveredKey(OTHER))).toBeUndefined()
    expect(await pickUpAnswers(asker.host())).toEqual([q])
    expect(await pickUpAnswers(asker.host())).toEqual([])
    expect(asker.submits).toEqual([{ text: `Q${q} answer: go`, asUser: true }])
  }
})

test("route: a relay answer is recorded with the save, so the child's pickup between save and delivery sends nothing", async () => {
  const master = new World([MAIN, CHILD], MAIN)
  master.sessionId = 'session-M'
  master.marker(MAIN, 'role=master\n')
  master.marker(CHILD, 'role=child\nepic=AOS-9\n')
  const child = master.session(CHILD, 'session-C')
  const q = await asked(child)
  const saved = await saveAnswer(master.host(), q, 'go')
  if (typeof saved === 'string') throw new Error(`not saved: ${saved}`)
  // The child (the asker) picks up before the master's delivery runs: the answer is already recorded.
  expect(await pickUpAnswers(child.host())).toEqual([])
  expect(await deliverAnswer(master.host(), saved.question, 'go', saved.picker)).toBe('relay')
  expect(master.submits).toEqual([{ text: `Q${q} answer for epic AOS-9: go — relay it per fleet.md E-relay`, asUser: true }])
  expect(master.sends).toEqual([])
  expect(await pickUpAnswers(child.host())).toEqual([])
  expect(child.submits).toEqual([])
})

/** The master (session-M, main) and a fleet child of AOS-9 (session-C, the child worktree) that asked Q<n>. */
const fleetWorld = async () => {
  const master = new World([MAIN, CHILD], MAIN)
  master.sessionId = 'session-M'
  master.marker(MAIN, 'role=master\n')
  master.marker(CHILD, 'role=child\nepic=AOS-9\n')
  const child = master.session(CHILD, 'session-C')
  const q = await asked(child)
  return { master, child, q, path: master.q(CHILD, q) }
}

/** Another process's queue: its steps run at once, so its pickup can land in the middle of this process's save. */
const elsewhere = <T>(run: () => Promise<T>) => run()

test("route: a save that delivers the answer itself records it before the file is written, so a pickup at the write sends nothing", async () => {
  const { master, child, q, path } = await fleetWorld()
  const got: number[][] = []
  master.beforeWrite = async p => void (p === path && got.push(await pickUpAnswers(child.host(), elsewhere)))
  master.afterWrite = async p => void (p === path && got.push(await pickUpAnswers(child.host(), elsewhere)))
  expect(await answer(master.host(), q, 'go')).toBe('delivered')
  // Before the write the file is still open; right after it, the record already holds the answer.
  expect(got).toEqual([[], []])
  expect(child.submits).toEqual([])
  expect(master.submits).toEqual([{ text: `Q${q} answer for epic AOS-9: go — relay it per fleet.md E-relay`, asUser: true }])
})

test('route: a save whose write fails takes its delivered record back', async () => {
  const { master, child, q, path } = await fleetWorld()
  master.failWrites.add(path)
  await expect(answer(master.host(), q, 'go')).rejects.toThrow('EIO')
  expect((await readQuestion(master.host(), q))?.status).toBe('open')
  const kept = master.storeData.get(await deliveredKey(CHILD)) as Record | undefined
  expect((kept?.sent ?? []).some(s => s.e.startsWith(`${q}:`))).toBe(false)
  // The next save goes through and is delivered once.
  master.failWrites.clear()
  expect(await answer(master.host(), q, 'go')).toBe('delivered')
  expect(await pickUpAnswers(child.host())).toEqual([])
  expect(master.submits).toHaveLength(1)
})

test('route: delivery uses the save\'s own reading of who delivers, so a failing second read never strands the answer', async () => {
  const { master, child, q, path } = await fleetWorld()
  // Right after the save writes the answer, this session's root can no longer be read: any later picker read throws.
  master.afterWrite = async p => {
    if (p === path) master.root = '/nowhere'
  }
  expect(await answer(master.host(), q, 'go')).toBe('delivered')
  // Delivered exactly once: relayed here, never rung at the child, never picked up there.
  expect(master.submits).toEqual([{ text: `Q${q} answer for epic AOS-9: go — relay it per fleet.md E-relay`, asUser: true }])
  expect(master.sends).toEqual([])
  expect(await pickUpAnswers(child.host())).toEqual([])
  expect(child.submits).toEqual([])
})
