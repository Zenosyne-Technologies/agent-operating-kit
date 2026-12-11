// The card model the Questions pane and band draw from: pure functions over a
// row. Nothing here reads the clock — the caller passes the time in.
import type { ThemeKey } from 'claude-code'

import type { QuestionsRow } from '../../types'

export type CardState = 'waiting' | 'gate' | 'answered' | 'untrusted'

/**
 * A file not written here is `untrusted` whatever its status says. An open
 * relay-only row (a fleet child's epic question, answered at the fleet master)
 * waits on nobody here, so it is a `gate`: read-only, counted and sorted as one.
 */
export const stateOf = (r: QuestionsRow): CardState =>
  !r.trusted ? 'untrusted' : r.status === 'gate' || (r.status === 'open' && r.relayOnly === true) ? 'gate' : r.status === 'answered' ? 'answered' : 'waiting'

export const WEIGHT: Record<CardState, number> = { waiting: 0, gate: 1, answered: 2, untrusted: 3 }

export const COLOR: Record<CardState, ThemeKey> = {
  waiting: 'warning',
  gate: 'permission',
  answered: 'success',
  untrusted: 'error',
}

export const LABEL: Record<CardState, string> = {
  waiting: 'waiting on you',
  gate: 'gate — answer in the prompt',
  answered: 'answered — Marvin acting',
  untrusted: 'not opened here',
}

/** What a relay-only card says in place of the gate's words: where it is answered. */
export const RELAY_LINE = 'answer it at the fleet master'

/** A card's words for its state; an open relay-only row's say where it is answered. */
export const labelOf = (r: QuestionsRow): string => {
  const state = stateOf(r)
  return state === 'gate' && r.relayOnly === true ? RELAY_LINE : LABEL[state]
}

/** Where a row lives, as its card's dim line: `in <location>`; null for home's own (and for a row that names no place). */
export const whereOf = (r: QuestionsRow): string | null => (r.location === 'home' || !r.location ? null : `in ${r.location}`)

const MIN = 60_000
const HOUR = 60 * MIN
const DAY = 24 * HOUR

/** Elapsed ms since `openedIso`, never negative; NaN when it does not parse. */
const elapsed = (openedIso: string, nowMs: number): number => {
  const t = Date.parse(openedIso)
  return Number.isNaN(t) ? NaN : Math.max(0, nowMs - t)
}

export function age(openedIso: string, nowMs: number): string {
  const ms = elapsed(openedIso, nowMs)
  if (Number.isNaN(ms) || ms < MIN) return '<1m'
  if (ms < HOUR) return `${Math.floor(ms / MIN)}m`
  if (ms < DAY) return `${Math.floor(ms / HOUR)}h`
  return `${Math.floor(ms / DAY)}d`
}

export const isStale = (openedIso: string, nowMs: number): boolean => elapsed(openedIso, nowMs) >= DAY

/** Where the question came from: issue, step, agent — missing parts skipped. */
export function breadcrumbs(r: QuestionsRow): string[] {
  const out: string[] = []
  const head = [r.issue, r.issueTitle].filter(Boolean).join(' · ')
  if (head) out.push(head)
  if (r.step) out.push(r.step)
  const agent = r.agent?.replace(/^marvin:/, '').replace(/-/g, ' ')
  if (agent) out.push(agent)
  return out
}

export const STORY = ['arose', 'asked', 'you', 'answered', 'resolved'] as const

export const storyIndex = (s: CardState): number =>
  s === 'untrusted' ? 1 : s === 'answered' ? 3 : 2

/** By weight, then oldest first (an unparsable time counts as newest), then `q`. */
export function sortCards(rows: QuestionsRow[], nowMs: number): QuestionsRow[] {
  const ageMs = (r: QuestionsRow) => {
    const ms = elapsed(r.opened, nowMs)
    return Number.isNaN(ms) ? -1 : ms
  }
  return [...rows].sort(
    (a, b) => WEIGHT[stateOf(a)] - WEIGHT[stateOf(b)] || ageMs(b) - ageMs(a) || a.q - b.q,
  )
}
