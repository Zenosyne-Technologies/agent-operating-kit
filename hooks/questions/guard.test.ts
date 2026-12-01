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
  // case, links, absolute paths without a worktree list
  'echo x > .marvin/Questions/Q2.md',
  'rm .MARVIN/QUESTIONS/Q2.md',
  'ln -s .marvin/questions/Q2.md /tmp/l',
  'ln .marvin/questions/Q2.md /tmp/l',
  'ln -s /tmp/x .marvin/questions/Q9.md',
  // globs and expansions
  'rm .marvin/q*/Q2.md',
  'rm .marvin/questio?s/Q2.md',
  'cd .marvin/questions && rm *',
  'rm "$D"/questions/Q2.md',
  'rm -f $(echo .marvin/questions/Q2.md)',
  'echo "$(rm .marvin/questions/Q2.md)"',
  'echo `rm .marvin/questions/Q2.md`',
  // indirection that names the folder
  `python3 -c "open('.marvin/questions/Q2.md','w').write('x')"`,
  `node -e "require('fs').rmSync('.marvin/questions/Q2.md')"`,
  `ruby -e 'File.delete(".marvin/questions/Q2.md")'`,
  `perl -e 'unlink ".marvin/questions/Q2.md"'`,
  'ls .marvin/questions | xargs rm',
  `find . -path '*questions*' -exec rm {} +`,
  'eval "rm .marvin/questions/Q2.md"',
  `awk 'BEGIN{print "x" > ".marvin/questions/Q2.md"}'`,
  'bash -c "$CMD" .marvin/questions',
  // quoting and backslashes do not hide the name
  'rm .mar""vin/ques\\tions/Q2.md',
  "rm .ma'r'vin/'questions'/Q2.md",
  // restoring, cleaning, and removing an ancestor
  'git checkout -- .marvin/questions',
  'git checkout HEAD~1 -- .marvin/questions/Q2.md',
  'git restore .marvin/questions/Q2.md',
  'git clean -fd .marvin/questions',
  'git reset --hard -- .marvin/questions',
  'rm -rf .marvin',
  `rm -r ${WT}/.marvin`,
  `rm -rf ${WT}`,
  'rm -rf ..',
  'rmdir .marvin',
  'git rm -r .marvin',
  'mv .marvin /tmp/x',
  // a heredoc is not a shield: what follows or precedes it still counts
  'cat <<EOF > .marvin/questions/Q2.md\nx\nEOF',
  'cat <<EOF > /tmp/n\nx\nEOF\nrm .marvin/questions/Q2.md',
  "cat <<'EOF' > /tmp/n; rm .marvin/questions/Q2.md\nx\nEOF",
  'echo "<<EOF"\nrm .marvin/questions/Q2.md\nEOF',
  // not heredocs: a here-string, arithmetic, a comment
  'grep x <<< "$v"\nrm .marvin/questions/Q2.md',
  'x=$((1<<2))\nrm .marvin/questions/Q2.md',
  '((x = 1<<2))\nrm .marvin/questions/Q2.md',
  'let x=1<<2\nrm .marvin/questions/Q2.md',
  "echo ok # don't\nrm .marvin/questions/Q2.md",
  'echo $(( $(rm .marvin/questions/Q2.md) + 1 ))',
  // executed bodies
  "python3 - <<'EOF'\nopen('.marvin/questions/Q2.md','w')\nEOF",
  "bash <<'EOF'\nrm .marvin/questions/Q2.md\nEOF",
  "cat <<'EOF' | sh\nrm .marvin/questions/Q2.md\nEOF",
  'cat <<EOF\n$(rm .marvin/questions/Q2.md)\nEOF',
  'cat <<EOF\n`rm .marvin/questions/Q2.md`\nEOF',
  // opaque commands in a pipeline that names the folder, writers behind xargs, awk that writes
  'ls .marvin/questions | xargs rm',
  'ls .marvin/questions | xargs -n1 mv -t /tmp',
  "awk -i inplace '{print}' .marvin/questions/Q2.md",
  'cd .marvin/questions && python3 x.py',
  // AOS-346: an expansion, glob or brace that could reach .marvin/questions is refused
  'echo x > $X/.marvin/questions/Q1.md',
  'echo x > "$ROOT"/.marvin/questions/Q1.md',
  'echo x > ${ROOT}/.marvin/questions/Q1.md',
  'rm .marvin/$Q/Q1.md',
  'rm .marvin/$Q',
  'rm .marvin/qu*/Q1.md',
  'rm .marvin/{questions,x}/Q1.md',
  'rm {.marvin,x}/questions/Q1.md',
  'rm ${ROOT}/questions/Q1.md',
  'rm $X/../questions/Q1.md',
  'cp /tmp/x $A/$B/questions/Q1.md',
  'echo x > .marvin/$(echo questions)/Q1.md',
  'cd .marvin && echo x > $Q/Q1.md',
  // a bare variable as the write target, the command also naming .marvin: unresolvable, so refused
  'Q=.marvin/questions/Q1.md; echo x > $Q',
  'ls .marvin; echo x | tee $X',
  'M=.marvin; Q=questions; cp /tmp/x $M/$Q/Q1.md',
  // opaque pipelines naming the folder through an expansion
  'python3 x.py "$D"/questions/Q1.md',
  'ls $X/questions | xargs rm',
  'ls .marvin/$Q | xargs rm',
  'ls {.marvin,x}/questions | xargs rm',
  // a brace group is still a block, not a word
  '{ rm .marvin/questions/Q2.md; }',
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
  // each command judged on its own, read-only pipelines
  'python3 x.py && git add .marvin/questions/Q2.md',
  'node build.js; git status -- .marvin/questions',
  'cat .marvin/questions/Q2.md | awk \'{print}\'',
  "awk '{print}' .marvin/questions/Q2.md",
  'ls .marvin/questions | xargs cat',
  'cp .marvin/questions/Q2.md "$(mktemp)"',
  'echo x # rm .marvin/questions/Q2.md',
  'echo $((1<<2)) > /tmp/n',
  'cat <<< "rm .marvin/questions/Q2.md"',
  "python3 - <<'EOF'\nprint('hello')\nEOF",
  'cat <<EOF > /tmp/n\nplain text about .marvin/questions\nEOF',
  // look-alikes: interpreters and git restores that never name the folder
  'python3 scripts/x.py',
  'node scripts/build.js',
  'ruby -e "puts 1"',
  'perl -e "print 1"',
  'ls .marvin | xargs echo',
  'git checkout main',
  'git checkout -- src/a.ts',
  'git restore src/a.ts',
  'git clean -fd build',
  'git reset --hard',
  'rm -rf build',
  'rm -r .marvin/cache',
  'rm .marvin/other.md',
  'rmdir .marvin/cache',
  'ls .marvin',
  'git rm -r src',
  "find . -name '*.md' -exec grep -l foo {} +",
  // heredoc bodies are text, not commands
  "cat <<'EOF' > /tmp/n.md\nrm .marvin/questions/Q2.md\nEOF",
  'cat <<EOF > /tmp/n.md\necho x > .marvin/questions/Q2.md\ntee .marvin/questions/Q2.md\ncp /tmp/a .marvin/questions/\nEOF',
  'cat <<-EOF > /tmp/n.md\n\trm .marvin/questions/Q2.md\n\tEOF',
  'git commit -m "$(cat <<\'EOF\'\nAOS-293: guard\n\nsays "rm .marvin/questions/Q2.md" is refused\nEOF\n)"',
  'cat <<A <<B > /tmp/n\nrm .marvin/questions/Q2.md\nA\nsed -i x .marvin/questions/Q2.md\nB\nls',
  // AOS-346: a name that merely contains `questions` stays allowed beside an expansion or glob
  'P=/tmp/notes/2026-11-30-questions-pane-visual.md\ncat > "$P" <<\'EOF\'\nsee hooks/questions/band.tsx and $HOME/questions\nEOF',
  'P=/tmp/2026-11-30-questions-pane-visual.md; echo x > "$P"',
  'echo x >> "$P" # about hooks/questions/band.tsx',
  'cat > "$D/questions-notes.md"',
  'cat > "$D"/questions-notes.md',
  'cp $X hooks/questions/',
  'cp hooks/questions/*.tsx "$D"',
  'cp "$A" "$D/questions.md"',
  'mv $A "$B/questions.md"',
  'rm -f "$D"/questions-old.md',
  'tee "$D/questions.log"',
  'echo x > hooks/questions/*.tsx',
  'echo x > $OUT/questions-pane/a.md',
  'echo x > "$D/$F"',
  'git add hooks/questions/*.tsx',
  'python3 scripts/x.py "$D/questions-notes.md"',
  'node build.js hooks/questions/*.tsx',
  'ls hooks/questions/*.tsx | xargs sed -i s/a/b/',
  'ls "$D"/questions-pane | xargs rm',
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
  // an absolute path holding the pair is refused whatever the worktree list says
  expect(verdict(write('Write', '/elsewhere/.marvin/questions/Q2.md'))).toBe(true)
  expect(verdict(write('Write', '/elsewhere/.MARVIN/Questions/Q2.md'), WT, [])).toBe(true)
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

const hooked = async ($: any, on: any, w: World) => {
  w.install(on)
  const reached: string[] = []
  on('tool.call', (_: unknown, e: { tool: string }) => (reached.push(e.tool), { result: 'ran' }))
  on('session.start', (_: unknown, e: { cwd: string }) => ({ cwd: e.cwd }))
  await $.session.start({ cwd: w.current, surface: 'terminal', isInteractive: true })
  return reached
}

test('guard: a call that never mentions the folder spawns no git', async ($, on) => {
  const w = new World([WT, OTHER])
  const reached = await hooked($, on, w)
  w.runs.length = 0

  for (const call of [
    { tool: 'Write', file_path: '/tmp/a.txt', content: 'x' },
    { tool: 'Edit', file_path: `${WT}/src/a.ts`, old_string: 'a', new_string: 'b' },
    { tool: 'Bash', command: 'git status && rm -rf build' },
  ]) {
    // A loose array of different tools' inputs: each engine types `$.tool.call` per tool.
    expect((await $.tool.call(call as never)).deny).toBeUndefined()
  }
  expect(reached).toEqual(['Write', 'Edit', 'Bash'])
  expect(w.runs).toEqual([])

  // The call names the folder: git is asked, with a timeout.
  await $.tool.call({ tool: 'Bash', command: 'cat .marvin/questions/Q2.md' })
  expect(w.runs.length).toBeGreaterThan(0)
})

test('guard: with git unreadable the segment rules still deny, and a check that fails on a named folder denies', async ($, on) => {
  const w = new World([WT, OTHER])
  const reached = await hooked($, on, w)
  w.run = () => {
    throw new Error('git is down')
  }

  const denied = await $.tool.call({ tool: 'Write', file_path: '/anywhere/.marvin/questions/Q2.md', content: 'x' })
  expect(denied.deny).toBe(GUARD_DENY)
  const relative = await $.tool.call({ tool: 'Bash', command: 'rm ../other/.marvin/questions/Q2.md' })
  expect(relative.deny).toBe(GUARD_DENY)
  expect((await $.tool.call({ tool: 'Write', file_path: '/tmp/a.txt', content: 'x' })).deny).toBeUndefined()
  expect(reached).toEqual(['Write'])
})

test('guard: the pure checks always run; the pre-filter only gates git', async ($, on) => {
  // No worktree list at all: the segment rules still refuse.
  expect(isQuestionsWrite(bash('rm .mar""vin/ques\\tions/Q2.md'), [], WT)).toBe(true)
  expect(isQuestionsWrite(write('Write', '/x/.marvin/questions/Q2.md'), [], WT)).toBe(true)

  const w = new World([WT, OTHER])
  const reached = await hooked($, on, w)
  w.runs.length = 0
  // The raw text never says "questions" or ".marvin"; the words do.
  const denied = await $.tool.call({ tool: 'Bash', command: 'rm .mar""vin/ques\\tions/Q2.md' })
  expect(denied.deny).toBe(GUARD_DENY)
  expect(reached).toEqual([])
})
