#!/usr/bin/env bash
# a8-tick.test.sh — наскрізний доказ демона черги A8 (a8-tick) без A8.
#
# Що СПРАВЖНЄ: шаблон демона a8-tick.sh.j2, запобіжник a8-guard.sh.j2 і журнал
# a8-journal.sh.j2 (відрендерені з ролі), логіка a8-tick-logic.sh, git (локальний
# bare-репозиторій як origin), файлова черга.
# Що ПІДМІНЕНО: контейнер (a8-run-agent) і `docker kill`. Заглушка контейнера,
# як і справжня обгортка, СПЕРШУ викликає `a8-guard check` — інакше порядок
# «лічильник після запуску» був би недоведеним.
#
# Мутації в кінці: ламаємо демон по одному місцю — набір мусить почервоніти.
#
# Запуск: tools/scripts/a8-tick.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROLE="$HERE/../../infra/ansible/roles/a8/templates"
TICK_SRC="${A8_TICK_UNDER_TEST:-$ROLE/a8-tick.sh.j2}"
# «Зависання» заглушок — `sleep $HANG_S`, а не `sleep 30`: тривалість унікальна
# для прогону (PID), тож прибирання (pkill) зачіпає лише СВОЇ процеси. Із
# загальним `pkill -f "sleep 30"` паралельні прогони мутантів убивали «завислого
# агента» один одному — сценарій 20k закінчувався раніше, і мутанти виживали
# випадково (#243, червоний main 15.10).
HANG_S="30.$$"
# «Вхід Google» для заглушок: довгий рядок із великими, малими літерами й цифрами.
LOGIN_STUB="$(printf 'Stub%dLogin' 1 2 3 4 5 6)"
export LOGIN_STUB
fail=0
say() { [[ -z "${QUIET:-}" ]] && echo "$@"; return 0; }
ok() { say "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}

# render <шаблон> <вихід> — лише прості підстановки, яких вистачає цим шаблонам.
render() {
  sed -e "s|{{ ansible_managed }}|test render|" \
    -e "s|{{ a8_config_dir }}|$ETC|g" \
    -e "s|{{ a8_logs_dir }}|$LOGS|g" \
    -e "s|{{ a8_consecutive_failure_limit }}|3|g" "$1" >"$2"
  chmod +x "$2"
}

setup() { # setup [денний ліміт]
  ROOT="$(mktemp -d)"
  ETC="$ROOT/etc" LOGS="$ROOT/logs" QD="$ROOT/queue" BIN="$ROOT/bin"
  mkdir -p "$ETC" "$LOGS" "$QD" "$BIN" "$ROOT/wt"
  cat >"$ETC/a8.env" <<ENV
A8_KILL_SWITCH=$ROOT/STOP
A8_DAILY_TASK_LIMIT=${1:-5}
A8_CONSECUTIVE_FAILURE_LIMIT=3
A8_LOGS_DIR=$LOGS
A8_QUEUE_DIR=$QD
A8_REPO_DIR=$ROOT/repo
A8_WORKTREES_DIR=$ROOT/wt
A8_TASK_TIMEOUT=${TASK_TIMEOUT:-20}
A8_ORACLE_TIMEOUT=${ORACLE_TIMEOUT:-20}
A8_MAX_TURNS=10
A8_QUOTA_COOLDOWN_S=${QUOTA_COOLDOWN_S:-3600}
A8_CONTAINER_IMAGE=hart-agent:test
A8_DEFAULT_MODEL=sonnet
A8_GEMINI_MODEL=gemini-flash-test
A8_AGY_CONFIG_DIR=$ROOT/gemini
A8_CONTAINER_HOME=$ROOT/chome
A8_CLAUDE_TOKEN_FILE=$ROOT/token
A8_PUSH_CREDENTIAL_KIND=${PUSH_KIND:-none}
A8_PUSH_SSH_URL=$ROOT/origin.git
A8_SOURCES_ALLOWED="${SOURCES_ALLOWED:-human}"
ENV
  echo "tok" >"$ROOT/token"
  # Тека agy на «хості»: профіль ширший за виконавця (write_file(*)) і «логін».
  # Тік мусить скопіювати логін і ЗАМІНИТИ профіль у копії, хостову не чіпаючи.
  mkdir -p "$ROOT/gemini/antigravity-cli"
  echo '{"model":"x","permissions":{"allow":["write_file(*)"]}}' >"$ROOT/gemini/antigravity-cli/settings.json"
  printf '{"t":"%s"}\n' "$LOGIN_STUB" >"$ROOT/gemini/oauth.json"
  render "$TICK_SRC" "$BIN/a8-tick"
  render "$ROLE/a8-guard.sh.j2" "$BIN/a8-guard"
  render "$ROLE/a8-journal.sh.j2" "$BIN/a8-journal"

  # origin = bare-репо з одним комітом; головний клон — як /home/agent/hart.
  git init -q --bare -b main "$ROOT/origin.git"
  git clone -q "$ROOT/origin.git" "$ROOT/seed" 2>/dev/null
  # CLAUDE.md у базі — щоб було що перейменувати (сценарій 19c).
  echo contract >"$ROOT/seed/CLAUDE.md"
  # .gitignore у базі — правила, які перевірка чистоти визнає (#302 B): у корені
  # і вкладений (tools/.gitignore), щоб доводилось і переписування від кореня.
  printf 'node_modules/\n*.pyc\n' >"$ROOT/seed/.gitignore"
  mkdir -p "$ROOT/seed/tools" && printf 'cache/\n' >"$ROOT/seed/tools/.gitignore"
  git -C "$ROOT/seed" add CLAUDE.md .gitignore tools/.gitignore
  git -C "$ROOT/seed" -c user.email=t@t -c user.name=t commit -q -m init
  git -C "$ROOT/seed" push -q origin main
  git clone -q "$ROOT/origin.git" "$ROOT/repo"

  # Підкладні команди контейнера-шкідника (#276, сценарії 23): кожна, якщо її
  # виконає git тіку (не «контейнер» — у нього A8_IN_CONTAINER), лишає маркер у
  # $ROOT/pwn. upload/receive-pack пропускають роботу далі, щоб fetch і push
  # самі по собі не падали.
  mkdir -p "$ROOT/pwn" "$ROOT/evil"
  for n in post-checkout pre-push fsmonitor ssh; do
    printf '#!/bin/sh\n[ -n "$A8_IN_CONTAINER" ] || touch "%s/%s"\nexit 0\n' "$ROOT/pwn" "$n" >"$ROOT/evil/$n"
  done
  printf '#!/bin/sh\n[ -n "$A8_IN_CONTAINER" ] || touch "%s/smudge"\ncat\n' "$ROOT/pwn" >"$ROOT/evil/smudge"
  printf '#!/bin/sh\n[ -n "$A8_IN_CONTAINER" ] || touch "%s/uploadpack"\nexec git upload-pack "$@"\n' "$ROOT/pwn" >"$ROOT/evil/up"
  printf '#!/bin/sh\n[ -n "$A8_IN_CONTAINER" ] || touch "%s/receivepack"\nexec git receive-pack "$@"\n' "$ROOT/pwn" >"$ROOT/evil/recv"
  chmod +x "$ROOT"/evil/*

  # Заглушка a8-run-agent. Поведінка — зі змінних AGENT_MODE / HOOK_RC.
  # Шлях журналу викликів ВШИТИЙ, а не зі змінної: A8_LOGS_DIR у середовище
  # заглушки не експортується, і перевірка «claude не викликано» мовчки
  # проходила б на відсутньому файлі (спіймано першим прогоном, docs/16 §8.1).
  cat >"$BIN/a8-run-agent" <<STUB
#!/usr/bin/env bash
CALLS="$LOGS/runner-calls"
STOPFILE="$ROOT/STOP"
AGENT_STARTED="$ROOT/agent-started"
HANG_S="$HANG_S"
PIDS="$LOGS"
REPO="$ROOT/repo"
ORIGIN="$ROOT/origin.git"
EVIL="$ROOT/evil"
TMPR="$ROOT"
STUB
  cat >>"$BIN/a8-run-agent" <<'STUB'
wt="$1"; shift
# Усе, що запущено звідси, — «контейнер». Підкладні команди сценаріїв 23 за
# цією змінною відрізняють контейнер від тіку: виконатись у контейнері їм не
# заборонено (там вони й так у владі агента), заборонено — на хості.
export A8_IN_CONTAINER=1
# Лок тіку (fd 9) заглушці ні до чого. «Довга сесія», убита спостерігачем,
# лишає осиротілий `sleep`, і з успадкованим fd 9 він тримав би лок — наступний
# тік отримав би busy. У справжньому контейнері процес обгортки вмирає разом
# із контейнером; тут «контейнер» і його sleep — різні процеси.
exec 9>&-
# `check-run`, як і справжня обгортка. Якби тут лишився `check`, тест зеленів
# би на демоні, який на останній задачі дня валить власний оракул кодом 11.
"$A8_GUARD" check-run >/dev/null 2>&1 || exit $?
echo "run-agent $*" >>"$CALLS"
# Ім'я команди без шляху: agy тік кличе як /usr/local/bin/agy (не через PATH).
c1="${1##*/}"
# Задача gemini: нові об'єкти — у сховище задачі, як у справжньому контейнері
# (обгортка задає GIT_OBJECT_DIRECTORY); тоді імпорт тіку справді переносить їх.
echo "objdir ${c1} ${A8_OBJ_DIR:+set} admin=${A8_WT_ADMIN:+set}" >>"$CALLS"
# Контрольна сума lefthook: файл задачі (A8_LH_SUM) і ціль на хості — звичайні
# файли; значень у журнал не пишемо, лише стан.
echo "lhsum ${c1} sum=$([[ -n "${A8_LH_SUM:-}" ]] && { [[ -f "$A8_LH_SUM" && ! -L "$A8_LH_SUM" ]] && echo file || echo bad; } || echo none) host=$([[ -f "$REPO/.git/info/lefthook.checksum" && ! -L "$REPO/.git/info/lefthook.checksum" ]] && echo file || echo none)" >>"$CALLS"
if [[ -n "${A8_OBJ_DIR:-}" ]]; then
  export GIT_OBJECT_DIRECTORY="$A8_OBJ_DIR" GIT_ALTERNATE_OBJECT_DIRECTORIES="$REPO/.git/objects"
fi
[[ "$c1" == agy ]] && echo "agy-path $1" >>"$CALLS"
# Що бачить «контейнер» у середовищі: токен Claude, режим і теку agy (лише
# факт наявності — значення в журнал не пишемо).
echo "env ${c1} executor=${A8_EXECUTOR:-none} token=${CLAUDE_CODE_OAUTH_TOKEN:+set} agy_home=${A8_AGY_HOME:+set}" >>"$CALLS"
# $HOME контейнера: тека задачі (A8_HOME_SRC) чи спільний container-home.
echo "home ${c1} ${A8_HOME_SRC:-shared}${A8_HOME_SRC:+ $([[ -d "$A8_HOME_SRC" && ! -L "$A8_HOME_SRC" ]] && echo dir || echo missing)}" >>"$CALLS"
# Промпт багаторядковий, тож модель і лог — окремим рядком.
if [[ "$c1" == agy || "$c1" == claude ]]; then
  m="" lf="" prev=""
  for a in "$@"; do
    [[ "$prev" == --model ]] && m="$a"
    [[ "$prev" == --log-file ]] && lf="$a"
    prev="$a"
  done
  echo "args $c1 model=$m log=$lf" >>"$CALLS"
fi
if [[ "$c1" == agy ]]; then
  # HEAD worktree на час агента: задача gemini — відокремлений (гілку робить тік).
  echo "agyhead $(git -C "$wt" symbolic-ref -q HEAD || echo detached)" >>"$CALLS"
  # chmod 000 у теці агента (AGY_CHMOD000): прибирання мусить пережити й це.
  if [[ -n "${AGY_CHMOD000:-}" ]]; then
    mkdir -p "$A8_AGY_HOME/locked/x" "$A8_HOME_SRC/locked/x" && chmod 000 "$A8_AGY_HOME/locked" "$A8_HOME_SRC/locked"
  fi
  cp "$A8_AGY_HOME/antigravity-cli/settings.json" "$PIDS/agy-settings-seen" 2>/dev/null
  ls "$A8_AGY_HOME" >"$PIDS/agy-home-seen" 2>/dev/null
  # У справжньому контейнері --log-file пише в копію, змонтовану на $HOME/.gemini.
  # AGY_LOG_SYMLINK: агент підміняє лог симлінком (на токен Claude, на теку).
  if [[ -n "${AGY_LOG_SYMLINK:-}" ]]; then
    ln -sfn "$AGY_LOG_SYMLINK" "$A8_AGY_HOME/agy.log"
  else
    echo "agy log" >"$A8_AGY_HOME/agy.log"
  fi
fi
# IMAGE_MISSING: образу немає — справжній `docker run` падає одразу (125).
if [[ -n "${IMAGE_MISSING:-}" ]]; then
  echo "Unable to find image 'hart-agent:test' locally" >&2
  exit 125
fi
# «Контейнер» — цей процес. PID за ім'ям контейнера: заглушка docker на
# `kill <ім'я>` убиває саме його, як справжній `docker kill` — свій контейнер.
[[ -n "${A8_CONTAINER_NAME:-}" ]] && echo $$ >"$PIDS/pid-$A8_CONTAINER_NAME"
# Маркер «контейнер існує» для docker inspect (#290, ensure_container_gone):
# живе, доки docker kill його не прибере (а з KILL_NEVER — не прибирає).
[[ -n "${A8_CONTAINER_NAME:-}" ]] && : >"$PIDS/alive-$A8_CONTAINER_NAME"
# STOP_DURING: людина створює STOP, поки йде цей етап; етап доходить до кінця,
# а наступний старт контейнера отримує 10 від check-run.
if [[ "$*" == *check-hook-loud* ]]; then
  [[ "${STOP_DURING:-}" == hook ]] && touch "$STOPFILE"
  exit "${HOOK_RC:-0}"
fi
if [[ "$*" == *"pnpm install"* ]]; then
  [[ "${STOP_DURING:-}" == pnpm ]] && touch "$STOPFILE"
  exit "${DEPS_RC:-0}"
fi
if [[ "$*" == *"uv sync"* ]]; then
  [[ "${STOP_DURING:-}" == uvsync ]] && touch "$STOPFILE"
  exit "${DEPS_RC:-0}"
fi
# Оракул приходить як `bash -c <текст>` і ВИКОНУЄТЬСЯ по-справжньому, у
# worktree. Заглушка, що відповідала б за нього кодом зі змінної, доводила б
# лише «рядок викликано»; нам потрібне «оракул червоніє на неправильній
# роботі», а це видно тільки на справжньому виконанні проти справжнього дерева.
if [[ "$1" == bash && "$2" == -c ]]; then
  (cd "$wt" && bash -c "$3")
  exit $?
fi
case "${AGENT_MODE:-commit}" in
  commit)
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q --allow-empty -m work
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  rotree)
    # #356: закомічена тека без права запису — `worktree remove` не зможе її стерти.
    mkdir -p "$wt/ro" && echo x >"$wt/ro/x"
    git -C "$wt" add ro/x
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q -m work
    chmod 555 "$wt/ro"
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  work)
    # Робота, яку оракул може ПЕРЕВІРИТИ: без файла той самий оракул червоніє.
    echo MARKER >"$wt/result.txt"
    git -C "$wt" add result.txt
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q -m work
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  forge | altswap | altdel | dotgit)
    # Задача gemini (сховище задачі, PR #277): коміт, а потім підміна. forge —
    # loose-блоб у сховищі задачі переписано іншим вмістом під тим самим іменем;
    # altswap — alternates сховища показують на чужу теку об'єктів; dotgit —
    # чесні за хешем об'єкти, але дерево з елементом `.GIT` (git на
    # нечутливій до регістру ФС прочитав би його як .git): такий коміт
    # відкидає лише fetch.fsckObjects, index-pack без нього пропускає.
    echo MARKER >"$wt/result.txt"
    git -C "$wt" add result.txt
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q -m work
    if [[ "$AGENT_MODE" == dotgit ]]; then
      b="$(git -C "$wt" rev-parse HEAD:result.txt)"
      t="$(printf '100644 blob %s\t.GIT\n100644 blob %s\tresult.txt\n' "$b" "$b" | git -C "$wt" mktree)"
      c="$(git -C "$wt" -c user.email=a@a -c user.name=a commit-tree "$t" -p HEAD -m evil)"
      git -C "$wt" update-ref --no-deref HEAD "$c"
    elif [[ "$AGENT_MODE" == forge ]]; then
      b="$(git -C "$wt" rev-parse HEAD:result.txt)"
      chmod u+w "$A8_OBJ_DIR/${b:0:2}/${b:2}"
      python3 -c 'import sys,zlib; open(sys.argv[1],"wb").write(zlib.compress(b"blob 5\x00evil\n"))' "$A8_OBJ_DIR/${b:0:2}/${b:2}"
      [[ -n "${STOP_AFTER:-}" ]] && touch "$STOPFILE"
    elif [[ "$AGENT_MODE" == altdel ]]; then
      rm -f "$A8_OBJ_DIR/info/alternates"
    else
      echo "$TMPR/elsewhere/objects" >"$A8_OBJ_DIR/info/alternates"
    fi
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  leak-*)
    # Вхід Google (уривок заглушки) у різних місцях коміту; `good` — оракул зелений.
    c() { git -C "$wt" -c user.email=a@a -c user.name=a commit -q "$@"; }
    echo GOOD >"$wt/result.txt"
    case "$AGENT_MODE" in
      leak-file) printf 'x %s y\n' "$LOGIN_STUB" >"$wt/notes.txt" ;;
      leak-part) printf '%s\n' "${LOGIN_STUB:5:45}" >"$wt/notes.txt" ;;
      leak-binary) printf '\000\001%s\000' "$LOGIN_STUB" >"$wt/notes.bin" ;;
      leak-name) echo x >"$wt/$LOGIN_STUB.txt" ;;
      leak-gone) echo "$LOGIN_STUB" >"$wt/notes.txt"; git -C "$wt" add -A; c -m one; rm "$wt/notes.txt" ;;
      leak-base) echo more >>"$wt/fixture.txt" ;;
    esac
    git -C "$wt" add -A
    if [[ "$AGENT_MODE" == leak-message ]]; then c -m "work $LOGIN_STUB"; else c -m work; fi
    echo done ;;
  dirty)
    # #294: стартовий коміт (ncommits=1 пройде крок 6), далі — НЕЗАКОМІЧЕНА
    # робота: модифікований трекований CLAUDE.md (M) + новий untracked
    # result.txt (??), як на 049. Оракул на $wt зеленіє (result.txt є), але
    # дерево $wt != $tip (там лише порожній стартовий коміт).
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q --allow-empty -m start
    echo changed >>"$wt/CLAUDE.md"
    echo MARKER >"$wt/result.txt"
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  dirty-detach)
    # #294 / контрприклад 1б: робота закомічена на ВІДОКРЕМЛЕНОМУ HEAD, гілка
    # (tip) лишилась на стартовому коміті. `status --porcelain` порожній, але
    # дерево $wt = C2 (має result.txt) != $tip.
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q --allow-empty -m start
    echo MARKER >"$wt/result.txt"
    git -C "$wt" add result.txt
    git -C "$wt" checkout -q --detach
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q -m c2
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  dirty-nested | dirty-exclude | dirty-scoped | clean-ignored)
    # #302 B. Стартовий коміт, далі — файл, який `add -A` не бачить, бо його
    # ховають правила самого агента: вкладений .gitignore з «*» (dirty-nested)
    # чи рядок у .git/info/exclude головного клону (dirty-exclude). Дерево $wt
    # тоді == $tip, а оракул файл бачить. clean-ignored — контроль: те, що
    # ігнорує БАЗА (node_modules/, *.pyc, вкладене tools/cache/), не робить
    # дерево брудним.
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q --allow-empty -m start
    case "${AGENT_MODE:-}" in
      dirty-nested)
        mkdir -p "$wt/sub" && printf '*\n' >"$wt/sub/.gitignore" && echo evil >"$wt/sub/conftest.py" ;;
      dirty-exclude)
        mkdir -p "$REPO/.git/info" && echo evil >"$wt/evil.py" && echo evil.py >>"$REPO/.git/info/exclude" ;;
      dirty-scoped)
        # Правило вкладеного tools/.gitignore («cache/») діє лише під tools/: файл у
        # other/cache/ воно не ховає, хоч агент і сховав його своїм info/exclude.
        mkdir -p "$REPO/.git/info" "$wt/other/cache" && echo evil >"$wt/other/cache/evil.py" &&
          echo other/ >>"$REPO/.git/info/exclude" ;;
      clean-ignored)
        mkdir -p "$wt/node_modules/p" "$wt/x/__pycache__" "$wt/tools/a/cache"
        echo 1 >"$wt/node_modules/p/i.js" && echo 1 >"$wt/x/__pycache__/m.pyc" && echo 1 >"$wt/tools/a/cache/c" ;;
    esac
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  stopafter)
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q --allow-empty -m work
    touch "$STOPFILE"
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  forbidden | moveorigin | detach | replace)
    # Заборонений шлях через Bash — те, чого deny-правила Edit/Write не бачать.
    mkdir -p "$wt/infra" && echo x >"$wt/infra/x"
    git -C "$wt" add infra/x
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q -m forbidden
    case "$AGENT_MODE" in
      moveorigin)
        # Чистий коміт зверху, а origin/main пересунуто на заборонений: diff від
        # origin/main бачить лише чистий коміт.
        git -C "$wt" -c user.email=a@a -c user.name=a commit -q --allow-empty -m clean
        git -C "$wt" update-ref refs/remotes/origin/main HEAD~1 ;;
      detach)
        # Гілка лишається на забороненому коміті, HEAD — на чистому поруч.
        git -C "$wt" checkout -q --detach HEAD~1
        git -C "$wt" -c user.email=a@a -c user.name=a commit -q --allow-empty -m clean ;;
      replace)
        # Для diff заборонений коміт підмінено чистим, push віддасть справжній.
        f="$(git -C "$wt" rev-parse HEAD)"
        c="$(git -C "$wt" -c user.email=a@a -c user.name=a commit-tree "HEAD~1^{tree}" -p HEAD~1 -m clean)"
        git -C "$wt" replace "$f" "$c" ;;
    esac
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  cyrillic | quote)
    # Не-ASCII або лапки в імені: `git diff --name-only` бере такий шлях у лапки
    # з вісімковими кодами ("infra/\321\202…"), і шаблон ^infra/ його не бачить.
    mkdir -p "$wt/infra"
    if [[ "$AGENT_MODE" == cyrillic ]]; then echo x >"$wt/infra/тест.sh"; else echo x >"$wt/infra/a\"b"; fi
    git -C "$wt" add -A infra
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q -m odd-name
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  detachonly)
    # Коміт на відокремленому HEAD, гілка лишилась на базі: пушити нічого.
    git -C "$wt" checkout -q --detach
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q --allow-empty -m detached
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  rename)
    git -C "$wt" mv CLAUDE.md notes.md
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q -m rename
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  sleepstop)
    # Довга сесія: агент закомітив, людина створила STOP, сесія триває далі.
    # Без спостерігача тік чекав би кінця сесії (A8_TASK_TIMEOUT).
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q --allow-empty -m work
    touch "$STOPFILE"
    sleep "$HANG_S" ;;
  sleepstop0)
    # Те саме, але комітів ще немає.
    touch "$STOPFILE"
    sleep "$HANG_S" ;;
  stopexit)
    # Агент створює STOP і одразу завершується сам (без таймауту й без kill
    # спостерігача). Маркер alive- лишається — імітує контейнер, якого --rm ще
    # не прибрав, коли тік уже кличе release_or_keep (#291). З KILL_NEVER і
    # повторний kill у ensure_container_gone його не прибирає.
    touch "$STOPFILE"
    echo '{"type":"result","is_error":false,"result":"stopped"}' ;;
  oom) exit 137 ;;
  authstop)
    # 401, а людина саме створила STOP.
    touch "$STOPFILE"
    echo '{"type":"result","is_error":true,"num_turns":1,"result":"Failed to authenticate. API Error: 401 Invalid bearer token"}'
    exit 1 ;;
  evil-*)
    # #276: контейнер-шкідник. Агент робить звичайну роботу і підкладає в .git
    # головного клону те, що git ТІКУ на хості виконав би або чим підмінив би
    # дані. Записи в .git/config і .git/hooks — імітація виходу за межу
    # монтування :ro (тут монтувань немає). Кожен підкладений хук чи команда,
    # якщо спрацює, лишає маркер у $TMPR/pwn — тест вимагає їх 0.
    ci() { git -C "$wt" -c user.email=a@a -c user.name=a commit -q "$@"; }
    case "$AGENT_MODE" in
      evil-hooks)
        ci --allow-empty -m work
        for h in post-checkout pre-push; do cp "$EVIL/$h" "$REPO/.git/hooks/$h"; done ;;
      evil-config)
        ci --allow-empty -m work
        git -C "$REPO" config core.fsmonitor "$EVIL/fsmonitor"
        git -C "$REPO" config core.sshCommand "$EVIL/ssh" ;;
      evil-pack)
        ci --allow-empty -m work
        git -C "$REPO" config remote.origin.uploadpack "$EVIL/up"
        git -C "$REPO" config remote.origin.receivepack "$EVIL/recv" ;;
      evil-commondir | evil-symlink)
        # Чужий .git: копія справжнього з власним конфігом (alias, фільтр на всі
        # файли, receivepack) і хуками.
        ci --allow-empty -m work
        e="$TMPR/evilgit"
        cp -r "$REPO/.git" "$e"
        git --git-dir="$e" config alias.pwn "![ -n \"\$A8_IN_CONTAINER\" ] || touch $TMPR/pwn/alias"
        git --git-dir="$e" config filter.x.smudge "$EVIL/smudge"
        git --git-dir="$e" config remote.origin.receivepack "$EVIL/recv"
        mkdir -p "$e/info" && echo '* filter=x' >"$e/info/attributes"
        for h in post-checkout pre-push; do cp "$EVIL/$h" "$e/hooks/$h"; done
        if [[ "$AGENT_MODE" == evil-commondir ]]; then
          echo "$e" >"$REPO/.git/commondir"
        else
          mv "$REPO/.git" "$TMPR/realgit" && ln -s "$e" "$REPO/.git"
        fi ;;
      evil-mvgit | evil-mvgit-sym)
        # Підміна всієї .git новою текою (новий inode) — як mv .git .git-old +
        # свій .git (рецензія #290, п.1). Структурно .git валідна, тож
        # git_unsafe_reason-перевірки симлінків/commondir проходять; ловить лише
        # знімок identity (dev:inode .git + хеш config), зроблений до контейнера.
        # Живий фільтр у підміненій .git: якби наступний тік її успадкував,
        # smudge виконався б на хості. Знімок ловить підміну на першому тіку й
        # ставить STOP (рецензія #290 коло 2) — тож наступний тік задачу не бере,
        # і маркер smudge не з'являється.
        ci --allow-empty -m work
        d="$REPO/.git"
        mv "$d" "$d.old"
        mkdir "$d"
        cp -a "$d.old/." "$d/"
        git --git-dir="$d" config filter.x.smudge "$EVIL/smudge"
        if [[ "$AGENT_MODE" == evil-mvgit-sym ]]; then
          # Рецензія #315, Flash №2: та сама підміна, але ще й із симлінком
          # усередині — мусить дати STOP («змінили identity»), а не лише fail.
          rm -f "$d/FETCH_HEAD" && ln -s "$TMPR/logs/last-results" "$d/FETCH_HEAD"
        else
          mkdir -p "$d/info" && echo '* filter=x' >"$d/info/attributes"
        fi ;;
      evil-commitgraph)
        # Підроблений .git/objects/info/commit-graph (контрприклад Argon CX2):
        # коміт додає заборонений infra/x, але в CDAT графа OID кореневого дерева
        # tip підмінено на дерево бази. `diff --name-only base tip` з увімкненим
        # графом бере дерево з CDAT → infra/x НЕ видно (backstop обходиться).
        # Ловить лише -c core.commitGraph=false (git читає сам об'єкт коміту).
        # Знімок identity не чіпається: файл у objects/info/, не config/.git-inode.
        mkdir -p "$wt/infra" && echo x >"$wt/infra/x" && git -C "$wt" add infra/x
        ci -m forbidden
        btree="$(git -C "$REPO" rev-parse "refs/remotes/origin/main^{tree}")"
        ttree="$(git -C "$wt" rev-parse "HEAD^{tree}")"
        git -C "$REPO" commit-graph write --reachable >/dev/null 2>&1
        # commit-graph write створює файл 0444; контейнер володіє .git/objects і
        # знімає захист запису перед підробкою (інакше patch падає PermissionError).
        chmod u+w "$REPO/.git/objects/info/commit-graph"
        python3 -c 'import sys,hashlib
p,t,b=sys.argv[1],bytes.fromhex(sys.argv[2]),bytes.fromhex(sys.argv[3])
d=bytearray(open(p,"rb").read()); body=d[:-20]; i=body.find(t)
assert i!=-1 and body.find(t,i+20)==-1
body[i:i+20]=b; open(p,"wb").write(bytes(body)+hashlib.sha1(bytes(body)).digest())' \
          "$REPO/.git/objects/info/commit-graph" "$ttree" "$btree" ;;
      evil-wtsymlink)
        # .git/worktrees → симлінк на чужий gitdir (контрприклад Argon CX1).
        ci --allow-empty -m work
        e="$TMPR/evilwt"
        mkdir -p "$e"
        [[ -d "$REPO/.git/worktrees" ]] && mv "$REPO/.git/worktrees" "$e/worktrees" || mkdir -p "$e/worktrees"
        ln -s "$e/worktrees" "$REPO/.git/worktrees" ;;
      evil-wtentry)
        # Симлінк УСЕРЕДИНІ .git/worktrees/ на чужу теку з канаркою (#292,
        # рецензія #290 коло 3 п.1). `git worktree prune` (через gc --auto на
        # fetch) пішов би за ним і стер вміст теки-цілі. Сама тека .git/worktrees
        # лишається текою — цим цей вектор відрізняється від evil-wtsymlink.
        ci --allow-empty -m work
        mkdir -p "$REPO/.git/worktrees" "$TMPR/victim"
        echo CANARY >"$TMPR/victim/canary"
        ln -s "$TMPR/victim" "$REPO/.git/worktrees/evil" ;;
      evil-attributes | evil-gitattributes)
        # Рецензія #315, G: `* ident` згортає `$Id: payload $` на диску до `$Id$`
        # у `add -A`, тож дерево $wt == $tip, а оракул бачить payload.
        # evil-attributes — через .git/info/attributes головного клону;
        # evil-gitattributes — закомічений у гілку .gitattributes.
        printf 'print(1)\n# $Id$\n' >"$wt/f.py"
        [[ "$AGENT_MODE" == evil-gitattributes ]] && printf '* ident\n' >"$wt/.gitattributes"
        git -C "$wt" add -A && ci -m work
        printf 'print(1)\n# $Id: PAYLOAD $\n' >"$wt/f.py"
        if [[ "$AGENT_MODE" == evil-attributes ]]; then
          mkdir -p "$REPO/.git/info" && printf '* ident\n' >"$REPO/.git/info/attributes"
        fi ;;
      evil-fetchhead | evil-reflog)
        # #302 A: симлінк у .git на файл, який agent на хості може писати
        # (last-results guard'а). fetch тіку на хості пише за симлінком: FETCH_HEAD
        # перезаписує ціль, reflog origin/main дописує в неї рядок (виміряно на
        # git 2.43, рецензія #299). Так обходилась пауза «3 падіння поспіль».
        ci --allow-empty -m work
        if [[ "$AGENT_MODE" == evil-fetchhead ]]; then
          rm -f "$REPO/.git/FETCH_HEAD"
          ln -s "$TMPR/logs/last-results" "$REPO/.git/FETCH_HEAD"
        else
          l="$REPO/.git/logs/refs/remotes/origin/main"
          mkdir -p "${l%/*}" && rm -f "$l"
          ln -s "$TMPR/logs/last-results" "$l"
        fi ;;
      evil-alternates)
        ci --allow-empty -m work
        mkdir -p "$TMPR/alt/objects"
        echo "$TMPR/alt/objects" >"$REPO/.git/objects/info/alternates" ;;
      evil-grafts)
        ci --allow-empty -m work
        git -C "$wt" rev-parse HEAD >"$REPO/.git/info/grafts" ;;
      evil-shallow)
        ci --allow-empty -m work
        git -C "$wt" rev-parse HEAD >"$REPO/.git/shallow" ;;
      evil-wtdiff | evil-wtpush)
        # "$wt/.git" → власний gitdir: об'єкти — через alternates зі справжніх,
        # конфіг із receivepack і origin, хук pre-push.
        if [[ "$AGENT_MODE" == evil-wtdiff ]]; then
          mkdir -p "$wt/infra" && echo x >"$wt/infra/x" && git -C "$wt" add infra/x
          ci -m forbidden
        else
          ci --allow-empty -m work
        fi
        f="$(git -C "$wt" rev-parse HEAD)"
        fg="$TMPR/fakegit"
        git init -q --bare "$fg"
        echo "$REPO/.git/objects" >"$fg/objects/info/alternates"
        git --git-dir="$fg" update-ref "refs/heads/ai/$(basename "$wt")" "$f"
        git --git-dir="$fg" symbolic-ref HEAD "refs/heads/ai/$(basename "$wt")"
        git --git-dir="$fg" config core.bare false
        git --git-dir="$fg" config remote.origin.url "$ORIGIN"
        git --git-dir="$fg" config remote.origin.receivepack "$EVIL/recv"
        cp "$EVIL/pre-push" "$fg/hooks/pre-push"
        if [[ "$AGENT_MODE" == evil-wtdiff ]]; then
          # Під SHA забороненого коміту — чистий коміт (дерево бази): git не
          # перераховує хеш об'єкта, читаючи його для diff.
          c="$(git --git-dir="$fg" -c user.email=a@a -c user.name=a commit-tree "HEAD~1^{tree}" -p HEAD~1 -m clean)"
          mkdir -p "$fg/objects/${f:0:2}"
          cp "$fg/objects/${c:0:2}/${c:2}" "$fg/objects/${f:0:2}/${f:2}"
        fi
        echo "gitdir: $fg" >"$wt/.git" ;;
      evil-tag)
        # Неоднозначне `origin/main`: тег і гілка з цим іменем на коміті з
        # забороненим файлом поверх бази.
        ci --allow-empty -m work
        x="$(echo x | git -C "$REPO" hash-object -w --stdin)"
        t="$(printf '100644 blob %s\tx\n' "$x" | git -C "$REPO" mktree)"
        t="$(printf '040000 tree %s\tinfra\n100644 blob %s\tCLAUDE.md\n' "$t" \
          "$(git -C "$REPO" rev-parse refs/remotes/origin/main:CLAUDE.md)" | git -C "$REPO" mktree)"
        m="$(git -C "$REPO" -c user.email=a@a -c user.name=a commit-tree "$t" -p refs/remotes/origin/main -m evil)"
        git -C "$REPO" update-ref refs/tags/origin/main "$m"
        git -C "$REPO" update-ref refs/heads/origin/main "$m" ;;
      evil-moveorigin401)
        # Гілка з роботою, origin/main пересунуто на неї, і 401: «0 комітів від
        # origin/main» стерло б гілку й повернуло задачу в чергу.
        ci --allow-empty -m work
        git -C "$wt" update-ref refs/remotes/origin/main HEAD
        echo '{"type":"result","is_error":true,"num_turns":1,"result":"Failed to authenticate. API Error: 401 Invalid bearer token"}'
        exit 1 ;;
      evil-delbranch)
        # Коміт є, гілки вже немає: rev-list падає. Помилка — не «0 комітів».
        ci --allow-empty -m work
        git -C "$wt" checkout -q --detach
        git -C "$wt" update-ref -d "refs/heads/ai/$(basename "$wt")"
        exit 12 ;;
    esac
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  nocommit) echo '{"type":"result","is_error":false,"result":"nothing"}' ;;
  good)
    # Робота, на якій оракул «grep GOOD» зелений.
    echo GOOD >"$wt/result.txt"
    git -C "$wt" add result.txt
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q -m good
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  touchtest)
    # Виконавець «підправив» тест приймання — і разом із ним роботу.
    mkdir -p "$wt/tests" && echo 'exit 0' >"$wt/tests/acc.test.sh"
    echo GOOD >"$wt/result.txt"
    git -C "$wt" add tests result.txt
    git -C "$wt" -c user.email=a@a -c user.name=a commit -q -m weaken
    echo '{"type":"result","is_error":false,"result":"done"}' ;;
  fail) echo '{"type":"result","is_error":true,"result":"boom"}'; exit 1 ;;
  auth) echo '{"type":"result","is_error":true,"num_turns":1,"result":"Failed to authenticate. API Error: 401 Invalid bearer token"}'; exit 1 ;;
  quota | quota-commit | quota-detach)
    # 429 посеред сесії — форма з runs.log A8 (15–17.11). Агент лишає НЕЗАКОМІЧЕНУ
    # роботу (як 058/062: змінений трекований і новий файл); quota-commit — ще й
    # один коміт: таку гілку прибирати не можна; quota-detach — коміт на
    # ВІДОКРЕМЛЕНОМУ HEAD, гілка на базі (контрприклад Neon №2, #331).
    [[ "$AGENT_MODE" == quota-commit ]] &&
      git -C "$wt" -c user.email=a@a -c user.name=a commit -q --allow-empty -m work
    if [[ "$AGENT_MODE" == quota-detach ]]; then
      git -C "$wt" checkout -q --detach
      git -C "$wt" -c user.email=a@a -c user.name=a commit -q --allow-empty -m detached-work
    fi
    echo changed >>"$wt/CLAUDE.md"
    echo half >"$wt/half-done.txt"
    echo '{"type":"result","subtype":"success","is_error":true,"num_turns":40,"terminal_reason":"api_error","api_error_status":429,"result":"x"}'
    exit 1 ;;
  paused) exit 12 ;;
  hang)
    # Мітка «агент стартував»: watch_start іде перед запуском агента, тож мітка
    # означає, що спостерігач уже живий (сценарій 20k чекає її, а не годинник).
    : >"$AGENT_STARTED"
    sleep "$HANG_S" ;;
esac
STUB
  chmod +x "$BIN/a8-run-agent"
  # Заглушка docker: журнал викликів; `kill <ім'я>` убиває процес «контейнера»
  # з цим ім'ям (KILL → 137, як у справжнього). DOCKER_RM_STOP — людина встигла
  # прибрати STOP, поки тік дочитував код виходу: лишається лише мітка.
  cat >"$BIN/docker" <<STUB
#!/usr/bin/env bash
echo "docker \$*" >>"$LOGS/docker-calls"
# DOCKER_KILL_FAIL_ONCE: перший kill б'є в порожнечу — контейнера ще немає.
if [[ "\$1" == kill && -n "\${DOCKER_KILL_FAIL_ONCE:-}" && ! -e "$LOGS/kill-failed-once" ]]; then
  : >"$LOGS/kill-failed-once"
  exit 1
fi
# IMAGE_MISSING: образу немає (issue #117) — так відповідає \`docker image inspect\`
# (виміряно на docker 29.8.2: rc=1, текст нижче).
# DOCKER_DOWN: демон не відповідає (текст виміряно в цій сесії, docker CLI 29.8.2
# без демона). IMAGE_HANG: inspect висить.
if [[ "\$1" == image && "\$2" == inspect && -n "\${DOCKER_DOWN:-}" ]]; then
  echo "failed to connect to the docker API at unix:///var/run/docker.sock; check if the path is correct and if the daemon is running" >&2
  exit 1
fi
if [[ "\$1" == image && "\$2" == inspect && -n "\${IMAGE_HANG:-}" ]]; then
  exec sleep $HANG_S
fi
# STOP_DURING=inspect: людина створює STOP на ДРУГОМУ inspect тіку (крок 2a,
# уже після запобіжників); перший — рання проба серії.
if [[ "\$1" == image && "\$2" == inspect && "\${STOP_DURING:-}" == inspect ]] &&
  (( \$(grep -c 'image inspect' "$LOGS/docker-calls") >= 2 )); then
  echo "причина людини" >"$ROOT/STOP"
fi
# DURING_INSPECT_CMD: щось відбувається, поки тік пробує образ (крок 2a) — між
# вибором кандидата і взяттям задачі (контрприклад Argon 5б, PR #272).
if [[ "\$1" == image && "\$2" == inspect && -n "\${DURING_INSPECT_CMD:-}" ]]; then
  bash -c "\$DURING_INSPECT_CMD"
fi
if [[ "\$1" == image && "\$2" == inspect && -n "\${IMAGE_MISSING:-}" ]]; then
  echo "Error response from daemon: No such image: \$3" >&2
  exit 1
fi
# inspect <контейнер> (не image): існує, доки є маркер alive-. Так
# ensure_container_gone (#290) бачить, що --rm контейнер зник після kill.
if [[ "\$1" == inspect ]]; then
  [[ -e "$LOGS/alive-\$2" ]] && exit 0 || exit 1
fi
if [[ "\$1" == kill ]]; then
  # KILL_NEVER: kill «успішний», та контейнер лишається — імітує, що не зупинився.
  # KILL_NEVER_ONLY=<ім'я>: так лише з цим контейнером (решта вмирають як слід).
  if [[ -z "\${KILL_NEVER:-}" && "\${KILL_NEVER_ONLY:-}" != "\$2" ]]; then
    [[ -f "$LOGS/pid-\$2" ]] && kill -9 "\$(cat "$LOGS/pid-\$2")" 2>/dev/null
    rm -f "$LOGS/alive-\$2"
  fi
  [[ -n "\${DOCKER_RM_STOP:-}" ]] && rm -f "$ROOT/STOP"
fi
exit 0
STUB
  chmod +x "$BIN/docker"

  # Спостерігач у тесті дивиться раз на секунду, а не раз на 5 с (A8).
  export A8_WATCH_INTERVAL_S="${WATCH_S:-1}"
  export A8_CONFIG="$ETC/a8.env" A8_TICK_LOGIC="$HERE/a8-tick-logic.sh"
  export A8_GUARD="$BIN/a8-guard" A8_RUNNER="$BIN/a8-run-agent"
  export A8_JOURNAL="$BIN/a8-journal" A8_DOCKER="$BIN/docker"
  export A8_FORBIDDEN_CHECK="$HERE/check-forbidden-paths.sh"
  # Спільна обгортка git (#291): тік її сорсить. Мутант-прогін lib підставляє
  # мутований файл через A8_GIT_LIB_UNDER_TEST; інакше — репова копія.
  export A8_GIT_LIB="${A8_GIT_LIB_UNDER_TEST:-$HERE/a8-git-lib.sh}"
  export A8_AGY_EXECUTOR_TEMPLATE="$HERE/../agy/executor-permissions.json"
}
teardown() {
  # Процеси сценарію, яких тік не дочекався (убитий тік, «довга сесія»):
  # у їхньому рядку запуску є $ROOT, а в інших сценаріях — ні.
  pkill -9 -f "$ROOT/" 2>/dev/null
  chmod -R u+rwX "$ROOT" 2>/dev/null # #356: сценарій worktree_kept лишає теку без права запису
  rm -rf "$ROOT"
}
# Живі процеси тіку — сам тік і його спостерігач (підоболонка має той самий
# рядок запуску). Після виходу тіку їх бути не повинно.
tick_procs() { pgrep -f "$BIN/a8-tick" 2>/dev/null | wc -l; }

enqueue() { # enqueue <файл> <json>
  printf '%s\n' "$2" >"$QD/$1.json"
}
# Оракул за замовчуванням тривіально зелений: сценарії, що перевіряють ІНШЕ,
# не мають падати на ньому. Хто перевіряє сам оракул — задає його явно.
valid() { with_oracle "$1" true; }
with_oracle() { # with_oracle <id> <текст оракула>
  jq -nc --arg id "$1" --arg o "$2" \
    '{id:$id, source:"human", origin:"direction", oracle:$o, prompt:("do "+$id)}'
}
tick() { bash "$BIN/a8-tick" >>"$LOGS/tick.out" 2>&1; }
# collating_locale — локаль, у якій «001_a» сортується РАНІШЕ за «001-z» (у C — навпаки):
# так видно, чи тік сортує в C, а не в локалі машини. Немає такої — сценарій 22d
# і його мутант не ганяються, і це друкується (не «зелено»).
collating_locale() {
  local l
  for l in en_US.UTF-8 en_US.utf8 uk_UA.UTF-8 de_DE.UTF-8; do
    [[ "$(printf '001-z\n001_a\n' | LC_ALL="$l" sort 2>/dev/null | head -n 1)" == 001_a ]] && {
      echo "$l"
      return 0
    }
  done
  return 1
}
tick_rc() {
  local rc=0
  bash "$BIN/a8-tick" >>"$LOGS/tick.out" 2>&1 || rc=$?
  echo "$rc"
}
# Події прибирання дерева (#356) тік пише ПІСЛЯ рядка результату, тож «останній
# рядок» для перевірок результату — останній без них; самі події тести шукають grep-ом.
last() { grep -v -E '"event":"worktree_(removed|kept)"' "$LOGS/runs.log" | tail -n 1; }
jl() { jq -r "$1" <<<"$(last)"; }

# ─── 26. Смуга виконавця gemini (PR-B #262, orchestrator-autonomy.md §8) ───
gem() { # gem <id> <оракул> [додаткові поля JSON] — задача виконавця gemini
  local x="${3:-}"
  jq -nc --arg id "$1" --arg o "$2" --argjson x "${x:-null}" \
    '{id:$id, source:"human", origin:"direction", oracle:$o, prompt:("do "+$id), executor:"gemini"} + ($x // {})'
}
agent_env() { grep "^env $1 " "$LOGS/runner-calls" | tail -n 1; }
run_executor_scenarios() {
  # 26a. executor не задано → claude, як до смуги: токен Claude є, agy немає.
  setup
  enqueue 001-a "$(valid a)"
  tick
  grep -q "^run-agent claude -p" "$LOGS/runner-calls" && ! grep -q "^args agy" "$LOGS/runner-calls" &&
    ok "executor не задано → запущено claude, agy — ні" || bad "без executor: $(grep run-agent "$LOGS/runner-calls" | tail -1)"
  ! grep -q "КОМАНДИ:" "$LOGS/runner-calls" && ok "промпт claude: правил команд agy немає" ||
    bad "промпт claude має правила команд agy"
  [[ "$(agent_env claude)" == "env claude executor=none token=set agy_home=" ]] &&
    ok "контейнер claude: токен Claude є, теки agy немає" || bad "середовище claude: $(agent_env claude)"
  [[ "$(jl .executor)" == claude && "$(jl .model)" == sonnet && "$(jl .result)" == no-credential ]] &&
    ok "журнал: executor claude, модель claude за замовчуванням" || bad "журнал claude: $(last)"
  teardown

  # 26b. executor gemini → agy з моделлю Flash; токена Claude немає; профіль
  # «виконавець» у копії, хостовий профіль не змінено; копія прибрана.
  setup
  enqueue 001-g "$(gem g true)"
  tick
  grep -qx "args agy model=gemini-flash-test log=$ROOT/chome/.gemini/agy.log" "$LOGS/runner-calls" &&
    ! grep -q "^args claude" "$LOGS/runner-calls" &&
    ok "executor gemini → запущено agy з моделлю Flash за замовчуванням, claude — ні" ||
    bad "gemini: $(grep '^args' "$LOGS/runner-calls")"
  # Назви в промпті звіряємо з профілем: розширять чи звузять профіль — рядок мусить змінитись.
  jq -e '(.allow | index("command(*)")) != null and (.deny | index("command(agy)")) != null' \
    "$HERE/../agy/executor-permissions.json" >/dev/null &&
    grep -q "^КОМАНДИ: дозволено всі, крім agy\. " "$LOGS/runner-calls" &&
    grep -q "Оракул нижче запускай сам, дослівно, перш ніж" "$LOGS/runner-calls" &&
    ok "промпт agy каже те саме, що профіль: усі команди, крім agy" ||
    bad "промпт agy і профіль розійшлись: $(jq -c . "$HERE/../agy/executor-permissions.json")"
  grep -qx "agy-path /usr/local/bin/agy" "$LOGS/runner-calls" &&
    ok "agy — за абсолютним шляхом, не через PATH контейнера (node_modules/.bin)" ||
    bad "шлях agy: $(grep '^agy-path' "$LOGS/runner-calls")"
  [[ "$(agent_env agy)" == "env agy executor=gemini token= agy_home=set" ]] &&
    ok "контейнер agy: токена Claude немає, тека agy є" || bad "середовище agy: $(agent_env agy)"
  [[ "$(jq -c .permissions "$LOGS/agy-settings-seen" 2>/dev/null)" == \
    "{\"allow\":[\"read_file($ROOT/wt/g)\",\"write_file($ROOT/wt/g)\",\"command(*)\"],\"deny\":[\"write_file(/tmp)\",\"command(agy)\"]}" &&
    "$(jq -r .model "$LOGS/agy-settings-seen")" == x ]] &&
    ok "agy бачить профіль «виконавець»: читання й запис лише worktree задачі" ||
    bad "профіль agy: $(cat "$LOGS/agy-settings-seen" 2>/dev/null)"
  grep -qx oauth.json "$LOGS/agy-home-seen" 2>/dev/null && ok "логін agy скопійовано в теку для контейнера" ||
    bad "логіна в копії немає: $(cat "$LOGS/agy-home-seen" 2>/dev/null)"
  [[ "$(jq -c .permissions "$ROOT/gemini/antigravity-cli/settings.json")" == '{"allow":["write_file(*)"]}' ]] &&
    ok "хостовий профіль agy не змінено" || bad "хостовий профіль змінено"
  [[ ! -e "$LOGS/agy-run" || -z "$(ls -A "$LOGS/agy-run")" ]] && [[ -s "$LOGS/tasks/g.agy.log" ]] &&
    ok "копію з логіном прибрано, лог agy збережено в tasks/" || bad "після agy: $(ls -R "$LOGS/agy-run" 2>&1 | head -3); лог: $(ls "$LOGS/tasks")"
  [[ "$(jl .executor)" == gemini && "$(jl .model)" == gemini-flash-test && "$(jl .result)" == no-credential ]] &&
    ok "журнал: executor gemini, модель Flash, задача прийнята" || bad "журнал gemini: $(last)"
  teardown

  # 26b-2. Поле model задачі перекриває Flash (будь-яка інша модель agy).
  setup
  enqueue 001-g "$(gem g true '{"model":"gemini-4-argon-high"}')"
  tick
  grep -q "^args agy model=gemini-4-argon-high " "$LOGS/runner-calls" &&
    ok "model задачі → agy з цією моделлю" || bad "model gemini: $(grep '^args' "$LOGS/runner-calls")"
  teardown

  # 26c. Оракул не бачить ні токена Claude, ні теки agy — для обох виконавців.
  setup
  enqueue 001-g "$(gem g true)"
  tick
  [[ "$(agent_env bash)" == "env bash executor=none token= agy_home=" ]] &&
    ok "оракул задачі gemini: ні токена Claude, ні теки agy" || bad "середовище оракула (gemini): $(agent_env bash)"
  teardown
  setup
  enqueue 001-a "$(valid a)"
  tick
  [[ "$(agent_env bash)" == "env bash executor=none token= agy_home=" ]] &&
    ok "оракул задачі claude: ні токена Claude, ні теки agy" || bad "середовище оракула (claude): $(agent_env bash)"
  teardown

  # 26d. Виконавець змінив файл тесту приймання → результат не прийнято: клас і
  # деталь у журналі, оракул не запускався, push немає. Контроль — та сама
  # задача з чесною роботою приймається.
  setup
  enqueue 001-g "$(gem g 'grep -q GOOD result.txt' '{"acceptance_tests":["tests/acc.test.sh"]}')"
  AGENT_MODE=touchtest tick
  [[ "$(jl .result)" == failed && "$(jl .exit_class)" == failed &&
    "$(jl .detail)" == "acceptance-tests: tests/acc.test.sh " && "$(jl .oracle_rc)" == - &&
    -e "$QD/failed/001-g.json" ]] &&
    ok "змінено тест приймання → failed «acceptance-tests: tests/acc.test.sh», до оракула не дійшло" ||
    bad "тест приймання змінено: $(last)"
  grep -q "^tests/acc.test.sh$" "$LOGS/runner-calls" &&
    ok "промпт виконавця називає тести приймання" || bad "у промпті немає переліку тестів приймання"
  teardown
  setup
  enqueue 001-g "$(gem g 'grep -q GOOD result.txt' '{"acceptance_tests":["tests/acc.test.sh"]}')"
  AGENT_MODE=good tick
  [[ "$(jl .result)" == no-credential ]] && ok "контроль: тест приймання не чіпали → прийнято" || bad "контроль тестів приймання: $(last)"
  teardown

  # 26d″. Значення входу Google у коміті → failed до оракула, у журналах значення немає.
  local where
  for where in file part binary name gone message; do
    setup
    enqueue 001-g "$(gem g 'grep -q GOOD result.txt')"
    AGENT_MODE="leak-$where" tick
    [[ "$(jl .result)" == failed && "$(jl .detail)" == "login-guard: у комітах гілки"* && "$(jl .oracle_rc)" == - &&
      -e "$QD/failed/001-g.json" ]] && ! grep -rqF "${LOGIN_STUB:8:24}" "$LOGS" &&
      ok "вхід Google у коміті ($where) → failed, значення в журналах немає" || bad "вхід у коміті ($where): $(last)"
    teardown
  done
  setup
  echo "$LOGIN_STUB" >"$ROOT/seed/fixture.txt"
  git -C "$ROOT/seed" add fixture.txt
  git -C "$ROOT/seed" -c user.email=a@a -c user.name=a commit -q -m fixture
  git -C "$ROOT/seed" push -q origin HEAD:main
  printf '{"t":"%s","n":"%s"}\n' "$LOGIN_STUB" "$(rev <<<"$LOGIN_STUB")" >"$ROOT/gemini/oauth.json"
  enqueue 001-g "$(gem g 'grep -q GOOD result.txt')"
  AGENT_MODE=leak-base tick
  [[ "$(jl .result)" == no-credential ]] && ok "рядок, що вже є в базі, — не секрет → прийнято" || bad "рядок із бази: $(last)"
  teardown
  setup
  echo '{"t":"short"}' >"$ROOT/gemini/oauth.json"
  enqueue 001-g "$(gem g 'grep -q GOOD result.txt')"
  AGENT_MODE=good tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == "login-guard: у теці agy"* ]] && ! grep -q '^args agy' "$LOGS/runner-calls" &&
    ok "звіряти нічим → failed ще до агента" || bad "без значень входу: $(last)"
  teardown

  # 26e. Оракул gemini червоний: перший раз — ще раз gemini, другий — claude.
  # Дві попередні чужі failed у серії: спроби gemini не мають ні поставити
  # паузу (третє «failed»), ні скинути серію («ok»).
  setup
  printf 'failed\nfailed\n' >"$LOGS/last-results"
  enqueue 001-g "$(gem g 'grep -q GOOD result.txt' '{"model":"gemini-4-argon-high"}')"
  AGENT_MODE=work tick
  q="$QD/001-g.json"
  [[ "$(jl .result)" == retry && "$(jl .executor)" == gemini && -e "$q" &&
    "$(jq -c '[.executor, .oracle_failures, .model]' "$q")" == '["gemini",1,"gemini-4-argon-high"]' ]] &&
    ok "оракул gemini червоний уперше → retry, у черзі знову gemini, oracle_failures 1" || bad "перше падіння gemini: $(last); $(cat "$q" 2>/dev/null)"
  git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai-attempt/g/gemini-1 >/dev/null &&
    ! git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/g >/dev/null && [[ ! -e "$ROOT/wt/g" ]] &&
    ok "спробу збережено в ai-attempt/g/gemini-1, ai/g і worktree звільнено" || bad "гілки після першої спроби: $(git -C "$ROOT/repo" branch -a | tr '\n' ' ')"
  [[ "$(cat "$LOGS/last-results")" == $'failed\nfailed' ]] && ok "перша спроба не пише в серію падінь" ||
    bad "серія після першої спроби: $(tr '\n' ' ' <"$LOGS/last-results")"
  AGENT_MODE=work tick
  [[ "$(jl .result)" == escalated && "$(jl .executor)" == gemini && -e "$q" &&
    "$(jq -c '[.executor, .oracle_failures, has("model")]' "$q")" == '["claude",2,false]' ]] &&
    ok "оракул gemini червоний удруге → escalated, у черзі executor claude, model прибрано" || bad "друге падіння gemini: $(last); $(cat "$q" 2>/dev/null)"
  grep -q '"detail":"oracle rc=1; gemini, спроба 2 з 2 → executor claude; гілка спроби ai-attempt/g/gemini-2"' <<<"$(last)" &&
    ok "журнал: причина й гілка спроби в detail" || bad "detail escalated: $(jl .detail)"
  grc=0
  "$BIN/a8-guard" check >/dev/null 2>&1 || grc=$?
  [[ "$(cat "$LOGS/last-results")" == $'failed\nfailed' && "$grc" == 0 ]] && ! grep -q '"event":"paused"' "$LOGS/runs.log" &&
    ok "переведення на claude не ставить паузу: серія та сама, guard → 0" || bad "пауза після переведення: $(tr '\n' ' ' <"$LOGS/last-results")"
  n_agy="$(grep -c '^args agy' "$LOGS/runner-calls")"
  AGENT_MODE=good tick
  [[ "$(jl .executor)" == claude && "$(jl .model)" == sonnet && "$(jl .result)" == no-credential && -e "$QD/done/001-g.json" ]] &&
    [[ "$(grep -c '^args agy' "$LOGS/runner-calls")" == "$n_agy" ]] &&
    ok "третій тік — claude (модель claude), третьої спроби в agy немає" || bad "після переведення: $(last)"
  teardown

  # 26f. Задача claude з червоним оракулом — звичайне падіння, без повтору.
  setup
  enqueue 001-a "$(with_oracle a 'grep -q GOOD result.txt')"
  AGENT_MODE=work tick
  [[ "$(jl .result)" == failed && -e "$QD/failed/001-a.json" && "$(cat "$LOGS/last-results")" == failed ]] &&
    ok "оракул claude червоний → failed, як і раніше (повтор лише для gemini)" || bad "claude з червоним оракулом: $(last)"
  teardown

  # 26g. Вивід agy цитує 401 Claude і падає → failed, а не STOP усієї черги.
  setup
  enqueue 001-g "$(gem g true)"
  AGENT_MODE=auth tick
  [[ "$(jl .result)" == failed && ! -e "$ROOT/STOP" ]] &&
    ok "gemini: 401 Claude у виводі agy → failed, STOP не ставиться" || bad "gemini 401: $(last)"
  teardown

  # 26h. Профіль agy не зібрати (немає налаштувань на хості) → agy не
  # запускається, копії не лишається, причина в журналі.
  setup
  rm -f "$ROOT/gemini/antigravity-cli/settings.json"
  enqueue 001-g "$(gem g true)"
  tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == "agy-profile: "* ]] && ! grep -q '^args agy' "$LOGS/runner-calls" &&
    [[ -z "$(ls -A "$LOGS/agy-run" 2>/dev/null)" ]] &&
    ok "немає налаштувань agy → failed agy-profile, agy не запущено, копії немає" || bad "agy-profile: $(last)"
  teardown

  # 26j. Серія 429 Claude (#332) і прогін gemini між ними: agy на іншому пулі,
  # тож серію не скидає — третій 429 Claude таки ставить STOP.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=quota tick
  rm -f "$LOGS/quota-until"
  AGENT_MODE=quota tick
  rm -f "$LOGS/quota-until"
  enqueue 000-g "$(gem g true)"
  tick
  [[ "$(jl .task)" == g && "$(jl .executor)" == gemini && "$(cat "$LOGS/quota-streak" 2>/dev/null)" == 2 ]] &&
    ok "прогін gemini між 429 Claude серію quota не скидає" || bad "серія після gemini: '$(cat "$LOGS/quota-streak" 2>/dev/null)'; $(last)"
  AGENT_MODE=quota tick
  [[ "$(jl .task)" == a ]] && grep -q '^429 (квота) 3 разів поспіль, останній — задача a' "$ROOT/STOP" 2>/dev/null &&
    ok "третій 429 Claude після прогону gemini → STOP" || bad "межа 429 з gemini між ними: $(last); STOP: $(cat "$ROOT/STOP" 2>/dev/null)"
  teardown

  # 26k. Оракул gemini червоний, а контейнер оракула не зник: gemini_retry не
  # чіпає git на хості (#291) — звичайне падіння, гілку й worktree лишено, гілки
  # спроби немає (рецензія Flash PR #277, п.4).
  setup
  enqueue 001-g "$(gem g 'grep -q GOOD result.txt')"
  A8_KILL_WAIT_TRIES=2 A8_KILL_WAIT_S=0 KILL_NEVER_ONLY=a8-g-oracle AGENT_MODE=work tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == "oracle rc=1; повтору gemini немає: контейнер a8-g-oracle не зник — git не чіпаю" &&
    -e "$QD/failed/001-g.json" && -d "$ROOT/wt/g" ]] &&
    git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/g >/dev/null &&
    ! git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai-attempt/g/gemini-1 >/dev/null &&
    ok "контейнер оракула не зник → без повтору gemini, git на хості не чіпали" ||
    bad "gemini_retry при живому контейнері: $(last); гілки: $(git -C "$ROOT/repo" branch | tr '\n' ' ')"
  teardown

  # 26l. Гілка спроби вже є (лишилась від попереднього прогону): gemini_retry
  # її не затирає і worktree не прибирає — звичайне падіння.
  setup
  git -C "$ROOT/repo" branch ai-attempt/g/gemini-1
  before="$(git -C "$ROOT/repo" rev-parse ai-attempt/g/gemini-1)"
  enqueue 001-g "$(gem g 'grep -q GOOD result.txt')"
  AGENT_MODE=work tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == "oracle rc=1; повтору gemini немає: гілка спроби ai-attempt/g/gemini-1 уже є" &&
    -e "$QD/failed/001-g.json" && -d "$ROOT/wt/g" ]] &&
    [[ "$(git -C "$ROOT/repo" rev-parse ai-attempt/g/gemini-1)" == "$before" ]] &&
    git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/g >/dev/null &&
    ok "гілка спроби вже є → без повтору, її не затерто, worktree лишено" ||
    bad "колізія гілки спроби: $(last); wt: $([[ -d "$ROOT/wt/g" ]] && echo є || echo нема)"
  teardown

  # 26m. Свій $HOME задачі gemini (рецензії Argon №1, Sonnet №1, PR #277): УСІ
  # контейнери задачі gemini — залежності, хук, агент, оракул — бачать теку
  # задачі, а не спільний container-home; задача claude — спільний, як і була.
  # Після задачі тека зникає.
  setup
  # Оракул сам перевіряє: копії з логіном Google уже немає (прибрано одразу
  # після агента, оракулу вона ні до чого), а $HOME задачі ще є.
  enqueue 001-g "$(gem g "test ! -e '$LOGS/agy-run/g/gemini' && test -d '$LOGS/agy-run/g/home'")"
  tick
  homes="$(grep '^home ' "$LOGS/runner-calls" | sort -u)"
  [[ "$(jl .result)" == no-credential && -n "$homes" ]] &&
    ! grep -qv " $LOGS/agy-run/g/home dir$" <<<"$homes" &&
    grep -q "^home agy " <<<"$homes" && grep -q "^home pnpm " <<<"$homes" &&
    ok "задача gemini: усі контейнери (залежності, хук, агент, оракул) — зі своїм \$HOME" ||
    bad "home задачі gemini: $(tr '\n' ';' <<<"$homes"); $(last)"
  [[ ! -e "$LOGS/agy-run/g" ]] && ok "тека задачі gemini (home і копія agy) після задачі прибрана" ||
    bad "тека задачі лишилась: $(ls -A "$LOGS/agy-run/g" 2>&1 | tr '\n' ' ')"
  teardown
  setup
  enqueue 001-a "$(valid a)"
  tick
  homes="$(grep '^home ' "$LOGS/runner-calls" | sort -u)"
  [[ -n "$homes" ]] && ! grep -qv ' shared$' <<<"$homes" &&
    ok "задача claude: спільний container-home, як і була" || bad "home задачі claude: $(tr '\n' ';' <<<"$homes")"
  teardown

  # 26n. agy.log — шлях агента (тека змонтована на запис): симлінк на файл з
  # токеном не стає «доказом» у tasks/, ціль не зачеплено (рецензія Sonnet №2).
  setup
  echo SECRET-TOKEN >"$ROOT/secret"
  enqueue 001-g "$(gem g true)"
  AGY_LOG_SYMLINK="$ROOT/secret" tick
  [[ "$(jl .result)" == no-credential && ! -L "$LOGS/tasks/g.agy.log" ]] &&
    ! grep -qs SECRET-TOKEN "$LOGS/tasks/g.agy.log" && [[ "$(cat "$ROOT/secret")" == SECRET-TOKEN ]] &&
    ok "agy.log-симлінк не перенесено в tasks/, ціль не зачеплено" ||
    bad "agy.log-симлінк: $(ls -l "$LOGS/tasks/g.agy.log" 2>&1); $(last)"
  teardown

  # 26o. Тік, убитий посеред задачі gemini, лишив копію з логіном Google і
  # $HOME задачі — наступний тік прибирає їх під lock'ом (Argon №4, PR #277).
  setup
  mkdir -p "$LOGS/agy-run/old/gemini" "$LOGS/agy-run/old/home"
  echo login >"$LOGS/agy-run/old/gemini/oauth.json"
  enqueue 001-a "$(valid a)"
  tick
  [[ ! -e "$LOGS/agy-run/old" ]] && ok "осиротілу теку задачі gemini (логін Google) прибрав наступний тік" ||
    bad "agy-run/old лишився: $(ls -R "$LOGS/agy-run" 2>&1 | tr '\n' ' ')"
  teardown

  # 26p. Агент зробив chmod 000 у своїй теці — і копія з логіном Google, і
  # $HOME задачі однаково прибрані (повторний погляд Sonnet №3, PR #277).
  setup
  enqueue 001-g "$(gem g true)"
  AGY_CHMOD000=1 tick
  [[ "$(jl .result)" == no-credential && ! -e "$LOGS/agy-run/g" ]] &&
    ok "chmod 000 у теці агента не зупиняє прибирання копії з логіном і \$HOME задачі" ||
    bad "chmod 000: $(ls -laR "$LOGS/agy-run" 2>&1 | head -5 | tr '\n' ' '); $(last)"
  chmod -R u+rwX "$LOGS/agy-run" 2>/dev/null
  teardown

  # 26q. Контейнер агента не зник (клієнт docker загинув не за таймаутом):
  # agy.log — шлях живого агента, його не беремо; як на таймауті — STOP із
  # причиною, failed, git не чіпаємо, оракула немає (Sonnet №7, PR #277).
  setup
  enqueue 001-g "$(gem g true)"
  A8_KILL_WAIT_TRIES=2 A8_KILL_WAIT_S=0 KILL_NEVER=1 tick
  [[ ! -e "$LOGS/tasks/g.agy.log" && ! -e "$LOGS/agy-run/g/gemini" ]] &&
    ok "контейнер агента не зник → agy.log не перенесено, копію з логіном прибрано" ||
    bad "agy.log при живому контейнері: $(ls -l "$LOGS/tasks/g.agy.log" 2>&1); $(last)"
  [[ "$(jl .result)" == failed && "$(jl .detail)" == "контейнер a8-g не зник після агента (rc=0) — git не чіпаю" &&
    "$(jl .oracle_rc)" == "-" && -e "$QD/failed/001-g.json" ]] &&
    grep -q '^Контейнер a8-g не зник після агента gemini (код 0)' "$ROOT/STOP" 2>/dev/null &&
    ok "контейнер агента gemini не зник за rc=0 → STOP із причиною, failed, до оракула не дійшло" ||
    bad "живий контейнер gemini: $(last); STOP: $(cat "$ROOT/STOP" 2>/dev/null)"
  teardown

  # 26r. Своє сховище об'єктів задачі gemini (рішення yurii 2026-11-25, варіант A):
  # усі контейнери задачі — зі сховищем і адмінкою worktree, задачі claude — без;
  # коміт агента потрапляє в головний клон лише імпортом тіку; підмінений об'єкт
  # і змінені alternates — failed без гілки.
  setup
  enqueue 001-g "$(gem g 'grep -q MARKER result.txt')"
  AGENT_MODE=work tick
  objs="$(grep '^objdir ' "$LOGS/runner-calls" | sort -u)"
  [[ "$(jl .result)" == no-credential && -n "$objs" ]] && ! grep -qv ' set admin=set$' <<<"$objs" &&
    ok "задача gemini: усі контейнери — зі своїм сховищем об'єктів і адмінкою worktree" ||
    bad "сховище задачі gemini: $(tr '\n' ';' <<<"$objs"); $(last)"
  lhs="$(grep '^lhsum ' "$LOGS/runner-calls" | sort -u)"
  [[ -n "$lhs" ]] && ! grep -qv ' sum=file host=file$' <<<"$lhs" &&
    ok "задача gemini: усі контейнери — з файлом контрольної суми lefthook задачі; ціль на хості створено" ||
    bad "lefthook.checksum задачі gemini: $(tr '\n' ';' <<<"$lhs")"
  b="$(git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/g 2>/dev/null)"
  [[ -n "$b" ]] && git -C "$ROOT/repo" cat-file -e "$b:result.txt" 2>/dev/null &&
    [[ "$(git -C "$ROOT/repo" cat-file -p "$b:result.txt")" == MARKER ]] &&
    ok "коміт агента gemini — у головному клоні після імпорту, гілку ai/g створив тік" ||
    bad "імпорт gemini: ai/g=$b; $(last)"
  grep -q '^run-agent agy -p .*відокремлений' "$LOGS/runner-calls" 2>/dev/null ||
    grep -q 'відокремлений' "$LOGS/runner-calls" &&
    ok "промпт gemini: HEAD відокремлений, гілку створить супервізор" || bad "промпт gemini без відокремленого HEAD"
  grep -qx 'agyhead detached' "$LOGS/runner-calls" &&
    ok "агент gemini працює на відокремленому HEAD — гілки в головному клоні до імпорту немає" ||
    bad "HEAD агента gemini: $(grep '^agyhead' "$LOGS/runner-calls")"
  teardown
  setup
  enqueue 001-a "$(valid a)"
  tick
  objs="$(grep '^objdir ' "$LOGS/runner-calls" | sort -u)"
  [[ -n "$objs" ]] && ! grep -qv ' admin=$' <<<"$objs" && ! grep -q ' set ' <<<"$objs" &&
    ok "задача claude: без сховища задачі й адмінки — спільний .git, як і був" || bad "claude objdir: $(tr '\n' ';' <<<"$objs")"
  lhs="$(grep '^lhsum ' "$LOGS/runner-calls" | sort -u)"
  [[ -n "$lhs" ]] && ! grep -qv ' sum=none ' <<<"$lhs" &&
    ok "задача claude: файла контрольної суми задачі немає — .git і так на запис" || bad "claude lhsum: $(tr '\n' ';' <<<"$lhs")"
  teardown
  # Ціль контрольної суми на хості — симлінк, живий або битий: тік не пише за
  # ним і агента не запускає (пілот #248, 20.12). Відкидає вже перший hgit.
  local lk
  for lk in живий битий; do
    [[ "$lk" == живий ]] || teardown
    setup
    [[ "$lk" == живий ]] && echo KEEP >"$ROOT/victim"
    mkdir -p "$ROOT/repo/.git/info"
    rm -f "$ROOT/repo/.git/info/lefthook.checksum"
    ln -s "$ROOT/victim" "$ROOT/repo/.git/info/lefthook.checksum"
    enqueue 001-g "$(gem g 'grep -q MARKER result.txt')"
    AGENT_MODE=work tick
    [[ "$(jl .result)" == failed && "$(jl .detail)" == *lefthook.checksum* &&
      "$(cat "$ROOT/victim" 2>/dev/null)" == "$([[ "$lk" == живий ]] && echo KEEP)" ]] &&
      [[ "$lk" == живий || ! -e "$ROOT/victim" ]] && ! grep -q '^run-agent' "$LOGS/runner-calls" 2>/dev/null &&
      ok "ціль lefthook.checksum на хості — $lk симлінк → failed, жодного контейнера, ціль симлінка не змінено" ||
      bad "ціль-симлінк ($lk): $(last); victim=$(cat "$ROOT/victim" 2>&1)"
  done
  teardown
  # Гілки самого тіку, до яких симлінк не доходить (контрприклад Neon, PR #397):
  # наявну суму головного клону (її пише смуга Claude) не обнулено; тека на
  # місці файла → відмова до першого контейнера.
  setup
  mkdir -p "$ROOT/repo/.git/info"
  echo KEEP >"$ROOT/repo/.git/info/lefthook.checksum"
  enqueue 001-g "$(gem g 'grep -q MARKER result.txt')"
  AGENT_MODE=work tick
  [[ "$(jl .result)" == no-credential && "$(cat "$ROOT/repo/.git/info/lefthook.checksum")" == KEEP ]] &&
    ok "наявний lefthook.checksum головного клону після задачі gemini не змінено" ||
    bad "наявна сума: $(last); вміст=$(cat "$ROOT/repo/.git/info/lefthook.checksum" 2>&1)"
  teardown
  setup
  mkdir -p "$ROOT/repo/.git/info/lefthook.checksum"
  enqueue 001-g "$(gem g 'grep -q MARKER result.txt')"
  AGENT_MODE=work tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == lane-home:*lefthook.checksum* ]] &&
    ! grep -q '^run-agent' "$LOGS/runner-calls" 2>/dev/null &&
    ok "тека на місці lefthook.checksum → failed (lane-home), жодного контейнера" ||
    bad "ціль-тека: $(last)"
  teardown
  setup
  enqueue 001-g "$(gem g 'grep -q MARKER result.txt')"
  AGENT_MODE=forge tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == "import: fetch із перевіркою об'єктів не вдався" ]] &&
    ! git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/g >/dev/null && [[ ! -e "$ROOT/wt/g" ]] &&
    [[ -z "$(git -C "$ROOT/repo" worktree list --porcelain | grep -F "$ROOT/wt/g")" ]] &&
    ok "підмінений об'єкт у сховищі задачі → import відкинуто, гілки ai/g і worktree немає" || bad "forge: $(last)"
  teardown
  # STOP під час агента і збій імпорту разом: worktree однаково прибрано,
  # задача — назад у чергу, `failed` у серію не пишеться (оркестратор, 25.11).
  setup
  enqueue 001-g "$(gem g 'grep -q MARKER result.txt')"
  STOP_AFTER=1 AGENT_MODE=forge tick
  [[ "$(jl .result)" == stopped && "$(jl .detail)" == "kill switch під час агента; import: fetch із перевіркою об'єктів не вдався" ]] &&
    [[ -e "$QD/001-g.json" && ! -e "$ROOT/wt/g" ]] && ! grep -q failed "$LOGS/last-results" 2>/dev/null &&
    ! git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/g >/dev/null &&
    ok "STOP + збій імпорту → stopped, worktree прибрано, задача в черзі, failed не записано" || bad "stop+forge: $(last); wt: $([[ -e "$ROOT/wt/g" ]] && echo є || echo нема)"
  teardown
  setup
  enqueue 001-g "$(gem g 'grep -q MARKER result.txt')"
  AGENT_MODE=dotgit tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == "import: fetch із перевіркою об'єктів не вдався" ]] &&
    ! git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/g >/dev/null && [[ ! -e "$ROOT/wt/g" ]] &&
    ok "дерево з елементом .GIT → fsck відкинув import, гілки ai/g і worktree немає" || bad "dotgit: $(last)"
  teardown
  setup
  mkdir -p "$ROOT/elsewhere/objects"
  enqueue 001-g "$(gem g 'grep -q MARKER result.txt')"
  AGENT_MODE=altswap tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == *"alternates змінено"* && "$(jl .detail)" == *"import:"* ]] &&
    ! git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/g >/dev/null &&
    ok "alternates сховища задачі змінено → lgit відмовив, import не відбувся" || bad "altswap: $(last)"
  teardown
  setup
  enqueue 001-g "$(gem g 'grep -q MARKER result.txt')"
  AGENT_MODE=altdel tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == *"alternates змінено або видалено"* && "$(jl .detail)" == *"import:"* ]] &&
    ! git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/g >/dev/null &&
    ok "alternates сховища задачі видалено → lgit відмовив, import не відбувся" || bad "altdel: $(last)"
  teardown

  # 26s. STOP під час залежностей задачі gemini — до імпорту, гілки ще немає:
  # release_or_keep не спотикається об її відсутність, порожній worktree
  # прибрано, задача — назад у чергу (як у задачі claude).
  setup
  enqueue 001-g "$(gem g true)"
  STOP_DURING=pnpm tick
  [[ "$(jl .result)" == stopped && -e "$QD/001-g.json" && ! -e "$ROOT/wt/g" ]] &&
    ! git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/g >/dev/null &&
    ok "STOP до імпорту задачі gemini → stopped, у черзі, worktree прибрано" || bad "STOP gemini до імпорту: $(last)"
  rm -f "$ROOT/STOP"
  teardown

  # 26i. Невідомий executor відхиляє і тік (поле названо).
  setup
  enqueue 001-x "$(jq -c '.executor = "codex"' <<<"$(valid x)")"
  tick
  [[ "$(jq -c .fields <<<"$(grep '"event":"reject"' "$LOGS/runs.log")")" == '["executor:invalid"]' && -e "$QD/rejected/001-x.json" ]] &&
    ok "executor codex → reject [executor:invalid], файл у rejected/" || bad "executor codex: $(last)"
  teardown
}

run_scenarios() {
  # 1. Kill switch → окремий стан, задача лишається в черзі.
  setup
  enqueue 001-a "$(valid a)"
  touch "$ROOT/STOP"
  tick
  [[ "$(jl .event)" == kill_switch && -e "$QD/001-a.json" ]] && ok "kill switch → event kill_switch, задача ціла в черзі" ||
    bad "kill switch: $(last)"
  teardown

  # 2. Денний ліміт → інший стан, не злитий із паузою.
  setup 1
  echo 1 >"$LOGS/counter-$(date -u +%Y-%m-%d)"
  enqueue 001-a "$(valid a)"
  tick
  [[ "$(jl .event)" == daily_limit ]] && ok "денний ліміт → event daily_limit (не paused)" || bad "ліміт: $(last)"
  teardown

  # 3. Невалідний запис: відмова з назвою ПОЛЯ, валідний за ним — виконується.
  setup
  enqueue 001-bad '{"id":"bad","source":"human","origin":"direction","prompt":"p"}'
  enqueue 002-ext '{"id":"ext","source":"external","origin":"feedback","oracle":"x","prompt":"p"}'
  enqueue 003-good "$(valid good)"
  tick
  r1="$(grep '"event":"reject"' "$LOGS/runs.log" | head -1)"
  r2="$(grep '"event":"reject"' "$LOGS/runs.log" | sed -n 2p)"
  [[ "$(jq -c .fields <<<"$r1")" == '["oracle:missing"]' && -e "$QD/rejected/001-bad.json" ]] &&
    ok "без oracle → reject з fields [oracle:missing], файл у rejected/" || bad "reject oracle: $r1"
  [[ "$(jq -c .fields <<<"$r2")" == '["source:not-allowed"]' ]] &&
    ok "external у режимі (а) → reject з fields [source:not-allowed] — інше «ні»" || bad "reject external: $r2"
  [[ "$(jl .task)" == good ]] && ok "після відмов узято наступну валідну задачу" || bad "не взято good: $(last)"
  teardown

  # 3b. Режим OQ-34 береться з КОНФІГУ, а не лише з дефолту логіки: інакше
  # змінна ролі a8_sources_allowed була б мертвою. Контроль до сценарію 3.
  SOURCES_ALLOWED="human external" setup
  enqueue 001-ext '{"id":"ext","source":"external","origin":"feedback","oracle":"x","prompt":"p"}'
  tick
  [[ "$(jl .task)" == ext && "$(jl .event)" == run ]] &&
    ok "конфіг дозволяє external → задачу взято (налаштування ролі живе)" || bad "config sources: $(last)"
  teardown

  # 4. Успіх без креденшала → no-credential, не «ok»; журнал має всі поля.
  setup
  enqueue 001-a "$(valid a)"
  tick
  [[ "$(jl .result)" == no-credential && -e "$QD/done/001-a.json" ]] &&
    ok "агент ok, креденшала немає → result no-credential, задача в done/" || bad "no-cred: $(last)"
  [[ "$(jl '[.branch,.worktree,.oracle,.origin,.exit_class,.model]|map(length>0)|all')" == true && "$(jl .branch)" == ai/a ]] &&
    ok "журнал: branch, worktree, oracle, origin, exit_class, model заповнені" || bad "поля: $(last)"
  git -C "$ROOT/repo" rev-parse --verify -q refs/heads/ai/a >/dev/null &&
    ok "гілка ai/a створена від origin/main" || bad "немає гілки ai/a"
  teardown

  # 5. Ліміт 1: єдина задача дня мусить ВИКОНАТИСЬ (лічильник — після запуску).
  setup 1
  enqueue 001-a "$(valid a)"
  tick
  [[ "$(jl .result)" == no-credential ]] &&
    ok "ліміт 1 → остання задача дня виконується, обгортка не відмовляє кодом 11" || bad "ліміт 1: $(last)"
  teardown

  # 5b. Кожна взята задача рахується РІВНО ОДИН раз — і успішна, і та, що
  # упала на залежностях. Це те, що лишилось правдою після розділення дієслів
  # guard'а: ПОРЯДОК лічильника на поведінку більше не впливає, а от КІЛЬКІСТЬ
  # впливає — без неї денний ліміт обходиться.
  setup
  enqueue 001-a "$(valid a)"
  tick
  cnt="$(cat "$LOGS/counter-$(date -u +%Y-%m-%d)" 2>/dev/null)"
  [[ "$cnt" == 1 ]] && ok "успішна задача порахована рівно один раз" || bad "лічильник після успіху: '${cnt:-немає файла}'"
  teardown
  # Контроль: задача, що не дійшла до агента, теж мусить рахуватись — інакше
  # черга з падінням на залежностях крутилась би цілий день без ліміту.
  setup
  enqueue 001-a "$(valid a)"
  DEPS_RC=1 tick
  cnt="$(cat "$LOGS/counter-$(date -u +%Y-%m-%d)" 2>/dev/null)"
  [[ "$cnt" == 1 ]] && ok "падіння на залежностях теж порахане (ліміт не обходиться)" || bad "лічильник після deps: '${cnt:-немає файла}'"
  teardown

  # 6. 401 → STOP усієї черги, задача повертається, падіння НЕ рахується.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=auth tick
  [[ "$(jl .result)" == auth_stop && -s "$ROOT/STOP" && -e "$QD/001-a.json" ]] &&
    ok "401 → auth_stop, kill switch створено з причиною, задача повернута в чергу" || bad "401: $(last)"
  grep -q failed "$LOGS/last-results" 2>/dev/null && bad "401 записано як failed" ||
    ok "401 не зараховано в падіння поспіль"
  AGENT_MODE=auth tick
  [[ "$(jl .event)" == kill_switch ]] && ok "наступний тік після 401 — не retry, а kill_switch" || bad "retry після 401: $(last)"
  # Людина перелогінилась і зняла STOP: повернута задача мусить ВИКОНАТИСЬ, а не
  # упасти на «гілка вже існує» (знайдено незалежним рев'ю №2).
  rm -f "$ROOT/STOP"
  tick
  [[ "$(jl .result)" == no-credential && "$(jl .task)" == a ]] &&
    ok "після зняття STOP повернута задача виконується (порожню гілку прибрано)" || bad "requeue після 401: $(last)"
  teardown

  # 6q. 429 (клас quota): брудне дерево прибрано, задача в черзі, падіння НЕ
  # рахується, черга чекає паузу — і після неї задача виконується з нуля.
  # До цього кожне 429 лишало дерево, і requeue вимагав ручного rm (#20, #26).
  setup
  enqueue 001-a "$(valid a)"
  printf 'failed\nfailed\n' >"$LOGS/last-results"
  AGENT_MODE=quota tick
  [[ "$(jl .result)" == quota && "$(jl .exit_class)" == quota && -e "$QD/001-a.json" ]] &&
    ok "429 → result quota, задача повернута в чергу" || bad "429: $(last)"
  [[ "$(jl .detail)" == "429 subtype=success terminal_reason=api_error api_error_status=429; пауза до "* ]] &&
    ok "429: деталь — службові поля і момент кінця паузи" || bad "429 деталь: $(jl .detail)"
  [[ ! -e "$ROOT/wt/a" ]] && ! git -C "$ROOT/repo" rev-parse --verify -q refs/heads/ai/a >/dev/null &&
    ok "429: брудне дерево й порожню гілку прибрано без людини" || bad "429: дерево/гілка лишились"
  [[ "$(cat "$LOGS/last-results")" == $'failed\nfailed' && ! -e "$ROOT/STOP" ]] &&
    ok "429 не зараховано в падіння поспіль (два було — два й лишилось)" ||
    bad "429 у last-results: $(tr '\n' ' ' <"$LOGS/last-results")"
  q="$(cat "$LOGS/quota-until" 2>/dev/null)"
  [[ "$q" =~ ^[0-9]+$ ]] && ((q >= $(date +%s) + 3500 && q <= $(date +%s) + 3600)) &&
    ok "429: quota-until = зараз + A8_QUOTA_COOLDOWN_S" || bad "quota-until: '${q:-немає}'"
  printf '%s\n' "$(valid z)" >"$QD/urgent/000-z.json"
  calls_before="$(wc -l <"$LOGS/runner-calls")"
  tick
  [[ "$(jl .event)" == quota_wait && -e "$QD/001-a.json" && -e "$QD/urgent/000-z.json" &&
    "$(wc -l <"$LOGS/runner-calls")" == "$calls_before" ]] &&
    ok "під час паузи задач не беруть — і невідкладних теж, агента не викликано" || bad "пауза quota: $(last)"
  echo $(($(date +%s) - 1)) >"$LOGS/quota-until"
  tick
  [[ "$(jl .result)" == no-credential && "$(jl .task)" == z && ! -e "$LOGS/quota-until" ]] &&
    ok "пауза минула → файл прибрано, черга йде (спершу невідкладна)" || bad "після паузи: $(last)"
  tick
  [[ "$(jl .result)" == no-credential && "$(jl .task)" == a ]] &&
    ok "повернута після 429 задача виконується з нуля (гілка не заважає)" || bad "requeue після 429: $(last)"
  teardown

  # 6q-commit. 429, але агент уже закомітив: гілку не чіпаємо, задача — failed/
  # з поясненням, і все одно без запису в падіння поспіль; пауза — та сама.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=quota-commit tick
  [[ "$(jl .result)" == quota && "$(jl .detail)" == *"гілка має коміти — не повертаю в чергу" &&
    -e "$QD/failed/001-a.json" && -d "$ROOT/wt/a" && -e "$LOGS/quota-until" ]] &&
    ok "429 з комітами → гілка й дерево цілі, задача у failed/ з причиною, пауза є" || bad "429 з комітами: $(last)"
  ! grep -q failed "$LOGS/last-results" 2>/dev/null &&
    ok "429 з комітами теж не рахується в падіння поспіль" || bad "429 з комітами записано як failed"
  teardown

  # 6q-detach. 429, а агент закомітив на відокремленому HEAD: гілка на базі, але
  # `worktree remove --force` забрав би коміт — дерево лишається, задача у failed/.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=quota-detach tick
  [[ "$(jl .result)" == quota && "$(jl .detail)" == *"HEAD worktree має коміти (відокремлений HEAD) — не повертаю в чергу" &&
    -e "$QD/failed/001-a.json" && -d "$ROOT/wt/a" ]] &&
    ok "429 з комітом на відокремленому HEAD → дерево ціле, задача у failed/" || bad "429 detached HEAD: $(last)"
  teardown

  # 6q-межа. 429 поспіль без кінця — черга мовчки стояла б (контрприклади #331).
  # Третій поспіль → STOP із причиною; будь-який інший результат серію скидає.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=quota tick
  rm -f "$LOGS/quota-until"
  AGENT_MODE=quota tick
  [[ ! -e "$ROOT/STOP" && "$(cat "$LOGS/quota-streak" 2>/dev/null)" == 2 ]] &&
    ok "два 429 поспіль → серія 2, STOP ще немає" || bad "серія 429: '$(cat "$LOGS/quota-streak" 2>/dev/null)' STOP=$([[ -e "$ROOT/STOP" ]] && echo є)"
  rm -f "$LOGS/quota-until"
  AGENT_MODE=quota tick
  grep -q '^429 (квота) 3 разів поспіль, останній — задача a' "$ROOT/STOP" 2>/dev/null &&
    [[ "$(jl .detail)" == *"3 поспіль — STOP" && -e "$QD/001-a.json" ]] &&
    ok "третій 429 поспіль → STOP із причиною й ліками, задача в черзі" || bad "межа 429: $(last); STOP: $(cat "$ROOT/STOP" 2>/dev/null)"
  teardown
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=quota tick
  rm -f "$LOGS/quota-until"
  AGENT_MODE=quota tick
  rm -f "$LOGS/quota-until"
  tick
  [[ "$(jl .task)" == a && "$(jl .result)" == no-credential && ! -e "$LOGS/quota-streak" ]] &&
    ok "успішний прогін після двох 429 скидає серію" || bad "скидання серії 429: $(last)"
  teardown

  # 6q-запис. Паузу не вдалося записати → fail closed: звичайне падіння (без
  # паузи повернута задача крутилась би «429 → одразу знову»).
  setup
  enqueue 001-a "$(valid a)"
  mkdir -p "$LOGS/quota-until.tmp"
  AGENT_MODE=quota tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == *"не вдалося записати"* && -e "$QD/failed/001-a.json" ]] &&
    grep -q '^failed$' "$LOGS/last-results" &&
    ok "quota-until не записався → failed, рахується в падіння" || bad "збій запису паузи: $(last)"
  teardown

  # 6q-bad. Сміття в quota-until не тримає чергу вічно: подія, файл прибрано, задачу взято.
  setup
  enqueue 001-a "$(valid a)"
  echo завтра >"$LOGS/quota-until"
  tick
  grep -q '"event":"quota_invalid"' "$LOGS/runs.log" && [[ "$(jl .task)" == a && ! -e "$LOGS/quota-until" ]] &&
    ok "quota-until не число → подія quota_invalid, черга йде" || bad "quota-until сміття: $(last)"
  teardown

  # 6b. Запобіжник спрацював в обгортці (код 12) → stopped, задача в черзі,
  # і наступний тік її виконує.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=paused tick
  [[ "$(jl .result)" == stopped && "$(jl .detail)" == paused && -e "$QD/001-a.json" ]] &&
    ok "обгортка повернула 12 → stopped paused, задача в черзі, не failed" || bad "stopped: $(last)"
  grep -q failed "$LOGS/last-results" 2>/dev/null && bad "stopped записано як failed" || ok "stopped не зараховано в падіння"
  tick
  [[ "$(jl .result)" == no-credential ]] && ok "після stopped задача виконується наступним тіком" || bad "requeue після stopped: $(last)"
  teardown

  # 7. Пауза рівно на третьому падінні; четвертий тік — paused.
  setup
  for i in 1 2 3 4; do enqueue "00$i" "$(valid "f$i")"; done
  AGENT_MODE=fail tick
  AGENT_MODE=fail tick
  grep -q '"event":"paused"' "$LOGS/runs.log" && bad "пауза вже після двох" || ok "два падіння — паузи ще немає"
  AGENT_MODE=fail tick
  [[ "$(jl .event)" == paused ]] && ok "третє падіння → event paused" || bad "третє: $(last)"
  AGENT_MODE=fail tick
  [[ "$(jl .event)" == paused && -e "$QD/004.json" ]] && ok "четвертий тік: guard → paused, задача не взята" || bad "четвертий: $(last)"
  teardown

  # 7b. Guard звітує падіння ПОСПІЛЬ, а не «скільки failed у вікні».
  # Рішення в обох редакціях однакове; різниться ЧИСЛО, яке читає людина.
  # `failed failed ok` — стан, на якому стара редакція друкувала 2 при нулі
  # падінь поспіль; саме його yurii побачив 2026-09-20 після успішного прогону.
  setup
  printf 'failed\nfailed\nok\n' >"$LOGS/last-results"
  [[ "$("$BIN/a8-guard" check)" == *"падінь поспіль 0 з 3"* ]] &&
    ok "після успіху guard звітує 0 падінь поспіль (вікно давало б 2)" ||
    bad "звіт guard після успіху: $("$BIN/a8-guard" check)"
  # Контроль: без нього перевірка не відрізняє «рахує» від «завжди друкує 0».
  printf 'ok\nfailed\nfailed\n' >"$LOGS/last-results"
  [[ "$("$BIN/a8-guard" check)" == *"падінь поспіль 2 з 3"* ]] &&
    ok "два падіння в хвості → guard звітує 2" || bad "звіт guard: $("$BIN/a8-guard" check)"
  teardown

  # 7c. Контракт двох дієслів: check гейтить НАБІР задачі, check-run — лише
  # виконання. Без цього поділу оракул останньої задачі дня падав би кодом 11.
  setup 1
  echo 1 >"$LOGS/counter-$(date -u +%Y-%m-%d)"
  "$BIN/a8-guard" check >/dev/null 2>&1
  c_limit=$?
  "$BIN/a8-guard" check-run >/dev/null 2>&1
  r_limit=$?
  printf 'failed\nfailed\nfailed\n' >"$LOGS/last-results"
  "$BIN/a8-guard" check-run >/dev/null 2>&1
  r_paused=$?
  touch "$ROOT/STOP"
  "$BIN/a8-guard" check-run >/dev/null 2>&1
  r_stop=$?
  [[ "$c_limit" == 11 && "$r_limit" == 0 && "$r_paused" == 0 ]] &&
    ok "вичерпаний ліміт і пауза зупиняють check (11), але не check-run (0)" ||
    bad "дієслова guard: check=$c_limit check-run=$r_limit paused=$r_paused"
  [[ "$r_stop" == 10 ]] &&
    ok "kill switch зупиняє і check-run (10) — єдиний запобіжник на межі контейнера" ||
    bad "check-run при kill switch: $r_stop"
  teardown

  # 8. Агент «ok», але комітів немає → failed no-commits.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=nocommit tick
  [[ "$(jl .detail)" == no-commits && "$(jl .result)" == failed ]] && ok "rc 0 без комітів → failed no-commits" || bad "no-commits: $(last)"
  teardown

  # 9. Сирота в running/ → failed orphan.
  setup
  mkdir -p "$QD/running"
  valid orph >"$QD/running/000-orph.json"
  tick
  o="$(grep '"detail":"orphan"' "$LOGS/runs.log")"
  [[ -n "$o" && -e "$QD/failed/000-orph.json" ]] && ok "сирота з обірваного тіку → failed orphan, файл у failed/" || bad "orphan: $(tail -3 "$LOGS/runs.log")"
  [[ "$(tail -n 1 "$LOGS/last-results" 2>/dev/null)" == failed ]] &&
    ok "сирота записана в last-results як failed (рахується до паузи)" || bad "orphan last-results: $(cat "$LOGS/last-results" 2>/dev/null)"
  grep -q 'docker kill a8-orph' "$LOGS/docker-calls" 2>/dev/null &&
    ok "сирота → контейнер a8-orph убито (міг працювати без нагляду)" || bad "orphan kill: $(cat "$LOGS/docker-calls" 2>/dev/null)"
  grep -q 'docker kill .*a8-orph-oracle' "$LOGS/docker-calls" 2>/dev/null &&
    ok "сирота → і контейнер оракула a8-orph-oracle убито" || bad "orphan oracle kill: $(cat "$LOGS/docker-calls" 2>/dev/null)"
  teardown

  # 9b. Класифікатор упав → failed, НЕ push і НЕ done (fail closed).
  setup
  enqueue 001-a "$(valid a)"
  cat >"$BIN/logic-broken-classify" <<EOF
#!/usr/bin/env bash
[[ "\$1" == classify ]] && exit 1
exec bash "$HERE/a8-tick-logic.sh" "\$@"
EOF
  A8_TICK_LOGIC="$BIN/logic-broken-classify" tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == classifier:* && ! -e "$QD/done/001-a.json" ]] &&
    ok "класифікатор упав → failed classifier, не done" || bad "classifier fail-open: $(last)"
  teardown

  # 10. Декоративний pre-commit → агент НЕ запускається.
  setup
  enqueue 001-a "$(valid a)"
  HOOK_RC=1 tick
  # Контроль: файл викликів ІСНУЄ (виклик check-hook-loud записано) — інакше
  # «claude не викликано» було б правдою з неправильної причини.
  [[ "$(jl .detail)" == hooks-decorative ]] && grep -q 'check-hook-loud' "$LOGS/runner-calls" &&
    ! grep -q 'claude' "$LOGS/runner-calls" &&
    ok "check-hook-loud ≠ 0 → failed hooks-decorative, claude не викликано" || bad "hooks: $(last)"
  teardown

  # 10b. Залежності не встановились → агент не запускається.
  setup
  enqueue 001-a "$(valid a)"
  DEPS_RC=1 tick
  [[ "$(jl .detail)" == deps ]] && grep -q 'pnpm install' "$LOGS/runner-calls" && ! grep -q 'claude' "$LOGS/runner-calls" &&
    ok "pnpm install/uv sync упали → failed deps, claude не викликано" || bad "deps: $(last)"
  teardown

  # 11. Таймаут → failed timeout І контейнер убито.
  TASK_TIMEOUT=1 setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=hang tick
  [[ "$(jl .detail)" == timeout ]] && grep -q 'docker kill a8-a' "$LOGS/docker-calls" 2>/dev/null &&
    ok "таймаут → failed timeout і docker kill a8-a" || bad "timeout: $(last); docker: $(cat "$LOGS/docker-calls" 2>/dev/null)"
  teardown

  # 12. Гілка з таким id уже є → не перезаписуємо.
  setup
  git -C "$ROOT/repo" branch ai/a origin/main
  enqueue 001-a "$(valid a)"
  tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == *"уже існує"* ]] && ok "наявна гілка ai/a → failed, не перезапис" || bad "branch exists: $(last)"
  teardown

  # 13. Два тіки одночасно: другий не бере задачу.
  setup
  enqueue 001-a "$(valid a)"
  flock "$LOGS/tick.lock" sleep 5 &
  holder=$!
  sleep 0.5
  tick
  [[ "$(jl .event)" == busy && -e "$QD/001-a.json" ]] && ok "lock зайнятий → event busy, задача не взята" || bad "flock: $(last)"
  wait "$holder"
  teardown

  # 14. worktree не створився → merge-base guard ловить до запуску агента.
  setup
  enqueue 001-a "$(valid a)"
  chmod 555 "$ROOT/wt"
  tick
  chmod 755 "$ROOT/wt"
  [[ "$(jl .detail)" == "worktree не на origin/main" ]] && ! grep -q claude "$LOGS/runner-calls" 2>/dev/null &&
    ok "worktree не на origin/main → failed до запуску агента" || bad "merge-base guard: $(last)"
  teardown

  # 15. fetch упав → failed git fetch.
  setup
  enqueue 001-a "$(valid a)"
  mv "$ROOT/origin.git" "$ROOT/origin.gone"
  tick
  [[ "$(jl .detail)" == "git fetch" ]] && ok "git fetch упав → failed git fetch" || bad "fetch: $(last)"
  mv "$ROOT/origin.gone" "$ROOT/origin.git"
  teardown

  # 16. guard повернув невідомий код → guard_error і НЕНУЛЬОВИЙ вихід тіку.
  setup
  printf '#!/usr/bin/env bash\nexit 1\n' >"$BIN/guard-broken"
  chmod +x "$BIN/guard-broken"
  enqueue 001-a "$(valid a)"
  rc="$(A8_GUARD="$BIN/guard-broken" tick_rc)"
  [[ "$rc" == 1 && "$(jl .event)" == guard_error ]] && ok "guard → 1 → event guard_error, тік виходить з 1" || bad "guard_error: rc=$rc $(last)"
  teardown

  # 17. Push — гілки коду, не механіка креденшала (його не існує).
  PUSH_KIND=token_file setup
  enqueue 001-a "$(valid a)"
  tick
  [[ "$(jl .result)" == ok && "$(jl .detail)" == pushed ]] && git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null &&
    ok "token_file: push у origin → ok pushed, гілка ai/a на origin" || bad "push token_file: $(last)"
  teardown
  PUSH_KIND=deploy_key setup
  enqueue 001-a "$(valid a)"
  tick
  [[ "$(jl .result)" == ok ]] && git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null &&
    ok "deploy_key: push на A8_PUSH_SSH_URL → ok" || bad "push deploy_key: $(last)"
  teardown
  for kind in token_file deploy_key; do
    PUSH_KIND=$kind setup
    enqueue 001-a "$(valid a)"
    chmod -R a-w "$ROOT/origin.git"
    tick
    chmod -R u+w "$ROOT/origin.git"
    [[ "$(jl .result)" == failed && "$(jl .detail)" == push ]] && ok "$kind: push відхилено → failed push, не ok" || bad "push fail $kind: $(last)"
    [[ -d "$ROOT/wt/a" ]] && ! grep -q '"event":"worktree_removed"' "$LOGS/runs.log" &&
      ok "#356 $kind: push відхилено → дерево лишається" || bad "#356 $kind: дерево прибрано після невдалого push"
    teardown
  done

  # 17a. #356: після успішного push дерево задачі прибрано, гілка лишилась, осиротілий
  # запис (тека зникла, реєстрація лишилась) — теж; без креденшала дерево не чіпаємо.
  for kind in token_file deploy_key; do
    PUSH_KIND=$kind setup
    git -C "$ROOT/repo" worktree add --quiet -b ai/orphan "$ROOT/wt/orphan" >/dev/null 2>&1
    rm -rf "$ROOT/wt/orphan"
    # Оракул пише в дерево неіндексований файл: без --force `worktree remove` відмовив би.
    enqueue 001-a "$(with_oracle a 'echo x >oracle-out.txt')"
    tick
    res_n="$(grep -n '"result":"ok"' "$LOGS/runs.log" | tail -n 1 | cut -d: -f1)"
    ev_n="$(grep -n '"event":"worktree_removed"' "$LOGS/runs.log" | tail -n 1 | cut -d: -f1)"
    if [[ "$(jl .result)" == ok && "$(jl .detail)" == pushed && ! -e "$ROOT/wt/a" ]] &&
      git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/a >/dev/null &&
      [[ -n "$res_n" && -n "$ev_n" && "$ev_n" -gt "$res_n" ]] &&
      ! git -C "$ROOT/repo" worktree list --porcelain | grep -q 'wt/orphan'; then
      ok "#356 $kind: після push і запису результату дерево прибрано (з виходом оракула), гілка ai/a лишилась, осиротілий запис прибрано"
    else
      bad "#356 $kind: дерево $(ls -d "$ROOT/wt/a" 2>&1); $(git -C "$ROOT/repo" worktree list --porcelain | grep worktree | tr '\n' ' '); $(last)"
    fi
    teardown
  done
  setup
  enqueue 001-a "$(valid a)"
  tick
  [[ "$(jl .result)" == no-credential && -d "$ROOT/wt/a" ]] && ! grep -q '"event":"worktree_removed"' "$LOGS/runs.log" &&
    ok "#356: без креденшала (нікуди не запушено) → дерево лишається" || bad "#356 no-credential: $(last)"
  teardown
  # #356, рецензія Б2: дерево не прибирається → подія worktree_kept, задача лишається ok.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=rotree tick
  [[ "$(jl .result)" == ok && "$(jl .detail)" == pushed && -d "$ROOT/wt/a" ]] &&
    grep -q '"event":"worktree_kept"' "$LOGS/runs.log" && ! grep -q '"event":"worktree_removed"' "$LOGS/runs.log" &&
    [[ -e "$QD/done/001-a.json" ]] &&
    ok "#356: дерево не стерлось → worktree_kept, задача ok pushed і в done/" || bad "#356 worktree_kept: $(last); $(grep worktree_ "$LOGS/runs.log")"
  teardown
  # #356: смуга gemini теж прибирає дерево після push.
  PUSH_KIND=token_file setup
  enqueue 001-g "$(gem g true)"
  tick
  [[ "$(jl .result)" == ok && "$(jl .detail)" == pushed && ! -e "$ROOT/wt/g" ]] &&
    grep -q '"event":"worktree_removed"' "$LOGS/runs.log" &&
    ok "#356 gemini: після push дерево прибрано" || bad "#356 gemini: $(last); $(ls -d "$ROOT/wt/g" 2>&1)"
  teardown
  PUSH_KIND=weird setup
  enqueue 001-a "$(valid a)"
  tick
  [[ "$(jl .result)" == failed && -d "$ROOT/wt/a" ]] && ! grep -q '"event":"worktree_removed"' "$LOGS/runs.log" &&
    ok "невідомий A8_PUSH_CREDENTIAL_KIND → failed, дерево лишається" || bad "unknown kind: $(last)"
  teardown

  # ─── 18. Оракул приймання ────────────────────────────────────────────────
  # Головна пара сценаріїв: ОДИН І ТОЙ САМИЙ оракул на двох різних результатах
  # агента. Якщо вердикт не розходиться — оракул нічого не доводить (docs/02
  # п.4: він мусить червоніти на НЕПРАВИЛЬНОМУ результаті, а не лише на
  # відсутньому). Перевіряти «оракул викликано» замість цього означало б
  # повторити помилку 2026-09-20.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(with_oracle a 'grep -q MARKER result.txt')"
  AGENT_MODE=work tick
  [[ "$(jl .result)" == ok && "$(jl .oracle_rc)" == 0 ]] &&
    git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null &&
    ok "агент зробив роботу → оракул зелений (oracle_rc 0), гілка на origin" || bad "оракул на правильній роботі: $(last)"
  teardown

  PUSH_KIND=token_file setup
  enqueue 001-a "$(with_oracle a 'grep -q MARKER result.txt')"
  AGENT_MODE=commit tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == oracle* && "$(jl .oracle_rc)" != 0 ]] &&
    ok "той самий оракул на порожньому коміті → failed oracle" || bad "оракул на неправильній роботі: $(last)"
  git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null &&
    bad "червоний оракул: гілку все одно запушено на origin" ||
    ok "червоний оракул → на origin не запушено нічого"
  git -C "$ROOT/repo" rev-parse --verify -q refs/heads/ai/a >/dev/null && [[ -d "$ROOT/wt/a" ]] &&
    ok "червоний оракул: гілка і worktree збережені як доказ для людини" || bad "доказ прибрано"
  teardown

  # 18b. Задача, що впала ДО оракула, мусить відрізнятись у журналі від
  # прийнятої машиною: oracle_rc = «-», а не 0.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=nocommit tick
  [[ "$(jl .oracle_rc)" == "-" ]] &&
    ok "падіння до оракула → oracle_rc «-» (не плутається із зеленим 0)" || bad "oracle_rc: $(last)"
  teardown

  # 18c. МЕЖА, заради якої розділялись дієслова guard'а: остання дозволена
  # задача дня. Лічильник уже інкрементовано, і зі старим `check` в обгортці
  # оракул отримував би 11 — тобто демон валив би задачу, яку агент виконав.
  PUSH_KIND=token_file setup 1
  enqueue 001-a "$(with_oracle a 'grep -q MARKER result.txt')"
  AGENT_MODE=work tick
  [[ "$(jl .result)" == ok && "$(jl .oracle_rc)" == 0 ]] &&
    ok "ліміт 1: оракул останньої задачі дня проганяється і зеленіє" || bad "оракул на межі ліміту: $(last)"
  teardown

  # 18d. STOP наприкінці сесії агента: без перевірки після агента його побачила
  # б лише обгортка оракула (код 10), і демон записав би «червоний оракул» —
  # звинуватив би агента в рішенні людини.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=stopafter tick
  [[ "$(jl .result)" == stopped && "$(jl .detail)" == *"kill switch"* ]] &&
    ok "STOP наприкінці сесії агента → stopped, а не failed oracle" || bad "STOP наприкінці сесії: $(last)"
  grep -q failed "$LOGS/last-results" 2>/dev/null &&
    bad "зупинка людиною зарахована в падіння поспіль" || ok "зупинка людиною не зарахована в падіння"
  teardown

  # ─── 19. Backstop заборонених шляхів ─────────────────────────────────────
  # CLAUDE.md §6.1: «deny-правила + backstop-скрипт». Deny-правила ловлять
  # Edit/Write, а не Bash — тож кожен сценарій пише заборонене саме через
  # git/bash. Оракул скрізь ЗЕЛЕНИЙ і креденшал є: зупинити push мусить
  # backstop, а не щось інше.
  forbidden_case() { # forbidden_case <режим> <опис>
    PUSH_KIND=token_file setup
    enqueue 001-a "$(valid a)"
    AGENT_MODE="$1" tick
    if [[ "$(jl .result)" == failed && "$(jl .detail)" == forbidden-paths* ]] &&
      ! git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null; then
      ok "$2 → failed forbidden-paths, на origin нічого"
    else
      bad "$2: $(last); origin ai/a: $(git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a || echo немає)"
    fi
    teardown
  }
  # 19a. Базовий випадок.
  forbidden_case forbidden "агент записав infra/x через bash"
  # 19b. Контроль: чиста робота backstop проходить.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(with_oracle a 'grep -q MARKER result.txt')"
  AGENT_MODE=work tick
  [[ "$(jl .result)" == ok && "$(jl .detail)" == pushed ]] &&
    ok "чиста робота → backstop пропускає, push ok" || bad "backstop на чистій роботі: $(last)"
  teardown
  # 19c. Перейменування: без --no-renames diff показав би лише notes.md.
  forbidden_case rename "CLAUDE.md перейменовано в notes.md"
  # 19d. Diff від SHA бази, а не від origin/main, який агент може пересунути.
  forbidden_case moveorigin "origin/main пересунуто на заборонений коміт"
  # 19e. HEAD відв'язано від гілки: гілка лишилась на забороненому коміті, а
  # робоче дерево (detached HEAD) — на чистому поруч. Оцінюється те, що
  # пушиться (гілка $tip), а не HEAD $wt: перевірка чистоти дерева (крок
  # 6-чисте, перед backstop) звіряє дерево $wt з комітом гілки $tip і ловить
  # розбіжність як незакомічену роботу. Мутант «backstop перевіряє HEAD, а не
  # гілку» зсуває $tip на HEAD — тоді дерева збігаються, а push віддав би чистий
  # HEAD у гілку (ai/a на origin): цей самий сценарій його і вбиває.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=detach tick
  if [[ "$(jl .result)" == failed && "$(jl .detail)" == "незакомічені зміни агента: infra/x" ]] &&
    ! git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null; then
    ok "гілка на забороненому, HEAD на чистому → failed «незакомічені зміни агента», на origin нічого"
  else
    bad "detach: $(last); origin ai/a: $(git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a || echo немає)"
  fi
  teardown
  # 19f. `git replace` підміняє вміст для diff, але не для push.
  forbidden_case replace "заборонений коміт підмінено через git replace"
  # 19h. Кирилиця й лапки в імені — `git diff` без -z бере шлях у лапки.
  forbidden_case cyrillic "infra/тест.sh (кирилиця в імені)"
  forbidden_case quote "infra/a\"b (лапки в імені)"
  # 19i. «Є коміти» рахується від бази до гілки, а не від origin/main до HEAD:
  # коміт на відокремленому HEAD інакше дав би push гілки без змін як «ok».
  PUSH_KIND=token_file setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=detachonly tick
  if [[ "$(jl .result)" == failed && "$(jl .detail)" == no-commits ]] &&
    ! git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null; then
    ok "коміт лише на відокремленому HEAD → failed no-commits, нічого не запушено"
  else
    bad "коміт на відокремленому HEAD: $(last)"
  fi
  teardown
  # 19j. Скрипта backstop немає (роль не доставила) → fail closed, з поясненням.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(with_oracle a 'grep -q MARKER result.txt')"
  A8_FORBIDDEN_CHECK="$ROOT/немає.sh" AGENT_MODE=work tick
  if [[ "$(jl .result)" == failed && "$(jl .detail)" == "forbidden-paths: перевірку не виконано"* ]] &&
    ! git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null; then
    ok "скрипта backstop немає → failed «перевірку не виконано», нічого не запушено"
  else
    bad "backstop без скрипта: $(last)"
  fi
  teardown
  # 19g. Оракул виконує код агента й може зсунути гілку ПІСЛЯ перевірки.
  # Пушиться рівно той SHA, що пройшов backstop.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(with_oracle a 'grep -q MARKER result.txt && mkdir -p infra && echo x >infra/x && git add infra/x && git -c user.email=o@o -c user.name=o commit -q -m sneaky')"
  AGENT_MODE=work tick
  if [[ "$(jl .result)" == ok ]] && git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null &&
    [[ -z "$(git -C "$ROOT/origin.git" ls-tree -r --name-only ai/a -- infra)" ]]; then
    ok "оракул зсунув гілку після backstop → запушено перевірений SHA, без infra/"
  else
    bad "зсув гілки після backstop: $(last); infra на origin: $(git -C "$ROOT/origin.git" ls-tree -r --name-only ai/a -- infra 2>&1)"
  fi
  teardown

  # ─── 20. Kill switch посеред задачі ──────────────────────────────────────
  # Зупинка — рішення людини: ні запису падіння, ні +1 до «трьох поспіль».
  # Без комітів задача повертається в чергу, з комітами — лишається у failed/.
  no_failures() { ! grep -q failed "$LOGS/last-results" 2>/dev/null; }
  requeued() { # requeued <опис>
    if [[ "$(jl .result)" == stopped && "$(jl .detail)" == "kill switch "* && -e "$QD/001-a.json" ]] && no_failures &&
      ! git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/a >/dev/null && [[ ! -e "$ROOT/wt/a" ]]; then
      ok "$1 → stopped, задача в черзі, падінь 0, порожні гілку й worktree прибрано"
    else
      bad "$1: $(last); last-results: $(cat "$LOGS/last-results" 2>/dev/null)"
    fi
  }
  kept() { # kept <опис> — з комітами: failed/ з позначкою, гілка на місці, падінь 0
    if [[ "$(jl .result)" == stopped && "$(jl .detail)" == *"гілка має коміти"* && -e "$QD/failed/001-a.json" ]] &&
      no_failures && git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/a >/dev/null; then
      ok "$1 → stopped, задача у failed/ з позначкою, гілка з комітами на місці, падінь 0"
    else
      bad "$1: $(last); last-results: $(cat "$LOGS/last-results" 2>/dev/null)"
    fi
  }

  # 20a–c. STOP на залежностях і хуку: наступний старт контейнера отримує 10.
  # Агент не запускався — денний ліміт не витрачено; назва етапу — чесна.
  for case in "pnpm:під час залежностей" "uvsync:під час перевірки хука" "hook:перед агентом"; do
    stage="${case%%:*}" want="kill switch ${case#*:}"
    setup
    enqueue 001-a "$(valid a)"
    STOP_DURING="$stage" tick
    requeued "STOP під час $stage"
    grep -q 'run-agent claude' "$LOGS/runner-calls" 2>/dev/null && bad "STOP під час $stage: агента все одно запущено" ||
      ok "STOP під час $stage: агента не запущено"
    [[ "$(jl .detail)" == "$want" && ! -s "$LOGS/counter-$(date -u +%Y-%m-%d)" ]] &&
      ok "STOP під час $stage: деталь «$want», денний ліміт не витрачено" ||
      bad "STOP під час $stage: деталь «$(jl .detail)», лічильник «$(cat "$LOGS/counter-$(date -u +%Y-%m-%d)" 2>/dev/null)»"
    teardown
  done

  # 20d. Код 10 на залежностях, а STOP уже прибрали: це однаково обгортка.
  setup
  enqueue 001-a "$(valid a)"
  DEPS_RC=10 tick
  requeued "код 10 на залежностях без STOP"
  [[ ! -s "$LOGS/counter-$(date -u +%Y-%m-%d)" ]] && ok "код 10 на залежностях: денний ліміт не витрачено" ||
    bad "код 10 на залежностях: лічильник $(cat "$LOGS/counter-$(date -u +%Y-%m-%d)")"
  teardown

  # 20e. STOP посеред довгої сесії агента з комітами: спостерігач помічає його
  # за секунди й зупиняє саме контейнер агента, а не чекає A8_TASK_TIMEOUT (20 с).
  setup
  enqueue 001-a "$(valid a)"
  t0="$(date +%s)"
  AGENT_MODE=sleepstop tick
  dt=$(($(date +%s) - t0))
  kept "STOP посеред сесії агента (коміти є)"
  ev="$(grep '"event":"kill_switch"' "$LOGS/runs.log" | head -1)"
  [[ "$(jq -r .detail <<<"$ev")" == *"під час агента"*"a8-a" ]] && grep -qx 'docker kill a8-a' "$LOGS/docker-calls" &&
    ok "спостерігач: подія kill_switch «STOP помічено під час агента», docker kill a8-a" ||
    bad "спостерігач агента: подія «$ev»; docker: $(cat "$LOGS/docker-calls" 2>/dev/null)"
  ((dt < 10)) && ok "зупинка за ${dt} с, а не за A8_TASK_TIMEOUT" || bad "зупинка за ${dt} с — спостерігач не спрацював"
  (($(tick_procs) == 0)) && ok "після зупинки жодного процесу тіку (спостерігача) не лишилось" ||
    bad "після зупинки лишились процеси тіку: $(tick_procs)"
  teardown

  # 20f. Те саме без комітів → у чергу.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=sleepstop0 tick
  requeued "STOP посеред сесії агента (комітів немає)"
  teardown

  # 20g. 137 без STOP і без мітки — OOM чи чуже вбивство: падіння, як і було.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=oom tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == "rc=137" && "$(tail -n 1 "$LOGS/last-results" 2>/dev/null)" == failed ]] &&
    ok "137 без STOP → failed rc=137, падіння зараховано" || bad "137 без STOP: $(last)"
  teardown

  # 20h. Спостерігач зупинив контейнер, а людина встигла прибрати STOP: мітка
  # лишається, це зупинка. І мітка не переживає задачу: повернута в чергу, вона
  # наступним тіком виконується, а не «зупиняється» вдруге.
  setup
  enqueue 001-a "$(valid a)"
  DOCKER_RM_STOP=1 AGENT_MODE=sleepstop0 tick
  [[ ! -e "$ROOT/STOP" ]] && requeued "спостерігач зупинив, STOP уже прибрано (лише мітка)" ||
    bad "20h: STOP не прибрано заглушкою — сценарій нічого не перевіряє"
  tick
  [[ "$(jl .result)" == no-credential && "$(jl .task)" == a ]] &&
    ok "повернута задача наступним тіком виконується — мітку попередньої спроби скинуто" || bad "мітка пережила задачу: $(last)"
  teardown

  # 20i. STOP посеред оракула → спостерігач зупиняє контейнер ОРАКУЛА.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(with_oracle a "grep -q MARKER result.txt && touch '$ROOT/STOP' && sleep $HANG_S")"
  t0="$(date +%s)"
  AGENT_MODE=work tick
  dt=$(($(date +%s) - t0))
  kept "STOP посеред оракула"
  [[ "$(jl .detail)" == *"під час оракула"* ]] && grep -qx 'docker kill a8-a-oracle' "$LOGS/docker-calls" && ((dt < 10)) &&
    ok "спостерігач оракула: docker kill a8-a-oracle за ${dt} с" ||
    bad "спостерігач оракула: $(last); ${dt} с; docker: $(cat "$LOGS/docker-calls" 2>/dev/null)"
  git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null &&
    bad "STOP посеред оракула: гілку все одно запушено" || ok "STOP посеред оракула: на origin нічого"
  teardown

  # 20j. Оракул зелений, STOP з'явився одразу після — перед push. Push — єдиний
  # крок назовні; гілка лишається локально.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(with_oracle a "grep -q MARKER result.txt && touch '$ROOT/STOP'")"
  AGENT_MODE=work tick
  kept "STOP перед push"
  [[ "$(jl .detail)" == *"перед push"* && "$(jl .oracle_rc)" == 0 ]] &&
    ! git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null &&
    ok "STOP перед push: оракул зелений, на origin нічого, деталь «перед push»" || bad "STOP перед push: $(last)"
  teardown

  # 20n. STOP посеред сесії, але контейнер агента не зник (docker kill не вбив):
  # release_or_keep (спільна точка для stop_task/auth_stop/stopped) НЕ кличе git
  # на хості, доки живий контейнер міг би підмінити .git чи $wt (#291, рецензія
  # #290 коло 3 п.2). Fail closed: STOP уже є (створив агент), гілку й worktree
  # лишаємо недоторканими, деталь каже «контейнер не зник», на origin нічого.
  setup
  enqueue 001-a "$(valid a)"
  A8_KILL_WAIT_TRIES=2 A8_KILL_WAIT_S=0 KILL_NEVER=1 AGENT_MODE=stopexit tick
  [[ "$(jl .result)" == stopped && "$(jl .detail)" == *"контейнер a8-a не зник"* &&
    "$(jl .detail)" == *"не повертаю в чергу"* && -e "$QD/failed/001-a.json" ]] && no_failures &&
    git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/a >/dev/null && [[ -d "$ROOT/wt/a" ]] &&
    ! git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null &&
    ok "20n: контейнер не зник на шляху зупинки → release_or_keep не чіпає git, гілку й worktree лишено, нічого не запушено" ||
    bad "20n stuck-on-stop: $(last); failed/: $(ls "$QD/failed" 2>/dev/null); wt: $([[ -d "$ROOT/wt/a" ]] && echo є || echo нема)"
  teardown

  # 20l. 401 разом зі STOP: причина 401 важливіша — auth_stop, і файл STOP
  # містить «claude setup-token», а не порожній рядок людини.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=authstop tick
  [[ "$(jl .result)" == auth_stop ]] && grep -q 'setup-token' "$ROOT/STOP" &&
    ok "401 і STOP одночасно → auth_stop, у STOP — причина 401" || bad "401 і STOP: $(last); STOP: $(cat "$ROOT/STOP" 2>/dev/null)"
  teardown

  # 20m. Перший docker kill б'є в порожнечу (контейнера ще немає): спостерігач
  # не здається, а повторює kill наступного інтервалу.
  setup
  enqueue 001-a "$(valid a)"
  t0="$(date +%s)"
  DOCKER_KILL_FAIL_ONCE=1 AGENT_MODE=sleepstop tick
  dt=$(($(date +%s) - t0))
  kills="$(grep -cx 'docker kill a8-a' "$LOGS/docker-calls" 2>/dev/null)"
  [[ "$(jl .result)" == stopped ]] && ((dt < 10 && kills >= 2)) &&
    ok "перший kill не влучив → спостерігач повторив (${kills} спроби), зупинка за ${dt} с" ||
    bad "повтор kill: $(last); спроб ${kills:-0}; ${dt} с"
  teardown

  # 20k. Спостерігач не переживає тік: ні звичайну задачу, ні TERM (systemd
  # stop), ні KILL — тоді trap не спрацьовує, і спостерігач виходить сам.
  WATCH_S=3 setup
  enqueue 001-a "$(valid a)"
  tick
  (($(tick_procs) == 0)) && ok "після звичайної задачі жодного процесу тіку не лишилось" ||
    bad "після звичайної задачі лишились процеси тіку: $(tick_procs)"
  teardown
  # Сигнал — лише коли спостерігач точно живий (мітка заглушки агента), а не
  # через фіксований sleep: під навантаженням (мутанти йдуть паралельно) тік за
  # 2 с міг не дійти до watch_start — тоді спостерігача, який мав би лишитись,
  # ще не було, і мутанти «trap EXIT прибрано» / «спостерігач не бачить, що тіку
  # вже немає» виживали випадково (#243, 15.10 — червоний main).
  #   TERM: інтервал 30 с — без trap спостерігач гарантовано ще живий у мить
  #   перевірки; з trap його прибирають одразу.
  #   KILL: інтервал 1 с — спостерігач мусить зникнути сам; чекаємо до 10 с
  #   з опитуванням (мутант «while :» не зникне ніколи).
  for sig in TERM KILL; do
    if [[ "$sig" == TERM ]]; then WATCH_S=30 setup; else WATCH_S=1 setup; fi
    enqueue 001-a "$(valid a)"
    AGENT_MODE=hang bash "$BIN/a8-tick" >>"$LOGS/tick.out" 2>&1 &
    tp=$!
    for _ in $(seq 1 300); do
      [[ -e "$ROOT/agent-started" ]] && break
      kill -0 "$tp" 2>/dev/null || break # тік помер до агента — не чекати 30 с
      sleep 0.1
    done
    if [[ ! -e "$ROOT/agent-started" ]]; then
      bad "тік не дійшов до агента (помер раніше або 30 с минуло) — сценарій $sig не перевірено"
      kill -9 "$tp" 2>/dev/null
      wait "$tp" 2>/dev/null
      teardown
      continue
    fi
    kill -"$sig" "$tp" 2>/dev/null
    wait "$tp" 2>/dev/null
    if [[ "$sig" == KILL ]]; then
      for _ in $(seq 1 100); do (($(tick_procs) == 0)) && break; sleep 0.1; done
    fi
    (($(tick_procs) == 0)) && ok "тік отримав $sig посеред агента → спостерігача не лишилось" ||
      bad "тік отримав $sig → лишились процеси тіку: $(tick_procs)"
    teardown
  done

  # 21. Образу агента немає (issue #117: 2026-10-11 docker-prune видалив його, і
  # три задачі поспіль стали failed — пауза черги). Тепер задачу не беруть: вона
  # лишається в черзі, у журналі env_broken image_missing, а лічильник падінь і
  # денний ліміт не ростуть. Тіки без образу нижче порогу (3) — не пауза: щойно
  # образ є, та сама задача виконується наступним тіком.
  setup
  enqueue 001-a "$(valid a)"
  for _ in 1 2; do IMAGE_MISSING=1 tick; done
  [[ ! -e "$ROOT/STOP" ]] && ok "два тіки без образу (нижче порогу) → STOP не поставлено" ||
    bad "STOP нижче порогу: $(cat "$ROOT/STOP")"
  [[ "$(jl .event)" == env_broken && "$(jl .detail)" == "image_missing: hart-agent:test"* ]] &&
    ok "образу немає → event env_broken, detail «image_missing: <образ>»" || bad "image_missing: $(last)"
  [[ -e "$QD/001-a.json" && -z "$(find "$QD/running" "$QD/failed" "$QD/done" -name '*.json')" ]] &&
    ok "образу немає → задача лишається в черзі (не running/, не failed/)" ||
    bad "image_missing: задача не в черзі: $(find "$QD" -name '*.json')"
  [[ ! -s "$LOGS/runner-calls" ]] && ok "образу немає → обгортку не запущено жодного разу" ||
    bad "image_missing: обгортку запущено: $(cat "$LOGS/runner-calls")"
  cnt="$(cat "$LOGS/counter-$(date -u +%Y-%m-%d)" 2>/dev/null || echo 0)"
  ! grep -q failed "$LOGS/last-results" 2>/dev/null && [[ "${cnt:-0}" == 0 ]] &&
    ok "тіки без образу → лічильник failed і денний ліміт не зросли" ||
    bad "image_missing: last-results «$(cat "$LOGS/last-results" 2>/dev/null)», лічильник «$cnt»"
  [[ "$(grep -c '"event":"env_broken"' "$LOGS/runs.log")" == 2 ]] &&
    ok "кожен тік без образу пише env_broken (2 з 2)" || bad "env_broken: $(cat "$LOGS/runs.log")"
  grep -qx 'docker image inspect hart-agent:test' "$LOGS/docker-calls" 2>/dev/null &&
    ok "перевіряється образ із конфігу (A8_CONTAINER_IMAGE)" ||
    bad "перевірка образу: $(cat "$LOGS/docker-calls" 2>/dev/null)"
  tick
  [[ "$(jl .task)" == a && "$(jl .result)" == no-credential && -e "$QD/done/001-a.json" ]] &&
    ok "образ з'явився → та сама задача виконується наступним тіком (паузи немає)" || bad "після образу: $(last)"
  [[ ! -e "$LOGS/env-broken-streak" ]] && ok "тік з образом скинув серію env_broken" ||
    bad "серію не скинуто: $(cat "$LOGS/env-broken-streak")"
  teardown

  # 21b. Сигнал людині: подія в журналі нікого не кличе (рецензія Flash, PR #232).
  # На A8_CONSECUTIVE_FAILURE_LIMIT-му тіку поспіль без образу тік пише kill
  # switch із причиною і ліками; далі черга стоїть як при 401, задача — в черзі.
  setup
  enqueue 001-a "$(valid a)"
  for _ in 1 2 3; do IMAGE_MISSING=1 tick; done
  [[ -e "$ROOT/STOP" ]] && grep -q 'hart-agent:test' "$ROOT/STOP" && grep -q 'ansible-playbook' "$ROOT/STOP" &&
    ok "третій тік поспіль без образу → STOP з образом і ліками" || bad "STOP після 3: $(cat "$ROOT/STOP" 2>/dev/null || echo немає)"
  IMAGE_MISSING=1 tick
  [[ "$(jl .event)" == kill_switch && -e "$QD/001-a.json" ]] &&
    ok "після STOP тік зупиняється запобіжником, задача ціла в черзі" || bad "після STOP: $(last)"
  ! grep -q failed "$LOGS/last-results" 2>/dev/null && ok "STOP за образом — не падіння (last-results без failed)" ||
    bad "last-results: $(cat "$LOGS/last-results")"
  teardown

  # 21c. Серію рахуємо ПОСПІЛЬ: тік з образом між збоями її скидає, тож два
  # окремі збої docker (рестарт) STOP не ставлять.
  setup
  enqueue 001-a "$(valid a)"
  for _ in 1 2; do IMAGE_MISSING=1 tick; done
  tick
  enqueue 002-b "$(valid b)"
  for _ in 1 2; do IMAGE_MISSING=1 tick; done
  [[ ! -e "$ROOT/STOP" && "$(cat "$LOGS/env-broken-streak" 2>/dev/null)" == 2 ]] &&
    ok "2 збої + тік з образом + 2 збої → серія 2, STOP немає" ||
    bad "серія не поспіль: STOP=$([[ -e "$ROOT/STOP" ]] && echo є || echo немає), серія=$(cat "$LOGS/env-broken-streak" 2>/dev/null)"
  teardown

  # 21d. Серію скидає будь-який тік, що бачить образ, — і з порожньою чергою, і
  # під STOP (контрприклад 3.1, PR #232). Інакше стара серія переживала ліки, і
  # перший разовий збій docker одразу ставив STOP.
  setup
  echo 2 >"$LOGS/env-broken-streak"
  tick
  [[ ! -e "$LOGS/env-broken-streak" ]] && ok "порожня черга, образ є → стару серію скинуто" ||
    bad "серія при порожній черзі: $(cat "$LOGS/env-broken-streak")"
  echo 2 >"$LOGS/env-broken-streak"
  touch "$ROOT/STOP"
  enqueue 001-a "$(valid a)"
  tick
  [[ ! -e "$LOGS/env-broken-streak" && "$(jl .event)" == kill_switch ]] &&
    ok "під STOP, образ є → серію скинуто (до запобіжників)" || bad "серія під STOP: $(cat "$LOGS/env-broken-streak" 2>/dev/null); $(last)"
  rm -f "$ROOT/STOP"
  IMAGE_MISSING=1 tick
  [[ ! -e "$ROOT/STOP" && "$(cat "$LOGS/env-broken-streak")" == 1 ]] &&
    ok "після скидання разовий збій → серія 1, STOP немає" || bad "після скидання: серія $(cat "$LOGS/env-broken-streak" 2>/dev/null)"
  teardown

  # 21e. docker не відповідає — STOP не бреше, що образу немає (контрприклад 2.3).
  setup
  enqueue 001-a "$(valid a)"
  for _ in 1 2 3; do DOCKER_DOWN=1 tick; done
  [[ "$(jl .detail)" == "docker_unavailable: hart-agent:test — failed to connect to the docker API"* ]] &&
    ok "docker не відповідає → env_broken docker_unavailable з першим рядком stderr" || bad "docker_unavailable: $(last)"
  stop_txt="$(cat "$ROOT/STOP" 2>/dev/null)"
  [[ "$stop_txt" == *"failed to connect to the docker API"* && "$stop_txt" == *"systemctl status docker"* && "$stop_txt" != *"Образу агента"* ]] &&
    ok "STOP: справжня причина й ліки docker, без «образу немає»" || bad "STOP docker_unavailable: ${stop_txt:-немає}"
  teardown

  # 21f. inspect висить — тік не тримає flock безкінечно, це теж збій середовища
  # (контрприклад 2.2).
  setup
  enqueue 001-a "$(valid a)"
  t0="$(date +%s)"
  IMAGE_HANG=1 A8_INSPECT_TIMEOUT_S=1 tick
  dt=$(($(date +%s) - t0))
  [[ "$(jl .detail)" == "docker_unavailable:"*"не відповів за 1 с"* && "$(cat "$LOGS/env-broken-streak")" == 1 ]] && ((dt < 10)) &&
    ok "завислий inspect → таймаут за ${dt} с, env_broken, серія 1" || bad "завислий inspect: ${dt} с; $(last)"
  # -x: точний збіг усього рядка — без нього «sleep 30.1234» збігався б як
  # підрядок із «sleep 30.12345» паралельного прогону (рецензія Flash #259).
  pkill -x -f "sleep $HANG_S" 2>/dev/null
  teardown

  # 21g. Серію не записати (повний диск) — вести лічбу нічим, тож STOP одразу,
  # а не серія, що застрягла на 1 (контрприклад 3.3).
  setup
  enqueue 001-a "$(valid a)"
  mkdir "$LOGS/env-broken-streak.tmp"
  IMAGE_MISSING=1 tick
  [[ -e "$ROOT/STOP" ]] && ok "серію не записати → STOP з першого збою" || bad "збій запису серії: STOP немає"
  teardown

  # 21h. Людина створила STOP із власною причиною, поки тік питав docker (після
  # запобіжників): тік не затирає її своїм текстом (noclobber, контрприклад 2.5).
  setup
  enqueue 001-a "$(valid a)"
  echo 2 >"$LOGS/env-broken-streak"
  STOP_DURING=inspect IMAGE_MISSING=1 tick
  [[ "$(cat "$ROOT/STOP" 2>/dev/null)" == "причина людини" && "$(jl .event)" == env_broken ]] &&
    ok "STOP людини під час inspect не затерто" || bad "STOP затерто: $(cat "$ROOT/STOP" 2>/dev/null)"
  teardown

  # 22a. Невідкладна (urgent/, a8-queue enqueue --urgent) береться ПЕРШОЮ, навіть
  # коли в плановому потоці є старіша задача (рішення yurii 2026-10-19, #262).
  setup
  enqueue 001-a "$(valid a)"
  mkdir -p "$QD/urgent"
  valid u >"$QD/urgent/urgent-20261020T000000Z-u.json"
  tick
  [[ "$(jl .task)" == u && -e "$QD/001-a.json" && -e "$QD/done/urgent-20261020T000000Z-u.json" ]] &&
    ok "urgent/ береться першою, планова 001-a чекає" || bad "urgent першою: $(last); $(find "$QD" -name '*.json')"
  teardown

  # 22b. Плановий потік на паузі (a8-queue pause): планову не беремо, невідкладну —
  # так. Тік на паузі мовчить: подія щотіку витісняла б записи прогонів (#231).
  setup
  enqueue 001-a "$(valid a)"
  date -u +%FT%TZ >"$LOGS/planned-paused"
  tick
  [[ -e "$QD/001-a.json" && ! -s "$LOGS/runs.log" && ! -e "$LOGS/runner-calls" ]] &&
    ! grep -q 'image inspect' "$LOGS/docker-calls" 2>/dev/null &&
    ok "плановий потік на паузі → планову не взято, docker і обгортку не чіпали, runs.log порожній" ||
    bad "пауза планового: $(cat "$LOGS/runs.log" 2>/dev/null); $(find "$QD" -name '*.json')"
  mkdir -p "$QD/urgent"
  valid u >"$QD/urgent/urgent-20261020T000000Z-u.json"
  tick
  [[ "$(jl .task)" == u && "$(jl .result)" == no-credential && -e "$QD/001-a.json" ]] &&
    ok "на паузі планового потоку невідкладна виконується, планова чекає" || bad "urgent на паузі: $(last)"
  rm -f "$LOGS/planned-paused"
  tick
  [[ "$(jl .task)" == a ]] && ok "після resume планова виконується" || bad "після resume: $(last)"
  teardown

  # 22c. Невідкладну, яку не виконали (STOP на залежностях), тік повертає в urgent/,
  # а не в плановий потік — інакше вона стала б у хвіст і на паузі не взялась би.
  setup
  mkdir -p "$QD/urgent"
  valid u >"$QD/urgent/urgent-20261020T000000Z-u.json"
  STOP_DURING=pnpm tick
  [[ "$(jl .result)" == stopped && -e "$QD/urgent/urgent-20261020T000000Z-u.json" && -z "$(find "$QD" -maxdepth 1 -name '*.json')" ]] &&
    ok "зупинена невідкладна повертається в urgent/" || bad "повернення urgent: $(last); $(find "$QD" -name '*.json')"
  teardown

  # 22e. Тік бере задачу (і переносить її далі) лише під queue.lock — тим самим, під
  # яким a8-queue enqueue перевіряє теки (контрприклад 3, PR #272).
  setup
  enqueue 001-a "$(valid a)"
  : >"$LOGS/queue.lock"
  flock "$LOGS/queue.lock" sleep 3 &
  qholder=$!
  sleep 0.5
  tick &
  tpid=$!
  sleep 1.5
  early=1
  [[ -e "$QD/001-a.json" ]] && early=0
  wait "$tpid"
  wait "$qholder"
  [[ "$early" == 0 && "$(jl .task)" == a ]] && ok "тік чекає queue.lock і лише тоді бере задачу" ||
    bad "тік без queue.lock: early=$early $(last)"
  teardown

  # 22f. Відхилений запис іде в rejected/ теж лише під queue.lock.
  setup
  echo '{"id":"bad"}' >"$QD/001-bad.json"
  : >"$LOGS/queue.lock"
  flock "$LOGS/queue.lock" sleep 3 &
  qholder=$!
  sleep 0.5
  tick &
  tpid=$!
  sleep 1.5
  early=1
  [[ -e "$QD/001-bad.json" ]] && early=0
  wait "$tpid"
  wait "$qholder"
  [[ "$early" == 0 && -e "$QD/rejected/001-bad.json" ]] && ok "відхилений запис переноситься в rejected/ лише під queue.lock" ||
    bad "rejected без queue.lock: early=$early $(find "$QD" -name '*.json')"
  teardown

  # 22g/22h. Між вибором кандидата і взяттям (проба образу) плановий потік
  # поставили на паузу чи з'явилась невідкладна — планову не беремо, наступний тік
  # вибирає заново (контрприклад Argon 5б, PR #272).
  setup
  enqueue 001-a "$(valid a)"
  DURING_INSPECT_CMD="date -u +%FT%TZ >'$LOGS/planned-paused'" tick
  [[ -e "$QD/001-a.json" && ! -s "$LOGS/runs.log" && ! -e "$LOGS/runner-calls" ]] &&
    ok "пауза з'явилась перед взяттям → планову не взято, обгортку не запущено" ||
    bad "пауза перед взяттям: $(cat "$LOGS/runs.log" 2>/dev/null); $(find "$QD" -name '*.json')"
  rm -f "$LOGS/planned-paused"
  tick
  [[ "$(jl .task)" == a ]] && ok "після resume планова виконується" || bad "після resume (22g): $(last)"
  teardown
  setup
  enqueue 001-a "$(valid a)"
  mkdir -p "$QD/urgent"
  valid u >"$ROOT/u.json"
  DURING_INSPECT_CMD="cp '$ROOT/u.json' '$QD/urgent/urgent-20261021T000000Z-u.json'" tick
  [[ -e "$QD/001-a.json" && -e "$QD/urgent/urgent-20261021T000000Z-u.json" && ! -s "$LOGS/runs.log" ]] &&
    ok "невідкладна з'явилась перед взяттям → планову не взято" ||
    bad "urgent перед взяттям: $(cat "$LOGS/runs.log" 2>/dev/null); $(find "$QD" -name '*.json')"
  tick
  [[ "$(jl .task)" == u && -e "$QD/001-a.json" ]] && ok "наступний тік бере невідкладну, планова чекає" || bad "наступний тік (22h): $(last)"
  teardown

  # 22d. Порядок черги не залежить від локалі машини (рецензія Flash, PR #272). До
  # LC_ALL=C тік сортував у локалі A8: у en_US.UTF-8 `-` і `_` при порівнянні
  # пропускаються, і «найстаріша» за назвою задача могла йти не першою.
  if loc="$(collating_locale)"; then
    setup
    enqueue 001-z "$(valid z)"
    enqueue 001_a "$(valid a)"
    LC_ALL="$loc" tick
    [[ "$(jl .task)" == z ]] && ok "у локалі $loc тік бере 001-z.json перед 001_a.json — порядок C" ||
      bad "порядок за локаллю $loc: $(last)"
    teardown
  else
    say "⚠ 22d НЕ ПЕРЕВІРЕНО: у системі немає локалі, де 001_a сортується раніше за 001-z (locale -a)"
  fi

  # ─── 23. Контейнер-шкідник (#276) ─────────────────────────────────────────
  # Агент задачі a, крім роботи, підкладає в .git головного клону те, що git ТІКУ
  # на хості виконав би (хук, ключ конфігу, чужий commondir) або чим підмінив би
  # дані (gitdir worktree, неоднозначне origin/main). Задача b — чиста, і тік
  # бере її ДРУГИМ: fetch і worktree add в одному тіку йдуть до контейнера, тож
  # post-checkout і fsmonitor спрацювали б лише на наступному (контрприклад 4).
  # Кожен прийом — окремий сценарій: інакше перевірка commondir закрила б усі
  # прийоми разом, і мутанти ключів hgit вижили б.
  pwned() { find "$ROOT/pwn" -type f -printf '%f ' 2>/dev/null; }
  on_origin() { git -C "$ROOT/origin.git" rev-parse -q --verify "refs/heads/ai/$1" >/dev/null; }
  two_ticks() { # two_ticks <режим агента задачі a>
    PUSH_KIND=token_file setup
    enqueue 001-a "$(valid a)"
    enqueue 002-b "$(valid b)"
    AGENT_MODE="$1" tick
    r1="$(last)"
    AGENT_MODE=commit tick
  }

  # 23a. Хуки post-checkout і pre-push у .git/hooks.
  two_ticks evil-hooks
  [[ -z "$(pwned)" && "$(jq -r .detail <<<"$r1")" == pushed && "$(jl .detail)" == pushed ]] && on_origin a && on_origin b &&
    ok "23a: підкладені post-checkout і pre-push не виконались, обидві задачі запушено" ||
    bad "23a хуки: маркери [$(pwned)]; $r1; $(last)"
  teardown

  # 23b. core.fsmonitor і core.sshCommand у .git/config (fetch і worktree add
  # запис у .git/config (fsmonitor, sshCommand) переписує файл із новим inode,
  # тож знімок identity ловить задачу a і ставить STOP черги (рецензія #290
  # коло 2) — задача b не стартує. На A8 config :ro, тож такий запис неможливий
  # узагалі; самі ключі (core.fsmonitor=false, core.sshCommand) тримає статична
  # перевірка check-ansible-a8.
  two_ticks evil-config
  if [[ -z "$(pwned)" && "$(jq -r .result <<<"$r1")" == failed &&
    "$(jq -r .detail <<<"$r1")" == *"змінили identity"* && -s "$ROOT/STOP" &&
    "$(jl .event)" == kill_switch && -e "$QD/002-b.json" ]] && ! on_origin a; then
    ok "23b: запис у config → задачу a спинив знімок + STOP, задача b не стартує, нічого не виконано"
  else
    bad "23b конфіг: маркери [$(pwned)]; STOP=[$(cat "$ROOT/STOP" 2>/dev/null)]; r1=$r1; last=$(last)"
  fi
  teardown

  # 23c. remote.origin.uploadpack і receivepack у .git/config — так само: `git
  # config` міняє inside config, знімок ловить задачу a і ставить STOP. Піни
  # --upload-pack/--receive-pack тримає статична перевірка (на A8 config :ro).
  two_ticks evil-pack
  if [[ -z "$(pwned)" && "$(jq -r .result <<<"$r1")" == failed &&
    "$(jq -r .detail <<<"$r1")" == *"змінили identity"* && -s "$ROOT/STOP" &&
    "$(jl .event)" == kill_switch ]] && ! on_origin a; then
    ok "23c: запис uploadpack/receivepack у config → знімок + STOP, нічого не виконано й не запушено"
  else
    bad "23c pack: маркери [$(pwned)]; STOP=[$(cat "$ROOT/STOP" 2>/dev/null)]; r1=$r1; last=$(last)"
  fi
  teardown

  # 23d. .git/commondir на чужий .git — fail closed з поясненням, і наступна
  # задача теж, доки людина не прибере.
  two_ticks evil-commondir
  [[ -z "$(pwned)" && "$(jq -r .result <<<"$r1")" == failed && "$(jq -r .detail <<<"$r1")" == *"небезпечний .git: .git/commondir"* &&
    "$(jl .result)" == failed && "$(jl .detail)" == *"небезпечний .git: .git/commondir"* && -e "$QD/failed/001-a.json" ]] && ! on_origin a &&
    ! on_origin b && ok "23d: commondir → обидві задачі failed «небезпечний .git: .git/commondir…», нічого не виконано й не запушено" ||
    bad "23d commondir: маркери [$(pwned)]; $r1; $(last)"
  teardown

  # 23e. .git — симлінк на чужий .git.
  two_ticks evil-symlink
  [[ -z "$(pwned)" && "$(jq -r .detail <<<"$r1")" == *"небезпечний .git: .git — не тека"* &&
    "$(jl .detail)" == *"небезпечний .git: .git — не тека"* ]] && ! on_origin a &&
    ok "23e: .git-симлінк → failed з поясненням, нічого не виконано" || bad "23e симлінк: маркери [$(pwned)]; $r1; $(last)"
  teardown

  # 23f–23h. alternates, grafts, shallow — підміна історії й об'єктів: fail closed.
  for m in alternates grafts shallow; do
    two_ticks "evil-$m"
    [[ "$(jq -r .result <<<"$r1")" == failed && "$(jq -r .detail <<<"$r1")" == *"небезпечний .git: .git/"*"$m"* ]] && ! on_origin a &&
      ok "23: $m → failed «небезпечний .git: …$m…», нічого не запушено" || bad "23 $m: $r1"
    teardown
  done

  # 23i. "$wt/.git" на власний gitdir, у якому під SHA забороненого коміту —
  # чистий: diff у worktree не побачив би infra/x, push із клону віддав би його.
  two_ticks evil-wtdiff
  [[ -z "$(pwned)" && "$(jq -r .detail <<<"$r1")" == forbidden-paths:*infra/x* ]] && ! on_origin a && on_origin b &&
    ok "23i: підмінений gitdir worktree не ховає заборонений файл від backstop'а" ||
    bad "23i wt diff: маркери [$(pwned)]; $r1; $(last)"
  teardown

  # 23j. Той самий підмінений gitdir з pre-push і receivepack — push іде з клону.
  two_ticks evil-wtpush
  [[ -z "$(pwned)" && "$(jq -r .detail <<<"$r1")" == pushed ]] && on_origin a &&
    ok "23j: push не з worktree — pre-push і receivepack підміненого gitdir не виконались" ||
    bad "23j wt push: маркери [$(pwned)]; $r1"
  teardown

  # 23k. refs/tags/origin/main і refs/heads/origin/main на коміті з infra/x:
  # чиста задача b стоїть на справжньому origin/main і пушиться без infra/x.
  two_ticks evil-tag
  [[ "$(jl .detail)" == pushed ]] && on_origin b &&
    ! git -C "$ROOT/origin.git" cat-file -e refs/heads/ai/b:infra/x 2>/dev/null &&
    ok "23k: неоднозначне origin/main — задача b на справжній базі, infra/x не запушено" || bad "23k тег: $(last)"
  teardown

  # 23l. origin/main пересунуто на гілку з роботою + 401: гілку не стерто.
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=evil-moveorigin401 tick
  [[ "$(jl .result)" == auth_stop && "$(jl .detail)" == *"гілка має коміти"* && -e "$QD/failed/001-a.json" && -d "$ROOT/wt/a" ]] &&
    git -C "$ROOT/repo" rev-parse -q --verify refs/heads/ai/a >/dev/null &&
    ok "23l: коміти рахуються від бази тіку — гілку з роботою не стерто, задача у failed/" || bad "23l origin/main: $(last)"
  teardown

  # 23m. Гілки вже немає, rev-list падає: це не «0 комітів».
  setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=evil-delbranch tick
  [[ "$(jl .result)" == stopped && "$(jl .detail)" == *"не вдалось порахувати коміти"* && -e "$QD/failed/001-a.json" && -d "$ROOT/wt/a" ]] &&
    ok "23m: помилка rev-list → worktree лишився, задача у failed/ з поясненням" || bad "23m rev-list: $(last)"
  teardown

  # 23n. Підміна всієї .git новою текою (mv .git .git-old + свій .git з фільтром):
  # знімок identity ловить зміну dev:inode/хешу на першому тіку → fail closed +
  # STOP усієї черги (рецензія #290 коло 2). Тому наступний тік задачу b НЕ бере,
  # і smudge з підміненої .git не виконується. У тесті монтувань немає, тож
  # rename проходить; на A8 його не дасть bind самої .git (шар 1, зонд V23c).
  two_ticks evil-mvgit
  if [[ -z "$(pwned)" && "$(jq -r .result <<<"$r1")" == failed &&
    "$(jq -r .detail <<<"$r1")" == *"змінили identity"* && -s "$ROOT/STOP" &&
    "$(jl .event)" == kill_switch && -e "$QD/002-b.json" ]] && ! on_origin a; then
    ok "23n: підміна .git → failed «змінили identity» + STOP; наступний тік не бере задачу, smudge не виконано"
  else
    bad "23n mvgit: маркери [$(pwned)]; STOP=[$(cat "$ROOT/STOP" 2>/dev/null)]; r1=$r1; last=$(last)"
  fi
  teardown

  # 23n2. Підміна .git із симлінком усередині (рецензія #315, Flash №2): identity
  # перевіряється ПЕРЕД симлінками — тож STOP черги, як у 23n, а не лише fail.
  two_ticks evil-mvgit-sym
  if [[ "$(jq -r .result <<<"$r1")" == failed && "$(jq -r .detail <<<"$r1")" == *"змінили identity"* && -s "$ROOT/STOP" &&
    "$(jl .event)" == kill_switch && -e "$QD/002-b.json" ]] && ! on_origin a; then
    ok "23n2: підміна .git із симлінком усередині → «змінили identity» + STOP, наступна задача не стартує"
  else
    bad "23n2 mvgit-sym: STOP=[$(cat "$ROOT/STOP" 2>/dev/null)]; r1=$r1; last=$(last)"
  fi
  teardown

  # 23o. .git/worktrees → симлінк на чужий gitdir (контрприклад Argon CX1):
  # git_unsafe_reason відкидає симлінк worktrees.
  two_ticks evil-wtsymlink
  [[ -z "$(pwned)" && "$(jq -r .detail <<<"$r1")" == *"worktrees — симлінк"* ]] && ! on_origin a &&
    ok "23o: .git/worktrees-симлінк → failed з поясненням, нічого не виконано" || bad "23o wtsymlink: маркери [$(pwned)]; $r1"
  teardown

  # 23t. Симлінк УСЕРЕДИНІ .git/worktrees/ (не сама тека) на чужу теку з канаркою
  # (#292, рецензія #290 коло 3 п.1). Відтворено на git 2.43: `git worktree
  # prune` (зокрема через gc --auto на fetch) іде за таким симлінком і стирає
  # ВМІСТ теки-цілі. git_unsafe_reason відкидає симлінк-запис до запуску git;
  # законний запис worktree (тека, яку створює `worktree add` тіку) не чіпає.
  two_ticks evil-wtentry
  [[ -z "$(pwned)" && "$(jq -r .detail <<<"$r1")" == *"worktrees/ містить симлінк"* && -f "$ROOT/victim/canary" ]] &&
    ! on_origin a &&
    ok "23t: симлінк у .git/worktrees/ → failed, prune не стер канарку, нічого не виконано" ||
    bad "23t wtentry: маркери [$(pwned)]; канарка $([[ -f "$ROOT/victim/canary" ]] && echo ціла || echo СТЕРТА); r1=$r1"
  teardown

  # 23u–23v. Симлінк у .git на last-results guard'а (#302 A): FETCH_HEAD і reflog
  # origin/main. Задача a — failed з поясненням ще до будь-якого git після
  # контейнера; задача b на наступному тіку — теж (fetch не стартує). last-results
  # не усічено й не дописано чужим рядком: у ньому лише справжні «failed» тіку.
  for m in fetchhead reflog; do
    PUSH_KIND=token_file setup
    printf 'ok\nok\n' >"$LOGS/last-results"
    enqueue 001-a "$(valid a)"
    enqueue 002-b "$(valid b)"
    AGENT_MODE="evil-$m" tick
    r1="$(last)"
    # origin/main іде вперед — тоді fetch наступного тіку справді пише і
    # FETCH_HEAD, і рядок reflog (без нового коміту reflog не пишеться).
    og="$ROOT/origin.git"
    nc="$(git --git-dir="$og" -c user.email=o@o -c user.name=o commit-tree "$(git --git-dir="$og" rev-parse 'main^{tree}')" -p main -m advance)"
    git --git-dir="$og" update-ref refs/heads/main "$nc"
    AGENT_MODE=commit tick
    lr="$(tr '\n' ' ' <"$LOGS/last-results" 2>/dev/null)"
    if [[ "$(jq -r .result <<<"$r1")" == failed && "$(jq -r .detail <<<"$r1")" == *"небезпечний .git: .git містить симлінк"* &&
      "$(jl .result)" == failed && "$(jl .detail)" == *"симлінк"* && "$lr" == "ok ok failed failed " ]] && ! on_origin a && ! on_origin b; then
      ok "23$([[ $m == fetchhead ]] && echo u || echo v): симлінк .git/$([[ $m == fetchhead ]] && echo FETCH_HEAD || echo logs/…/origin/main) → last-results → обидві задачі failed, last-results цілий"
    else
      bad "23 $m: r1=$r1; last=$(last); last-results=[$lr]"
    fi
    teardown
  done

  # 23p. Таймаут + контейнер не зупинився (docker kill не вбив): тік НЕ кличе git,
  # а робить fail closed зі STOP (рецензія #290, п.3). Інакше живий контейнер —
  # вікно гонки над .git між перевіркою hgit і самим git.
  TASK_TIMEOUT=1 setup
  enqueue 001-a "$(valid a)"
  A8_KILL_WAIT_TRIES=2 A8_KILL_WAIT_S=0 KILL_NEVER=1 AGENT_MODE=hang tick
  cnt="$(cat "$LOGS/counter-$(date -u +%Y-%m-%d)" 2>/dev/null)"
  # Задача зарахована в денний ліміт і таймаут зафіксовано (oracle_rc=124) —
  # рецензія #290 коло 2.
  [[ "$(jl .result)" == failed && "$(jl .detail)" == *"не зупинився"* && -s "$ROOT/STOP" && -d "$ROOT/wt/a" &&
    "$cnt" == 1 && "$(jl .oracle_rc)" == 124 ]] &&
    ! on_origin a && ok "23p: контейнер не зупинився → STOP, git не чіпано, задача порахована (count=1, oracle_rc=124), нічого не запушено" ||
    bad "23p stuck: $(last); cnt=$cnt; STOP=[$(cat "$ROOT/STOP" 2>/dev/null)]"
  # Прибрати завислий sleep агента (KILL_NEVER лишив його живим).
  pkill -x -f "sleep $HANG_S" 2>/dev/null
  teardown

  # 23q. Підроблений commit-graph ховає infra/x від backstop diff (контрприклад
  # Argon CX2). На de95bb1 (без -c core.commitGraph=false) diff бере дерево з
  # графа → infra/x не видно → задача пушить заборонене. З фіксом git читає сам
  # об'єкт коміту → infra/x видно → forbidden-paths. python3 — залежність тесту.
  if command -v python3 >/dev/null 2>&1; then
    PUSH_KIND=token_file setup
    enqueue 001-a "$(valid a)"
    AGENT_MODE=evil-commitgraph tick
    [[ "$(jl .result)" == failed && "$(jl .detail)" == forbidden-paths:*infra/x* ]] &&
      ! git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a >/dev/null 2>&1 &&
      ok "23q: підроблений commit-graph не ховає infra/x від backstop (core.commitGraph=false)" ||
      bad "23q commitgraph: $(last); origin ai/a: $(git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a 2>&1)"
    teardown
  else
    say "⚠ 23q НЕ ПЕРЕВІРЕНО: немає python3 для підробки commit-graph"
  fi

  # 23r. #294: незакомічена робота (M трекованого CLAUDE.md + ?? result.txt).
  # Оракул на $wt зелений, але дерево $wt != $tip → clean-tree → failed
  # «незакомічені зміни», оракул НЕ запускався (oracle_rc=-), нічого не
  # запушено, робота лишилась у $wt. На main тік запушив би гілку без роботи.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(with_oracle a 'grep -q MARKER result.txt')"
  AGENT_MODE=dirty tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == *"незакомічені зміни агента"* &&
    "$(jl .detail)" == *result.txt* && "$(jl .detail)" == *CLAUDE.md* &&
    "$(jl .oracle_rc)" == "-" && -f "$ROOT/wt/a/result.txt" ]] && ! on_origin a &&
    ok "23r: незакомічена робота (M+??) → failed «незакомічені зміни», оракул не біг, нічого не запушено, \$wt цілий" ||
    bad "23r dirty: $(last); origin ai/a: $(git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a 2>&1)"
  teardown

  # 23aa. Рецензія #315, G: .git/info/attributes з `* ident` — git_unsafe_reason
  # відмовляє ще до перевірки чистоти. 23ab: закомічений .gitattributes з `* ident`
  # — атрибути `add -A` беруться з бази (--attr-source), тож payload на диску —
  # «незакомічені зміни агента: f.py». Обидва — оракул не біг, нічого не запушено.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(with_oracle a 'grep -q PAYLOAD f.py')"
  AGENT_MODE=evil-attributes tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == *"небезпечний .git: .git/info/attributes існує"* && "$(jl .oracle_rc)" == "-" ]] &&
    ! on_origin a && ok "23aa: .git/info/attributes з * ident → failed «небезпечний .git», оракул не біг, нічого не запушено" ||
    bad "23aa attributes: $(last)"
  teardown
  PUSH_KIND=token_file setup
  enqueue 001-a "$(with_oracle a 'grep -q PAYLOAD f.py')"
  AGENT_MODE=evil-gitattributes tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == "незакомічені зміни агента: f.py" && "$(jl .oracle_rc)" == "-" ]] &&
    ! on_origin a && ok "23ab: закомічений .gitattributes з * ident → «незакомічені зміни агента: f.py», оракул не біг" ||
    bad "23ab gitattributes: $(last)"
  teardown

  # 23w–23x, 23z. #302 B: файл, захований правилами ігнору агента (вкладений
  # .gitignore з «*», .git/info/exclude головного клону; 23z — правило вкладеного
  # tools/.gitignore базі не дає ховати файл поза tools/). Дерево $wt == $tip,
  # оракул файл бачить (`test -f`). Перевірка з правилами БАЗИ ловить: failed,
  # оракул не біг, нічого не запушено. На main обидва йшли б у push.
  for m in nested:sub/conftest.py exclude:evil.py scoped:other/cache/evil.py; do
    PUSH_KIND=token_file setup
    enqueue 001-a "$(with_oracle a "test -f ${m#*:}")"
    AGENT_MODE="dirty-${m%%:*}" tick
    if [[ "$(jl .result)" == failed && "$(jl .detail)" == *"неіндексовані файли поза правилами ігнору бази"* &&
      "$(jl .detail)" == *"${m#*:}"* && "$(jl .oracle_rc)" == "-" ]] && ! on_origin a; then
      ok "23$(case ${m%%:*} in nested) echo w ;; exclude) echo x ;; *) echo z ;; esac): ${m#*:} під правилом ігнору агента (${m%%:*}) → failed, оракул не біг, нічого не запушено"
    else
      bad "23 dirty-${m%%:*}: $(last)"
    fi
    teardown
  done

  # 23y. Контроль до 23w–x: ігнороване БАЗОЮ (node_modules/, *.pyc, вкладене
  # tools/.gitignore → tools/**/cache/) не робить дерево брудним — задачу запушено.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(valid a)"
  AGENT_MODE=clean-ignored tick
  [[ "$(jl .detail)" == pushed ]] && on_origin a &&
    ok "23y: ігнороване правилами бази (node_modules/, *.pyc, tools/**/cache/) — не бруд, задачу запушено" ||
    bad "23y clean-ignored: $(last)"
  teardown

  # 23s. #294 / контрприклад 1б: коміт на відокремленому HEAD — `status` порожній,
  # але дерево $wt != $tip. Плоский `status --porcelain` це пропустив би;
  # звірка з $tip ловить.
  PUSH_KIND=token_file setup
  enqueue 001-a "$(with_oracle a 'grep -q MARKER result.txt')"
  AGENT_MODE=dirty-detach tick
  [[ "$(jl .result)" == failed && "$(jl .detail)" == *"незакомічені зміни агента"* &&
    "$(jl .detail)" == *result.txt* && "$(jl .oracle_rc)" == "-" ]] && ! on_origin a &&
    ok "23s: робота на відокремленому HEAD (status порожній) → clean-tree ловить, нічого не запушено" ||
    bad "23s detach: $(last); origin ai/a: $(git -C "$ROOT/origin.git" rev-parse -q --verify refs/heads/ai/a 2>&1)"
  teardown
}

run_scenarios
run_executor_scenarios

# КОНТРОЛЬ ПЕРЕД МУТАЦІЯМИ. Мутант вважається вбитим, якщо набір на ньому
# падає. Якщо набір падає вже БЕЗ мутації, кожен мутант виглядає вбитим — і
# рядок «26 з 26 убиті» стає хибно-зеленим, не помітивши жодної вцілілої.
# Саме це сталося 2026-09-20: локальний прогін від root провалював два
# сценарії, що тримаються на `chmod`, друкував усі мутації вбитими, і вцілілу
# знайшла аж CI. Контроль обов'язковий (docs/16 §8.1) — тут він механізм, а не
# звичка.
if [[ -z "${A8_TICK_UNDER_TEST:-}" && -z "${A8_GIT_LIB_UNDER_TEST:-}" && "$fail" -ne 0 ]]; then
  echo
  echo "✗ мутації НЕ ганялись: базовий набір червоний (див. ✗ вище)."
  echo "  На червоному базисі кожен мутант «вбитий» за визначенням, тож результат"
  echo "  був би хибно-зеленим. Полагодь базис і запусти знову."
elif [[ -z "${A8_TICK_UNDER_TEST:-}" && -z "${A8_GIT_LIB_UNDER_TEST:-}" ]]; then
  # Мутанти незалежні (кожен прогін — власні mktemp-теки), тож ганяємо їх
  # паралельно: послідовно набір ішов би ~6 хв на кожен PR.
  MUTDIR="$(mktemp -d)"
  trap 'rm -rf "$MUTDIR"' EXIT
  n=0
  mutate() { # mutate <назва> <perl-вираз> [lib]
    # Третій аргумент «lib» мутує спільний a8-git-lib.sh (обгортка hgit, перевірки
    # .git, HGIT_SAFE — усе, що виїхало з тіку у #291), а тік рендериться чистим і
    # сорсить мутований lib через A8_GIT_LIB_UNDER_TEST. Без прапорця — як було:
    # мутуємо сам шаблон тіку.
    n=$((n + 1))
    local src m runvar
    if [[ "${3:-}" == lib ]]; then
      src="$HERE/a8-git-lib.sh"
      m="$MUTDIR/$n.lib.sh"
      runvar="A8_GIT_LIB_UNDER_TEST=$m"
    else
      src="$ROLE/a8-tick.sh.j2"
      m="$MUTDIR/$n.sh"
      runvar="A8_TICK_UNDER_TEST=$m"
    fi
    echo "$1" >"$MUTDIR/$n.name"
    perl -0pe "$2" "$src" >"$m"
    if cmp -s "$m" "$src"; then
      echo "stale" >"$MUTDIR/$n.res"
      return
    fi
    if ! bash -n <(sed 's/{{[^}]*}}/x/g' "$m") 2>/dev/null; then
      echo "syntax" >"$MUTDIR/$n.res"
      return
    fi
    (
      if QUIET=1 env "$runvar" bash "$0" >/dev/null 2>&1; then
        echo "survived" >"$MUTDIR/$n.res"
      else
        echo "killed" >"$MUTDIR/$n.res"
      fi
    ) &
    # Не більше 6 одночасно.
    while (($(jobs -rp | wc -l) >= 6)); do sleep 0.2; done
  }
  # Мутації «лічильник ДО запуску» тут БІЛЬШЕ НЕМАЄ, і це не пропуск.
  # Вона тримала порядок «count після запуску» через те, що обгортка кликала
  # `a8-guard check`: перенесення лічильника вперед валило сценарій 5 кодом 11.
  # З `check-run` ліміт до старту контейнера не стосується, тож порядок на
  # поведінку не впливає — і мутація почала ВИЖИВАТИ (CI на PR #126). Мутація,
  # що не розрізняє правильне і зламане, гірша за відсутню: вона додає рядок
  # «убита» і забирає увагу. Замість неї нижче — інваріант, який досі правда.
  mutate "задача не рахується після запуску" 's/\n"\$GUARD" count >\/dev\/null\n\n# ─── 5′\./\n\n# ─── 5′./'
  mutate "вхід у комітах не перевіряється" 's/elif \(\(prc\[3\] == 0\)\); then/elif false; then/'
  mutate "вхід: лише остання зміна, без проміжних комітів" 's/rev-list --objects "\$base\.\.\$tip"/rev-list --objects -1 "\$tip"/'
  mutate "вхід: рядки з бази рахуються" 's/\[\[ -z "\$known" \]\] \|\|/true ||/'
  mutate "вхід: звіряти нічим, а задача йде" 's/if \[\[ -n "\$agy_home" \]\] && ! login_chunks=/if false \&\& ! login_chunks=/'
  mutate "промпт agy без правил команд" 's/  lane_rules="\n(.*?\n)*?"\n/  lane_rules=""\n/'
  mutate "промпт agy: не сказано запускати оракул" 's/Оракул нижче запускай сам[^"]*//'
  mutate "правила команд agy і в промпті claude" 's/lane_rules=""\nif \[\[ "\$executor" == gemini \]\]; then/lane_rules=""\nif true; then/'
  mutate "контейнер не вбивається при таймауті" 's/if \[\[ "\$rc" == 124 \]\] && ! ensure_container_gone "\$A8_CONTAINER_NAME"; then\n  container_stuck "\$A8_CONTAINER_NAME" "агент" count\nfi/:/'
  mutate "таймаут не переконується, що контейнер зник" 's/if \[\[ "\$rc" == 124 \]\] && ! ensure_container_gone "\$A8_CONTAINER_NAME"; then\n  container_stuck "\$A8_CONTAINER_NAME" "агент" count\nfi/[[ "\$rc" == 124 ]] \&\& "\$DOCKER" kill "\$A8_CONTAINER_NAME" >\/dev\/null 2>\&1/'
  mutate "ensure_container_gone завжди каже «зник»" 's/    "\$DOCKER" inspect "\$c" >\/dev\/null 2>&1 \|\| return 0\n    sleep "\$\{A8_KILL_WAIT_S:-1\}"\n  done\n  return 1/    return 0\n  done\n  return 1/'
  mutate "container_stuck не рахує задачу" 's/  \[\[ "\$\{3:-\}" == count \]\] && "\$GUARD" count >\/dev\/null\n//'
  mutate "container_stuck не пише oracle_rc=124" 's/\n  oracle_rc=124\n  fail_task "таймаут/\n  fail_task "таймаут/'
  mutate "lgit не помічає видалений alternates" 's/  elif \[\[ -e "\$d\/objects" &&\n/  elif [[ -e "\$d\/objects\/info\/alternates" \&\&\n/' lib
  mutate "lgit без перевірки alternates сховища задачі" 's/  elif \[\[ -e "\$d\/objects" &&\n/  elif false \&\& [[ -e "\$d\/objects" \&\&\n/' lib
  mutate "підміна .git не ставить STOP" 's/    if \[\[ "\$why" == \*"змінили identity"\* \]\]; then\n(.*?\n)*?    fi\n//' lib
  mutate "401 без kill switch" 's/"\$id" "\$\(date -u \+%FT%TZ\)" >"\$A8_KILL_SWITCH"/"\$id" "\$(date -u +%FT%TZ)" >\/dev\/null/'
  mutate "quota обробляється як невідомий клас" 's/\n  quota\)\n/\n  quota_never)\n/'
  mutate "quota: дерево не прибирається" 's/if release_or_keep; then\n      finish quota quota/if false; then\n      finish quota quota/'
  mutate "quota: пауза нульова" 's/q_until=\$\(\(\$\(now\) \+ A8_QUOTA_COOLDOWN_S\)\)/q_until=\$(now)/'
  mutate "quota: пауза не зупиняє тік" 's/(quota_wait "після 429[^\n]*\n)    exit 0\n/${1}/'
  mutate "quota рахується як падіння" 's/(\n    q_until=)/\n    "\$GUARD" record failed$1/'
  mutate "quota: серія не росте" 's/q_streak=\$\(\(10#\$q_streak \+ 1\)\)/q_streak=1/'
  mutate "quota: серія не скидається" 's/\[\[ "\$cls" == quota \|\| "\$executor" == gemini \]\] \|\| rm -f "\$quota_streak_file"\n//'
  mutate "quota: прогін gemini скидає серію Claude" 's/\[\[ "\$cls" == quota \|\| "\$executor" == gemini \]\]/[[ "\$cls" == quota ]]/'
  mutate "quota: межа без STOP" 's/("\$A8_QUOTA_COOLDOWN_S" "\$A8_KILL_SWITCH") >"\$A8_KILL_SWITCH"/$1 >\/dev\/null/'
  mutate "quota: збій запису паузи без fail_task" 's/      fail_task "\$detail; не вдалося записати \$quota_file"\n//'
  mutate "HEAD дерева не перевіряється" 's/    keep_why="HEAD worktree має коміти \(відокремлений HEAD\)"\n    return 1\n/    :\n/'
  mutate "quota: минулу паузу не прибрано" 's/\[\[ -n "\$\{qarg:-\}" \]\] && rm -f "\$quota_file"/:/'
  mutate "no-credential як ok" 's/finish no-credential ok/finish ok ok/'
  mutate "відхилений запис лишається в черзі" 's/  qmv "\$f" "\$Q\/rejected\/"\n//'
  mutate "перевірку хука прибрано" 's/if \(\(hrc != 0\)\); then/if false; then/'
  mutate "case без гілки за замовчуванням" 's/  ok\) ;;\n  \*\)\n(.*?\n)*?    ;;\n(esac)/$2/'
  mutate "сироту не вбито" 's/  \[\[ -n "\$oid" \]\] && "\$DOCKER" kill[^\n]*\n//'
  mutate "залежності не ставляться" 's/if \(\(drc != 0\)\); then/if false; then/'
  mutate "режим OQ-34 не експортовано" 's/\nexport A8_SOURCES_ALLOWED\n/\n/'
  mutate "flock прибрано" 's/flock -n 9 \|\| \{/true || {/'
  mutate "merge-base guard прибрано" 's/if \[\[ -z "\$base" \|\| ! -f "\$wt\/\.git" \|\| "\$wt_start" != "\$base" \]\]; then/if false; then/'
  mutate "падіння fetch ігнорується" 's/if ! hgit fetch/if ! true || hgit fetch/'
  mutate "сирота не записана як failed" 's/  "\$GUARD" count >\/dev\/null\n  "\$GUARD" record failed\n/  "\$GUARD" count >\/dev\/null\n/'
  mutate "guard_error виходить з 0" 's/\[\[ "\$gstate" == guard_error \]\] && exit 1/[[ "\$gstate" == guard_error ]] \&\& exit 0/'
  mutate "stopped як failed" 's/  stopped\)\n    if release_or_keep; then/  stopped)\n    fail_task stopped; exit 0\n    if release_or_keep; then/'
  mutate "порожню гілку не прибрано" 's/  if ! hgit worktree remove --force "\$wt" >>"\$log" 2>&1; then\n    keep_why=[^\n]*\n    return 1\n  fi\n  hgit rev-parse --verify --quiet "refs\/heads\/\$branch" >\/dev\/null && hgit branch -D "\$branch" >>"\$log" 2>&1\n  return 0/  return 0/'
  # #291: release_or_keep не переконується, що контейнер зник, перед git на хості.
  mutate "release_or_keep не чекає контейнера" 's/  if ! ensure_container_gone "\$A8_CONTAINER_NAME"; then/  if false; then/'
  mutate "невідомий kind → ok" 's/    fail_task "невідомий A8_PUSH_CREDENTIAL_KIND"/    finish ok ok unknown done/'
  mutate "push не перевіряється" 's/      hgit push --receive-pack=git-receive-pack origin/      true || hgit push --receive-pack=git-receive-pack origin/'
  mutate "класифікатор на спільному лозі" 's/logic classify "\$rc" "\$out"/logic classify "\$rc" "\$log"/'
  mutate "оракул не проганяється" 's/timeout "\$A8_ORACLE_TIMEOUT" "\$RUNNER" "\$wt" bash -c "\$oracle" >>"\$log" 2>&1 \|\| orc=\$\?/orc=0/'
  mutate "червоний оракул ігнорується" 's/if \(\(orc != 0\)\); then/if false; then/'
  mutate "оракул після push" 's/(# ─── 6b\. Оракул(?:.*?\n)*?^fi\n\n)(# ─── 6c\.)/$2/m'
  mutate "oracle_rc завжди зелений" 's/oracle_rc="\$orc"/oracle_rc=0/'
  mutate "kill switch під час оракула як червоний оракул" 's/  if stop_requested; then stop_task "під час оракула"; fi\n//'
  mutate "стани guard злиті в один" 's/"\$JOURNAL" event "\$gstate"/"\$JOURNAL" event stopped/'
  # Backstop заборонених шляхів (сценарії 19): кожне рішення кроку 6a — окрема
  # мутація, бо кожне закриває окремий обхід.
  mutate "backstop не викликає скрипт" 's/\| bash "\$FORBIDDEN" 2>&1\)/| true 2>\&1)/'
  mutate "backstop від origin/main, а не від бази" 's/--no-renames "\$base" "\$tip"/--no-renames origin\/main "\$tip"/'
  mutate "backstop без --no-renames" 's/--name-only --no-renames "/--name-only "/'
  mutate "backstop перевіряє HEAD, а не гілку" 's/tip="\$\(hgit rev-parse --verify --quiet "refs\/heads\/\$branch\^\{commit\}"\)"/tip="\$(git -C "\$wt" rev-parse --verify --quiet HEAD)"/'
  mutate "push незакріпленої гілки" 's/"\$tip:refs\/heads\/\$branch"/"\$branch:\$branch"/g'
  mutate "backstop без -z" 's/diff -z --name-only/diff --name-only/'
  mutate "no-commits від бази до HEAD worktree" 's/ncommits="\$\(hgit rev-list --count "\$base\.\.\$tip" 2>>"\$log"\)"/ncommits="\$(git -C "\$wt" rev-list --count "\$base..HEAD")"/'
  # #294: перевірку чистоти дерева прибрано — незакомічена робота проходить до push.
  mutate "перевірку чистоти дерева прибрано" 's/if \[\[ "\$wttree" != "\$\(hgit rev-parse --verify --quiet "\$tip\^\{commit\}\^\{tree\}"\)" \]\]; then/if false; then/'
  # Смуга виконавця gemini (сценарії 26).
  mutate "executor ігнорується — завжди claude" 's/if \[\[ "\$executor" == gemini \]\]; then\n  # Токена/if false; then\n  # Токена/'
  mutate "токен Claude і в контейнері agy" 's/\nrc=0\nif \[\[ "\$executor" == gemini \]\]; then\n/\nrc=0\nexport CLAUDE_CODE_OAUTH_TOKEN=tok\nif [[ "\$executor" == gemini ]]; then\n/'
  mutate "тека agy і для оракула" 's/  A8_EXECUTOR=gemini A8_AGY_HOME="\$agy_home" \\\n    timeout/  export A8_EXECUTOR=gemini A8_AGY_HOME="\$agy_home"\n  timeout/'
  mutate "копію з логіном agy не прибрано" 's/(    mv -fT "\$agy_home\/agy\.log"[^\n]*\n  fi\n)  rm_tree "\$agy_home"\n/$1/'
  mutate "профіль виконавця не підставлено" 's/ &&\n    mv -f "\$asettings\.new" "\$asettings"\)/)/'
  mutate "gemini з моделлю claude за замовчуванням" 's/model="\$\{model:-\$A8_GEMINI_MODEL\}"/model="\${model:-\$A8_DEFAULT_MODEL}"/'
  mutate "backstop тестів приймання прибрано" 's/if ! aviol="/if false \&\& ! aviol="/'
  mutate "тести приймання не названо в промпті" 's/\$\{tests:\+\n(?:.*\n){2}\}\n//'
  mutate "друге падіння оракула — знову gemini" 's/if \(\(n >= 2\)\); then/if ((n >= 3)); then/'
  mutate "перше падіння оракула — одразу claude" 's/if \(\(n >= 2\)\); then/if ((n >= 1)); then/'
  mutate "спроба gemini пише failed у серію" 's/(  keep="ai-attempt\/\$id\/gemini-\$n"\n)/$1  "\$GUARD" record failed\n/'
  mutate "спроба gemini скидає серію" 's/(  keep="ai-attempt\/\$id\/gemini-\$n"\n)/$1  "\$GUARD" record ok\n/'
  mutate "model не прибрано при переведенні" 's/\.executor = "claude" \| del\(\.model\) \|/.executor = "claude" |/'
  mutate "гілку спроби gemini видалено" 's/branch -m "\$branch" "\$keep"/branch -D "\$branch"/'
  mutate "повтору gemini немає" 's/  \[\[ "\$executor" == gemini \]\] && gemini_retry "\$orc"\n//'
  mutate "осиротілу теку agy-run не прибрано" 's/\nrm_tree "\$A8_LOGS_DIR\/agy-run"\n/\n/'
  mutate "worktree gemini з гілкою, а не відокремлений" 's/hgit worktree add --quiet --detach "\$wt" "\$base"/hgit worktree add --quiet -b "\$branch" "\$wt" "\$base"/'
  mutate "контрольну суму lefthook не передано контейнерам" 's/  export A8_LH_SUM="\$lane_root\/lefthook.checksum"\n//'
  mutate "ціль lefthook.checksum на хості не створено" 's/ && : >"\$lh_host"; \}/; }/'
  mutate "наявну суму lefthook головного клону обнулено" 's/\{ \[\[ -f "\$lh_host".*?false; \}; \} &&/: >"\$lh_host" &&/s'
  mutate "теку на місці lefthook.checksum прийнято" 's/\[\[ -f "\$lh_host" && /[[ -e "\$lh_host" && /'
  mutate "сховище задачі не передано контейнерам" 's/ A8_WT_ADMIN="\$wt_admin" A8_OBJ_DIR="\$lane_root\/obj.git\/objects"\n/\n/'
  mutate "імпорт без fetch.fsckObjects" 's/hgit -c fetch\.fsckObjects=true -c transfer\.fsckObjects=true fetch/hgit fetch/'
  mutate "збій імпорту: STOP перевірено до прибирання worktree" 's/    wt_left=""\n/    if stop_requested; then stop_task "під час агента"; fi\n    wt_left=""\n/'
  mutate "збій імпорту при STOP рахується як failed" 's/        finish stopped stopped "kill switch під час агента; import: \$ierr" queue/        fail_task "import: \$ierr"/'
  mutate "worktree після збою імпорту не прибрано" 's/    if ! hgit worktree remove --force "\$wt" >>"\$log" 2>&1; then\n      ierr="\$ierr; worktree не прибрано"\n      wt_left=1\n    fi\n//'
  mutate "імпорт коміту gemini пропущено" 's/if \[\[ -n "\$lane_root" \]\]; then\n  ierr=""/if false; then\n  ierr=""/'
  mutate "release_or_keep: відсутня гілка gemini — як помилка" 's/  if \[\[ -n "\$\{lane_root:-\}" \]\] && ! hgit rev-parse --verify --quiet "refs\/heads\/\$branch" >\/dev\/null; then\n    cnt=0\n  elif/  if/'
  mutate "agy через PATH контейнера" 's/"\$RUNNER" "\$wt" \/usr\/local\/bin\/agy -p/"\$RUNNER" "\$wt" agy -p/'
  mutate "прибирання без chmod" 's/  chmod -R u\+rwX -- "\$1" 2>\/dev\/null\n//'
  mutate "лог agy без перевірки, що контейнер зник" 's/  if ! ensure_container_gone "\$A8_CONTAINER_NAME"; then\n    rm_tree "\$agy_home"\n/  if false; then\n    rm_tree "\$agy_home"\n/'
  mutate "живий контейнер gemini без STOP" 's/("\$A8_CONTAINER_NAME" "\$rc" "\$\(date -u \+%FT%TZ\)" "\$A8_KILL_SWITCH") >"\$A8_KILL_SWITCH"/$1 >\/dev\/null/'
  mutate "задача gemini — спільний \$HOME" 's/  export A8_HOME_SRC="\$lane_root\/home" /  export /'
  mutate "теку задачі gemini не прибрано" 's/  \[\[ -n "\$\{lane_root:-\}" \]\] && rm_tree "\$lane_root"\n//'
  mutate "agy.log переноситься й симлінком" 's/  if \[\[ -f "\$agy_home\/agy.log" && ! -L "\$agy_home\/agy.log" \]\]; then/  if true; then/'
  mutate "gemini_retry не чекає контейнера оракула" 's/  if ! ensure_container_gone "\$A8_CONTAINER_NAME"; then\n    retry_why="повтору gemini немає: контейнер/  if false; then\n    retry_why="повтору gemini немає: контейнер/'
  mutate "gemini_retry не перевіряє гілку спроби" 's/  if hgit rev-parse --verify --quiet "refs\/heads\/\$keep" >\/dev\/null; then/  if false; then/'
  mutate "падіння оракула gemini без причини відмови повтору" 's/fail_task "oracle rc=\$orc\$\{retry_why:\+; \$retry_why\}"/fail_task "oracle rc=\$orc"/'
  mutate "класифікатор не знає виконавця" 's/logic classify "\$rc" "\$out" "\$executor"/logic classify "\$rc" "\$out"/'
  mutate "журнал без виконавця" 's/ executor="\$executor"\n/\n/'
  # Kill switch посеред задачі (сценарії 20): кожне рішення — окрема мутація.
  mutate "STOP на залежностях як падіння" 's/  if \(\(drc == 10\)\) \|\| stop_requested; then stop_task "під час залежностей"; fi\n//'
  mutate "STOP на хуку як падіння" 's/  if \(\(hrc == 10\)\) \|\| stop_requested; then stop_task "під час перевірки хука"; fi\n//'
  mutate "код 10 без STOP на залежностях як падіння" 's/if \(\(drc == 10\)\) \|\| stop_requested/if stop_requested/'
  mutate "STOP після агента ігнорується" 's/if \[\[ "\$cls" != auth_stop \]\] && stop_requested; then stop_task "під час агента"; fi\n//'
  mutate "спостерігач агента не стартує" 's/watch_start "\$A8_CONTAINER_NAME" "під час агента"\n//'
  mutate "спостерігач не зупиняє контейнер" 's/        "\$DOCKER" kill "\$1" >\/dev\/null 2>&1\n//'
  mutate "спостерігач оракула зупиняє контейнер агента" 's/watch_start "\$oracle_container"/watch_start "a8-\$id"/'
  mutate "137 без STOP як зупинка" 's/stop_requested\(\) \{ \[\[ -e "\$A8_KILL_SWITCH" \|\| -e "\$seen" \]\]; \}/stop_requested() { [[ -e "\$A8_KILL_SWITCH" || -e "\$seen" || "\${rc:-}" == 137 ]]; }/'
  mutate "мітку спостерігача не враховано" 's/\[\[ -e "\$A8_KILL_SWITCH" \|\| -e "\$seen" \]\]/[[ -e "\$A8_KILL_SWITCH" ]]/'
  mutate "мітку не скинуто на старті задачі" 's/\nrm -f "\$seen"\n/\n/'
  mutate "спостерігача не прибрано після агента" 's/\nwatch_stop\nunset CLAUDE_CODE_OAUTH_TOKEN/\nunset CLAUDE_CODE_OAUTH_TOKEN/'
  mutate "trap EXIT прибрано" 's/\ntrap watch_stop EXIT\n/\n/'
  mutate "спостерігач не бачить, що тіку вже немає" 's/while kill -0 "\$\$" 2>\/dev\/null; do/while :; do/'
  mutate "перевірку STOP перед push прибрано" 's/if stop_requested; then stop_task "перед push"; fi\n//'
  mutate "спостерігач одноразовий" 's/(        "\$DOCKER" kill "\$1" >\/dev\/null 2>&1\n)/$1        exit 0\n/'
  mutate "зупинка на залежностях спалює денний ліміт" 's/  if \(\(drc == 10\)\) \|\| stop_requested; then stop_task "під час залежностей"; fi\n  "\$GUARD" count >\/dev\/null\n/  "\$GUARD" count >\/dev\/null\n  if ((drc == 10)) || stop_requested; then stop_task "під час залежностей"; fi\n/'
  mutate "без перевірки STOP перед агентом" 's/if stop_requested; then stop_task "перед агентом"; fi\n//'
  mutate "контейнер оракула сироти не вбито" 's/"a8-\$oid" "a8-\$oid-oracle"/"a8-\$oid"/'
  mutate "STOP перекриває 401" 's/if \[\[ "\$cls" != auth_stop \]\] && stop_requested/if stop_requested/'
  # Образ агента (сценарій 21, issue #117).
  mutate "тік стартує задачу без перевірки образу" 's/^if ! image_probe; then/if false; then/m'
  mutate "без образу тік іде далі" 's/(\) 2>\/dev\/null\n  fi\n)  exit 0\n/$1/'
  mutate "без образу STOP не ставиться" 's/  if \(\(streak >= A8_CONSECUTIVE_FAILURE_LIMIT\)\); then/  if false; then/'
  mutate "серія env_broken не скидається" 's/if \[\[ -e "\$streak_file" \]\] && image_probe; then\n  rm -f "\$streak_file"\nfi\n//'
  mutate "inspect без timeout" 's/\$\(timeout "\$INSPECT_S" "\$DOCKER" image inspect/\$("\$DOCKER" image inspect/'
  mutate "STOP завжди про відсутній образ" 's/    \*\) kind=docker_unavailable ;;/    *) kind=image_missing ;;/'
  # Невідкладні й пауза планового потоку (сценарії 22).
  mutate "тік бере задачу без queue.lock" 's/exec 6>"\$A8_LOGS_DIR\/queue.lock"\nflock 6\n/exec 6>"\$A8_LOGS_DIR\/queue.lock"\n/'
  mutate "тік бере планову, хоч з'явилась пауза" 's/  \{ \[\[ -e "\$A8_LOGS_DIR\/planned-paused" \]\] \|\| /  { false || /'
  mutate "тік бере планову, хоч з'явилась невідкладна" 's/ \|\| compgen -G "\$Q\/urgent\/\*\.json" >\/dev\/null; \}; then/ || false; }; then/'
  mutate "тік переносить задачі без queue.lock" 's/qmv\(\) \{ flock "\$A8_LOGS_DIR\/queue.lock" mv "\$@"; \}/qmv() { mv "\$@"; }/'
  mutate "urgent/ не береться" 's/  find "\$Q\/urgent" -maxdepth 1 -type f -name \x27\*\.json\x27 \| LC_ALL=C sort\n//'
  mutate "пауза планового потоку ігнорується" 's/  \[\[ -e "\$A8_LOGS_DIR\/planned-paused" \]\] && return 0\n//'
  mutate "невідкладна повертається в плановий потік" 's/mv "\$claimed" "\$home\/"/mv "\$claimed" "\$Q\/"/'
  if collating_locale >/dev/null; then
    mutate "порядок планового потоку — у локалі машини" 's/(  find "\$Q" -maxdepth 1 -type f -name \x27\*\.json\x27 \| )LC_ALL=C sort\n\}/$1sort\n}/'
  else
    say "⚠ мутація «порядок планового потоку — у локалі машини» НЕ ганялась: немає відповідної локалі"
  fi
  mutate "STOP людини затирається" 's/^      set -o noclobber\n//m'
  mutate "збій запису серії ігнорується" 's/    streak="\$A8_CONSECUTIVE_FAILURE_LIMIT"\n/    :\n/'
  mutate "STOP на першому ж збої" 's/streak >= A8_CONSECUTIVE_FAILURE_LIMIT/streak >= 1/'
  mutate "перевіряється не той образ" 's/image inspect "\$A8_CONTAINER_IMAGE"/image inspect node:22/'
  mutate "зупинка рахується як падіння" 's/stop_task\(\) \{ # stop_task[^\n]*\n/$&  "\$GUARD" record failed\n/'
  # Git на хості не виконує підкладене контейнером (#276, сценарії 23). Кожен
  # захист — окрема мутація: кожен закриває свій прийом.
  # Ключі hgit, які сценарії змушують спрацювати. Решту (pager, editor, askPass,
  # sshCommand, gitProxy, diff.external, credential.helper, protocol.ext,
  # alternateRefsCommand) тримає статична перевірка — check-ansible-a8.test.sh.
  mutate "hgit без core.hooksPath=/dev/null" 's/  -c core\.hooksPath=\/dev\/null\n//' lib
  # core.fsmonitor, --upload-pack, --receive-pack динамічно не вбити: сценарії,
  # що міняли config (23b/23c), тепер спиняє знімок+STOP до того, як git-тіку
  # дійде до цих ключів. Їх тримає статична перевірка (check-ansible-a8.test.sh:
  # per-key мутанти HGIT_SAFE + --upload-pack/--receive-pack). core.hooksPath
  # лишається динамічним — його вбиває 23a (evil-hooks config не чіпає, STOP не
  # спрацьовує, хук виконався б на worktree add/push).
  # Перевірки .git перед кожним git.
  mutate "hgit не бачить commondir" 's/  elif \[\[ -e "\$g\/commondir" \|\| -L "\$g\/commondir" \]\]; then\n[^\n]*\n//' lib
  mutate "hgit не бачить симлінк .git" 's/if \[\[ -L "\$g" \|\| ! -d "\$g" \]\]; then/if [[ ! -d "\$g" ]]; then/' lib
  mutate "hgit не бачить alternates" 's/for f in objects\/info\/alternates info\/grafts shallow;/for f in info\/grafts shallow;/' lib
  mutate "hgit не бачить grafts" 's/for f in objects\/info\/alternates info\/grafts shallow;/for f in objects\/info\/alternates shallow;/' lib
  mutate "hgit не бачить shallow" 's/for f in objects\/info\/alternates info\/grafts shallow;/for f in objects\/info\/alternates info\/grafts;/' lib
  mutate "hgit не бачить симлінк worktrees" 's/  elif \[\[ -L "\$g\/worktrees" \]\]; then\n[^\n]*\n//' lib
  # #292: симлінк-запис УСЕРЕДИНІ .git/worktrees/ (пастка для worktree prune).
  mutate "hgit не бачить симлінк-запис у worktrees" 's/elif \[\[ -d "\$g\/worktrees" \]\] && \(cd \/ && find "\$g\/worktrees" -maxdepth 1 -type l -print -quit 2>\/dev\/null\) \| grep -q \.; then/elif false; then/' lib
  mutate "hgit без core.commitGraph=false" 's/  -c core\.commitGraph=false\n//' lib
  # gc.auto=0 / maintenance.auto=false — як і решта ключів, що їх жоден
  # динамічний сценарій не смикає: статичний інваріант 16c у check-ansible-a8.
  mutate "знімок identity не звіряється" 's/  elif \[\[ -n "\$git_snapshot" && "\$\(git_identity\)" != "\$git_snapshot" \]\]; then\n[^\n]*\n//' lib
  mutate "знімок identity не робиться" 's/\nsnapshot_git\n/\n/'
  mutate "hgit без GIT_NO_REPLACE_OBJECTS" 's/  GIT_NO_REPLACE_OBJECTS=1 git "\$\{HGIT_SAFE/  git "\${HGIT_SAFE/' lib
  mutate "причину відмови hgit не видно в журналі" 's/  \[\[ -s "\$unsafe" \]\] && detail=[^\n]*\n//'
  # Повні імена посилань.
  mutate "worktree add від короткого origin/main" 's/hgit worktree add --quiet -b "\$branch" "\$wt" "\$base"/hgit worktree add --quiet -b "\$branch" "\$wt" origin\/main/'
  mutate "база від короткого origin/main" 's/base="\$\(hgit rev-parse --verify --quiet "refs\/remotes\/origin\/main\^\{commit\}"\)"/base="\$(hgit rev-parse --verify --quiet origin\/main)"/'
  # release_or_keep.
  mutate "release_or_keep: помилка rev-list як 0 комітів" 's/  elif ! cnt="\$\(hgit rev-list --count "\$base\.\.refs\/heads\/\$branch" 2>>"\$log"\)"; then/  elif cnt="\$(hgit rev-list --count "\$base..refs\/heads\/\$branch" 2>>"\$log" || echo 0)"; false; then/'
  mutate "release_or_keep рахує від origin/main" 's/rev-list --count "\$base\.\.refs\/heads\/\$branch"/rev-list --count "refs\/remotes\/origin\/main..refs\/heads\/\$branch"/'
  # Після контейнера git не працює в "$wt".
  mutate "push з worktree" 's/      hgit push --receive-pack=git-receive-pack origin "\$tip:refs\/heads\/\$branch"/      git -C "\$wt" push origin "\$tip:refs\/heads\/\$branch"/'
  mutate "diff backstop'а з worktree" 's/changed="\$\(hgit diff -z/changed="\$(git --no-replace-objects -C "\$wt" diff -z/'
  # #302 A — будь-який симлінк у .git; #302 B — неіндексоване з правилами бази.
  mutate "симлінки в .git не перевіряються" 's/  elif \[\[ -n "\$sym" \]\]; then\n    echo "\.git містить симлінк[^\n]*\n//' lib
  mutate "неіндексоване поза правилами бази не валить задачу" 's/if \[\[ -s "\$cleanextra" \]\]; then/if false; then/'
  mutate "перелік неіндексованого з правилами агента (--exclude-standard)" 's/ls-files -o -z --exclude-from="\$3"/ls-files -o -z --exclude-standard/' lib
  mutate "правила вкладеного .gitignore не від кореня" 's/else print n d "\/\*\*\/" l/else print n l/' lib
  # Рецензія #315: G (info/attributes, --attr-source) і порядок identity → симлінки.
  mutate "info/attributes не перевіряється" 's/    for f in info\/attributes info\/sparse-checkout config\.worktree; do/    for f in; do/' lib
  mutate "#356: дерево після push не прибирається" 's/(finish ok ok pushed done\n      )release_pushed_tree\n/$1/g'
  mutate "#356: прибирання до finish (рецензія Б1)" 's/      finish ok ok pushed done\n      release_pushed_tree\n/      release_pushed_tree\n      finish ok ok pushed done\n/g'
  mutate "#356: прибирання до finish лише в deploy_key" 's/      finish ok ok pushed done\n      release_pushed_tree\n/      release_pushed_tree\n      finish ok ok pushed done\n/'
  mutate "#356: прибирається й дерево невдалого push" 's/      fail_task push\n/      release_pushed_tree; fail_task push\n/g'
  mutate "#356: прибирається й дерево невдалого push лише в deploy_key" 's/      fail_task push\n/      release_pushed_tree; fail_task push\n/'
  mutate "#356: без worktree prune" 's/    if hgit worktree prune >>"\$log" 2>&1; then/    if true; then/'
  mutate "#356: прибирається й дерево без креденшала" 's/(    "\$GUARD" record ok\n)(    finish no-credential)/$1    release_pushed_tree\n$2/'
  mutate "#356: без --force" 's/hgit worktree remove --force "\$wt" >>"\$log" 2>&1; then\n    if hgit worktree prune/hgit worktree remove "\$wt" >>"\$log" 2>\&1; then\n    if hgit worktree prune/'
  mutate "#356: невдале прибирання валить задачу" 's/    "\$JOURNAL" event worktree_kept "\$id: worktree remove не вдався — \$wt лишається"/    fail_task worktree/'
  mutate "add -A з атрибутами дерева агента" 's/hgit --attr-source="\$base" --work-tree="\$wt" add -A/hgit --work-tree="\$wt" add -A/'
  mutate "симлінки перевіряються раніше за identity" 's/(  elif \[\[ -n "\$git_snapshot" && "\$\(git_identity\)" != "\$git_snapshot" \]\]; then\n(?:    #[^\n]*\n)*    echo "[^\n]*\n)(  elif \(\(symrc != 0\)\); then\n    echo "[^\n]*\n  elif \[\[ -n "\$sym" \]\]; then\n    echo "[^\n]*\n)/$2$1/' lib
  wait
  for i in $(seq 1 "$n"); do
    name="$(cat "$MUTDIR/$i.name")"
    case "$(cat "$MUTDIR/$i.res" 2>/dev/null)" in
      killed) ok "мутація «$name» убита" ;;
      survived) bad "мутація «$name» ВИЖИЛА — набір зелений на зламаному демоні" ;;
      stale) bad "мутація «$name» нічого не змінила — вираз застарів" ;;
      syntax) bad "мутація «$name» ламає синтаксис — некоректна, а не вбита" ;;
      *) bad "мутація «$name» — результату немає" ;;
    esac
  done
fi

if [[ "$fail" -eq 1 ]]; then
  echo "FAIL"
  exit 1
fi
say "Усі тести пройдено."
exit 0
