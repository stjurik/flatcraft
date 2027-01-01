#!/usr/bin/env bash
# check-ansible-a8.sh — статичні інваріанти ролі A8 (infra/ansible/roles/a8).
#
# ЧОМУ ЦЕЙ СКРИПТ ІСНУЄ. Перше справжнє застосування ролі на A8 (2026-09-19)
# знайшло три вади ПОСПІЛЬ, і всі три — одного кореня: код був написаний,
# залінтований і змерджений, але жодного разу не виконувався проти живої
# машини. `ansible-lint` жодну з них не бачить: вони семантичні, не
# синтаксичні.
#
#   1. `include_tasks: verify.yml` з `tags: [verify, never]` БЕЗ `apply:`.
#      include динамічний, тож теги діяли лише на сам рядок include — задачі
#      всередині відфільтровувались усі до одної. `--tags verify` давав
#      `ok=2` (Gathering Facts + include) і не перевіряв НІЧОГО.
#   2. `set -o pipefail` у модулі `shell` без bash. /bin/sh в Ubuntu — dash:
#      `/bin/sh: 1: set: Illegal option -o pipefail`.
#   3. Зонд у контейнер рядковою формою `command:` замість `argv:`. Ansible
#      для become загортає команду в `sh -c` НА ХОСТІ, і той шар розкривав
#      `$HOME` і `$p` раніше, ніж вони доходили до `docker run`. V6a падала
#      хибно; V12a була б гіршою — вона б «проходила» з порожнім `$p`,
#      перевіряючи не ті шляхи й не помічаючи цього.
#
# Спільна риса всіх трьох: зелений лінт і мовчазна недієздатність. Саме цей
# клас CLAUDE.md §0 п.6 вимагає закривати механізмом, а не уважністю.
#
# Використання (без аргументів; шляхи — відносно кореня репозиторію):
#   tools/scripts/check-ansible-a8.sh
#   ROOT=/шлях/до/репо tools/scripts/check-ansible-a8.sh
set -euo pipefail

ROOT="${ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
PLAYBOOK="$ROOT/infra/ansible/a8.yml"
ROLE="$ROOT/infra/ansible/roles/a8"
TASKS="$ROLE/tasks"

violations=()

# Інваріант 1 — кожен `include_tasks` з тегами має `apply:`.
#
# Шукаємо рядки `include_tasks` у рядковій формі (`include_tasks: файл.yml`).
# Саме вона не вміє `apply:` — у неї немає місця, куди його покласти. Форма
# з відображенням (`include_tasks:` + `file:` + `apply:`) інваріант виконує.
if [[ -d "$TASKS" ]]; then
  while IFS= read -r hit; do
    [[ -z "$hit" ]] && continue
    violations+=("include_tasks у рядковій формі (теги не дійдуть до задач): $hit")
  done < <(grep -rn -E '^\s*(ansible\.builtin\.)?include_tasks:\s*\S+\.yml\s*$' "$TASKS" || true)
fi

# Інваріант 2 — `set -o pipefail` вимагає bash.
#
# Або play задає `ansible_shell_executable: /bin/bash` (одне місце на всі
# задачі), або кожна задача з pipefail несе `executable:` сама. Перше — те,
# що зроблено; друге лишається допустимим, щоб інваріант не диктував стиль.
# Рахуємо через `grep -o | wc -l`, а не `grep -c` у конвеєрі: під
# `set -euo pipefail` grep без збігів повертає 1 і вбиває скрипт мовчки, тобто
# «нічого не знайдено» ставало б «перевірки не було». Прецедент — цей самий
# скрипт на першому прогоні тесту 2026-09-19.
count_matches() {
  local pattern="$1" path="$2"
  if [[ ! -e "$path" ]]; then
    echo 0
    return 0
  fi
  # `|| true` саме тут, ДО конвеєра: grep без збігів віддає 1, і під pipefail
  # цього досить, щоб функція впала, а скрипт мовчки завершився з exit 1.
  { grep -rhoE "$pattern" "$path" 2>/dev/null || true; } | wc -l | tr -d ' '
}

pipefail_count="$(count_matches 'set -o pipefail' "$TASKS")"
if [[ "$pipefail_count" -gt 0 ]]; then
  play_sets_bash=0
  if [[ -f "$PLAYBOOK" ]] && grep -qE '^[[:space:]]*ansible_shell_executable:[[:space:]]*/bin/bash[[:space:]]*$' "$PLAYBOOK"; then
    play_sets_bash=1
  fi
  executable_count="$(count_matches '^[[:space:]]*executable:[[:space:]]*/bin/bash[[:space:]]*$' "$TASKS")"
  if [[ "$play_sets_bash" -eq 0 && "$executable_count" -lt "$pipefail_count" ]]; then
    violations+=("$pipefail_count задач із 'set -o pipefail', але play не задає ansible_shell_executable: /bin/bash, і лише $executable_count задач мають власний executable. /bin/sh в Ubuntu — dash, pipefail він не знає")
  fi
fi

# Інваріант 3 — виклик контейнера через обгортку йде формою `argv:`.
#
# Ловимо `a8-run-agent` у рядку, що є продовженням рядкової форми модуля
# (`command: >-` / `shell: >-` / просто рядок). В argv-формі шлях до обгортки
# стоїть окремим елементом списку, тобто рядком, що починається з `- `.
if [[ -d "$TASKS" ]]; then
  while IFS= read -r hit; do
    [[ -z "$hit" ]] && continue
    line="${hit#*:}"
    line="${line#*:}"
    # Елемент списку argv — допустимо. Коментар — теж (пояснення, не код).
    # Явний `if`, а не `[[ … ]] && continue`: під `set -e` хибний тест у такій
    # формі повертає 1 і вбиває скрипт, перетворюючи «порушень немає» на
    # мовчазне падіння. Спіймано власним тестом 2026-09-19.
    if [[ "$line" =~ ^[[:space:]]*-[[:space:]] ]]; then
      continue
    fi
    if [[ "$line" =~ ^[[:space:]]*# ]]; then
      continue
    fi
    # Задачі, що обгортку ВСТАНОВЛЮЮТЬ (`src:`/`dest:` у template/copy), її не
    # викликають — для них інваріант не має сенсу.
    if [[ "$line" =~ ^[[:space:]]*(src|dest|path|creates|removes):[[:space:]] ]]; then
      continue
    fi
    # Проза, що ЦИТУЄ команду (напр. підказка в `fail_msg`), — не виклик.
    # Конвенція репозиторію: команда в тексті береться у зворотні лапки, а
    # справжній рядок argv або `command:` їх не містить ніколи. Спіймано на
    # власному хибному спрацюванні 2026-09-19, коли підказка V10b цитувала
    # `a8-run-agent … bash -c printenv`.
    if [[ "$line" == *'`'* ]]; then
      continue
    fi
    violations+=("виклик a8-run-agent НЕ через argv (хостовий sh -c розкриє \$-змінні до docker run): $hit")
  done < <(grep -rn -E 'a8-run-agent' "$TASKS" || true)
fi

# Інваріант 4 — у зонді, що йде в контейнер, немає shell-змінних.
#
# ЧОМУ. `$HOME` у зонді V6a розкривався десь між Ansible і `docker run`: під
# `agent` виходило `/home/agent` замість `/home/agent/container-home`, і зонд
# падав, хоча середовище було справне. Перехід на `argv:` цього НЕ виправив
# (2026-09-19, PR #120) — три незалежні виміри показали, що контейнер, bash і
# тека в порядку, ламався лише текст зонда. Висновок: не з'ясовувати, який шар
# винен, а не пускати змінну в текст узагалі. Потрібне значення вже знає
# Ansible — підставляй його Jinja-літералом; потрібне значення знає лише
# контейнер — читай його `printenv`, без `$`.
#
# Інваріант 3 цього не ловив: він перевіряє ФОРМУ виклику, а не вміст зонда.
# Вікно — від рядка з `a8-run-agent` до `register:`, яким тут закінчується
# кожна така задача.
if [[ -d "$TASKS" ]]; then
  while IFS= read -r hit; do
    [[ -z "$hit" ]] && continue
    violations+=("shell-змінна в зонді до контейнера (значення може не доїхати): $hit")
  done < <(
    {
      find "$TASKS" -name '*.yml' -print0 2>/dev/null |
        xargs -0 awk '
          /^- name:/                        { inprobe = 0 }
          /a8-run-agent/ && $0 !~ /^[[:space:]]*#/ { inprobe = 1; next }
          inprobe && /^[[:space:]]*register:/ { inprobe = 0 }
          inprobe && /\$/ && $0 !~ /^[[:space:]]*#/ { print FILENAME ":" FNR ":" $0 }
        ' 2>/dev/null || true
    }
  )
fi

# Інваріант 5 — зонд у контейнер не викликає login-shell.
#
# ЧОМУ. `bash -lc` читає /etc/profile, а той ПЕРЕЗАДАЄ PATH: `-e PATH=…`, який
# передає a8-run-agent разом із `node_modules/.bin`, зникає цілком. Виміряно
# парою з контролем 2026-09-19, різниця в одному символі:
#   bash -lc printenv → PATH=/usr/local/bin:/usr/bin:/bin:/usr/local/games:…
#   bash -c  printenv → PATH=/home/agent/hart/node_modules/.bin:/usr/local/sbin:…
# Через це V10 падала при справному середовищі: lefthook лежав на місці, а
# зонд дивився в інший PATH. Клас той самий, що й з `$` у зонді: текст зонда
# ламає вимір, а виглядає це як поломка середовища.
if [[ -d "$TASKS" ]]; then
  while IFS= read -r hit; do
    [[ -z "$hit" ]] && continue
    violations+=("login-shell у зонді до контейнера (перезадасть PATH із /etc/profile): $hit")
  done < <(
    {
      find "$TASKS" -name '*.yml' -print0 2>/dev/null |
        xargs -0 awk '
          /^- name:/                        { inprobe = 0 }
          /a8-run-agent/ && $0 !~ /^[[:space:]]*#/ { inprobe = 1; next }
          inprobe && /^[[:space:]]*register:/ { inprobe = 0 }
          inprobe && /^[[:space:]]*-[[:space:]]*-[a-z]*l[a-z]*c?[[:space:]]*$/ && $0 !~ /^[[:space:]]*#/ { print FILENAME ":" FNR ":" $0 }
        ' 2>/dev/null || true
    }
  )
fi

# Інваріант 6 — обгортка контейнера питає guard'а `check-run`, а не `check`.
#
# ЧОМУ. `check` гейтить НАБІР задачі: kill switch + денний ліміт + пауза після
# трьох падінь. Обгортка ж стартує контейнер, і демон кличе її кілька разів на
# одну задачу (залежності, перевірка хука, агент, оракул приймання). Лічильник
# інкрементується після запуску агента, тож на останній дозволеній задачі дня
# `check` в обгортці відмовляв би кодом 11 УСІМ наступним викликам — і демон
# записував би це як червоний оракул, тобто звинувачував агента у вичерпаному
# ліміті. Прогін 2026-09-20 показав це як «падінь поспіль 2 з 3» у виводі
# ручного виклику обгортки; ціна помилки — задача, виконана правильно і
# відхилена машиною.
#
# Інваріант статичний, бо тестом його не дістати: a8-tick.test.sh підміняє
# обгортку заглушкою, і справжній шаблон там не виконується жодного разу.
RUNNER_TPL="$ROLE/templates/a8-run-agent.sh.j2"
if [[ -f "$RUNNER_TPL" ]]; then
  while IFS= read -r hit; do
    [[ -z "$hit" ]] && continue
    violations+=("обгортка кличе 'a8-guard check' замість 'check-run' (ліміт задач відмовить оракулу кодом 11): $hit")
  done < <(grep -nE '^[^#]*a8-guard[[:space:]]+check([[:space:]]|$)' "$RUNNER_TPL" || true)
fi

# Інваріант 7 — verify.yml не судить про машину за змінною play'ю.
#
# ЧОМУ. Це третя редакція однієї й тієї самої вади за добу 2026-09-20:
#   1. V11 був `debug`, що друкував «креденшал встановлено», прочитавши змінну,
#      яку йому передали — одразу після червоного застосування, де ключ НЕ
#      встановився;
#   2. V11 навчили читати файл, але ГІЛКУВАВСЯ він і далі по
#      `a8_push_credential_kind`. `--tags verify` без `-e` брав дефолт і
#      повідомляв «КРЕДЕНШАЛА НА PUSH НЕМАЄ», тоді як у `a8.env` на машині
#      стояло `deploy_key` і ключ лежав на місці.
# Спільне в обох: перевірка описувала намір оператора, а видавала за стан
# машини. Найдорожчий клас у цьому проєкті — не «не працює», а «звітує, що
# працює».
#
# Правило: у verify.yml імені `a8_push_credential_kind` немає взагалі — ані в
# умовах, ані в текстах повідомлень. Вид креденшала здобувається читанням
# `a8.env` з машини (факт `a8_v_push_kind`). Заборона на згадку в тексті теж
# навмисна: повідомлення, що цитує змінну play'ю, читається як факт про машину.
VERIFY_TASKS="$TASKS/verify.yml"
if [[ -f "$VERIFY_TASKS" ]]; then
  while IFS= read -r hit; do
    [[ -z "$hit" ]] && continue
    violations+=("verify.yml згадує a8_push_credential_kind — перевірка мусить читати стан З МАШИНИ (a8_v_push_kind): $hit")
  done < <(grep -n 'a8_push_credential_kind' "$VERIFY_TASKS" || true)
fi

# Інваріант 8 — булеву змінну ролі не можна вживати в умові без `| bool`.
#
# ЧОМУ. `-e a8_egress_enforce=true` з командного рядка передає РЯДОК, а не
# булеан. Далі поведінка залежить від версії ansible-core, і обидві погані:
#
#   ansible-core 2.19+ : `when: a8_egress_enforce` → помилка
#       «Conditional result (True) was derived from value of type 'str'»
#       (спостережено на A8 2026-09-21, застосування впало посередині);
#   ansible-core 2.16  : помилки НЕМАЄ, рядок "false" істинний, і задача
#       виконується. Виміряно локально тим самим днем:
#           -e flag=false →  OLD_FIRED, OLD_STATE=started
#                            NEW_STATE=stopped   (з `| bool`)
#
# Друга гілка страшніша: `-e a8_tick_timer_enabled=false` не вимкнув би
# таймер, а ЗАПУСТИВ його, мовчки. Прапорець, що робить протилежне до
# написаного, — найдорожчий клас у цьому проєкті.
#
# Правило: ім'я булевої змінної (тієї, що в defaults оголошена як true/false)
# в умові мусить мати `| bool`. У текстах повідомлень — можна й навіть краще
# без нього: там показують те, що передали.
BOOL_DEFAULTS="$ROLE/defaults/main.yml"
if [[ -f "$BOOL_DEFAULTS" && -d "$TASKS" ]]; then
  while IFS= read -r var; do
    [[ -z "$var" ]] && continue
    while IFS= read -r hit; do
      [[ -z "$hit" ]] && continue
      line="${hit#*:}"
      line="${line#*:}"
      [[ "$line" =~ ^[[:space:]]*# ]] && continue
      # `| bool` одразу після імені — інваріант виконано.
      if [[ "$line" =~ $var[[:space:]]*\|[[:space:]]*bool ]]; then
        continue
      fi
      violations+=("булева змінна '$var' в умові без '| bool' (рядок із -e зламає або інвертує): $hit")
    done < <(
      {
        grep -rnE "when:.*\\b$var\\b" "$TASKS" || true
        grep -rnE "^[[:space:]]*-[[:space:]]+(not[[:space:]]+)?\\(?$var\\)?[[:space:]]*$" "$TASKS" || true
        grep -rnE "if[[:space:]]+$var\\b" "$TASKS" || true
        # ШАБЛОНИ теж. `{% if a8_egress_enforce %}` у .j2 має ту саму ваду:
        # рядок "false" у Jinja істинний, тож при `-e …=false` відрендерився б
        # код, що ПОВЕРТАЄ правила примусу кожні 30 хв. Перша редакція
        # інваріанта дивилась лише в tasks/ і цю міну не бачила.
        grep -rnE "\\{%-? *if +$var\\b" "$ROLE/templates" 2>/dev/null || true
      }
    )
    # `grep -oE … -P` — два матчери одночасно, і grep на це відповідає
    # «conflicting matchers specified». Список змінних виходив порожній, тобто
    # інваріант «проходив», не виконавшись жодного разу. Спіймано власним
    # прогоном 2026-09-21 — і це рівно той клас, який цей файл ловить у ролі.
  done < <(sed -nE 's/^(a8_[a-z_]+): *(true|false) *(#.*)?$/\1/p' "$BOOL_DEFAULTS")
fi

# Інваріант 9 — образ агента несе всі системні бібліотеки runtime-стадії воркера.
#
# ЧОМУ. `uv sync` ставить Python-пакети, але не .so, яких потребує cadquery-ocp.
# Образ агента їх не мав, і оракул воркера на A8 давав rc=2 (handoff 2026-09-23
# §2 п.1): агент не міг довести жодної задачі в workers/cad. Живу поведінку
# доводить V18 у verify.yml, але лише після застосування ролі на машині. Тут —
# те, що CI може довести до merge: перелік у образі агента не відстає від
# еталона. Еталоном є сам cad-worker.Dockerfile, а не список, переписаний сюди:
# інакше нова бібліотека воркера лишилась би непоміченою.
#
# Порожній або відсутній еталон — теж порушення. Якщо файла немає або розбір
# нічого не знайшов (стадію перейменовано, формат змінився), інваріант інакше
# «проходив» би, не виконавшись, — той самий клас, що з grep в інваріанті 8.
# Перша редакція мовчки пропускала відсутні файли; знайшов рецензент (agy,
# Gemini 3.8 Flash, PR #142).
CAD_DOCKERFILE="$ROOT/infra/docker/cad-worker.Dockerfile"
AGENT_DOCKERFILE="$ROLE/files/agent.Dockerfile"
# apt_packages <файл> <регекс рядка FROM стадії> — пакети КОЖНОЇ інструкції
# `apt-get install` у цій стадії: від `install` до найближчого `&&`. Архітектура
# (`імʼя:amd64`) і пін версії (`імʼя=версія`) відкидаються, ім'я лишається.
apt_packages() {
  awk -v stage="$2" '
    $0 ~ stage { in_stage = 1; next }
    in_stage && /^FROM / { exit }
    in_stage && /apt-get install/ { grab = 1; sub(/.*apt-get install/, "") }
    grab {
      n = split($0, t, /[ \t\\]+/)
      for (i = 1; i <= n; i++) {
        if (t[i] == "&&") { grab = 0; break }
        if (t[i] ~ /^[a-z0-9][a-z0-9.+-]+(:[a-z0-9-]+)?(=[^ ]*)?$/) { sub(/[:=].*/, "", t[i]); print t[i] }
      }
    }' "$1" | sort -u
}
if [[ ! -f "$CAD_DOCKERFILE" || ! -f "$AGENT_DOCKERFILE" ]]; then
  violations+=("немає $CAD_DOCKERFILE або $AGENT_DOCKERFILE — паритет образу агента не перевірено")
else
  cad_pkgs="$(apt_packages "$CAD_DOCKERFILE" '^FROM .* AS runner$')"
  agent_pkgs="$(apt_packages "$AGENT_DOCKERFILE" '^FROM node:')"
  if [[ -z "$cad_pkgs" ]]; then
    violations+=("не знайдено жодного пакета в runtime-стадії (FROM … AS runner) $CAD_DOCKERFILE — паритет образу агента не перевірено")
  elif [[ -z "$agent_pkgs" ]]; then
    violations+=("в $AGENT_DOCKERFILE не знайдено apt-get install у стадії FROM node: — стадію перейменовано або бібліотек немає")
  else
    missing="$(comm -23 <(printf '%s\n' "$cad_pkgs") <(printf '%s\n' "$agent_pkgs") | tr '\n' ' ')"
    if [[ -n "${missing// /}" ]]; then
      violations+=("в образі агента ($AGENT_DOCKERFILE) бракує бібліотек runtime-стадії воркера: ${missing% } — оракул workers/cad на A8 впаде (rc=2, handoff 2026-09-23 §2 п.1)")
    fi
  fi
fi

# Інваріант 9а — у образі агента є python-модулі, які вимагають тести приймання.
#
# ЧОМУ. Тест приймання без свого модуля виходить кодом 2, а acceptance.test.sh ганяє
# ВСЮ теку: один новий тест робить червоним оракул кожної задачі на A8. У CI модулі є,
# тож там цього не видно (30.12.2026, #460 після #395: три спроби двох моделей).
# Еталон — передполітна перевірка самих тестів: `python3 -c 'import a, b'`. Модуль a
# мусить бути пакетом python3-a. Теки немає (фікстури тесту) — перевіряти нічого.
if [[ -d "$ROOT/tools/acceptance" && -f "$AGENT_DOCKERFILE" ]]; then
  agent_pkgs="$(apt_packages "$AGENT_DOCKERFILE" '^FROM node:')"
  while IFS= read -r mod; do
    [[ -z "$mod" ]] && continue
    grep -qxF "python3-$mod" <<<"$agent_pkgs" ||
      violations+=("тест приймання вимагає python-модуль $mod, а в $AGENT_DOCKERFILE немає python3-$mod — acceptance.test.sh на A8 упаде для кожної задачі")
  done < <(sed -nE "s/^[^#]*python3 -c 'import ([A-Za-z0-9_, ]+)'.*/\1/p" "$ROOT"/tools/acceptance/*.test.sh 2>/dev/null | tr -d ' ' | tr ',' '\n' | sort -u)
fi

# Інваріант 10 — образ збирається в мережі хоста, агент працює без неї.
#
# ЧОМУ. Egress-allowlist — це DROP у ланцюзі DOCKER-USER для всього, що йде з
# мосту docker0 не до адрес набору. BuildKit у dockerd виконує RUN-кроки збірки
# на тому самому мості, тож фільтр, що охороняє агента, різав і збірку образу:
# 2026-09-28 `apt-get update` з agent.Dockerfile не дістав deb.debian.org
# (connection timed out), образу не стало, і впали всі перевірки, що запускають
# контейнер (V6a у контролі й після застосування). Збірку робить роль від root
# з Dockerfile'а в git, а не агент; allowlist охороняє агента під час роботи.
#
# Три частини, і дві останні важливіші за першу:
#   а) кожен `docker build` у задачах ролі (з підтеками) несе `--network host`,
#      і це ОСТАННЄ значення `--network` у команді: повторений прапорець бере
#      останнє (`--network host --network bridge` — це bridge);
#   б) у шаблонах і файлах ролі — насамперед в обгортці a8-run-agent, єдиному місці, де
#      описано `docker run`, — немає `--network`/`--net` з БУДЬ-яким значенням.
#      Не лише `host`: мережа з `docker network create` має власний міст br-…,
#      а правила примусу стоять на одному мості, тож агент на ній вийшов би
#      з-під фільтра так само, як із `host`. І обгортку ставить саме цей
#      шаблон — інакше перевірка шаблону нічого б не доводила;
#   в) міст фільтра (`a8_egress_bridge`) — той самий, куди docker кладе
#      контейнер без `--network`: docker0, якщо daemon.json не задає "bridge".
#      Інакше агент без жодного прапорця опинився б поза фільтром.
# Дірки в а), б) і в) знайшли рецензенти PR #147. agy, Gemini 3.8 Flash: останнє
# значення, підтеки tasks/, `--net""work`, "bridge" у daemon.json, обгортка не з
# шаблону. Окрема сесія Claude: дві збірки в блоці `|`, підтеки templates/,
# host_vars.
# Жодного `docker build` у задачах, обгортки немає або в ній немає `docker run` —
# теж порушення: інакше інваріант «проходив» би, не виконавшись (той самий клас,
# що в інваріантах 8 і 9). Збірку модулем замість команди доведеться описати
# тут заново — це свідомо; `docker compose build` прапорця `--network` не має,
# тож теж червоніє.
#
# Задачу читаємо цілою, від `- name:` до наступного: рядкова форма (`command: >-`)
# і argv-форма (`- docker` / `- build` / `- --network` / `- host`) після
# склеювання рядків дають той самий текст. Збірка — `docker … build`, де між ними
# будь-які слова без `:` (`buildx`, `image`, `compose -f x.yml`); двокрапка —
# це вже наступний ключ задачі. Не рахуються коментарі й сама назва
# задачі: «Build … with --network host» у назві прапорцем не є. Команди в одній
# задачі ділимо на `&&`, `||`, `; ` і на рядки блоку `|` (там кожен рядок —
# окрема команда, на відміну від `>-`) — прапорець мусить стояти в команді
# збірки, а не в сусідній. Лапки навколо значення (`--network "host"`) не розпізнаються —
# це хибне порушення, безпечний бік; пишіть без лапок.
task_files=()
if [[ -d "$TASKS" ]]; then
  while IFS= read -r f; do task_files+=("$f"); done < <(find "$TASKS" -type f \( -name '*.yml' -o -name '*.yaml' \) | sort)
fi
build_report="BUILDS 0 RUNNERS 0"
if [[ ${#task_files[@]} -gt 0 ]]; then
  build_report="$(awk '
    function check(seg,   rest, val) {
      if (seg !~ / docker( [^ :]+)* build( |$)/) return
      builds++
      sub(/.* docker( [^ :]+)* build( |$)/, " ", seg)
      val = ""
      rest = seg
      while (match(rest, / --network[ =][^ ]*/)) {
        val = substr(rest, RSTART, RLENGTH)
        rest = substr(rest, RSTART + RLENGTH)
      }
      sub(/^ --network[ =]/, "", val)
      if (val != "host") print "NOHOST " file ":" start
    }
    function flush(   n, i, segs) {
      inlit = 0
      if (text ~ / dest: \/usr\/local\/bin\/a8-run-agent( |$)/) {
        runners++
        if (text !~ / src: a8-run-agent\.sh\.j2( |$)/) print "RUNNERSRC " file ":" start
      }
      n = split(text, segs, /&&|\|\||; |;$/)
      for (i = 1; i <= n; i++) check(" " segs[i])
      text = ""
    }
    FNR == 1 { flush() }
    /^[ \t]*- name:/ { flush(); file = FILENAME; start = FNR; next }
    /^[ \t]*#/ { next }
    {
      match($0, /^[ \t]*/); ind = RLENGTH
      if (inlit && ind <= litind && $0 !~ /^[ \t]*$/) inlit = 0
      line = $0; sub(/^[ \t]*(-[ \t]+)?/, "", line); gsub(/[ \t]+/, " ", line)
      text = text (inlit ? " ; " : " ") line
      if ($0 ~ /:[ \t]*\|[-+]?[ \t]*$/) { inlit = 1; litind = ind }
    }
    END { flush(); print "BUILDS " builds + 0 " RUNNERS " runners + 0 }
  ' "${task_files[@]}")"
fi
while IFS= read -r hit; do
  [[ -z "$hit" ]] && continue
  violations+=("docker build без --network host останнім значенням (увімкнений примус egress відріже apt-get у збірці, образу не буде; пишіть --network host без лапок): ${hit#NOHOST }")
done < <(grep '^NOHOST ' <<<"$build_report" || true)
while IFS= read -r hit; do
  [[ -z "$hit" ]] && continue
  violations+=("обгортку ставить не шаблон a8-run-agent.sh.j2 — перевірка шаблону нічого не доводить: ${hit#RUNNERSRC }")
done < <(grep '^RUNNERSRC ' <<<"$build_report" || true)
if [[ "$build_report" == *"BUILDS 0 "* ]]; then
  violations+=("у $TASKS немає жодного 'docker build' — мережу збірки образу агента не перевірено")
fi
if [[ "$build_report" == *"RUNNERS 0"* ]]; then
  violations+=("у $TASKS немає задачі з 'dest: /usr/local/bin/a8-run-agent' — не видно, звідки береться обгортка")
fi
if [[ ! -f "$RUNNER_TPL" ]]; then
  violations+=("немає обгортки $RUNNER_TPL — мережу контейнера агента не перевірено")
elif ! grep -qE '^[^#]*docker[[:space:]]+run([[:space:]]|$)' "$RUNNER_TPL"; then
  violations+=("в обгортці $RUNNER_TPL не знайдено 'docker run' — мережу контейнера агента не перевірено")
fi
# Шукаємо в усьому, що роль кладе на хост: templates/ і files/ з підтеками
# (Ansible бере `src: helpers/x.sh.j2`). Підтеки знайшла окрема сесія Claude,
# PR #147.
if [[ -d "$ROLE/templates" || -d "$ROLE/files" ]]; then
  while IFS= read -r hit; do
    [[ -z "$hit" ]] && continue
    violations+=("шаблон чи файл ролі задає мережу контейнера (агент вийде з-під egress-фільтра): $hit")
  done < <(
    # Знімаємо лише те, що точно не дійде до docker: рядок-коментар, `` `# …` ``
    # посеред команди і Jinja-коментар `{# … #}` в одному рядку. Коментар у
    # кінці рядка коду НЕ знімаємо: ` #` усередині лапок коментарем не є, і
    # зрізання ховало б прапорець після нього. Потім прибираємо лапки й `\`:
    # bash склеює `--net""work` і `--net\work` у `--network`.
    find "$ROLE/templates" "$ROLE/files" -type f 2>/dev/null | sort | while IFS= read -r f; do
      sed -E -e 's/^[[:space:]]*#.*$//' -e 's/`#[^`]*`//g' -e 's/\{#.*#\}//g' -e "s/[\"'\\\\]//g" "$f" |
        grep -nE -e '--net(work)?([[:space:]=]|$)' | sed "s|^|$f:|" || true
    done
  )
fi
DAEMON_TPL="$ROLE/templates/daemon.json.j2"
docker_bridge="docker0"
if [[ -f "$DAEMON_TPL" ]] && grep -q '"bridge"' "$DAEMON_TPL"; then
  docker_bridge="$(sed -nE 's/.*"bridge"[[:space:]]*:[[:space:]]*"([^"]*)".*/\1/p' "$DAEMON_TPL" | tail -1)"
  docker_bridge="${docker_bridge:-<не розібрано>}"
fi
# Міст фільтра задається де завгодно з вищим за defaults пріоритетом:
# group_vars/*, host_vars/** (окрема сесія Claude, PR #147, знайшла host_vars).
# Тому звіряємо КОЖНЕ присвоєння, а не «останнє за пріоритетом»: розходження в
# будь-якому з них — розходження на якомусь хості. Vault-файли пропускаємо —
# вони зашифровані; інвентар і `-e` статично не видно.
ANSIBLE_DIR="$ROOT/infra/ansible"
egress_sources=()
while IFS= read -r f; do egress_sources+=("$f"); done < <(
  {
    [[ -f "$ROLE/defaults/main.yml" ]] && echo "$ROLE/defaults/main.yml"
    find "$ANSIBLE_DIR/group_vars" "$ANSIBLE_DIR/host_vars" -type f \( -name '*.yml' -o -name '*.yaml' \) \
      ! -name '*vault*' 2>/dev/null | sort
  }
)
egress_bridges=""
if [[ ${#egress_sources[@]} -gt 0 ]]; then
  egress_bridges="$(grep -H -E '^a8_egress_bridge:' "${egress_sources[@]}" || true)"
fi
if [[ -z "$egress_bridges" ]]; then
  violations+=("a8_egress_bridge не знайдено ні в defaults, ні в group_vars/host_vars — не видно, на якому мості стоїть egress-фільтр")
fi
while IFS= read -r hit; do
  [[ -z "$hit" ]] && continue
  # `'docker0'` і `"docker0"` — те саме значення YAML, що й docker0.
  val="$(sed -nE "s/^[^:]*:a8_egress_bridge:[[:space:]]*[\"']?([^\"'#[:space:]]*)[\"']?.*/\1/p" <<<"$hit")"
  if [[ "$val" != "$docker_bridge" ]]; then
    violations+=("міст egress-фільтра ($val) не той, куди docker кладе контейнер без --network ($docker_bridge, daemon.json.j2) — агент поза фільтром: ${hit%%:a8_egress_bridge*}")
  fi
done <<<"$egress_bridges"

# Інваріант 11 — `uv sync` для агента ставить те саме, що CI.
#
# ЧОМУ. CI ставить `uv sync --extra dev` (.github/workflows/ci.yml): pytest, mypy
# і ruff живуть в extra `dev` (workers/cad/pyproject.toml). Тік, V18c і
# autorun.sh робили голий `uv sync`, тож у контейнері агента pytest не було.
# Застосування 2026-09-29: V18e — rc=2, «Failed to spawn: `pytest` … No such
# file or directory». З тієї самої причини впав би оракул кожної задачі в
# workers/cad і pre-commit на кожному Python-коміті (lefthook: `uv run ruff`,
# `uv run mypy`).
#
# Еталон — рядок `uv sync` у CI, а не список, переписаний сюди: нове extra в CI
# без правки ролі червонить інваріант. Немає еталона або жодного `uv sync` у
# ролі — теж порушення (той самий клас, що в інваріантах 8–10).
#
# Дірки першої редакції знайшов рецензент (agy, Gemini 3.8 Flash, PR #148):
# `--no-dev` поруч з `--extra dev`, `# --extra dev` у коментарі в кінці рядка,
# `--group` у CI, `\` і `run: |` у CI, handlers/ і files/, лапки навколо значення,
# друга згадка `uv sync` у тому самому рядку. Звідси правила нижче.
#
# Де шукаємо: усі файли ролі, крім .md (задачі, handlers, шаблони, files), і
# tools/scripts/autorun.sh — той самий крок для локального автономного прогону.
# У CI — будь-який рядок ci.yml, після склеювання продовжень `\`: і `run: uv sync`,
# і `cd … && uv sync` у блоці `run: |`.
#
# Що таке команда: кожне входження `uv sync` (і `uv --directory X sync`) у рядку
# окремо, якщо за ним іде прапорець, кінець рядка чи межа команди (`)`, лапка,
# `;`, `&`, `|`). Проза на кшталт «uv sync падає» чи «uv sync: пройшов» командою
# не є. Аргументи команди — до межі команди або ` #` (коментар у кінці рядка).
# Лапки навколо значення (`--extra "dev"`) знімаються. Цілі рядки-коментарі й
# `` `# …` `` посеред команди не рахуються.
#
# Що вимагаємо: кожне `--extra X` / `--group X` з CI — у кожній команді агента
# (або `--all-extras` / `--all-groups`); `--all-*` з CI — дослівно. І жодного
# прапорця, що звужує набір (`--no-dev`, `--only-dev`, `--no-default-groups`,
# `--no-group`, `--only-group`, `--no-extra`), якого немає в CI.
CI_WF="$ROOT/.github/workflows/ci.yml"
UV_CMD_RE='^([[:space:]]+-|[[:space:]]*$|[[:space:]]*[)'"'"'";&|])'
# uv_tails — stdin: рядки «N<TAB>текст»; stdout: «N<TAB>аргументи» кожної команди uv sync.
uv_tails() {
  local n l rest
  while IFS=$'\t' read -r n l; do
    l="$(sed -E -e "s/(--(extra|group)[= ])[\"']([^\"']+)[\"']/\\1\\3/g" \
      -e 's/uv[[:space:]]+--(directory|project)[= ][^[:space:]]+[[:space:]]+sync/uv sync/g' <<<"$l")"
    rest="$l"
    while [[ "$rest" == *"uv sync"* ]]; do
      rest="${rest#*uv sync}"
      [[ "$rest" =~ $UV_CMD_RE ]] || continue
      printf '%s\t%s\n' "$n" "$(sed -E "s/([[:space:]]#|[)'\";&|]).*//" <<<"$rest")"
    done
  done
}
# strip_comments <файл> — рядки «N<TAB>текст» без коментарів, зі склеєними
# продовженнями `\` (N — перший рядок команди). Коментарі: `` `# …` `` посеред
# команди, Jinja `{# … #}` в одному рядку і `#` після пробілу поза лапками —
# рядок-коментар, YAML- чи bash-коментар у кінці рядка. ` #` усередині лапок —
# не коментар: зрізання за ним ховало б команду. Продовження `\` у файлах ролі
# склеюються так само, як у CI (контрприклад окремої сесії Claude, PR #148:
# `uv sync \` + `--quiet` на наступному рядку інакше був невидимий).
strip_comments() {
  awk '
    function strip_eol(s,   i, c, dq, sq) {
      dq = 0; sq = 0
      for (i = 1; i <= length(s); i++) {
        c = substr(s, i, 1)
        if (c == "\"" && !sq) dq = !dq
        else if (c == "\047" && !dq) sq = !sq
        else if (c == "#" && !dq && !sq && (i == 1 || substr(s, i - 1, 1) ~ /[ \t]/)) return substr(s, 1, i - 1)
      }
      return s
    }
    {
      line = $0
      gsub(/`#[^`]*`/, "", line)
      gsub(/\{#.*#\}/, "", line)
      line = strip_eol(line)
      if (cont) buf = buf " " line; else { buf = line; first = NR }
      if (buf ~ /\\[ \t]*$/) { sub(/\\[ \t]*$/, "", buf); cont = 1; next }
      cont = 0
      printf "%d\t%s\n", first, buf
    }
    END { if (cont) printf "%d\t%s\n", first, buf }
  ' "$1"
}
# has_tok <команда> <слово> / has_flag <команда> <прапорець> <значення> — порівняння
# словами, не регексом: `--extra dev.test` у регексі збігався б і з `devXtest`
# (контрприклад окремої сесії Claude, PR #148).
has_tok() {
  local -a t
  local x
  read -ra t <<<"$1"
  for x in "${t[@]}"; do [[ "$x" == "$2" ]] && return 0; done
  return 1
}
has_flag() {
  local -a t
  local i
  read -ra t <<<"$1"
  for ((i = 0; i < ${#t[@]}; i++)); do
    [[ "${t[i]}" == "$2=$3" ]] && return 0
    [[ "${t[i]}" == "$2" && "${t[i + 1]:-}" == "$3" ]] && return 0
  done
  return 1
}
UV_NARROW_RE='--no-dev|--only-dev|--no-default-groups|--no-group[= ][^[:space:]]+|--only-group[= ][^[:space:]]+|--no-extra[= ][^[:space:]]+'
# Еталон — лише job `python` у ci.yml: саме вона ганяє ruff, mypy і pytest воркера.
# `uv sync` інших job (напр. документації з власним extra) агентові не потрібен —
# об'єднання з усіх job давало хибне порушення (окрема сесія Claude, PR #148).
# Job `python` немає — порушення, а не пропуск.
ci_raw=""
if [[ -f "$CI_WF" ]]; then
  ci_py="$(mktemp)"
  awk '/^jobs:/ { j = 1; next } j && /^  [A-Za-z0-9_-]+:/ { injob = ($0 ~ /^  python:/) } j && injob' "$CI_WF" >"$ci_py"
  ci_raw="$(strip_comments "$ci_py" | { grep -E 'uv[[:space:]]' || true; } | uv_tails)"
  rm -f "$ci_py"
  # `|| true` — не косметика: без збігів grep повертає 1, і під pipefail + set -e
  # скрипт помирав би мовчки з кодом 1, без жодного повідомлення. Спіймано тестом
  # u7, щойно він почав звіряти текст порушення, а не лише код.
fi
if [[ -z "$ci_raw" ]]; then
  violations+=("у job 'python' файла $CI_WF немає команди 'uv sync …' — не видно, що ставить CI, паритет uv sync агента не перевірено")
else
  ci_tails="$(cut -f2 <<<"$ci_raw")"
  ci_reqs="$(grep -oE -- '--(extra|group)[= ][^[:space:]]+|--all-(extras|groups)' <<<"$ci_tails" | sed -E 's/^--(extra|group)=/--\1 /' | sort -u || true)"
  ci_narrow="$(grep -oE -- "$UV_NARROW_RE" <<<"$ci_tails" | sort -u || true)"
  uv_files=()
  while IFS= read -r f; do uv_files+=("$f"); done < <(
    {
      find "$ROLE" -type f ! -name '*.md' 2>/dev/null
      [[ -f "$ROOT/tools/scripts/autorun.sh" ]] && echo "$ROOT/tools/scripts/autorun.sh"
    } | sort
  )
  uv_hits=0
  for f in "${uv_files[@]}"; do
    while IFS=$'\t' read -r n cmd; do
      [[ -z "$n" ]] && continue
      uv_hits=$((uv_hits + 1))
      while IFS= read -r req; do
        [[ -z "$req" ]] && continue
        case "$req" in
          --all-extras | --all-groups)
            has_tok "$cmd" "$req" && continue ;;
          --extra\ *)
            has_tok "$cmd" --all-extras && continue
            has_flag "$cmd" --extra "${req#--extra }" && continue ;;
          --group\ *)
            has_tok "$cmd" --all-groups && continue
            has_flag "$cmd" --group "${req#--group }" && continue ;;
        esac
        violations+=("uv sync без '$req', який ставить CI (без нього в контейнері немає pytest/mypy/ruff — оракул і pre-commit Python падають): $f:$n")
      done <<<"$ci_reqs"
      while IFS= read -r narrow; do
        [[ -z "$narrow" ]] && continue
        grep -qxF -- "$narrow" <<<"$ci_narrow" && continue
        violations+=("uv sync звужує набір прапорцем '$narrow', якого в CI немає (агентові бракуватиме того, що є в CI): $f:$n")
      done < <(grep -oE -- "$UV_NARROW_RE" <<<"$cmd" | sort -u || true)
    # Попередній фільтр: розбір іде по рядку з `sed` на кожен, тож без нього
    # один прогін на всій ролі тривав ~15 с.
    done < <(strip_comments "$f" | grep -E 'uv[[:space:]]' | uv_tails)
  done
  if ((uv_hits == 0)); then
    violations+=("у ролі A8 і autorun.sh не знайдено жодного 'uv sync' — паритет із CI не перевірено")
  fi
fi

# Інваріант 12 — docker не вмикає IPv6 для контейнерів.
#
# ЧОМУ. Egress-фільтр — лише IPv4: набір `hash:net` без `family inet6`, IPv6-діапазони
# GitHub a8-egress-refresh пропускає, правила примусу ставить `iptables`, не
# `ip6tables`. Отже, IPv6 контейнера не бачить жодне правило: увімкни docker IPv6 — і
# агент дістане будь-яку IPv6-адресу повз allowlist (вимога yurii 2026-09-29 до
# постійної перевірки фільтра). Живий бік — маркер @@NO_GLOBAL_IPV6@@ у V20.
#
# Що вважається увімкненням (дірки першої редакції знайшов рецензент PR #150, agy,
# Gemini 3.8 Flash — звідси склеювання рядків, пули адрес і прапорці dockerd):
#   - у daemon.json.j2 (після зняття Jinja-коментарів і склеювання рядків) ключ
#     `"ipv6"` зі значенням, що не є буквальним `false`, зокрема Jinja;
#   - `fixed-cidr-v6` чи будь-який IPv6-діапазон (`…:…/N`) у daemon.json.j2 —
#     так вмикають IPv6 через `default-address-pools`;
#   - `--ipv6` / `--fixed-cidr-v6` у будь-якому шаблоні чи файлі ролі — прапорці
#     dockerd через systemd drop-in;
#   - daemon.json ставить не цей шаблон — тоді перевірка шаблону нічого не доводить.
DAEMON_TPL="$ROLE/templates/daemon.json.j2"
if [[ -f "$DAEMON_TPL" ]]; then
  # Jinja-коментар знімається цілком, навіть якщо всередині є `#` (окрема сесія Claude, PR #150).
  daemon_flat="$(tr '\n' ' ' <"$DAEMON_TPL" | sed -E 's/\{#([^#]|#[^}])*#\}//g')"
  while IFS= read -r val; do
    [[ -z "$val" ]] && continue
    [[ "$val" == false ]] && continue
    violations+=("daemon.json вмикає IPv6 для контейнерів (\"ipv6\": $val) — egress-фільтр лише IPv4, агент обійде allowlist по IPv6: $DAEMON_TPL")
  done < <(grep -oE '"ipv6"[[:space:]]*:[[:space:]]*[^,}]*' <<<"$daemon_flat" | sed -E 's/^"ipv6"[[:space:]]*:[[:space:]]*//; s/[[:space:]]+$//' || true)
  if grep -qE '"fixed-cidr-v6"|"[0-9a-fA-F]*:[0-9a-fA-F:]*/[0-9]+"' <<<"$daemon_flat"; then
    violations+=("daemon.json вмикає IPv6 для контейнерів (fixed-cidr-v6 чи IPv6-діапазон у пулі адрес) — egress-фільтр лише IPv4: $DAEMON_TPL")
  fi
fi
while IFS= read -r hit; do
  [[ -z "$hit" ]] && continue
  violations+=("шаблон чи файл ролі передає dockerd прапорець IPv6 — egress-фільтр лише IPv4: $hit")
done < <(grep -rnE -e '--(ipv6|fixed-cidr-v6)([[:space:]=]|$)' "$ROLE/templates" "$ROLE/files" 2>/dev/null || true)
# IPv6 може з'явитись і в задачах: `copy: content:` з daemon.json, `jq '.ipv6=true'`,
# drop-in із `--ipv6` інлайном (окрема сесія Claude, PR #150). verify.yml не
# рахується — там IPv6 лише перевіряють.
while IFS= read -r hit; do
  [[ -z "$hit" ]] && continue
  violations+=("задача ролі вмикає IPv6 для docker — egress-фільтр лише IPv4: $hit")
done < <(find "$TASKS" "$ROLE/handlers" -type f \( -name '*.yml' -o -name '*.yaml' \) ! -name 'verify.yml' 2>/dev/null | sort |
  xargs -r grep -inHE -e '--ipv6|fixed-cidr-v6|"ipv6"|[.]ipv6|ipv6[[:space:]]*[:=][[:space:]]*true' 2>/dev/null |
  awk -F: '{ l = $0; sub(/^[^:]*:[^:]*:/, "", l) } l !~ /^[[:space:]]*#/' || true)
# Кожна задача, що пише /etc/docker/daemon.json, мусить брати шаблон daemon.json.j2 і
# не мати `content:` — інакше друга задача перезапише файл, а перевірка шаблону
# нічого не доведе. Лапки навколо шляхів не важать.
daemon_tasks="$(awk '
  function flush() { if (blk ~ /dest: *\/etc\/docker\/daemon\.json/) { gsub(/\n/, "\036", blk); print blk } blk = "" }
  /^[ \t]*- name:/ { flush() }
  /^[ \t]*#/ { next }
  { line = $0; gsub(/["\047]/, "", line); blk = blk "\n" line }
  END { flush() }' "$TASKS"/*.yml 2>/dev/null)"
if [[ -z "$daemon_tasks" ]]; then
  violations+=("у задачах ролі немає 'dest: /etc/docker/daemon.json' — не видно, звідки береться daemon.json, IPv6 не перевірено")
else
  while IFS= read -r blk; do
    [[ -z "$blk" ]] && continue
    if [[ "$blk" != *"src: daemon.json.j2"* || "$blk" == *"content:"* ]]; then
      violations+=("daemon.json ставить не шаблон daemon.json.j2 (інший src чи content:) — перевірка IPv6 у шаблоні нічого не доводить: ${blk%%$'\036'*}${blk#*$'\036'}")
    fi
  done <<<"$daemon_tasks"
fi

# Інваріант 13 — живий вимір фільтра (V20) міряє те, що треба.
#
# ЧОМУ. До V20 живий доказ «зайве відрізається» давала лише ручна проба, і двічі
# поспіль її вивід з'їла склейка stdout і stderr в Ansible: «BLOCKEDOK: kill switch
# відсутній», а grep шукав ^BLOCKED$ (2026-09-29). Вимоги yurii до V20:
#   а) ціль проби (`a8_egress_probe_host`) — поза allowlist, інакше «REACHED» агента
#      був би нормою, а не дірою. Дивимось у defaults, group_vars і host_vars — будь-де
#      можна перевизначити і ціль, і список; лапки в списку знімаються (рецензія
#      PR #150). Діапазони a8_egress_extra_cidrs і спільні адреси CDN статично не
#      видно — їх ловить живий `ipset test` (V20c);
#   б) адреса — явно IPv4 (`getent ahostsv4`);
#   в) маркери `@@…@@`, які шукаються підрядком: склейка їх не ламає;
#   г) контроль — ТОЙ САМИЙ зонд із мережею хоста: V20b бере текст зонда YAML-
#      посиланням `*a8_egress_probe` на якір у V20a, тож підмінити його `echo`
#      маркерів не вийде (рецензія PR #150).
# Немає змінної чи задач V20a/V20b/V20c — теж порушення: інакше інваріант «проходив»
# би, не виконавшись. Текст зонда мусить лежати саме у V20a (якір), контроль — посилання.
ANSIBLE_DIR="$ROOT/infra/ansible"
vars_files=()
while IFS= read -r f; do vars_files+=("$f"); done < <(
  {
    [[ -f "$ROLE/defaults/main.yml" ]] && echo "$ROLE/defaults/main.yml"
    find "$ANSIBLE_DIR/group_vars" "$ANSIBLE_DIR/host_vars" -type f \( -name '*.yml' -o -name '*.yaml' \) ! -name '*vault*' 2>/dev/null | sort
  }
)
# var_values <ім'я> — усі значення скалярної змінної у vars_files (лапки знято).
var_values() {
  [[ ${#vars_files[@]} -gt 0 ]] || return 0
  sed -nE "s/^$1:[[:space:]]*[\"']?([^\"'#]*[^\"'#[:space:]])[\"']?[[:space:]]*(#.*)?\$/\\1/p" "${vars_files[@]}" | sort -u
}
# allow_domains — усі записи a8_egress_domains у vars_files: і блоком, і в рядок [a, b].
allow_domains=""
if [[ ${#vars_files[@]} -gt 0 ]]; then
  allow_domains="$(awk '
    /^a8_egress_domains:/ {
      rest = $0; sub(/^a8_egress_domains:[ \t]*/, "", rest); sub(/#.*/, "", rest)
      if (rest ~ /^\[/) { gsub(/[][]/, "", rest); n = split(rest, a, ","); for (i = 1; i <= n; i++) print a[i]; next }
      d = 1; next
    }
    d && /^[^ #-]/ { d = 0 }
    d' "${vars_files[@]}" |
    sed -E "s/#.*//; s/^[[:space:]]*-?[[:space:]]*//; s/[\"']//g; s/[[:space:]]+\$//" | { grep -v '^$' || true; } | sort -u)"
fi
probe_hosts="$(var_values a8_egress_probe_host)"
allowed_hosts="$(var_values a8_egress_allowed_probe_host)"
if ! grep -qE '^a8_egress_probe_host:' "$ROLE/defaults/main.yml" 2>/dev/null || [[ -z "$probe_hosts" ]]; then
  violations+=("немає a8_egress_probe_host у defaults — живий вимір фільтра (V20) не має цілі")
fi
if ! grep -qE '^a8_egress_allowed_probe_host:' "$ROLE/defaults/main.yml" 2>/dev/null || [[ -z "$allowed_hosts" ]]; then
  violations+=("немає a8_egress_allowed_probe_host у defaults — V20 не має позитивного контролю шляху через docker0")
fi
# Цілі — буквальні імена: Jinja (`{{ a8_egress_domains | last }}`) статично не звірити
# з allowlist (окрема сесія Claude, PR #150).
while IFS= read -r h; do
  [[ -z "$h" ]] && continue
  [[ "$h" =~ ^[A-Za-z0-9.-]+$ ]] || violations+=("ціль V20 «$h» — не буквальне ім'я хоста: з allowlist її не звірити")
done <<<"$probe_hosts"$'\n'"$allowed_hosts"
while IFS= read -r h; do
  [[ -z "$h" ]] && continue
  violations+=("a8_egress_probe_host ($h) є в a8_egress_domains — проба V20 має бути поза allowlist, інакше її «REACHED» — норма")
done < <(comm -12 <(printf '%s\n' "$probe_hosts") <(printf '%s\n' "$allow_domains"))
while IFS= read -r h; do
  [[ -z "$h" ]] && continue
  violations+=("a8_egress_allowed_probe_host ($h) немає в a8_egress_domains — позитивний контроль V20 мусить бути в allowlist")
done < <(comm -23 <(printf '%s\n' "$allowed_hosts" | { grep -v '^$' || true; }) <(printf '%s\n' "$allow_domains"))
VERIFY_TASKS="$TASKS/verify.yml"
# v20_block <префікс назви> — задача від `- name: <префікс>` до наступної, без рядків-
# коментарів: пояснення «тут колись був --network host» не мусить задовольняти перевірку.
v20_block() {
  awk -v p="- name: $1" '{ t = $0; gsub(/["\047]/, "", t) } index(t, p) == 1 { on = 1; print; next } on && /^- name:/ { exit } on && !/^[ \t]*#/' "$VERIFY_TASKS" 2>/dev/null
}
v20a="$(v20_block 'V20a')"; v20b="$(v20_block 'V20b')"; v20c="$(v20_block 'V20c')"
v20d="$(v20_block 'V20d')"; v20e="$(v20_block 'V20e')"
if [[ -z "$v20a" || -z "$v20b" || -z "$v20c" || -z "$v20d" || -z "$v20e" ]]; then
  violations+=("у verify.yml немає V20a–V20e — живого виміру egress-фільтра з контролем і перевірками немає")
else
  [[ "$v20a" == *a8-run-agent* ]] || violations+=("V20a не йде через a8-run-agent — міряє не той контейнер, у якому працює агент")
  # Для КОЖНОЇ з двох цілей окремо: інакше `getent hosts` для однієї ховався б за
  # `ahostsv4` другої (спіймано мутацією 30, щойно з'явилась друга ціль).
  for tgt in a8_egress_probe_host a8_egress_allowed_probe_host; do
    [[ "$v20a" == *"getent ahostsv4 {{ $tgt }}"* ]] ||
      violations+=("V20a не бере адресу $tgt через getent ahostsv4 — фільтр лише IPv4, проба мусить іти по IPv4")
  done
  for m in '@@PROBE_START@@' '@@DNS4_OK@@' '@@IP=' '@@EGRESS_REACHED@@' '@@EGRESS_BLOCKED@@' '@@ALLOWED_REACHED@@' '@@NO_GLOBAL_IPV6@@'; do
    [[ "$v20a" == *"$m"* ]] || violations+=("V20a не друкує маркер $m — перевірку зламає склейка stdout і stderr")
  done
  [[ "$v20a" == *'a8_egress_probe_host'* && "$v20a" == *'a8_egress_allowed_probe_host'* ]] ||
    violations+=("V20a не використовує a8_egress_probe_host і a8_egress_allowed_probe_host — цілі не звірені з allowlist")
  [[ "$v20a" == *'&a8_egress_probe'* ]] || violations+=("зонд V20a не позначено якорем &a8_egress_probe — контроль не може взяти той самий текст")
  [[ "$v20b" =~ --network[[:space:]=]+host|-[[:space:]]+--network[[:space:]]+-[[:space:]]+host ]] ||
    violations+=("V20b — контроль без --network host: без проби повз фільтр BLOCKED агента нічого не доводить")
  [[ "$v20b" == *'*a8_egress_probe'* ]] || violations+=("V20b бере не той самий зонд (немає посилання *a8_egress_probe) — контроль можна підмінити")
  v20b_re='a8_egress_probe_host:[[:space:]]*["'"'"']?[{][{][[:space:]]*a8_v_egress_probe_ip'
  [[ "$v20b" =~ $v20b_re ]] ||
    violations+=("V20b іде не на адресу, яку пробував агент (a8_egress_probe_host: {{ a8_v_egress_probe_ip }}) — REACHED контролю нічого не каже про адресу агента")
  [[ "$v20c" == *ipset* && "$v20c" == *test* ]] || violations+=("V20c не перевіряє адресу цілі ipset test — ціль на спільній адресі CDN дала б хибне «фільтр зламано»")
  # Самі перевірки теж під охороною: зняти умову чи вимкнути задачу — порушення.
  for c in "'@@EGRESS_REACHED@@' in a8_v_egress_ctl.stdout" 'a8_v_egress_inset.rc != 0'; do
    [[ "$v20d" == *"$c"* ]] || violations+=("V20d не перевіряє «$c» — вимір можна визнати дійсним без контролю")
  done
  for c in "'@@PROBE_START@@' in" "'@@DNS4_OK@@' in" "'@@EGRESS_BLOCKED@@' in" "'@@EGRESS_REACHED@@' not in" "'@@ALLOWED_REACHED@@' in" "'@@NO_GLOBAL_IPV6@@' in"; do
    [[ "$v20e" == *"$c a8_v_egress_agent.stdout"* ]] || violations+=("V20e не перевіряє «$c a8_v_egress_agent.stdout» — агент поза фільтром пройшов би")
  done
  for b in "$v20a" "$v20b" "$v20c" "$v20d" "$v20e"; do
    w="$(grep -E '^[[:space:]]*when:' <<<"$b" | sed -E 's/^[[:space:]]*when:[[:space:]]*//; s/[[:space:]]+/ /g')"
    [[ "$w" == '(a8_egress_enabled | bool) and (a8_egress_enforce | bool)' ]] ||
      violations+=("задача V20 має умову «${w:-немає}» замість «(a8_egress_enabled | bool) and (a8_egress_enforce | bool)» — її можна тихо вимкнути: $(head -1 <<<"$b" | sed -E 's/^- name: //')")
  done
fi

# Інваріант 19 — креденшали двох виконавців не перетинаються (PR-B #262).
#
# ЧОМУ. Смуга виконавця (orchestrator-autonomy.md §8) запускає в тому самому
# образі два різні агенти: Claude (токен Claude) і agy (логін Google). Рішення
# yurii: креденшали Google — лише в контейнер agy; у контейнері agy немає токена
# Claude, у контейнері Claude — креденшалів Google. Поведінку доводить
# a8-run-agent.test.sh на справжньому шаблоні; цей інваріант тримає ФОРМУ, яку
# той тест перевіряє, щоб нова задача ролі чи нове монтування в обгортці не
# обійшли її тихо:
#   а) в обгортці кожне монтування теки agy (A8_AGY_HOME, .gemini, a8_agy_*) —
#      лише в гілці `gemini)` вибору виконавця, і така гілка є;
#   б) гілка `gemini)` відмовляє (exit), коли бачить CLAUDE_CODE_OAUTH_TOKEN;
#   в) `-e CLAUDE_CODE_OAUTH_TOKEN` — лише в гілці `claude)`;
#   г) жоден інший файл ролі не монтує в контейнер теку налаштувань agy
#      (a8_agy_config_dir, .gemini) — зокрема зонд verify, минаючи обгортку;
#   ґ) тека налаштувань agy на хості лежить поза текою, яку бачить КОЖЕН
#      контейнер (a8_container_home), і поза репо та worktree-ами;
#   д) є смуга agy (a8_agy_config_dir) — oauth2.googleapis.com в a8_egress_domains:
#      без нього agy у контейнері за примусом egress не оновить прострочений токен
#      і попросить логін (V26g 2026-12-20, вимір 2026-12-21; живий стан — V26d).
#      Так само lh3.googleusercontent.com: без нього agy виходить до виклику моделі
#      (пілот #248, 2026-12-23).
#
# ЧОГО НЕ ДОВОДИТЬ: читає текст шаблону, а не рендер; не бачить монтувань,
# зібраних у змінну поза гілкою і доданих далі. Живий стан — V23 у verify.yml.
if [[ -f "$RUNNER_TPL" ]]; then
  arms="$(strip_comments "$RUNNER_TPL" | cut -f2- | awk '
    /^case "\$\{A8_EXECUTOR:-claude\}" in/ { incase = 1; next }
    incase && /^esac/ { incase = 0; arm = ""; next }
    incase && /^  [a-z*][^ ]*\)/ { arm = $1; sub(/\)$/, "", arm); next }
    { print (incase ? arm : "-") "\t" $0 }')"
  # Гілку gemini вимагаємо від обгортки, що взагалі знає про вибір виконавця:
  # без A8_EXECUTOR вона однаково монтує лише спільне (перевіряє решта).
  ! grep -qF 'A8_EXECUTOR' "$RUNNER_TPL" || grep -qP '^gemini\t' <<<"$arms" ||
    violations+=("в обгортці $RUNNER_TPL немає гілки gemini) у case \"\${A8_EXECUTOR:-claude}\" — незрозуміло, де монтується тека agy")
  while IFS=$'\t' read -r arm line; do
    [[ -z "$line" ]] && continue
    if [[ "$line" =~ -v[[:space:]] && "$line" =~ (A8_AGY_HOME|\.gemini|a8_agy_) && "$arm" != gemini ]]; then
      violations+=("обгортка монтує теку agy поза гілкою gemini) — креденшали Google дістануться контейнеру Claude: $line")
    fi
    if [[ "$line" =~ -e[[:space:]]+CLAUDE_CODE_OAUTH_TOKEN && "$arm" != claude ]]; then
      violations+=("обгортка передає CLAUDE_CODE_OAUTH_TOKEN поза гілкою claude) — токен Claude дістанеться контейнеру agy: $line")
    fi
  done <<<"$arms"
  garm="$(grep -P '^gemini\t' <<<"$arms" | cut -f2- || true)"
  # Відмова — це `exit` з ненульовим кодом усередині ТОГО `if`, що питає про
  # токен; інший `exit` у гілці (напр. «немає теки agy») її не замінює.
  refuses="$(awk '
    /^[[:space:]]*if .*CLAUDE_CODE_OAUTH_TOKEN/ { inif = 1; next }
    inif && /^[[:space:]]*fi([[:space:]]|$)/ { inif = 0 }
    inif && /^[[:space:]]*exit[[:space:]]+[1-9]/ { print "yes"; exit }' <<<"$garm")"
  if [[ -n "$garm" && "$refuses" != yes ]]; then
    violations+=("гілка gemini) обгортки не відмовляє, коли в середовищі є CLAUDE_CODE_OAUTH_TOKEN — тік, що забув його прибрати, віддав би токен Claude агенту agy")
  fi
fi
for d in "$ROLE/tasks" "$ROLE/templates" "$ROLE/handlers"; do
  [[ -d "$d" ]] || continue
  while IFS= read -r f; do
    [[ "$f" == "$RUNNER_TPL" ]] && continue
    while IFS= read -r hit; do
      [[ -z "$hit" ]] && continue
      violations+=("теку налаштувань agy монтує в контейнер не обгортка (${f#"$ROOT"/}) — повз гілку gemini): $hit")
    done < <(strip_comments "$f" | awk -v f="${f#"$ROOT"/}" -F '\t' '{ n = $1; sub(/^[^\t]*\t/, ""); if ($0 ~ /[^ \t]/) print f ":" n ":" $0 }' | grep -E '(^|[[:space:]])(-v|--volume|--mount)([[:space:]=]|$).*(a8_agy_config_dir|\.gemini)' || true)
    # argv-форма: `- -v` окремим елементом, а тека — наступним.
    while IFS= read -r hit; do
      [[ -z "$hit" ]] && continue
      violations+=("теку налаштувань agy монтує в контейнер не обгортка (${f#"$ROOT"/}) — повз гілку gemini): $hit")
    done < <(strip_comments "$f" | awk -v f="${f#"$ROOT"/}" -F '\t' '{ n = $1; sub(/^[^\t]*\t/, ""); if ($0 ~ /[^ \t]/) print f ":" n ":" $0 }' | awk -F: '{ line = $0; sub(/^[^:]*:[^:]*:/, "", line) }
      prev && line ~ /(a8_agy_config_dir|\.gemini)/ { print $0 }
      { prev = (line ~ /^[[:space:]]*-[[:space:]]+"?(-v|--volume|--mount)"?[[:space:]]*$/) }' || true)
  done < <(find "$d" -type f | sort)
done
DEFAULTS="$ROLE/defaults/main.yml"
if [[ -f "$DEFAULTS" ]]; then
  dval() { sed -nE "s/^$1:[[:space:]]*\"?([^\" #]+)\"?.*/\1/p" "$DEFAULTS" | head -n 1; }
  agy_cfg="$(dval a8_agy_config_dir)"
  if [[ -n "$agy_cfg" ]]; then
    for v in a8_container_home a8_repo_dir a8_worktrees_dir; do
      base="$(dval "$v")"
      [[ -z "$base" ]] && continue
      if [[ "${agy_cfg%/}" == "${base%/}" || "${agy_cfg%/}/" == "${base%/}/"* ]]; then
        violations+=("a8_agy_config_dir ($agy_cfg) лежить у $v ($base) — цю теку бачить кожен контейнер, зокрема Claude")
      fi
    done
    if ! grep -qxF oauth2.googleapis.com <<<"$allow_domains"; then
      violations+=("є смуга agy (a8_agy_config_dir), а oauth2.googleapis.com немає в a8_egress_domains — agy у контейнері не оновить прострочений токен і попросить логін")
    fi
    if ! grep -qxF lh3.googleusercontent.com <<<"$allow_domains"; then
      violations+=("є смуга agy (a8_agy_config_dir), а lh3.googleusercontent.com немає в a8_egress_domains — перевірка права доступу agy впаде до виклику моделі")
    fi
  fi
fi

# Інваріант 14 — prune docker не видаляє образ агента.
#
# ЧОМУ. 2026-10-11 ручний `docker-prune.service` (поза git, issue #117) виконав
# `docker system prune -af --filter until=168h` і видалив образ агента:
# контейнер агента живе лише під час задачі (`--rm`), тож між задачами образ
# «не використовується», і prune прибрав його, щойно тому виповнився тиждень.
# Три задачі поспіль стали `failed`, черга — на паузі.
#
# Захист має дві половини, і жодна не працює без другої:
#   а) таймер prune ставить РОЛЬ (шаблони docker-prune.service/.timer і задача,
#      що їх ставить), а не рука на машині;
#   б) кожна команда prune образів у ролі має `--filter label!=hart.keep=true`;
#   в) образ агента несе `LABEL hart.keep=true` у фінальній стадії Dockerfile.
# Живий стан на A8 (мітка на образі, команда юніта, таймер) — V21 у verify.yml.
#
# ЧОГО НЕ ДОВОДИТЬ (межа статичної перевірки, контрприклади Sonnet 5.5, PR #232):
#   - читає ТЕКСТ шаблонів, а не рендер: фільтр під `{% if … %}` зарахується,
#     навіть якщо при рендері його не буде;
#   - бачить prune лише рядком `docker system|image prune`: argv-форма задачі
#     (`argv: [docker, system, prune, …]`), модуль community.docker.docker_prune
#     і `docker rmi` йому невидимі;
#   - не зважає на `when:`/`tags:` задачі встановлення юнітів: `when: false`
#     лишив би на A8 старий ручний юніт.
# Усе це на живій машині ловить V21 (команди юніта, що бачить systemd).
PRUNE_SVC="$ROLE/templates/docker-prune.service.j2"
PRUNE_TMR="$ROLE/templates/docker-prune.timer.j2"
# Коментарі — тим самим strip_comments, що в інваріанті 11: і цілі рядки, і
# хвостові ` # …` поза лапками. Перша редакція відкидала лише рядки, що
# починаються з `#`, і фільтр у хвостовому коментарі (`prune -af # --filter
# "label!=hart.keep=true"`) проходив інваріант, хоча до docker не доходить
# (рецензія Flash, PR #232). Префікс рядка — ім'я файла: порушення має називати,
# де шукати.
uncommented() { # uncommented <файл> — «файл:N:текст» без коментарів
  local f="$1"
  strip_comments "$f" | awk -v f="$f" -F '\t' '{ n = $1; sub(/^[^\t]*\t/, ""); if ($0 ~ /[^ \t]/) print f ":" n ":" $0 }'
}
if [[ ! -f "$PRUNE_SVC" || ! -f "$PRUNE_TMR" ]]; then
  violations+=("немає шаблону $PRUNE_SVC або $PRUNE_TMR — таймер prune не з роллю, а лише на машині (issue #117)")
fi
# «Ставить» = задача `template` з dest у /etc/systemd/system, у тілі якої є ім'я
# юніта. Згадка деінде не рахується: V21 у verify.yml теж називає юніт
# (`systemctl cat …`), але лише ПЕРЕВІРЯЄ його — без задачі встановлення таймер
# знову жив би лише на машині (спіймано мутацією 37).
prune_tasks=""
if [[ -d "$TASKS" ]]; then
  mapfile -t ptask_files < <(find "$TASKS" -type f \( -name '*.yml' -o -name '*.yaml' \) | sort)
  for f in "${ptask_files[@]}"; do
    prune_tasks+="$(strip_comments "$f" | cut -f2- | awk '
      function flush() { if (blk ~ /template:/ && blk ~ /\/etc\/systemd\/system/) printf "%s\036", blk; blk = "" }
      /^- / { flush() }
      { blk = blk $0 "\n" }
      END { flush() }')"
  done
fi
for unit in docker-prune.service docker-prune.timer; do
  grep -qF -- "$unit" <<<"$prune_tasks" ||
    violations+=("жодна задача ролі не ставить $unit — таймер prune не з роллю, а лише на машині (issue #117)")
done
# Кожна команда, що чистить образи: `docker system prune` чи `docker image prune`,
# у будь-якому файлі ролі. Лапки знімаємо: `"label!=hart.keep=true"` — те саме.
prune_files=()
for d in "$ROLE/templates" "$ROLE/files" "$TASKS" "$ROLE/handlers"; do
  [[ -d "$d" ]] && while IFS= read -r f; do prune_files+=("$f"); done < <(find "$d" -type f | sort)
done
prune_cmds=""
for f in "${prune_files[@]}"; do
  prune_cmds+="$(uncommented "$f" | grep -E 'docker[[:space:]]+(system|image)[[:space:]]+prune' || true)"$'\n'
done
prune_cmds="$(grep -v '^$' <<<"$prune_cmds" || true)"
if [[ -z "$prune_cmds" ]]; then
  violations+=("у ролі немає жодної команди docker system/image prune — не видно, чим чиститься docker і чи пощадить він образ агента")
fi
# Кожен prune у рядку — окремо, до межі команди (`;`, `&`, `|`): у
# `prune --filter … && docker image prune -af` фільтр першого не рятує образ
# від другого (контрприклад 1.1, PR #232).
while IFS= read -r cmd; do
  [[ -z "$cmd" ]] && continue
  bare="${cmd//\"/}"
  bare="${bare//\'/}"
  while IFS= read -r seg; do
    seg="${seg%%[;&|]*}"
    [[ "$seg" =~ --filter[[:space:]=]+label!=hart\.keep=true([[:space:]]|$) ]] && continue
    violations+=("prune без --filter \"label!=hart.keep=true\" — видалить образ агента, щойно тому виповниться тиждень (issue #117): ${cmd#"$ROOT"/}")
    break
  done < <(sed -E 's/docker[[:space:]]+(system|image)[[:space:]]+prune/\n&/g' <<<"$bare" | grep -E '^docker[[:space:]]+(system|image)[[:space:]]+prune')
done <<<"$prune_cmds"
# Мітка — у ФІНАЛЬНІЙ стадії: LABEL у стадії `uv` до образу агента не доходить.
# Діє ОСТАННЄ значення ключа: `LABEL hart.keep=true`, а нижче
# `LABEL hart.keep=false` — образ без захисту (контрприклад 4.2, PR #232).
if [[ -f "$AGENT_DOCKERFILE" ]]; then
  final_labels="$(strip_comments "$AGENT_DOCKERFILE" | cut -f2- |
    awk '/^FROM / { buf = ""; next } { buf = buf $0 "\n" } END { printf "%s", buf }' |
    grep -E '^[[:space:]]*LABEL[[:space:]]' | tr -d "\"'" || true)"
  last_keep="$(tr -s ' \t' '\n\n' <<<"$final_labels" | sed -n 's/^hart\.keep=//p' | tail -n 1)"
  [[ "$last_keep" == true ]] ||
    violations+=("у фінальній стадії $AGENT_DOCKERFILE немає LABEL hart.keep=true — prune таймера видалить образ агента (issue #117)")
fi

# Інваріант 15 — ключ у authorized_keys агента роль ставить лише з restrict і command=.
#
# ЧОМУ. Ключ оркестратора (a8_ctl_pubkey, #231) дає вхід на A8 від імені agent —
# того, хто володіє чергою і запускає контейнери. Без `command="…"` він давав би
# повну оболонку, без `restrict` — pty і forwarding (тунель у мережу A8 повз
# egress-фільтр). Межа «лише дієслова a8-ctl» тримається на цих двох словах у
# рядку authorized_keys, тож кожна задача ролі, що пише цей файл, мусить їх мати.
#
# Як: блоки задач (після strip_comments), що згадують authorized_keys і пишуть
# (lineinfile, blockinfile, copy, template, authorized_key). Читання (slurp у
# verify.yml) не рахується. Живий стан — V22i.
akey_blocks=""
if [[ -d "$TASKS" ]]; then
  mapfile -t akey_files < <(find "$TASKS" -type f \( -name '*.yml' -o -name '*.yaml' \) | sort)
  for f in "${akey_files[@]}"; do
    akey_blocks+="$(strip_comments "$f" | cut -f2- | awk -v f="${f#"$ROOT"/}" '
      function flush() {
        if (blk ~ /authorized_keys?/ && blk ~ /(lineinfile|blockinfile|copy|template|authorized_key):/) printf "%s\036", f ": " blk
        blk = ""
      }
      /^- / { flush() }
      { blk = blk $0 "\n" }
      END { flush() }')"
  done
fi
while IFS= read -r -d $'\036' blk; do
  [[ -z "${blk//[[:space:]]/}" ]] && continue
  name="$(grep -m1 -E 'name:' <<<"$blk" | sed -E 's/^[^:]*:[[:space:]]*- name:[[:space:]]*//; s/^[[:space:]]*- name:[[:space:]]*//')"
  [[ "$blk" == *restrict* ]] ||
    violations+=("задача ролі пише authorized_keys без restrict (ключ дасть pty і forwarding): ${blk%%:*} «$name»")
  [[ "$blk" =~ command=\\?\"/usr/local/bin/ ]] ||
    violations+=("задача ролі пише authorized_keys без command=\"/usr/local/bin/…\" (ключ дасть повну оболонку agent): ${blk%%:*} «$name»")
done < <(printf '%s' "$akey_blocks")

# Інваріант 18 — кожен файл, який роль ставить на хост з tools/ (скрипти з
# tools/scripts, профіль agy з tools/agy, …), — у backstop'і заборонених шляхів
# (#302 D, рецензія #299; tools/agy — рецензія Flash PR #277).
#
# ЧОМУ. a8-git-lib.sh (обгортка git на хості) лежав у tools/scripts, поза
# check-forbidden-paths.sh (там `^infra`), тож агент міг змінити межу, що його
# стримує, у власному PR. Тепер backstop забороняє a8-* і сам себе; цей
# інваріант не дає новому файлу ролі вислизнути: кожне `src: …/tools/X` у
# задачах ролі (і `{{ item }}` з `loop:` того самого блоку) мусить давати exit 1
# у check-forbidden-paths.sh. Саме tools/, а не лише tools/scripts: шаблон
# профілю agy лежав у tools/agy і цим вислизав.
FORBIDDEN_SH="$ROOT/tools/scripts/check-forbidden-paths.sh"
role_scripts=""
if [[ -d "$TASKS" ]]; then
  for tf in "$TASKS"/*.yml; do
    [[ -f "$tf" ]] || continue
    role_scripts+="$(strip_comments "$tf" | cut -f2- | awk '
      function flush(   i, n, it) {
        if (src != "") {
          if (src ~ /\{\{ *item *\}\}/) {
            n = split(items, it, "\n")
            for (i = 1; i <= n; i++) if (it[i] != "") { s = src; sub(/\{\{ *item *\}\}/, it[i], s); print s }
          } else print src
        }
        src = ""; items = ""; inloop = 0
      }
      /^- / { flush() }
      /src:[[:space:]]*"?\{\{ *playbook_dir *\}\}\/\.\.\/\.\.\/tools\// {
        s = $0; sub(/.*\/\.\.\/\.\.\/tools\//, "", s); sub(/"?[[:space:]]*$/, "", s); src = "tools/" s
      }
      /^[[:space:]]*loop:[[:space:]]*$/ { inloop = 1; next }
      inloop && /^[[:space:]]+- / { v = $0; sub(/^[[:space:]]+- */, "", v); items = items v "\n"; next }
      inloop { inloop = 0 }
      END { flush() }')"$'\n'
  done
fi
# Розбирач вище знає одну форму: `src: "{{ playbook_dir }}/../../tools/…"` одним
# рядком і `{{ item }}` з плоского `loop:`. Будь-яка інша форма з tools/ (блоковий
# скаляр, role_path, item.<поле>, with_items) пройшла б повз нього мовчки, тож
# така форма — сама порушення: fail closed замість «не розібрав — значить
# нічого немає» (контрприклад Argon №5, PR #277).
if [[ -d "$TASKS" ]]; then
  for tf in "$TASKS"/*.yml; do
    [[ -f "$tf" ]] || continue
    while IFS= read -r why; do
      [[ -n "$why" ]] && violations+=("інваріант 18: ${tf##*/}: $why — backstop цього файла не перевірить; пиши src одним рядком \"{{ playbook_dir }}/../../tools/…\" (з {{ item }} — лише з плоским loop:)")
    done < <(strip_comments "$tf" | cut -f2- | awk '
      function flush() {
        if (itemsrc && !hasloop) print "src з tools/ через {{ item }} без loop:"
        itemsrc = 0; hasloop = 0
      }
      /^- / { flush() }
      /^[[:space:]]*loop:/ { hasloop = 1 }
      /src:[[:space:]]*[>|]/ { print "src блоковим скаляром"; next }
      /src:/ && /tools\// && !/src:[[:space:]]*"?\{\{ *playbook_dir *\}\}\/\.\.\/\.\.\/tools\// {
        print "src з tools/ у формі, яку інваріант 18 не розбирає"; next
      }
      /src:[[:space:]]*"?\{\{ *playbook_dir *\}\}\/\.\.\/\.\.\/tools\// && /\{\{ *item\./ {
        print "src з tools/ через item.<поле>"; next
      }
      /src:[[:space:]]*"?\{\{ *playbook_dir *\}\}\/\.\.\/\.\.\/tools\// && /\{\{ *item *\}\}/ { itemsrc = 1 }
      END { flush() }')
  done
fi
if [[ -n "${role_scripts//[[:space:]]/}" ]]; then
  if [[ ! -f "$FORBIDDEN_SH" ]]; then
    violations+=("роль ставить файли з tools/, а tools/scripts/check-forbidden-paths.sh немає — backstop їх не бачить (#302)")
  else
    while IFS= read -r rs; do
      [[ -z "$rs" ]] && continue
      if bash "$FORBIDDEN_SH" <<<"$rs" >/dev/null 2>&1; then
        violations+=("роль ставить $rs на хост, а check-forbidden-paths.sh його не забороняє — агент змінив би цю межу у своєму PR (#302 D)")
      fi
    done < <(sort -u <<<"$role_scripts")
  fi
fi

# Інваріант 16 — git на хості не виконує те, що підклав контейнер (#276).
#
# ЧОМУ. Контейнер агента бачить головний клон на запис разом із .git, а тік на
# хості кличе git у тому самому клоні від agent (через групу docker це root).
# Хук post-checkout, `core.fsmonitor` чи `remote.origin.uploadpack`, записані
# контейнером, тік виконав би сам, поза allowlist мережі. Захист — три шари, і
# кожен тут має статичне твердження; поведінку доводить a8-tick.test.sh
# (сценарії 23), а на A8 — V23.
#
#   16a. Обгортка, що монтує головний клон, монтує .git/config і .git/hooks з
#        :ro і відмовляє, якщо їх немає або це симлінк (docker на відсутній шлях
#        створив би теку від root).
#   16b. У тіку кожен git — лише через hgit: рівно один рядок запускає git, і
#        він несе "${HGIT_SAFE[@]}", GIT_NO_REPLACE_OBJECTS=1 і -C "$A8_REPO_DIR".
#        `-C "$wt"` немає ніде: після контейнера gitdir worktree підмінений.
#   16c. HGIT_SAFE несе кожен ключ, що виконує команду або підміняє, куди йде
#        git. Ключі, яких динамічний тест спрацювати не змусить (pager без tty,
#        diff --name-only, локальний origin, GIT_SSH_COMMAND сильніший), тримає
#        лише цей список — тому кожен перелічено явно. uploadpack і receivepack
#        `-c` не перекриває (git бере перше значення — з конфігу репо), тож кожен
#        fetch несе --upload-pack=git-upload-pack, кожен push — --receive-pack.
#   16d. Обгортка задає контейнеру core.hooksPath (GIT_CONFIG_*) на теку в
#        container-home: .git/hooks лише для читання, і `prepare: lefthook
#        install` при КОЖНОМУ pnpm install — тіку чи самого агента — падав би з
#        EROFS. Не /tmp: /tmp кожного контейнера порожній, і git commit агента та
#        check-hook-loud.sh лишились би без хуків.
#   16e. Зонд V23a пише в сам файл .git/config (`: >>`), а не `touch <файл>/…`:
#        той дає ENOTDIR при будь-яких правах — хибне «RO» (контрприклад 5).
#        Зонд V23b звіряє .git/hooks до і після pnpm install агента.
#
# Перевірки вмикає сама роль, а не наявність файла: обгортка, що монтує
# головний клон; задача, що ставить тік. Так синтетичні дерева інших
# інваріантів їх не чіпають, а роль без потрібного файла — червона.
TICK_TPL="$ROLE/templates/a8-tick.sh.j2"
GIT_LIB="$ROOT/tools/scripts/a8-git-lib.sh"
REQUEUE_SH="$ROOT/tools/scripts/a8-requeue.sh"
QUEUE_SH="$ROOT/tools/scripts/a8-queue.sh"
VERIFY_Y="$TASKS/verify.yml"
HGIT_REQUIRED=(
  core.hooksPath=/dev/null
  core.fsmonitor=false
  core.sshCommand=ssh
  core.askPass=
  credential.helper=
  diff.external=
  core.pager=cat
  core.editor=false
  core.gitProxy=
  protocol.ext.allow=never
  core.alternateRefsCommand=
  core.commitGraph=false
  gc.auto=0
  maintenance.auto=false
)
role_installs() { # role_installs <шаблон> — чи ставить його якась задача ролі
  [[ -d "$TASKS" ]] && grep -rqE "^[[:space:]]*src:[[:space:]]*\"?$1\"?[[:space:]]*$" "$TASKS"
}

# 16a
if [[ -f "$RUNNER_TPL" ]] &&
  strip_comments "$RUNNER_TPL" | cut -f2- | grep -qE -- '-v[[:space:]]+"?\{\{ a8_repo_dir \}\}:\{\{ a8_repo_dir \}\}'; then
  runner_code="$(strip_comments "$RUNNER_TPL" | cut -f2-)"
  grep -qF 'GITDIR="{{ a8_repo_dir }}/.git"' <<<"$runner_code" ||
    violations+=("a8-run-agent монтує головний клон, але не задає GITDIR=\"{{ a8_repo_dir }}/.git\" — .git/config і .git/hooks не захищено (#276)")
  for what in config hooks; do
    grep -qE -- "-v[[:space:]]+\"\\\$GITDIR/$what:\\\$GITDIR/$what:ro\"" <<<"$runner_code" ||
      violations+=("a8-run-agent не монтує .git/$what головного клону з :ro — контейнер підкладе те, що тік виконає на хості (#276)")
  done
  # Сам .git — bind onto self (без :ro, агент туди пише), інакше `mv .git` з
  # контейнера проходить і config/hooks :ro ні до чого (рецензія #290, п.1).
  grep -qE -- '-v[[:space:]]+"\$GITDIR:\$GITDIR"' <<<"$runner_code" ||
    violations+=("a8-run-agent не монтує саму .git (bind onto self) — rename .git з контейнера не дасть EBUSY, config/hooks :ro обходяться (#276)")
  grep -qE -- '-v[[:space:]]+"\$GITDIR/worktrees:\$GITDIR/worktrees"' <<<"$runner_code" ||
    violations+=("a8-run-agent не монтує .git/worktrees (bind onto self) — її підміняють симлінком на чужий gitdir (#276, контрприклад CX1)")
  # Відмова: if ! [[ … ]]; then … exit N; fi з усіма чотирма перевірками.
  refusal="$(awk '/^[[:space:]]*if ! \[\[.*\$GITDIR/ { on = 1 } on { print } on && /^[[:space:]]*fi[[:space:]]*$/ { exit }' <<<"$runner_code")"
  for frag in '-d "$GITDIR"' '! -L "$GITDIR"' '-f "$GITDIR/config"' '! -L "$GITDIR/config"' '-d "$GITDIR/hooks"' '! -L "$GITDIR/hooks"'; do
    grep -qF -- "$frag" <<<"$refusal" ||
      violations+=("a8-run-agent: у відмові перед запуском немає перевірки '$frag' — docker на відсутній шлях створить теку від root, симлінк змонтує не те (#276)")
  done
  grep -qE '^[[:space:]]*exit[[:space:]]+[1-9]' <<<"$refusal" ||
    violations+=("a8-run-agent: перевірка .git головного клону не відмовляє (немає exit ≠ 0) — контейнер стартує без :ro (#276)")

  # 16d
  for kv in GIT_CONFIG_COUNT=1 GIT_CONFIG_KEY_0=core.hooksPath 'GIT_CONFIG_VALUE_0="{{ a8_container_home }}/'; do
    grep -qF -- "-e $kv" <<<"$runner_code" ||
      violations+=("a8-run-agent без -e $kv… — core.hooksPath контейнера не на теці в container-home: pnpm install упреться в .git/hooks :ro (EROFS) або коміти підуть без хуків (#276)")
  done

  # 16e
  if [[ -f "$VERIFY_Y" ]]; then
    grep -qF ': >> "{{ a8_repo_dir }}/.git/config"' "$VERIFY_Y" ||
      violations+=("verify.yml: немає зонда, що дописує в сам файл .git/config з контейнера (V23a, #276)")
    grep -qF '"{{ a8_repo_dir }}/.git/hooks/.a8probe"' "$VERIFY_Y" ||
      violations+=("verify.yml: немає зонда запису в .git/hooks з контейнера (V23a, #276)")
    grep -qF 'echo HOOKS_UNCHANGED' "$VERIFY_Y" ||
      violations+=("verify.yml: немає зонда, що pnpm install агента в контейнері не змінює .git/hooks (V23b, #276)")
    ! grep -qE '\.git/config/' "$VERIFY_Y" ||
      violations+=("verify.yml: запис у <файл>/… для .git/config дає ENOTDIR при будь-яких правах — хибне «RO» (#276, контрприклад 5)")
  else
    violations+=("немає $VERIFY_Y — зонда .git/config і .git/hooks лише для читання (V23a) немає (#276)")
  fi
fi

# 16b–16c (#276, #291). Обгортка hgit + HGIT_SAFE живуть у спільному
# a8-git-lib.sh; тік, a8-requeue.sh і a8-queue.sh її сорсять і git на хості
# викликають ТІЛЬКИ через hgit — жодного голого git, жодного git -C "$wt".
if role_installs a8-tick.sh.j2; then
  # git у позиції команди: на початку, після ; & | ( { $( ! і if/elif/while/until/then/do/else,
  # з необов'язковими VAR=… і command/exec/env попереду.
  git_cmd_re='(^|[;&|({!]|\$\(|(if|elif|while|until|then|do|else)[[:space:]])[[:space:]]*([A-Za-z_][A-Za-z0-9_]*=("[^"]*"|'"'"'[^'"'"']*'"'"'|[^[:space:]]*)[[:space:]]+)*(timeout[[:space:]]+("[^"]*"|[^[:space:]]+)[[:space:]]+)?((command|exec|env)[[:space:]]+)?\\?["'"'"']?git["'"'"']?([[:space:]]|$)'
  # code_grep <код> <RE> → «рядок: код» для рядків strip_comments, де код матчить RE.
  code_grep() { RE="$2" awk -F'\t' '$2 ~ ENVIRON["RE"] { print $1 ": " $2 }' <<<"$1"; }
  if [[ ! -f "$GIT_LIB" ]]; then
    violations+=("немає tools/scripts/a8-git-lib.sh — спільної обгортки hgit немає (#291)")
  else
    # 16c — exec git у спільному lib. Їх рівно стільки, скільки гілок hgit (з
    # timeout і без), і КОЖЕН мусить нести GIT_NO_REPLACE_OBJECTS, HGIT_SAFE і
    # -C "$A8_REPO_DIR" — жодного необгорнутого git у самому lib (#276, #291).
    lib_code="$(strip_comments "$GIT_LIB")"
    lib_git="$(code_grep "$lib_code" "$git_cmd_re")"
    if ! grep -qF '"${HGIT_SAFE[@]}"' <<<"$lib_git"; then
      violations+=("a8-git-lib: немає рядка, що запускає git з \"\${HGIT_SAFE[@]}\" — обгортки hgit немає (#291)")
    fi
    while IFS= read -r hit; do
      [[ -z "$hit" ]] && continue
      [[ "$hit" == *'"${HGIT_SAFE[@]}"'* ]] ||
        violations+=("a8-git-lib: git без \"\${HGIT_SAFE[@]}\" — без безпечних -c (#276): $hit")
      [[ "$hit" == *GIT_NO_REPLACE_OBJECTS=1* ]] ||
        violations+=("a8-git-lib: git без GIT_NO_REPLACE_OBJECTS=1 — git replace підмінить вміст для diff backstop'а (#276): $hit")
      [[ "$hit" == *'-C "$A8_REPO_DIR"'* ]] ||
        violations+=("a8-git-lib: git без -C \"\$A8_REPO_DIR\" — git після контейнера пішов би в підмінений gitdir (#276): $hit")
    done <<<"$lib_git"
    # 16c — ключі HGIT_SAFE, рядок за рядком, з точним значенням (у lib).
    hgit_safe="$(awk '/^HGIT_SAFE=\(/ { on = 1; next } on && /^\)/ { exit } on' "$GIT_LIB" | sed -E 's/[[:space:]]+#.*$//')"
    for kv in "${HGIT_REQUIRED[@]}"; do
      grep -qE "^[[:space:]]*-c[[:space:]]+${kv//./\\.}[[:space:]]*$" <<<"$hgit_safe" ||
        violations+=("a8-git-lib: HGIT_SAFE без -c $kv — цей ключ виконує команду або підміняє, куди йде git (#276)")
    done
  fi

  # 16b — у кожному скрипті на хості git ТІЛЬКИ через hgit: жодного голого git у
  # позиції команди (окрім самого lib), жодного git -C "$wt" (#276, #291).
  for pair in "a8-tick:$TICK_TPL" "a8-requeue:$REQUEUE_SH" "a8-queue:$QUEUE_SH"; do
    cl="${pair%%:*}"
    cf="${pair#*:}"
    [[ -f "$cf" ]] || continue
    cc="$(strip_comments "$cf")"
    while IFS= read -r hit; do
      [[ -z "$hit" ]] && continue
      violations+=("$cl: git поза обгорткою hgit (без -c безпечних ключів і перевірок .git, #276/#291): ${cf#"$ROOT"/}:$hit")
    done < <(code_grep "$cc" "$git_cmd_re")
    while IFS= read -r hit; do
      [[ -z "$hit" ]] && continue
      violations+=("$cl: git із -C \"\$wt\" — gitdir worktree контейнер міг підмінити (#276): ${cf#"$ROOT"/}:$hit")
    done < <(code_grep "$cc" '-C[[:space:]]+"?[$][{]?wt([^A-Za-z0-9_]|$)')
  done

  # 16b (yml) — git на хості в задачах ролі йде повз hgit (рецензія #299: V18d так
  # прибирав worktree). Блок задачі (після strip_comments), що запускає команду на
  # хості (command/shell/raw/script/cmd/argv) чи модуль git, не має містити слова
  # `git` як команди в жодній формі: багаторядковий `argv:` з `- git`, `argv: [git,
  # …]`, `shell: git …`, `sudo -u agent git …`, `/usr/bin/git` (#302 E). Слово —
  # токен між пробілами, лапками, дужками, комами й ;&|, взятий з basename: так
  # `.git/config`, `a8-git-lib.sh`, `hgit`, `GIT_*` не рахуються. git у контейнері
  # (через a8-run-agent чи docker run/exec) — виняток: це робота агента, не хоста.
  # Другий виняток (S3a, ADR-044 п.2) — власний клон оркестратора: задача з
  # `become: true` І `become_user: "{{ a8_orch_user }}"` (без become: true задача йде
  # від root — рецензія #354, п.3), що не згадує жодної теки агента (a8_repo_dir,
  # a8_worktrees_dir, a8_logs_dir, a8_queue_dir, a8_container_home, a8_agent_*,
  # /home/agent). Загроза 16 — git на
  # хості виконує підкладене контейнером у клоні агента; у клон orchestrator
  # (тека 0700) контейнер не дістає. Модуль git виняток не покриває.
  for tf in "$TASKS"/*.yml; do
    [[ -f "$tf" ]] || continue
    while IFS= read -r hit; do
      [[ -z "$hit" ]] && continue
      violations+=("задачі ролі: git на хості поза hgit (#291, #302 E): ${tf#"$ROOT"/}:$hit")
    done < <(strip_comments "$tf" | awk -F'\t' '
      function flush(   n, i, t, toks) {
        if (blk != "" && (runs || gitmod) && !incont && !(orch && becomes && !agentref && !gitmod)) {
          if (gitmod) print gitline ": модуль git"
          n = split(code, toks, /[[:space:]"'"'"'\[\],;&|(){}=]+/)
          for (i = 1; i <= n; i++) {
            t = toks[i]; sub(/.*\//, "", t)
            if (t == "git") { print first ": " substr(firstcode, 1, 80); break }
          }
        }
        blk = ""; code = ""; runs = 0; gitmod = 0; incont = 0; orch = 0; becomes = 0; agentref = 0; first = ""; firstcode = ""
      }
      { ln = $1; c = $2 }
      # Межа задачі — `- name:` на будь-якому рівні (вкладені задачі block/always
      # — окремо) або `- ` у колонці 0; елементи argv (`- …` без name:) — ні.
      c ~ /^[[:space:]]*- name:/ || c ~ /^- / { flush() }
      { blk = blk c "\n" }
      c ~ /^[[:space:]]*-?[[:space:]]*name:/ { next }
      c ~ /(ansible\.builtin\.)?(command|shell|raw|script):|[[:space:]](cmd|argv):/ { runs = 1 }
      c ~ /^[[:space:]]*(ansible\.builtin\.)?git:[[:space:]]*$/ { gitmod = 1; gitline = ln }
      c ~ /a8-run-agent|docker[[:space:]]+(run|exec)/ { incont = 1 }
      c ~ /^[[:space:]]*become_user:[[:space:]]*"\{\{ a8_orch_user \}\}"[[:space:]]*$/ { orch = 1 }
      c ~ /^[[:space:]]*become:[[:space:]]*(true|yes)[[:space:]]*$/ { becomes = 1 }
      c ~ /a8_repo_dir|a8_worktrees_dir|a8_logs_dir|a8_queue_dir|a8_container_home|a8_agent_|\/home\/agent/ { agentref = 1 }
      { code = code " " c; if (c ~ /(^|[^A-Za-z0-9_.\/-])(\/[^[:space:]]*\/)?git([^A-Za-z0-9_.-]|$)/ && first == "") { first = ln; firstcode = c } }
      END { flush() }')
  done

  # 16c — fetch/push: програму на тому боці задає опція, не конфіг. Фетчать тік
  # і requeue; push — лише тік.
  if [[ -f "$TICK_TPL" ]]; then
    tick_code="$(strip_comments "$TICK_TPL")"
    while IFS= read -r hit; do
      [[ -z "$hit" ]] && continue
      [[ "$hit" == *"--receive-pack=git-receive-pack"* ]] ||
        violations+=("a8-tick: hgit push без --receive-pack=git-receive-pack — remote.origin.receivepack із конфігу репо виконається на хості (#276): $hit")
    done < <(code_grep "$tick_code" 'hgit[[:space:]]+push([[:space:]]|$)')
    [[ -n "$(code_grep "$tick_code" 'hgit[[:space:]]+fetch([[:space:]]|$)')" && -n "$(code_grep "$tick_code" 'hgit[[:space:]]+push([[:space:]]|$)')" ]] ||
      violations+=("a8-tick: не знайдено hgit fetch чи hgit push — перевірити --upload-pack/--receive-pack нічим (#276)")
  fi
  for pair in "a8-tick:$TICK_TPL" "a8-requeue:$REQUEUE_SH"; do
    cl="${pair%%:*}"
    cf="${pair#*:}"
    [[ -f "$cf" ]] || continue
    cc="$(strip_comments "$cf")"
    while IFS= read -r hit; do
      [[ -z "$hit" ]] && continue
      [[ "$hit" == *"--upload-pack=git-upload-pack"* ]] ||
        violations+=("$cl: hgit fetch без --upload-pack=git-upload-pack — remote.origin.uploadpack із конфігу репо виконається на хості (#276): $hit")
    done < <(code_grep "$cc" 'hgit[[:space:]]+fetch([[:space:]]|$)')
  done
fi

# Інваріант 17 — ключ a8-ctl у змінних має формат, який пропустить assert ролі (#301 п.3).
#
# ЧОМУ. Assert формату ключа діяв лише при застосуванні ролі на A8, а regexp
# відкликання будується з base64 ключа: короткий base64 (`A==`) зачепив би чужі
# рядки authorized_keys. Тепер вираз один — a8_ctl_pubkey_re у defaults; роль
# звіряє ним у assert, а цей інваріант — у CI, тим самим виразом через grep -E
# (у виразі лише конструкції, однакові в Python re і POSIX ERE). Кожна змінна
# `a8_ctl_*pubkey` у defaults і group_vars — у подвійних лапках одним рядком:
# інший запис цей розбір не читає, тож fail closed.
#
# Вмикається, коли defaults ролі має a8_ctl_pubkey (синтетичні дерева — ні).
DEFAULTS_Y="$ROLE/defaults/main.yml"
if [[ -f "$DEFAULTS_Y" ]] && grep -qE '^a8_ctl_pubkey:' "$DEFAULTS_Y"; then
  # Вираз збирається з рядків a8_ctl_pubkey_formats так само, як у Jinja:
  # підставляємо їх, з'єднані «|», на місце виклику join у a8_ctl_pubkey_re.
  key_alts="$(awk '/^a8_ctl_pubkey_formats:[[:space:]]*$/ { on = 1; next }
    on && /^[[:space:]]+- / { v = $0; sub(/^[[:space:]]+- "/, "", v); sub(/"[[:space:]]*$/, "", v); out = out (out == "" ? "" : "|") v; next }
    on { exit } END { print out }' "$DEFAULTS_Y")"
  key_tpl="$(sed -n -E 's/^a8_ctl_pubkey_re: "(.*)"[[:space:]]*$/\1/p' "$DEFAULTS_Y")"
  join_call="{{ a8_ctl_pubkey_formats | join('|') }}"
  key_re=""
  [[ -n "$key_alts" && "$key_alts" != *'\'* && "$key_tpl" == *"$join_call"* ]] &&
    key_re="${key_tpl/"$join_call"/$key_alts}"
  if [[ -z "$key_re" ]]; then
    violations+=("defaults/main.yml: немає a8_ctl_pubkey_formats (рядки «- \"…\"», без \\) чи a8_ctl_pubkey_re з $join_call — формат ключа a8-ctl нема з чим звірити (#301)")
  else
    grep -qF 'is match(a8_ctl_pubkey_re)' "$TASKS/main.yml" 2>/dev/null ||
      violations+=("tasks/main.yml: assert ключа a8-ctl не через a8_ctl_pubkey_re — CI і роль перевіряли б різне (#301)")
    for f in "$DEFAULTS_Y" "$ROOT"/infra/ansible/group_vars/*.yml; do
      [[ -f "$f" ]] || continue
      while IFS= read -r hit; do
        [[ -z "$hit" ]] && continue
        val="${hit#*:}"
        val="${val#*:}"
        if [[ "$val" =~ ^[[:space:]]*\"([^\"]*)\"[[:space:]]*(#.*)?$ ]]; then
          v="${BASH_REMATCH[1]}"
          [[ -z "$v" ]] && continue
          LC_ALL=C grep -qE -- "$key_re" <<<"$v" ||
            violations+=("${f#"$ROOT"/}:${hit%%:*}: ключ a8-ctl не проходить a8_ctl_pubkey_re (тип, base64 повної довжини, коментар; без опцій) — роль його не поставить (#301)")
        else
          violations+=("${f#"$ROOT"/}:${hit%%:*}: ключ a8-ctl не в подвійних лапках одним рядком — формат перевірити нічим (#301)")
        fi
      done < <(grep -nE '^a8_ctl_[a-z_]*pubkey:' "$f")
    done
  fi
fi

# Інваріант 20 — ключ a8-ctl оркестратора на A8 у списку ключів (S3a, ADR-044 п.3).
#
# ЧОМУ. Пару генерує роль під root, а в a8_ctl_pubkeys ключ потрапляє з root-файла
# через tasks/orchestrator-key.yml (контрприклад E постановки S3). Кожна вада тут
# мовчазна до застосування ролі: імпорт ПІСЛЯ відкликання — роль прибирає власний
# рядок; імпорт раніше за генерацію — перший прогін падає; без імпорту у verify.yml
# перед V22j — `--tags verify` бачить список без локального ключа і червонить
# здорову машину; a8_ctl_pubkeys без a8_ctl_local_pubkey — ключ не ставиться;
# значення a8_ctl_local_pubkey у group_vars — друге джерело ключа замість root-файла.
# Вмикається, коли defaults ролі має a8_orch_user (синтетичні дерева — ні).
if [[ -f "$DEFAULTS_Y" ]] && grep -qE '^a8_orch_user:' "$DEFAULTS_Y"; then
  # `|| true` до конвеєра: grep без збігу під pipefail мовчки вбив би скрипт —
  # «рядка немає» стало б «перевірки не було» (той самий клас, що в інваріанті 2).
  first_line() { { grep -nE -- "$1" "$2" 2>/dev/null || true; } | head -n 1 | cut -d: -f1; }
  imp_re='^[[:space:]]*(ansible\.builtin\.)?import_tasks:[[:space:]]*orchestrator-key\.yml[[:space:]]*$'
  grep -qE '^a8_ctl_pubkeys: "\{\{ \[a8_ctl_pubkey, a8_ctl_local_pubkey\] ' "$DEFAULTS_Y" ||
    violations+=("defaults/main.yml: a8_ctl_pubkeys не з [a8_ctl_pubkey, a8_ctl_local_pubkey] — ключ оркестратора на A8 не стане й не переживе відкликання (S3a)")
  grep -qE '^[[:space:]]+a8_ctl_local_pubkey:[[:space:]]*"\{\{ a8_orch_ctl_pub\.content \| b64decode \| trim \}\}"' "$TASKS/orchestrator-key.yml" 2>/dev/null ||
    violations+=("tasks/orchestrator-key.yml: немає set_fact a8_ctl_local_pubkey з root-файла .pub — ключ оркестратора нема звідки взяти (S3a)")
  # Джерело set_fact — slurp; рівно один slurp у файлі, і саме з root-теки ключа
  # (рецензія #354, п.2: перевірка лише set_fact пропускала slurp з ~orchestrator).
  slurps="$(strip_comments "$TASKS/orchestrator-key.yml" 2>/dev/null | cut -f2- | grep -cE '^[[:space:]]+(ansible\.builtin\.)?slurp:' || true)"
  srcs="$(strip_comments "$TASKS/orchestrator-key.yml" 2>/dev/null | cut -f2- | grep -E '^[[:space:]]+src:' || true)"
  [[ "$slurps" == 1 && "$srcs" =~ ^[[:space:]]+src:[[:space:]]*\"\{\{\ a8_orch_ctl_dir\ \}\}/id_ed25519\.pub\"[[:space:]]*$ ]] ||
    violations+=("tasks/orchestrator-key.yml: ключ читається не одним slurp з \"{{ a8_orch_ctl_dir }}/id_ed25519.pub\" — джерело ключа оркестратора не root-файл (S3a)")
  gen="$(first_line '^[[:space:]]+creates:[[:space:]]*"\{\{ a8_orch_ctl_dir \}\}/id_ed25519"' "$TASKS/main.yml")"
  imp="$(first_line "$imp_re" "$TASKS/main.yml")"
  fmt="$(first_line '^- name: Check the a8-ctl public key format' "$TASKS/main.yml")"
  rev="$(first_line '^- name: Revoke a8-ctl key lines' "$TASKS/main.yml")"
  if [[ -z "$gen" || -z "$imp" || -z "$fmt" || -z "$rev" ]] || ((gen > imp || imp > fmt || imp > rev)); then
    violations+=("tasks/main.yml: порядок «генерація ключа (${gen:-—}) → import orchestrator-key.yml (${imp:-—}) → формат (${fmt:-—}) і відкликання (${rev:-—})» порушено — роль не поставить або сама відкличе ключ оркестратора (S3a)")
  fi
  # Група orchestrator — окремою задачею ПЕРЕД користувачем з `group:` (рецензія дельти
  # #354, п.1): `user` групи не створює й на чистій машині падає.
  # Саме задача групи з name a8_orch_user (рецензія дельти #354, п.6), а не перша-ліпша.
  grp="$(awk '/^[[:space:]]+(ansible\.builtin\.)?group:[[:space:]]*$/ { g = NR; next }
    g && /^[[:space:]]+name:[[:space:]]*"\{\{ a8_orch_user \}\}"[[:space:]]*$/ { print g; exit }
    /^- / { g = 0 }' "$TASKS/main.yml")"
  usr="$(first_line '^[[:space:]]+group:[[:space:]]*"\{\{ a8_orch_user \}\}"' "$TASKS/main.yml")"
  if [[ -n "$usr" ]] && { [[ -z "$grp" ]] || ((grp > usr)); }; then
    violations+=("tasks/main.yml: користувач orchestrator з group: (${usr}) без задачі ansible.builtin.group перед ним (${grp:-—}) — на чистій машині роль упаде (S3a)")
  fi
  vimp="$(first_line "$imp_re" "$VERIFY_Y")"
  vj="$(first_line '^- name: V22j' "$VERIFY_Y")"
  if [[ -z "$vimp" || -z "$vj" ]] || ((vimp > vj)); then
    violations+=("verify.yml: import orchestrator-key.yml (${vimp:-—}) не перед V22j (${vj:-—}) — \`--tags verify\` звірить authorized_keys без ключа оркестратора (контрприклад E)")
  fi
  # Інваріант 21 — помічник довіри оркестратора виконується від orchestrator, не від
  # root (hart-inbox #35, 05.12): root-задача в теці користувача йшла за симлінком; від
  # власника ОС не пустить далі його власних прав. Кожна задача, що ЗАПУСКАЄ
  # a8-orch-trust (не встановлює — з dest:), мусить мати become_user a8_orch_user і не
  # мати `become: false` (рецензія дельти #355 44f200e..b11560e, п.1). Коментарі —
  # без впливу (strip_comments).
  while IFS= read -r bad_trust; do
    [[ -n "$bad_trust" ]] && violations+=("tasks/main.yml:$bad_trust: a8-orch-trust запускається не від orchestrator (інваріант 21)")
  done < <(strip_comments "$TASKS/main.yml" | awk -F'\t' '
    function flush() { if (run && !dest && (!bu || bfalse)) print start; run = 0; bu = 0; bfalse = 0; dest = 0 }
    $2 ~ /^- / { flush(); start = $1 }
    $2 ~ /^[[:space:]]+dest:/ { dest = 1 }
    $2 ~ /a8-orch-trust/ { run = 1 }
    $2 ~ /^[[:space:]]+become_user:[[:space:]]*"\{\{ a8_orch_user \}\}"[[:space:]]*$/ { bu = 1 }
    $2 ~ /^[[:space:]]+become:[[:space:]]*(false|no|False)[[:space:]]*$/ { bfalse = 1 }
    END { flush() }')
  for f in "$ROOT"/infra/ansible/group_vars/*.yml; do
    [[ -f "$f" ]] || continue
    while IFS= read -r hit; do
      [[ -z "$hit" ]] && continue
      [[ "${hit#*:}" =~ ^a8_ctl_local_pubkey:[[:space:]]*(\"\"|\'\')?[[:space:]]*(#.*)?$ ]] ||
        violations+=("${f#"$ROOT"/}:${hit%%:*}: a8_ctl_local_pubkey задано в group_vars — ключ оркестратора на A8 береться лише з root-файла (S3a)")
    done < <(grep -nE '^a8_ctl_local_pubkey:' "$f")
  done
fi

# Інваріант 22 — запис і читання вмісту в теках agent ідуть від agent, а не від root.
#
# ЧОМУ. Root-задача в теці користувача йшла за симлінком; від власника ОС не пустить
# далі його власних прав (hart-inbox #35, 05.12). `copy`/`template`/`unarchive`/`script`
# від непривілейованого користувача на A8 (ssh від sudo-користувача, без ACL) падають —
# виміряно, тож у теки agent їх немає зовсім: файл пише сам agent (stdin → install).
# Що ловимо (усі файли задач і хендлерів ролі з підтеками, *.yml і *.yaml):
#   • file/lineinfile/blockinfile/replace/ini_file/authorized_key/get_url/slurp/fetch/
#     assemble/acl і запуск /usr/local/bin/a8-(orch-)trust, що згадують теку agent
#     (змінні тек agent будь-де в задачі, `a8_agent_home` не сам по собі, /home/agent/,
#     ~agent, `user:` агента), — не від root: від agent (чи іншого непривілейованого
#     користувача, як orchestrator у V27) і без `become: false` (будь-які лапки й регістр);
#     `file` не з `state: absent` — ще й з `follow: false`;
#   • copy/template/unarchive/synchronize у теку agent — порушення будь-від-кого;
#   • copy/template/unarchive/script з непривілейованим become_user — порушення будь-куди;
#   • вкладений `block:` — порушення (become вкладених блоків тут не розбираємо);
#   • `stat` у теці agent — від agent або з `get_checksum: false`; `find` — лише від agent;
#   • `command`/`shell`/`raw`, що згадують теку agent, — від agent або з явним
#     `sudo -n -u {{ a8_agent_user }}` / `runuser -u {{ a8_agent_user }}` у самій команді;
#   • become/become_user задачі з блоком ПІСЛЯ підзадач — порушення (Ansible застосовує
#     їх до підзадач незалежно від порядку, а ми — ні);
#   • play a8.yml без `environment: PYTHONNOUSERSITE: "1"` — порушення: модулі від agent
#     інакше виконують ~agent/.local/…/usercustomize.py (виміряно 08.12).
# Задача верхнього рівня — рядок `- ` у першій колонці; підзадача — `- name:`/`- block:`
# з відступом. become/become_user підзадачі перекривають батьківські; батьківські
# зараховуються, лише якщо стоять ПЕРЕД підзадачами. Безіменних задач тут не шукаємо —
# їх не пускає ansible-lint у CI (`name[missing]`). Межа: перевірка текстова — форма,
# якої вона не знає (чужа колекція, flow-стиль `file: {path: …}`, шлях через set_fact чи
# змінні play), пройде.
# Вмикається на справжній ролі (defaults має a8_agent_home), як інваріант 20: синтетичні
# дерева інших інваріантів не несуть ні play з environment, ні справжніх задач.
if [[ -f "$DEFAULTS_Y" ]] && grep -qE '^a8_agent_home:' "$DEFAULTS_Y"; then
AGENT_VARS_RE='a8_(repo_dir|worktrees_dir|logs_dir|queue_dir|container_home|agy_config_dir|claude_token_file|kill_switch_path)'
while IFS= read -r -d '' tf; do
  while IFS= read -r v; do
    [[ -n "$v" ]] && violations+=("${tf#"$ROLE"/}:$v")
  done < <(strip_comments "$tf" | awk -F'\t' -v vars="$AGENT_VARS_RE" '
    function is_false(x) { x = tolower(x); return x ~ /become:[ \t]*["\047]?(false|no)["\047]?[ \t]*$/ }
    function is_true(x) { x = tolower(x); return x ~ /become:[ \t]*["\047]?(true|yes)["\047]?[ \t]*$/ }
    function eff_set() { return cset ? 1 : pset }
    function eff_agent() { return cset ? cagent : pagent }
    function eff_nonroot() { return cset ? cnonroot : pnonroot }
    function eff_false() { return cbset ? cbfalse : pbfalse }
    # Судимо саме root: задача від іншого непривілейованого користувача (orchestrator)
    # за симлінком агента не дістане більше, ніж має сама.
    function eff_root() { return !(eff_set() && eff_nonroot()) || eff_false() }
    function flush(   w) {
      if (!start) return
      w = start ": «" name "» — "
      if ((mod == "copy" || mod == "template" || mod == "unarchive" || mod == "script") && eff_set() && eff_nonroot())
        print w mod " з непривілейованим become_user — на A8 без ACL Ansible файл не передасть (інваріант 22)"
      if (refs) {
        if (mod == "copy" || mod == "template" || mod == "unarchive" || mod == "synchronize")
          print w mod " у теку agent — файл має писати сам agent (інваріант 22)"
        else if ((must[mod] || trust) && eff_root())
          print w mod (trust ? " (помічник довіри)" : "") " у теці agent не від agent (become_user a8_agent_user) — інваріант 22"
        else if (mod == "file" && !stateabsent && !nofollow)
          print w "file у теці agent не з state: absent і без follow: false — інваріант 22"
        else if (mod == "stat" && eff_root() && !nochecksum)
          print w "stat у теці agent від root з контрольною сумою — від agent або get_checksum: false (інваріант 22)"
        else if (cmdmod && !trust && eff_root() && !sudoagent)
          print w cmdmod " у теці agent не від agent і без sudo -u агента в команді — інваріант 22"
      }
      start = 0; refs = 0; mod = ""; trust = 0; cset = 0; cagent = 0; cnonroot = 0
      cbset = 0; cbfalse = 0; stateabsent = 0; nofollow = 0; name = ""; nochecksum = 0; cmdmod = ""; sudoagent = 0
      argst = 0
    }
    function setuser(l, child,   agent, nonroot) {
      agent = (l ~ /become_user:[ \t]*["\047]?(\{\{-? ?a8_agent_user ?-?\}\}|agent)["\047]?[ \t]*$/)
      nonroot = (l !~ /become_user:[ \t]*["\047]?root["\047]?[ \t]*$/)
      if (child) { cset = 1; cagent = agent; cnonroot = nonroot }
      else { pset = 1; pagent = agent; pnonroot = nonroot }
    }
    function scan_refs(l,   t, v) {
      # Судимо ЗНАЧЕННЯ: ключ рядка (`a8_repo_dir: …` у vars:, що перевизначає змінну для
      # іншої теки, як у шаблоні помічника для orchestrator) — не згадка теки agent.
      v = l; sub(/^[ \t]+(- )?[A-Za-z_][A-Za-z0-9_]*:[ \t]*/, "", v)
      if (v ~ vars || v ~ /\/home\/agent\// || v ~ /~agent/) refs = 1
      if (v ~ /a8_agent_home/) {
        t = v; gsub(/\{\{-? ?a8_agent_home ?-?\}\}["\047]?[ \t]*$/, "", t)
        if (t ~ /a8_agent_home/) refs = 1
      }
      if (l ~ /^[ \t]+user:[ \t]*["\047]?(\{\{-? ?a8_agent_user ?-?\}\}|agent)["\047]?[ \t]*$/) refs = 1
    }
    BEGIN {
      split("file lineinfile blockinfile replace ini_file authorized_key get_url slurp fetch assemble acl find", a, " ")
      for (k in a) must[a[k]] = 1
    }
    { l = $2 }
    l ~ /^    +block:[ \t]*$/ || l ~ /^[ \t]+- block:/ { print $1 ": «" name "» — вкладений block: — become вкладених блоків інваріант 22 не розбирає"; }
    l ~ /^- / {
      flush(); pset = 0; pagent = 0; pnonroot = 0; pbfalse = 0; top = 1; hadkids = 0; latewarned = 0; inblock = 0; start = $1
      name = l; sub(/^- (name:[ \t]*)?/, "", name); pname = name; next
    }
    l ~ /^  (block|rescue|always):[ \t]*$/ { inblock = 1 }
    inblock && l ~ /^    - (name|block):/ {
      flush(); top = 0; hadkids = 1; start = $1; name = l; sub(/^[ \t]+- (name:[ \t]*)?/, "", name); next
    }
    # Ключ задачі верхнього рівня ПІСЛЯ підзадач: підзадачі вже скінчились — закриваємо
    # останню, і цей ключ на них не діє (безпечний бік).
    !top && l ~ /^  [A-Za-z_]/ { flush(); top = 1 }
    hadkids && !latewarned && l ~ /^  become(_user)?:/ { latewarned = 1; print $1 ": «" pname "» — become/become_user задачі з блоком після підзадач — перенесіть перед block: (інваріант 22)" }
    l ~ /^  become_user:/ { setuser(l, 0); next }
    l ~ /^  become:/ { if (is_false(l)) pbfalse = 1; next }
    !start { next }
    l ~ /^    +become_user:/ { setuser(l, 1) }
    l ~ /^    +become:/ { cbset = 1; cbfalse = is_false(l) }
    l ~ /^[ \t]+((ansible\.(builtin|posix)|community\.general)\.)?(file|copy|template|lineinfile|blockinfile|replace|ini_file|authorized_key|get_url|slurp|fetch|assemble|acl|unarchive|script|synchronize|stat|find):[ \t]*([a-z_]+=.*)?$/ {
      m = l; sub(/^[ \t]+((ansible\.(builtin|posix)|community\.general)\.)?/, "", m); sub(/:.*/, "", m); mod = m }
    l ~ /^[ \t]+(ansible\.builtin\.)?(command|shell|raw):/ { cmdmod = l; sub(/^[ \t]+(ansible\.builtin\.)?/, "", cmdmod); sub(/:.*/, "", cmdmod) }
    # sudo/runuser -u агента — лише ПЕРШИМ словом команди і без розділювачів оболонки
    # (`a && sudo -u agent b` інакше виправдав би root-`a`), рецензія Hydrogen на daa2810.
    l ~ /^[ \t]+((ansible\.builtin\.)?(command|shell|raw)|cmd):[ \t]*[">|-]*[ \t]*["\047]?(sudo|runuser)([ \t]+-[a-zA-Z]+)*[ \t]+-u[ \t]+["\047]?(\{\{ ?a8_agent_user ?\}\}|agent)["\047]?([ \t]|$)/ && l !~ /(;|&&|\|\||\||`|\$\()/ { sudoagent = 1 }
    l ~ /^[ \t]+argv:[ \t]*\[[ \t]*["\047]?(sudo|runuser)["\047]?[ \t]*,([ \t]*["\047]?-[a-zA-Z]+["\047]?[ \t]*,)*[ \t]*["\047]?-u["\047]?[ \t]*,[ \t]*["\047]?(\{\{ ?a8_agent_user ?\}\}|agent)["\047]?[ \t]*[,\]]/ { sudoagent = 1 }
    # argv списком: ПЕРШИЙ елемент — sudo/runuser, далі лише прапорці, далі -u, далі агент.
    l ~ /^[ \t]+argv:[ \t]*$/ { argst = 1; next }
    argst && l ~ /^[ \t]+- / {
      it = l; sub(/^[ \t]+- [ \t]*/, "", it); gsub(/^["\047]|["\047][ \t]*$/, "", it)
      if (argst == 1) argst = (it == "sudo" || it == "runuser") ? 2 : -1
      else if (argst == 2) argst = (it == "-u") ? 3 : (it ~ /^-[a-zA-Z]+$/ ? 2 : -1)
      else if (argst == 3) { if (it ~ /^\{\{ ?a8_agent_user ?\}\}$/ || it == "agent") sudoagent = 1; argst = -1 }
    }
    tolower(l) ~ /get_checksum=["\047]?(false|no)["\047]?([ \t]|$)/ { nochecksum = 1 }
    tolower(l) ~ /^[ \t]+get_checksum:[ \t]*["\047]?(false|no)["\047]?[ \t]*$/ { nochecksum = 1 }
    l ~ /\/usr\/local\/bin\/a8-(orch-)?trust/ && l !~ /^[ \t]+dest:/ { trust = 1 }
    { scan_refs(l) }
    l ~ /^[ \t]+state:[ \t]*["\047]?absent["\047]?[ \t]*$/ { stateabsent = 1 }
    tolower(l) ~ /^[ \t]+follow:[ \t]*["\047]?(false|no)["\047]?[ \t]*$/ { nofollow = 1 }
    END { flush() }')
done < <(find "$ROLE/tasks" "$ROLE/handlers" -type f \( -name '*.yml' -o -name '*.yaml' \) -print0 2>/dev/null | sort -z)
# PYTHONNOUSERSITE — саме в `environment:` на рівні play (2 пробіли), будь-які лапки.
if [[ -f "$ROOT/infra/ansible/a8.yml" ]] && ! strip_comments "$ROOT/infra/ansible/a8.yml" | cut -f2- | awk '
    /^  environment:[ \t]*$/ { env = 1; next }
    env && /^    PYTHONNOUSERSITE:[ \t]*["\047]?1["\047]?[ \t]*$/ { ok = 1 }
    /^  [^ ]/ || /^- / { env = 0 }
    END { exit ok ? 0 : 1 }'; then
  violations+=("infra/ansible/a8.yml: play без environment PYTHONNOUSERSITE: \"1\" — модулі від agent виконають ~agent/.local/…/usercustomize.py (інваріант 22)")
fi
fi

# Інваріант 24 — двері з libexec Ansible запускає без змінних play (V29g на A8, 17.12).
#
# ЧОМУ. a8.yml задає всім задачам `PYTHONNOUSERSITE=1` (інваріант 22), а двері з #377
# відмовляють на будь-яку непорожню `PYTHON*` (ADR-044 п.5, умова 2). Проба, що кличе
# двері напряму, отримувала відмову середовища: V29f впала, а V29f5–f6 (чекають 126 і
# «ВІДХИЛЕНО») проходили саме нею, нічого не довівши. Тому:
#   • задача, що ЗАПУСКАЄ /usr/local/libexec/a8-orch/… (перший елемент argv, `cmd:`, вільна
#     форма `command`/`shell`/`raw`, зокрема багаторядкова `>-`/`|`, і кожна команда
#     `shell` після `&&`, `||`, `;`, `|`), робить це через `env -u PYTHONNOUSERSITE`
#     (`/usr/bin/env`, `/bin/env` чи `env`; `-u` — ПЕРЕД дверима) — інакше порушення;
#     виняток — задача з «dirty environment» у name, і лише в verify.yml: вона навмисно
#     бере брудне середовище;
#   • якщо такі задачі є в verify.yml, там є й проба «dirty environment», а `that:`
#     assert-задачі verify.yml вимагає від її register і `rc == 126`, і
#     `'середовище з' in <reg>.stderr` — перевірка середовища жива на встановленій копії;
#   • register чистої проби, від якої `that:` чекає `rc == 126`, звіряється й з
#     `'середовище з' not in <reg>.stderr`: 126 дає і відмова середовища.
# Читаємо tasks/ і handlers/ з підтеками, `*.yml` і `*.yaml`, без коментарів
# (strip_comments); умови assert беремо лише з елементів `that:` задач `assert`, тож
# коментар чи `fail_msg` з тим самим текстом вимогу не закриває. argv — у трьох формах:
# `[…]` в рядку, `[` з елементами на наступних рядках (так його переносить prettier) і
# блоковий список; порожній рядок усередині списку його не обриває.
# Межа: перевірка текстова. Пройде непоміченим: шлях дверей через змінну; двері не першим
# словом команди (`VAR=1 <двері>`, `$(…)`, `( … )`, `sh -c "…"`, `sudo`, `timeout`); кома в
# лапках усередині `argv: […]`; значення `command:` на наступному рядку без `>`/`|`; assert
# з `when:`, що його вимикає; проба, винесена в include з іншої ролі; `script:`; чужа
# колекція. `that:` у формі, якої розбір не знає (`that: >-`, flow `[…]`, `a and b`,
# `rc==126` без пробілів, `assert: {…}`): для брудної проби це ПОРУШЕННЯ (умови не знайдено —
# fail closed), а для чистої вимога `not in` мовчки не вмикається.
door_files=()
for d in "$TASKS" "$ROLE/handlers"; do
  [[ -d "$d" ]] || continue
  while IFS= read -r -d '' f; do door_files+=("$f"); done < <(find "$d" -type f \( -name '*.yml' -o -name '*.yaml' \) -print0 | sort -z)
done
door_runs="$(for f in "${door_files[@]}"; do
  strip_comments "$f" | awk -F'\t' -v file="${f#"$ROOT"/}" '
    function trim(x) { gsub(/^[ \t"\047]+|[ \t"\047]+$/, "", x); return x }
    function isdoor(x) { return x ~ /^\/usr\/local\/libexec\/a8-orch\/./ }
    function isenv(x) { return x == "env" || x == "/usr/bin/env" || x == "/bin/env" }
    function ind(x) { match(x, /^[ \t]*/); return RLENGTH }
    # judge — один виклик: список слів через кому. Двері першим словом — брудно; env
    # перед дверима — чисто лише з `-u PYTHONNOUSERSITE` між env і дверима.
    # Порожні елементи відкидаються: порожній чи закоментований рядок у списку, кома в
    # кінці рядка дають їх, а порожній a[1] мовчки знімав би вирок (дельта-рецензія #391).
    function judge(list,   t, m, n, a, i, j, k, v, x) {
      m = split(list, t, ","); n = 0
      for (i = 1; i <= m; i++) { x = trim(t[i]); if (x != "") a[++n] = x }
      if (n == 0) return
      if (isdoor(a[1])) { mark("dirty"); return }
      if (!isenv(a[1])) return
      for (j = 2; j <= n; j++) if (isdoor(a[j])) break
      if (j > n) return
      v = "badenv"
      for (k = 2; k < j - 1; k++) if (a[k] == "-u" && a[k + 1] == "PYTHONNOUSERSITE") v = "clean"
      mark(v)
    }
    # judge_sh — рядок shell: кожна команда між &&, ||, ;, | судиться окремо.
    function judge_sh(s,   n, c, i) {
      n = split(s, c, /(&&|\|\||;|\|)/)
      for (i = 1; i <= n; i++) { gsub(/^[ \t]+|[ \t]+$/, "", c[i]); gsub(/[ \t]+/, ",", c[i]); judge(c[i]) }
    }
    # Найгірший вирок задачі лишається: dirty > badenv > clean.
    function mark(v) { if (kind == "dirty" || (kind == "badenv" && v == "clean")) return; kind = v }
    # Порожній register — «-»: таб для read — пробільний IFS, два таби поспіль злилися б,
    # і шлях файла зсунувся б у поле register (так було до рецензії #391).
    function flush() { if (kind != "") print (start == "" ? 0 : start) "\t" kind "\t" (reg == "" ? "-" : reg) "\t" file "\t" name
      kind = ""; reg = ""; name = ""; blk = 0; flow = 0; scal = 0; items = "" }
    scal && ($2 ~ /^[ \t]*$/ || ind($2) > sind) { items = items ssep $2; next }
    scal { scal = 0; judge_sh(items); items = "" }
    $2 ~ /^[ \t]*- name:/ { flush(); start = $1; name = $2; sub(/^[ \t]*- name:[ \t]*/, "", name); next }
    $2 ~ /^[ \t]+register:/ { reg = $2; sub(/^[ \t]+register:[ \t]*/, "", reg); reg = trim(reg) }
    # Кінець списку — `]` наприкінці рядка, не будь-яка: `{{ x[0] }}` усередині елемента
    # не обриває список (дельта-рецензія #391: однорядковий список обрізався за першою `]`).
    flow { l = $2; done = (l ~ /\][ \t]*$/); sub(/\][ \t]*$/, "", l); items = items "," l
      if (done) { flow = 0; judge(items) }; next }
    blk && $2 ~ /^[ \t]*$/ { next }
    blk && items == "" && $2 ~ /^[ \t]+\[/ { blk = 0; flow = 1; l = $2; sub(/^[ \t]+\[/, "", l)
      done = (l ~ /\][ \t]*$/); sub(/\][ \t]*$/, "", l); items = l
      if (done) { flow = 0; judge(items) }; next }
    blk && $2 ~ /^[ \t]+- / { it = $2; sub(/^[ \t]+- /, "", it); items = items (items == "" ? "" : ",") it; next }
    blk { blk = 0; judge(items) }
    $2 ~ /^[ \t]+argv:[ \t]*\[/ { l = $2; sub(/^[ \t]+argv:[ \t]*\[/, "", l)
      if (l ~ /\][ \t]*$/) { sub(/\][ \t]*$/, "", l); judge(l) } else { flow = 1; items = l }; next }
    $2 ~ /^[ \t]+argv:[ \t]*$/ { blk = 1; items = ""; next }
    $2 ~ /^[ \t]+(cmd|(ansible\.builtin\.)?(command|shell|raw)):[ \t]*[^ \t]/ {
      l = $2; sub(/^[ \t]+[a-z._]+:[ \t]*/, "", l)
      # `|` зберігає рядки — кожен рядок окрема команда; `>` складає їх в одну.
      if (l ~ /^[|>][-+0-9]*[ \t]*$/) { scal = 1; sind = ind($2); ssep = (l ~ /^\|/) ? ";" : " "; items = ""; next }
      judge_sh(l) }
    END { if (blk) judge(items); if (flow) judge(items); if (scal) judge_sh(items); flush() }'
done)"
# Елементи `that:` усіх assert-задач verify.yml, без лапок і зайвих пробілів.
assert_that="$(strip_comments "$VERIFY_Y" | awk -F'\t' '
  function norm(x) { gsub(/^[ \t]+|[ \t]+$/, "", x)
    if (x ~ /^".*"$/ || x ~ /^\047.*\047$/) x = substr(x, 2, length(x) - 2)
    gsub(/[ \t]+/, " ", x); return x }
  $2 ~ /^[ \t]*- name:/ { asrt = 0; that = 0; next }
  that && $2 ~ /^[ \t]*$/ { next }
  that && $2 ~ /^[ \t]+- / { l = $2; sub(/^[ \t]+- /, "", l); print norm(l); next }
  that { that = 0 }
  $2 ~ /^[ \t]+(ansible\.builtin\.)?assert:[ \t]*$/ { asrt = 1; next }
  asrt && $2 ~ /^[ \t]+that:[ \t]*$/ { that = 1; next }
  asrt && $2 ~ /^[ \t]+that:[ \t]*[^ \t[]/ { l = $2; sub(/^[ \t]+that:[ \t]*/, "", l); print norm(l) }')"
has_that() { grep -qxF -- "$1" <<<"$assert_that"; }
dirty_probe=""
while IFS=$'\t' read -r dl dk dreg dfile dname; do
  [[ -z "$dl" ]] && continue
  [[ "$dreg" == "-" ]] && dreg=""
  case "$dk" in
    dirty)
      if [[ "$dname" != *"dirty environment"* ]]; then
        violations+=("$dfile:$dl: двері з libexec запускаються зі змінними play — потрібно /usr/bin/env -u PYTHONNOUSERSITE (інваріант 24)")
      elif [[ "$dfile" != */verify.yml ]]; then
        violations+=("$dfile:$dl: «dirty environment» поза verify.yml — брудний запуск дверей дозволено лише пробі (інваріант 24)")
      else
        dirty_probe="$dreg"
      fi ;;
    badenv) violations+=("$dfile:$dl: env перед дверима без -u PYTHONNOUSERSITE (інваріант 24)") ;;
    clean)
      if [[ -n "$dreg" && "$dfile" == */verify.yml ]] && has_that "${dreg}.rc == 126" &&
        ! has_that "'середовище з' not in ${dreg}.stderr"; then
        violations+=("verify.yml:$dl: assert чекає від ${dreg} 126, але не відрізняє відмову середовища — потрібно 'середовище з' not in ${dreg}.stderr (інваріант 24)")
      fi ;;
  esac
done <<<"$door_runs"
if grep -qP '\tclean\t[^\t]*\t[^\t]*verify\.yml\t' <<<"$door_runs"; then
  if [[ -z "$dirty_probe" ]]; then
    violations+=("verify.yml: двері запускаються, але проби «dirty environment» немає — перевірку середовища на встановленій копії ніщо не доводить (інваріант 24)")
  else
    has_that "'середовище з' in ${dirty_probe}.stderr" ||
      violations+=("verify.yml: проба «dirty environment» (${dirty_probe}) без assert 'середовище з' in ${dirty_probe}.stderr (інваріант 24)")
    has_that "${dirty_probe}.rc == 126" ||
      violations+=("verify.yml: проба «dirty environment» (${dirty_probe}) без assert ${dirty_probe}.rc == 126 (інваріант 24)")
  fi
fi

# Інваріант 23 — кожна умова задачі розбирається Jinja так, як її загортає Ansible.
#
# Ansible перетворює `that:` у assert, `when:`, `failed_when:`, `changed_when:` і `until:` на
# `{% if <умова> %}`. Там Jinja не приймає вбудований `x if y else z` без дужок: `expected token
# 'end of statement block', got 'if'`. Ні `--syntax-check`, ні `ansible-lint` умов не розбирають,
# тож V27d у verify.yml (S3a, #354) падав лише на живому `--tags verify` на A8 (15.12) і зупиняв
# усі перевірки після себе.
#
# Умови беремо з розібраного YAML (модуль `yaml`): так блокові скаляри (`- >-`), YAML-лапки
# (`''`) й інлайн-списки читаються точно. Без `yaml` — обережний рядковий розбір лише
# однорядкових умов (блокові скаляри й інлайн-списки пропускаються, а не вгадуються). Перевірки:
# завжди — `if` на нульовій глибині дужок і поза лапками (лише стандартний Python); де є
# `jinja2` — ще й точний розбір у `{% if %}`. Умови з `{{`/`{%` Ansible сам попереджає — їх тут
# не судимо. Перевірка з `jinja2` залежить від середовища (у задачі CI «Guard-скрипти» вона є),
# тож обов'язкова частина — перша.
read -ra a8_py <<<"${CHECK_A8_PYTHON:-python3}"
while IFS= read -r v; do
  [[ -n "$v" ]] && violations+=("$v")
done < <("${a8_py[@]}" -I - "$ROLE" "$ROOT" <<'PY' 2>&1
import os, re, sys
role, root = sys.argv[1], sys.argv[2]
KEYS = ("when", "failed_when", "changed_when", "until")
try:
    import yaml
except ImportError:
    yaml = None
try:
    import jinja2
except ImportError:
    jinja2 = None

def files():
    for d in ("tasks", "handlers"):
        for dirpath, _, names in os.walk(os.path.join(role, d)):
            for n in sorted(names):
                if n.endswith((".yml", ".yaml")):
                    f = os.path.join(dirpath, n)
                    yield f, os.path.relpath(f, root)

def as_list(v):
    return v if isinstance(v, list) else [v]

def from_yaml(f, rel, out):
    class Loader(yaml.SafeLoader):
        pass
    Loader.add_multi_constructor("!", lambda loader, suffix, node: None)
    try:
        with open(f, encoding="utf-8") as fh:
            data = yaml.load(fh, Loader=Loader)
    except yaml.YAMLError as e:
        print(f"{rel}: інваріант 23 НЕ ПЕРЕВІРЕНО — YAML не розбирається ({str(e).splitlines()[0]})")
        return
    def walk(tasks):
        for t in tasks if isinstance(tasks, list) else []:
            if not isinstance(t, dict):
                continue
            for blk in ("block", "rescue", "always"):
                walk(t.get(blk))
            for k in KEYS:
                if t.get(k) is not None:
                    out.extend((rel, k, x) for x in as_list(t[k]))
            a = t.get("ansible.builtin.assert", t.get("assert"))
            if isinstance(a, dict) and a.get("that") is not None:
                out.extend((rel, "that", x) for x in as_list(a["that"]))
    walk(data)

KEY_RE = re.compile(r"^(\s*)(?:- )?(when|failed_when|changed_when|until|that):(?:\s+(.*))?$")
ITEM_RE = re.compile(r"^(\s*)-\s+(.*)$")
BLOCK_RE = re.compile(r"(?:^|:|-)\s*[|>][+-]?\s*$")

def scalar(v):
    """Однорядковий YAML-скаляр → рядок; блокові й інлайн-списки → None (не вгадуємо)."""
    v = v.strip()
    if not v or v[0] in "|>[{&*!":
        return None
    if v[0] == "'":
        return v[1:-1].replace("''", "'") if len(v) >= 2 and v[-1] == "'" else None
    if v[0] == '"':
        return v[1:-1].replace('\\"', '"').replace("\\\\", "\\") if len(v) >= 2 and v[-1] == '"' else None
    return v

def strip_comment(line):
    q = None
    for i, c in enumerate(line):
        if q:
            if c == q:
                q = None
        elif c in "'\"":
            q = c
        elif c == "#" and (i == 0 or line[i - 1] in " \t"):
            return line[:i]
    return line

def from_lines(f, rel, out):
    cond = None  # відступ ключа відкритого списку умов
    skip = None  # відступ рядка, що відкрив чужий блоковий скаляр
    with open(f, encoding="utf-8") as fh:
        for raw in fh:
            line = strip_comment(raw.rstrip("\n"))
            if not line.strip():
                continue
            ind = len(line) - len(line.lstrip())
            if skip is not None:
                if ind > skip:
                    continue
                skip = None
            if cond is not None:
                m = ITEM_RE.match(line)
                if m and len(m.group(1)) >= cond[1]:
                    x = scalar(m.group(2))
                    if x is not None:
                        out.append((rel, cond[0], x))
                    elif BLOCK_RE.search(line):
                        skip = ind
                    continue
                if ind <= cond[1]:
                    cond = None
            m = KEY_RE.match(line)
            if m:
                val = (m.group(3) or "").strip()
                if not val:
                    cond = (m.group(2), len(m.group(1)))
                else:
                    x = scalar(val)
                    if x is not None:
                        out.append((rel, m.group(2), x))
                    elif BLOCK_RE.search(line):
                        skip = ind
                continue
            if BLOCK_RE.search(line):
                skip = ind

def bare_if(expr):
    depth, q, i = 0, None, 0
    while i < len(expr):
        c = expr[i]
        if q:
            if c == q:
                q = None
        elif c in "'\"":
            q = c
        elif c in "([{":
            depth += 1
        elif c in ")]}":
            depth -= 1
        elif depth == 0 and expr.startswith("if", i) and (i == 0 or not (expr[i - 1].isalnum() or expr[i - 1] == "_")) \
                and (i + 2 == len(expr) or not (expr[i + 2].isalnum() or expr[i + 2] == "_")):
            return True
        i += 1
    return False

found = []
for f, rel in files():
    (from_yaml if yaml else from_lines)(f, rel, found)
env = jinja2.Environment() if jinja2 else None
for rel, k, x in found:
    if isinstance(x, bool) or x is None:
        continue
    if isinstance(x, (dict, list)):
        # `- a is search('b: c')` без лапок навколо всього рядка (V30d, 24.12).
        print(f"{rel}: умова {k} — не рядок: YAML прочитав «: » як словник, а він завжди «істина»; візьміть умову в лапки: {str(x)[:90]}")
        continue
    e = " ".join(str(x).split())
    if "{{" in e or "{%" in e:
        continue
    if bare_if(e):
        print(f"{rel}: умова {k} з `if` поза дужками — Ansible загорне її в `{{% if %}}`, і Jinja відмовить: {e[:90]}")
    elif env is not None:
        try:
            env.parse("{% if " + e + " %}x{% endif %}")
        except jinja2.TemplateSyntaxError as err:
            print(f"{rel}: умова {k} не розбирається Jinja в `{{% if %}}` ({err.message}): {e[:90]}")
PY
)

# Інваріант 25 — ufw-обв'язку docker ставить роль, у формі, яку описано (#117, 17.12).
#
# ЧОМУ. До 17.12 drop-in ufw-reload.conf і блок DOCKER-USER в /etc/ufw/after.rules
# стояли на A8 руками: чистий клон машину не відтворював (CLAUDE.md §0 п.5). На них
# тримається egress: ланцюг DOCKER-USER оголошує блок, а zz-a8-egress.conf повертає
# правила ПІСЛЯ `ufw reload` з ufw-reload.conf — лише якщо його ім'я сортується пізніше.
# Застосовують роль віддалено (консоль A8 — окремий клопіт, yurii 17.12), тож:
#   • tasks/main.yml ставить docker.service.d/ufw-reload.conf, files/ufw-reload.conf
#     робить `ufw reload` у ExecStartPost, і ім'я egress-drop-in'а сортується після нього;
#   • blockinfile на /etc/ufw/after.rules з маркером «# {mark} A8 DOCKER-USER» (його ж
#     шукає a8-manual-state.sh, V25), з `:DOCKER-USER - [0:0]`, RETURN для
#     RELATED,ESTABLISHED і ПІСЛЯ нього `-i {{ a8_lan_iface }} -j DROP` (захист, заради
#     якого блок існує, — рецензії #392), `create: false` (немає ufw — падати, а не
#     писати фільтр з нуля) і `backup: true`; перед ним — assert, що a8_lan_iface є
#     серед ansible_facts['interfaces'] (чуже ім'я — DROP мовчки нічого не ріже);
#   • жодна задача чи хендлер ролі не кличе ufw (reload/enable/allow/… чи модуль ufw;
#     рядки `name:` — не виклик): правка ролі не перебудовує фільтр посеред прогону.
# Межа: перевірка текстова. Пройдуть: ufw через змінну чи скрипт з files/; прапорці між
# `ufw` і дією (`ufw --dry-run reload`); виклик у `argv:` по рядку на елемент; рестарт
# docker хендлером, після якого drop-in сам робить `ufw reload` (див. коментар 12b);
# порядок рядків у ядрі — лише у файлі (рецензії #392: Neon 3.1–3.3, 4.1).
if [[ -f "$DEFAULTS_Y" ]] && grep -qE '^a8_agent_home:' "$DEFAULTS_Y"; then
  M25="$(strip_comments "$TASKS/main.yml" | cut -f2-)"
  UFW_DROPIN='/etc/systemd/system/docker.service.d/ufw-reload.conf'
  if ! grep -qE "^[[:space:]]+dest:[[:space:]]*\"?${UFW_DROPIN//./\\.}\"?[[:space:]]*$" <<<"$M25"; then
    violations+=("tasks/main.yml: роль не ставить $UFW_DROPIN — ufw-обв'язка знову лише рукою (інваріант 25)")
  fi
  if ! grep -qE "^ExecStartPost=.*ufw reload" "$ROLE/files/ufw-reload.conf" 2>/dev/null; then
    violations+=("files/ufw-reload.conf: немає ExecStartPost з \`ufw reload\` (інваріант 25)")
  fi
  egress_dest="$(grep -oE 'dest:[[:space:]]*"?/etc/systemd/system/docker\.service\.d/[^"[:space:]]*egress[^"[:space:]]*' <<<"$M25" | head -1 | sed -E 's#.*/##' || true)"
  if [[ -n "$egress_dest" ]] && [[ "$(printf '%s\n' "$egress_dest" ufw-reload.conf | LC_ALL=C sort | tail -1)" != "$egress_dest" ]]; then
    violations+=("tasks/main.yml: egress-drop-in $egress_dest сортується раніше за ufw-reload.conf — ufw reload зітре egress-правила (інваріант 25)")
  fi
  blk="$(awk '
    /^- name:/ { if (bi && path) { print buf; exit } ; bi = 0; path = 0; buf = "" }
    { buf = buf "\n" $0 }
    /^[[:space:]]+(ansible\.builtin\.)?blockinfile:[[:space:]]*$/ { bi = 1 }
    /^[[:space:]]+path:[[:space:]]*"?\/etc\/ufw\/after\.rules"?[[:space:]]*$/ { path = 1 }
    END { if (bi && path) print buf }' <<<"$M25")"
  if [[ -z "$blk" ]]; then
    violations+=("tasks/main.yml: немає blockinfile на /etc/ufw/after.rules — блок DOCKER-USER знову лише рукою (інваріант 25)")
  else
    grep -qE "^[[:space:]]+marker:[[:space:]]*[\"']# \{mark\} A8 DOCKER-USER[\"'][[:space:]]*$" <<<"$blk" ||
      violations+=("tasks/main.yml: blockinfile after.rules без маркера «# {mark} A8 DOCKER-USER» — V25 (a8-manual-state.sh) блоку не знайде (інваріант 25)")
    grep -qF ':DOCKER-USER - [0:0]' <<<"$blk" ||
      violations+=("tasks/main.yml: блок after.rules не оголошує :DOCKER-USER - [0:0] (інваріант 25)")
    grep -qE '^[[:space:]]+create:[[:space:]]*(false|no)[[:space:]]*$' <<<"$blk" ||
      violations+=("tasks/main.yml: blockinfile after.rules без create: false — без ufw роль писала б фільтр з нуля (інваріант 25)")
    grep -qE '^[[:space:]]+backup:[[:space:]]*(true|yes)[[:space:]]*$' <<<"$blk" ||
      violations+=("tasks/main.yml: blockinfile after.rules без backup: true (інваріант 25)")
    r25="$(grep -nE '^[[:space:]]+-A DOCKER-USER -m conntrack --ctstate RELATED,ESTABLISHED -j RETURN[[:space:]]*$' <<<"$blk" | head -1 | cut -d: -f1 || true)"
    d25="$(grep -nE '^[[:space:]]+-A DOCKER-USER -i \{\{ a8_lan_iface \}\} -j DROP[[:space:]]*$' <<<"$blk" | head -1 | cut -d: -f1 || true)"
    if [[ -z "$d25" ]]; then
      violations+=("tasks/main.yml: блок after.rules без «-A DOCKER-USER -i {{ a8_lan_iface }} -j DROP» — вхідні з LAN у контейнери ніщо не ріже (інваріант 25)")
    elif [[ -z "$r25" ]] || ((r25 > d25)); then
      violations+=("tasks/main.yml: блок after.rules без RETURN для RELATED,ESTABLISHED перед DROP (інваріант 25)")
    fi
  fi
  if ! grep -qE "a8_lan_iface in ansible_facts\[['\"]interfaces['\"]\]" <<<"$M25"; then
    violations+=("tasks/main.yml: немає assert, що a8_lan_iface є серед ansible_facts['interfaces'] — з чужим ім'ям DROP мовчки нічого не ріже (інваріант 25)")
  fi
  while IFS= read -r -d '' tf; do
    while IFS=$'\t' read -r ln line; do
      [[ -z "$ln" ]] && continue
      violations+=("${tf#"$ROOT"/}:$ln: роль кличе ufw — правка ролі не має перебудовувати фільтр (інваріант 25)")
    done < <(strip_comments "$tf" | grep -vE $'^[0-9]+\t[[:space:]]*(- )?name:' | grep -E $'^[0-9]+\t.*((community\\.general\\.)?ufw:|(^|[[:space:],\'"[/])ufw[[:space:],\'"]+(reload|enable|disable|allow|deny|reject|limit|reset|route|insert|delete|default|logging))')
  done < <(find "$TASKS" "$ROLE/handlers" -type f \( -name '*.yml' -o -name '*.yaml' \) -print0 2>/dev/null | sort -z)
fi

# Інваріант 26 — змінений скрипт egress застосовується одразу, а не через ≤30 хв.
#
# ЧОМУ. 2026-12-21: #399 додав домени agy в a8_egress_domains; роль переписала
# /usr/local/bin/a8-egress-refresh, але набір лишився старим до тіку таймера. verify
# одразу після застосування впав на V26g (AGY_OAUTH_BLOCKED) і пройшов лише після
# ручного `systemctl start a8-egress-refresh.service`. Тому, якщо tasks/main.yml ставить
# a8-egress-refresh.sh.j2:
#   • задача встановлення має `register: <змінна>`;
#   • ПІСЛЯ неї є задача з `a8-egress-refresh.service` і `state: started|restarted`,
#     умова якої посилається на ту змінну (`<змінна> is changed` чи `<змінна>.changed`);
#   • ця задача стоїть ПІСЛЯ встановлення a8-egress-rules.sh.j2, якщо роль його ставить:
#     за примусу скрипт оновлення сам кличе `a8-egress-rules apply`, і на чистій машині
#     до встановлення правил впав би з 127 (рецензія Hydrogen, PR #400).
# Юніт — саме в полі `name:` модуля (а не підрядком у `- name:` задачі), значення
# `src:`/`name:`/`state:` — без лапок, у подвійних чи одинарних (контрприклади Neon
# №3–4, PR #400). Межа: текстова перевірка одного файла, задачі ріже по `^- `, тож
# задачі egress усередині `block:` злилися б в одну і дали б хибне падіння; не
# доводить, що умова справжня (`or true` пройде) і що задача не під `tags:`, яких
# застосування не бере. Живий стан — V26g одразу після застосування, без ручного кроку.
M26="$(strip_comments "$TASKS/main.yml" 2>/dev/null | cut -f2- || true)"
if grep -qE "^[[:space:]]+src:[[:space:]]*[\"']?a8-egress-refresh\\.sh\\.j2[\"']?[[:space:]]*\$" <<<"$M26"; then
  r26="$(awk '
    function flush() {
      if (blk ~ /\n[ \t]+src:[ \t]*["\047]?a8-egress-refresh\.sh\.j2["\047]?[ \t]*\n/) {
        inst = 1; v = blk; if (match(v, /\n[ \t]+register:[ \t]*[A-Za-z_][A-Za-z0-9_]*/)) { v = substr(v, RSTART, RLENGTH); sub(/.*register:[ \t]*/, "", v); reg = v } else reg = ""
        print "reg\t" reg
      } else if (inst && reg != "" && blk ~ /\n[ \t]+name:[ \t]*["\047]?a8-egress-refresh\.service["\047]?[ \t]*\n/ &&
        blk ~ /\n[ \t]+state:[ \t]*["\047]?(started|restarted)["\047]?[ \t]*\n/ &&
        (index(blk, reg " is changed") || index(blk, reg ".changed"))) print "start\t" n
      if (blk ~ /\n[ \t]+src:[ \t]*["\047]?a8-egress-rules\.sh\.j2["\047]?[ \t]*\n/) print "rules\t" n
      blk = "\n"; n++
    }
    /^- / { flush() }
    { blk = blk $0 "\n" }
    END { flush() }' <<<"$M26")"
  reg26="$(grep -m1 $'^reg\t' <<<"$r26" | cut -f2 || true)"
  if [[ -z "$reg26" ]]; then
    violations+=("tasks/main.yml: задача з a8-egress-refresh.sh.j2 без register — новий домен діятиме лише з тіком таймера, до 30 хв (інваріант 26)")
  elif ! grep -q $'^start\t' <<<"$r26"; then
    violations+=("tasks/main.yml: після встановлення a8-egress-refresh немає задачі, що запускає a8-egress-refresh.service при «$reg26 is changed» — набір egress відстає від списку доменів до 30 хв (інваріант 26)")
  else
    start26="$(grep -m1 $'^start\t' <<<"$r26" | cut -f2)"
    rules26="$(grep -m1 $'^rules\t' <<<"$r26" | cut -f2 || true)"
    if [[ -n "$rules26" ]] && ((start26 < rules26)); then
      violations+=("tasks/main.yml: a8-egress-refresh.service запускається до встановлення a8-egress-rules — за примусу на чистій машині впаде з 127 (інваріант 26)")
    fi
  fi
fi

if [[ ${#violations[@]} -gt 0 ]]; then
  echo "::error::Інваріанти ролі A8 порушено (${#violations[@]}):" >&2
  for v in "${violations[@]}"; do
    echo "  • $v" >&2
  done
  echo >&2
  echo "Пояснення кожного інваріанта — у шапці tools/scripts/check-ansible-a8.sh." >&2
  exit 1
fi

echo "✓ Інваріанти ролі A8: include_tasks з apply, pipefail під bash, контейнер через argv, зонд без shell-змінних і без login-shell, обгортка через a8-guard check-run, verify не судить про машину за змінною play'ю, булеві змінні в умовах через | bool, образ агента несе всі бібліотеки воркера й модулі тестів приймання, образ збирається з --network host, а агент запускається без --network, uv sync агента ставить те саме, що CI, docker без IPv6, живий вимір фільтра V20 з IPv4-пробою поза allowlist і контролем, prune з ролі не чіпає образ агента (label!=hart.keep=true + LABEL у Dockerfile), ключ у authorized_keys — лише з restrict і command=, ключ a8-ctl у змінних — у форматі a8_ctl_pubkey_re, ключ оркестратора на A8 — з root-файла до відкликання і перед V22j, git на хості не виконує підкладене контейнером (.git/config і hooks :ro, hgit, хуки контейнера в container-home), запис у теки agent — від agent, ufw-обв'язку docker ставить роль без ufw reload, двері з libexec — без змінних play і з пробою брудного середовища, змінений скрипт egress оновлює набір одразу"

