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

// Seventeen `cd`s: more directories than the guard follows one by one.
const HOPS = Array.from({ length: 17 }, (_, i) => `cd /tmp/d${i + 1};`).join(' ')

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
  // AOS-346 round 1: an expansion is one opaque segment, slashes and all, that could end in `.marvin`
  'cp x ${D%/}/questions/Q9.md',
  'cp x "${D%/}/questions/Q9.md"',
  'rm ${D%/}/questions/Q9.md',
  'echo x > ${D%/}/questions/Q9.md',
  'echo x > "${D%/}/questions/Q9.md"',
  'D=$(cat /tmp/d); cp x ${D%/}/questions/Q9.md',
  'X=.marvin; cp x ./${X%/}/questions/Q9.md',
  'cp x ${D/x\\/y/z}/questions/Q9.md',
  'cp x "$(cat /tmp/d)/questions/Q9.md"',
  'tee "$(cat /tmp/d)/questions/Q9.md"',
  'echo x > "$(cat /tmp/d)/questions/Q9.md"',
  'rm -f "$(cat /tmp/d)"/questions/Q9.md',
  'cp x "$(cd ./.marvin && pwd)/questions/Q9.md"',
  'cp x "$(dirname .marvin/x)"/questions/Q9.md',
  'cp x "`cat /tmp/d`/questions/Q9.md"',
  'cp x "`dirname .marvin/x`/questions/Q9.md"',
  `bash -c 'cp x "$(cat /tmp/d)/questions/Q9.md"'`,
  'echo Q9.md | xargs -I{} cp /tmp/x "$(cat /tmp/d)/questions/{}"',
  'python3 x.py "$(cat /tmp/d)/questions/Q9.md"',
  'cp x "${A:-$(echo x/y)}/questions/Q9.md"',
  'cp x "a$X/questions/Q9.md"',
  'cp x .marvin/$X-x/Q9.md',
  'cp x "$(cat /tmp/d)"/qu*/Q9.md',
  'cp -t "$(cat /tmp/d)/questions" x',
  'git -C "$D" rm questions/Q1.md',
  'dd if=/tmp/x of="$D"/questions/Q1',
  'exec 3> "$(cat /tmp/d)/questions/Q1.md"',
  // an expansion whose own text names the folder, or one finishing a name inside a segment
  'echo x > "$(echo .marvin/questions)/Q1.md"',
  'echo x > ${Q:-.marvin/questions/Q1.md}',
  'Q=.marvin/questions/Q1.md; echo x > ${Q%.md}.md',
  'cp x "$D"questions/Q9.md',
  'cp x "$A"questions"$B"',
  'cp x .marvin$X/Q9.md',
  'cp x .mar$X/Q9.md',
  "cp x $'\\x2emarvin'/questions/Q9.md",
  "cp x $'\\056marvin/questions/Q9.md'",
  'cd .marvin; cd ..; cp x ~-/questions/Q9.md',
  // a redirect's target is no argument; an input redirect's neither
  'cp x .marvin/questions/Q9.md 2>/dev/null',
  'cp x .marvin/questions/Q9.md < /dev/null',
  'echo x 1<> .marvin/questions/Q9.md',
  // a pattern for find crosses slashes
  "find . -path '*/questions/*' -delete",
  "find . -regex '.*questions.*' -delete",
  'find . -path "*/q*/Q*" -delete',
  // a cwd inside .marvin: a pipeline's relative `questions/…` is the folder
  'cd .marvin && echo Q9.md | xargs -I{} cp /tmp/x questions/{}',
  'cd .marvin && ls | xargs rm questions/*',
  'cd .marvin && python3 x.py questions/*',
  `cd .marvin && python3 -c "open('questions/Q9.md','w')"`,
  'cd -P .marvin && echo x > questions/Q9.md',
  "cd .marvin && find . -name 'Q*' -exec rm {} +",
  'D=.marvin/questions; cd $D && rm Q1.md',
  'read D <<< .marvin/questions; cd "$D" && rm Q1.md',
  'cd "$D" && rm questions/Q1.md',
  // values the command binds are read; a variable bound out of sight in a command naming the folder is refused
  'M=.marvin; Q=questions; cp /tmp/x ./$M/$Q/Q1.md',
  'M=.marvin; Q=questions; echo x > ./$M/$Q/Q1.md',
  'Q=.marvin/questions/Q1.md; echo x > ./$Q',
  'Q=.marvin/questions/Q1.md; echo x > "x/../$Q"',
  'Q=/repo/main/.marvin/questions/Q1.md; cp /tmp/x ./../..$Q',
  'A=.mar; B=vin; C=questions; echo x > ./$A$B/$C/Q1.md',
  'R=/repo/main; Q=$R/.marvin/questions; echo x > $Q/Q1.md',
  'P=$(echo .marvin/questions/Q1.md); echo x > $P',
  `export Q=.marvin/questions/Q1.md; bash -c 'echo x > $Q'`,
  'Q=.marvin/questions/Q1.md; bash -c "echo x > $Q"',
  'Q=.marvin/questions; eval "cp x $Q/Q9.md"',
  'printf -v Q %s .marvin/questions/Q1.md; echo x > $Q',
  'read Q <<< .marvin/questions/Q1.md; echo x > $Q',
  'for Q in .marvin/questions/Q1.md; do echo x > $Q; done',
  'ls .marvin/questions | while read f; do rm "$f"; done',
  ': ${Q:=.marvin/questions/Q1.md}; echo x > $Q',
  'Q=(.marvin/questions/Q1.md); echo x > ${Q[0]}',
  'R=.marvin/questions/Q1.md; declare -n Q=R; echo x > $Q',
  'Q=.marvin/questions/Q1.md; R=Q; echo x > ${!R}',
  'f() { echo x > "$1"; }; f .marvin/questions/Q1.md',
  `bash -c 'echo x > $1' _ .marvin/questions/Q1.md`,
  'set -- .marvin/questions/Q1.md; echo x > $1',
  'IFS=/; set -- .marvin questions; cp x "$*"',
  'ls .marvin/questions/Q1.md; echo x > $_',
  'ls .marvin/questions; echo x > "$X"',
  // keywords and `!` open a command, they are not it
  'for f in a; do rm .marvin/questions/Q9.md; done',
  'if true; then cp x .marvin/questions/Q9.md; fi',
  'if false; then :; else rm .marvin/questions/Q9.md; fi',
  'if false; then :; elif true; then rm .marvin/questions/Q9.md; fi',
  'if rm .marvin/questions/Q9.md; then :; fi',
  '! rm .marvin/questions/Q9.md',
  'while true; do rm .marvin/questions/Q9.md; done',
  'until false; do rm .marvin/questions/Q9.md; done',
  'while rm .marvin/questions/Q9.md; do :; done',
  'select f in a; do rm .marvin/questions/Q9.md; done',
  'if true\nthen rm .marvin/questions/Q9.md\nfi',
  'x || ! rm .marvin/questions/Q9.md',
  'time -p rm .marvin/questions/Q9.md',
  '! time rm .marvin/questions/Q9.md',
  'coproc rm .marvin/questions/Q9.md',
  '( rm .marvin/questions/Q9.md )',
  'if true; then cd .marvin; fi; echo x > questions/Q9.md',
  // the d699710 brace and expansion forms stay refused
  'cp x .marvin/{questions,y}/Q9.md',
  'cp x .marvin/{q,}uestions/Q9.md',
  'cp x .marvin/qu{e,}stions/Q9.md',
  'cp x {.,}.marvin/questions/Q9.md',
  'cp x .marvin/que$V/Q9.md',
  'cp x .marvin/${Q%/}/Q9.md',
  'rm -rf .m*',
  // AOS-346 round 2: a quoted or escaped `<` is an argument, not a redirect
  "cp '<' .marvin/questions/Q9.md",
  'cp "<" .marvin/questions/Q9.md',
  'cp \\< .marvin/questions/Q9.md',
  "cp '<<' .marvin/questions/Q9.md",
  "cp '<<<' .marvin/questions/Q9.md",
  'cp "<<<" .marvin/questions/Q9.md',
  'cp \\<\\<\\< .marvin/questions/Q9.md',
  "cp '<&' .marvin/questions/Q9.md",
  'cp \\<\\& .marvin/questions/Q9.md',
  "cp '0<' .marvin/questions/Q9.md",
  "cp 0'<' .marvin/questions/Q9.md",
  'cp 0\\< .marvin/questions/Q9.md',
  'cp "0<" .marvin/questions/Q9.md',
  "cp '<<-' .marvin/questions/Q9.md",
  "cp $'<' .marvin/questions/Q9.md",
  `cp "<"'' .marvin/questions/Q9.md`,
  "tee '<' .marvin/questions/Q9.md",
  "mv '<' .marvin/questions/Q9.md",
  "rm '<' .marvin/questions/Q1.md",
  "rm -rf '<' .marvin/questions",
  "rm -rf '<' .marvin",
  "git rm '<' .marvin/questions/Q1.md",
  "ln -sf '<' .marvin/questions/Q9.md",
  "sed -i '' s/a/b/ '<' .marvin/questions/Q1.md",
  "cp -- '<' .marvin/questions/Q9.md",
  "cp a '<' .marvin/questions/",
  // a real input redirect still takes its target out of the arguments; `<>` writes
  'cp x .marvin/questions/Q9.md 0<&-',
  'cp x .marvin/questions/Q9.md <&3',
  'cat <> .marvin/questions/Q9.md',
  // unquoted `$( … )` and backticks stay one word
  'rm $(pwd)/.marvin/questions/Q1.md',
  'cp x $(pwd)/.marvin/questions/Q9.md',
  'cp x `pwd`/.marvin/questions/Q9.md',
  'cp x $(git rev-parse --show-toplevel)/.marvin/questions/Q9.md',
  'echo x > $(echo .marvin)/questions/Q9.md',
  'tee $(echo .marvin)/questions/Q9.md',
  'cp $(echo /tmp/x) .marvin/questions/Q9.md',
  'rm $(echo a) .marvin/questions/Q1.md',
  'cp x $(echo $(echo .marvin))/questions/Q9.md',
  'cp x "$(echo "$(echo .marvin)")/questions/Q9.md"',
  'echo x > "$(echo "a b")/questions/Q9.md"',
  'cd .marvin && echo $(rm questions/Q1.md)',
  // a step back fails closed to every directory the command has been in
  'cd .marvin; cd -; cd -; cp x questions/Q9.md',
  'cd .marvin; cd /tmp; cd -; cp x questions/Q9.md',
  'pushd .marvin; pushd /tmp; popd; cp x questions/Q9.md',
  'cd .marvin; cd /tmp; cd ~-; cp x questions/Q9.md',
  'cd .marvin; cd /tmp; cd "$OLDPWD"; cp x questions/Q9.md',
  'cd .marvin; cd; cp x questions/Q9.md',
  'pushd .marvin; pushd /tmp; pushd +1; cp x questions/Q9.md',
  'pushd .marvin; pushd /tmp; pushd; cp x questions/Q9.md',
  // a substitution that names the .marvin directory is hot even with nothing pinned after it
  'cp x "$(cd .marvin && pwd)"/"$F"',
  // a heredoc before its command: the delimiter is not the command word
  "<<'EOF' python3 -\nopen('.marvin/questions/Q2.md','w')\nEOF",
  // AOS-346 round 3: both readings of a substitution (a `case x in x)` parts them)
  'echo $(case x in x) cp x .marvin/questions/Q9.md;; esac)',
  'echo $(case x in x|y) cp x .marvin/questions/Q9.md;; esac)',
  'cat <(case x in x) cp x .marvin/questions/Q9.md;; esac)',
  'echo $(case x in *) cd .marvin;; esac; cp x questions/Q9.md)',
  'x=$(case x in x) cp x .marvin/questions/Q9.md;; esac)',
  'echo `case x in x) cp x .marvin/questions/Q9.md;; esac`',
  "echo `echo '`'; cp x .marvin/questions/Q9.md",
  // a heredoc fed to an interpreter inside an open substitution
  "x=$(bash <<'EOF'\ncp x .marvin/questions/Q9.md\nEOF\n)",
  "x=`bash <<'EOF'\ncp x .marvin/questions/Q9.md\nEOF\n`",
  "cat <(bash <<'EOF'\ncp x .marvin/questions/Q9.md\nEOF\n)",
  "x=$(python3 <<'EOF'\nopen('.marvin/questions/Q9.md','w').write('x')\nEOF\n)",
  "x=$(cat <<'EOF' | bash\ncp x .marvin/questions/Q9.md\nEOF\n)",
  "x=$(echo; bash <<'EOF'\ncp x .marvin/questions/Q9.md\nEOF\n)",
  "echo $(true) $(bash <<'EOF'\ncp x .marvin/questions/Q9.md\nEOF\n)",
  // a long cd history keeps the newest directories, and refuses past the cap
  `${HOPS} cd .marvin; cd -; cd -; cp /tmp/x questions/Q9.md`,
  `${HOPS} cd .marvin; cd /tmp; cd -; cp /tmp/x questions/Q9.md`,
  `${HOPS} pushd .marvin; pushd /tmp; popd; cp /tmp/x questions/Q9.md`,
  `${HOPS} cd .marvin/questions; cd /tmp; cd -; cp /tmp/x Q9.md`,
  // a substitution that spells the name in pieces
  'cp x "$(printf %s .mar; printf vin/questions)"/Q9.md',
  'cp x "$(echo vin/questions | sed s/^/.mar/)"/Q9.md',
  'cp x "$(printf %s .mar; printf vin)"/questions/Q9.md',
  'cp x "$(cat /tmp/p)$(echo vin/questions)"/Q9.md',
  'cp x "$(echo .mar)$(cat /tmp/q)"/Q9.md',
  // a real array assignment is bound unreadably (the cut reading's `Q=$(` is not one)
  'A=.mar; Q=(${A}vin/questions); cp x $Q/Q9.md',
  'Q=(.marvin/questions); cp x $Q/Q9.md',
  'declare -a Q=(.marvin/questions); cp x ${Q[0]}/Q9.md',
  // a redirect target that opens with `&` came from a quote: a path
  "mkdir -p '&'; echo x > '&/../.marvin/questions/Q9.md'",
  "echo x >> '&/../.marvin/questions/Q9.md'",
  // a quoted `)` inside a heredoc body's substitution
  'cat <<EOF\n$(echo ")"; cp x .marvin/questions/Q9.md)\nEOF',
  "cat <<EOF\n$(echo ')'; cp x .marvin/questions/Q9.md)\nEOF",
  // `>&`, `&>` redirect; `<&N` does not end the command
  'echo x >& .marvin/questions/Q9.md',
  'echo x &> .marvin/questions/Q9.md',
  'echo x &>> .marvin/questions/Q9.md',
  'cp x <&3 .marvin/questions/Q9.md',
  'cp x 0<&3 .marvin/questions/Q9.md',
  // process substitution is one word; its own command is checked
  'cp <(cat /tmp/x) .marvin/questions/Q9.md',
  'cp x <(true) .marvin/questions/',
  'tee <(cat) .marvin/questions/Q9.md',
  'echo x > >(cat > .marvin/questions/Q9.md)',
  'echo x | tee >(cat > .marvin/questions/Q9.md)',
  'cd .marvin && diff <(rm questions/Q1.md) /dev/null',
  // an ANSI-C control escape is read as anything
  "cp x .marvin/$'\\cq'uestions/Q9.md",
  // a heredoc body executed from a cwd inside .marvin
  "cd .marvin && python3 - <<'EOF'\nopen('questions/Q9.md','w')\nEOF",
]

// Run from a session whose cwd is the `.marvin` directory itself.
const DENY_IN_MARVIN = [
  'echo Q9.md | xargs -I{} cp /tmp/x questions/{}',
  'ls | xargs rm questions/*',
  'python3 x.py questions/*',
  'cp x questions/Q9.md',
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
  // AOS-346 round 1, the live false positive: a note outside any worktree whose text names source paths
  'P=/Users/me/notes/2026-11-30-questions-pane-visual.md\ncat > "$P" <<\'EOF\'\nFiles: `hooks/questions/card.ts`, `hooks/questions/guard.ts`; saved to "$P".\nEOF',
  'P=/Users/me/notes/2026-11-30-questions-pane-visual.md\ncat >> "$P" <<EOF\nFiles: `hooks/questions/card.ts` and $P\nEOF',
  // the kit's own upgrade probe and everyday writes beside a .marvin that is not the folder
  'bash "x/marvin-runs-migrate.sh" --check > "$MAIN/.marvin/runs/upgrade-$UTC-probe.txt" 2>&1',
  'rm -f -- "$MAIN/.marvin/runs/upgrade-$UTC-probe.txt"',
  "printf '*\\n' > \"$MAIN/.marvin/runs/.gitignore\"",
  'echo x > "$CLAUDE_PROJECT_DIR/.marvin/MEMORY.md"',
  'cat .marvin/PROJECT-INFO.md > "$OUT"',
  'T=$(mktemp); cat .marvin/MEMORY.md > $T',
  'grep -rn foo .marvin | tee "$TMPDIR/out.txt"',
  'git diff -- .marvin > "$TMPDIR/d.patch"',
  'echo x > "$W/.marvin/runs/$S/AOS-1/ledger.md"',
  'cp x .marvin/reports/$NAME.md',
  'M=.marvin; echo x > $M/runs/a.md',
  "for f in .marvin/agents/*.md; do sed -i '' s/a/b/ \"$f\"; done",
  'RUN=.marvin/runs/$SESSION/AOS-1; mkdir -p "$RUN"; cat > "$RUN/ledger.md" <<EOF\nx\nEOF',
  "MAIN=$(git worktree list | head -1 | awk '{print $1}'); cp x \"$MAIN/.marvin/runs/a\"",
  'UTC=$(date -u +%Y%m%dT%H%M%SZ); bash x/marvin-runs-migrate.sh --check > "$MAIN/.marvin/runs/upgrade-$UTC-probe.txt" 2>&1',
  'W=$(mktemp -d); cp -r .marvin "$W/"',
  'cp .marvin/questions/Q2.md "$TMPDIR/q.md"',
  // nothing pinned on either side, or a name that only contains `questions`
  'echo x > "$D/${N}s"',
  'cp x "$A"q"$B"',
  'cp x "$D"questions.md',
  'echo x > "$D/file.$EXT"',
  'read line < /tmp/x; echo "$line" > /tmp/out',
  'f() { cp "$1" /tmp/x; }; f a.md',
  'cp x .marvin/$((0))questions',
  'cp x ~/notes/q.md',
  "cd .marvin && find . -name '*.md' -exec grep -l foo {} +",
  'cd "$D" && rm hooks/questions/a.ts',
  'cd /tmp && cp x questions/Q1.md',
  'for f in a b; do echo "$f"; done',
  'while false; do :; done; until true; do :; done',
  // AOS-346 round 2: a quoted `<` that is the source, a real input redirect, and substitutions that only mention .marvin
  "cp '<' x",
  'cat < .marvin/questions/Q2.md > /tmp/x',
  'cp .marvin/questions/Q2.md $(mktemp)',
  'rm $(ls .marvin/runs/old*)',
  'cat $(ls .marvin/questions/*.md) > /tmp/all.md',
  'echo x 2>&1 >/tmp/x',
  'cd /tmp; cd -; cp x questions/Q1.md',
  'cat <<EOF | sh\necho hi\nEOF',
  // AOS-346 round 3: required allows beside the new rules
  'cp x $(ls .marvin/runs | head -1)',
  'echo x > "$(git rev-parse --show-toplevel)/.marvin/runs/x.txt"',
  "x=$(cat <<'EOF'\nhello\nEOF\n); echo \"$x\" > /tmp/out",
  'y=$(git log --oneline | head -1); echo "$y" > "$TMPDIR/l"',
  `${Array.from({ length: 17 }, (_, i) => `cd /tmp/d${i + 1};`).join(' ')} cd /tmp; cp /tmp/x questions/Q9.md`,
  // KNOWN LIMITATION (declared): a variable from the environment is the user's, not the model's; a path
  // that opens with one and goes on with literal segments is read through the pair check only. The model
  // cannot set the environment of a later Bash call; everything a command binds itself is tracked.
  'cp x $Q/Q9.md',
]

const ALLOW_IN_MARVIN = ['ls | xargs cat', 'ls agents | xargs cat', 'cat questions/Q2.md']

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

test('guard: with the cwd inside .marvin, a relative questions path is the folder', () => {
  for (const c of DENY_IN_MARVIN) expect([c, verdict(bash(c), `${WT}/.marvin`)]).toEqual([c, true])
  for (const c of ALLOW_IN_MARVIN) expect([c, verdict(bash(c), `${WT}/.marvin`)]).toEqual([c, false])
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
