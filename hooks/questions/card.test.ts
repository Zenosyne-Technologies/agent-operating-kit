import { expect, test } from 'claude-code/testing'

import type { QuestionsRow } from '../../types'
import { age, breadcrumbs, COLOR, isStale, LABEL, labelOf, RELAY_LINE, sortCards, stateOf, STORY, storyIndex, WEIGHT, whereOf } from './card'

const NOW = Date.parse('2026-11-30T12:00:00Z')
const ago = (ms: number) => new Date(NOW - ms).toISOString()
const MIN = 60_000
const HOUR = 60 * MIN
const DAY = 24 * HOUR

const row = (over: Partial<QuestionsRow> = {}): QuestionsRow => ({
  q: 1,
  brief: 'Which database?',
  status: 'open',
  trusted: true,
  location: 'home',
  opened: ago(5 * MIN),
  ...over,
})

test('card: states', () => {
  expect(stateOf(row())).toBe('waiting')
  expect(stateOf(row({ status: 'gate' }))).toBe('gate')
  expect(stateOf(row({ status: 'answered' }))).toBe('answered')
  for (const status of ['open', 'gate', 'answered'] as const) {
    expect(stateOf(row({ status, trusted: false }))).toBe('untrusted')
  }
  expect(WEIGHT).toEqual({ waiting: 0, gate: 1, answered: 2, untrusted: 3 })
  expect(COLOR).toEqual({ waiting: 'warning', gate: 'permission', answered: 'success', untrusted: 'error' })
  expect(LABEL).toEqual({
    waiting: 'waiting on you',
    gate: 'gate — answer in the prompt',
    answered: 'answered — Marvin acting',
    untrusted: 'not opened here',
  })
})

test('card: age', () => {
  expect(age(ago(0), NOW)).toBe('<1m')
  expect(age(ago(59_999), NOW)).toBe('<1m')
  expect(age(ago(MIN), NOW)).toBe('1m')
  expect(age(ago(5 * MIN), NOW)).toBe('5m')
  expect(age(ago(59 * MIN + 59_000), NOW)).toBe('59m')
  expect(age(ago(HOUR), NOW)).toBe('1h')
  expect(age(ago(3 * HOUR), NOW)).toBe('3h')
  expect(age(ago(23 * HOUR + 59 * MIN), NOW)).toBe('23h')
  expect(age(ago(2 * DAY), NOW)).toBe('2d')
  expect(age('not a date', NOW)).toBe('<1m')
  expect(age(ago(-5 * MIN), NOW)).toBe('<1m')
  expect(isStale(ago(DAY), NOW)).toBe(true)
  expect(isStale(ago(DAY - 1), NOW)).toBe(false)
  expect(isStale('not a date', NOW)).toBe(false)
})

test('card: breadcrumbs', () => {
  const all = row({ issue: 'AOS-291', issueTitle: 'Questions pane', step: 'validate', agent: 'marvin:validator-security' })
  expect(breadcrumbs(all)).toEqual(['AOS-291 · Questions pane', 'validate', 'validator security'])
  expect(breadcrumbs(row({ issue: 'AOS-291', agent: 'orchestrator' }))).toEqual(['AOS-291', 'orchestrator'])
  expect(breadcrumbs(row({ step: 'plan' }))).toEqual(['plan'])
})

test('card: breadcrumbs edges', () => {
  // a title with no issue is shown alone, not dropped
  expect(breadcrumbs(row({ issueTitle: 'Questions pane' }))).toEqual(['Questions pane'])
  expect(breadcrumbs(row({ issueTitle: 'Questions pane', step: 'plan' }))).toEqual(['Questions pane', 'plan'])
  // a bare `marvin:` agent gives no crumb, never an empty string
  expect(breadcrumbs(row({ agent: 'marvin:' }))).toEqual([])
  expect(breadcrumbs(row({ issue: 'AOS-1', agent: 'marvin:' }))).toEqual(['AOS-1'])
})

test('card: no origin', () => {
  expect(breadcrumbs(row())).toEqual([])
})

test('card: story', () => {
  expect(STORY).toEqual(['arose', 'asked', 'you', 'answered', 'resolved'])
  expect(storyIndex('waiting')).toBe(2)
  expect(storyIndex('gate')).toBe(2)
  expect(storyIndex('answered')).toBe(3)
  expect(storyIndex('untrusted')).toBe(1)
})

test('card: sort', () => {
  const rows = [
    row({ q: 1, status: 'answered', opened: ago(2 * HOUR) }),
    row({ q: 3, opened: ago(5 * MIN) }),
    row({ q: 2, status: 'gate', opened: ago(HOUR) }),
    row({ q: 4, opened: ago(3 * HOUR) }),
  ]
  const copy = JSON.parse(JSON.stringify(rows))
  const order = (rs: QuestionsRow[]) => sortCards(rs, NOW).map((r) => r.q)
  expect(order(rows)).toEqual([4, 3, 2, 1])
  expect(order(rows)).toEqual([4, 3, 2, 1])
  expect(rows).toEqual(copy)
  // an unparsable time sorts as newest within its weight; ties fall to q
  expect(order([row({ q: 7, opened: 'junk' }), row({ q: 6, opened: ago(HOUR) })])).toEqual([6, 7])
  expect(order([row({ q: 9, opened: ago(HOUR) }), row({ q: 8, opened: ago(HOUR) })])).toEqual([8, 9])
})

test('card: sort with a future opened', () => {
  const order = (rs: QuestionsRow[]) => sortCards(rs, NOW).map((r) => r.q)
  const rows = [
    row({ q: 1, opened: ago(HOUR) }),
    row({ q: 2, opened: ago(-5 * MIN) }),
    row({ q: 3, opened: ago(3 * HOUR) }),
    row({ q: 4, status: 'gate', opened: ago(-DAY) }),
  ]
  // a future time is zero elapsed: newest within its weight, after every older row
  expect(order(rows)).toEqual([3, 1, 2, 4])
  const out = order(rows)
  expect(out.every((q) => Number.isFinite(q))).toBe(true)
  expect(out).toHaveLength(4)
})

test('card: a relay-only row reads as a gate answered at the fleet master', () => {
  expect(RELAY_LINE).toBe('answer it at the fleet master')
  // Open, it waits on nobody here: drawn, counted and sorted as a gate, with its own line.
  expect(stateOf(row({ relayOnly: true }))).toBe('gate')
  expect(labelOf(row({ relayOnly: true }))).toBe('answer it at the fleet master')
  // Answered or not opened here, it reads as any other row in that state.
  expect(stateOf(row({ relayOnly: true, status: 'answered' }))).toBe('answered')
  expect(labelOf(row({ relayOnly: true, status: 'answered' }))).toBe(LABEL.answered)
  expect(stateOf(row({ relayOnly: true, trusted: false }))).toBe('untrusted')
  expect(labelOf(row({ relayOnly: true, trusted: false }))).toBe(LABEL.untrusted)
  // Every other row keeps its state's label.
  expect(labelOf(row())).toBe(LABEL.waiting)
  expect(labelOf(row({ status: 'gate' }))).toBe(LABEL.gate)
})

test('card: where a row lives', () => {
  expect(whereOf(row())).toBeNull()
  expect(whereOf(row({ location: '.claude/worktrees/wt-242e' }))).toBe('in .claude/worktrees/wt-242e')
  expect(whereOf(row({ location: '/elsewhere/wt-b' }))).toBe('in /elsewhere/wt-b')
})
