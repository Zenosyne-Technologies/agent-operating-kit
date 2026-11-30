import { expect, test } from 'claude-code/testing'

import { deliverAnswer } from './route'
import type { Question } from './store'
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
