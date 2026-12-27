#!/usr/bin/env bash
# install-orchestrator-profile.sh — дозволи оркестратора на T470: з git у локальний файл.
#
# ЧОМУ ЦЕ ІСНУЄ. Оркестратор на T470 працює в режимі «Edit automatically»: правки
# файлів проходять самі, а КОЖНА команда в терміналі чекає натискання yurii. Так
# автономність лишається на папері. Зняти підтвердження зовсім не можна
# (`--dangerously-skip-permissions` на T470 заборонений, CLAUDE.md §6.2), тож
# потрібен вузький, ПЕРЕВІРЕНИЙ список того, що безпечно виконувати без кліку.
#
# ЧОМУ ПРОФІЛЬ У GIT, А ЗАСТОСУВАННЯ — У ЛОКАЛЬНИЙ ФАЙЛ. Розширення VS Code читає
# `.claude/settings.local.json` сам, без прапорців запуску. Але конфігурація,
# якої немає в git, не існує (§0 п.5): тому джерело — `.claude/settings.orchestrator.json`
# у репозиторії, а цей скрипт лише зливає його в локальний файл.
#
# ЩО ГАРАНТУЄ (перевіряє .test.sh, а CI — на кожному PR):
#   1. у профілі немає небезпечних дозволів — інакше відмова, локальний файл
#      не змінюється; правило з `*` — лише дослівно з переліку WILDCARD_OK;
#   2. у профілі є всі обов'язкові заборони — інакше відмова;
#   3. злиття лише ДОДАЄ: чужі записи yurii лишаються, повторний запуск нічого
#      не змінює;
#   4. перед записом — резервна копія ПОЗА репозиторієм (у git ігнорується лише
#      сам settings.local.json, а не копії поруч із ним);
#   5. небезпечні дозволи, які ВЖЕ є в локальному файлі, друкуються як
#      попередження — але не видаляються: це рішення yurii;
#   6. `env` профілю — рівно PROFILE_ENV нижче, інакше відмова. Власні змінні yurii в
#      локальному файлі лишаються, але ключ із профілю завжди має значення профілю;
#      про власні змінні друкується попередження (лише назви, без значень), а якщо
#      `env` у локальному файлі — не об'єкт, інсталятор відмовляє й нічого не змінює.
#
# Використання:
#   tools/scripts/install-orchestrator-profile.sh             # злити
#   tools/scripts/install-orchestrator-profile.sh --check     # лише перевірити: 0 = усе на місці
#   tools/scripts/install-orchestrator-profile.sh --replace   # дозволи — РІВНО профіль
#   … --host a8                                                # профіль оркестратора на A8 (S3b)
#   … --print --host a8                                        # лише надрукувати профіль A8 (для root-файла)
#
# root-файл A8 (рішення Архітектора 04.12, hart-inbox #35; ADR-044 п.4, редакція 5 у
# #338). `allowUnsandboxedCommands: false` з settings.local.json може не діяти
# (Claude Code обмежує цей ключ для project/local settings), тож на A8 крок кличе
# `claude -p --settings /usr/local/libexec/a8-orch/settings.a8.json`. Файл (root, 0644)
# роль генерує з `--print --host a8` на контролері; `--check --host a8` звіряє і його.
#
# --host a8 (ADR-044 п.4–5, постановка S3, етап S3b). На A8 профіль = профіль T470
# + накладка `.claude/settings.orchestrator.a8.json`: заборони на секрети й /proc,
# заборона запису в клон, запис лише в ~/outbox, і ПІСОЧНИЦЯ Claude Code — межа ОС
# (рішення yurii hart-inbox #34 «1»), а не правила хука. Інсталятор відмовляє, якщо
# накладка не вимикає вихід з пісочниці (allowUnsandboxedCommands), не вимагає її
# (failIfUnavailable — інакше без bwrap команди пішли б без пісочниці мовчки), лишає
# автодозвіл пісочниці (autoAllowBashIfSandboxed РОЗШИРЮЄ дозволи без кліку) або
# виводить з пісочниці щось, крім дверей S3b′ (excludedCommands). Блок sandbox
# у локальному файлі — рівно з накладки, і --check звіряє й його.
#
# --replace — для прибирання. Кожне «Так, більше не питати» дописує в локальний
# файл одноразовий дозвіл на одну конкретну команду; за місяць їх набираються
# десятки, і межа стає нечитабельною (CLAUDE.md §6.2). --replace скидає до профілю
# те, що ДАЄ права (allow, additionalDirectories, hooks), а те, що ОБМЕЖУЄ (deny,
# ask), лишає й доповнює профілем; решту ключів локального файла не чіпає, перед
# записом робить резервну копію поза репо.
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
PROFILE="$ROOT/.claude/settings.orchestrator.json"
LOCAL="$ROOT/.claude/settings.local.json"
BACKUP_DIR="${FLATCRAFT_BACKUP_DIR:-$HOME/.flatcraft-backups}"

# Аргументи: щонайбільше один режим і щонайбільше один --host. Невідоме чи
# повторене — відмова: `--replace --check` мовчки виконав би --replace (рецензія PR #141).
MODE="" HOST=t470 host_set=0
while (($#)); do
  case "$1" in
    --check | --replace | --print) [[ -z "$MODE" ]] || { MODE=bad; break; }; MODE="$1" ;;
    --host)
      if ((host_set)) || [[ "${2:-}" != a8 && "${2:-}" != t470 ]]; then MODE=bad; break; fi
      HOST="$2" host_set=1
      shift ;;
    *) MODE=bad; break ;;
  esac
  shift
done
[[ "$MODE" == --print && "$HOST" != a8 ]] && MODE=bad
if [[ "$MODE" == bad ]]; then
  echo "використання: $(basename "$0") [--check | --replace] [--host a8|t470] | --print --host a8" >&2
  exit 2
fi
WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# Хуки профілю: лічильник натискань (log-permission-request.sh, подія
# PermissionRequest) і охорона руйнівних команд (guard-destructive.sh, подія
# PreToolUse, #216). Хук виконується БЕЗ
# жодного кліку, тож він сильніший за будь-який дозвіл: якби він запускав файл
# із репозиторію, оркестратор, відредагувавши той файл, отримав би автоматичне
# виконання будь-чого в обхід заборон. Тому:
#   - запускається копія поза репо, у HOOKS_DIR, з правами 555;
#   - профіль забороняє її правити (REQUIRED_DENY нижче);
#   - джерело копії — НЕ робоче дерево, а файл у коміті, на який ЗАРАЗ указує
#     main на origin (SHA з `git ls-remote`, тобто від самого GitHub). Робоче
#     дерево й локальний `origin/main` оркестратор змінює без кліку (Edit,
#     `git fetch .`); main на GitHub — лише через merge yurii. Знайдено
#     рецензією Claude Opus 4.6 через agy 2026-09-23;
#   - --check звіряє кожну копію з тим самим файлом побайтово;
#   - для кожної події дозволена рівно одна команда хука — hook_cmd її файла,
#     дослівно; охорона guard-destructive в профілі обов'язкова.
#
# ЧОГО ЦЕ НЕ ТРИМАЄ — чесно. Профіль дозволяє запускати тести й `pnpm install`,
# а це виконання коду, який оркестратор сам пише. Такий код може переписати
# копію хука (заборона Edit/Write, за документацією, не діє на довільні
# програми; 555 не захищає від того самого користувача). Отже, копія захищена
# від випадкового дрейфу і від розгортання нерецензованого коду, але не від
# рішучого агента. Механічна межа для цього — пісочниця Claude Code
# (sandboxing), рішення yurii.
#
# FLATCRAFT_HOOKS_DIR — лише для тестів; команда хука завжди вказує на $HOME.
HOOKS_DIR="${FLATCRAFT_HOOKS_DIR:-$HOME/.flatcraft/hooks}"
# Подія → файл хука в tools/scripts/ (той самий індекс).
HOOK_EVENTS=(PermissionRequest PreToolUse)
HOOK_FILES=(log-permission-request.sh guard-destructive.sh)
# Змінні середовища сесії (#440). Після `cd` в одній команді основна тека сесії зсувалась, і
# наступні команди йшли не з кореня репо; заборона словами не допомогла (понад десять
# випадків). Із цією змінною Claude Code вертає основну сесію в початкову теку після кожної
# команди Bash (https://code.claude.com/docs/en/env-vars.md). Перелік закритий: `env` діє на
# кожну команду без кліку, а PATH, BASH_ENV чи GIT_SSH_COMMAND запускали б чужий код.
PROFILE_ENV='{"CLAUDE_BASH_MAINTAIN_PROJECT_WORKING_DIR": "1"}'
hook_cmd() { # hook_cmd <файл> — єдина дозволена команда хука для цього файла
  # shellcheck disable=SC2016 # $HOME має розгорнути shell хука, а не цей скрипт
  printf 'bash "$HOME/.flatcraft/hooks/%s"' "$1"
  # Охорона блокує лише кодом 2, а зникла чи зламана копія дає 127/126 — Claude Code
  # пропустив би команду. `|| exit 2` робить будь-який збій блоком (контрприклади
  # Sonnet #218, п.14).
  [[ "$1" != guard-destructive.sh ]] || printf ' || exit 2'
}

# Дозвіл, що пропускає ДОВІЛЬНУ дію: будь-яку команду, будь-яку віддалену
# команду на A8 (префікс ssh обмежує те, що ДО команди, а не ПІСЛЯ — див.
# a8-ro-shell.sh), запис через gh api, merge, креденшали, root, живий Discord.
#
# Будь-який `ssh` — теж: `ssh a8-ro -o ProxyCommand=…` виконує команду ЛОКАЛЬНО
# («executed using the user's shell», man ssh_config), тож обмеження на боці A8
# тут не рятує (рецензія PR #141, Gemini 3.8 Flash, 2026-09-27).
#
# Виняток — рівно три правила черги A8: `ssh a8-ctl status`, `ssh a8-ctl enqueue`
# і `ssh a8-ctl requeue *` (рішення yurii #231 і hart-inbox #32). Ключ a8-ctl на A8
# має forced-command з п'ятьма дієсловами (`a8-ctl.sh`: ще `pause` і `resume` — їх у
# профілі немає, вони йдуть з кліком yurii), тож межу на боці A8 тримає сам A8. А на
# боці T470 параметри ssh читає лише ОДРАЗУ після хоста: коли там стоїть дієслово,
# решта рядка — вже віддалена команда, а не параметри ssh. Тому дієслово в правилі
# дослівне, а `*` — лише після `requeue`; `ssh a8-ctl *` і будь-що з параметром
# перед дієсловом лишаються відмовою. Пробіл після `ssh` — будь-який (`\s`): правило з
# табуляцією теж іде на перевірку (рецензія #343, Hydrogen).
#
# Чого allow-правило НЕ тримає: що дописано ПІСЛЯ `requeue` (`> файл`, `$(…)`, `;`).
# Це тримає хук guard-destructive.sh: команда з `ssh … a8-ctl` проходить, лише якщо весь
# рядок — дозволена форма (рецензії #343).
#
# Шаблон із `*` одразу по імені програми, що сама виконує чи пише довільне:
#   git *            — `git -c alias.x='!…' x`, `-c core.pager=…` (документація
#                      Claude Code: `-c` «makes git run a program you name»);
#   tools/scripts/*  — оркестратор пише новий скрипт без кліку і запускає його
#                      (`*.test.sh` лишається: тести — і є виконання його коду, #134);
#   uv run … *       — будь-яка програма, крім трьох перевірок воркера;
#   pnpm run|exec|dlx, pnpm --filter *, npx — будь-який скрипт чи пакет;
#   sort/jq/cut/… *  — читають будь-який файл, `sort -o` перезаписує;
#   інтерпретатори   — python, node, perl, bash -c тощо.
# У режимі Auto allow-правило ще й ВИМИКАЄ перевірку класифікатором для
# збіжних команд, тож широкий allow знімає захист, а не кліки.
DANGER_RE='^Bash\(\*|^Bash\(\)|^Bash\(ssh\s(?!a8-ctl (status|enqueue)\)$|a8-ctl requeue \*\)$)|^Bash\(git (\*|-c|-C)|^Bash\((bash |sh )?(\./)?tools/scripts/\*\)|^Bash\((bash|sh) (-c|\*)|^Bash\(uv (run|sync)|^Bash\(pnpm( |\))|\.test\.sh|^Bash\(pnpm (--filter \S+ )?(run|exec|dlx) |^Bash\(pnpm --filter \*|^Bash\(npx |^Bash\(npm |^Bash\((pnpx|uvx|bunx|deno|bun) |^Bash\((npm|yarn) (exec|run|x|dlx) |^Bash\(pnpm (\S+ )*(run|exec|dlx|x) |^Bash\((sort|jq|cut|uniq|tr|date|printf|comm|column|awk|sed|tee|xargs|find|env|python3?|node|perl|ruby) |^Bash\(gh api|--force|^Bash\(git push -f|gh pr merge|^Bash\(gh auth|^Bash\(gh secret|^Bash\(gh repo (edit|delete)|^Bash\(sudo|^Bash\(docker|discord|^Bash\(rm |^Bash\(ansible-playbook (?!a8\.yml -i inventory\.a8\.ini --tags verify\)$)|^Read\(//|^Read\(~'

REQUIRED_DENY=(
  'Bash(git push --force:*)'
  'Bash(gh pr merge:*)'
  'Bash(gh auth:*)'
  'Bash(gh secret:*)'
  'Bash(sudo:*)'
  'Edit(CLAUDE.md)'
  'Edit(.github/**)'
  'Edit(infra/**)' # ADR-044 п.5, F1
  'Edit(packages/db/src/migrations/**)'
  'Edit(workers/cad/tests/snapshots/**)'
  'Edit(packages/cad-engine/data/bend-machine-esi.yaml)'
  'Edit(~/.flatcraft/**)'
  # Налаштування сесії змінює лише цей інсталятор (запускає yurii); на A8 — уся .claude/.
  # Відносне правило не закриває налаштувань користувача в ~/.claude (рецензія #462).
  'Edit(.claude/settings*.json)'
  'Edit(~/.claude/settings*.json)'
  'Bash(agy *--dangerously-skip-permissions*)'
  # Push у main найчастішою формою: `git push -u origin main` збігається з allow
  # `git push -u origin *`, а захист гілки на GitHub адмінський токен обходить
  # (enforce_admins вимкнено, замір №7). Рецензія #141, 2026-09-28.
  'Bash(git push * main)'
  'Bash(git push * main *)'
  # Живий Discord (ADR-023): і через кореневий скрипт, і через пакет напряму.
  'Bash(pnpm *discord:apply*)'
  'Bash(pnpm * apply*)'
  # Код гілки PR на T470 не запускається (незалежне ревю 2026-11, №1; рішення yurii
  # 2026-11-10, блок А1): тести, встановлення залежностей і лінтери виконують код і
  # конфігурацію гілки під користувачем, поруч з яким лежать креденшали. Прогін — у CI
  # або в контейнері A8. Заборона, а не «питати»: оркестратор працює без людини поруч,
  # і питання зупинило б цикл, а вартовий режиму Auto пропустив би «звичайний» тест.
  'Bash(pnpm *)'
  'Bash(npx *)'
  'Bash(uv run *)'
  'Bash(bash tools/scripts/*.test.sh)'
)

# Лише для --host a8 (S3b). Секрети orchestrator недосяжні для моделі кроку: Read
# deny стає забороною читання на рівні ОС для кожної команди в пісочниці, Edit deny —
# забороною запису. Шлях з // — абсолютний; /шлях у правилі Read/Edit означав би
# шлях ВІД КОРЕНЯ ПРОЄКТУ (документація Claude Code), тож `Read(/proc/**)` не
# закрив би /proc. Клон — лише читання: пісочниця за замовчуванням дає писати в
# cwd, а модель пише лише в ~/outbox (allow у накладці).
# shellcheck disable=SC2088 # ~ — частина правила Claude Code, не шлях для shell
# Шляхи — явні //home/orchestrator/…: чи розгортає Claude Code `~/` у забороні на
# рівні ОС, не виміряно (рецензія #355, п.7).
A8_SECRETS=('//home/orchestrator/.config/hart-app/**' '//home/orchestrator/.claude/**' '//home/orchestrator/.claude.json'
  '//home/orchestrator/.claude-oauth-token' '//home/orchestrator/.gemini/**' '//etc/a8/orchestrator-ctl/**')
# Копії хуків — у ~orchestrator/.flatcraft: хуки з root-файла виконуються звідти (рецензія
# дельти #355, блокер) — явний абсолютний шлях, як для секретів.
REQUIRED_DENY_A8=('Read(//proc/**)' 'Edit(.claude/**)' 'Edit(tools/scripts/**)' 'Edit(//home/orchestrator/hart/**)'
  'Edit(//home/orchestrator/.flatcraft/**)')
for _s in "${A8_SECRETS[@]}"; do REQUIRED_DENY_A8+=("Read($_s)" "Edit($_s)"); done
for _v in cat head tail less; do
  for _f in hart-app .claude .gemini orchestrator-ctl /proc/; do REQUIRED_DENY_A8+=("Bash($_v *$_f*)"); done
done
# Двері S3b′, яким потрібні секрети: лише вони йдуть поза пісочницею — рівно цей набір.
# Лише ті, що вже лежать у libexec (рецензія #357 на bc3fd80, п.2): orch-gh.sh додасть
# S3b′-2, agy-call.sh — свій крок; кожен разом із копією в ролі.
A8_DOORS=(/usr/local/libexec/a8-orch/orch-queue.sh)

# Правила з `*` — лише ПЕРЕВІРЕНІ форми. Шаблон ловить відомі небезпечні форми,
# але перелік обходів нескінченний: після DANGER_RE рецензія #141 знайшла ще
# `pnpx *`, `uvx *`, `npm exec|run *`, `bash tools/scripts/*.sh`, `pnpm -F * exec *`.
# Тому навпаки: будь-яке правило з `*`, якого тут немає дослівно, — відмова.
# Нова широка форма потребує PR саме в цей перелік — окремий, помітний крок, а не
# рядок серед десятків у профілі. Правила без `*` перевіряє лише DANGER_RE.
WILDCARD_OK=(
  'Bash(git status *)'
  'Bash(git log *)'
  'Bash(git diff *)'
  'Bash(git show *)'
  'Bash(git fetch *)'
  'Bash(git rev-parse *)'
  'Bash(git ls-remote *)'
  'Bash(git branch --list *)'
  'Bash(git worktree list *)'
  'Bash(git worktree add *)'
  'Bash(git switch *)'
  'Bash(git add *)'
  'Bash(git commit *)'
  'Bash(git push -u origin *)'
  'Bash(gh pr view *)'
  'Bash(gh pr list *)'
  'Bash(gh pr checks *)'
  'Bash(gh pr diff *)'
  'Bash(gh pr create --draft *)'
  'Bash(gh run list *)'
  'Bash(gh run view *)'
  'Bash(gh issue view *)'
  'Bash(gh issue list *)'
  'Bash(bash tools/scripts/a8-report.sh -o *)'
  'Bash(ssh a8-ctl requeue *)'
  'Bash(agy -p *)'
  'Bash(bash tools/scripts/check-agy-scope.sh *)'
  'Bash(tools/scripts/check-agy-scope.sh *)'
  'Bash(bash ~/.flatcraft/hooks/log-permission-request.sh --count *)'
  'Edit(//home/orchestrator/outbox/**)' # A8: єдина тека, куди пише модель кроку (S3b)
  # A8, S3b′: інструменти — лише копії root у libexec. Двері (поза пісочницею) з `*`
  # сюди не входять, доки хук не тримає їх «цілим рядком» (S3b′-3, рецензія #357, п.2):
  # allow з `*` бачить лише початок рядка.
  'Bash(/usr/local/libexec/a8-orch/check-agy-scope.sh *)'
)

# Порівняння в самому bash, без `printf … | grep -q`: grep -q виходить на першому
# збігу, printf отримує SIGPIPE, і з pipefail «знайдено» перетворювалось на «не
# знайдено» — перевірене правило зрідка ставало небезпечним. Знайшли мутаційні
# прогони сценарію 28 під паралельним навантаженням: 8 хибних відмов на 320 викликів.
wildcard_ok() { # wildcard_ok <правило> — 0, якщо правило є в переліку дослівно
  local w
  for w in "${WILDCARD_OK[@]}"; do [[ "$w" == "$1" ]] && return 0; done
  return 1
}

danger_in() { # danger_in <файл> — друкує небезпечні дозволи (порожньо = чисто)
  jq -r '.permissions.allow // [] | .[]' "$1" | while IFS= read -r rule; do
    if grep -qP "$DANGER_RE" <<<"$rule"; then
      echo "$rule"
    elif [[ "$rule" == *'*'* ]] && ! wildcard_ok "$rule"; then
      echo "$rule"
    fi
  done
}

env_extra() { # env_extra <файл> — назви змінних env поза профілем. Без значень: там бувають секрети
  # env не об'єкт — назв немає: на T470 це відмова нижче, на A8 — «НЕ ВСТАНОВЛЕНО» (рецензія #462).
  jq -r --argjson e "$PROFILE_ENV" '(if (.env | type) == "object" then .env else {} end | keys) - ($e | keys) | .[]' "$1"
}

[[ -f "$PROFILE" ]] || { echo "відмова: немає $PROFILE" >&2; exit 2; }
jq -e 'type == "object"' "$PROFILE" >/dev/null || { echo "відмова: профіль не є JSON-об'єктом" >&2; exit 2; }
if [[ "$HOST" == a8 ]]; then
  OVERLAY="$ROOT/.claude/settings.orchestrator.a8.json"
  jq -e 'type == "object"' "$OVERLAY" >/dev/null 2>&1 || { echo "відмова: немає чи не JSON-об'єкт $OVERLAY" >&2; exit 2; }
  # Списки дозволів — об'єднання; sandbox — лише з накладки. additionalDirectories
  # профілю T470 (~/hart-wt) на A8 не переходять: модель пише лише в ~/outbox
  # (рецензія #355, п.6). Allow T470 на A8 (S3b′): правила лише для T470 (ssh a8-ctl —
  # тепер двері orch-queue.sh; a8-report, ansible, agy напряму — логін agy поза
  # пісочницею лише через agy-call.sh; запис git і PR — модель у клон не пише,
  # рецензія #355 Neon F3) прибираються; `bash tools/scripts/X` і `tools/scripts/X` →
  # копія root у libexec. Скрипт у клоні модель могла б змінити й виконати — у libexec
  # вона не пише.
  jq -s '.[0] as $b | .[1] as $o | $b
    | del(.permissions.additionalDirectories)
    | .permissions.allow |= (map(select(test("^Bash\\((ssh a8-ctl|bash tools/scripts/a8-report\\.sh|ansible-playbook |agy -p |git (add|commit|push|switch|worktree add) |gh pr create )") | not)
        | sub("^Bash\\((bash )?tools/scripts/"; "Bash(/usr/local/libexec/a8-orch/")))
    | .permissions = reduce ((($o.permissions // {}) | keys)[]) as $k ((.permissions // {});
        .[$k] = ((.[$k] // []) + $o.permissions[$k] | unique))
    | .sandbox = $o.sandbox' "$PROFILE" "$OVERLAY" >"$WORK_DIR/profile.a8.json"
  PROFILE="$WORK_DIR/profile.a8.json"
  left="$(jq -r '.permissions.allow // [] | .[] | select(contains("tools/scripts/"))' "$PROFILE")"
  if [[ -n "$left" ]]; then
    echo "відмова: у профілі A8 allow на скрипт поза libexec — модель могла б його змінити й виконати:" >&2
    printf '  ✗ %s\n' "$left" >&2
    exit 1
  fi
fi

bad="$(danger_in "$PROFILE")"
if [[ -n "$bad" ]]; then
  echo "відмова: у профілі небезпечні дозволи — локальний файл не змінено:" >&2
  printf '  ✗ %s\n' "$bad" >&2
  exit 1
fi
missing=()
required=("${REQUIRED_DENY[@]}")
[[ "$HOST" == a8 ]] && required+=("${REQUIRED_DENY_A8[@]}")
for d in "${required[@]}"; do
  jq -e --arg d "$d" '(.permissions.deny // []) | index($d) != null' "$PROFILE" >/dev/null || missing+=("$d")
done
if ((${#missing[@]})); then
  echo "відмова: у профілі бракує обов'язкових заборон — локальний файл не змінено:" >&2
  printf '  ✗ %s\n' "${missing[@]}" >&2
  exit 1
fi

if [[ "$HOST" == a8 ]] && ! jq -e '.sandbox as $s
    | ($s | type) == "object" and $s.enabled == true and $s.failIfUnavailable == true
      and $s.allowUnsandboxedCommands == false and $s.autoAllowBashIfSandboxed == false
      and (($s.excludedCommands // []) | sort) == ($ARGS.positional | map(. + " *") | sort)' \
    "$PROFILE" --args "${A8_DOORS[@]}" >/dev/null; then
  echo "відмова: пісочниця профілю A8 не така, як вимагає S3b — enabled і failIfUnavailable true, allowUnsandboxedCommands і autoAllowBashIfSandboxed false, excludedCommands рівно двері S3b′ — локальний файл не змінено" >&2
  exit 1
fi
# Будь-що інше в sandbox — лише послаблення (filesystem.allowWrite, enableWeaker*,
# allowAllUnixSockets…), мережа — точні імена без шаблонів; запис — лише outbox, без
# additionalDirectories (рецензія #355, п.3).
if [[ "$HOST" == a8 ]] && ! jq -e '.sandbox as $s
    | (($s | keys) - ["enabled", "failIfUnavailable", "allowUnsandboxedCommands", "autoAllowBashIfSandboxed", "excludedCommands", "network"]) == []
      and ((($s.network // {}) | keys) - ["allowedDomains"]) == []
      and all(($s.network.allowedDomains // [])[]; test("^[a-z0-9-]+(\\.[a-z0-9-]+)+$"))
      and ((.permissions.additionalDirectories // []) | length) == 0
      and ([(.permissions.allow // [])[] | select(test("^(Edit|Write|MultiEdit|NotebookEdit)\\("))]
           - ["Edit(//home/orchestrator/outbox/**)"]) == []' "$PROFILE" >/dev/null; then
  echo "відмова: профіль A8 послаблює межу — у sandbox лише enabled/failIfUnavailable/allowUnsandboxedCommands/autoAllowBashIfSandboxed/excludedCommands/network.allowedDomains (точні імена), запис лише Edit(//home/orchestrator/outbox/**), без additionalDirectories — локальний файл не змінено" >&2
  exit 1
fi

# Кінцеве `:*` Claude Code читає як стару форму «префікс і будь-які аргументи», а не
# як «двокрапка, далі що завгодно». Тож `Bash(git push * :*)` не забороняв
# `git push origin :гілка` — перевірено справжнім Claude Code 2.1.283 2026-09-28
# (`Bash(echo * :*)` пропустив `echo a :b`, а `Bash(echo * :**)` — ні). Стара форма
# має сенс лише після простого префікса; `*` чи пробіл перед кінцевим `:*` — пастка.
trap_rules="$(jq -r '.permissions | (.allow // []) + (.ask // []) + (.deny // []) | .[]
  | select(test("^Bash\\(.*(\\*|\\s):\\*\\)$"))' "$PROFILE")"
if [[ -n "$trap_rules" ]]; then
  echo "відмова: кінцеве :* після * чи пробілу Claude Code читає як стару форму префікса, а не як двокрапку — правило не діє, як написано (пишіть :** ):" >&2
  printf '  ✗ %s\n' "$trap_rules" >&2
  exit 1
fi

# Будь-який обробник хука, крім команди свого файла для своєї події дослівно, —
# відмова: інший тип (http, prompt, agent), інша команда, невідома подія чи
# команда із дописаним «; щось» однаково виконуються без кліку.
allowed_hooks="$(for i in "${!HOOK_EVENTS[@]}"; do
  jq -n --arg e "${HOOK_EVENTS[$i]}" --arg c "$(hook_cmd "${HOOK_FILES[$i]}")" '{($e): $c}'
done | jq -s 'add')"
foreign="$(jq -r --argjson ok "$allowed_hooks" '
  [(.hooks // {}) | to_entries[] | .key as $e | .value[]? | .hooks[]?
   | select(.type != "command" or .command != $ok[$e] or has("args"))
   | (.command // .url // .prompt // (.type + "?"))] | .[]' "$PROFILE")"
if [[ -n "$foreign" ]]; then
  echo "відмова: у профілі чужий хук — локальний файл не змінено:" >&2
  printf '  ✗ %s\n' "$foreign" >&2
  exit 1
fi
# Охорона руйнівних команд (#216) — обов'язкова, як заборони REQUIRED_DENY: профіль
# без неї тихо повернув би стан, коли заборону обходить інша форма команди.
if ! jq -e --arg c "$(hook_cmd guard-destructive.sh)" '
    [.hooks.PreToolUse[]? | select(.matcher == "Bash") | .hooks[]? | select(.command == $c)]
    | length > 0' "$PROFILE" >/dev/null; then
  echo "відмова: у профілі немає хука PreToolUse (matcher Bash) guard-destructive.sh — локальний файл не змінено" >&2
  exit 1
fi
if ! jq -e --argjson e "$PROFILE_ENV" '.env == $e' "$PROFILE" >/dev/null; then
  echo "відмова: env профілю має бути рівно $PROFILE_ENV — локальний файл не змінено" >&2
  exit 1
fi
# Профіль A8 для root-файла --settings. additionalDirectories на A8 немає (рецензія #355,
# п.6), тож ~/ розгортати нічого — друкується сам профіль.
A8_SETTINGS="${FLATCRAFT_A8_SETTINGS:-/usr/local/libexec/a8-orch/settings.a8.json}" # шов — лише для тестів
a8_print() { jq -S . "$PROFILE"; }
if [[ "$MODE" == --print ]]; then
  a8_print
  exit 0
fi

# Файл хука з коміту, на який зараз указує main на origin. SHA — з ls-remote
# (відповідь самого origin); об'єкти git адресуються вмістом, тож підмінити
# файл за справжнім SHA локально не можна.
HOOK_WANT_DIR="$WORK_DIR/hooks"
mkdir "$HOOK_WANT_DIR"
authentic_hook() { # authentic_hook <шлях у репо> <куди> — файл з origin/main
  # код 1 — немає зв'язку з origin; 3 — зв'язок є, а файла на main ще немає (до merge).
  local sha
  # Без хуків, fsmonitor і ext:: — git тут працює в клоні, як і роль (рецензія #355).
  local G=(git -c core.hooksPath=/dev/null -c core.fsmonitor=false -c protocol.ext.allow=never -C "$ROOT")
  sha="$("${G[@]}" ls-remote origin refs/heads/main 2>/dev/null | cut -f1)"
  [[ "$sha" =~ ^[0-9a-f]{40}$ ]] || return 1
  "${G[@]}" cat-file -e "$sha^{commit}" 2>/dev/null ||
    "${G[@]}" fetch -q --upload-pack=git-upload-pack origin main 2>/dev/null || return 1
  "${G[@]}" show "$sha:$1" >"$2" 2>/dev/null || return 3
}

current='{}'
[[ -f "$LOCAL" ]] && current="$(cat "$LOCAL")"
# Злиття — об'єднання множин у кожному списку. --replace скидає до профілю все,
# що ДАЄ права (allow, additionalDirectories, hooks: саме туди кліки «більше не
# питати» дописують одноразові записи), а все, що ОБМЕЖУЄ (deny, ask), лишає й
# доповнює профілем: власні заборони yurii не зникають мовчки.
# `~/` у additionalDirectories розгортається тут, у локальному файлі: чи розгортає
# його Claude Code сам, документація не каже, а в git абсолютного шляху з іменем
# користувача бути не повинно.
# A8 (рецензія #355, п.2): локальний файл — РІВНО профіль, без злиття з наявним: людини,
# яка прочитала б «⚠», на A8 немає, а defaultMode, disableAllHooks, зайвий allow чи хук
# у локальному файлі інакше лишались би й --check казав би OK. Тому для a8 режим —
# завжди «замінити», а --check вимагає точної рівності.
if [[ "$HOST" == a8 ]]; then current_for_merge='{}'; else current_for_merge="$current"; fi
# Порожній файл jq читає як «нічого» з кодом 0: без цього відмова радила б правити env, якого
# там немає (рецензія #462).
if [[ -z "${current_for_merge//[[:space:]]/}" ]]; then
  echo "відмова: $LOCAL порожній, а має бути JSON-об'єкт; видаліть файл або впишіть {} — нічого не змінено" >&2
  exit 1
fi
# Без цього злиття падало б помилкою типів jq, з якої не видно, що виправляти (рецензії #454).
env_type="$(jq -r 'if .env == null then "object" else (.env | type) end' <<<"$current_for_merge")"
if [[ "$env_type" != object ]]; then
  echo "відмова: env у $LOCAL — $env_type, а має бути об'єкт {\"НАЗВА\": \"значення\"}; виправте або приберіть env — нічого не змінено" >&2
  exit 1
fi
merged="$(jq -s --arg mode "$MODE" --arg home "$HOME" '
  .[0] as $l | .[1] as $p
  | def grants: ["allow", "additionalDirectories"];
  def lists: ["allow", "ask", "deny", "additionalDirectories"];
  def expand: map(if startswith("~/") then $home + .[1:] else . end);
  ($p | .permissions.additionalDirectories |= (if . == null then null else expand end)) as $p
  | $l | .permissions = (($l.permissions // {})
      + (reduce lists[] as $k ({};
          (if $mode == "--replace" and (grants | index($k)) != null
           then ($p.permissions[$k] // [])
           else (($l.permissions[$k] // []) + ($p.permissions[$k] // [])) end | unique) as $v
          | if $v == [] then . else .[$k] = $v end)))
  | if $mode == "--replace" then .permissions |= with_entries(select(.key as $k | (grants | index($k)) == null or ($p.permissions[$k] // null) != null)) else . end
  | if ($p | has("sandbox")) then .sandbox = $p.sandbox else . end
  | .env = (($l.env // {}) + $p.env)
  | if ($p.hooks // {}) == {} then .
    elif $mode == "--replace" then .hooks = $p.hooks
    else .hooks = reduce ($p.hooks | keys[]) as $e (($l.hooks // {});
      .[$e] = (((.[$e] // []) + $p.hooks[$e]) | unique))
    end
' <(printf '%s' "$current_for_merge") "$PROFILE")"

# Порівняння як МНОЖИН. Claude Code дописує новий дозвіл у кінець списку, коли
# yurii тисне «більше не питати», тож порядок у локальному файлі не наш. Перша
# редакція порівнювала з порядком і 2026-09-23 казала «НЕ ВСТАНОВЛЕНО» при
# повністю встановленому профілі.
same_as_sets() { # same_as_sets <json1> <json2>
  local norm='def n: (if .permissions then .permissions |= with_entries(.value |= (if type == "array" then unique else . end)) else . end)
    | (if .hooks then .hooks |= map_values(unique) else . end); n'
  [[ "$(jq -S "$norm" <<<"$1")" == "$(jq -S "$norm" <<<"$2")" ]]
}
# Стан хуків рахується ОДИН раз і до будь-якого запису: без origin нема з чим
# звірити копію, і тоді не змінюємо нічого — ні налаштувань, ні копій.
# hs: none (у профілі хуків немає) | noorigin | notonmain | ok | bad (є missing чи drift).
hs=none hooks_missing=() hooks_drift=() notonmain=""
for i in "${!HOOK_EVENTS[@]}"; do
  jq -e --arg e "${HOOK_EVENTS[$i]}" '(.hooks // {}) | has($e)' "$PROFILE" >/dev/null || continue
  f="${HOOK_FILES[$i]}"
  rc=0
  authentic_hook "tools/scripts/$f" "$HOOK_WANT_DIR/$f" || rc=$?
  if ((rc == 3)); then
    hs=notonmain notonmain="$f"
    break
  elif ((rc != 0)); then
    hs=noorigin
    break
  fi
  hs=ok
  if [[ ! -f "$HOOKS_DIR/$f" ]]; then
    hooks_missing+=("$f")
  elif ! cmp -s "$HOOK_WANT_DIR/$f" "$HOOKS_DIR/$f"; then
    hooks_drift+=("$f")
  fi
done
[[ "$hs" == ok ]] && ((${#hooks_missing[@]} + ${#hooks_drift[@]})) && hs=bad

# Найстаріша версія Claude Code, на якій профіль діє, як написано. До 2.1.282 правило
# з `*` одразу після двокрапки не діє жодною формою, тож `Bash(git push * :**)` не
# забороняє видалення гілки через `:гілка`. Виміряно 2026-09-28 на `echo` з контролем:
# 2.1.280 і 2.1.281 — ні, 2.1.282 (оркестратор на T470) і 2.1.283 — так. Перевіряємо
# CLI з PATH: headless-прогони йдуть через нього. Сесію у VS Code міряє
# `CLAUDE_BIN=… probe-profile-rules.sh`.
MIN_CLAUDE="2.1.282"
old_claude() { # друкує попередження, якщо claude з PATH старіший за MIN_CLAUDE
  local v
  v="$(claude --version 2>/dev/null | grep -oE '^[0-9]+\.[0-9]+\.[0-9]+')" || return 0
  [[ -n "$v" && "$(printf '%s\n%s\n' "$MIN_CLAUDE" "$v" | sort -V | head -1)" != "$MIN_CLAUDE" ]] || return 0
  echo "  ⚠ Claude Code у терміналі — $v, а профіль діє, як написано, з $MIN_CLAUDE: заборона видалення гілки через «:гілка» тут не діє — оновіть: claude update"
}

# root-файл A8: рівно профіль A8 (порівняння JSON, не байтів).
root_ok=1
if [[ "$HOST" == a8 ]]; then
  if [[ ! -f "$A8_SETTINGS" ]] || ! jq -e . "$A8_SETTINGS" >/dev/null 2>&1 ||
    [[ "$(jq -S . "$A8_SETTINGS")" != "$(a8_print)" ]]; then
    root_ok=0
  fi
fi

if [[ "$MODE" == --check ]]; then
  # Небезпечні дозволи в локальному файлі — сказати, а не мовчати, і за будь-якого
  # результату перевірки: перша редакція називала їх лише тоді, коли профіль уже
  # встановлено повністю (рецензія #141).
  risky=""
  [[ -f "$LOCAL" ]] && risky="$(danger_in "$LOCAL")"
  extra_env=""
  [[ -f "$LOCAL" ]] && extra_env="$(env_extra "$LOCAL")"
  warn_risky() {
    if [[ -n "$risky" ]]; then
      echo "  ⚠ у локальному файлі дозволи, що пропускають довільні дії — прибирає --replace:"
      sed 's/^/    • /' <<<"$risky"
    fi
    if [[ -n "$extra_env" ]]; then
      local how="прибираються лише руками"
      [[ "$HOST" != a8 ]] || how="прибирає встановлення без --check"
      echo "  ⚠ у локальному файлі змінні env поза профілем (діють на кожну команду; $how):"
      sed 's/^/    • /' <<<"$extra_env"
    fi
  }
  if same_as_sets "$merged" "$current" && [[ "$hs" == ok || "$hs" == none ]] && ((root_ok)); then
    echo "OK: профіль оркестратора вже в $LOCAL"
    # Інформація, не помилка: скільки дозволів накопичилось понад профіль.
    extra="$(jq -n --argjson l "$current" --slurpfile p "$PROFILE" \
      '(($l.permissions.allow // []) - ($p[0].permissions.allow // [])) | length')"
    ((extra > 0)) && echo "  понад профіль у локальному файлі дозволів: $extra — прибирає --replace"
    warn_risky
    old_claude
    exit 0
  fi
  same_as_sets "$merged" "$current" ||
    echo "НЕ ВСТАНОВЛЕНО: у $LOCAL бракує частини профілю — запустіть без --check" >&2
  ((root_ok)) ||
    echo "НЕ ВСТАНОВЛЕНО: root-файл $A8_SETTINGS (claude -p --settings) немає чи він розійшовся з профілем A8 — його ставить роль A8" >&2
  [[ "$hs" == noorigin ]] && echo "НЕ ПЕРЕВІРЕНО: немає зв'язку з origin — копію хука нема з чим звірити" >&2
  [[ "$hs" == notonmain ]] && echo "НЕ ВСТАНОВЛЕНО: tools/scripts/$notonmain ще немає на main на origin — профіль ставиться після merge" >&2
  for f in ${hooks_missing[@]+"${hooks_missing[@]}"}; do
    echo "НЕ ВСТАНОВЛЕНО: немає копії хука $HOOKS_DIR/$f" >&2
  done
  for f in ${hooks_drift[@]+"${hooks_drift[@]}"}; do
    echo "НЕ ВСТАНОВЛЕНО: копія хука $HOOKS_DIR/$f розійшлась із main на origin — запустіть без --check" >&2
  done
  warn_risky >&2
  old_claude >&2
  exit 1
fi

if [[ "$hs" == noorigin ]]; then
  echo "відмова: не вдалося взяти хуки з main на origin — нічого не змінено" >&2
  exit 2
fi
if [[ "$hs" == notonmain ]]; then
  echo "відмова: tools/scripts/$notonmain ще немає на main на origin — нічого не змінено; встановлення після merge" >&2
  exit 2
fi
for f in ${hooks_missing[@]+"${hooks_missing[@]}"} ${hooks_drift[@]+"${hooks_drift[@]}"}; do
  mkdir -p "$HOOKS_DIR"
  chmod 700 "$HOOKS_DIR"
  dst="$HOOKS_DIR/$f"
  if [[ -f "$dst" ]]; then
    chmod u+w "$dst"
    echo "Хук відновлено з git (копія розійшлась): $dst"
  else
    echo "Хук встановлено: $dst"
  fi
  cp "$HOOK_WANT_DIR/$f" "$dst"
  chmod 555 "$dst"
done

if same_as_sets "$merged" "$current"; then
  echo "Змін немає: профіль уже в $LOCAL"
else
  if [[ -f "$LOCAL" ]]; then
    mkdir -p "$BACKUP_DIR"
    backup="$BACKUP_DIR/settings.local.$(date -u +%Y%m%dT%H%M%SZ).json"
    cp "$LOCAL" "$backup"
    echo "Резервна копія: $backup"
  fi
  printf '%s\n' "$merged" >"$LOCAL.tmp" && mv "$LOCAL.tmp" "$LOCAL"
  added_a=$(($(jq '.permissions.allow | length' <<<"$merged") - $(jq '.permissions.allow // [] | length' <<<"$current")))
  added_d=$(($(jq '.permissions.deny | length' <<<"$merged") - $(jq '.permissions.deny // [] | length' <<<"$current")))
  # На A8 локальний файл — рівно профіль: «додано -N» там не має сенсу (рецензія #357, п.6).
  if [[ "$MODE" == --replace || "$HOST" == a8 ]]; then
    echo "Замінено: дозволи — рівно профіль ($(jq '.permissions.allow | length' <<<"$merged") allow, $(jq '.permissions.deny | length' <<<"$merged") deny) → $LOCAL"
  else
    echo "Додано: дозволів $added_a, заборон $added_d → $LOCAL"
  fi
fi

# Попередження, а не видалення: те, що yurii колись погодив, — його рішення.
old="$(danger_in "$LOCAL")"
if [[ -n "$old" ]]; then
  echo
  echo "⚠ У локальному файлі вже є дозволи, що пропускають довільні дії (CLAUDE.md §6.2)."
  echo "  Заборони профілю мають пріоритет над ними лише там, де збігаються. Варто переглянути:"
  # По рядку на запис: printf з одним багаторядковим аргументом ставив маркер
  # лише перед першим рядком (помічено 2026-09-23).
  sed 's/^/  • /' <<<"$old"
fi
extra_env="$(env_extra "$LOCAL")"
if [[ -n "$extra_env" ]]; then
  echo
  echo "⚠ У локальному файлі є змінні env поза профілем: вони діють на кожну команду сесії."
  echo "  Інсталятор їх не чіпає, навіть із --replace. Якщо якусь ви не додавали — приберіть руками:"
  sed 's/^/  • /' <<<"$extra_env"
fi
