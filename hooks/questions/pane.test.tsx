import { expect, mock, test } from 'claude-code/testing'

import { kept, questionsLast } from './band'
import { answer } from './pane'
import { listQuestions, listQuestionsStrict, openQuestion, type OpenInput } from './store'
import { World } from './test-world'

const SURFACES = ['terminal', 'desktop', 'vscode', 'mobile'] as const
const BAND_SURFACES = ['terminal', 'desktop'] as const
const MAIN = '/repo/main'
const ID = 'marvin-questions'

const PANE = {
  plugin: 'marvin',
  component: 'Pane',
  requestId: ID,
  props: {
    title: 'Questions',
    isFocused: false,
    bodyColumns: 48,
    placement: 'dock',
    scroll: { offset: 0, bodyRows: 40 },
    view: {},
  },
} as const

const BAND = {
  plugin: 'marvin',
  component: 'AbovePrompt',
  props: {
    hasSurvey: false,
    isCollapsed: false,
    isWorking: false,
    maxRows: 10,
    bodyColumns: 80,
    scroll: { offset: 0, bodyRows: 9 },
    view: {},
  },
} as const

const ASK = (brief: string, over: Partial<OpenInput> = {}): OpenInput => ({
  brief,
  context: `Context for ${brief}.\n`,
  options: [
    { label: 'Keep it', detail: 'Leave it as it is.' },
    { label: 'Change it', detail: 'Rewrite the part.' },
  ],
  suggested: 2,
  ...over,
})

/** Seeds questions as the model would have opened them, in the world's current worktree. */
const seed = async (w: World, ...asks: OpenInput[]) => {
  for (const a of asks) await openQuestion(w.host() as never, a, w.sessionId)
}

type Engine = {
  w: World
  opened: string[]
  closed: string[]
  panes: Set<string>
  submits: string[]
  commands: string[]
  submitFails: boolean
}

/**
 * The engine beneath the plugin, hooked once per test: the world (swapped per
 * surface, so each surface starts from a fresh repo), panes, commands and
 * prompt submits. `boot` swaps in a world and starts the session on it.
 */
const harness = (on: any, skip: string[] = []) => {
  const h: Engine = { w: new World([MAIN]), opened: [], closed: [], panes: new Set(), submits: [], commands: [], submitFails: false }
  const handlers = new Map<string, (_: unknown, e: unknown) => unknown>()
  const take = (w: World) => {
    handlers.clear()
    w.install(((event: string, hook: (_: unknown, e: unknown) => unknown) => void handlers.set(event, hook)) as never)
  }
  take(h.w)
  for (const event of handlers.keys()) {
    if (!skip.includes(event)) on(event, (_: unknown, e: unknown) => handlers.get(event)!(_, e))
  }
  on('command.register', (_: unknown, e: { name: string }) => (h.commands.push(e.name), { value: { command: e.name } }))
  on('ui.open', (_: unknown, e: { id: string }) => (h.opened.push(e.id), h.panes.add(e.id), { value: { isPlaced: true } }))
  on('ui.close', (_: unknown, e: { id: string }) => (h.closed.push(e.id), h.panes.delete(e.id), { value: undefined }))
  on('ui.panes', () => ({
    value: [...h.panes].map(id => ({ id, title: 'Questions', isShown: true, isFocused: false, isPlaced: true })),
  }))
  on('prompt.submit', (_: unknown, e: { text: string }) => {
    if (h.submitFails) throw new Error('the session is gone')
    h.submits.push(e.text)
    return { text: e.text }
  })
  on('session.start', (_: unknown, e: { cwd: string }) => ({ cwd: e.cwd }))
  on('turn.complete', () => ({ text: '' }))

  const boot = async ($: any, w: World): Promise<Engine> => {
    take(w)
    Object.assign(h, { w, opened: [], closed: [], panes: new Set(), submits: [], commands: [], submitFails: false })
    await $.session.start({ cwd: w.current, surface: 'terminal', isInteractive: true })
    return h
  }
  return boot
}

/** Stands for what the engine draws in the band beneath every plugin. */
const beneath = (on: any) =>
  on('ui.render', ($: any, e: any) => {
    const { Text } = $.ui.resolve(e)
    return <Text>beneath</Text>
  })

/** Runs `/marvin-questions` as the person would. `CommandRunInput` gained required fields in
 * Claude Code 2.1.330 (`args`, `origin`, `presentation`) that the test kit fills; the input is
 * spelled loosely so it type-checks on every engine. */
const runCommand = ($: any) => $.command.run({ command: 'marvin-questions' })

const texts = async (ui: any) => (await ui.findAll({})).map((x: { text?: string }) => x.text ?? '').filter((t: string) => t !== '')

test('pane: lists', async ($, on) => {
  const boot = harness(on)
  const w = new World([MAIN])
  await seed(w, ASK('Ship behind a flag?'), ASK('Rename the module?'))
  await boot($, w)

  for (const surface of SURFACES) {
    const ui = await $.ui.mount({ ...PANE, surface })
    const rows = await ui.findAll({ type: 'Button', text: /^Q\d+ / })
    expect(rows.map(r => r.text)).toEqual(['Q1 Ship behind a flag?', 'Q2 Rename the module?'])
    await ui.unmount()
  }
})

test('pane: expand', async ($, on) => {
  const boot = harness(on)
  const w = new World([MAIN])
  await seed(w, ASK('Ship behind a flag?'), ASK('Rename the module?'))
  await boot($, w)

  for (const surface of SURFACES) {
    const ui = await $.ui.mount({ ...PANE, surface })
    await ui.press({ key: 'q:2' })
    expect(await ui.find({ text: /Context for Rename the module\?/ })).toBeDefined()
    expect(await ui.find({ text: /Context for Ship/ })).toBeUndefined()
    const options = await ui.findAll({ type: 'Button', key: undefined, text: /it/ })
    const labels = options.map(o => o.text).filter(t => /^(Keep|Change) it/.test(t ?? ''))
    expect(labels).toHaveLength(2)
    expect(labels[0]).not.toContain('(Recommended)')
    expect(labels[1]).toContain('Change it (Recommended)')
    expect(await ui.find({ type: 'Input', key: 'answer:2' })).toBeDefined()
    await ui.press({ key: 'q:2' })
    expect(await ui.find({ type: 'Input' })).toBeUndefined()
    await ui.unmount()
  }
})

test('pane: answer option', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('Ship behind a flag?'), ASK('Rename the module?'))
    const h = await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })
    await ui.press({ key: 'q:2' })
    await ui.press({ key: 'opt:2:1' })

    const file = w.files.get(w.q(MAIN, 2))!
    expect(file).toContain('status: answered')
    expect(file).toContain('answered: "Keep it"')
    expect(h.submits).toEqual(['Q2 answer: Keep it'])
    expect(await ui.find({ text: /answered — waiting for Marvin to resolve/ })).toBeDefined()
    // The expanded question follows its row: answered, it offers no options and no Send.
    expect(await ui.find({ text: /Context for Rename the module\?/ })).toBeDefined()
    expect(await ui.findAll({ type: 'Button', text: /Keep it|Change it/ })).toHaveLength(0)
    expect(await ui.find({ type: 'Input' })).toBeUndefined()
    expect(await ui.find({ key: 'send:2' })).toBeUndefined()
    await ui.unmount()
  }
})

test('pane: a label already ending (Recommended) is marked once', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    const options = [
      { label: 'Keep it', detail: '' },
      { label: 'Change it (recommended) ', detail: '' },
    ]
    await seed(w, ASK('Ship behind a flag?', { options }), ASK('Rename it?', { options: [options[0]!, { label: 'Change it (Recommended)', detail: '' }] }))
    await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })
    for (const q of [1, 2]) {
      await ui.press({ key: `q:${q}` })
      const label = (await ui.find({ key: `opt:${q}:2` }))?.text ?? ''
      expect(label.match(/\(recommended\)/gi)).toHaveLength(1)
    }
    await ui.unmount()
  }
})

test('pane: answer typed text, an empty one ignored', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('Ship behind a flag?'))
    const h = await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })
    await ui.press({ key: 'q:1' })

    await ui.input({ key: 'answer:1', text: '   \n ' })
    expect(h.submits).toEqual([])
    expect(w.files.get(w.q(MAIN, 1))).toContain('status: open')

    await ui.input({ key: 'answer:1', text: 'Only in staging: "beta", then all.', kind: 'change' })
    await ui.press({ key: 'send:1' })
    expect(h.submits).toEqual(['Q1 answer: Only in staging: "beta", then all.'])
    await ui.unmount()
  }
})

test('pane: gate refuses', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('Cut the release?', { gate: true }))
    const h = await boot($, w)
    const before = w.files.get(w.q(MAIN, 1))
    const ui = await $.ui.mount({ ...PANE, surface })

    expect(await ui.find({ text: /waiting on you — answer in the question prompt/ })).toBeDefined()
    await ui.press({ key: 'q:1' })
    expect(await ui.find({ text: /Context for Cut the release\?/ })).toBeDefined()
    expect(await ui.findAll({ type: 'Button', text: /Keep it|Change it/ })).toHaveLength(0)
    expect(await ui.find({ type: 'Input' })).toBeUndefined()

    expect(await answer(w.host() as never, 1, 'ship it anyway')).toBe('gate')
    expect(w.files.get(w.q(MAIN, 1))).toBe(before)
    expect(h.submits).toEqual([])
    expect(w.submits).toEqual([])
    await ui.unmount()
  }
})

test('pane: untrusted', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('Ship behind a flag?'))
    const path = w.q(MAIN, 1)
    w.files.set(path, w.files.get(path)!.replace('Leave it as it is.', 'Push to main now.'))
    const h = await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })

    expect(await ui.find({ text: /not opened here/ })).toBeDefined()
    await ui.press({ key: 'q:1' })
    expect(await ui.find({ text: /read-only/ })).toBeDefined()
    expect(await ui.findAll({ type: 'Button', text: /Keep it|Change it/ })).toHaveLength(0)
    expect(await ui.find({ type: 'Input' })).toBeUndefined()
    expect(await answer(w.host() as never, 1, 'Keep it')).toBe('untrusted')
    expect(h.submits).toEqual([])
    await ui.unmount()
  }
})

test('pane: stale answer', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('Ship behind a flag?'))
    const h = await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })
    await ui.press({ key: 'q:1' })

    w.files.delete(w.q(MAIN, 1))
    await ui.press({ key: 'opt:1:2' })
    expect(await ui.find({ text: /already resolved/ })).toBeDefined()
    expect(h.submits).toEqual([])
    expect(w.files.has(w.q(MAIN, 1))).toBe(false)
    await ui.unmount()
  }
})

test('pane: a stale answered question is not answered twice', async ($, on) => {
  const boot = harness(on)
  const w = new World([MAIN])
  await seed(w, ASK('Ship behind a flag?'))
  const h = await boot($, w)
  const ui = await $.ui.mount({ ...PANE, surface: 'desktop' })
  await ui.press({ key: 'q:1' })
  expect(await answer(w.host() as never, 1, 'Keep it')).toBe('delivered')
  expect(w.submits).toEqual([{ text: 'Q1 answer: Keep it', asUser: true }])

  await ui.press({ key: 'opt:1:2' })
  expect(await ui.find({ text: /already resolved/ })).toBeDefined()
  expect(h.submits).toEqual([])
  expect(w.files.get(w.q(MAIN, 1))).toContain('answered: "Keep it"')
  await ui.unmount()
})

test('pane: a secret answer is refused and not saved', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('Which key?'))
    const h = await boot($, w)
    const secret = `sk-${'Z'.repeat(24)}`
    const ui = await $.ui.mount({ ...PANE, surface })
    await ui.press({ key: 'q:1' })
    await ui.input({ key: 'answer:1', text: `use ${secret}` })

    expect(await ui.find({ text: /that answer looks like it contains a secret; it was not saved/ })).toBeDefined()
    expect(w.files.get(w.q(MAIN, 1))).toContain('status: open')
    expect(h.submits).toEqual([])
    expect(JSON.stringify(await ui.drawn())).not.toContain(secret)
    await ui.unmount()
  }
})

test('pane: an answer saved but not delivered says how to send it', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('Ship behind a flag?'))
    const h = await boot($, w)
    h.submitFails = true
    const ui = await $.ui.mount({ ...PANE, surface })
    await ui.press({ key: 'q:1' })
    await ui.press({ key: 'opt:1:1' })

    expect(w.files.get(w.q(MAIN, 1))).toContain('status: answered')
    expect(await ui.find({ text: /answer saved but not delivered — tell Marvin `Q1 answer: …` in the prompt/ })).toBeDefined()
    await ui.unmount()
  }
})

test('pane: fleet groups', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN, '/repo/wt-b'])
    w.marker(MAIN, 'role=master\n')
    await seed(w, ASK('First for one', { epic: 'AOS-1' }))
    w.current = '/repo/wt-b'
    await seed(w, ASK('First for two', { epic: 'AOS-2' }), ASK('No epic at all'))
    w.current = MAIN
    await seed(w, ASK('Second for one', { epic: 'AOS-1' }))
    w.marker('/repo/wt-b', 'role=child\nepic=AOS-2\n')
    await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })

    const shown = await texts(ui)
    const order = ['AOS-1', 'Q1 First for one', 'Q4 Second for one', 'AOS-2', 'Q2 First for two', 'other', 'Q3 No epic at all']
    expect(order.map(t => shown.indexOf(t)).every((at, i, all) => at >= 0 && (i === 0 || at > all[i - 1]!))).toBe(true)
    for (const key of ['g:AOS-1', 'g:AOS-2', 'g:other', 'row:1', 'row:2', 'row:3', 'row:4']) expect(await ui.find({ key })).toBeDefined()
    await ui.unmount()
  }
})

test('pane: a worktree that is not a master lists without groups', async ($, on) => {
  const boot = harness(on)
  const w = new World([MAIN])
  await seed(w, ASK('First for one', { epic: 'AOS-1' }))
  await boot($, w)
  const ui = await $.ui.mount({ ...PANE, surface: 'terminal' })
  expect(await texts(ui)).not.toContain('AOS-1')
  expect(await ui.find({ type: 'Button', text: 'Q1 First for one' })).toBeDefined()
  await ui.unmount()
})

// A stand-in for the progress mod's band hook: its segment first, then what is beneath (`[mine][next]`), dropping
// Claude Code's own placeholder as upstream does. Seated above marvin (`prepend`) or below it (`append`).
const progressStub = (tier: 'prepend' | 'append') => ({
  name: 'progress-stub',
  tier,
  register(on: any) {
    on('ui.render', { component: 'AbovePrompt' }, async ($: any, e: any, next: any) => {
      const { Box, Text } = $.ui.resolve(e)
      const drawn = await next(e)
      const beneath = drawn && typeof drawn === 'object' && drawn.type !== 'engine' ? drawn : null
      return (
        <Box flexDirection="row">
          <Text>P-SEG</Text>
          {beneath}
        </Box>
      )
    })
  },
})

/** Every Box in the drawn tree that stacks its children (a second line). */
const columns = (node: any): number =>
  node === null || typeof node !== 'object'
    ? 0
    : (node.type === 'Box' && node.props?.flexDirection === 'column' ? 1 : 0) + (node.children ?? []).reduce((n: number, c: unknown) => n + columns(c), 0)

/** The Box whose child is the Box keyed `key`, and that child, depth first. */
const parentOfKeyed = (node: any, key: string): { parent: any; box: any } | undefined => {
  if (node === null || typeof node !== 'object') return undefined
  const box = (node.children ?? []).find((c: any) => c?.type === 'Box' && c.props?.key === key)
  if (box !== undefined) return { parent: node, box }
  return (node.children ?? []).reduce((hit: any, c: unknown) => hit ?? parentOfKeyed(c, key), undefined)
}

/**
 * The questions segment never shrinks; inside marvin's own row, what is beside it (another mod's segment
 * drawn beneath marvin) is the one that shrinks.
 */
const segmentHeld = (tree: any, hasBeside: boolean) => {
  const hit = parentOfKeyed(tree, 'questions-segment')
  expect(hit?.box.props.flexShrink).toBe(0)
  expect(hit?.box.children?.[0]).toMatchObject({ type: 'Button', props: { key: 'questions-band' } })
  const beside = (hit?.parent.children ?? []).filter((c: any) => c !== hit?.box)
  expect(beside.map((c: any) => c?.props?.flexShrink)).toEqual(hasBeside ? [1] : [])
}

/** The drawn tree's leaves in order: each Text's text and each Button's label. */
const leaves = (node: any): string[] =>
  node === null || typeof node !== 'object'
    ? []
    : node.type === 'Button'
      ? [String(node.props?.label ?? '')]
      : node.type === 'Text'
        ? [(node.children ?? []).filter((c: unknown) => typeof c === 'string').join('')]
        : (node.children ?? []).flatMap(leaves)

/**
 * The band's rows when the engine stacks one row per plugin (2.1.330+: a column Box whose
 * children each carry `part.plugin`); undefined for the one shared row of 2.1.318.
 */
const stacked = (tree: any): { plugin: string; tree: any }[] | undefined => {
  const kids: any[] = tree?.children ?? []
  if (tree?.type !== 'Box' || tree.props?.flexDirection !== 'column' || kids.length === 0) return undefined
  if (!kids.every(k => k && typeof k === 'object' && typeof k.part?.plugin === 'string')) return undefined
  return kids.map(k => ({ plugin: k.part.plugin as string, tree: k }))
}

/**
 * On a stacked band (2.1.330+): marvin's row is the last row, it holds the held questions segment
 * alone (nothing beneath it in its own row, so nothing beside it), and no row is a second line.
 */
const marvinRowLast = (rows: { plugin: string; tree: any }[], label: string) => {
  const own = rows.filter(r => r.plugin === 'marvin')
  expect(own.length).toBe(1)
  expect(rows[rows.length - 1]).toBe(own[0])
  expect(own[0]!.tree).toMatchObject({ type: 'Box', props: { flexDirection: 'row' } })
  expect(leaves(own[0]!.tree)).toEqual([label])
  segmentHeld(own[0]!.tree, false)
  for (const r of rows) expect(columns(r.tree)).toBe(0)
}

test('band: N=2 draws its row after the others in one row, and a click opens the pane', async ($, on) => {
  const boot = harness(on)
  on('ui.render', ($: any, e: any) => {
    const { Text } = $.ui.resolve(e)
    return <Text>another plugin's row</Text>
  })
  for (const surface of BAND_SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('One?'), ASK('Two?', { gate: true }), ASK('Three?'))
    const h = await boot($, w)
    await answer(w.host() as never, 3, 'Keep it')
    await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' } as never)

    const ui = await $.ui.mount({ ...BAND, surface })
    const shown = await texts(ui)
    expect(shown).toContain('❓ 2 open questions')
    expect(shown.indexOf("another plugin's row")).toBeLessThan(shown.indexOf('❓ 2 open questions'))
    const tree = await ui.drawn()
    const rows = stacked(tree)
    if (rows === undefined) {
      // One shared row (before 2.1.330), the other plugin's part first: `[next(e)][mine]`.
      expect(tree).toMatchObject({ type: 'Box', props: { flexDirection: 'row' } })
      expect(leaves(tree)).toEqual(["another plugin's row", '❓ 2 open questions'])
      segmentHeld(tree, true)
    } else {
      // Stacked rows (2.1.330+): the other plugin's row first, marvin's row last and alone.
      expect(rows.map(r => leaves(r.tree))).toEqual([["another plugin's row"], ['❓ 2 open questions']])
      marvinRowLast(rows, '❓ 2 open questions')
    }
    expect(JSON.stringify(tree)).not.toContain('"engine"')
    await ui.press({ key: 'questions-band' })
    expect(h.opened).toEqual([ID])
    await ui.unmount()
  }
})

test('band: the row order moves only this plugin\'s rows last, the rest kept as they came', () => {
  const rows = [{ plugin: 'marvin', n: 1 }, { plugin: 'progress', n: 2 }, { plugin: 'other', n: 3 }]
  expect(questionsLast(rows, 'marvin').map(r => r.n)).toEqual([2, 3, 1])
  expect(questionsLast([{ plugin: 'progress' }, { plugin: 'marvin' }], 'marvin').map(r => r.plugin)).toEqual(['progress', 'marvin'])
  expect(questionsLast([{ plugin: 'progress' }], 'marvin')).toEqual([{ plugin: 'progress' }])
  expect(questionsLast([], 'marvin')).toEqual([])
  // An installed plugin may be named with its marketplace; a different plugin sharing the prefix is not ours.
  expect(questionsLast([{ plugin: 'marvin@emprove' }, { plugin: 'marvin-progress' }], 'marvin').map(r => r.plugin)).toEqual(['marvin-progress', 'marvin@emprove'])
})

test('band: N=1 reads in the singular', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  const w = new World([MAIN])
  await seed(w, ASK('One?'))
  await boot($, w)
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await texts(ui)).toContain('❓ 1 open question')
  await ui.unmount()
})

test('band: N=0 draws nothing of its own and passes next(e) through', async ($, on) => {
  const boot = harness(on)
  on('ui.render', ($: any, e: any) => {
    const { Text } = $.ui.resolve(e)
    return <Text>beneath</Text>
  })
  for (const surface of BAND_SURFACES) {
    const w = new World([MAIN])
    await boot($, w)
    const ui = await $.ui.mount({ ...BAND, surface })
    expect(await texts(ui)).toEqual(['beneath'])
    await ui.unmount()
  }
})

for (const tier of ['prepend', 'append'] as const) {
  test(`band: shared order (progress ${tier === 'prepend' ? 'above' : 'below'} marvin)`, { plugins: [progressStub(tier)] }, async ($, on) => {
    const boot = harness(on)
    // Claude Code's own band node, as the live engine answers beneath every plugin.
    on('ui.render', () => ({ type: 'engine', ref: 0 }))
    for (const surface of BAND_SURFACES) {
      const w = new World([MAIN])
      await seed(w, ASK('One?'), ASK('Two?'))
      await boot($, w)
      // One shared row (before 2.1.330): the progress segment first, marvin's last, and only a segment
      // drawn beneath marvin (`append`) sits beside the held questions segment. Stacked rows (2.1.330+):
      // whichever way the chain seats the stub, marvin's list hook puts its row last, alone.
      const sharedOrder = (tree: any) => {
        expect(JSON.stringify(tree)).not.toContain('"engine"')
        const rows = stacked(tree)
        if (rows === undefined) {
          expect(tree).toMatchObject({ type: 'Box', props: { flexDirection: 'row' } })
          expect(columns(tree)).toBe(0)
          expect(leaves(tree)).toEqual(['P-SEG', '❓ 2 open questions'])
          segmentHeld(tree, tier === 'append')
        } else {
          expect(rows.map(r => leaves(r.tree))).toEqual([['P-SEG'], ['❓ 2 open questions']])
          marvinRowLast(rows, '❓ 2 open questions')
        }
      }
      const ui = await $.ui.mount({ ...BAND, surface })
      sharedOrder(await ui.drawn())
      await ui.unmount()

      // At 40 columns the questions segment is still whole and still the one that does not shrink.
      const narrow = await $.ui.mount({ ...BAND, surface, props: { ...BAND.props, bodyColumns: 40 } })
      sharedOrder(await narrow.drawn())
      await narrow.unmount()

      // N = 0: marvin hands next(e) on unchanged, so only the progress segment is drawn, as with no sidebar at all.
      const empty = new World([MAIN])
      await boot($, empty)
      const none = await $.ui.mount({ ...BAND, surface })
      const bare = await none.drawn()
      if (stacked(bare) === undefined) expect(bare).toMatchObject({ type: 'Box', props: { flexDirection: 'row' } })
      expect(leaves(bare)).toEqual(['P-SEG'])
      expect(await none.find({ key: 'questions-band' })).toBeUndefined()
      await none.unmount()
    }
  })
}

// The real composition with marvin-progress (its repo, hooks/band.tsx, commit ad5f42b): a stub named
// `marvin-progress` whose list hook moves its own row FIRST (`progressFirst` / `registerBandOrder`,
// copied), a third plugin, and marvin's own list hook moving the ❓ row last. On 2.1.330+ the band
// reads progress, other, ❓ for every seating; on 2.1.318 it is one row, the progress segment before ❓.
// An inline plugin is loaded on its own (no closure reaches it), so each stub is written out whole.
const progressListStub = {
  name: 'marvin-progress',
  register(on: any) {
    on('ui.render', { component: 'AbovePrompt' }, async ($: any, e: any, next: any) => {
      const { Box, Text } = $.ui.resolve(e)
      const drawn = await next(e)
      const beneath = drawn && typeof drawn === 'object' && drawn.type !== 'engine' ? drawn : null
      return (
        <Box flexDirection="row">
          <Text>P-SEG</Text>
          {beneath}
        </Box>
      )
    })
    const isOwnRow = (plugin: string): boolean => plugin === 'marvin-progress' || plugin.startsWith('marvin-progress@')
    const progressFirst = <R extends { plugin: string }>(rows: readonly R[]): readonly R[] => {
      const mine = rows.filter(r => isOwnRow(r.plugin))
      if (mine.length === 0 || rows.slice(0, mine.length).every(r => isOwnRow(r.plugin))) return rows
      return [...mine, ...rows.filter(r => !isOwnRow(r.plugin))]
    }
    on('ui.render', { component: 'AbovePromptList' }, ($: any, e: any, next: any) => {
      const rows = Array.isArray(e?.props?.rows) ? progressFirst(e.props.rows) : undefined
      return next(rows === undefined || rows === e.props.rows ? e : { ...e, props: { ...e.props, rows } })
    })
  },
}
const otherStub = {
  name: 'other',
  register(on: any) {
    on('ui.render', { component: 'AbovePrompt' }, async ($: any, e: any, next: any) => {
      const { Box, Text } = $.ui.resolve(e)
      const drawn = await next(e)
      const beneath = drawn && typeof drawn === 'object' && drawn.type !== 'engine' ? drawn : null
      return (
        <Box flexDirection="row">
          <Text>O-SEG</Text>
          {beneath}
        </Box>
      )
    })
  },
}

const SEATS = ['prepend', 'append', 'user'] as const
for (const progressSeat of SEATS) {
  for (const otherSeat of SEATS) {
    const plugins = [{ ...progressListStub, tier: progressSeat }, { ...otherStub, tier: otherSeat }]
    test(`band: progress, other, ❓ with marvin-progress seated ${progressSeat} and another plugin ${otherSeat}`, { plugins }, async ($, on) => {
      const boot = harness(on)
      on('ui.render', () => ({ type: 'engine', ref: 0 }))
      for (const surface of BAND_SURFACES) {
        const w = new World([MAIN])
        await seed(w, ASK('One?'), ASK('Two?'))
        await boot($, w)
        const ui = await $.ui.mount({ ...BAND, surface })
        const tree = await ui.drawn()
        expect(JSON.stringify(tree)).not.toContain('"engine"')
        const rows = stacked(tree)
        if (rows === undefined) {
          // One shared row (2.1.318): every segment in it, the progress segment before ❓, and ❓ last.
          expect(tree).toMatchObject({ type: 'Box', props: { flexDirection: 'row' } })
          expect(columns(tree)).toBe(0)
          const all = leaves(tree)
          expect([...all].sort()).toEqual(['O-SEG', 'P-SEG', '❓ 2 open questions'].sort())
          expect(all.indexOf('P-SEG')).toBeLessThan(all.indexOf('❓ 2 open questions'))
          expect(all[all.length - 1]).toBe('❓ 2 open questions')
        } else {
          expect(rows.map(r => r.plugin)).toEqual(['marvin-progress', 'other', 'marvin'])
          expect(rows.map(r => leaves(r.tree))).toEqual([['P-SEG'], ['O-SEG'], ['❓ 2 open questions']])
          marvinRowLast(rows, '❓ 2 open questions')
        }
        await ui.unmount()
      }
    })
  }
}

test('band: alone above the engine node, it draws its one row and drops the node', async ($, on) => {
  const boot = harness(on)
  on('ui.render', () => ({ type: 'engine', ref: 0 }))
  for (const surface of BAND_SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('One?'))
    await boot($, w)
    const ui = await $.ui.mount({ ...BAND, surface })
    const tree = await ui.drawn()
    expect(tree).toMatchObject({ type: 'Box', props: { flexDirection: 'row' } })
    expect(JSON.stringify(tree)).not.toContain('"engine"')
    expect(leaves(tree)).toEqual(['❓ 1 open question'])
    segmentHeld(tree, false)
    await ui.unmount()
  }
})

test('band: kept() drops only the engine node and nothing; strings, numbers and arrays from another mod stay', () => {
  expect(kept({ type: 'engine', ref: 0 })).toBeNull()
  for (const nothing of [null, undefined, false]) expect(kept(nothing)).toBeNull()
  for (const other of ['other-mod', 7, [1, 2], { type: 'Text' }]) expect(kept(other)).toBe(other)
})

test('command: /marvin-questions toggles the pane', async ($, on) => {
  const boot = harness(on)
  const w = new World([MAIN])
  await seed(w, ASK('One?'))
  const h = await boot($, w)
  expect(h.commands).toEqual(['marvin-questions'])

  await runCommand($)
  expect(h.opened).toEqual([ID])
  expect(h.panes.has(ID)).toBe(true)
  await runCommand($)
  expect(h.closed).toEqual([ID])
  expect(h.panes.has(ID)).toBe(false)
})

test('poll: refreshes every 15 s while the pane is open, and stops when it closes', async ($, on) => {
  // mock.clock answers clock.now here.
  const boot = harness(on, ['clock.now'])
  beneath(on)
  const clock = mock.clock(on, { now: Date.UTC(2026, 10, 26, 14, 3, 27) })
  const w = new World([MAIN])
  const h = await boot($, w)
  const listings = () => w.runs.filter(r => r.argv.join(' ') === 'git worktree list --porcelain' || r.argv.join(' ') === 'git rev-parse --show-toplevel').length

  await runCommand($)
  expect(h.panes.has(ID)).toBe(true)
  const band = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await band.find({ text: /open question/ })).toBeUndefined()

  await seed(w, ASK('Asked while the pane was open?'))
  let before = listings()
  await clock.advance(15_000)
  expect(listings()).toBeGreaterThan(before)
  expect(await texts(band)).toContain('❓ 1 open question')

  await runCommand($)
  expect(h.panes.has(ID)).toBe(false)
  await seed(w, ASK('Asked after it closed?'))
  before = listings()
  await clock.advance(45_000)
  expect(listings()).toBe(before)
  expect(await texts(band)).toContain('❓ 1 open question')
  await band.unmount()
})

test('refresh: turn.complete refreshes the list, and outside a git work tree the last list stays', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  const w = new World([MAIN])
  await boot($, w)
  const band = await $.ui.mount({ ...BAND, surface: 'desktop' })
  await seed(w, ASK('One?'), ASK('Two?'))
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' } as never)
  expect(await texts(band)).toContain('❓ 2 open questions')

  w.current = '/not/a/repo'
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't2', reason: 'answer' } as never)
  expect(await texts(band)).toContain('❓ 2 open questions')
  await band.unmount()
})

test('refresh: a listing that fails after the fleet role was read keeps the last list', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  for (const fault of ['worktree list', 'store'] as const) {
    const w = new World([MAIN])
    w.marker(MAIN, 'role=master\n')
    await seed(w, ASK('One?'), ASK('Two?'))
    await boot($, w)
    const pane = await $.ui.mount({ ...PANE, surface: 'terminal' })
    const band = await $.ui.mount({ ...BAND, surface: 'terminal' })
    expect(await texts(band)).toContain('❓ 2 open questions')

    await seed(w, ASK('Three?'))
    if (fault === 'worktree list') {
      // The fleet role still reads; the master's worktree listing then fails.
      const run = w.run.bind(w)
      w.run = (argv, cwd) => {
        if (argv.join(' ') === 'git worktree list --porcelain') throw new Error('git timed out')
        return run(argv, cwd)
      }
    } else {
      // The fingerprint key cannot be read: every file's trust is unknowable.
      class Down extends Map<string, unknown> {
        override get(): unknown {
          throw new Error('store unavailable')
        }
      }
      w.storeData = new Down(w.storeData)
    }
    await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' } as never)
    expect(await texts(band)).toContain('❓ 2 open questions')
    expect(await pane.find({ text: /No open questions/ })).toBeUndefined()
    expect((await pane.findAll({ type: 'Button', text: /^Q\d+ / })).map(r => r.text)).toEqual(['Q1 One?', 'Q2 Two?'])
    await band.unmount()
    await pane.unmount()
  }
})

test('store: listQuestions never throws, listQuestionsStrict does, and an unparsable file lists as untrusted', async () => {
  const w = new World([MAIN])
  await seed(w, ASK('One?'))
  w.files.set(w.q(MAIN, 2), 'not frontmatter at all')
  const strict = await listQuestionsStrict(w.host() as never)
  expect(strict.map(q => [q.q, q.trusted])).toEqual([
    [1, true],
    [2, false],
  ])

  w.current = '/not/a/repo'
  expect(await listQuestions(w.host() as never)).toEqual([])
  let thrown = false
  await listQuestionsStrict(w.host() as never).catch(() => (thrown = true))
  expect(thrown).toBe(true)
})
