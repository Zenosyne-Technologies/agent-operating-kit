import { expect, test } from 'claude-code/testing'

import { MARVIN_COMPACT_INSTRUCTIONS, compactInstructions, registerHarness } from './harness'

type Input = { trigger: string; agentId?: string; instructions?: string; messages: readonly unknown[] }
type Handler = (host: unknown, e: Input, next: (e: Input) => Promise<unknown>) => Promise<unknown>

const CORE = '# Marvin — kit core rules\n'

/** A minimal host: the kit core exists (or not) at the session root; `rootThrows` makes reading it fail. */
const host = (repo: string, has: boolean, rootThrows = false) => ({
  session: {
    root: async () => {
      if (rootThrows) throw new Error('boom')
      return repo
    },
    cwd: async () => {
      if (rootThrows) throw new Error('boom')
      return repo
    },
  },
  fs: {
    exists: async (p: string) => has && p === `${repo}/.marvin/CLAUDE.marvin.md`,
    stat: async (p: string) => ({ kind: 'file', size: CORE.length, mtimeMs: 1, isLink: false, realPath: p }),
    read: async () => CORE,
  },
  ui: { log: () => undefined },
})

const handler = (): Handler => {
  let h: Handler | undefined
  registerHarness(((event: string, fn: Handler) => {
    if (event === 'session.compact') h = fn
    return { catch: () => undefined }
  }) as never)
  if (h === undefined) throw new Error('no session.compact hook registered')
  return h
}

/** Runs the hook; returns what `next` received (null: it was not called) and what the hook returned. */
const run = async (h: Handler, $: unknown, e: Input) => {
  const got: { seen: Input | null; calls: number } = { seen: null, calls: 0 }
  const answer = { messages: e.messages, tokensBefore: 5 }
  const result = await h($, e, async (x: Input) => {
    got.seen = x
    got.calls++
    return answer
  })
  expect(result).toBe(answer)
  expect(got.calls).toBe(1)
  return got.seen
}

const MSGS = [{ role: 'user', text: 'hi' }]

test('harness: a Marvin project main loop — the Marvin state instructions go to the summarizer', async () => {
  const e: Input = { trigger: 'auto', messages: MSGS }
  const seen = await run(handler(), host('/repo/h1', true), e)
  expect(seen?.instructions).toBe(compactInstructions(undefined))
  expect(seen?.instructions).toBe(MARVIN_COMPACT_INSTRUCTIONS)
  expect(seen?.trigger).toBe('auto')
  expect(seen?.messages).toBe(MSGS)
})

test('harness: the user\'s /compact text comes first, the Marvin state after', async () => {
  const e: Input = { trigger: 'manual', instructions: 'keep the plan', messages: MSGS }
  const seen = await run(handler(), host('/repo/h2', true), e)
  expect(seen?.instructions?.startsWith('keep the plan')).toBe(true)
  expect(seen?.instructions).toContain('Marvin state')
  expect(seen?.instructions).toBe(`keep the plan\n\n${MARVIN_COMPACT_INSTRUCTIONS}`)
  expect(seen?.messages).toBe(MSGS)
})

test('harness: the instructions name the kit core, the update formats and the state list', () => {
  for (const s of ['.marvin/CLAUDE.marvin.md', '.marvin/agents/user-updates.md', 'Marvin state', 'Next']) {
    expect(MARVIN_COMPACT_INSTRUCTIONS).toContain(s)
  }
  expect(MARVIN_COMPACT_INSTRUCTIONS).not.toContain('{{')
})

test('harness: open consents and decisions are carried as still awaiting the user, never as granted', () => {
  expect(MARVIN_COMPACT_INSTRUCTIONS).toContain("the consents and architect decisions still awaiting the user's answer — not granted;")
  expect(MARVIN_COMPACT_INSTRUCTIONS).not.toContain('pending consents')
})

test('harness: precompute gets the instructions too', async () => {
  const e: Input = { trigger: 'precompute', messages: MSGS }
  const seen = await run(handler(), host('/repo/h3', true), e)
  expect(seen?.instructions).toBe(MARVIN_COMPACT_INSTRUCTIONS)
  expect(seen?.trigger).toBe('precompute')
})

test('harness: a sub-agent\'s compaction passes unchanged', async () => {
  const e: Input = { trigger: 'auto', agentId: 'a1', instructions: 'x', messages: MSGS }
  expect(await run(handler(), host('/repo/h4', true), e)).toBe(e)
})

test('harness: outside a Marvin project the event passes unchanged', async () => {
  const e: Input = { trigger: 'manual', instructions: 'x', messages: MSGS }
  expect(await run(handler(), host('/repo/h5', false), e)).toBe(e)
})

test('harness: a kit core that cannot be read passes unchanged', async () => {
  const e: Input = { trigger: 'auto', messages: MSGS }
  expect(await run(handler(), host('/repo/h6', true, true), e)).toBe(e)
})

test('harness: readKitCore throwing passes unchanged', async () => {
  const e: Input = { trigger: 'auto', messages: MSGS }
  const bad = { ...host('/repo/h7', true), fs: { ...host('/repo/h7', true).fs, exists: async () => { throw new Error('EIO') } } }
  expect(await run(handler(), bad, e)).toBe(e)
})

test('harness: a rejection from next propagates and next is called once', async () => {
  const h = handler()
  let calls = 0
  const e: Input = { trigger: 'auto', messages: MSGS }
  await expect(
    h(host('/repo/h8', true), e, async () => {
      calls++
      throw new Error('summarizer failed')
    }),
  ).rejects.toThrow('summarizer failed')
  expect(calls).toBe(1)
})
