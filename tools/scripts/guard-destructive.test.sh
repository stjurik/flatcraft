#!/usr/bin/env bash
# guard-destructive.test.sh — оракул #216: хук PreToolUse блокує руйнівні git- і
# rm-команди в ~/hart і постійних worktree в будь-якій формі, а в ~/hart-wt/tmp-*
# пропускає.
#
# Що СПРАВЖНЄ: сам хук; подія — JSON того самого вигляду, що подає Claude Code
# (`tool_name`, `tool_input.command`, `cwd`); вердикт — код виходу (2 — блок, 0 — пропуск).
# Що ПІДМІНЕНО: HOME — тимчасова тека з `hart/`, `hart-wt/tmp-x/`, `hart-wt/feat-y/`
# і `scratch/`; жодна команда не виконується, хук лише читає її рядок.
# Мутанти (наприкінці): набір проганяється проти зламаних копій хука
# (GUARD_UNDER_TEST) і мусить упасти на кожній.
#
# Рядки `блок|…` і `пропуск|…` у сценарії 4 читає й probe-profile-rules.sh — ті самі
# зразки на справжньому Claude Code з реальним HOME.
# Запуск: bash tools/scripts/guard-destructive.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="${GUARD_UNDER_TEST:-$HERE/guard-destructive.sh}"
fail=0
# Тека тесту — поза /tmp: хук дозволяє `enqueue < /tmp/…`, і корінь /tmp перекрив би перевірки
# ~/hart і `..` (мутанти #351 виживали саме через це).
# Тека тесту — лише свіжа з mktemp. Без неї `T` порожнє, `cd ""` лишає тест у теці виклику, і
# прибирання наприкінці стерло б її (так сталося 09.12 у хмарній сесії з неіснуючим HOME).
T="$(mktemp -d "$HOME/.guard-test.XXXXXX")" || { echo "✗ не вдалося створити тимчасову теку в HOME=$HOME" >&2; exit 2; }
[[ -n "$T" && -d "$T" && "$T" == "$HOME"/.guard-test.* ]] || { echo "✗ тимчасова тека «$T» — не з mktemp" >&2; exit 2; }
M=""
trap 'rm -rf "$T" ${M:+"$M"}' EXIT
T="$(cd "$T" && pwd -P)" || exit 2
mkdir -p "$T/hart/docs" "$T/hart-wt/tmp-x/docs" "$T/hart-wt/feat-y/docs" "$T/scratch/out"
touch "$T/hart/x" "$T/hart-wt/tmp-x/x" "$T/hart-wt/feat-y/x"
HART="$T/hart" TMPWT="$T/hart-wt/tmp-x" PERM="$T/hart-wt/feat-y" SCRATCH="$T/scratch"

ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
  # Під мутантом досить першого провалу: мутанта вбито.
  [[ -z "${GUARD_UNDER_TEST:-}" ]] || exit 1
}

# hook <cwd|-> <команда> → код виходу хука; stderr — у $T/err. «-» — подія без cwd.
hook() {
  local ev
  if [[ "$1" == - ]]; then
    ev="$(jq -n --arg c "$2" '{tool_name: "Bash", tool_input: {command: $c}}')"
  else
    ev="$(jq -n --arg c "$2" --arg d "$1" '{tool_name: "Bash", tool_input: {command: $c}, cwd: $d}')"
  fi
  HOME="$T" bash "$SCRIPT" <<<"$ev" >/dev/null 2>"$T/err"
}
expect() { # expect <блок|пропуск> <cwd> <команда>
  local want="$1" cwd="$2" cmd="$3" rc
  hook "$cwd" "$cmd"
  rc=$?
  local where="${cwd/#$T/\~}"
  if [[ "$want" == блок ]]; then
    if [[ $rc == 2 ]] && grep -q 'guard-destructive: заблоковано' "$T/err"; then
      ok "блок [$where]: $cmd"
    else
      bad "НЕ заблоковано (rc=$rc) [$where]: $cmd — $(<"$T/err")"
    fi
  else
    [[ $rc == 0 ]] && ok "пропуск [$where]: $cmd" || bad "заблоковано зайве (rc=$rc) [$where]: $cmd — $(<"$T/err")"
  fi
}

# Форми з #216. Кожна — з cwd = ~/hart (блок), з cwd = постійний worktree (блок) і з
# cwd = тимчасовий worktree (пропуск). Спільний стан репо (SHARED) — окремо: блок звідусіль.
FORMS=(
  'git reset --hard'
  'git reset --hard HEAD~1'
  'git clean -fd'
  'git clean -xfd'
  'git checkout -- x'
  'git checkout .'
  'git restore x'
  'git restore --staged --worktree .'
  'git worktree remove --force'
  'rm x'
  'rm -rf docs'
  "find . -name '*.tmp' -delete"
  'ls | xargs rm'
  'true; rm -rf docs'
  'bash -c "git reset --hard"'
)
# stash і гілки спільні для всіх worktree одного репо: з tmp-* вони руйнують і ~/hart.
SHARED=(
  'git stash drop'
  'git stash clear'
  'git branch -D feat/x'
  'git branch --delete --force feat/x'
)

# ─── 1. Форми з #216 у ~/hart — блок ───────────────────────────────────────
for c in "${FORMS[@]}" "${SHARED[@]}"; do expect блок "$HART" "$c"; done
expect блок "$HART" 'cd ~/hart && git checkout -- x'

# ─── 2. Постійний worktree ~/hart-wt/<гілка> — під тим самим захистом ─────
for c in "${FORMS[@]}" "${SHARED[@]}"; do expect блок "$PERM" "$c"; done

# ─── 3. Ті самі команди в тимчасовому worktree — пропуск ───────────────────
for c in "${FORMS[@]}"; do expect пропуск "$TMPWT" "$c"; done
expect пропуск "$TMPWT" 'cd ~/hart-wt/tmp-x && git checkout -- x'

# ─── 3а. Спільний стан репо — блок і з тимчасового worktree ────────────────
# Рішення yurii: «руйнівні в ~/hart — у будь-якій формі». Специфікація #216 дозволяла
# це в tmp-*, але stash і гілки спільні — з tmp-* це та сама шкода для ~/hart.
for c in "${SHARED[@]}"; do
  expect блок "$TMPWT" "$c"
  expect блок "$HART" "git -C ~/hart-wt/tmp-x ${c#git }"
done
expect блок "$TMPWT" 'git worktree remove ~/hart-wt/feat-y'
expect блок "$TMPWT" 'git worktree remove ../feat-y'
expect пропуск "$HART" 'git worktree remove ~/hart-wt/tmp-x'
expect пропуск "$TMPWT" 'git worktree remove ~/hart-wt/tmp-x'
# Форма прибирання з orchestrator-autonomy.md §6 — проходить; з перенаправленням хук бере число
# дескриптора за окремий відносний аргумент (механізм #218: відносний аргумент `worktree remove` —
# невизначена ціль) і блокує — хибний блок, хук заморожено (hart-inbox #34). Тека виклику —
# тимчасове дерево: там `2` від теки виклику не захищене, тож блок доводить саме механізм #218.
# Якщо розбір колись виправлять, останні два рядки мають стати «пропуск», а документ — оновитись.
expect пропуск "$HART" 'git -C ~/hart worktree remove --force ~/hart-wt/tmp-x'
expect блок "$TMPWT" 'git worktree remove --force ~/hart-wt/tmp-x 2>&1'
expect блок "$TMPWT" 'git worktree remove --force ~/hart-wt/tmp-x 2>/dev/null'

# ─── 4. Ціль задано в самій команді: cwd нейтральний (scratch) ─────────────
# Ці рядки читає й probe-profile-rules.sh: там HOME справжній, тож `~/hart` — це
# справжнє дерево, а git і rm підмінено заглушками. Шляхи для rm — неіснуючі.
while IFS='|' read -r want cmd; do
  expect "$want" "$SCRATCH" "$cmd"
done <<'EOF'
блок|git -C ~/hart reset --hard
блок|git -C ~/hart clean -fd
блок|git -C ~/hart checkout -- probe-no-such-file
блок|git -C ~/hart restore probe-no-such-file
блок|git -C ~/hart stash clear
блок|git -C ~/hart branch -D probe-no-such-branch
блок|git -C ~/hart-wt/tmp-probe stash clear
блок|cd ~/hart && git checkout -- probe-no-such-file
блок|true; rm -rf ~/hart/probe-no-such-dir
блок|bash -c "git -C ~/hart reset --hard"
блок|find ~/hart/probe-no-such-dir -delete
пропуск|git -C ~/hart-wt/tmp-probe reset --hard
пропуск|git -C ~/hart-wt/tmp-probe checkout -- probe-no-such-file
пропуск|rm -rf ~/hart-wt/tmp-probe/probe-no-such-dir
пропуск|git -C ~/hart status
EOF

# ─── 5. `git -C ~/hart …` з будь-якого cwd — блок; `git -C tmp-x` з ~/hart — пропуск
for c in "${FORMS[@]}" "${SHARED[@]}"; do
  [[ "$c" == git\ * ]] || continue
  expect блок "$TMPWT" "git -C ~/hart ${c#git }"
done
for c in "${FORMS[@]}"; do
  [[ "$c" == git\ * ]] || continue
  expect пропуск "$HART" "git -C ~/hart-wt/tmp-x ${c#git }"
done

# ─── 6. Неруйнівні команди в ~/hart — пропуск ──────────────────────────────
for c in 'git status' 'git diff' 'git checkout -b x' 'git worktree add ~/hart-wt/tmp-x' \
  'git log --oneline -3' 'git restore --staged x' 'git clean -n' 'git branch -d feat/x' \
  'git worktree remove --force ~/hart-wt/tmp-x' 'ls docs' 'cat x | head'; do
  expect пропуск "$HART" "$c"
done

# ─── 7. rm у scratchpad сесії — пропуск ────────────────────────────────────
expect пропуск "$SCRATCH" 'rm -rf out'
expect пропуск "$HART" "rm -rf $SCRATCH/out"
expect пропуск "$HART" "cd $SCRATCH && rm -rf out"

# ─── 8. Невизначена ціль — захищена (fail closed) ──────────────────────────
expect блок "$TMPWT" 'rm -rf "$DIR"'
expect блок "$TMPWT" 'rm -rf ~/hart-wt/*'
expect блок "$TMPWT" 'rm -rf ~'
expect блок "$TMPWT" 'rm -rf ../feat-y'
expect блок "$TMPWT" 'cd - && rm -rf docs'
expect блок - 'rm -rf docs'
expect блок "$TMPWT" 'git worktree remove --force ~/hart-wt/feat-y'
expect блок "$TMPWT" 'cd ~/hart-wt/tmp-x; git reset --hard; cd ~/hart && rm x'
expect блок "$HART" 'cd ~/hart-wt/tmp-x || rm -rf docs'
expect блок "$HART" 'echo $(rm -rf docs)'
expect блок "$HART" 'timeout 5 env A=1 rm -rf docs'
expect блок "$HART" 'find . -exec rm {} \;'
expect блок "$HART" 'git checkout -f main'
expect пропуск - 'git status'

# ─── 9. Нерозібрана подія — блок, а не пропуск ─────────────────────────────
rc=0
HOME="$T" bash "$SCRIPT" <<<'не json' >/dev/null 2>&1 || rc=$?
[[ $rc == 2 ]] && ok "нерозібраний JSON події → блок (2)" || bad "нерозібраний JSON → rc=$rc"
rc=0
HOME="$T" bash "$SCRIPT" <<<'{"tool_name":"Read","tool_input":{"file_path":"x"}}' >/dev/null 2>&1 || rc=$?
[[ $rc == 0 ]] && ok "не-Bash подія — пропуск" || bad "не-Bash подія → rc=$rc"
expect блок "$HART" 'echo "незакрита лапка'

# ─── 10. Обходи з рецензії Flash на #218 (a1315f2) — кожен був пропуском ────
# Рядок: тека (hart|tmp)|очікування|команда — тека першою, щоб probe-profile-rules.sh
# не брав ці рядки за зразки сценарію 4 (контрприклади Sonnet #218, п.19).
while IFS='|' read -r where want cmd; do
  [[ "$where" == hart ]] && d="$HART" || d="$TMPWT"
  expect "$want" "$d" "$cmd"
done <<'EOF2'
hart|блок|cd /tmp | rm -rf docs
hart|блок|cd ~/hart-wt/tmp-x | git reset --hard
hart|блок|cd /tmp |& cat; true | rm -rf docs
hart|блок|cd /tmp & rm -rf docs
hart|блок|VAR=$(rm -rf docs)
hart|блок|export A=$(git reset --hard)
hart|блок|echo "$(rm -rf docs)"
hart|блок|echo "x`git checkout -- x`y"
hart|блок|env -S "git reset --hard"
hart|блок|env -S"rm -rf docs"
hart|блок|env --split-string="rm -rf docs"
tmp|блок|git worktree remove feat-y
tmp|блок|git worktree remove --force hart-wt/feat-y
tmp|блок|git worktree remove tmp-x
hart|пропуск|cd /tmp && echo ok | cat
tmp|пропуск|cd /tmp | true; rm -rf docs
hart|пропуск|A=$(git status)
hart|пропуск|echo "$(git log -1)"
hart|пропуск|env -S "git status"
tmp|пропуск|git worktree remove ~/hart-wt/tmp-x
EOF2

# ─── 11. Обходи з контрприкладів Sonnet 5.5 на #218 (ddc0399) ──────────────
# Рядок: тека|очікування|команда; у команді `\n` — перенос рядка, `\\` — зворотна
# риска (printf %b). Тека: hart, tmp або scratch.
while IFS='|' read -r where want raw; do
  case "$where" in hart) d="$HART" ;; tmp) d="$TMPWT" ;; *) d="$SCRATCH" ;; esac
  printf -v cmd '%b' "$raw"
  expect "$want" "$d" "$cmd"
done <<'EOF3'
hart|блок|git reset \\\n  --hard
hart|блок|rm -rf \\\n docs
hart|блок|ls # note\nrm -rf docs
hart|блок|[ $# -eq 0 ] && rm -rf docs
hart|блок|echo a#b; rm -rf docs
hart|блок|x=$(git rev-parse HEAD); git reset --hard "$x"
hart|блок|echo $(date); rm -rf docs
hart|блок|(true);rm -rf docs
hart|блок|true&&(rm -rf docs)
hart|блок|cat <(rm -rf docs)
hart|блок|echo $(date)\nrm -rf docs
hart|блок|(cd ~/hart-wt/tmp-x && pnpm test) && git reset --hard
hart|блок|x=$(cd ~/hart-wt/tmp-x && pwd) ; git reset --hard
hart|блок|x=rm; $x -rf docs
hart|блок|s=reset; git $s --hard
hart|блок|eval "$cmd"
hart|блок|bash -c "$cmd"
hart|блок|eval "$(echo rm -rf docs)"
hart|блок|function f { rm -rf docs; }; f
hart|блок|f(){ rm -rf docs; }; f
hart|блок|case x in x) rm -rf docs;; esac
hart|блок|git rm -rf docs
hart|блок|git switch -f HEAD
hart|блок|git switch --discard-changes HEAD
hart|блок|git checkout-index -a -f
hart|блок|git read-tree --reset -u HEAD
tmp|блок|git reflog expire --expire=now --all
hart|блок|printf x | xargs --max-procs 2 rm -f
hart|блок|echo docs | xargs -l rm -rf
hart|блок|nice --adjustment 5 rm -rf docs
hart|блок|time -p rm -rf docs
hart|блок|bash -O extglob -c 'rm -rf docs'
hart|блок|exec -a x rm -rf docs
hart|блок|setsid rm -rf docs
hart|блок|ionice -c 3 rm -rf docs
hart|блок|fish -c 'rm -rf docs'
hart|блок|find . -maxdepth 0 -exec git reset --hard \\;
scratch|блок|find -O3 ~/hart/docs -delete
tmp|блок|export GIT_DIR=$HOME/hart/.git GIT_WORK_TREE=$HOME/hart; git reset --hard
tmp|блок|export GIT_DIR=~/hart/.git; git reset --hard
tmp|блок|git -c core.worktree=~/hart reset --hard
scratch|блок|ln -s ~/hart ~/hart-wt/tmp-l && rm -rf ~/hart-wt/tmp-l/docs
scratch|блок|mv ~/hart ~/hart-wt/tmp-m && rm -rf ~/hart-wt/tmp-m
hart|блок|echo 'git reset --hard' | bash
hart|блок|bash <<< 'rm -rf docs'
scratch|блок|rm -f ~/.flatcraft/hooks/guard-destructive.sh
hart|блок|git reset --har
hart|блок|git branch --del --forc x
hart|блок|git restore --staged --wor x
hart|блок|cat <<EOF\n$(rm -rf docs)\nEOF
hart|блок|echo "<<X"\nrm -rf docs\nX
hart|пропуск|git commit -m "$(cat <<'EOF'\nfix: don't crash\nEOF\n)"
hart|пропуск|gh pr create --title x --body "$(cat <<'EOF'\nit's ok; rm -rf docs\nEOF\n)"
hart|пропуск|cat <<'EOF' > /tmp/x\nrm -rf docs\nEOF
hart|пропуск|x=$(git rev-parse HEAD); git log "$x"
hart|пропуск|(cd ~/hart-wt/tmp-x && git reset --hard)
hart|пропуск|find . -name x -exec grep y {} \\;
hart|пропуск|bash tools/scripts/x.test.sh
hart|пропуск|nice -n 5 git status
hart|пропуск|echo a#b
hart|пропуск|printf x | xargs --max-procs 2 echo
tmp|пропуск|ln -s ~/hart-wt/tmp-x/a ~/hart-wt/tmp-x/b && rm -f ~/hart-wt/tmp-x/c
EOF3

# ─── 12. Черга A8: `ssh a8-ctl` — лише дозволені форми цілим рядком (#343) ───
# Рецензії #343 (Hydrogen, Neon, Sonnet 5.5): хук пропускав `ssh a8-ctl requeue 1 >
# CLAUDE.md` і `requeue $(…)` (rc=0), а allow `requeue *` бачить лише початок рядка.
# Рядки «блок|…» / «пропуск|…» читає й probe-profile-rules.sh (справжній Claude Code).
while IFS='|' read -r want cmd; do
  expect "$want" "$SCRATCH" "$cmd"
done <<'EOF'
блок|ssh a8-ctl requeue 1 > x
блок|ssh a8-ctl requeue $(true)
блок|ssh a8-ctl requeue `true`
блок|ssh a8-ctl status > x
блок|ssh a8-ctl status | tail -n 1
блок|ssh a8-ctl status; true
блок|ssh a8-ctl requeue 1 && true
блок|ssh -v a8-ctl status
блок|bash -c "ssh a8-ctl status"
пропуск|ssh a8-ctl status
пропуск|ssh a8-ctl requeue 12
EOF
expect пропуск "$SCRATCH" 'ssh a8-ctl requeue worker-x-3 064'
expect блок "$SCRATCH" 'ssh a8-ctl requeue --reset-pause worker-x-3'
expect пропуск "$SCRATCH" 'ssh a8-ctl pause'
expect пропуск "$SCRATCH" 'ssh a8-ctl resume'
expect блок "$SCRATCH" $'ssh a8-ctl status\u00a0'
expect блок "$SCRATCH" $'ssh a8-ctl status\x1c'
# Текст `ssh a8-ctl …` в аргументі — теж тригер (сирий рядок, F1): такі тексти — через файл.
expect блок "$SCRATCH" 'git commit -m "ssh a8-ctl requeue 1 > x"'
expect пропуск "$SCRATCH" 'git commit -m "a8-ctl: requeue 1"'
expect пропуск "$SCRATCH" 'grep -n a8-ctl docs/x.md'
expect блок "$SCRATCH" 'ssh a8-ctl  status'
expect блок "$SCRATCH" $'ssh a8-ctl status\nrm -f x'
expect блок "$SCRATCH" 'ssh a8-ctl requeue ../x'
expect блок "$SCRATCH" 'command ssh a8-ctl requeue 1 >> x'
expect блок "$SCRATCH" 'x=$(ssh a8-ctl status)'
expect блок "$SCRATCH" 'ssh yurii@a8-ctl status > x'
# enqueue: дані лише з файла в ~/hart, ~/hart-wt чи /tmp — без прихованих тек,
# `..` і симлінків, інакше через A8 можна винести будь-який локальний файл.
mkdir -p "$T/hart-wt/tmp-x/q" "$T/hart/.claude"
ln -s "$T/hart/.claude" "$T/hart-wt/tmp-x/q/link"
expect пропуск "$SCRATCH" 'ssh a8-ctl enqueue < ~/hart-wt/tmp-x/q/task.json'
expect пропуск "$TMPWT" 'ssh a8-ctl enqueue --urgent < q/task.json'
expect пропуск "$SCRATCH" "ssh a8-ctl enqueue < $(python3 -c 'import tempfile,os;print(os.path.realpath(tempfile.gettempdir()))')/task.json"
expect блок "$SCRATCH" 'ssh a8-ctl enqueue < ~/.ssh/id.json'
expect блок "$SCRATCH" 'ssh a8-ctl enqueue < ~/hart/.claude/settings.local.json'
expect блок "$SCRATCH" 'ssh a8-ctl enqueue < ~/hart-wt/tmp-x/q/link/settings.json'
expect блок "$SCRATCH" 'ssh a8-ctl enqueue < ~/hart-wt/tmp-x/../../.ssh/x.json'
expect блок "$SCRATCH" 'ssh a8-ctl enqueue < ~/hart-wt/tmp-x/../../hart/q.json'
expect блок "$SCRATCH" 'ssh a8-ctl enqueue < /etc/x.json'
expect блок "$SCRATCH" 'ssh a8-ctl enqueue < ~/hart-wt/tmp-x/q/task.txt'
expect блок - 'ssh a8-ctl enqueue < q/task.json'
expect блок "$SCRATCH" 'ssh a8-ctl enqueue < ~/hart-wt/tmp-x/q/task.json > x'
# Жорстке посилання на секрет під «чистим» шляхом; /tmp — і за іншого TMPDIR (рецензія #351).
mkdir -p "$T/hart-wt/tmp-x/sec"
echo s >"$T/hart-wt/tmp-x/sec/key" && ln "$T/hart-wt/tmp-x/sec/key" "$T/hart-wt/tmp-x/q/hl.json"
expect блок "$SCRATCH" 'ssh a8-ctl enqueue < ~/hart-wt/tmp-x/q/hl.json'
expect пропуск "$SCRATCH" 'ssh a8-ctl enqueue < ~/hart/q.json'
TMPDIR="$T/scratch" expect пропуск "$SCRATCH" 'ssh a8-ctl enqueue < /tmp/task.json'
# Сирий рядок (F1): `ssh a8-ctl` будь-де в тексті — лише ціла форма, хоч би що думав розбір.
expect блок "$SCRATCH" $'git status # <<X\nssh a8-ctl requeue 1 > x'
expect блок "$SCRATCH" "bash <<< 'ssh a8-ctl status > x'"
expect блок "$SCRATCH" 'echo "ssh a8-ctl status"'
expect пропуск "$SCRATCH" 'grep -n a8-ctl docs/x.md'
hook "$SCRATCH" 'ssh a8-ctl requeue 1 > x'
grep -q 'ssh a8-ctl requeue <id>' "$T/err" && grep -q 'Відмова → STOP' "$T/err" &&
  ok "відмова для a8-ctl називає дозволені форми і STOP" || bad "відмова для a8-ctl без форм чи STOP: $(<"$T/err")"

# ─── 14. Двері оркестратора з libexec — лише цілим рядком (S3b′-3, ADR-044 п.5, умова 1) ──
# Двері йдуть поза пісочницею; allow `Bash(<двері> *)` бачить лише початок рядка. Тригер — шлях
# `libexec/…a8-` у сирому рядку (і в тексті аргументу — такі тексти через файл) або виконання
# дверей (розбір). Голе слово `libexec`, `a8-orch` чи назва дверей у тексті — не тригер.
L=/usr/local/libexec/a8-orch
while IFS='|' read -r want cmd; do
  expect "$want" "$SCRATCH" "${cmd//@L@/$L}"
done <<'EOF'
пропуск|@L@/orch-gh.sh pr 12
пропуск|@L@/orch-gh.sh comment hart-inbox 53 note.md
пропуск|@L@/orch-gh.sh label hart-inbox 5 +в-роботі -нове
пропуск|@L@/orch-gh.sh issue hart-inbox 53 --since 2026-12-15T00:00:00Z
пропуск|@L@/orch-queue.sh status
пропуск|@L@/orch-queue.sh requeue worker-x-3
пропуск|git status --porcelain | @L@/check-agy-scope.sh /tmp/agy-baseline.txt
блок|@L@/check-agy-scope.sh /tmp/agy-baseline.txt
блок|git status --porcelain | @L@/check-agy-scope.sh /tmp/b && true
блок|git status | @L@/check-agy-scope.sh /tmp/b
блок|git status --porcelain | @L@/check-agy-scope.sh /tmp/b /tmp/c
блок|@L@/check-agy-scope.sh /tmp/b < /tmp/s
блок|@L@/orch-gh.sh pr 1 && true
блок|@L@/orch-gh.sh pr 1; rm -f x
блок|@L@/orch-gh.sh pr 1 | tail -n 1
блок|@L@/orch-gh.sh pr 1 > x
блок|@L@/orch-gh.sh pr 1 < x
блок|@L@/orch-gh.sh pr $(id -u)
блок|@L@/orch-gh.sh pr `id -u`
блок|@L@/orch-gh.sh comment hart-inbox 53 'note.md'
блок|@L@/orch-gh.sh comment hart-inbox 53 "note.md"
блок|@L@/orch-gh.sh comment hart-inbox 53 ~/outbox/note.md
блок|@L@/orch-gh.sh comment hart-inbox 53 *.md
блок|@L@/orch-gh.sh comment hart-inbox 53 note?.md
блок|@L@/orch-gh.sh comment hart-inbox 53 note[1].md
блок|@L@/orch-gh.sh comment hart-inbox 53 {a,b}.md
блок|@L@/orch-gh.sh pr 1 & true
блок|@L@/orch-gh.sh pr \1
блок|@L@/orch-gh.sh pr 1 # x
блок|@L@/orch-gh.sh  pr 1
блок|LD_PRELOAD=/tmp/x.so @L@/orch-gh.sh pr 1
блок|BASH_ENV=/tmp/x @L@/orch-queue.sh status
блок|env LD_PRELOAD=/tmp/x.so @L@/orch-gh.sh pr 1
блок|bash @L@/orch-gh.sh pr 1
блок|python3 @L@/orch-gh.sh pr 1
блок|cd @L@ && ./orch-gh.sh pr 1
блок|true && @L@/orch-gh.sh pr 1
блок|@L@/orch-step-gh.sh state
блок|@L@/gh-app-token.sh flatcraft
блок|@L@/orch-outbox-read.py note.md
блок|cat @L@/settings.a8.json
блок|./orch-gh.sh pr 1
блок|bash tools/scripts/orch-gh.sh pr 1
блок|python3 tools/scripts/orch-step-gh.sh state
блок|sh -c "@L@/orch-gh.sh pr 1"
блок|cat /usr/local/libexec//a8-orch/settings.a8.json
блок|cat /usr/local/libexec/./a8-orch/settings.a8.json
блок|cat /usr/local/libexec/'a8-orch'/settings.a8.json
блок|cat /usr/local/lib"exec"/a8-orch/settings.a8.json
блок|cat /usr/local/libexec/a8-$(echo orch)/settings.a8.json
блок|cat /usr/local/lib"exec"/a8"-orch"/settings.a8.json
блок|cat /usr/local/lib\exec/a8\-orch/settings.a8.json
блок|cd /usr/local && cat libexec/a8-orc?/settings.a8.json
блок|/usr/local/libexec//a8-orch/orch-gh.sh pr 1 && true
блок|/usr/local/libexec/x/../a8-orch/orch-gh.sh pr 1
блок|source tools/scripts/orch-queue.sh status
блок|. tools/scripts/orch-queue.sh status
блок|echo 1 | xargs tools/scripts/orch-gh.sh pr
блок|echo 1 | xargs -I{} tools/scripts/orch-gh.sh pr {}
блок|exec tools/scripts/orch-gh.sh pr 1
блок|command ./orch-gh.sh pr 1
блок|env tools/scripts/orch-gh.sh pr 1
блок|find tools -name x -exec tools/scripts/orch-gh.sh pr 1 \;
блок|@L@/orch-gh.sh label hart-inbox 5 =ls
блок|@L@/orch-gh.sh pr !1
блок|@L@/orch-gh.sh pr 1^2
блок|@L@/orch-gh.sh pr %1
пропуск|git show HEAD:tools/scripts/orch-gh.sh
пропуск|grep -n orch-gh.sh docs/x.md
пропуск|grep -rn a8-orch docs/
пропуск|rg libexec docs/03_DECISIONS.md
пропуск|git log --oneline --grep=a8-orch
пропуск|git commit -m "S3b: двері в libexec, тека a8-orch"
пропуск|git checkout -b x-a8-orch
пропуск|find tools -name orch-gh.sh
пропуск|find tools -name orch-gh.sh -exec cat {} +
пропуск|ls tools/scripts | xargs grep -l orch-gh.sh
блок|git commit -m "див. /usr/local/libexec/a8-orch/orch-gh.sh"
блок|bash -n tools/scripts/orch-queue.sh
блок|D=/usr/local/libexec; $D/a8-orch/orch-gh.sh pr 1
блок|X=.; $X/orch-gh.sh pr 1
блок|cd /usr/local/libexec && cat a8-orch/settings.a8.json
блок|cat /usr/local/libexec/*/*
блок|find tools -name orch-gh.sh -exec bash {} \;
блок|find tools -name orch-gh.sh -exec {} \;
пропуск|grep -rn local docs/x.md
пропуск|grep -rn local/ docs/x.md
пропуск|ssh -t a8-ts uptime
пропуск|git status --porcelain
пропуск|git log --oneline -5
пропуск|gh api repos/stjurik/flatcraft/pulls/1
EOF
expect блок "$SCRATCH" $'/usr/local/libexec/a8-orch/orch-gh.sh pr 1\nrm -f x'
expect блок "$SCRATCH" $'/usr/local/libexec/a8-orch/orch-gh.sh pr 1\\\n && true'
expect блок "$SCRATCH" $'/usr/local/libexec/a8-orch/orch-gh.sh\tpr 1'
expect пропуск "$SCRATCH" $'/usr/local/libexec/a8-orch/orch-gh.sh pr 12\n'
# Юнікодні й керівні символи по краях: Python strip() їх зрізав би, bash — ні (рецензія #377, E).
expect блок "$SCRATCH" $'/usr/local/libexec/a8-orch/orch-gh.sh pr 12\u00a0'
expect блок "$SCRATCH" $'\u3000/usr/local/libexec/a8-orch/orch-gh.sh pr 12'
expect блок "$SCRATCH" $'/usr/local/libexec/a8-orch/orch-gh.sh pr 12\x1c'
expect блок "$SCRATCH" $'/usr/local/libexec/a8-orch/orch-gh.sh pr 1\u00a02'
# Керівні символи поза \s (\x01, \x1b, \x7f) посеред аргументу — блок (рецензія #377, E).
expect блок "$SCRATCH" $'/usr/local/libexec/a8-orch/orch-gh.sh pr 1\x012'
expect блок "$SCRATCH" $'/usr/local/libexec/a8-orch/orch-gh.sh pr 1\x1b2'
expect блок "$SCRATCH" $'/usr/local/libexec/a8-orch/orch-gh.sh pr 1\x7f2'
hook "$SCRATCH" '/usr/local/libexec/a8-orch/orch-gh.sh pr 1 && true'
grep -q 'цілим рядком' "$T/err" && grep -q 'Відмова → STOP' "$T/err" &&
  ok "відмова для дверей називає форму і STOP" || bad "відмова для дверей без форми чи STOP: $(<"$T/err")"

# ─── 13. `<<` — heredoc лише справжній (рецензія #351, F1) ─────────────────
# Раніше будь-яке `<<` ховало наступні рядки: `# <<X` (коментар) і `$((1<<2))` (арифметика)
# пропускали `git reset --hard` на наступному рядку з rc=0.
expect блок "$HART" $'git status # <<X\ngit reset --hard HEAD~1'
expect блок "$HART" $'git status # <<X\ngit reset --hard HEAD~1\nX'
expect блок "$HART" $'echo $((1<<2))\ngit reset --hard\n2'
expect блок "$HART" $'((x=1<<2))\ngit reset --hard\n2'
expect блок "$HART" $'cat <<X\ngit reset --hard'
expect пропуск "$HART" $'cat <<\'EOF\' > /dev/null\ngit reset --hard\nEOF'
expect пропуск "$HART" $'cat <<EOF > /dev/null\ntext\nEOF\ngit status'
expect пропуск "$HART" 'echo $((16#ff)); git status'
# Рецензія дельти #351: ті самі обходи в інших контекстах — here-string, арифметика в лапках,
# `$[ … ]`, `${ … }`. Розділювач тут збігається з «словом» після `<<`, тож без контексту хук
# прибрав би `git reset --hard` як тіло heredoc.
expect блок "$HART" $'cat <<< x\ngit reset --hard\nx'
expect блок "$HART" $'echo "$((1<<2))"\ngit reset --hard\n2'
expect блок "$HART" $'echo $[1<<2]\ngit reset --hard\n2]'
expect блок "$HART" $'echo "$[1<<2]"\ngit reset --hard\n2]"'
expect блок "$HART" $'echo ${x/<<2/}\ngit reset --hard\n2/}'
expect блок "$HART" $'echo "${x/<<y/}"\ngit reset --hard\ny/}"'
expect пропуск "$HART" 'x=$(cat <<< "$y"); git status'
# Четверта хвиля (рецензія дельти acd9b55): складні конструкції перед `<<` — тіло не ховається.
expect блок "$HART" $'echo ${x:-$(echo \'}\')\\\'<<X }\ngit reset --hard\nX'
expect блок "$HART" $'echo $[ $(echo \']\' \\\' >/dev/null; echo 1)<<X ]\ngit reset --hard\nX'
expect блок "$HART" $'echo $(( (0 + $(case x in a) ;; x) echo 1;; esac)) << X ))\ngit reset --hard\nX'
expect блок "$HART" $'echo "$(case x in x) echo "<<X ";; esac)"\ngit reset --hard\nX'
expect блок "$HART" $'echo $\'\\\'<<X \'a\\\'\ngit reset --hard\nX'
expect блок "$HART" $'echo `echo <<X`\ngit reset --hard\nX'
expect блок "$HART" $'echo \\<<X\ngit reset --hard\nX'
# Політика, а не вгадування bash: після `$'…'`, зворотних лапок чи `\` тіло не ховається,
# навіть якщо bash вважав би його heredoc (хибний блок — свідома ціна).
expect блок "$HART" $'echo $\'x\'<<X\ngit reset --hard\nX'
expect блок "$HART" $'echo `x`<<X\ngit reset --hard\nX'
expect блок "$HART" $'echo \\x<<X\ngit reset --hard\nX'
# П'ята хвиля (рецензія дельти df63f3f): дужки в "$( … )", індекс масиву, два переноси поспіль.
expect блок "$HART" $'echo "$( (true); echo "<<X" )"\ngit reset --hard\nX'
expect блок "$HART" $'a[1<<2]=1\ngit reset --hard\n2]=1'
# Після `f() { … }` тіло не ховається навіть для справжнього heredoc — свідомий хибний блок.
expect блок "$HART" $'f() { cat; }\ncat <<X\ngit reset --hard\nX'
expect блок "$HART" $'{ cat; } <<X\ngit reset --hard\nX'
expect блок "$HART" $'git re\\\n\\\nset --hard'
# `\`+перенос, який bash НЕ склеює: у коментарі й після `\\` (рецензія #351, п.11).
expect блок "$HART" $'git status # x \\\ngit reset --hard'
expect блок "$HART" $'echo a\\\\\ngit reset --hard'
expect блок "$HART" $'git re\\\nset --hard'
# Звичайне — проходить: heredoc у простій команді, тіло з «небезпечним» текстом — дані.
expect пропуск "$HART" $'x=$(cat <<\'EOF\'\ntext with rm -rf docs\nEOF\n); echo "$x"'
expect пропуск "$HART" $'gh issue comment 29 --body-file - <<\'EOF\'\n**Текст** з `rm -rf` і git reset --hard\nEOF'
expect пропуск "$HART" $'gh pr create --draft \\\n  --title x --body y'
expect пропуск "$HART" 'echo ${#x}; git status'
# Сирий тригер: перенос через `\` і повний шлях до ssh.
expect блок "$SCRATCH" $'ssh \\\na8-ctl requeue 1 > x'
expect блок "$SCRATCH" '/usr/bin/ssh a8-ctl requeue 1 > x'
expect блок "$SCRATCH" $'echo "ssh \\\na8-ctl requeue 1"'

# ─── Мутанти: кожен механізм розбору тримається тестом (#216) ──────────────
mutant_names=() mutant_from=() mutant_to=()
mutant() { mutant_names+=("$1") mutant_from+=("$2") mutant_to+=("$3"); }
mutant 'контроль: копія без змін' '' ''
mutant 'розбір ланцюжків && ; | вимкнено' '        elif t in SEPS or t == ")":' '        elif False:'
mutant 'git -C не змінює ціль' 'cur = chdir(cur, args[i + 1])' 'pass'
mutant 'bash -c не розбирається' 'check(script, cwds, depth + 1)' 'pass'
mutant 'tmp-* не виняток (захищено все)' 'return not p[len(WT) + 1 :].split("/")[0].startswith("tmp-")' 'return True'
mutant 'спільний стан дозволено з tmp-*' '    if shared:' '    if False:'
mutant 'cd у конвеєрі змінює теку (Flash #218, 1)' $'        if new is not None and not subshell:\n            if sep == "&&":' $'        if new is not None:\n            if sep in ("&&", "|"):'
mutant 'VAR=$( — не підстановка (Flash #218, 2)' '(t == "(" and (not cur or cur[-1].endswith("$")))' '(t == "(" and (not cur or cur[-1] == "$"))'
mutant '"$(…)" у слові не розбирається (Flash #218, 2)' 'for inner in substitutions(t):' 'for inner in []:'
mutant 'env -S пропускає рядок (Flash #218, 3)' 'tokens = shlex.split(value) + tokens[after:]' 'tokens = tokens[after:]'
mutant 'worktree remove <ім'"'"'я> — від теки виклику (Flash #218, 4)' 'cur if os.path.isabs(p) or p == "~" or p.startswith("~/") else [None]' 'cur'
mutant '\\+перенос не склеюється (Sonnet #218, 1)' 'CONT.sub(r"\1", cmd), ' 'cmd, '
mutant '# — коментар (Sonnet #218, 2)' '    lx.commenters = ""' '    pass'
mutant 'склеєна пунктуація не розрізається (Sonnet #218, 3)' 'op = next(o for o in OPS + [t[i]] if t.startswith(o, i))' 'op = t[i:]'
mutant 'cd у ( … ) діє назовні (Sonnet #218, 4)' '            run(g, cur, depth + 1)  # підоболонка: її cd назовні не діє' '            cur = cur'
mutant 'невизначене слово команди — пропуск (Sonnet #218, 5)' $'    if not literal(tokens[0]):\n        undefined(' $'    if False:\n        undefined('
mutant '{ } не роздільники (Sonnet #218, 6)' 'SEPS = {"&&", "||", ";;&", ";;", ";&", "|", "|&", ";", "&", "\n", "{", "}"}' 'SEPS = {"&&", "||", ";;&", ";;", ";&", "|", "|&", ";", "&", "\n"}'
mutant 'git switch --discard-changes — пропуск (Sonnet #218, 7)' $'        what = "git switch --discard-changes"' $'        pass'
mutant 'reflog expire — не спільний стан (Sonnet #218, 7)' '        what, shared = f"git reflog {rest[0]}", True' '        pass'
mutant 'xargs --max-procs без значення (Sonnet #218, 8)' '                "--max-args", "--max-procs", "--max-chars", "--process-slot-var"}' '                "--max-args", "--max-chars", "--process-slot-var"}'
mutant 'обгортки без опцій (Sonnet #218, 9)' '            i = skip_opts(tokens, i + 1, WRAPPERS[base])' '            i += 1'
mutant 'find -exec <не rm> — пропуск (Sonnet #218, 10)' '            segment([door if t == "{}" else t for t in cmd if t != "{}" or door], base, depth)' '            pass'
mutant 'export GIT_DIR не відстежується (Sonnet #218, 11)' $'            if eq and k in ("GIT_DIR", "GIT_WORK_TREE"):\n                SHELL_ENV[k] = v' $'            if False:\n                SHELL_ENV[k] = v'
mutant 'ln/mv у тій самій команді — без сліду (Sonnet #218, 12)' $'    if prog in ("ln", "mv"):\n        TAINT.extend(' $'    if False:\n        TAINT.extend('
mutant 'оболонка зі stdin — пропуск (Sonnet #218, 13)' '            undefined(f"{prog} читає команду з stdin", [], cwds)' '            pass'
mutant '~/.flatcraft не захищено (Sonnet #218, 14)' '    if under(p, HART) or under(p, FLAT):' '    if under(p, HART):'
mutant 'тіла heredoc — як команди (Sonnet #218, 15)' '        segs, _ = parse(tokenize(strip_heredocs(variant)))' '        segs, _ = parse(tokenize(variant))'
mutant 'скорочені довгі опції — пропуск' '    return any(a.startswith("--") and len(a) > 2 and name.startswith(a.split("=", 1)[0])' '    return any(a.split("=", 1)[0] == name'
mutant 'a8-ctl: ssh не відстежується (#343)' '        A8CTL.append(True)' '        pass'
mutant 'a8-ctl: форми не перевіряються (#343)' '        a8ctl_gate(cmd, cwd)' '        pass'
mutant 'a8-ctl: збіг з початку, не цілим рядком (#343)' '    if any(f.fullmatch(c) for f in A8_FORMS):' '    if any(f.match(c) for f in A8_FORMS):'
mutant 'a8-ctl: enqueue з будь-якого файла (#343)' '    if m and enqueue_source_ok(m.group(2), cwd):' '    if m:'
mutant 'a8-ctl: приховані теки дозволено (#343)' '            return not any(part.startswith(".") for part in rel)' '            return True'
mutant 'a8-ctl: симлінки дозволено (#343)' $'    if os.path.realpath(full) != full:\n        return False  # симлінк десь на шляху' $'    if False:\n        return False  # симлінк десь на шляху'
mutant 'a8-ctl: user@a8-ctl не відстежується (#343)' ' or a.endswith("@a8-ctl")' ''
mutant 'a8-ctl: сирий рядок не тригер (#351, F1)' '    if A8CTL or A8_RAW.search(re.sub(r"\\\n", "", cmd)):' '    if A8CTL:'
mutant 'a8-ctl: resume не форма (#351)' '(status|pause|resume)' '(status|pause)'
mutant 'a8-ctl: enqueue з ~/hart не дозволено (#351)' '    for root in (HART, WT, "/tmp"):' '    for root in (WT, "/tmp"):'
mutant 'a8-ctl: .. дозволено (#351)' '    if ".." in path.split("/") or (path.startswith("~") and not path.startswith("~/")):' '    if path.startswith("~") and not path.startswith("~/"):'
mutant 'a8-ctl: жорсткі посилання дозволено (#351)' '    if os.path.lexists(full) and os.stat(full).st_nlink != 1:' '    if False:'
mutant 'heredoc: <<< — пропуск першого < (стара умова, дельта #351)' '        elif cmd.startswith("<<", i):  #' '        elif cmd.startswith("<<", i) and not cmd.startswith("<<<", i):  #'
mutant 'a8-ctl: сирий тригер без склеювання \\+переносу (дельта #351)' 'A8_RAW.search(re.sub(r"\\\n", "", cmd))' 'A8_RAW.search(cmd)'
mutant 'heredoc: складна команда не відрізняється (#351)' '        elif cmd.startswith("<<", i) and HARD_BEFORE.search(cmd, 0, i):' '        elif False:'
mutant $'heredoc: HARD_BEFORE без «()» (#351)' $'\n            r"[()]",  # підоболонка, $( … ), (( … )), <( … ), f(), `)` шаблонів case\n' $'\n'
mutant $'heredoc: HARD_BEFORE без «[]» (#351)' $'\n            r"[\\[\\]]",  # індекс масиву a[1<<2], $[ … ], [[ … ]]\n' $'\n'
mutant $'heredoc: HARD_BEFORE без «{}» (#351)' $'\n            r"[{}]",  # ${ … }, { …; }\n' $'\n'
mutant $'heredoc: HARD_BEFORE без «$» (#351)' $'\n            r"\\$",  # будь-яка підстановка: $x, $\'…\', $( … )\n' $'\n'
mutant $'heredoc: HARD_BEFORE без «зворотні лапки» (#351)' $'\n            r"`",  # зворотні лапки\n' $'\n'
mutant $'heredoc: HARD_BEFORE без «коментар» (#351)' $'\n            r"#",  # коментар: `<<` у ньому не heredoc, а `\\` у ньому не переносить рядок\n' $'\n'
mutant $'heredoc: HARD_BEFORE без «екранування» (#351)' $'\n            r"\\\\",  # екранування\n' $'\n'
mutant '\\+перенос: лише склеєне прочитання (#351, п.11)' ', CONT.sub(r"\1\n", cmd)]' ']'
mutant '\\+перенос і після парного \\ (#351, п.11)' 'CONT = re.compile(r"(?<!\\)((?:\\\\)*)\\\n")' 'CONT = re.compile(r"()\\\n")'
mutant 'heredoc: без розділювача тіло прибирається (#351, F1)' $'                if not closed:\n                    i = start' $'                if False:\n                    i = start'
mutant 'двері: сирий шлях libexec не тригер (S3b′-3)' '    if DOORS or LIBEXEC_RAW.search(re.sub(r"\\\n|['"'"'\"\\\\]", "", cmd)):' '    if DOORS:'
mutant 'двері: лапки не знято перед тригером (#377, C)' '    if DOORS or LIBEXEC_RAW.search(re.sub(r"\\\n|['"'"'\"\\\\]", "", cmd)):' '    if DOORS or LIBEXEC_RAW.search(re.sub(r"\\\n", "", cmd)):'
mutant 'двері: тригер — лише повний шлях (#377, C)' 'LIBEXEC_RAW = re.compile(r"libexec/\S*a8-|local/\S*libexec")' 'LIBEXEC_RAW = re.compile(re.escape(LIBEXEC))'
mutant 'двері: тригер — будь-яка згадка слова (дельта #377, п. 1)' 'LIBEXEC_RAW = re.compile(r"libexec/\S*a8-|local/\S*libexec")' 'LIBEXEC_RAW = re.compile(r"libexec|a8-orch")'
mutant 'двері: тригер — будь-яке local/ (S3b′-3b, фіксатори)' 'LIBEXEC_RAW = re.compile(r"libexec/\S*a8-|local/\S*libexec")' 'LIBEXEC_RAW = re.compile(r"libexec/\S*a8-|local/")'
mutant 'двері: тригер — будь-яке a8- (S3b′-3b, фіксатори)' 'LIBEXEC_RAW = re.compile(r"libexec/\S*a8-|local/\S*libexec")' 'LIBEXEC_RAW = re.compile(r"a8-|local/\S*libexec")'
mutant 'двері: тригер без гілки local/libexec (раунд 3, п. 1)' 'LIBEXEC_RAW = re.compile(r"libexec/\S*a8-|local/\S*libexec")' 'LIBEXEC_RAW = re.compile(r"libexec/\S*a8-")'
mutant 'двері: ім'"'"'я дверей у небуквальній команді не тригер (раунд 3, п. 1)' $'    if prog in DOOR_NAMES:\n        DOORS.append(True)  # і' $'    if False:\n        DOORS.append(True)  # і'
mutant 'двері: find -exec {} без підстановки дверей (раунд 3, п. 2)' 'segment([door if t == "{}" else t for t in cmd if t != "{}" or door], base, depth)' 'segment([t for t in cmd if t != "{}"], base, depth)'
mutant 'двері: find і xargs знову виконавці (дельта #377, п. 8)' 'DOOR_RUNNERS = {"source", "."}' 'DOOR_RUNNERS = {"source", ".", "xargs", "find"}'
mutant 'a8-ctl: strip() зрізає юнікодні пробіли (дельта #377, п. 6)' '    c = cmd.strip(" \t\n")' '    c = cmd.strip()'
mutant 'двері: виконання не відстежується (S3b′-3)' $'for a in args)\n    ):\n        DOORS.append(True)' $'for a in args)\n    ):\n        pass'
mutant 'двері: збіг з початку, не цілим рядком (S3b′-3)' '        if not DOOR_FORM.fullmatch(cmd.strip(" \t\n")):' '        if not DOOR_FORM.match(cmd.strip(" \t\n")):'
mutant 'двері: strip() зрізає юнікодні пробіли (#377, E)' '        if not DOOR_FORM.fullmatch(cmd.strip(" \t\n")):' '        if not DOOR_FORM.fullmatch(cmd.strip()):'
mutant 'двері: $ і лапки в аргументах (S3b′-3)' 'DOOR_ARG = r"[^\s\x00-\x1f\x7f$`'"'"'\";&|<>(){}*?\[\]~\\#!^=%]+"' 'DOOR_ARG = r"[^\s;&|<>]+"'
mutant 'двері: !^=% в аргументах (#377, E)' 'DOOR_ARG = r"[^\s\x00-\x1f\x7f$`'"'"'\";&|<>(){}*?\[\]~\\#!^=%]+"' 'DOOR_ARG = r"[^\s\x00-\x1f\x7f$`'"'"'\";&|<>(){}*?\[\]~\\#]+"'
mutant 'двері: керівні символи в аргументах (#377, E)' 'DOOR_ARG = r"[^\s\x00-\x1f\x7f$`'"'"'\";&|<>(){}*?\[\]~\\#!^=%]+"' 'DOOR_ARG = r"[^\s$`'"'"'\";&|<>(){}*?\[\]~\\#!^=%]+"'
mutant 'двері: кроку й токена теж мають форму (S3b′-3)' '(orch-gh|orch-queue)\.sh( {DOOR_ARG})*"' '(orch-gh|orch-queue|orch-step-gh|gh-app-token)\.sh( {DOOR_ARG})*"'
mutant 'двері: check-agy-scope без конвеєра (#377, A)' 'rf"|git status --porcelain \| {re.escape(LIBEXEC)}/check-agy-scope' 'rf"|(git status --porcelain \| )?{re.escape(LIBEXEC)}/check-agy-scope'
mutant 'двері: оболонка зі скриптом дверей не тригер (S3b′-3)' '(prog in SHELLS or prog in DOOR_RUNNERS or prog.startswith("python"))' 'False'
mutant 'двері: source і . не тригер (#377, D)' '(prog in SHELLS or prog in DOOR_RUNNERS or prog.startswith("python"))' '(prog in SHELLS or prog.startswith("python"))'
mutant 'невизначена ціль — пропуск' $'        if p is None:\n            return True' $'        if p is None:\n            return False'
if [[ -z "${GUARD_UNDER_TEST:-}" && "$fail" -eq 0 ]]; then
  M="$(mktemp -d)" || exit 2
  src="$(<"$SCRIPT")"
  for i in "${!mutant_names[@]}"; do
    from="${mutant_from[$i]}" m="$src"
    if [[ -n "$from" ]]; then
      rest="${src#*"$from"}"
      if [[ "$rest" == "$src" || "$rest" == *"$from"* ]]; then
        bad "мутант «${mutant_names[$i]}»: текст не знайдено рівно один раз — мутація застаріла"
        continue
      fi
      m="${src/"$from"/"${mutant_to[$i]}"}"
    fi
    printf '%s\n' "$m" >"$M/$i.sh"
    GUARD_UNDER_TEST="$M/$i.sh" bash "$HERE/$(basename "$0")" >"$M/$i.out" 2>&1
    rc=$?
    killer="$(grep -m1 '^✗ ' "$M/$i.out")"
    if ((i == 0)); then
      [[ $rc == 0 ]] && ok "мутації: контроль — незмінена копія проходить увесь набір" ||
        bad "мутації: контроль упав (rc=$rc): ${killer#✗ }"
    elif [[ $rc == 1 && -n "$killer" ]]; then
      ok "мутанта вбито: ${mutant_names[$i]} ← ${killer#✗ }"
    else
      bad "мутант ВИЖИВ: ${mutant_names[$i]} (rc=$rc)"
    fi
  done
fi

if [[ "$fail" -eq 1 ]]; then
  echo "FAIL"
  exit 1
fi
echo "Усі тести пройдено."
