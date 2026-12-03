import { expect, test } from 'claude-code/testing'

import { BAND_ORDER, COSTUMES, GATE_OF, MARKER_MODES, MOTIONS, PERSONAS, RUNGS, STEP_TEXT, SUB_PANE_TITLE, VERDICTS } from './contract'

// The 15 agents/*.md `name:` values. A test cannot list the plugin folder, so the list is written out here and
// `validate-kit.sh` `progress-contract` asserts contract.ts's PERSONAS equals the agents/*.md name set itself.
const NAMES = [
  'codex', 'developer', 'developer-micro', 'developer-small', 'documenter', 'escalation-frontier', 'escalation-high',
  'escalation-max', 'escalation-small-xhigh', 'escalation-xhigh', 'ponytail', 'researcher', 'validator-completion',
  'validator-security', 'validator-visual',
]

test('contract: personas', () => {
  expect([...PERSONAS].sort()).toEqual(NAMES.map((n) => `marvin:${n}`).sort())
  expect([...RUNGS]).toEqual(['small-xhigh', 'high', 'xhigh', 'max', 'frontier'])
})

test('contract: gate map', () => {
  expect(Object.keys(GATE_OF).sort()).toEqual([...PERSONAS].sort())
  for (const p of PERSONAS) {
    const n = p.slice('marvin:'.length)
    const want =
      n.startsWith('developer') || n.startsWith('escalation-') ? 'build'
      : n === 'validator-completion' ? 'validate-completion'
      : n === 'validator-security' ? 'validate-security'
      : n === 'validator-visual' ? 'validate-visual'
      : n === 'documenter' ? 'document'
      : null
    expect(GATE_OF[p]).toBe(want)
  }
})

test('contract: verdict values', () => {
  expect(Object.keys(VERDICTS).sort()).toEqual(['marvin:validator-completion', 'marvin:validator-security', 'marvin:validator-visual'])
  for (const [p, v] of Object.entries(VERDICTS)) {
    expect(PERSONAS).toContain(p)
    expect([...v]).toEqual(p === 'marvin:validator-visual' ? ['PASS', 'NOTES'] : ['PASS', 'FAIL'])
  }
})

test('contract: vocabularies and band order', () => {
  expect(COSTUMES.length).toBe(14)
  expect(MOTIONS.length).toBe(11)
  expect(BAND_ORDER).toEqual({ progress: 'first', questions: 'last' })
})

test('contract: step text clean', () => {
  expect(STEP_TEXT).not.toMatch(/\b(TRACKER|INFORMATION|WORKTREE|SURFACES|GUARDRAILS|UNRELATED|VERDICT):/)
  expect(STEP_TEXT).not.toContain('.marvin/runs/')
  expect(STEP_TEXT).toContain('mcp__marvin-progress__step')
})

test('contract: marker modes and sub pane title', () => {
  expect([...MARKER_MODES]).toEqual(['fleet', 'sub'])
  expect(SUB_PANE_TITLE).toBe('Sub-sessions')
})
