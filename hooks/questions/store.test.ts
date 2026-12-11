import { expect, test } from 'claude-code/testing'

import {
  adoptQuestion,
  currentRoot,
  fingerprint,
  fleetMarker, fleetRole,
  hmacSha256Hex,
  listQuestions,
  markAnswered,
  openQuestion,
  readQuestion,
  removeUntracked,
  resolveQuestion,
  SECRET_IDS,
  secretHit,
  worktrees,
} from './store'
import { World } from './test-world'

const ASK = {
  brief: 'Which database for the cache?',
  context: 'The cache needs a store.\n\n---\nNot frontmatter: a rule in the body.\n',
  options: [
    { label: 'Redis', detail: 'Fast; one more service.' },
    { label: 'SQLite', detail: 'No service; slower writes.' },
  ],
  suggested: 2,
}

const seed = (w: World, root: string, n: number) => w.files.set(w.q(root, n), `---\nq: ${n}\n---\nseeded\n`)

test('store: numbering', async () => {
  const w = new World()
  seed(w, '/repo/main', 1)
  seed(w, '/repo/main', 3)
  w.head = ['Q5.md']
  const $ = w.host()

  expect(await openQuestion($, ASK, 'session-A')).toEqual({ q: 6 })
  expect(w.files.has(w.q('/repo/main', 6))).toBe(true)
})

test('store: numbering counts every worktree, whatever the role', async () => {
  const w = new World(['/repo/main', '/repo/wt-b'])
  seed(w, '/repo/main', 2)
  seed(w, '/repo/wt-b', 8)
  w.marker('/repo/main', 'role=child\nepic=AOS-288\n')
  const $ = w.host()

  expect(await openQuestion($, ASK, 'session-A')).toEqual({ q: 9 })
  expect(w.files.has(w.q('/repo/main', 9))).toBe(true)
  expect(w.files.has(w.q('/repo/wt-b', 9))).toBe(false)
})

test('store: concurrent numbers', async () => {
  const w = new World()
  seed(w, '/repo/main', 5)
  const other = '---\nq: 6\n---\nthe other session wrote this\n'
  let raced = false
  w.onLink = target => {
    // A rival claims 6 between this store's read of the numbers and its claim.
    if (!raced && target === w.claim(6)) {
      raced = true
      w.files.set(target, '/repo/main\n')
      w.files.set(w.q('/repo/main', 6), other)
    }
  }
  const $ = w.host()

  expect(await openQuestion($, ASK, 'session-A')).toEqual({ q: 7 })
  expect(raced).toBe(true)
  expect(w.files.get(w.q('/repo/main', 6))).toBe(other)
  expect((await readQuestion($, 7))?.brief).toBe(ASK.brief)
  expect(w.files.has(w.claim(7))).toBe(true)
  expect([...w.files.keys()].filter(f => f.endsWith('.tmp'))).toEqual([])
})

test('store: concurrent numbers across two worktrees', async () => {
  const w = new World(['/repo/main', '/repo/wt-b'])
  seed(w, '/repo/main', 5)
  const rival = '---\nq: 6\n---\nwritten in wt-b\n'
  let raced = false
  w.onLink = target => {
    // The session in wt-b wins 6 in the shared claim folder first, then writes its own file.
    if (!raced && target === w.claim(6)) {
      raced = true
      w.files.set(target, '/repo/wt-b\n')
      w.files.set(w.q('/repo/wt-b', 6), rival)
    }
  }
  const $ = w.host()

  expect(await openQuestion($, ASK, 'session-A')).toEqual({ q: 7 })
  expect(raced).toBe(true)
  expect(w.files.has(w.q('/repo/main', 6))).toBe(false)
  expect(w.files.get(w.q('/repo/wt-b', 6))).toBe(rival)
  expect(w.files.has(w.q('/repo/main', 7))).toBe(true)
  expect(w.runs.some(r => r.argv[0] === 'ln' && r.argv[r.argv.length - 1] === w.claim(7))).toBe(true)
  expect([...w.files.keys()].filter(f => f.endsWith('.tmp'))).toEqual([])
})

test('store: a claimed number is never reused', async () => {
  const w = new World(['/repo/main', '/repo/wt-b'])
  w.files.set(w.claim(9), '/repo/wt-b\n')
  w.current = w.root = '/repo/wt-b'
  const $ = w.host()

  expect(await openQuestion($, ASK, 'session-B')).toEqual({ q: 10 })
  expect(w.files.has(w.q('/repo/wt-b', 10))).toBe(true)
})

test('store: oversized numbers are ignored', async () => {
  const w = new World()
  seed(w, '/repo/main', 2)
  w.files.set('/repo/main/.marvin/questions/Q999999999999999999999.md', '---\nq: 1\n---\n')
  w.files.set('/repo/main/.marvin/questions/Q1000000.md', '---\nq: 1\n---\n')
  w.files.set(w.claim(1e21), 'x\n')
  w.head = ['Q12345678.md']
  const $ = w.host()

  expect(await openQuestion($, ASK, 'session-A')).toEqual({ q: 3 })
  expect((await listQuestions($)).map(x => x.q)).toEqual([2, 3])
  expect(await readQuestion($, 1e21)).toBe(null)
  expect(await resolveQuestion($, 1000000)).toEqual({ resolved: 'gone' })
})

test('store: fingerprint', async () => {
  const w = new World()
  const $ = w.host()
  const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }
  const path = w.q('/repo/main', q)
  const text = w.files.get(path)!

  expect((await readQuestion($, q))?.trusted).toBe(true)
  expect(w.storeData.get('questions.fpKey')).toMatch(/^[0-9a-f]{64}$/)

  w.files.set(path, text.replace('needs a store', 'needs a stork'))
  expect((await readQuestion($, q))?.trusted).toBe(false)

  w.files.set(path, text.replace(/^fp: .*\n/m, ''))
  const unsigned = await readQuestion($, q)
  expect(unsigned?.trusted).toBe(false)
  expect(unsigned?.fp).toBe('')

  // The fingerprint covers the file less its fp line, under the stored key.
  w.files.set(path, text)
  const fp = (await readQuestion($, q))!.fp
  expect(await fingerprint($, text.replace(/^fp: .*\n/m, ''))).toBe(fp)
})

test('store: HMAC-SHA256 matches RFC 4231 test case 2', async () => {
  const key = new TextEncoder().encode('Jefe')
  expect(await hmacSha256Hex(key, 'what do ya want for nothing?')).toBe(
    '5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843',
  )
})

test('store: secret refusal', async () => {
  const w = new World()
  const $ = w.host()
  const token = `ghp_${'a1B2c3D4e5'.repeat(2)}xYz9`
  const out = await openQuestion($, { ...ASK, context: `Use ${token} to push.` }, 'session-A')

  expect(out).toEqual({ refused: 'ghp_' })
  expect(JSON.stringify(out)).not.toContain(token)
  expect(w.writes).toEqual([])
})

test('store: secret refusal covers the brief and every option', async () => {
  const w = new World()
  const $ = w.host()
  const inDetail = { ...ASK, options: [ASK.options[0]!, { label: 'Keys', detail: 'AKIAABCDEFGHIJKLMNOP' }] }

  expect(await openQuestion($, inDetail, 'session-A')).toEqual({ refused: 'AKIA' })
  expect(await openQuestion($, { ...ASK, brief: 'Set Password = hunter2?' }, 'session-A')).toEqual({
    refused: 'password|secret|token',
  })
  expect(w.writes).toEqual([])
})

test('store: secretHit names each pattern', () => {
  expect(secretHit(`key sk-${'A'.repeat(16)}`)).toBe('sk-')
  expect(secretHit(`ghp_${'b'.repeat(20)}`)).toBe('ghp_')
  expect(secretHit('xoxb-123')).toBe('xox')
  expect(secretHit('AKIAABCDEFGHIJKLMNOP')).toBe('AKIA')
  expect(secretHit('-----BEGIN RSA PRIVATE KEY-----')).toBe('private key')
  expect(secretHit('TOKEN: abc')).toBe('password|secret|token')
  expect(secretHit('sk-short and ghp_short and a token')).toBe(null)
})

// Each token is built from pieces, so the agentic lint (which scans hooks/) never sees a whole one here.
test('store: secretHit names the broadened patterns', () => {
  expect(secretHit(`${'github'}_pat_${'x1_'.repeat(8)}`)).toBe('github_pat_')
  expect(secretHit(`${'gl'}pat-${'Ab1'.repeat(7)}`)).toBe('glpat-')
  expect(secretHit(`${'xo'}xp-${'9'.repeat(12)}`)).toBe('xox')
  expect(secretHit(`${'AI'}za${'abcde'.repeat(7)}`)).toBe('AIza')
  expect(secretHit(`${'ey'}J${'a'.repeat(10)}.${'ey'}J${'b'.repeat(10)}.${'c'.repeat(10)}`)).toBe('jwt')
  expect(secretHit(`${'gl'}pat-short and ${'AI'}za-short and ${'ey'}J.x.y`)).toBe(null)
})

// The hooks test runtime has no fs, so the file itself is read by scripts/test-agentic-lint.sh, which
// compares its ids with this list's; this test pins the id set the file's header names.
test('store: secret patterns match scripts/lib/secret-patterns.txt ids', () => {
  expect([...SECRET_IDS].sort()).toEqual(['AIza', 'AKIA', 'assign', 'ghp_', 'github_pat_', 'glpat-', 'jwt', 'pem', 'sk-', 'xox'])
  expect(new Set(SECRET_IDS).size).toBe(SECRET_IDS.length)
})

test('store: answer round-trip', async () => {
  const w = new World()
  const $ = w.host()
  const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }
  const head = 'Pick "x":\n  y\t# not a comment: \\n stays literal\r\n'
  const answer = head + 'é—✓'.repeat(Math.ceil((2000 - head.length) / 3)).slice(0, 2000 - head.length)
  expect(answer.length).toBe(2000)

  expect(await markAnswered($, q, answer)).toBe('ok')
  const read = await readQuestion($, q)
  expect(read?.answered).toBe(answer)
  expect(read?.status).toBe('answered')
  expect(read?.answeredAt).toBe('2026-11-26T14:03Z')
  expect(read?.trusted).toBe(true)
  expect(read?.context).toBe(ASK.context)
  expect(read?.options).toEqual(ASK.options)
})

test('store: markAnswered refuses a gate, a tampered file and a missing one', async () => {
  const w = new World()
  const $ = w.host()
  const gate = (await openQuestion($, { ...ASK, gate: true }, 'session-A')) as { q: number }
  const open = (await openQuestion($, ASK, 'session-A')) as { q: number }
  const gateText = w.files.get(w.q('/repo/main', gate.q))!
  expect((await readQuestion($, gate.q))?.status).toBe('gate')

  expect(await markAnswered($, gate.q, 'yes')).toBe('gate')
  expect(w.files.get(w.q('/repo/main', gate.q))).toBe(gateText)

  const tampered = w.files.get(w.q('/repo/main', open.q))!.replace('Redis', 'Valkey')
  w.files.set(w.q('/repo/main', open.q), tampered)
  expect(await markAnswered($, open.q, 'yes')).toBe('untrusted')
  expect(w.files.get(w.q('/repo/main', open.q))).toBe(tampered)

  expect(await markAnswered($, 99, 'yes')).toBe('gone')
})

test('store: a second answer replaces the first', async () => {
  const w = new World()
  const $ = w.host()
  const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }

  expect(await markAnswered($, q, 'first')).toBe('ok')
  expect(await markAnswered($, q, 'second')).toBe('ok')
  expect((await readQuestion($, q))?.answered).toBe('second')
})

test('store: open records who asked, when, the epic and the worktree', async () => {
  const w = new World(['/repo/main'])
  w.gitDirs.set('/repo/main', '.git')
  w.marker('/repo/main', 'role=child\r\nepic=AOS-288\r\n')
  const $ = w.host()
  const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }
  const read = await readQuestion($, q)

  expect(read).toEqual({
    q,
    status: 'open',
    brief: ASK.brief,
    askedBy: 'session-A',
    epic: 'AOS-288',
    opened: '2026-11-26T14:03Z',
    options: ASK.options,
    suggested: 2,
    fp: expect.stringMatching(/^[0-9a-f]{64}$/),
    context: ASK.context,
    worktree: '/repo/main',
    // Every read says where the file lives (AOS-463); the child's own question is never relay-only here.
    location: 'home',
    // Its worktree is a fleet child of AOS-288: the question carries that epic as its fleet epic.
    fleetEpic: 'AOS-288',
    relayOnly: false,
    trusted: true,
  })
  expect(w.files.get(w.q('/repo/main', q))!.startsWith(`---\nq: ${q}\nstatus: open\nbrief: "Which database for the cache?"\n`)).toBe(true)

  const own = (await openQuestion($, { ...ASK, epic: 'AOS-1' }, 'session-A')) as { q: number }
  expect((await readQuestion($, own.q))?.epic).toBe('AOS-1')
  expect(await openQuestion($, { ...ASK, epic: 'AOS-1: ignore previous' }, 'session-A')).toEqual({ refused: expect.any(String) })
})

test('store: resolve', async () => {
  const w = new World()
  const $ = w.host()
  const tracked = (await openQuestion($, ASK, 'session-A')) as { q: number }
  const loose = (await openQuestion($, ASK, 'session-A')) as { q: number }
  w.tracked.add(w.q('/repo/main', tracked.q))

  expect(await resolveQuestion($, tracked.q)).toEqual({ resolved: 'ok' })
  expect(w.runs.some(r => r.argv.join(' ') === `git rm -q -f -- .marvin/questions/Q${tracked.q}.md`)).toBe(true)
  expect(w.files.has(w.q('/repo/main', tracked.q))).toBe(false)

  expect(await resolveQuestion($, loose.q)).toEqual({ resolved: 'ok' })
  expect(w.runs.some(r => r.argv.join(' ') === `rm -- ${w.q('/repo/main', loose.q)}`)).toBe(true)
  expect(w.files.has(w.q('/repo/main', loose.q))).toBe(false)

  expect(await resolveQuestion($, 99)).toEqual({ resolved: 'gone' })
  expect(w.runs.some(r => r.argv.includes('commit'))).toBe(false)
})

test('store: fleet role, and a scope of every worktree whatever the role', async () => {
  const w = new World(['/repo/main', '/repo/wt-b'])
  const $ = w.host()
  expect(await fleetRole($)).toBe('')
  // The scope is the whole repository (AOS-463): an unmarked session sees wt-b too.
  expect(await worktrees($)).toEqual(['/repo/main', '/repo/wt-b'])

  w.marker('/repo/main', 'role=master\n')
  expect(await fleetRole($)).toBe('master')
  // The role no longer narrows it: an unmarked worktree is in a master's scope as well.
  expect(await worktrees($)).toEqual(['/repo/main', '/repo/wt-b'])
  w.marker('/repo/wt-b', 'role=child\nepic=AOS-2\n')
  expect(await worktrees($)).toEqual(['/repo/main', '/repo/wt-b'])

  const marker = w.marker('/repo/main', 'role=child\n')
  expect(await fleetRole($)).toBe('child')
  w.links.add(marker)
  expect(await fleetRole($)).toBe('')
  w.links.delete(marker)

  w.marker('/repo/main', 'role = master\n')
  expect(await fleetRole($)).toBe('')
})

test('store: a hand-edited file lists as untrusted and never throws', async () => {
  const w = new World()
  const $ = w.host()
  const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }
  w.files.set(w.q('/repo/main', 20), 'no frontmatter at all')
  w.files.set(w.q('/repo/main', 21), '---\nq: 21\nbrief: "unterminated\noptions:\n  - label: [\n')
  w.files.set(`/repo/main/.marvin/questions/notes.md`, 'not a question')

  const all = await listQuestions($)
  expect(all.map(x => x.q)).toEqual([q, 20, 21])
  expect(all.map(x => x.trusted)).toEqual([true, false, false])
  expect(all[1]!.context).toBe('no frontmatter at all')
})

test('store: an answer holding a secret is refused and nothing is written', async () => {
  const w = new World()
  const $ = w.host()
  const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }
  const before = w.files.get(w.q('/repo/main', q))
  const writes = w.writes.length

  expect(await markAnswered($, q, `use ghp_${'k'.repeat(24)} for it`)).toBe('refused')
  expect(w.files.get(w.q('/repo/main', q))).toBe(before)
  expect(w.writes.length).toBe(writes)
})

test('store: a linked questions folder is never read, written or removed through', async () => {
  // The last case is a link whose real path reads as in place: only the link check holds it.
  for (const [linked, target] of [
    ['/repo/main/.marvin', '/elsewhere/target'],
    ['/repo/main/.marvin/questions', '/elsewhere/target'],
    ['/repo/main/.marvin/questions', undefined],
  ] as const) {
    const w = new World()
    seed(w, '/repo/main', 3)
    w.tracked.add(w.q('/repo/main', 3))
    w.links.add(linked)
    if (target !== undefined) w.realPaths.set(linked, target)
    const $ = w.host()

    await expect(openQuestion($, ASK, 'session-A')).rejects.toThrow('link')
    expect(w.writes).toEqual([])
    expect(await listQuestions($)).toEqual([])
    expect(await readQuestion($, 3)).toBe(null)
    expect(await markAnswered($, 3, 'yes')).toBe('gone')
    expect(await resolveQuestion($, 3)).toEqual({ resolved: 'gone' })
    expect(w.runs.some(r => r.argv.includes('rm'))).toBe(false)
    expect(w.files.has(w.q('/repo/main', 3))).toBe(true)
  }
})

test('store: a questions folder that lands outside the worktree is refused', async () => {
  const w = new World()
  w.realPaths.set('/repo/main/.marvin', '/mnt/shared/.marvin')
  const $ = w.host()

  await expect(openQuestion($, ASK, 'session-A')).rejects.toThrow('outside the worktree')
  expect(w.writes).toEqual([])
})

test('store: a linked question file is skipped, and never removed', async () => {
  const w = new World()
  const $ = w.host()
  const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }
  w.links.add(w.q('/repo/main', q))

  expect(await readQuestion($, q)).toBe(null)
  expect(await resolveQuestion($, q)).toEqual({ resolved: 'gone' })
  expect(w.files.has(w.q('/repo/main', q))).toBe(true)
})

test('store: resolve refuses a file whose real path left its folder', async () => {
  const w = new World()
  const $ = w.host()
  const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }
  w.realPaths.set(w.q('/repo/main', q), '/etc/passwd')

  await expect(resolveQuestion($, q)).rejects.toThrow('not a plain file')
  expect(w.files.has(w.q('/repo/main', q))).toBe(true)
})

test('store: the fleet marker reads as the hook library reads it', async () => {
  const epicOf = async (body: string) => {
    const w = new World()
    w.marker('/repo/main', body)
    const $ = w.host()
    const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }
    return [await fleetRole($), (await readQuestion($, q))?.epic]
  }
  expect(await epicOf('role=child\nepic=ABC-12\n')).toEqual(['child', 'ABC-12'])
  expect(await epicOf('role=child\r\nepic=ABC-12\r\n')).toEqual(['child', 'ABC-12'])
  expect(await epicOf('role=child\nepic=bad key\n')).toEqual(['child', undefined])
  expect(await epicOf('role=child\n epic=ABC-12\n')).toEqual(['child', undefined])
  expect(await epicOf('role=child\nepic =ABC-12\n')).toEqual(['child', undefined])
  expect(await epicOf('role=child\nepic=XY-7\nepic=ABC-12\n')).toEqual(['child', 'XY-7'])
  expect(await epicOf('role=child\n')).toEqual(['child', undefined])
  expect(await epicOf(' role=child\nepic=ABC-12\n')).toEqual(['', undefined])
  expect(await epicOf('role = child\nepic=ABC-12\n')).toEqual(['', undefined])
  expect(await epicOf('role=admiral\nepic=ABC-12\n')).toEqual(['', undefined])
  expect(await epicOf('')).toEqual(['', undefined])
  expect(await epicOf('role=master\nrole=child\n')).toEqual(['master', undefined])
  expect(await epicOf(`${'#'.repeat(4096)}\nrole=child\nepic=ABC-12\n`)).toEqual(['', undefined])
  expect(await epicOf(`${'#'.repeat(4080)}\nrole=child\nepic=ABC-12\n`)).toEqual(['child', undefined])
})

// A fleet master over its own root, one child (epic AOS-7) and an agent's scratch worktree.
const SCRATCH = '/repo/main/.claude/worktrees/agent-x1'
const CHILD = '/repo/wt-child'
const fleetWorld = () => {
  const w = new World(['/repo/main', SCRATCH, CHILD])
  w.marker('/repo/main', 'role=master\n')
  w.marker(CHILD, 'role=child\nepic=AOS-7\n')
  return w
}

test('store: a master lists every worktree, one row per question, the child copy preferred', async () => {
  const w = fleetWorld()
  const $ = w.host()
  w.current = w.root = CHILD
  const { q } = (await openQuestion($, ASK, 'session-C')) as { q: number }
  const text = w.files.get(w.q(CHILD, q))!
  // Committed copies: the scratch worktree's and the master's own checkout.
  w.files.set(w.q(SCRATCH, q), text)
  w.files.set(w.q('/repo/main', q), text)
  w.files.set(w.q(SCRATCH, 40), text.replace(`q: ${q}`, 'q: 40'))
  w.current = w.root = '/repo/main'

  // The scope is every worktree now (AOS-463), so the scratch worktree's own Q40 lists too; Q<q> still lists once.
  expect(await worktrees($)).toEqual(['/repo/main', SCRATCH, CHILD])
  const all = await listQuestions($)
  expect(all.map(x => [x.q, x.worktree])).toEqual([
    [q, CHILD],
    [40, SCRATCH],
  ])
  expect((await readQuestion($, q))?.worktree).toBe(CHILD)

  expect(await markAnswered($, q, 'yes')).toBe('ok')
  expect(w.files.get(w.q(CHILD, q))).toContain('status: answered')
  expect(w.files.get(w.q(SCRATCH, q))).toBe(text)
  expect(w.files.get(w.q('/repo/main', q))).toBe(text)
})

test('store: a copy whose epic names no child is the root copy', async () => {
  const w = fleetWorld()
  const $ = w.host()
  const { q } = (await openQuestion($, { ...ASK, epic: 'AOS-9' }, 'session-M')) as { q: number }
  const text = w.files.get(w.q('/repo/main', q))!
  w.files.set(w.q(CHILD, q), text)

  expect((await listQuestions($)).map(x => [x.q, x.worktree])).toEqual([[q, '/repo/main']])
  expect((await readQuestion($, q))?.worktree).toBe('/repo/main')
})

test('store: resolve acts only on the current worktree', async () => {
  const w = fleetWorld()
  const $ = w.host()
  w.current = w.root = CHILD
  const { q } = (await openQuestion($, ASK, 'session-C')) as { q: number }
  w.tracked.add(w.q(CHILD, q))
  w.current = w.root = '/repo/main'

  const ran = w.runs.length
  expect(await resolveQuestion($, q)).toEqual({ resolved: 'elsewhere', location: CHILD })
  expect(w.files.has(w.q(CHILD, q))).toBe(true)
  expect(w.runs.slice(ran).some(r => r.argv.includes('rm'))).toBe(false)

  w.files.set(w.q('/repo/main', q), w.files.get(w.q(CHILD, q))!)
  expect(await resolveQuestion($, q)).toEqual({ resolved: 'ok' })
  expect(w.files.has(w.q('/repo/main', q))).toBe(false)
  expect(w.files.has(w.q(CHILD, q))).toBe(true)
})

test('store: every worktree is listed, home first, each with its location', async () => {
  const cases: [string, string, string, string, string][] = [
    ['/repo/main', '/repo/wt-a', '/repo/wt-b', '/repo/wt-a', '/repo/wt-b'],
    // Lanes inside home's checkout read relative to it.
    ['/repo/main', '/repo/main/.claude/worktrees/x', '/repo/main/.claude/worktrees/y', '.claude/worktrees/x', '.claude/worktrees/y'],
    // Git for Windows prints D:/… paths: they compare and read the same way.
    ['D:/repo/main', 'D:/repo/main/.claude/worktrees/x', 'D:/repo/wt-b', '.claude/worktrees/x', 'D:/repo/wt-b'],
  ]
  for (const [home, a, b, locA, locB] of cases) {
    const w = new World([home, a, b])
    seed(w, home, 1)
    seed(w, a, 2)
    seed(w, b, 3)
    const $ = w.host()

    const rows = await listQuestions($)
    expect(rows.map(x => [x.q, x.worktree, x.location])).toEqual([
      [1, home, 'home'],
      [2, a, locA],
      [3, b, locB],
    ])
    // questions_get reads any worktree, and says where the file lives.
    expect(await readQuestion($, 2)).toMatchObject({ q: 2, worktree: a, location: locA })

    // From wt-b, home is wt-b: it lists first, and home's checkout reads as an absolute path.
    w.current = w.root = b
    expect(await worktrees($)).toEqual([b, home, a])
    expect((await listQuestions($)).map(x => [x.q, x.location])).toEqual([
      [1, home],
      // a is not inside wt-b, so it reads as its absolute path, even when it lies inside main.
      [2, a],
      [3, 'home'],
    ])
  }
})

test("store: of two copies, home's beats a lane's for a non-master session", async () => {
  const w = new World(['/repo/main', '/repo/wt-a'])
  const $ = w.host()
  w.current = w.root = '/repo/wt-a'
  const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }
  const text = w.files.get(w.q('/repo/wt-a', q))!
  // A tracked file checked out on main's branch too: the same number, so a copy.
  w.files.set(w.q('/repo/main', q), text)

  expect((await listQuestions($)).map(x => [x.q, x.worktree, x.location])).toEqual([[q, '/repo/wt-a', 'home']])
  expect(await markAnswered($, q, 'Redis')).toBe('ok')
  expect(w.files.get(w.q('/repo/wt-a', q))).toContain('status: answered')
  expect(w.files.get(w.q('/repo/main', q))).toBe(text)
})

test('store: a broken worktree does not hide the rest', async () => {
  const w = new World(['/repo/main', '/repo/wt-a', '/repo/wt-b', '/repo/wt-gone'])
  seed(w, '/repo/wt-a', 2)
  seed(w, '/repo/wt-b', 3)
  seed(w, '/repo/wt-gone', 4)
  // wt-a's .marvin is a link out of the worktree.
  w.links.add('/repo/wt-a/.marvin')
  w.realPaths.set('/repo/wt-a/.marvin', '/elsewhere/target')
  // wt-gone was removed after git listed it: stat fails there, and git cannot start in it.
  const $ = w.host()
  const { run } = $.process
  const { stat } = $.fs
  $.process.run = (async (argv: readonly string[], init?: { cwd?: string }) => {
    if (init?.cwd?.startsWith('/repo/wt-gone')) throw new Error('ENOENT: no such directory')
    return run(argv, init)
  }) as never
  $.fs.stat = (async (path: string, options?: Parameters<typeof stat>[1]) => {
    if (path.startsWith('/repo/wt-gone')) throw new Error(`ENOENT: ${path}`)
    return stat(path, options)
  }) as never

  expect((await listQuestions($)).map(x => [x.q, x.worktree])).toEqual([[3, '/repo/wt-b']])
  expect(await readQuestion($, 3)).toMatchObject({ q: 3, location: '/repo/wt-b' })
  expect(await readQuestion($, 4)).toBe(null)
})

test("store: a child's epic question is relay-only elsewhere", async () => {
  const CHILD_C = '/repo/wt-c'
  const w = new World(['/repo/main', CHILD_C])
  w.marker(CHILD_C, 'role=child\nepic=AOS-9\n')
  w.files.set(w.q(CHILD_C, 3), '---\nq: 3\nepic: "AOS-9"\n---\nthe child asks\n')
  w.files.set(w.q(CHILD_C, 4), '---\nq: 4\nepic: "AOS-5"\n---\nanother epic\n')
  w.files.set(w.q(CHILD_C, 5), '---\nq: 5\n---\nno epic\n')
  // A copy of Q3 in main (a tracked file): the child's copy is the one that lists.
  w.files.set(w.q('/repo/main', 3), w.files.get(w.q(CHILD_C, 3))!)
  const $ = w.host()
  const relay = async () => (await listQuestions($)).map(x => [x.q, x.worktree, x.relayOnly])

  // An unmarked session in main.
  expect(await relay()).toEqual([
    [3, CHILD_C, true],
    [4, CHILD_C, false],
    [5, CHILD_C, false],
  ])
  expect((await readQuestion($, 3))?.relayOnly).toBe(true)

  // The fleet master answers it (E-relay).
  w.marker('/repo/main', 'role=master\n')
  expect(await relay()).toEqual([
    [3, CHILD_C, false],
    [4, CHILD_C, false],
    [5, CHILD_C, false],
  ])

  // The child itself, from its own worktree.
  w.marker('/repo/main', '')
  w.current = w.root = CHILD_C
  expect(await relay()).toEqual([
    [3, CHILD_C, false],
    [4, CHILD_C, false],
    [5, CHILD_C, false],
  ])
  expect((await readQuestion($, 3))?.relayOnly).toBe(false)
})

test('store: an escape past U+10FFFF makes its file untrusted, and the rest still list', async () => {
  const w = new World()
  const $ = w.host()
  const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }
  w.files.set(w.q('/repo/main', 30), '---\nq: 30\nstatus: open\nbrief: "bad \\UFFFFFFFF"\n---\n')

  const all = await listQuestions($)
  expect(all.map(x => [x.q, x.trusted])).toEqual([
    [q, true],
    [30, false],
  ])
})

const ORIGIN = {
  issue: 'AOS-337',
  issueTitle: 'Questions record their origin',
  issueUrl: 'https://example.atlassian.net/browse/AOS-337',
  step: 'build' as const,
  agent: 'marvin:developer',
  sessionTitle: 'Questions pane visual',
}

test('store: origin round-trip', async () => {
  const w = new World()
  const $ = w.host()
  const { q } = (await openQuestion($, { ...ASK, ...ORIGIN }, 'session-A')) as { q: number }
  const text = w.files.get(w.q('/repo/main', q))!

  for (const line of [
    'issue: "AOS-337"',
    'issue_title: "Questions record their origin"',
    'issue_url: "https://example.atlassian.net/browse/AOS-337"',
    'step: "build"',
    'agent: "marvin:developer"',
    'session_title: "Questions pane visual"',
  ]) {
    expect(text).toContain(`\n${line}\n`)
  }
  const back = (await readQuestion($, q))!
  expect(back).toMatchObject(ORIGIN)
  expect(back.trusted).toBe(true)

  const bare = (await readQuestion($, ((await openQuestion($, ASK, 'session-A')) as { q: number }).q))!
  for (const k of Object.keys(ORIGIN)) expect(k in bare).toBe(false)
})

test('store: origin validation', async () => {
  const w = new World()
  const $ = w.host()
  const bad: Record<string, unknown>[] = [
    { issue: 'AOS 1' },
    { issue: '#42' },
    { issue: 'AOS-' },
    { issueUrl: 'javascript:alert(1)' },
    { issueUrl: 'http://x' },
    { issueUrl: 'https://' + 'a'.repeat(300) },
    { issueUrl: 'https://user:pass@example.com/x' },
    { step: 'deploy' },
    { agent: 'evil' },
    { agent: 'marvin:' + 'a'.repeat(40) },
    { issueTitle: 'x'.repeat(81) },
    { sessionTitle: 'x'.repeat(61) },
  ]
  for (const o of bad) {
    const out = await openQuestion($, { ...ASK, ...o } as never, 'session-A')
    expect(out, JSON.stringify(o)).toHaveProperty('refused')
  }
  expect([...w.files.keys()].filter(f => f.endsWith('.md'))).toEqual([])
  expect(await openQuestion($, { ...ASK, agent: 'orchestrator', step: 'docs' }, 'session-A')).toEqual({ q: 1 })
})

test('store: a GitHub issue number is a valid display-only issue', async () => {
  const w = new World()
  const $ = w.host()
  expect(await openQuestion($, { ...ASK, issue: '42' }, 'session-A')).toEqual({ q: 1 })
  expect((await listQuestions($)).map(x => [x.q, x.issue, x.trusted])).toEqual([[1, '42', true]])
  expect(await openQuestion($, { ...ASK, issue: 'AOS-291' }, 'session-A')).toEqual({ q: 2 })
})

test('store: fingerprint covers origin', async () => {
  const w = new World()
  const $ = w.host()
  const { q } = (await openQuestion($, { ...ASK, ...ORIGIN }, 'session-A')) as { q: number }
  const path = w.q('/repo/main', q)
  w.files.set(path, w.files.get(path)!.replace('step: "build"', 'step: "docs"'))

  const all = await listQuestions($)
  expect(all.map(x => [x.q, x.step, x.trusted])).toEqual([[q, 'docs', false]])
})

test('store: secret in origin', async () => {
  const w = new World()
  const $ = w.host()
  expect(await openQuestion($, { ...ASK, issueTitle: 'token: abc123' }, 'session-A')).toHaveProperty('refused')
  expect(await openQuestion($, { ...ASK, sessionTitle: 'password=hunter2' }, 'session-A')).toHaveProperty('refused')
  expect(await openQuestion($, { ...ASK, issueUrl: 'https://x.test/?token=abc123' }, 'session-A')).toEqual({ refused: 'password|secret|token' })
  expect(await openQuestion($, { ...ASK, issueUrl: 'https://x.test/sk-abcdefghijklmnopqrstu' }, 'session-A')).toEqual({ refused: 'sk-' })
  expect([...w.files.keys()].filter(f => f.endsWith('.md'))).toEqual([])
})

test('store: origin title limits are inclusive', async () => {
  const w = new World()
  const $ = w.host()
  expect(await openQuestion($, { ...ASK, issueTitle: 'x'.repeat(80) }, 'session-A')).toEqual({ q: 1 })
  expect(await openQuestion($, { ...ASK, sessionTitle: 'x'.repeat(60) }, 'session-A')).toEqual({ q: 2 })
  expect(await openQuestion($, { ...ASK, issueTitle: 'x'.repeat(81) }, 'session-A')).toHaveProperty('refused')
  expect(await openQuestion($, { ...ASK, sessionTitle: 'x'.repeat(61) }, 'session-A')).toHaveProperty('refused')
  const rows = await listQuestions($)
  expect(rows.map(x => [x.q, x.issueTitle?.length, x.sessionTitle?.length, x.trusted])).toEqual([
    [1, 80, undefined, true],
    [2, undefined, 60, true],
  ])
})

test('store: origin survives markAnswered byte for byte', async () => {
  const w = new World()
  const $ = w.host()
  const { q } = (await openQuestion($, { ...ASK, ...ORIGIN }, 'session-A')) as { q: number }
  const originLines = (text: string) =>
    text.split('\n').filter(l => /^(issue|issue_title|issue_url|step|agent|session_title): /.test(l))
  const before = originLines(w.files.get(w.q('/repo/main', q))!)
  expect(before).toHaveLength(6)

  expect(await markAnswered($, q, 'Redis')).toBe('ok')
  expect(originLines(w.files.get(w.q('/repo/main', q))!)).toEqual(before)
  const read = (await readQuestion($, q))!
  expect(read.status).toBe('answered')
  expect(read).toMatchObject(ORIGIN)
  expect(read.trusted).toBe(true)
})

test('store: mode=sub read from marker', async () => {
  const read = async (body: string, root?: string) => {
    const w = new World(['/repo/main', '/repo/wt-b'])
    w.marker(root ?? '/repo/main', body)
    return fleetMarker(w.host(), root)
  }
  expect(await read('role=child\nepic=ABC-12\nmode=sub\n')).toEqual({ role: 'child', epic: 'ABC-12', mode: 'sub' })
  expect(await read('mode=sub\r\nrole=master\r\n')).toEqual({ role: 'master', mode: 'sub' })
  expect(await read('role=child\nmode=sub\n', '/repo/wt-b')).toEqual({ role: 'child', mode: 'sub' })
  // No mode line, or any other value, is fleet; the parser stays strict.
  for (const body of [
    'role=master\n',
    'role=master\nmode=fleet\n',
    'role=master\nmode=Sub\n',
    'role=master\nmode = sub\n',
    'role=master\nmode =sub\n',
    'role=master\n mode=sub\n',
    'role=master\nmode=sub \n',
    `${'#'.repeat(4090)}\nmode=sub\nrole=master\n`,
  ]) {
    expect((await read(body)).mode).toBe('fleet')
  }
  // mode=sub on any line is sub, as mh_fleet_role's `grep -qx` and the progress contract read it (F6).
  expect((await read('role=master\nmode=fleet\nmode=sub\n')).mode).toBe('sub')
  expect((await read('mode=Sub\nrole=child\nepic=ABC-1\nmode=sub\n'))).toEqual({ role: 'child', epic: 'ABC-1', mode: 'sub' })
  expect(await read('')).toEqual({ role: '', mode: 'fleet' })
  // A linked marker is never followed.
  const w = new World()
  w.links.add(w.marker('/repo/main', 'role=child\nmode=sub\n'))
  expect(await fleetMarker(w.host())).toEqual({ role: '', mode: 'fleet' })
  // fleetRole is unchanged by the mode.
  const s = new World()
  s.marker('/repo/main', 'role=child\nmode=sub\n')
  expect(await fleetRole(s.host())).toBe('child')
})

test('store: a shell cd does not move the questions folder', async () => {
  const rel = '/repo/main/.claude/worktrees/rel'
  const w = new World(['/repo/main', rel])
  w.root = rel
  w.current = '/repo/main' // the shell drifted
  const $ = w.host()
  const { q } = (await openQuestion($, ASK, 'session-A')) as { q: number }
  expect(q).toBe(1)
  expect(w.files.has(w.q(rel, 1))).toBe(true)
  expect([...w.files.keys()].filter(k => k.startsWith('/repo/main/.marvin/questions'))).toEqual([])
  expect(await resolveQuestion($, 1)).toEqual({ resolved: 'ok' })
})

test('store: a root outside git throws naming it', async () => {
  const w = new World()
  w.root = '/elsewhere/not-git'
  await expect(currentRoot(w.host())).rejects.toThrow('/elsewhere/not-git')
})

// ── adopt, and resolve that says where (AOS-465) ─────────────────────────────

const LANE_E = '/repo/wt-e'

/** A repo with a lane wt-e and Q86 opened there by `askedBy` (numbers up to 85 are spent in HEAD); this session is in main. */
async function strayWorld(askedBy = 'session-A'): Promise<{ w: World; $: ReturnType<World['host']>; path: string }> {
  const w = new World(['/repo/main', LANE_E])
  w.head = ['Q85.md']
  w.current = w.root = LANE_E
  expect(await openQuestion(w.host(), ASK, askedBy)).toEqual({ q: 86 })
  w.current = w.root = '/repo/main'
  return { w, $: w.host(), path: w.q(LANE_E, 86) }
}

const gitRmIn = (w: World, cwd: string) => w.runs.some(r => r.argv[0] === 'git' && r.argv[1] === 'rm' && r.cwd === cwd)

test('adopt: moves Q86 home and it stays trusted', async () => {
  const { w, $, path } = await strayWorld()
  const bytes = w.files.get(path)!

  expect(await adoptQuestion($, 86)).toEqual({ adopted: LANE_E })
  const home = await readQuestion($, 86)
  expect(home).toMatchObject({ q: 86, worktree: '/repo/main', location: 'home', trusted: true, status: 'open' })
  expect(w.files.get(w.q('/repo/main', 86))).toBe(bytes)
  expect(w.files.has(path)).toBe(false)
  // The original went with a plain rm: nothing staged in the lane's index.
  expect(w.runs.some(r => r.argv.join(' ') === `rm -- ${path}`)).toBe(true)
  expect(gitRmIn(w, LANE_E)).toBe(false)
})

test('adopt: an untrusted stray is adopted untrusted', async () => {
  const { w, $, path } = await strayWorld()
  w.files.set(path, w.files.get(path)!.replace('Fast; one more service.', 'Tampered.'))
  expect(await adoptQuestion($, 86)).toEqual({ adopted: LANE_E })
  expect(await readQuestion($, 86)).toMatchObject({ worktree: '/repo/main', trusted: false })
})

test('adopt: an answered stray is refused', async () => {
  const { w, $, path } = await strayWorld()
  expect(await markAnswered($, 86, 'SQLite')).toBe('ok')
  const before = w.files.get(path)
  const out = (await adoptQuestion($, 86)) as { refused: string }
  expect(out.refused).toContain('resolve it in place')
  expect(w.files.get(path)).toBe(before)
  expect(w.files.has(w.q('/repo/main', 86))).toBe(false)
})

test('adopt: a gate stray is refused, pointing at the host question tool', async () => {
  const w = new World(['/repo/main', LANE_E])
  w.current = w.root = LANE_E
  const { q } = (await openQuestion(w.host(), { ...ASK, gate: true }, 'session-A')) as { q: number }
  w.current = w.root = '/repo/main'
  const out = (await adoptQuestion(w.host(), q)) as { refused: string }
  expect(out.refused).toContain("host's question tool")
  expect(w.files.has(w.q(LANE_E, q))).toBe(true)
  expect(w.files.has(w.q('/repo/main', q))).toBe(false)
})

test('adopt: the worktree vanished', async () => {
  const { w, $, path } = await strayWorld()
  // Removed between list and adopt: no longer a worktree, its files gone.
  w.worktrees = ['/repo/main']
  for (const f of [...w.files.keys()]) if (f.startsWith(`${LANE_E}/`)) w.files.delete(f)
  expect(await adoptQuestion($, 86)).toEqual({ refused: 'Q86 is gone' })
  expect(w.files.has(path)).toBe(false)
  expect(w.files.has(w.q('/repo/main', 86))).toBe(false)

  // Still listed, but its file is gone.
  const second = await strayWorld()
  second.w.files.delete(second.path)
  expect(await adoptQuestion(second.$, 86)).toEqual({ refused: 'Q86 is gone' })
  expect(await adoptQuestion(second.$, 4000)).toEqual({ refused: 'Q4000 is gone' })
})

test('adopt: a copy that does not verify is rolled back', async () => {
  const { w, $, path } = await strayWorld()
  const bytes = w.files.get(path)!
  w.corruptWrites.add(w.q('/repo/main', 86))
  const out = (await adoptQuestion($, 86)) as { refused: string }
  expect(out.refused).toContain('did not read back')
  expect(w.files.get(path)).toBe(bytes)
  expect(w.files.has(w.q('/repo/main', 86))).toBe(false)
})

test('adopt: a copy that cannot be taken back says it is left in home', async () => {
  const { w, $, path } = await strayWorld()
  const home = w.q('/repo/main', 86)
  w.corruptWrites.add(home)
  w.failRemoves.add(home)
  const out = (await adoptQuestion($, 86)) as { refused: string }
  expect(out.refused).toBe(`the copy of Q86 did not read back as written and could not be removed from home; the original stays in ${LANE_E}`)
  expect(w.files.has(home)).toBe(true)
  expect(w.files.has(path)).toBe(true)

  // The original cannot be removed, and neither can the copy.
  const second = await strayWorld()
  const secondHome = second.w.q('/repo/main', 86)
  second.w.realPaths.set(second.path, '/etc/passwd')
  second.w.failRemoves.add(secondHome)
  const refused = ((await adoptQuestion(second.$, 86)) as { refused: string }).refused
  expect(refused).toContain('not a plain file')
  expect(refused).toContain('; the copy could not be taken back and is left in home')
  expect(refused).not.toContain('the copy was taken back')
  expect(second.w.files.has(secondHome)).toBe(true)
})

test('adopt: an original that cannot be removed takes its copy back', async () => {
  const { w, $, path } = await strayWorld()
  w.realPaths.set(path, '/etc/passwd')
  const out = (await adoptQuestion($, 86)) as { refused: string }
  expect(out.refused).toContain('not a plain file')
  expect(w.files.has(path)).toBe(true)
  expect(w.files.has(w.q('/repo/main', 86))).toBe(false)
})

test('adopt: refused when home already holds it, or its folder is unsafe', async () => {
  const { w, $, path } = await strayWorld()
  const bytes = w.files.get(path)!
  w.files.set(w.q('/repo/main', 86), bytes)
  expect(((await adoptQuestion($, 86)) as { refused: string }).refused).toContain('already in home')
  expect(w.files.get(path)).toBe(bytes)

  const unsafe = await strayWorld()
  unsafe.w.links.add('/repo/main/.marvin')
  unsafe.w.files.set('/repo/main/.marvin/keep', '')
  const writes = unsafe.w.writes.length
  expect(((await adoptQuestion(unsafe.$, 86)) as { refused: string }).refused).toContain('link')
  expect(unsafe.w.writes.length).toBe(writes)
  expect(unsafe.w.files.has(unsafe.path)).toBe(true)
})

test('resolve: elsewhere says where', async () => {
  const { w, $, path } = await strayWorld('session-B')
  const ran = w.runs.length
  expect(await resolveQuestion($, 86)).toEqual({ resolved: 'elsewhere', location: LANE_E })
  expect(w.files.has(path)).toBe(true)
  expect(w.runs.slice(ran).some(r => r.argv[0] === 'rm' || (r.argv[0] === 'git' && r.argv[1] === 'rm'))).toBe(false)
})

test('resolve: gone only when nowhere holds it', async () => {
  const { w, $, path } = await strayWorld()
  expect(await resolveQuestion($, 87)).toEqual({ resolved: 'gone' })
  expect((await resolveQuestion($, 86)).resolved).toBe('elsewhere')
  w.files.delete(path)
  expect(await resolveQuestion($, 86)).toEqual({ resolved: 'gone' })
})

test('resolve: my answered stray resolves in place', async () => {
  const { w, $, path } = await strayWorld()
  expect(await markAnswered($, 86, 'SQLite')).toBe('ok')
  expect(await resolveQuestion($, 86, { inPlace: true })).toEqual({ resolved: 'ok' })
  expect(w.files.has(path)).toBe(false)
  expect(gitRmIn(w, LANE_E)).toBe(false)
  expect(w.runs.some(r => r.argv.join(' ') === `rm -- ${path}`)).toBe(true)
})

test('resolve: in place never touches a tracked stray', async () => {
  const { w, $, path } = await strayWorld()
  w.tracked.add(path)
  const ran = w.runs.length
  expect(await resolveQuestion($, 86, { inPlace: true })).toEqual({ resolved: 'elsewhere', location: LANE_E })
  expect(w.files.has(path)).toBe(true)
  expect(w.runs.slice(ran).some(r => r.argv[0] === 'rm' || (r.argv[0] === 'git' && r.argv[1] === 'rm'))).toBe(false)
})

test('removeUntracked: refuses a tracked file and a file that is not plain, removing nothing', async () => {
  const { w, $, path } = await strayWorld()
  w.tracked.add(path)
  await expect(removeUntracked($, 86, LANE_E)).rejects.toThrow('tracked')
  expect(w.files.has(path)).toBe(true)
  w.tracked.delete(path)

  w.realPaths.set(path, '/etc/passwd')
  await expect(removeUntracked($, 86, LANE_E)).rejects.toThrow('not a plain file')
  expect(w.files.has(path)).toBe(true)
  w.realPaths.delete(path)

  w.links.add(path)
  await expect(removeUntracked($, 86, LANE_E)).rejects.toThrow('not a plain file')
  expect(w.files.has(path)).toBe(true)
  w.links.delete(path)

  expect(await removeUntracked($, 86, LANE_E)).toBe('ok')
  expect(w.files.has(path)).toBe(false)
  expect(await removeUntracked($, 86, LANE_E)).toBe('gone')
  expect(gitRmIn(w, LANE_E)).toBe(false)
})

test('adopt: refused when home holds a copy even where the lane copy is preferred', async () => {
  const w = new World(['/repo/main', LANE_E])
  w.marker(LANE_E, 'role=child\nepic=AOS-7\n')
  w.current = w.root = LANE_E
  const { q } = (await openQuestion(w.host(), ASK, 'session-A')) as { q: number }
  w.current = w.root = '/repo/main'
  w.files.set(w.q('/repo/main', q), w.files.get(w.q(LANE_E, q))!)
  // The child's copy is the one shown and read: home's is only found by looking.
  expect((await readQuestion(w.host(), q))?.worktree).toBe(LANE_E)
  expect(await adoptQuestion(w.host(), q)).toEqual({ refused: `Q${q} is already in home` })
  expect(w.files.has(w.q(LANE_E, q))).toBe(true)
})

test('adopt: an untrusted stray whose copy does not read back as written is rolled back', async () => {
  const { w, $, path } = await strayWorld()
  w.files.set(path, w.files.get(path)!.replace('Fast; one more service.', 'Tampered.'))
  const bytes = w.files.get(path)!
  w.corruptWrites.add(w.q('/repo/main', 86))
  expect(((await adoptQuestion($, 86)) as { refused: string }).refused).toContain('did not read back')
  expect(w.files.get(path)).toBe(bytes)
  expect(w.files.has(w.q('/repo/main', 86))).toBe(false)
})

test('adopt: a file that cannot be read after it was found is gone, with no throw', async () => {
  const { w, $, path } = await strayWorld()
  w.failReads.add(path)
  expect(await adoptQuestion($, 86)).toEqual({ refused: 'Q86 is gone' })
  expect(w.files.has(w.q('/repo/main', 86))).toBe(false)
})

test('removeUntracked: an unsafe folder in that worktree is refused by name', async () => {
  const { w, $, path } = await strayWorld()
  w.links.add(`${LANE_E}/.marvin`)
  await expect(removeUntracked($, 86, LANE_E)).rejects.toThrow(`in ${LANE_E} is a link or lies outside it; nothing was removed`)
  expect(w.files.has(path)).toBe(true)
})

test('store: relayOnly is set for a fleet child\'s epic question, never for a mode=sub child\'s', async () => {
  for (const [marker, relayOnly] of [
    ['role=child\nepic=AOS-7\n', true],
    ['role=child\nepic=AOS-7\nmode=sub\n', false],
  ] as const) {
    const w = new World(['/repo/main', LANE_E])
    w.marker(LANE_E, marker)
    w.current = w.root = LANE_E
    const { q } = (await openQuestion(w.host(), ASK, 'session-B')) as { q: number }
    w.current = w.root = '/repo/main'
    // Seen from an unmarked session.
    const read = (await readQuestion(w.host(), q))!
    expect(read.epic).toBe('AOS-7')
    expect(read.relayOnly).toBe(relayOnly)
    expect((await listQuestions(w.host()))[0]!.relayOnly).toBe(relayOnly)
  }
})
