import { expect, test } from 'claude-code/testing'

import { register } from './register'

test('the hooks module registers the question tools, the pane and the band', () => {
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
    { tool: 'mcp__marvin__questions_adopt' },
    { tool: ['Write', 'Edit', 'MultiEdit', 'Bash'] },
  ])
  expect(hooked.filter(h => h.event === 'ui.render').map(h => h.matcher)).toEqual([
    { component: 'Pane', requestId: 'marvin-questions' },
    { component: 'AbovePrompt' },
    { component: 'AbovePromptList' },
  ])
  expect(hooked.filter(h => h.event === 'command.run').map(h => h.matcher)).toEqual([{ command: 'marvin-questions' }])
  expect(hooked.filter(h => h.event === 'turn.complete')).toHaveLength(1)
  // The doorbell's arrival starts a pickup of the answers this session is due.
  expect(hooked.filter(h => h.event === 'session.receive')).toHaveLength(1)
  expect(hooked.filter(h => h.event === 'session.compact')).toHaveLength(1)
})

test('register: five question tools are registered', () => {
  const tools: unknown[] = []
  const on = (event: unknown, matcher: unknown) => {
    if (event === 'tool.call') tools.push((matcher as { tool: unknown }).tool)
    return { catch: () => undefined }
  }
  register(on as never, {})
  expect(tools.filter(t => typeof t === 'string' && t.startsWith('mcp__marvin__questions_'))).toHaveLength(5)
})
