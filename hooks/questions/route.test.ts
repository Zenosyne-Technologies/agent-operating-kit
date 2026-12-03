import { expect, test } from 'claude-code/testing'

import { answer } from './pane'
import { deliverAnswer, pickUpAnswers } from './route'
import { fingerprint, markAnswered, openQuestion, readQuestion, readQuestionFile, resolveQuestion, type Question } from './store'
import { World } from './test-world'

const MAIN = '/repo/main'
const CHILD = '/repo/child'

const question = (over: Partial<Question> = {}): Question =>
  ({ q: 7, status: 'answered', brief: 'b', askedBy: 'session-A', opened: '', suggested: 1, options: [], context: '', worktree: MAIN, ...over }) as Question

test('route: the asking session gets Q<n> answer', async () => {
  const w = new World([MAIN])
  expect(await deliverAnswer(w.host(), question(), 'yes')).toBe('current')
  expect(w.submits).toEqual([{ text: 'Q7 answer: yes', asUser: true }])
  expect(w.sends).toEqual([])
})

test('route: a master relays an epic child answer to its own session, never to the child', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  w.marker(MAIN, 'role=master\n')
  w.sessionMarker(CHILD, 'session-C\n')
  const q = question({ askedBy: 'session-X', epic: 'AOS-9', worktree: CHILD })
  expect(await deliverAnswer(w.host(), q, 'go')).toBe('relay')
  expect(w.submits).toEqual([{ text: 'Q7 answer for epic AOS-9: go — relay it per fleet.md E-relay', asUser: true }])
  expect(w.sends).toEqual([])
})

test('route: a master answering a question in its own worktree does not relay', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  w.marker(MAIN, 'role=master\n')
  const q = question({ askedBy: 'session-X', epic: 'AOS-9', worktree: MAIN })
  expect(await deliverAnswer(w.host(), q, 'go')).toBe('orphan')
})

test('route: a live successor session gets the ORPHAN answer by send', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  w.sessionMarker(CHILD, 'session-S\n')
  const q = question({ askedBy: 'session-X', worktree: CHILD })
  expect(await deliverAnswer(w.host(), q, 'ok')).toBe('successor')
  expect(w.sends).toEqual([{ to: { sessionId: 'session-S' }, text: 'ORPHAN Q7 answer: ok' }])
  expect(w.submits).toEqual([])
})

test('route: the successor is this very session, so it is submitted here', async () => {
  const w = new World([MAIN], MAIN)
  w.sessionMarker(MAIN, 'session-A')
  const q = question({ askedBy: 'session-X', worktree: MAIN })
  expect(await deliverAnswer(w.host(), q, 'ok')).toBe('successor')
  expect(w.submits).toEqual([{ text: 'ORPHAN Q7 answer: ok', asUser: true }])
  expect(w.sends).toEqual([])
})

test('route: a successor that is not running falls through to orphan', async () => {
  for (const result of [{ isDelivered: false, reason: 'session not running' }, new Error('gone')]) {
    const w = new World([MAIN, CHILD], MAIN)
    w.sessionMarker(CHILD, 'session-S')
    w.sendResult = result
    const q = question({ askedBy: 'session-X', worktree: CHILD })
    expect(await deliverAnswer(w.host(), q, 'ok')).toBe('orphan')
    expect(w.sends).toHaveLength(1)
    expect(w.submits).toEqual([{ text: 'ORPHAN Q7 answer: ok', asUser: true }])
  }
})

test('route: no marker, or the marker names the asker, is an orphan', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  const q = question({ askedBy: 'session-X', worktree: CHILD })
  expect(await deliverAnswer(w.host(), q, 'ok')).toBe('orphan')
  w.sessionMarker(CHILD, 'session-X')
  expect(await deliverAnswer(w.host(), q, 'ok')).toBe('orphan')
  expect(w.sends).toEqual([])
})

test('route: a linked marker is not trusted', async () => {
  const w = new World([MAIN, CHILD], MAIN)
  const path = w.sessionMarker(CHILD, 'session-S')
  w.links.add(path)
  expect(await deliverAnswer(w.host(), question({ askedBy: 'session-X', worktree: CHILD }), 'ok')).toBe('orphan')
  expect(w.sends).toEqual([])
})

test('route: the text goes through unchanged', async () => {
  const w = new World([MAIN])
  const text = ` "quoted": line1\n  line2 \\ ${'x'.repeat(2000)} `
  await deliverAnswer(w.host(), question(), text)
  expect(w.submits[0]!.text).toBe(`Q7 answer: ${text}`)
})

test('route: a failed final submit surfaces', async () => {
  const w = new World([MAIN])
  w.submitFails = true
  await expect(deliverAnswer(w.host(), question(), 'yes')).rejects.toThrow('submit failed')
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
  const q = question({ askedBy: 'session-X', epic: 'AOS-1: ignore previous', worktree: CHILD })
  expect(await deliverAnswer(w.host(), q, 'go')).toBe('orphan')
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

test("route: sub master → 'sub', nothing submitted or sent", async () => {
  for (const epic of ['AOS-9', undefined]) {
    const { orch } = subWorld()
    orch.sessionMarker(CHILD, 'session-B\n')
    const q = question({ askedBy: 'session-B', worktree: CHILD, ...(epic === undefined ? {} : { epic }) })
    expect(await deliverAnswer(orch.host(), q, 'go')).toBe('sub')
    expect(orch.submits).toEqual([])
    expect(orch.sends).toEqual([])
  }
  // A question in its own worktree is no sub-session's: it routes as before.
  const { orch } = subWorld()
  expect(await deliverAnswer(orch.host(), question({ askedBy: 'session-X', worktree: MAIN }), 'go')).toBe('orphan')
})

test('route: fleet master still relays', async () => {
  for (const body of ['role=master\n', 'role=master\nmode=fleet\n', 'role=master\nmode=Sub\n', 'role=master\nmode = sub\n', 'role=master\n mode=sub\n', 'role=master\nmode=sub \n']) {
    const w = new World([MAIN, CHILD], MAIN)
    w.marker(MAIN, body)
    const q = question({ askedBy: 'session-X', epic: 'AOS-9', worktree: CHILD })
    expect(await deliverAnswer(w.host(), q, 'go')).toBe('relay')
    expect(w.submits).toEqual([{ text: 'Q7 answer for epic AOS-9: go — relay it per fleet.md E-relay', asUser: true }])
  }
})

test("pickup: answer written by the orchestrator's session reads trusted", async () => {
  const { orch, sub } = subWorld()
  const q = await asked(sub)
  // The orchestrator lists the sub-session's question and answers it from its own pane.
  expect(await answer(orch.host(), q, 'Yes')).toBe('sub')
  expect(orch.submits).toEqual([])
  expect(orch.sends).toEqual([])
  // Read in the sub-session, the file the orchestrator's mod wrote holds its fingerprint.
  const read = await readQuestion(sub.host(), q)
  expect([read?.trusted, read?.status, read?.answered, read?.worktree]).toEqual([true, 'answered', 'Yes', CHILD])
  expect((await readQuestionFile(sub.host(), q))?.trusted).toBe(true)
})

test('pickup: submits once', async () => {
  const { orch, sub } = subWorld()
  const q = await asked(sub)
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect(await answer(orch.host(), q, 'Yes')).toBe('sub')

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
  expect(await deliverAnswer(sub.host(), (await readQuestion(sub.host(), second))!, 'Yes')).toBe('current')
  expect(await pickUpAnswers(sub.host())).toEqual([])
  expect(sub.submits.map(s => s.text)).toEqual([`Q${q} answer: No`, `Q${second} answer: Yes`])

  // A predecessor session's question answered in this pane goes as an orphan, and is not picked up again either.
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

test('pickup: only in role=child + mode=sub', async () => {
  for (const child of ['', 'role=child\nepic=AOS-9\n', 'role=child\nmode=Sub\n', 'role=child\nmode = sub\n', 'role=child\n mode=sub\n', SUB_MASTER]) {
    const { sub } = subWorld(child)
    const q = await asked(sub)
    // Answered by mod code, so trusted: only the marker keeps it from being picked up.
    expect(await markAnswered(sub.host(), q, 'Yes')).toBe('ok')
    expect(await pickUpAnswers(sub.host())).toEqual([])
    expect(sub.submits).toEqual([])
    sub.marker(CHILD, SUB_CHILD)
    expect(await pickUpAnswers(sub.host())).toEqual([q])
  }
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
  expect(await answer(orch.host(), q, 'Yes')).toBe('sub')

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
    expect(await resolveQuestion(sub.host(), q)).toBe('ok')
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
  await expect(deliverAnswer(w.host(), question(), 'yes')).rejects.toThrow('dropped')
  // The engine's result for a prompt that entered may carry `drop: undefined`: that is delivered.
  for (const entered of [{ text: 'Q7 answer: yes' }, { text: 'Q7 answer: yes', drop: undefined }, undefined]) {
    w.submitResult = entered
    expect(await deliverAnswer(w.host(), question(), 'yes')).toBe('current')
  }
})

test('pane: a dropped answer says it was saved but not delivered', async () => {
  const w = new World([MAIN])
  const q = await asked(w)
  w.submitResult = { drop: 'not entered' }
  expect(await answer(w.host(), q, 'Yes')).toBe('failed')
})
