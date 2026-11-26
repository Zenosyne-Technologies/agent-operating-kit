import { expect, test } from 'claude-code/testing'

import { register } from './register'

test('the hooks module loads and registers no hook yet', async ($, on) => {
  const registered: unknown[][] = []
  register((...args: unknown[]) => void registered.push(args), {})
  expect(registered).toEqual([])

  on('session.start', (_, e) => ({ cwd: e.cwd }))
  const started = await $.session.start({
    cwd: '/',
    surface: 'terminal',
    isInteractive: true,
  })
  expect(started).toBeDefined()
})
