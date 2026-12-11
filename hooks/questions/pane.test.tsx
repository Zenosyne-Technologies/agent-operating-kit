import { expect, mock, test } from 'claude-code/testing'

import { bandCap, bandSummary, kept, originFor, questionsLast } from './band'
import { STORY } from './card'
import { answer, opening, TITLE, withTitle } from './pane'
import { DOORBELL } from './route'
import { listQuestions, listQuestionsStrict, openQuestion, type OpenInput } from './store'
import { MINI_SIZE, STORY_COLOR } from './story'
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
  /** The title each `ui.open` reached the engine with. */
  titles: (string | undefined)[]
  /** The seat each `ui.open` reached the engine asking for (`placement`; undefined when it named none). */
  placements: unknown[]
  submits: string[]
  commands: string[]
  /** The hint each command was registered with: what the typeahead shows dim after its name. */
  hints: (string | undefined)[]
  submitFails: boolean; submitHangs?: boolean
}

/**
 * The engine beneath the plugin, hooked once per test: the world (swapped per
 * surface, so each surface starts from a fresh repo), panes, commands and
 * prompt submits. `boot` swaps in a world and starts the session on it.
 */
const harness = (on: any, skip: string[] = []) => {
  const h: Engine = { w: new World([MAIN]), opened: [], closed: [], panes: new Set(), titles: [], placements: [], submits: [], commands: [], hints: [], submitFails: false }
  const handlers = new Map<string, (_: unknown, e: unknown) => unknown>()
  const take = (w: World) => {
    handlers.clear()
    w.install(((event: string, hook: (_: unknown, e: unknown) => unknown) => void handlers.set(event, hook)) as never)
  }
  take(h.w)
  for (const event of handlers.keys()) {
    if (!skip.includes(event)) on(event, (_: unknown, e: unknown) => handlers.get(event)!(_, e))
  }
  on('command.register', (_: unknown, e: { name: string; argumentHint?: string }) => {
    h.commands.push(e.name)
    h.hints.push(e.argumentHint)
    return { value: { command: e.name } }
  })
  on('ui.open', (_: unknown, e: { id: string; title?: string; placement?: unknown }) => {
    h.opened.push(e.id)
    h.titles.push(e.title)
    h.placements.push(e.placement)
    h.panes.add(e.id)
    return { value: { isPlaced: true } }
  })
  on('ui.close', (_: unknown, e: { id: string }) => (h.closed.push(e.id), h.panes.delete(e.id), { value: undefined }))
  on('ui.panes', () => ({
    value: [...h.panes].map(id => ({ id, title: 'Questions', isShown: true, isFocused: false, isPlaced: true })),
  }))
  on('prompt.submit', (_: unknown, e: { text: string }) => {
    if (h.submitFails) throw new Error('the session is gone')
    h.submits.push(e.text)
    return h.submitHangs === true ? new Promise(() => undefined) : { text: e.text }
  })
  on('session.start', (_: unknown, e: { cwd: string }) => ({ cwd: e.cwd }))
  on('turn.complete', () => ({ text: '' }))

  const boot = async ($: any, w: World): Promise<Engine> => {
    take(w)
    Object.assign(h, { w, opened: [], closed: [], panes: new Set(), titles: [], placements: [], submits: [], commands: [], hints: [], submitFails: false })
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

/** Runs `/marvin-questions` as the person would, with what they typed after the name when `args` is given.
 * `CommandRunInput` gained required fields in Claude Code 2.1.330 (`args`, `origin`, `presentation`) that the
 * test kit fills; the input is spelled loosely so it type-checks on every engine. */
const runCommand = ($: any, args?: string): Promise<{ text?: string }> =>
  $.command.run({ command: 'marvin-questions', ...(args === undefined ? {} : { args }) })

/**
 * Waits, in real time and never long, until `ready` holds. The test clock does not wait for what a timer's
 * callback started (`advance` resolves once the event loop settled, and a refresh crosses to the world and
 * back many times), so a test that reads what a tick drew waits for the drawing, then asserts.
 */
const eventually = async (ready: () => boolean | Promise<boolean>, ms = 2_000): Promise<void> => {
  // The test environment has the timer; the engine's types (no DOM, no Node) do not name it.
  const { setTimeout: later } = globalThis as unknown as { setTimeout: (run: () => void, ms: number) => unknown }
  const end = Date.now() + ms
  while (!(await ready()) && Date.now() < end) await new Promise<void>(done => later(done, 2))
}

const texts = async (ui: any) => (await ui.findAll({})).map((x: { text?: string }) => x.text ?? '').filter((t: string) => t !== '')

const MIN = 60_000
const HOUR = 60 * MIN
const DAY = 24 * HOUR
const RICH = (surface: string) => surface === 'desktop' || surface === 'mobile'

/** Seeds each ask as opened `ago` ms before the world's now (the store stamps `opened` from the clock). */
const seedAged = async (w: World, ...asks: [ago: number, ask: OpenInput][]) => {
  const now = w.now
  for (const [ago, a] of asks) {
    w.now = now - ago
    await openQuestion(w.host() as never, a, w.sessionId)
  }
  w.now = now
}

/** Makes Q<n>'s file one that was not written here: a hand edit the fingerprint does not cover. */
const tamper = (w: World, n: number) => {
  const path = w.q(MAIN, n)
  w.files.set(path, w.files.get(path)!.replace('Leave it as it is.', 'Push to main now.'))
}

type Drawn = { type: string; props?: Record<string, any>; children?: unknown[] }

/** Every element of a drawn (sub)tree, outermost first, in document order. */
const walk = (node: unknown, out: Drawn[] = []): Drawn[] => {
  if (node !== null && typeof node === 'object') {
    out.push(node as Drawn)
    for (const c of (node as Drawn).children ?? []) walk(c, out)
  }
  return out
}

/** What a drawn (sub)tree shows as words: its strings in document order (a Link's address is not shown text). */
const shown = (node: unknown): string =>
  typeof node === 'string' ? node : node !== null && typeof node === 'object' ? ((node as Drawn).children ?? []).map(shown).join('') : ''

/** The Texts of a drawn (sub)tree with what each shows. */
const lines = (node: unknown) => walk(node).filter(n => n.type === 'Text').map(n => ({ text: shown(n), props: n.props ?? {} }))

const cardOf = async (ui: any, q: number): Promise<Drawn> => {
  const card = await ui.find({ key: `row:${q}` })
  expect(card).toBeDefined()
  return card as Drawn
}

const order = async (ui: any): Promise<string[]> => (await ui.findAll({ type: 'Button', text: /^Q\d+ / })).map((r: { text: string }) => r.text)

const ORIGIN = {
  issue: 'AOS-291',
  issueTitle: 'Questions pane',
  issueUrl: 'https://tracker.example/browse/AOS-291',
  step: 'validate',
  agent: 'marvin:validator-security',
  sessionTitle: '⏳ validate · AOS-291 · Questions pane · #1',
} as const
const CRUMBS = 'AOS-291 · Questions pane › validate › validator security'

test('pane: header', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(w, [3 * HOUR, ASK('One?')], [2 * HOUR, ASK('Two?', { gate: true })], [5 * HOUR, ASK('Three?')], [DAY, ASK('Four?')])
    expect(await answer(w.host() as never, 4, 'Keep it')).toBe('delivered')
    await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })
    const head = (await ui.find({ key: 'questions-head' })) as Drawn
    expect(shown(head)).toContain('2 waiting · 1 gate · 1 answered')
    expect(lines(head).map(l => l.text)).toContain('oldest 5h')
    // Each count is a chip in its state's colour; the answered one is dimmed.
    const chip = (text: string) => lines(head).find(l => l.text === text)?.props
    expect(chip('2 waiting')).toMatchObject({ color: 'warning' })
    expect(chip('1 gate')).toMatchObject({ color: 'permission' })
    expect(chip('1 answered')).toMatchObject({ color: 'success', dimColor: true })
    // The counts are never cut: the row wraps, and the oldest age keeps its room.
    expect(head.props).toMatchObject({ flexWrap: 'wrap' })
    expect(lines(head).filter(l => l.props.wrap !== undefined)).toHaveLength(0)
    expect(walk(head).find(n => n.type === 'Box' && n.props?.flexShrink === 0 && shown(n) === 'oldest 5h')).toBeDefined()
    expect(await ui.find({ text: 'Nothing waiting on you.' })).toBeUndefined()
    await ui.drawn()
    await ui.unmount()

    // Only an answered question left: nothing waits, and no oldest age is claimed.
    const idle = new World([MAIN])
    await seedAged(idle, [HOUR, ASK('Done?')])
    await answer(idle.host() as never, 1, 'Keep it')
    await boot($, idle)
    const quiet = await $.ui.mount({ ...PANE, surface })
    const quietHead = (await quiet.find({ key: 'questions-head' })) as Drawn
    expect(lines(quietHead).map(l => l.text)).toContain('Nothing waiting on you.')
    expect(shown(quietHead)).toContain('1 answered')
    expect(shown(quietHead)).not.toContain('oldest')
    await quiet.unmount()

    const empty = new World([MAIN])
    await boot($, empty)
    const none = await $.ui.mount({ ...PANE, surface })
    expect((await none.find({ type: 'Text', text: 'Nothing waiting on you.' }))?.text).toBe('Nothing waiting on you.')
    expect(await none.find({ text: /oldest|waiting ·|No open questions/ })).toBeUndefined()
    await none.unmount()
  }
})

test('pane: card', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(
      w,
      [3 * HOUR, ASK('Which auth flow?', ORIGIN)],
      [2 * DAY, ASK('An old one?')],
      [5 * MIN, ASK('No link?', { issue: ORIGIN.issue, step: ORIGIN.step, agent: 'orchestrator' })],
      [HOUR, ASK('Hand-edited?', ORIGIN)],
      [26 * HOUR, ASK('Cut the release?', { gate: true })],
      [30 * HOUR, ASK('Long answered?')],
    )
    tamper(w, 4)
    await answer(w.host() as never, 6, 'Keep it')
    await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })

    // Waiting, with its whole origin: the label, Q<n> and the brief, the age, the breadcrumbs, the session.
    const one = await cardOf(ui, 1)
    const l1 = lines(one)
    expect(l1.find(l => l.text.includes('waiting on you'))?.props).toMatchObject({ backgroundColor: 'warning' })
    expect(l1.find(l => l.text === 'Q1 Which auth flow?')?.props).toMatchObject({ weight: 'semibold' })
    // The title and the origin wrap to fit the pane (AOS-456): only the default wrap, never a cut.
    expect(l1.find(l => l.text === 'Q1 Which auth flow?')?.props.wrap).toBeUndefined()
    expect(l1.find(l => l.text === '3h')?.props).toMatchObject({ dimColor: true })
    expect(l1.find(l => l.text === CRUMBS)?.props.wrap).toBeUndefined()
    expect(l1.find(l => l.text === ORIGIN.sessionTitle)?.props).toMatchObject({ dimColor: true, wrap: 'truncate-end' })
    const links = walk(one).filter(n => n.type === 'Link')
    expect(links).toHaveLength(1)
    expect(links[0]!.props).toMatchObject({ href: ORIGIN.issueUrl })
    expect(shown(links[0])).toBe('AOS-291 · Questions pane')

    // An older question with no origin still shows; a wait of a day or more is highlighted in the state's colour.
    const two = await cardOf(ui, 2)
    expect(shown(two)).toContain('waiting on you')
    expect(shown(two)).toContain('Q2 An old one?')
    expect(shown(two)).not.toContain('undefined')
    expect(lines(two).find(l => l.text === '2d')?.props).toMatchObject({ color: 'warning', weight: 'bold' })
    expect(lines(two).find(l => l.text === '2d')?.props.dimColor).toBeUndefined()
    expect(walk(two).filter(n => n.type === 'Link')).toHaveLength(0)
    // The header's oldest age is that wait, highlighted the same way.
    const head = (await ui.find({ key: 'questions-head' })) as Drawn
    expect(lines(head).find(l => l.text === 'oldest 2d')?.props).toMatchObject({ color: 'warning', weight: 'bold' })
    expect(shown(head)).toContain('3 waiting · 1 gate · 1 answered · 1 not opened here')

    // No issue_url: the issue is plain text, missing parts are skipped, and an agent's name is shown as written.
    const three = await cardOf(ui, 3)
    expect(lines(three).map(l => l.text)).toContain('AOS-291 › validate › orchestrator')
    expect(walk(three).filter(n => n.type === 'Link')).toHaveLength(0)
    expect(lines(three).map(l => l.text)).toContain('5m')

    // A file not written here may carry any address: its issue is never a link.
    const four = await cardOf(ui, 4)
    expect(lines(four).find(l => l.text.includes('not opened here'))?.props).toMatchObject({ color: 'error', dimColor: true })
    expect(lines(four).map(l => l.text)).toContain(CRUMBS)
    expect(walk(four).filter(n => n.type === 'Link')).toHaveLength(0)

    // A gate waits on the person too: its label in the permission colour, a long wait highlighted.
    const five = await cardOf(ui, 5)
    expect(lines(five).find(l => l.text.includes('gate — answer in the prompt'))?.props).toMatchObject({ color: 'permission' })
    expect(lines(five).find(l => l.text === '1d')?.props).toMatchObject({ color: 'permission', weight: 'bold' })

    // Answered: dimmed, and its age never highlighted (Marvin is acting on it).
    const six = await cardOf(ui, 6)
    expect(lines(six).find(l => l.text.includes('answered — Marvin acting'))?.props).toMatchObject({ color: 'success', dimColor: true })
    expect(lines(six).find(l => l.text === '1d')?.props).toMatchObject({ dimColor: true })

    // The rich surfaces frame each card in its state's colour; the terminal and VS Code keep the full width for text.
    for (const [card, color, dim] of [[one, 'warning', false], [five, 'permission', false], [six, 'success', true], [four, 'error', true]] as const) {
      if (RICH(surface)) {
        expect(card.props).toMatchObject({ borderStyle: 'round', borderColor: color })
        expect(card.props?.borderDimColor === true).toBe(dim)
      } else expect(card.props?.borderStyle).toBeUndefined()
    }
    await ui.drawn()
    await ui.unmount()
  }
})

test('pane: story', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(w, [HOUR, ASK('Waiting?')], [HOUR, ASK('Gate?', { gate: true })], [HOUR, ASK('Answered?')], [HOUR, ASK('Hand-edited?')])
    await answer(w.host() as never, 3, 'Keep it')
    tamper(w, 4)
    await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })
    const told = [
      { q: 1, step: 'you', label: 'waiting on you', text: 'arose ✓ › asked ✓ › you ● › answered › resolved', color: 'warning' },
      { q: 2, step: 'you', label: 'gate — answer in the prompt', text: 'arose ✓ › asked ✓ › you ● › answered › resolved', color: 'permission' },
      { q: 3, step: 'answered', label: 'answered — Marvin acting', text: 'arose ✓ › asked ✓ › you ✓ › answered ● › resolved', color: 'success' },
      { q: 4, step: 'asked', label: 'not opened here', text: 'arose ✓ › asked ● › you › answered › resolved', color: 'error' },
    ]
    for (const t of told) {
      const card = await cardOf(ui, t.q)
      const svgs = walk(card).filter(n => n.type === 'Svg')
      const storyLines = lines(card).filter(l => l.text.startsWith('arose'))
      if (RICH(surface)) {
        expect(svgs).toHaveLength(1)
        const { source, alt } = svgs[0]!.props as { source: string; alt: string }
        expect(alt).toContain(t.step)
        expect(alt).toContain(t.label)
        expect(source.startsWith('<svg ')).toBe(true)
        expect(source.length).toBeLessThanOrEqual(2048)
        expect(storyLines).toHaveLength(0)
      } else {
        expect(svgs).toHaveLength(0)
        expect(storyLines.filter(l => l.text === t.text)).toHaveLength(1)
        expect(storyLines.find(l => l.text === t.text)?.props).toMatchObject({ wrap: 'truncate-end' })
        // The current step stands out in the state's colour.
        expect(lines(card).find(l => l.text === `${t.step} ●`)?.props).toMatchObject({ color: t.color, weight: 'semibold' })
      }
    }
    await ui.drawn()
    await ui.unmount()
  }
})

test('pane: order', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(
      w,
      [3 * DAY, ASK('Answered long ago?')],
      [2 * DAY, ASK('A gate?', { gate: true })],
      [HOUR, ASK('Waiting an hour?')],
      [5 * HOUR, ASK('Waiting five hours?')],
      [4 * DAY, ASK('Hand-edited?')],
      [5 * HOUR, ASK('Waiting five hours too?')],
    )
    await answer(w.host() as never, 1, 'Keep it')
    tamper(w, 5)
    await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })
    // By weight (waiting, gate, answered, not opened here), then the longest wait first, then Q<n>.
    expect(await order(ui)).toEqual([
      'Q4 Waiting five hours?',
      'Q6 Waiting five hours too?',
      'Q3 Waiting an hour?',
      'Q2 A gate?',
      'Q1 Answered long ago?',
      'Q5 Hand-edited?',
    ])
    await ui.unmount()

    // A fleet master keeps its epic groups in the order they came, and sorts inside each.
    const fleet = new World([MAIN, '/repo/wt-b'])
    fleet.marker(MAIN, 'role=master\n')
    await seedAged(fleet, [HOUR, ASK('Gate for one?', { epic: 'AOS-1', gate: true })], [HOUR, ASK('Newer for one?', { epic: 'AOS-1' })])
    fleet.current = fleet.root = '/repo/wt-b'
    await seedAged(fleet, [HOUR, ASK('For two?', { epic: 'AOS-2' })], [2 * HOUR, ASK('No epic, older?')], [HOUR, ASK('No epic, a gate?', { gate: true })])
    fleet.current = fleet.root = MAIN
    await seedAged(fleet, [6 * HOUR, ASK('Older for one?', { epic: 'AOS-1' })])
    expect([...fleet.files.keys()].some(k => k.startsWith(fleet.q('/repo/wt-b', 1).replace(/Q1\.md$/, '')))).toBe(true)
    fleet.marker('/repo/wt-b', 'role=child\nepic=AOS-2\n')
    await boot($, fleet)
    const grouped = await $.ui.mount({ ...PANE, surface })
    const seen = await texts(grouped)
    // The child worktree's questions with no epic are another worktree's: `Elsewhere`, last (AOS-466).
    const want = ['AOS-1', 'Q6 Older for one?', 'Q2 Newer for one?', 'Q1 Gate for one?', 'AOS-2', 'Q3 For two?', 'Elsewhere', 'Q4 No epic, older?', 'Q5 No epic, a gate?']
    expect(want.map(t => seen.indexOf(t)).every((at, i, all) => at >= 0 && (i === 0 || at > all[i - 1]!))).toBe(true)
    expect(await order(grouped)).toEqual(want.filter(t => t.startsWith('Q')))
    await grouped.unmount()
  }
})

test('pane: one send', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('Ship behind a flag?'))
    const h = await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })
    await ui.press({ key: 'q:1' })

    // A send control is the Input (its submit label is what Enter does) or a Button that sends the typed text.
    const fields = await ui.findAll({ type: 'Input' })
    const buttons = (await ui.findAll({ type: 'Button' })).filter((b: { key?: string; text: string }) => /^send/i.test(b.key ?? '') || /^send$/i.test(b.text.trim()))
    expect(fields).toHaveLength(1)
    expect(fields[0]!.props).toMatchObject({ key: 'answer:1', submitLabel: 'send' })
    expect(buttons).toHaveLength(0)
    expect(fields.length + buttons.length).toBe(1)

    // That one control sends: the text typed so far, submitted from the field.
    await ui.input({ key: 'answer:1', text: 'Only in stag', kind: 'change' })
    expect(h.submits).toEqual([])
    await ui.input({ key: 'answer:1', text: 'Only in staging.' })
    expect(h.submits).toEqual(['Q1 answer: Only in staging.'])
    await ui.unmount()
  }
})

test('pane: gate hint once', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('Cut the release?', { gate: true }))
    await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })
    const hints = async () => (await ui.findAll({})).filter((x: { type: string; text: string }) => (x.type === 'Text' || x.type === 'Markdown') && /prompt|decision gate/i.test(x.text))

    expect((await hints()).map((x: { text: string }) => x.text)).toEqual(['◆ gate — answer in the prompt'])
    await ui.press({ key: 'q:1' })
    expect(await ui.find({ text: /Context for Cut the release\?/ })).toBeDefined()
    expect((await hints()).map((x: { text: string }) => x.text)).toEqual(['◆ gate — answer in the prompt'])
    await ui.unmount()
  }
})

test('pane: narrow', async ($, on) => {
  const boot = harness(on)
  const brief = `Should the mobile client keep the device-code flow ${'and every fallback it has today '.repeat(3)}or move?`
  const long = { ...ORIGIN, issueTitle: 'A very long issue title that no forty-column pane could ever hold on a line'.slice(0, 80), sessionTitle: '⏳ validate · AOS-291 · A long session title, sixty chars ·#1'.slice(0, 60) }
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(w, [3 * HOUR, ASK(brief, long)])
    await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface, props: { ...PANE.props, bodyColumns: 40 } })
    const card = await cardOf(ui, 1)
    const ls = lines(card)
    // The title and the issue line wrap, so neither is cut (AOS-456): a brief longer than questions_open takes
    // now (a file opened before the limit) and an 80-character issue title both show whole.
    expect(ls.find(l => l.text === `Q1 ${brief}`)?.props.wrap).toBeUndefined()
    expect(ls.find(l => l.text === `AOS-291 · ${long.issueTitle} › validate › validator security`)?.props.wrap).toBeUndefined()
    // The session title and the state label stay one row each, cut at the end.
    expect(ls.find(l => l.text === long.sessionTitle)?.props).toMatchObject({ wrap: 'truncate-end' })
    expect(ls.find(l => l.text.includes('waiting on you'))?.props).toMatchObject({ wrap: 'truncate-end' })
    // The age keeps its room: it sits in a Box that does not shrink, beside the label that does.
    expect(ls.map(l => l.text)).toContain('3h')
    const held = walk(card).find(n => n.type === 'Box' && n.props?.flexShrink === 0 && shown(n) === '3h')
    expect(held).toBeDefined()
    await ui.drawn()
    await ui.unmount()
  }
})

test('pane: the list atom carries the origin and the opened time, never a context', async ($, on) => {
  const boot = harness(on)
  // Stands for the engine's state beneath the plugin: what marvin writes under `questions.list` is kept here.
  const written: unknown[] = []
  let version = 0
  ;(on as any)('state.set', (_: unknown, e: { key: string; value: unknown }) => {
    if (e.key === 'questions.list') written.push(e.value)
    return { value: { isSet: true, version: ++version } }
  })
  const w = new World([MAIN])
  await seedAged(w, [3 * HOUR, ASK('Which auth flow?', ORIGIN)])
  await boot($, w)
  expect(written.length).toBeGreaterThan(0)
  // The value as the atom holds it (its shape tag beside it, where the engine keeps one).
  const last = written[written.length - 1] as { rows?: Record<string, unknown>[]; value?: { rows?: Record<string, unknown>[] } }
  const rows = last.rows ?? last.value?.rows ?? []
  expect(rows).toHaveLength(1)
  expect(rows[0]).toMatchObject({ q: 1, brief: 'Which auth flow?', status: 'open', trusted: true, ...ORIGIN })
  expect(typeof rows[0]!.opened).toBe('string')
  // `location` joined the row with the repo-wide scope (AOS-463); `relayOnly` is set only when true, so not here.
  expect(Object.keys(rows[0]!).sort()).toEqual(['agent', 'brief', 'issue', 'issueTitle', 'issueUrl', 'location', 'opened', 'q', 'sessionTitle', 'status', 'step', 'trusted'])
  expect(rows[0]!.location).toBe('home')
  expect(JSON.stringify(rows)).not.toContain('Context for')
})

// A stand-in for any open path that names the pane without a title (a later open path of this plugin's, or
// an engine that drops it): its open goes through marvin's `ui.open` hook like every other.
// An inline plugin is loaded on its own (no closure reaches it), so the stub is written out whole.
const opener = {
  name: 'opener',
  register(on: any) {
    const opens: Record<string, { id: string; title?: string }> = {
      'open-untitled': { id: 'marvin-questions' },
      'open-blank': { id: 'marvin-questions', title: ' \u200e ' },
      'open-id': { id: 'marvin-questions', title: 'marvin-questions' },
      'open-own': { id: 'marvin-questions', title: 'Marvin asks' },
    }
    for (const [command, pane] of Object.entries(opens)) {
      on('command.run', { command }, async ($: any) => {
        await $.ui.open(pane)
        return { text: 'opened' }
      })
    }
  },
}

test('pane: tab title', { plugins: [opener] }, async ($, on) => {
  const boot = harness(on)
  const w = new World([MAIN])
  await seed(w, ASK('One?'))
  const h = await boot($, w)

  // The plugin's own open path names the tab.
  await runCommand($)
  expect(h.titles).toEqual(['Questions'])
  expect(TITLE).toBe('Questions')

  // An open that reaches the engine with no title, a blank one or the bare id would label the tab with the id
  // (or nothing): the hook fills it. A title someone chose is left alone.
  for (const command of ['open-untitled', 'open-blank', 'open-id', 'open-own']) await ($ as any).command.run({ command })
  expect(h.titles.slice(1)).toEqual(['Questions', 'Questions', 'Questions', 'Marvin asks'])

  expect(withTitle({ id: 'marvin-questions' })).toEqual({ id: 'marvin-questions', title: 'Questions' })
  expect(withTitle({ id: 'marvin-questions', title: '\u200e ', focus: true })).toEqual({ id: 'marvin-questions', title: 'Questions', focus: true })
  const named = { id: 'marvin-questions', title: 'Questions' }
  expect(withTitle(named)).toBe(named)
})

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
    expect(await ui.find({ text: /answered — Marvin acting/ })).toBeDefined()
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

    // Typing sends nothing; Enter in the field (its `send`) is the one control that does.
    await ui.input({ key: 'answer:1', text: 'Only in staging: "beta", then', kind: 'change' })
    expect(h.submits).toEqual([])
    expect(await ui.find({ key: 'send:1' })).toBeUndefined()
    await ui.input({ key: 'answer:1', text: 'Only in staging: "beta", then all.' })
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

    expect(await ui.find({ text: /gate — answer in the prompt/ })).toBeDefined()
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

const SUB = '/repo/sub-a'
/** An orchestrator over one sub-session's worktree (`mode=sub` in both markers), and that sub-session, sharing one repo and one store. */
const subWorlds = () => {
  const orch = new World([MAIN, SUB], MAIN)
  orch.sessionId = 'session-O'
  orch.marker(MAIN, 'role=master\nmode=sub\n')
  orch.marker(SUB, 'role=child\nepic=AOS-9\nmode=sub\n')
  return { orch, sub: orch.session(SUB, 'session-B') }
}

test('pane: an answer for a live asker says it was sent to the asking session', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const { orch, sub } = subWorlds()
    await seed(sub, ASK('Ship behind a flag?', { epic: 'AOS-9' }))
    const h = await boot($, orch)
    const ui = await $.ui.mount({ ...PANE, surface })
    await ui.press({ key: 'q:1' })
    await ui.press({ key: 'opt:1:1' })

    expect(await ui.find({ text: 'Q1: answer sent to the asking session; its mod delivers it.' })).toBeDefined()
    expect(sub.files.get(sub.q(SUB, 1))).toContain('answered: "Keep it"')
    expect(h.submits).toEqual([])
    // Only the doorbell crosses to the asker: the answer stays in the file.
    expect(orch.sends).toEqual([{ to: 'session-B', text: DOORBELL(1) }])
    await ui.unmount()
  }
})

test('pickup: the sub-session polls while a question waits, submits the answer once, then stops', async ($, on) => {
  const boot = harness(on, ['clock.now'])
  const clock = mock.clock(on, { now: Date.UTC(2026, 10, 26, 14, 3, 27) })
  const { orch, sub } = subWorlds()
  await seed(sub, ASK('Ship behind a flag?'))
  const h = await boot($, sub)
  expect(h.submits).toEqual([])
  const pickups = () => sub.runs.filter(r => r.argv.join(' ') === 'git rev-parse --show-toplevel').length

  // The orchestrator's pane answers it; the sub-session's next tick submits it, once.
  orch.now = clock.now()
  expect(await answer(orch.host() as never, 1, 'Keep it')).toBe('asker')
  await clock.advance(15_000)
  await eventually(() => h.submits.length > 0)
  expect(h.submits).toEqual(['Q1 answer: Keep it'])
  await clock.advance(15_000)
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' } as never)
  expect(h.submits).toEqual(['Q1 answer: Keep it'])

  // Nothing waits any more: the poll has stopped.
  const before = pickups()
  await clock.advance(60_000)
  expect(pickups()).toBe(before)
})

test('pickup: a reload at session start submits an answer that came while it was away, once', async ($, on) => {
  const boot = harness(on)
  const { orch, sub } = subWorlds()
  await seed(sub, ASK('Ship behind a flag?'))
  expect(await answer(orch.host() as never, 1, 'Change it')).toBe('asker')
  let h = await boot($, sub)
  await eventually(() => h.submits.length > 0)
  expect(h.submits).toEqual(['Q1 answer: Change it'])
  const again = sub.session(SUB, 'session-B2')
  h = await boot($, again)
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' } as never)
  await eventually(() => h.submits.length > 0, 200)
  expect(h.submits).toEqual([])
})

test('pickup: session.start and turn.complete never wait on a submit that has not settled', async ($, on) => {
  const boot = harness(on)
  // A prompt that enters only once the session is idle: its submit has not settled while a hook runs.
  const h = await boot($, new World([MAIN]))
  h.submitHangs = true
  const { orch, sub } = subWorlds()
  await seed(sub, ASK('Ship behind a flag?'), ASK('Rename the module?'))
  expect(await answer(orch.host() as never, 1, 'Keep it')).toBe('asker')
  const { setTimeout: later } = globalThis as unknown as { setTimeout: (run: () => void, ms: number) => unknown }
  const within = (p: Promise<unknown>) => Promise.race([p.then(() => 'returned'), new Promise(done => later(() => done('hung'), 1_000))])

  expect(await within(boot($, sub))).toBe('returned')
  await eventually(() => h.submits.length === 1)
  expect(h.submits).toEqual(['Q1 answer: Keep it'])

  expect(await answer(orch.host() as never, 2, 'Change it')).toBe('asker')
  expect(await within($.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' } as never))).toBe('returned')
  await eventually(() => h.submits.length === 2)
  expect(h.submits).toEqual(['Q1 answer: Keep it', 'Q2 answer: Change it'])
})

test('pickup: a session with no waiting question of its own never polls', async ($, on) => {
  const boot = harness(on, ['clock.now'])
  const clock = mock.clock(on, { now: Date.UTC(2026, 10, 26, 14, 3, 27) })
  const w = new World([MAIN])
  // Asked by another session in this checkout: this session is not due its answer.
  await openQuestion(w.host() as never, ASK('Ship behind a flag?'), 'session-X')
  await boot($, w)
  const before = w.runs.length
  await clock.advance(60_000)
  expect(w.runs.length).toBe(before)
})

test('pickup: an ordinary asker polls while its own question waits, in any worktree, then stops', async ($, on) => {
  const WT = '/repo/wt-a'
  const boot = harness(on, ['clock.now'])
  const clock = mock.clock(on, { now: Date.UTC(2026, 10, 26, 14, 3, 27) })
  // Session A asked in /repo/wt-a, then its root moved to the main checkout: no fleet marker anywhere.
  const a = new World([MAIN, WT], WT)
  await seed(a, ASK('Ship behind a flag?'))
  a.current = a.root = MAIN
  const h = await boot($, a)
  const pickups = () => a.runs.filter(r => r.argv.join(' ') === 'git rev-parse --show-toplevel').length

  // Another session answers it from its own pane; A's next tick picks it up, once.
  const b = a.session(WT, 'session-B')
  b.now = clock.now()
  expect(await answer(b.host() as never, 1, 'Keep it')).toBe('asker')
  await clock.advance(15_000)
  await eventually(() => h.submits.length > 0)
  expect(h.submits).toEqual(['Q1 answer: Keep it'])
  await clock.advance(15_000)
  expect(h.submits).toEqual(['Q1 answer: Keep it'])

  // Nothing of A's waits any more: the poll has stopped.
  const before = pickups()
  await clock.advance(60_000)
  expect(pickups()).toBe(before)
})

test("pickup: the doorbell's arrival starts a pickup", async ($, on) => {
  const boot = harness(on, ['clock.now'])
  mock.clock(on, { now: Date.UTC(2026, 10, 26, 14, 3, 27) })
  on('session.receive', (_: unknown, e: { text: string }) => ({ text: e.text }))
  const a = new World([MAIN])
  await seed(a, ASK('Ship behind a flag?'))
  const h = await boot($, a)
  const b = a.session(MAIN, 'session-B')
  expect(await answer(b.host() as never, 1, 'Change it')).toBe('asker')
  expect(h.submits).toEqual([])
  // No tick, no turn's end: the doorbell alone starts the pickup, and still reaches the model.
  const got = await $.session.receive({ origin: { kind: 'peer', plugin: 'marvin' }, text: DOORBELL(1) } as never)
  expect(got).toEqual({ text: DOORBELL(1) })
  await eventually(() => h.submits.length > 0)
  expect(h.submits).toEqual(['Q1 answer: Change it'])
})

test('pane: fleet groups', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN, '/repo/wt-b'])
    w.marker(MAIN, 'role=master\n')
    await seed(w, ASK('First for one', { epic: 'AOS-1' }))
    w.current = w.root = '/repo/wt-b'
    await seed(w, ASK('First for two', { epic: 'AOS-2' }), ASK('No epic at all'))
    expect([...w.files.keys()].some(k => k.startsWith(w.q('/repo/wt-b', 1).replace(/Q1\.md$/, '')))).toBe(true)
    w.current = w.root = MAIN
    await seed(w, ASK('Second for one', { epic: 'AOS-1' }), ASK('Home without an epic'))
    w.marker('/repo/wt-b', 'role=child\nepic=AOS-2\n')
    await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })

    // An epic's questions group under it wherever they live (a child's are in its worktree); of the rest, home's
    // are `other` and another worktree's are `Elsewhere`, last (AOS-466).
    const shown = await texts(ui)
    const order = ['AOS-1', 'Q1 First for one', 'Q4 Second for one', 'AOS-2', 'Q2 First for two', 'other', 'Q5 Home without an epic', 'Elsewhere', 'Q3 No epic at all']
    expect(order.map(t => shown.indexOf(t)).every((at, i, all) => at >= 0 && (i === 0 || at > all[i - 1]!))).toBe(true)
    for (const key of ['g:AOS-1', 'g:AOS-2', 'g:other', 'g:Elsewhere', 'row:1', 'row:2', 'row:3', 'row:4', 'row:5']) expect(await ui.find({ key })).toBeDefined()
    expect(shown).toContain('in /repo/wt-b')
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

/** A worktree inside home's checkout (its location is relative), one outside it (absolute), and a fleet child's. */
const NESTED = `${MAIN}/.claude/worktrees/wt-a`
const APART = '/elsewhere/wt-b'
const CHILD = '/repo/wt-child'

test("pane: other worktrees' questions group under Elsewhere with their location", async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN, NESTED, APART])
    await seed(w, ASK('Home one?'))
    w.current = w.root = NESTED
    await seed(w, ASK('Over there?'))
    w.current = w.root = APART
    await seed(w, ASK('Far away?'))
    w.current = w.root = MAIN
    await seed(w, ASK('Home two?'))
    await boot($, w)
    const ui = await $.ui.mount({ ...PANE, surface })

    // Home's cards first, as before, under no heading; then `Elsewhere`, then the other worktrees' cards.
    const shown = await texts(ui)
    const order = ['Q1 Home one?', 'Q4 Home two?', 'Elsewhere', 'Q2 Over there?', 'Q3 Far away?']
    expect(order.map(t => shown.indexOf(t)).every((at, i, all) => at >= 0 && (i === 0 || at > all[i - 1]!))).toBe(true)
    expect(await ui.find({ key: 'g:Elsewhere' })).toBeDefined()
    // Each card from elsewhere says where, in one dim line; a home card says nothing of the kind.
    const where = async (q: number) => lines(await cardOf(ui, q)).filter(l => l.text.startsWith('in '))
    expect(await where(2)).toEqual([{ text: 'in .claude/worktrees/wt-a', props: expect.objectContaining({ dimColor: true }) }])
    expect(await where(3)).toEqual([{ text: 'in /elsewhere/wt-b', props: expect.objectContaining({ dimColor: true }) }])
    expect(await where(1)).toEqual([])
    expect(await where(4)).toEqual([])
    // The header counts the whole repo.
    expect(shown.join(' ')).toContain('4 waiting')
    await ui.unmount()

    // Only home's questions: no Elsewhere heading at all.
    const solo = new World([MAIN, NESTED])
    await seed(solo, ASK('Home one?'))
    await boot($, solo)
    const alone = await $.ui.mount({ ...PANE, surface })
    expect(await texts(alone)).not.toContain('Elsewhere')
    expect(await alone.find({ key: 'g:Elsewhere' })).toBeUndefined()
    await alone.unmount()
  }
})

/** An unmarked session in main, and a fleet child's worktree holding Q1, a question of its epic (relay-only from main). */
const relayWorld = async (isMarked = true) => {
  const w = new World([MAIN, CHILD])
  w.current = w.root = CHILD
  await seed(w, ASK('Ship behind a flag?', { epic: 'AOS-9' }))
  w.current = w.root = MAIN
  if (isMarked) w.marker(CHILD, 'role=child\nepic=AOS-9\n')
  return w
}

test('pane: a relay-only card refuses an answer', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    // Drawn read-only, as a gate is, with the line that says where it is answered.
    const w = await relayWorld()
    const before = w.files.get(w.q(CHILD, 1))
    let h = await boot($, w)
    let ui = await $.ui.mount({ ...PANE, surface })
    const card = await cardOf(ui, 1)
    expect(lines(card).map(l => l.text)).toContain('◆ answer it at the fleet master')
    expect(lines(card).find(l => l.text === '◆ answer it at the fleet master')?.props).toMatchObject({ color: 'permission' })
    expect(shown(card)).not.toContain('waiting on you')
    await ui.press({ key: 'q:1' })
    expect(await ui.find({ text: /Context for Ship behind a flag\?/ })).toBeDefined()
    expect(await ui.findAll({ type: 'Button', text: /Keep it|Change it/ })).toHaveLength(0)
    expect(await ui.find({ type: 'Input' })).toBeUndefined()
    // A save forced past the card is refused all the same: nothing written, nothing sent.
    const writes = w.writes.length
    expect(await answer(w.host() as never, 1, 'Keep it')).toBe('relay')
    expect(w.files.get(w.q(CHILD, 1))).toBe(before)
    expect(w.writes.length).toBe(writes)
    expect(h.submits).toEqual([])
    expect(w.sends).toEqual([])
    await ui.unmount()

    // A card drawn answerable that turned relay-only before the press (the child's marker came meanwhile):
    // the save re-reads the file, refuses, and says so.
    const late = await relayWorld(false)
    const was = late.files.get(late.q(CHILD, 1))
    h = await boot($, late)
    ui = await $.ui.mount({ ...PANE, surface })
    await ui.press({ key: 'q:1' })
    expect(await ui.find({ key: 'opt:1:1' })).toBeDefined()
    late.marker(CHILD, 'role=child\nepic=AOS-9\n')
    const lateWrites = late.writes.length
    await ui.press({ key: 'opt:1:1' })
    expect(await ui.find({ text: 'Q1 is read-only here: answer it at the fleet master; nothing was sent.' })).toBeDefined()
    expect(late.files.get(late.q(CHILD, 1))).toBe(was)
    expect(late.writes.length).toBe(lateWrites)
    expect(h.submits).toEqual([])
    expect(late.sends).toEqual([])
    // The refresh after the refusal redraws it read-only.
    expect(await ui.findAll({ type: 'Button', text: /Keep it|Change it/ })).toHaveLength(0)
    await ui.unmount()
  }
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

/** The band's one line as its Button is labelled while folded: the summary, then the chevron that unfolds it. */
const FOLDED = (summary: string) => `${summary} ▸`
/** The same Button while the band's list is unfolded. */
const UNFOLDED = (summary: string) => `${summary} ▾`

/** Marvin's own part of the drawn band: its row where the engine stacks one per plugin (2.1.330+), else the one shared tree. */
const ownPart = (tree: any): Drawn => stacked(tree)?.find(r => r.plugin === 'marvin')?.tree ?? tree

/** The band's mini rows as drawn, in order: each the Box keyed `band-row:<q>`. */
const miniRows = (tree: unknown): Drawn[] => walk(tree).filter(n => n.type === 'Box' && /^band-row:\d+$/.test(String(n.props?.key ?? '')))

/** The first element of a drawn (sub)tree of a type. */
const firstOf = (node: unknown, type: string): Drawn | undefined => walk(node).find(n => n.type === type)

/** What the band's header says: its words, the chevron beside them, and the colour of each. */
const bandHead = async (ui: any) => {
  const head = (await ui.find({ key: 'questions-band' })) as Drawn | undefined
  return head === undefined ? undefined : lines(head).map(l => ({ text: l.text, color: l.props.color }))
}

/** Whether the band's list is unfolded, how many mini rows it draws, and whether `open pane` is offered. */
const bandState = async (ui: any) => {
  const part = ownPart(await ui.drawn())
  return {
    mark: lines(part).map(l => l.text.trim()).find(t => t === '▸' || t === '▾'),
    rows: miniRows(part).length,
    open: (await ui.find({ key: 'questions-open' })) !== undefined,
  }
}

/**
 * The unfolded band keeps the shared order. Marvin's part is a column: its first line is the folded band's
 * row, `[what is beneath][the held questions header]`, and the mini rows follow under it. Every other
 * plugin's segment is drawn before marvin's first word: in the one chain of 2.1.318 as an earlier leaf, on
 * the stacked band of 2.1.330 as an earlier row (marvin's row last, its header alone on its first line).
 */
const unfoldedOrder = (tree: any, summary: string, others: string[], qs: number[], besideOn318?: boolean) => {
  expect(JSON.stringify(tree)).not.toContain('"engine"')
  const rows = stacked(tree)
  const part = ownPart(tree)
  const hit = parentOfKeyed(part, 'questions-segment')
  expect(hit).toBeDefined()
  const column = walk(part).find(n => n.type === 'Box' && n.props?.flexDirection === 'column' && n.children?.[0] === hit!.parent)
  expect(column).toBeDefined()
  // The first line: a row, the header last in it and never shrinking; what is beside it shrinks.
  expect(hit!.parent).toMatchObject({ type: 'Box', props: { flexDirection: 'row' } })
  expect(hit!.parent.children[hit!.parent.children.length - 1]).toBe(hit!.box)
  if (rows !== undefined) segmentHeld(part, false)
  else if (besideOn318 !== undefined) segmentHeld(part, besideOn318)
  expect(hit!.box.props.flexShrink).toBe(0)
  expect(walk(hit!.box).filter(n => n.type === 'Button').map(n => n.props?.key)).toEqual(['questions-band', 'questions-open'])
  expect((hit!.box.children![0] as Drawn).props?.label).toBe(UNFOLDED(summary))
  // The mini rows are the lines under it, in order.
  expect((column!.children ?? []).slice(1).map(c => (c as Drawn).props?.key)).toEqual(qs.map(q => `band-row:${q}`))
  // Nothing of another plugin's follows marvin's first word.
  const all = leaves(tree)
  const at = all.indexOf(UNFOLDED(summary))
  expect(at).toBeGreaterThanOrEqual(others.length)
  expect([...all.slice(0, at)].sort()).toEqual([...others].sort())
  for (const other of others) expect(all.slice(at)).not.toContain(other)
  if (rows !== undefined) {
    expect(rows[rows.length - 1]!.plugin).toBe('marvin')
    expect(rows.filter(r => r.plugin === 'marvin')).toHaveLength(1)
    expect(rows.slice(0, -1).map(r => leaves(r.tree))).toEqual(others.map(o => [o]))
    expect(rows[rows.length - 1]!.tree).toBe(column)
  }
}

test('band: N=2 draws its row after the others in one row, and a click unfolds it', async ($, on) => {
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
    expect(shown).toContain('❓ 1 waiting · oldest <1m')
    expect(shown.indexOf("another plugin's row")).toBeLessThan(shown.indexOf('❓ 1 waiting · oldest <1m'))
    const tree = await ui.drawn()
    const rows = stacked(tree)
    if (rows === undefined) {
      // One shared row (before 2.1.330), the other plugin's part first: `[next(e)][mine]`.
      expect(tree).toMatchObject({ type: 'Box', props: { flexDirection: 'row' } })
      expect(leaves(tree)).toEqual(["another plugin's row", FOLDED('❓ 1 waiting · oldest <1m')])
      segmentHeld(tree, true)
    } else {
      // Stacked rows (2.1.330+): the other plugin's row first, marvin's row last and alone.
      expect(rows.map(r => leaves(r.tree))).toEqual([["another plugin's row"], [FOLDED('❓ 1 waiting · oldest <1m')]])
      marvinRowLast(rows, FOLDED('❓ 1 waiting · oldest <1m'))
    }
    expect(JSON.stringify(tree)).not.toContain('"engine"')
    // A click unfolds the band's list; it no longer opens the pane (the list's rows and `open pane` do).
    await ui.press({ key: 'questions-band' })
    expect(h.opened).toEqual([])
    expect(await ui.find({ key: 'questions-open' })).toBeDefined()
    expect(miniRows(await ui.drawn()).map(r => r.props?.key)).toEqual(['band-row:1', 'band-row:2', 'band-row:3'])
    await ui.press({ key: 'questions-band' })
    expect(await ui.find({ key: 'questions-open' })).toBeUndefined()
    await ui.unmount()
  }
})

// ── the band's words: waiting count and oldest age, else the gates ───────────────

/** The band's words, as the one Text that draws them shows them (the chevron beside is a Text of its own), and that Text's colour. */
const bandLine = async (ui: any) => {
  const colored = walk(await ui.drawn()).find(n => n.type === 'Text' && shown(n).startsWith('❓'))
  return { text: colored === undefined ? undefined : shown(colored), color: colored?.props?.color }
}

test('band: waiting shows the count and the oldest age, in the warning colour', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  for (const surface of BAND_SURFACES) {
    const w = new World([MAIN])
    await seedAged(w, [2 * HOUR, ASK('Oldest?')], [30 * MIN, ASK('Newer?')], [5 * MIN, ASK('Newest?')])
    await boot($, w)
    const ui = await $.ui.mount({ ...BAND, surface })
    expect(await bandLine(ui)).toEqual({ text: '❓ 3 waiting · oldest 2h', color: 'warning' })
    await ui.unmount()
  }
})

test('band: waiting wins over gates, and answered and untrusted are not counted', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  const w = new World([MAIN])
  await seedAged(w, [3 * DAY, ASK('Gate?', { gate: true })], [45 * MIN, ASK('Open?')], [9 * DAY, ASK('Answered?')], [8 * DAY, ASK('Tampered?')])
  await boot($, w)
  await answer(w.host() as never, 3, 'Keep it')
  tamper(w, 4)
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' } as never)
  const ui = await $.ui.mount({ ...BAND, surface: 'terminal' })
  expect(await bandLine(ui)).toEqual({ text: '❓ 1 waiting · oldest 45m', color: 'warning' })
  await ui.unmount()
})

test('band: counts open questions across the repo', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  for (const surface of BAND_SURFACES) {
    // One waiting at home, one in another worktree, and a fleet child's epic question, relay-only from here.
    const w = await relayWorld()
    w.worktrees.push(APART)
    w.current = w.root = APART
    await seedAged(w, [3 * HOUR, ASK('Far away?')])
    w.current = w.root = MAIN
    await seedAged(w, [20 * MIN, ASK('Home one?')])
    await boot($, w)
    const ui = await $.ui.mount({ ...BAND, surface })
    // Every open question the person can answer here counts, wherever it lives; the relay-only one waits on
    // the fleet master's sidebar, so it counts as a gate does: only when nothing else waits.
    expect(await bandLine(ui)).toEqual({ text: '❓ 2 waiting · oldest 3h', color: 'warning' })
    await ui.unmount()

    const relayOnly = await relayWorld()
    await boot($, relayOnly)
    const only = await $.ui.mount({ ...BAND, surface })
    expect(await bandLine(only)).toEqual({ text: '❓ 1 gate', color: 'permission' })
    await only.unmount()
  }
})

test('band: gates only reads in the singular and the plural, in the permission colour', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  for (const [asks, text] of [
    [[ASK('Gate one?', { gate: true })], '❓ 1 gate'],
    [[ASK('Gate one?', { gate: true }), ASK('Gate two?', { gate: true })], '❓ 2 gates'],
  ] as const) {
    for (const surface of BAND_SURFACES) {
      const w = new World([MAIN])
      await seed(w, ...asks)
      await boot($, w)
      const ui = await $.ui.mount({ ...BAND, surface })
      expect(await bandLine(ui)).toEqual({ text, color: 'permission' })
      await ui.unmount()
    }
  }
})

test('band: answered-only and untrusted-only questions draw nothing of its own', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  const w = new World([MAIN])
  await seed(w, ASK('One?'), ASK('Two?'))
  await boot($, w)
  await answer(w.host() as never, 1, 'Keep it')
  tamper(w, 2)
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' } as never)
  for (const surface of BAND_SURFACES) {
    const ui = await $.ui.mount({ ...BAND, surface })
    expect(await texts(ui)).toEqual(['beneath'])
    expect(await ui.find({ key: 'questions-band' })).toBeUndefined()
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
  expect(await texts(ui)).toContain('❓ 1 waiting · oldest <1m')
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
          expect(leaves(tree)).toEqual(['P-SEG', FOLDED('❓ 2 waiting · oldest <1m')])
          segmentHeld(tree, tier === 'append')
        } else {
          expect(rows.map(r => leaves(r.tree))).toEqual([['P-SEG'], [FOLDED('❓ 2 waiting · oldest <1m')]])
          marvinRowLast(rows, FOLDED('❓ 2 waiting · oldest <1m'))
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
          expect([...all].sort()).toEqual(['O-SEG', 'P-SEG', FOLDED('❓ 2 waiting · oldest <1m')].sort())
          expect(all.indexOf('P-SEG')).toBeLessThan(all.indexOf(FOLDED('❓ 2 waiting · oldest <1m')))
          expect(all[all.length - 1]).toBe(FOLDED('❓ 2 waiting · oldest <1m'))
        } else {
          expect(rows.map(r => r.plugin)).toEqual(['marvin-progress', 'other', 'marvin'])
          expect(rows.map(r => leaves(r.tree))).toEqual([['P-SEG'], ['O-SEG'], [FOLDED('❓ 2 waiting · oldest <1m')]])
          marvinRowLast(rows, FOLDED('❓ 2 waiting · oldest <1m'))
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
    expect(leaves(tree)).toEqual([FOLDED('❓ 1 waiting · oldest <1m')])
    segmentHeld(tree, false)
    await ui.unmount()
  }
})

// ── the compact pane: the band as a disclosure ───────────────────────────────────

test('band: collapsed', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  for (const surface of SURFACES) {
    // A new session starts folded: one line, the summary in its own Text and the chevron beside it, both in
    // the colour of the most pressing state.
    const w = new World([MAIN])
    await seedAged(w, [2 * HOUR, ASK('Oldest?', ORIGIN)], [30 * MIN, ASK('Newer?')], [5 * MIN, ASK('Newest?')], [DAY, ASK('A gate?', { gate: true })])
    const h = await boot($, w)
    const ui = await $.ui.mount({ ...BAND, surface })
    const part = ownPart(await ui.drawn())
    expect(part).toMatchObject({ type: 'Box', props: { flexDirection: 'row' } })
    expect(columns(part)).toBe(0)
    expect(await bandHead(ui)).toEqual([
      { text: '❓ 3 waiting · oldest 2h', color: 'warning' },
      { text: ' ▸', color: 'warning' },
    ])
    expect(((await ui.find({ key: 'questions-band' })) as Drawn).type).toBe('Button')
    expect(await bandState(ui)).toEqual({ mark: '▸', rows: 0, open: false })
    expect(await ui.find({ key: 'questions-more' })).toBeUndefined()
    expect((await ui.findAll({ type: 'Button' })).map((b: any) => b.key ?? b.props?.key)).toEqual(['questions-band'])
    expect(walk(part).filter(n => n.type === 'Svg')).toHaveLength(0)
    expect(h.opened).toEqual([])
    await ui.unmount()

    // Gates only: the same one line in the permission colour, singular and plural.
    for (const [asks, text] of [
      [[ASK('Gate one?', { gate: true })], '❓ 1 gate'],
      [[ASK('Gate one?', { gate: true }), ASK('Gate two?', { gate: true })], '❓ 2 gates'],
    ] as const) {
      const gated = new World([MAIN])
      await seed(gated, ...asks)
      await boot($, gated)
      const band = await $.ui.mount({ ...BAND, surface })
      expect(await bandHead(band)).toEqual([
        { text, color: 'permission' },
        { text: ' ▸', color: 'permission' },
      ])
      expect(columns(ownPart(await band.drawn()))).toBe(0)
      await band.unmount()
    }

    // The band draws at all only while a question waits or a gate is open.
    const idle = new World([MAIN])
    await seed(idle, ASK('Done?'))
    await answer(idle.host() as never, 1, 'Keep it')
    await boot($, idle)
    const none = await $.ui.mount({ ...BAND, surface })
    expect(await texts(none)).toEqual(['beneath'])
    expect(await none.find({ key: 'questions-band' })).toBeUndefined()
    await none.unmount()
  }
})

test('band: expand toggles and remembers', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  const turnEnd = (turnId: string) => $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId, reason: 'answer' } as never)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(w, [2 * HOUR, ASK('One?')], [HOUR, ASK('Two?')])
    const h = await boot($, w)
    let ui = await $.ui.mount({ ...BAND, surface })
    expect(await bandState(ui)).toEqual({ mark: '▸', rows: 0, open: false })

    // A press unfolds the list under the same words; it opens no pane.
    await ui.press({ key: 'questions-band' })
    expect(await bandState(ui)).toEqual({ mark: '▾', rows: 2, open: true })
    expect(await bandHead(ui)).toEqual([
      { text: '❓ 2 waiting · oldest 2h', color: 'warning' },
      { text: ' ▾', color: 'warning' },
    ])
    expect(h.opened).toEqual([])

    // Still unfolded after a refresh brings a new question in…
    await seed(w, ASK('Three?'))
    await turnEnd('t1')
    expect(await bandState(ui)).toEqual({ mark: '▾', rows: 3, open: true })
    // …after the band is drawn afresh…
    await ui.unmount()
    ui = await $.ui.mount({ ...BAND, surface })
    expect(await bandState(ui)).toEqual({ mark: '▾', rows: 3, open: true })
    // …after the session's start hook runs again (a reload): the pane's leftovers are cleared, this choice is not…
    await $.session.start({ cwd: w.current, surface: 'terminal', isInteractive: true })
    expect(await bandState(ui)).toEqual({ mark: '▾', rows: 3, open: true })
    // …and across a spell with nothing waiting, when the band draws nothing of its own.
    for (const q of [1, 2, 3]) await answer(w.host() as never, q, 'Keep it')
    await turnEnd('t2')
    expect(await ui.find({ key: 'questions-band' })).toBeUndefined()
    await seed(w, ASK('Four?'))
    await turnEnd('t3')
    expect(await bandState(ui)).toEqual({ mark: '▾', rows: 4, open: true })

    // A second press folds it again.
    await ui.press({ key: 'questions-band' })
    expect(await bandState(ui)).toEqual({ mark: '▸', rows: 0, open: false })
    expect(columns(ownPart(await ui.drawn()))).toBe(0)
    expect(h.opened).toEqual([])
    await ui.unmount()
  }
})

test('band: mini rows', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  const long = `Should the mobile client keep the device-code flow ${'and every fallback it has today '.repeat(3)}or move?`
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(
      w,
      [3 * HOUR, ASK('Which auth flow?', ORIGIN)],
      [2 * DAY, ASK(long)],
      [26 * HOUR, ASK('Cut the release?', { gate: true, issue: 'AOS-300', agent: 'orchestrator' })],
      [30 * HOUR, ASK('Long answered?', { issue: 'AOS-305' })],
      [HOUR, ASK('Hand-edited?', ORIGIN)],
    )
    await answer(w.host() as never, 4, 'Keep it')
    tamper(w, 5)
    await boot($, w)
    const ui = await $.ui.mount({ ...BAND, surface })
    await ui.press({ key: 'questions-band' })
    const rows = miniRows(ownPart(await ui.drawn()))
    const row = (q: number) => rows.find(r => r.props?.key === `band-row:${q}`)!
    const said = (q: number) => lines(row(q)).map(l => l.text)

    // The pane's order: by weight (waiting, gate, answered, not opened here), then the longest wait first.
    expect(rows.map(r => r.props?.key)).toEqual(['band-row:2', 'band-row:1', 'band-row:3', 'band-row:4', 'band-row:5'])

    // Each row is one line with one Button: the state's mark in its colour, Q<n> and the brief, cut at the end.
    const marks = { 1: ['●', 'warning', false], 2: ['●', 'warning', false], 3: ['◆', 'permission', false], 4: ['✓', 'success', true], 5: ['!', 'error', true] } as const
    for (const q of [1, 2, 3, 4, 5] as const) {
      expect(row(q).props).toMatchObject({ flexDirection: 'row' })
      expect(columns(row(q))).toBe(0)
      const buttons = walk(row(q)).filter(n => n.type === 'Button')
      expect(buttons).toHaveLength(1)
      expect(buttons[0]!.props).toMatchObject({ key: `band-q:${q}`, plain: true })
      const [label, mark] = lines(buttons[0])
      const [glyph, color, isDim] = marks[q]
      expect(label!.props).toMatchObject({ wrap: 'truncate-end' })
      expect(mark).toMatchObject({ text: glyph, props: { color } })
      expect(mark!.props.dimColor === true).toBe(isDim)
      expect(label!.props.dimColor === true).toBe(isDim)
      expect(shown(row(q))).not.toContain('undefined')
    }
    expect(firstOf(row(1), 'Button')!.props?.label).toBe('● Q1 Which auth flow?')
    expect(firstOf(row(2), 'Button')!.props?.label).toBe(`● Q2 ${long}`)
    expect(firstOf(row(3), 'Button')!.props?.label).toBe('◆ Q3 Cut the release?')

    // The origin, when known: the issue and the agent, dim, beside the Button. An older row has none.
    const origin = (q: number) => lines(row(q)).find(l => /^AOS-\d+/.test(l.text))
    expect(origin(1)).toMatchObject({ text: 'AOS-291 · validator security', props: { dimColor: true, wrap: 'truncate-end' } })
    expect(origin(3)?.text).toBe('AOS-300 · orchestrator')
    expect(origin(4)?.text).toBe('AOS-305')
    expect(origin(5)?.text).toBe('AOS-291 · validator security')
    expect(origin(2)).toBeUndefined()
    expect(said(2).some(t => t.includes(' · '))).toBe(false)
    expect(walk(rows).filter(n => n.type === 'Link')).toHaveLength(0)

    // The age keeps its room at the row's end; a wait of a day or more is bold in the state's colour, unless dimmed.
    const aged = (q: number, text: string) => {
      const held = walk(row(q)).filter(n => n.type === 'Box' && n.props?.flexShrink === 0 && shown(n).endsWith(text))
      expect(held.length).toBeGreaterThan(0)
      expect(shown(row(q)).endsWith(text)).toBe(true)
      return lines(row(q)).find(l => l.text === text)?.props
    }
    expect(aged(1, '3h')).toMatchObject({ dimColor: true })
    expect(aged(2, '2d')).toMatchObject({ color: 'warning', weight: 'bold' })
    expect(aged(2, '2d')?.dimColor).toBeUndefined()
    expect(aged(3, '1d')).toMatchObject({ color: 'permission', weight: 'bold' })
    expect(aged(4, '1d')).toMatchObject({ dimColor: true })
    expect(aged(5, '1h')).toMatchObject({ dimColor: true })
    await ui.unmount()

    // At 60 columns the origin gives way to the brief: the issue alone. At 40 it is left out; the brief is
    // still cut at its end and the age is still there.
    const mid = await $.ui.mount({ ...BAND, surface, props: { ...BAND.props, bodyColumns: 60 } })
    const at60 = miniRows(ownPart(await mid.drawn())).find(r => r.props?.key === 'band-row:1')!
    expect(lines(at60).filter(l => /^AOS-\d+/.test(l.text)).map(l => l.text)).toEqual(['AOS-291'])
    await mid.unmount()
    const narrow = await $.ui.mount({ ...BAND, surface, props: { ...BAND.props, bodyColumns: 40 } })
    const at40 = miniRows(ownPart(await narrow.drawn()))
    expect(at40).toHaveLength(5)
    for (const r of at40) {
      expect(lines(r).filter(l => /^AOS-\d+/.test(l.text))).toHaveLength(0)
      expect(lines(firstOf(r, 'Button'))[0]!.props).toMatchObject({ wrap: 'truncate-end' })
    }
    const cut = at40.find(r => r.props?.key === 'band-row:2')!
    expect(firstOf(cut, 'Button')!.props?.label).toBe(`● Q2 ${long}`)
    expect(walk(cut).find(n => n.type === 'Box' && n.props?.flexShrink === 0 && shown(n).endsWith('2d'))).toBeDefined()
    await narrow.press({ key: 'questions-band' })
    await narrow.unmount()
  }
})

test('band: mini story', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(w, [HOUR, ASK('Waiting?')], [HOUR, ASK('Gate?', { gate: true })], [HOUR, ASK('Answered?')], [HOUR, ASK('Hand-edited?')])
    await answer(w.host() as never, 3, 'Keep it')
    tamper(w, 4)
    await boot($, w)
    const ui = await $.ui.mount({ ...BAND, surface })
    await ui.press({ key: 'questions-band' })
    const rows = miniRows(ownPart(await ui.drawn()))
    const told = [
      { q: 1, step: 'you', label: 'waiting on you', dots: '✓✓●··', color: 'warning', hex: STORY_COLOR.warning },
      { q: 2, step: 'you', label: 'gate — answer in the prompt', dots: '✓✓●··', color: 'permission', hex: STORY_COLOR.permission },
      { q: 3, step: 'answered', label: 'answered — Marvin acting', dots: '✓✓✓●·', color: 'success', hex: STORY_COLOR.success },
      { q: 4, step: 'asked', label: 'not opened here', dots: '✓●···', color: 'error', hex: STORY_COLOR.error },
    ]
    for (const t of told) {
      const r = rows.find(x => x.props?.key === `band-row:${t.q}`)!
      const svgs = walk(r).filter(n => n.type === 'Svg')
      const dotted = walk(r).filter(n => n.type === 'Text' && shown(n) === t.dots)
      if (RICH(surface)) {
        // Five dots and no label, small enough for a line of text; `alt` names the step and the state.
        expect(svgs).toHaveLength(1)
        const { source, alt, width, height } = svgs[0]!.props as { source: string; alt: string; width: number; height: number }
        expect(alt).toBe(`Step ${STORY.indexOf(t.step as never) + 1} of 5: ${t.step} — ${t.label}`)
        expect(source.startsWith('<svg ')).toBe(true)
        expect(source.length).toBeLessThanOrEqual(1024)
        expect(source).not.toContain('<text')
        expect(source).toContain(t.hex!)
        expect({ width, height }).toEqual({ width: MINI_SIZE.width, height: MINI_SIZE.height })
        expect(dotted).toHaveLength(0)
        // The drawing is beside the row's Button, never inside it (a Button takes only words).
        expect(walk(firstOf(r, 'Button')).filter(n => n.type === 'Svg')).toHaveLength(0)
      } else {
        // The same story as text: done ✓, the current step ● in the state's colour, the steps ahead ·.
        expect(svgs).toHaveLength(0)
        expect(dotted).toHaveLength(1)
        expect(lines(dotted[0]).find(l => l.text === '●')?.props).toMatchObject({ color: t.color })
        expect(walk(r).find(n => n.type === 'Box' && n.props?.flexShrink === 0 && shown(n).includes(t.dots))).toBeDefined()
      }
    }
    await ui.press({ key: 'questions-band' })
    await ui.unmount()
  }
})

test('band: row opens pane', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seed(w, ASK('One?'), ASK('Two?'), ASK('Three?', { gate: true }))
    const h = await boot($, w)
    const band = await $.ui.mount({ ...BAND, surface })
    const pane = await $.ui.mount({ ...PANE, surface })
    const context = async (brief: string) => (await pane.find({ text: new RegExp(`Context for ${brief}\\?`) })) !== undefined
    await band.press({ key: 'questions-band' })
    expect(h.opened).toEqual([])

    // A row opens the full pane, titled, with that question expanded.
    await band.press({ key: 'band-q:2' })
    expect(h.opened).toEqual([ID])
    expect(h.titles).toEqual(['Questions'])
    expect(h.panes.has(ID)).toBe(true)
    expect(await context('Two')).toBe(true)
    expect(await pane.find({ type: 'Input', key: 'answer:2' })).toBeDefined()

    // The same row again keeps it expanded: a row never folds what it opened.
    await band.press({ key: 'band-q:2' })
    expect(await context('Two')).toBe(true)
    expect(await pane.find({ type: 'Input', key: 'answer:2' })).toBeDefined()

    // Another row moves the expansion to its own question (a gate: read-only there, as in the pane).
    await band.press({ key: 'band-q:3' })
    expect(await context('Three')).toBe(true)
    expect(await context('Two')).toBe(false)
    expect(await pane.find({ type: 'Input' })).toBeUndefined()

    // `open pane` opens it and changes nothing in it.
    const opens = h.opened.length
    await band.press({ key: 'questions-open' })
    expect(h.opened.length).toBe(opens + 1)
    expect(h.opened.every(id => id === ID)).toBe(true)
    expect(await context('Three')).toBe(true)

    // A row whose question was resolved meanwhile opens the pane, which says so; the row is gone at the refresh.
    w.files.delete(w.q(MAIN, 1))
    await band.press({ key: 'band-q:1' })
    expect(await pane.find({ text: 'Q1 is already resolved; nothing was sent.' })).toBeDefined()
    expect(miniRows(ownPart(await band.drawn())).map(r => r.props?.key)).toEqual(['band-row:2', 'band-row:3'])
    // The band stays as the person left it: opening the pane does not fold it.
    expect((await bandState(band)).mark).toBe('▾')

    await band.press({ key: 'questions-band' })
    await pane.unmount()
    await band.unmount()
  }
})

test('band: cap', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(w, ...[1, 2, 3, 4, 5, 6, 7].map(n => [n * HOUR, ASK(`Asked ${n}?`)] as [number, OpenInput]))
    const h = await boot($, w)
    const drawnAt = async (maxRows: number) => {
      const ui = await $.ui.mount({ ...BAND, surface, props: { ...BAND.props, maxRows, scroll: { offset: 0, bodyRows: Math.max(1, maxRows - 1) } } })
      const part = ownPart(await ui.drawn())
      const more = (await ui.find({ key: 'questions-more' })) as Drawn | undefined
      const out = { keys: miniRows(part).map(r => r.props?.key), more: more === undefined ? null : shown(more) || more.props?.label }
      return { ui, part, ...out }
    }
    const first = await $.ui.mount({ ...BAND, surface })
    await first.press({ key: 'questions-band' })
    await first.unmount()

    // Seven questions: the five most pressing (here the longest waits), then one row for the rest.
    const ten = await drawnAt(10)
    expect(ten.keys).toEqual([7, 6, 5, 4, 3].map(n => `band-row:${n}`))
    expect(ten.more).toBe('+2 more — open pane')
    // The header, the rows and the `+N more` row are the unfolded column's lines, in that order.
    const column = walk(ten.part).find(n => n.type === 'Box' && n.props?.flexDirection === 'column')!
    expect(column.children).toHaveLength(7)
    expect(walk(column.children![6]).some(n => n.type === 'Button' && n.props?.key === 'questions-more')).toBe(true)
    // The `+N more` row opens the pane.
    await ten.ui.press({ key: 'questions-more' })
    expect(h.opened).toEqual([ID])
    await ten.ui.unmount()

    // Never more than the band's rows less two (the header and the `+N more` row).
    for (const [maxRows, shownRows] of [[6, 4], [5, 3], [3, 1], [2, 0]] as const) {
      const cut = await drawnAt(maxRows)
      expect(cut.keys).toEqual([7, 6, 5, 4, 3].slice(0, shownRows).map(n => `band-row:${n}`))
      expect(cut.more).toBe(`+${7 - shownRows} more — open pane`)
      await cut.ui.unmount()
    }
    // One row for the whole band: the header alone, which still offers `open pane`.
    const one = await drawnAt(1)
    expect(one.keys).toEqual([])
    expect(one.more).toBeNull()
    expect(await one.ui.find({ key: 'questions-open' })).toBeDefined()
    await one.ui.unmount()

    // Five questions or fewer fit: no `+N more` row.
    const few = new World([MAIN])
    await seedAged(few, ...[1, 2, 3, 4, 5].map(n => [n * HOUR, ASK(`Asked ${n}?`)] as [number, OpenInput]))
    await boot($, few)
    const all = await drawnAt(10)
    expect(all.keys).toEqual([5, 4, 3, 2, 1].map(n => `band-row:${n}`))
    expect(all.more).toBeNull()
    await all.ui.press({ key: 'questions-band' })
    await all.ui.unmount()
  }
})

for (const tier of ['prepend', 'append'] as const) {
  test(`band: unfolded, shared order (progress ${tier === 'prepend' ? 'above' : 'below'} marvin)`, { plugins: [progressStub(tier)] }, async ($, on) => {
    const boot = harness(on)
    on('ui.render', () => ({ type: 'engine', ref: 0 }))
    for (const surface of SURFACES) {
      const w = new World([MAIN])
      await seedAged(w, [2 * HOUR, ASK('One?')], [HOUR, ASK('Two?')])
      await boot($, w)
      const ui = await $.ui.mount({ ...BAND, surface })
      await ui.press({ key: 'questions-band' })
      // One chain (2.1.318): only a segment drawn beneath marvin (`append`) shares marvin's first line.
      unfoldedOrder(await ui.drawn(), '❓ 2 waiting · oldest 2h', ['P-SEG'], [1, 2], tier === 'append')
      await ui.unmount()
      const narrow = await $.ui.mount({ ...BAND, surface, props: { ...BAND.props, bodyColumns: 40 } })
      unfoldedOrder(await narrow.drawn(), '❓ 2 waiting · oldest 2h', ['P-SEG'], [1, 2], tier === 'append')
      await narrow.press({ key: 'questions-band' })
      await narrow.unmount()
    }
  })
}

for (const progressSeat of SEATS) {
  for (const otherSeat of SEATS) {
    const plugins = [{ ...progressListStub, tier: progressSeat }, { ...otherStub, tier: otherSeat }]
    test(`band: unfolded, progress, other, ❓ with marvin-progress seated ${progressSeat} and another plugin ${otherSeat}`, { plugins }, async ($, on) => {
      const boot = harness(on)
      on('ui.render', () => ({ type: 'engine', ref: 0 }))
      for (const surface of SURFACES) {
        const w = new World([MAIN])
        await seedAged(w, [2 * HOUR, ASK('One?')], [HOUR, ASK('Two?')])
        await boot($, w)
        const ui = await $.ui.mount({ ...BAND, surface })
        await ui.press({ key: 'questions-band' })
        const tree = await ui.drawn()
        unfoldedOrder(tree, '❓ 2 waiting · oldest 2h', ['P-SEG', 'O-SEG'], [1, 2])
        const rows = stacked(tree)
        if (rows === undefined) {
          const all = leaves(tree)
          expect(all.indexOf('P-SEG')).toBeLessThan(all.indexOf(UNFOLDED('❓ 2 waiting · oldest 2h')))
        } else expect(rows.map(r => r.plugin)).toEqual(['marvin-progress', 'other', 'marvin'])
        await ui.press({ key: 'questions-band' })
        await ui.unmount()
      }
    })
  }
}

test('band: the age moves on while the list does not change, and the minute timer stops when nothing waits', async ($, on) => {
  // mock.clock answers clock.now and runs the timers here.
  const boot = harness(on, ['clock.now'])
  let draws = 0
  on('ui.render', ($: any, e: any) => {
    draws += 1
    const { Text } = $.ui.resolve(e)
    return <Text>beneath</Text>
  })
  const start = Date.UTC(2026, 10, 26, 14, 3, 27)
  const clock = mock.clock(on, { now: start })
  const w = new World([MAIN])
  w.now = start
  // Asked by another session in this checkout: this session keeps no pickup poll for them, so only the beat runs.
  const asker = w.session(MAIN, 'session-X')
  await seedAged(asker, [58 * MIN, ASK('Waiting?')], [10 * MIN, ASK('Newer?')])
  // Not named `h`: this scope draws JSX, whose factory that is.
  const engine = await boot($, w)
  const listings = () => w.runs.filter(r => r.argv.join(' ') === 'git rev-parse --show-toplevel').length
  const band = await $.ui.mount({ ...BAND, surface: 'terminal' })
  await band.press({ key: 'questions-band' })
  const ages = async () => miniRows(ownPart(await band.drawn())).map(r => lines(r).pop()?.text)
  expect((await bandLine(band)).text).toBe('❓ 2 waiting · oldest 58m')
  expect(await ages()).toEqual(['58m', '10m'])

  // Five minutes on: no turn ended and the pane is closed, so nothing re-read the list; the ages moved on all the same.
  const before = listings()
  await clock.advance(5 * MIN)
  expect(listings()).toBe(before)
  expect(engine.opened).toEqual([])
  expect((await bandLine(band)).text).toBe('❓ 2 waiting · oldest 1h')
  expect(await ages()).toEqual(['1h', '15m'])
  // At least once a minute.
  let seen = draws
  await clock.advance(MIN)
  expect(draws).toBeGreaterThan(seen)

  // With nothing waiting or gating the band draws nothing of its own, and the timer is stopped: time passing draws nothing.
  w.now = clock.now()
  for (const q of [1, 2]) await answer(w.host() as never, q, 'Keep it')
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't1', reason: 'answer' } as never)
  expect(await band.find({ key: 'questions-band' })).toBeUndefined()
  seen = draws
  await clock.advance(5 * MIN)
  expect(draws).toBe(seen)

  // A new question starts it again.
  asker.now = clock.now()
  await seed(asker, ASK('Later?'))
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't2', reason: 'answer' } as never)
  expect((await bandLine(band)).text).toBe('❓ 1 waiting · oldest <1m')
  await clock.advance(3 * MIN)
  expect((await bandLine(band)).text).toBe('❓ 1 waiting · oldest 3m')
  await band.press({ key: 'questions-band' })
  await band.unmount()
})

test('pane: the ages move on while the pane is open and the list does not change', async ($, on) => {
  const boot = harness(on, ['clock.now'])
  const start = Date.UTC(2026, 10, 26, 14, 3, 27)
  const clock = mock.clock(on, { now: start })
  const w = new World([MAIN])
  w.now = start
  await seedAged(w, [58 * MIN, ASK('Waiting?')])
  await boot($, w)
  const pane = await $.ui.mount({ ...PANE, surface: 'terminal' })
  const said = async () => lines(await cardOf(pane, 1)).map(l => l.text)
  expect(await said()).toContain('58m')
  await clock.advance(5 * MIN)
  expect(await said()).toContain('1h')
  expect(await said()).not.toContain('58m')
  await pane.unmount()
})

test('pane: typing an answer is never drawn over — no draw per key, per poll or per beat, and the draft survives (AOS-457)', async ($, on) => {
  const boot = harness(on, ['clock.now'])
  const start = Date.UTC(2026, 10, 26, 14, 3, 27)
  const clock = mock.clock(on, { now: start })
  const w = new World([MAIN])
  w.now = start
  await seedAged(w, [58 * MIN, ASK('Waiting?')])
  await boot($, w)
  const listings = () => w.runs.filter(r => r.argv.join(' ') === 'git rev-parse --show-toplevel').length
  // Moves the clock on and waits for the poll's listing it starts; then a little more, for a draw that must not come.
  const polled = async (ms: number) => {
    const ran = listings()
    await clock.advance(ms)
    await eventually(() => listings() > ran)
    await eventually(() => false, 100)
  }

  await runCommand($)
  const pane = await $.ui.mount({ ...PANE, surface: 'desktop' })
  await pane.press({ key: 'q:1' })
  // Two things show a draw: the field's drawn value (a draw gives it the draft) and the age (a draw takes the clock).
  const field = async () => (await pane.find({ type: 'Input', key: 'answer:1' }))?.text
  const age = async () => lines(await cardOf(pane, 1)).map(l => l.text).find(t => /^\d+[mhd]$/.test(t))
  expect(await field()).toBe('')
  expect(await age()).toBe('58m')

  // Each keystroke draws nothing, so no draw a keystroke behind can take the newer text.
  for (const text of ['O', 'On', 'Only', 'Only in sta']) await pane.input({ key: 'answer:1', text, kind: 'change' })
  expect(await field()).toBe('')

  // Four polls that find the same list, and the minute's beat among them, while the field holds the text: no draw.
  for (let i = 0; i < 4; i++) await polled(15_000)
  expect(await field()).toBe('')
  expect(await age()).toBe('58m')

  // Emptied by hand: one draw (the age catches up), and the pane follows the beat again, so its ages move on.
  await pane.input({ key: 'answer:1', text: '', kind: 'change' })
  await eventually(async () => (await age()) === '59m')
  expect(await age()).toBe('59m')
  await clock.advance(MIN)
  await eventually(async () => (await age()) === '1h')
  expect(await age()).toBe('1h')

  // A draw for any other reason (a fold and unfold here) gives the field back what was typed, whole.
  await pane.input({ key: 'answer:1', text: 'Only in staging', kind: 'change' })
  await pane.press({ key: 'q:1' })
  await pane.press({ key: 'q:1' })
  expect(await field()).toBe('Only in staging')
  await pane.input({ key: 'answer:1', text: '', kind: 'change' })
  await pane.unmount()
  await runCommand($)
})

test('band: the oldest wait is the one the pane sorts first', () => {
  const now = Date.UTC(2026, 10, 30, 12)
  const row = (q: number, opened: string) => ({ q, brief: 'b', status: 'open' as const, trusted: true, location: 'home', opened })
  // An unparsable time counts as newest, as in the pane's order: the real wait is the oldest.
  expect(bandSummary([row(1, 'garbage'), row(2, new Date(now - 3 * 3600_000).toISOString())], now)?.text).toBe('❓ 2 waiting · oldest 3h')
})

test('band: the cap keeps two of the band\'s rows, and the origin never costs the brief its room', () => {
  expect([10, 7, 6, 5, 3, 2, 1, 0, -4].map(bandCap)).toEqual([5, 5, 4, 3, 1, 0, 0, 0, 0])
  // An engine that names no limit: five rows.
  for (const none of [undefined, null, Number.NaN, '9']) expect(bandCap(none)).toBe(5)
  expect(bandCap(6.9)).toBe(4)

  const row = { q: 1, brief: 'Which auth flow for the mobile client?', status: 'open', trusted: true, location: 'home', opened: '2026-11-26T14:03:27.000Z' } as const
  const whole = { ...row, issue: 'AOS-291', issueTitle: 'Questions pane', step: 'validate', agent: 'marvin:validator-security' } as const
  // The issue and the agent while the brief keeps 24 cells (or its own length, when shorter); else the issue; else nothing.
  expect(originFor(whole, 80)).toBe('AOS-291 · validator security')
  expect(originFor(whole, 54)).toBe('AOS-291 · validator security')
  expect(originFor(whole, 53)).toBe('AOS-291')
  expect(originFor(whole, 33)).toBe('AOS-291')
  expect(originFor(whole, 32)).toBe('')
  expect(originFor({ ...whole, brief: 'One?' }, 34)).toBe('AOS-291 · validator security')
  // Either part alone, and none: never `undefined`, and never the issue's title or the step.
  expect(originFor({ ...row, agent: 'orchestrator' }, 80)).toBe('orchestrator')
  expect(originFor({ ...row, agent: 'orchestrator' }, 30)).toBe('')
  expect(originFor({ ...row, issue: 'AOS-7' }, 80)).toBe('AOS-7')
  expect(originFor(row, 80)).toBe('')
  expect(originFor({ ...whole, issue: undefined }, 80)).toBe('validator security')
})

test('band: kept() drops only the engine node and nothing; strings, numbers and arrays from another mod stay', () => {
  expect(kept({ type: 'engine', ref: 0 })).toBeNull()
  for (const nothing of [null, undefined, false]) expect(kept(nothing)).toBeNull()
  for (const other of ['other-mod', 7, [1, 2], { type: 'Text' }]) expect(kept(other)).toBe(other)
})

test('band: two overlapping presses of a row leave its question expanded', async ($, on) => {
  const boot = harness(on)
  beneath(on)
  // Holds one read of the expanded question (the `at`-th since it was armed) until `release`: where the first
  // press is paused while the second runs whole. What is read once released is the value as it then stands.
  let seen = 0
  let at = 0
  let release = () => {}
  let reached = () => {}
  ;(on as any)('state.get', async (_: unknown, e: { key?: string }, next: (e: unknown) => unknown) => {
    if (e.key === 'questions.expanded' && ++seen === at) {
      reached()
      await new Promise<void>(go => (release = go))
    }
    return next(e)
  })
  const expandedTwo = async (surface: (typeof BAND_SURFACES)[number]) => {
    const pane = await $.ui.mount({ ...PANE, surface })
    const isExpanded = (await pane.find({ type: 'Input', key: 'answer:2' })) !== undefined
    await pane.unmount()
    return isExpanded
  }
  for (const surface of BAND_SURFACES) {
    // hold 0: the two presses together, nothing paused. hold N: the first paused at its Nth read of the
    // expanded question (one of them is where it would decide to fold) while the second opens the question.
    for (const hold of [0, 1, 2, 3, 4, 5]) {
      const w = new World([MAIN])
      await seed(w, ASK('One?'), ASK('Two?'))
      await boot($, w)
      const band = await $.ui.mount({ ...BAND, surface })
      await band.press({ key: 'questions-band' })
      seen = 0
      at = hold
      const paused = new Promise<void>(yes => (reached = yes))
      const first = band.press({ key: 'band-q:2' })
      if (hold > 0) await Promise.race([paused, first])
      // Only the first press is ever paused: past this point no read is held.
      at = 0
      await band.press({ key: 'band-q:2' })
      release()
      await first
      expect({ surface, hold, isExpanded: await expandedTwo(surface) }).toEqual({ surface, hold, isExpanded: true })
      await band.press({ key: 'questions-band' })
      await band.unmount()
    }
  }
})

// ── the pane as a desktop widget ─────────────────────────────────────────────

/**
 * The pane's render input in a widget's seat. `placement: 'widget'` and `anchoredEdges` are from Claude Code
 * 2.1.330; an older engine's types name neither, so the props are spelled loosely (the mount takes them as given).
 */
const widget = (anchoredEdges?: readonly string[], over: Record<string, unknown> = {}): any => ({
  ...PANE,
  props: { ...PANE.props, placement: 'widget', bodyColumns: 36, ...(anchoredEdges === undefined ? {} : { anchoredEdges }), ...over },
})

const keyed = (tree: unknown, key: string): Drawn | undefined => walk(tree).find(n => n.props?.key === key)

/** The glance's one-line rows, in the order drawn. */
const glanceRows = (tree: unknown): Drawn[] => walk(tree).filter(n => n.type === 'Box' && /^glance-row:\d+$/.test(String(n.props?.key ?? '')))

/** A drawn tree as one string, to compare two drawings by: every element, prop and word, a handler's own number left out (each draw mints new ones). */
const look = (tree: unknown): string => JSON.stringify(tree, (name, value) => (name === 'handle' ? 0 : value))

/** What a person would have to click, and what only the full pane draws. */
const NOT_A_GLANCE = ['Button', 'Input', 'Link', 'Markdown', 'Svg', 'Select']

test('widget: glance', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(
      w,
      [3 * HOUR, ASK('Which auth flow?', ORIGIN)],
      [2 * DAY, ASK('Ship the docs now?')],
      [26 * HOUR, ASK('Cut the release?', { gate: true })],
      [5 * MIN, ASK('Rename the atom?')],
      [HOUR, ASK('Keep the CSV export?')],
      [4 * HOUR, ASK('Re-run at max?', { gate: true })],
      [30 * HOUR, ASK('Long answered?')],
      [HOUR, ASK('Hand-edited?')],
    )
    await answer(w.host() as never, 7, 'Keep it')
    tamper(w, 8)
    await boot($, w)
    // A question expanded in the full pane, with a draft typed: none of it reaches the glance.
    const full = await $.ui.mount({ ...PANE, surface })
    await full.press({ key: 'q:1' })
    await full.input({ key: 'answer:1', text: 'Only in stag', kind: 'change' })
    expect(await full.find({ type: 'Input', key: 'answer:1' })).toBeDefined()
    await full.unmount()

    const ui = await $.ui.mount({ ...widget([]), surface })
    const tree = await ui.drawn()
    // The counts, each in its state's colour. What waits on the person leads, and stands out; the oldest
    // wait is beside it, highlighted once it is a day or more.
    const head = keyed(tree, 'glance-head')!
    expect(lines(head).map(l => l.text)).toEqual(['4 waiting · 2 gates', '4 waiting', ' · ', '2 gates', 'oldest 2d'])
    const chip = (part: Drawn | undefined, text: string) => lines(part).find(l => l.text === text)?.props
    expect(chip(head, '4 waiting')).toMatchObject({ color: 'warning', weight: 'semibold' })
    expect(chip(head, '2 gates')).toMatchObject({ color: 'permission', weight: 'semibold' })
    expect(chip(head, 'oldest 2d')).toMatchObject({ color: 'warning', weight: 'bold' })
    // What waits on nobody is counted too, dimmed, on the last line: one line, cut at its end if it must be.
    const rest = keyed(tree, 'glance-rest')
    expect(shown(rest)).toBe('1 answered · 1 not opened here')
    expect(chip(rest, '1 answered')).toMatchObject({ color: 'success', dimColor: true })
    expect(chip(rest, '1 not opened here')).toMatchObject({ color: 'error', dimColor: true })
    expect(chip(rest, '1 answered · 1 not opened here')).toMatchObject({ wrap: 'truncate-end' })

    // The three questions that have waited longest, the longest first: one line each.
    const rows = glanceRows(tree)
    expect(rows.map(r => r.props?.key)).toEqual(['glance-row:2', 'glance-row:1', 'glance-row:5'])
    expect(rows.map(shown)).toEqual(['● Q2 Ship the docs now?2d', '● Q1 Which auth flow?3h', '● Q5 Keep the CSV export?1h'])
    const first = lines(rows[0])
    expect(first.find(l => l.text === '●')?.props).toMatchObject({ color: 'warning' })
    expect(first.find(l => l.text === ' Q2 ')?.props).toMatchObject({ weight: 'semibold' })
    expect(first.find(l => l.text === '● Q2 Ship the docs now?')?.props).toMatchObject({ wrap: 'truncate-end' })
    expect(first.find(l => l.text === '2d')?.props).toMatchObject({ color: 'warning', weight: 'bold' })
    expect(lines(rows[1]).find(l => l.text === '3h')?.props).toMatchObject({ dimColor: true })
    // Six wait or gate, three are listed.
    expect(shown(keyed(tree, 'glance-more'))).toBe('+3 more')
    expect(shown(keyed(tree, 'glance-foot'))).toBe('+3 more1 answered · 1 not opened here')
    expect(shown(tree)).toBe(`${shown(head)}${rows.map(shown).join('')}${shown(keyed(tree, 'glance-foot'))}`)

    // Nothing to click (a click may not reach a widget), and nothing of the full pane: no card, no detail.
    expect(walk(tree).filter(n => NOT_A_GLANCE.includes(n.type))).toHaveLength(0)
    expect(keyed(tree, 'questions-head')).toBeUndefined()
    expect(walk(tree).some(n => /^(row|q|opt|answer):/.test(String(n.props?.key ?? '')))).toBe(false)
    expect(shown(tree)).not.toContain('Context for')
    expect(shown(tree)).not.toContain('Only in stag')
    await ui.unmount()

    // Fewer than three waiting: gates fill the rows, the longest wait first, each with a gate's mark.
    const few = new World([MAIN])
    await seedAged(few, [HOUR, ASK('Gate one?', { gate: true })], [2 * HOUR, ASK('Waiting?')], [3 * HOUR, ASK('Gate two?', { gate: true })], [4 * HOUR, ASK('Gate three?', { gate: true })])
    await boot($, few)
    const filled = await $.ui.mount({ ...widget([]), surface })
    const filledTree = await filled.drawn()
    expect(glanceRows(filledTree).map(shown)).toEqual(['● Q2 Waiting?2h', '◆ Q4 Gate three?4h', '◆ Q3 Gate two?3h'])
    expect(lines(glanceRows(filledTree)[1]).find(l => l.text === '◆')?.props).toMatchObject({ color: 'permission' })
    expect(shown(keyed(filledTree, 'glance-head'))).toBe('1 waiting · 3 gatesoldest 2h')
    expect(lines(keyed(filledTree, 'glance-head')).find(l => l.text === 'oldest 2h')?.props).toMatchObject({ dimColor: true })
    expect(shown(keyed(filledTree, 'glance-foot'))).toBe('+1 more')
    expect(keyed(filledTree, 'glance-rest')).toBeUndefined()
    await filled.unmount()

    // Gates only: they are listed, and no oldest wait is claimed (as the pane's header and the band say it).
    const gates = new World([MAIN])
    await seedAged(gates, [HOUR, ASK('Gate one?', { gate: true })], [26 * HOUR, ASK('Gate two?', { gate: true })])
    await boot($, gates)
    const gated = await $.ui.mount({ ...widget([]), surface })
    const gatedTree = await gated.drawn()
    expect(glanceRows(gatedTree).map(shown)).toEqual(['◆ Q2 Gate two?1d', '◆ Q1 Gate one?1h'])
    expect(lines(glanceRows(gatedTree)[0]).find(l => l.text === '1d')?.props).toMatchObject({ color: 'permission', weight: 'bold' })
    expect(shown(keyed(gatedTree, 'glance-head'))).toBe('2 gates')
    expect(shown(gatedTree)).not.toContain('oldest')
    // Nothing more waits and nothing else is counted: no last line.
    expect(keyed(gatedTree, 'glance-foot')).toBeUndefined()
    await gated.unmount()

    // Nothing waiting or gated (an answered question is Marvin's to act on): one calm line, and nothing else.
    const idle = new World([MAIN])
    await seedAged(idle, [HOUR, ASK('Done?')])
    await answer(idle.host() as never, 1, 'Keep it')
    await boot($, idle)
    for (const edges of [[], ['bottom', 'right']]) {
      const quiet = await $.ui.mount({ ...widget(edges), surface })
      const quietTree = await quiet.drawn()
      expect(lines(quietTree)).toEqual([{ text: 'Nothing waiting on you.', props: { dimColor: true } }])
      expect(walk(quietTree).filter(n => NOT_A_GLANCE.includes(n.type))).toHaveLength(0)
      await quiet.unmount()
    }
    const empty = new World([MAIN])
    await boot($, empty)
    const none = await $.ui.mount({ ...widget([]), surface })
    expect(shown(await none.drawn())).toBe('Nothing waiting on you.')
    await none.unmount()
  }
})

test('widget: rail and corner', async ($, on) => {
  const boot = harness(on)
  const brief = `Should the mobile client keep the device-code flow ${'and every fallback it has today '.repeat(3)}or move?`
  const seats = [
    // The session rail (the column beside the chat), and what reads as it: no edges named, or none of the four.
    { edges: [], form: 'rail' },
    { edges: undefined, form: 'rail' },
    { edges: ['middle'], form: 'rail' },
    // Anchored on an edge of the chat area (a corner, or stacked on another widget there): it lies over the chat.
    { edges: ['bottom', 'right'], form: 'corner' },
    { edges: ['right'], form: 'corner' },
    { edges: ['bottom', 'left'], form: 'corner' },
    { edges: ['top', 'middle', 'right'], form: 'corner' },
  ] as const
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(w, [3 * HOUR, ASK(brief)], [2 * HOUR, ASK('Two?')], [HOUR, ASK('Three?')], [MIN, ASK('Four?')], [5 * HOUR, ASK('Done?')])
    await answer(w.host() as never, 5, 'Keep it')
    await boot($, w)
    for (const seat of seats) {
      const ui = await $.ui.mount({ ...widget(seat.edges, { bodyColumns: 28 }), surface })
      const tree = await ui.drawn()
      const said = { seat: seat.edges, surface }

      // Both seats lay out the same three one-line rows. A brief too long for the seat is cut at its end; the
      // age keeps its room (a Box that does not shrink, beside the brief's that does).
      const rows = glanceRows(tree)
      expect(rows.map(r => r.props?.key)).toEqual(['glance-row:1', 'glance-row:2', 'glance-row:3'])
      for (const row of rows) expect(row.props).toMatchObject({ flexDirection: 'row', justifyContent: 'space-between' })
      const cut = lines(rows[0]).find(l => l.text === `● Q1 ${brief}`)
      expect(cut?.props).toMatchObject({ wrap: 'truncate-end' })
      expect(walk(rows[0]).find(n => n.type === 'Box' && n.props?.flexShrink === 1 && shown(n) === `● Q1 ${brief}`)).toBeDefined()
      expect(walk(rows[0]).find(n => n.type === 'Box' && n.props?.flexShrink === 0 && shown(n) === '3h')).toBeDefined()
      // The first line is the same in every seat: the counts at its start, the oldest wait held at its end, and
      // where the seat is too narrow for both the oldest wait moves under the counts (neither is ever cut).
      const head = keyed(tree, 'glance-head')!
      expect(head.props).toMatchObject({ flexDirection: 'row', flexWrap: 'wrap', justifyContent: 'space-between' })
      expect(shown(head)).toBe('4 waitingoldest 3h')
      expect(walk(head).find(n => n.type === 'Box' && n.props?.flexShrink === 0 && shown(n) === 'oldest 3h')).toBeDefined()

      const root = keyed(tree, 'questions-glance')!
      const form = { ...said, hasFoot: keyed(tree, 'glance-foot') !== undefined, says: shown(tree).replace(brief, '…') }
      if (seat.form === 'rail') {
        // The rail has the room: a gap under the counts, and a last line for how many more wait and what else is counted.
        // (The gap is a step name, sized by each surface on its own scale; VS Code's tree carries it already in rows, and `sm` is none.)
        expect(root.props).toMatchObject({ flexDirection: 'column', rowGap: surface === 'vscode' ? 0 : 'sm' })
        expect(form).toEqual({ ...said, hasFoot: true, says: '4 waitingoldest 3h● Q1 …3h● Q2 Two?2h● Q3 Three?1h+1 more1 answered' })
        expect(keyed(tree, 'glance-foot')!.props).toMatchObject({ flexDirection: 'row', flexWrap: 'wrap', justifyContent: 'space-between' })
      } else {
        // Over the chat it is as short as it can be: no gap, no last line, only what waits on the person.
        expect(root.props).toMatchObject({ flexDirection: 'column' })
        expect(root.props?.rowGap).toBeUndefined()
        expect(form).toEqual({ ...said, hasFoot: false, says: '4 waitingoldest 3h● Q1 …3h● Q2 Two?2h● Q3 Three?1h' })
      }
      expect(walk(tree).filter(n => NOT_A_GLANCE.includes(n.type))).toHaveLength(0)
      await ui.unmount()
    }
  }
})

test('widget: dock unchanged', async ($, on) => {
  const boot = harness(on)
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(w, [3 * HOUR, ASK('Which auth flow?', ORIGIN)], [HOUR, ASK('Cut the release?', { gate: true })])
    await boot($, w)
    for (const placement of ['dock', 'inline'] as const) {
      // A seat that is no widget draws the full card pane, whatever else the props carry.
      const ui = await $.ui.mount({ ...PANE, surface, props: { ...PANE.props, placement, anchoredEdges: ['bottom', 'right'] } } as never)
      const tree = await ui.drawn()
      expect(keyed(tree, 'questions-head')).toBeDefined()
      expect(shown(keyed(tree, 'questions-head'))).toContain('1 waiting · 1 gate')
      expect(await order(ui)).toEqual(['Q1 Which auth flow?', 'Q2 Cut the release?'])
      expect(lines(await cardOf(ui, 1)).map(l => l.text)).toContain(CRUMBS)
      expect(walk(tree).filter(n => n.type === 'Svg')).toHaveLength(RICH(surface) ? 2 : 0)
      expect(keyed(tree, 'questions-glance')).toBeUndefined()
      expect(glanceRows(tree)).toHaveLength(0)
      // And it works as it did: a card expands to its options and the answer field, and folds again.
      await ui.press({ key: 'q:1' })
      expect(await ui.find({ type: 'Input', key: 'answer:1' })).toBeDefined()
      expect((await ui.findAll({ type: 'Button', text: /^(Keep|Change) it/ })).length).toBe(2)
      await ui.press({ key: 'q:1' })
      expect(await ui.find({ type: 'Input' })).toBeUndefined()
      await ui.unmount()
    }
    // The two seats draw the same tree.
    const docked = await $.ui.mount({ ...PANE, surface })
    const dockLook = look(await docked.drawn())
    await docked.unmount()
    const inline = await $.ui.mount({ ...PANE, surface, props: { ...PANE.props, placement: 'inline' } })
    expect(look(await inline.drawn())).toBe(dockLook)
    await inline.unmount()
  }
})

test('widget: old engine', async ($, on) => {
  const boot = harness(on)
  const { placement: _seat, ...unseated } = PANE.props
  for (const surface of SURFACES) {
    const w = new World([MAIN])
    await seedAged(w, [3 * HOUR, ASK('Which auth flow?', ORIGIN)], [HOUR, ASK('Cut the release?', { gate: true })])
    await boot($, w)
    const docked = await $.ui.mount({ ...PANE, surface })
    const dockTree = await docked.drawn()
    await docked.unmount()
    expect(keyed(dockTree, 'row:1')).toBeDefined()
    // An engine before 2.1.330 names no seat a widget and may name none: no `placement`, or any value that
    // is not `widget`, draws exactly what the dock draws, anchored edges or not.
    const others: Record<string, unknown>[] = [
      unseated,
      { ...unseated, anchoredEdges: [] },
      { ...PANE.props, placement: 'floating' },
      { ...PANE.props, placement: 'Widget' },
      { ...PANE.props, placement: null },
      { ...PANE.props, placement: ['widget'] },
    ]
    for (const props of others) {
      const ui = await $.ui.mount({ ...PANE, surface, props } as never)
      const tree = await ui.drawn()
      expect({ props, same: look(tree) === look(dockTree) }).toEqual({ props, same: true })
      expect(keyed(tree, 'questions-glance')).toBeUndefined()
      await ui.unmount()
    }
    // Only the engine's own word for the seat draws the glance.
    const glance = await $.ui.mount({ ...widget(), surface })
    expect(keyed(await glance.drawn(), 'questions-glance')).toBeDefined()
    await glance.unmount()
  }
})

// Stands for any plugin asking for the widget seat: what reaches the engine from its open says whether this
// engine carries the word at all (an engine before 2.1.330 drops it, and the pane opens as it always did).
const seatProbe = {
  name: 'seat-probe',
  register(on: any) {
    on('command.run', { command: 'seat-probe' }, async ($: any) => {
      await $.ui.open({ id: 'seat-probe', placement: 'widget' })
      return { text: 'opened' }
    })
  },
}

test('widget: open', { plugins: [seatProbe] }, async ($, on) => {
  const boot = harness(on)
  const w = new World([MAIN])
  await seed(w, ASK('One?'))
  let h = await boot($, w)
  await ($ as any).command.run({ command: 'seat-probe' })
  const asked = h.placements[0] === 'widget' ? 'widget' : undefined
  h = await boot($, w)
  // The one command, and the word it takes shown after its name where commands are listed.
  expect(h.commands).toEqual(['marvin-questions'])
  expect(h.hints).toEqual(['[widget]'])

  // What the open asks for: the same id and title as ever, and the widget seat only when asked.
  expect(opening()).toEqual({ id: ID, title: 'Questions' })
  expect(opening({ widget: false })).toEqual({ id: ID, title: 'Questions' })
  expect(opening({ widget: true })).toEqual({ id: ID, title: 'Questions', placement: 'widget' })

  // `/marvin-questions widget` opens the pane asking for the widget seat, through the same titled open.
  const opened = await runCommand($, 'widget')
  expect(h.opened).toEqual([ID])
  expect(h.titles).toEqual(['Questions'])
  expect(h.placements).toEqual([asked])
  expect(h.panes.has(ID)).toBe(true)
  expect(opened.text).toMatch(/widget/)

  // Already open: it asks again for the widget seat, and never closes the pane (whatever the spelling).
  for (const typed of [' Widget ', 'WIDGET']) {
    const again = await runCommand($, typed)
    expect(again.text).toMatch(/already open/)
  }
  expect(h.opened).toEqual([ID, ID, ID])
  expect(h.titles).toEqual(['Questions', 'Questions', 'Questions'])
  expect(h.placements).toEqual([asked, asked, asked])
  expect(h.closed).toEqual([])
  expect(h.panes.has(ID)).toBe(true)

  // The plain command is the toggle it was: it closes the open pane, and opens it naming no seat.
  await runCommand($)
  expect(h.closed).toEqual([ID])
  expect(h.panes.has(ID)).toBe(false)
  await runCommand($)
  expect(h.opened).toHaveLength(4)
  expect(h.placements[3]).toBeUndefined()
  // Anything else typed after the name touches nothing and says so.
  const opens = h.opened.length
  const typo = await runCommand($, 'please')
  expect(typo.text).toBe('Unknown argument "please": /marvin-questions toggles the pane; /marvin-questions widget opens it as a widget.')
  const long = await runCommand($, 'x'.repeat(60))
  expect(long.text).toContain(`"${'x'.repeat(40)}"`)
  expect(long.text).not.toContain('x'.repeat(41))
  expect(h.closed).toEqual([ID])
  expect(h.opened).toHaveLength(opens)
  expect(h.placements).toHaveLength(4)
})

test('widget: the ages move on while nothing else changes', async ($, on) => {
  const boot = harness(on, ['clock.now'])
  const start = Date.UTC(2026, 10, 26, 14, 3, 27)
  const clock = mock.clock(on, { now: start })
  const w = new World([MAIN])
  w.now = start
  await seedAged(w, [58 * MIN, ASK('Waiting?')])
  await boot($, w)
  const ui = await $.ui.mount({ ...widget([]), surface: 'desktop' })
  const said = async () => lines(await ui.drawn()).map(l => l.text)
  expect(glanceRows(await ui.drawn()).map(shown)).toEqual(['● Q1 Waiting?58m'])
  expect(await said()).toEqual(expect.arrayContaining(['oldest 58m', '58m']))
  await clock.advance(5 * MIN)
  expect(await said()).toEqual(expect.arrayContaining(['oldest 1h', '1h']))
  expect(await said()).not.toContain('58m')
  await ui.unmount()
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
  expect(await band.find({ text: /waiting/ })).toBeUndefined()

  // Asked by another session: no pickup poll of this session's own runs beside the pane's.
  const asker = w.session(MAIN, 'session-X')
  await seed(asker, ASK('Asked while the pane was open?'))
  let before = listings()
  await clock.advance(15_000)
  // The tick's refresh is under way, not awaited by the clock: wait for what it draws, then assert.
  await eventually(async () => (await band.find({ text: /^❓ 1 waiting · oldest / })) !== undefined)
  expect(listings()).toBeGreaterThan(before)
  expect(await band.find({ text: /^❓ 1 waiting · oldest / })).toBeDefined()

  await runCommand($)
  expect(h.panes.has(ID)).toBe(false)
  await seed(asker, ASK('Asked after it closed?'))
  before = listings()
  await clock.advance(45_000)
  expect(listings()).toBe(before)
  expect(await band.find({ text: /^❓ 1 waiting · oldest / })).toBeDefined()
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
  expect(await texts(band)).toContain('❓ 2 waiting · oldest <1m')

  w.current = w.root = '/not/a/repo'
  await $.turn.complete({ answer: '', durationMs: 1, isAborted: false, turnId: 't2', reason: 'answer' } as never)
  expect(await texts(band)).toContain('❓ 2 waiting · oldest <1m')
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
    expect(await texts(band)).toContain('❓ 2 waiting · oldest <1m')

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
    expect(await texts(band)).toContain('❓ 2 waiting · oldest <1m')
    expect(await pane.find({ text: /Nothing waiting on you/ })).toBeUndefined()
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

  w.current = w.root = '/not/a/repo'
  expect(await listQuestions(w.host() as never)).toEqual([])
  let thrown = false
  await listQuestionsStrict(w.host() as never).catch(() => (thrown = true))
  expect(thrown).toBe(true)
})
