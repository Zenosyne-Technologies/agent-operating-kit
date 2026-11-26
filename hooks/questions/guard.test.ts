import { expect, test } from 'claude-code/testing'

import { GUARD_DENY, isQuestionsWrite } from './guard'
import { World } from './test-world'

const WT = '/repo/main'
const OTHER = '/repo/other'
const WTS = [WT, OTHER]
const Q = `${WT}/.marvin/questions/Q2.md`

const write = (tool: string, file_path: string) => ({ tool, file_path }) as never
const bash = (command: string) => ({ tool: 'Bash', command }) as never
const verdict = (e: never, cwd = WT, wts = WTS) => isQuestionsWrite(e, wts, cwd)

const DENY_BASH = [
  'echo x > .marvin/questions/Q2.md',
  'echo x >> .marvin/questions/Q2.md',
  'echo x>.marvin/questions/Q2.md',
  'cat > ".marvin/questions/Q2.md"',
  "printf x &> '.marvin/questions/Q2.md'",
  'echo x >| .marvin/questions/Q2.md',
  'echo x 2> .marvin/questions/err',
  `echo x > ${Q}`,
  'echo x | tee .marvin/questions/Q2.md',
  'echo x | tee -a .marvin/questions/Q2.md',
  'cp /tmp/x .marvin/questions/Q2.md',
  'cp -f /tmp/x ./.marvin/questions/',
  'mv /tmp/x .marvin/questions/Q2.md',
  'mv .marvin/questions/Q2.md /tmp/x',
  'ln -s /tmp/x .marvin/questions/Q2.md',
  'install -m 644 /tmp/x .marvin/questions/Q2.md',
  'rsync -a /tmp/x .marvin/questions/',
  'cp -t .marvin/questions /tmp/x',
  "sed -i '' s/a/b/ .marvin/questions/Q2.md",
  'sed -i.bak s/a/b/ .marvin/questions/Q2.md',
  'perl -pi -e s/a/b/ .marvin/questions/Q2.md',
  'rm .marvin/questions/Q2.md',
  'rm -rf .marvin/questions',
  'rm -r .marvin/questions/',
  'rm ../other/.marvin/questions/Q2.md',
  `rm ${OTHER}/.marvin/questions/Q3.md`,
  'rmdir .marvin/questions',
  'truncate -s 0 .marvin/questions/Q2.md',
  'unlink .marvin/questions/Q2.md',
  'git rm .marvin/questions/Q2.md',
  'git rm -q -f -- .marvin/questions/Q2.md',
  'git mv .marvin/questions/Q2.md /tmp/x',
  'git -C . rm .marvin/questions/Q2.md',
  'ls && rm .marvin/questions/Q2.md',
  'ls; rm .marvin/questions/Q2.md',
  'false || echo x > .marvin/questions/Q2.md',
  'cat a | tee .marvin/questions/Q2.md | wc -l',
  'cd .marvin/questions && rm Q2.md',
  'bash -c "echo x > .marvin/questions/Q2.md"',
  'sudo rm .marvin/questions/Q2.md',
  'FOO=1 rm .marvin/questions/Q2.md',
  'find .marvin/questions -delete',
]

const ALLOW_BASH = [
  'git add .marvin/questions/Q2.md',
  'git add -A',
  'git commit -m "AOS-293: question files ride this commit"',
  'git status',
  'git diff -- .marvin/questions',
  'cat .marvin/questions/Q2.md',
  'head -5 .marvin/questions/Q2.md',
  'grep -r questions .marvin/',
  'ls .marvin/questions',
  'cp .marvin/questions/Q2.md /tmp/x',
  'echo x > .marvin/questions.md',
  'echo x > .marvin/questionsX/a',
  'rm .marvin/questions.md',
  'echo "a > .marvin/questions/Q2.md"',
  'echo x > /tmp/out && cat .marvin/questions/Q2.md',
  'echo x 2>&1',
  'sed s/a/b/ .marvin/questions/Q2.md',
  'find .marvin/questions -name "*.md"',
  'ls',
]

test('guard: Write, Edit and MultiEdit into the folder are denied', () => {
  for (const tool of ['Write', 'Edit', 'MultiEdit']) {
    expect(verdict(write(tool, Q))).toBe(true)
    expect(verdict(write(tool, `${OTHER}/.marvin/questions/Q9.md`))).toBe(true)
    expect(verdict(write(tool, '.marvin/questions/Q2.md'))).toBe(true)
    expect(verdict(write(tool, './.marvin/questions/Q2.md'))).toBe(true)
    expect(verdict(write(tool, '../other/.marvin/questions/Q2.md'))).toBe(true)
    expect(verdict(write(tool, `${WT}/sub/../.marvin/questions/Q2.md`))).toBe(true)
    expect(verdict(write(tool, `${WT}/.marvin/questions`))).toBe(true)
  }
  expect(verdict(write('Write', 'Q2.md'), `${WT}/.marvin/questions`)).toBe(true)
})

test('guard: other paths and tools are allowed', () => {
  expect(verdict(write('Read', Q))).toBe(false)
  expect(verdict({ tool: 'Grep', pattern: 'x' } as never)).toBe(false)
  expect(verdict(write('Write', `${WT}/.marvin/questions.md`))).toBe(false)
  expect(verdict(write('Write', `${WT}/.marvin/questionsX/Q2.md`))).toBe(false)
  expect(verdict(write('Write', `${WT}/docs/questions/Q2.md`))).toBe(false)
  expect(verdict(write('Write', '/elsewhere/.marvin/questions/Q2.md'))).toBe(false)
  expect(verdict(write('Write', '.marvin/questions/Q2.md'), '/elsewhere', [])).toBe(true)
})

test('guard: Bash writes into the folder are denied', () => {
  for (const c of DENY_BASH) expect([c, verdict(bash(c))]).toEqual([c, true])
})

test('guard: Bash reads, git add/commit and look-alikes are allowed', () => {
  for (const c of ALLOW_BASH) expect([c, verdict(bash(c))]).toEqual([c, false])
})

test('guard: the deny names the questions tools', () => {
  expect(GUARD_DENY).toContain('mcp__marvin__questions_open')
  expect(GUARD_DENY).toContain('mcp__marvin__questions_resolve')
})

test('guard: the hook denies a Write into the folder end to end, and passes the rest', async ($, on) => {
  const w = new World([WT, OTHER])
  w.install(on)
  const reached: string[] = []
  on('tool.call', (_: unknown, e: { tool: string }) => (reached.push(e.tool), { result: 'ran' }))
  on('session.start', (_: unknown, e: { cwd: string }) => ({ cwd: e.cwd }))
  await ($ as any).session.start({ cwd: WT, surface: 'terminal', isInteractive: true })

  const denied = await ($ as any).tool.call({ tool: 'Write', file_path: Q, content: 'x' })
  expect(denied.deny).toBe(GUARD_DENY)
  const bashDenied = await ($ as any).tool.call({ tool: 'Bash', command: 'rm ../other/.marvin/questions/Q1.md' })
  expect(bashDenied.deny).toBe(GUARD_DENY)

  const allowed = await ($ as any).tool.call({ tool: 'Bash', command: 'git status' })
  expect(allowed.deny).toBeUndefined()
  expect(reached).toEqual(['Bash'])
})
