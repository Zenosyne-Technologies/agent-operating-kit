import { expect, test } from 'claude-code/testing'

import {
  fingerprint,
  fleetRole,
  hmacSha256Hex,
  listQuestions,
  markAnswered,
  openQuestion,
  readQuestion,
  resolveQuestion,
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
    // The target appears between the store's read of the folder and its claim.
    if (!raced && target === w.q('/repo/main', 6)) {
      raced = true
      w.files.set(target, other)
    }
  }
  const $ = w.host()

  expect(await openQuestion($, ASK, 'session-A')).toEqual({ q: 7 })
  expect(raced).toBe(true)
  expect(w.files.get(w.q('/repo/main', 6))).toBe(other)
  expect((await readQuestion($, 7))?.brief).toBe(ASK.brief)
  expect([...w.files.keys()].filter(f => f.endsWith('.tmp'))).toEqual([])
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
  expect(secretHit('xoxb-123')).toBe('xox[bp]-')
  expect(secretHit('AKIAABCDEFGHIJKLMNOP')).toBe('AKIA')
  expect(secretHit('-----BEGIN RSA PRIVATE KEY-----')).toBe('private key')
  expect(secretHit('TOKEN: abc')).toBe('password|secret|token')
  expect(secretHit('sk-short and ghp_short and a token')).toBe(null)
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
    trusted: true,
  })
  expect(w.files.get(w.q('/repo/main', q))!.startsWith(`---\nq: ${q}\nstatus: open\nbrief: "Which database for the cache?"\n`)).toBe(true)

  const own = (await openQuestion($, { ...ASK, epic: 'AOS-1' }, 'session-A')) as { q: number }
  expect((await readQuestion($, own.q))?.epic).toBe('AOS-1')
})

test('store: resolve', async () => {
  const w = new World()
  const $ = w.host()
  const tracked = (await openQuestion($, ASK, 'session-A')) as { q: number }
  const loose = (await openQuestion($, ASK, 'session-A')) as { q: number }
  w.tracked.add(w.q('/repo/main', tracked.q))

  expect(await resolveQuestion($, tracked.q)).toBe('ok')
  expect(w.runs.some(r => r.argv.join(' ') === `git rm -q -f -- .marvin/questions/Q${tracked.q}.md`)).toBe(true)
  expect(w.files.has(w.q('/repo/main', tracked.q))).toBe(false)

  expect(await resolveQuestion($, loose.q)).toBe('ok')
  expect(w.runs.some(r => r.argv.join(' ') === `rm -- ${w.q('/repo/main', loose.q)}`)).toBe(true)
  expect(w.files.has(w.q('/repo/main', loose.q))).toBe(false)

  expect(await resolveQuestion($, 99)).toBe('gone')
  expect(w.runs.some(r => r.argv.includes('commit'))).toBe(false)
})

test('store: fleet role and worktree scope', async () => {
  const w = new World(['/repo/main', '/repo/wt-b'])
  const $ = w.host()
  expect(await fleetRole($)).toBe('')
  expect(await worktrees($)).toEqual(['/repo/main'])

  w.marker('/repo/main', 'role=master\n')
  expect(await fleetRole($)).toBe('master')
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
