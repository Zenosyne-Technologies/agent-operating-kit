import { expect, test } from 'claude-code/testing'

import { register } from './register'

test('the hooks module registers the question tools and serves each one', () => {
  const hooked: { event: unknown; matcher: unknown }[] = []
  const on = (event: unknown, matcher: unknown) => {
    hooked.push({ event, matcher: typeof matcher === 'function' ? undefined : matcher })
    return { catch: () => undefined }
  }
  register(on as never, {})

  expect(hooked.filter(h => h.event === 'session.start')).toHaveLength(1)
  expect(hooked.filter(h => h.event === 'tool.call').map(h => h.matcher)).toEqual([
    { tool: 'mcp__marvin__questions_open' },
    { tool: 'mcp__marvin__questions_get' },
    { tool: 'mcp__marvin__questions_list' },
    { tool: 'mcp__marvin__questions_resolve' },
    { tool: ['Write', 'Edit', 'MultiEdit', 'Bash'] },
  ])
})
