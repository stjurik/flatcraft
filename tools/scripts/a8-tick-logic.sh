#!/usr/bin/env bash
# a8-tick-logic.sh — логіка РІШЕНЬ демона черги A8, окремо від запуску.
#
# ЧОМУ ОКРЕМО. Демон (`infra/ansible/roles/a8/templates/a8-tick.sh.j2`) робить
# побічні дії: worktree, контейнер, push. Їх у CI не доведеш. Рішення — чи брати
# задачу, як назвати вихід, чи ставити паузу — чисті функції від входу, і саме
# вони визначають, чи демон зробить шкоду. Тому вони тут, під тестом
# (`a8-tick-logic.test.sh`), а демон їх лише викликає.
#
# Використання (CLI — так їх кличе демон):
#   a8-tick-logic.sh validate <task.json>        → "ok" (exit 0) | "reject <поля>" (exit 3)
#   a8-tick-logic.sh guard-state <rc>            → ok | kill_switch | daily_limit | paused | guard_error
#   a8-tick-logic.sh classify <rc> <log> [виконавець] → "<клас> <деталь>"
#   a8-tick-logic.sh should-pause <limit> <файл> → "pause" (exit 0) | "continue" (exit 1)
#   a8-tick-logic.sh acceptance-violations <task.json> < змінені шляхи
#                                                → зачеплені тести приймання (exit 1) | нічого (exit 0)
#   a8-tick-logic.sh agy-settings <налаштування agy> <шаблон дозволів> <worktree>
#                                                → налаштування з профілем «виконавець» (exit 0) | відмова (exit 1)
#   a8-tick-logic.sh login-chunks <тека agy>     → уривки входу Google (exit 0) | немає (exit 1); вивід — секрет
#   a8-tick-logic.sh quota-wait <файл> <epoch>   → "wait <epoch>" (exit 0) | "go[ expired|invalid]" (exit 1)
#
# Або `source` і виклик функцій a8_* напряму.
set -uo pipefail

# ─── Запис черги ────────────────────────────────────────────────────────────
# Два НЕЗАЛЕЖНІ поля, два різні «ні» (рішення yurii, 2026-09-18, Q1-а):
#
#   source — ДОВІРА до тексту задачі (OQ-34): human | external | derived.
#            Режим (а) OQ-34: доки звужені набори дозволів для external/derived
#            не реалізовані й не покриті тестом, приймається лише human.
#            Це НЕ те саме, що «невідоме значення», тому окрема причина.
#   origin — ДЖЕРЕЛО задачі (CLAUDE.md §0, «три джерела, інших немає»):
#            direction (напрямок yurii) | analytics (аналітика платформи) |
#            feedback (зворотний зв'язок користувачів і виробництва).
#
# Плюс oracle (docs/02: задача без оракула в роботу не береться), id і prompt.
#
# Необов'язкові поля смуги виконавця (orchestrator-autonomy.md §8, PR-B #262):
#   executor         — хто виконує: gemini (agy) | claude. Немає поля — claude,
#                      як до смуги. Порожній рядок чи інше значення — відмова:
#                      «мабуть, claude» сховало б помилку в записі оркестратора.
#   acceptance_tests — шляхи тестів приймання (від кореня репо). Їх пише Claude
#                      до запуску; виконавцю правити їх заборонено (§8 п.1).
#   oracle_failures  — скільки разів оракул червонів на виконавці gemini; пише
#                      тік, не оркестратор (§8 п.4: на другому — claude).
A8_SOURCES_KNOWN="human external derived"
A8_ORIGINS_KNOWN="direction analytics feedback"
A8_EXECUTORS_KNOWN="gemini claude"
# Перевизначається лише тестом або свідомою зміною режиму OQ-34.
A8_SOURCES_ALLOWED="${A8_SOURCES_ALLOWED:-human}"

_a8_in_list() { # _a8_in_list <значення> <список через пробіл>
  local v="$1" item
  for item in $2; do [[ "$item" == "$v" ]] && return 0; done
  return 1
}

# a8_validate_task <файл> — друкує "ok" або "reject <причина>[,<причина>...]".
#
# Причини названі ПОЛЕМ (`source:not-allowed`, `origin:missing` …), і
# перелічуються ВСІ, а не перша: запис у журналі мусить казати, котре саме поле
# відхилило задачу, а два fail closed — це два різні «ні».
a8_validate_task() {
  local file="$1" reasons=() id src origin oracle prompt
  if ! jq -e 'type == "object"' "$file" >/dev/null 2>&1; then
    echo "reject json"
    return 3
  fi
  # Поле, що є, але не рядок (`"oracle": {}`), — не «порожнє», а невалідне:
  # `tostring` зробив би з нього непорожній текст і пропустив би задачу.
  local f
  for f in id source origin oracle prompt executor; do
    if jq -e --arg k "$f" 'has($k) and (.[$k] | type) != "string"' "$file" >/dev/null; then
      reasons+=("$f:not-string")
    fi
  done
  id="$(jq -r '.id | strings' "$file")"
  src="$(jq -r '.source | strings' "$file")"
  origin="$(jq -r '.origin | strings' "$file")"
  oracle="$(jq -r '.oracle | strings' "$file")"
  prompt="$(jq -r '.prompt | strings' "$file")"

  # id іде в ім'я гілки й шляхи. Лише безпечний алфавіт — інакше
  # `../`, пробіл чи `;` у полі черги стали б частиною команди git/шляху.
  # Плюс правила git для імен гілок (`git check-ref-format`): без `..`, не
  # закінчується на `.lock` чи `.` — інакше `worktree add -b ai/<id>` упав би вже
  # ПІСЛЯ того, як задачу взято.
  if [[ -z "$id" ]]; then
    [[ " ${reasons[*]} " == *" id:not-string "* ]] || reasons+=("id:missing")
  elif [[ ! "$id" =~ ^[A-Za-z0-9][A-Za-z0-9._-]{0,63}$ || "$id" == *..* ||
    "$id" == *.lock || "$id" == *. ]]; then
    reasons+=("id:invalid")
  fi

  if [[ -z "$src" ]]; then
    [[ " ${reasons[*]} " == *" source:not-string "* ]] || reasons+=("source:missing")
  elif ! _a8_in_list "$src" "$A8_SOURCES_KNOWN"; then
    reasons+=("source:invalid")
  elif ! _a8_in_list "$src" "$A8_SOURCES_ALLOWED"; then
    reasons+=("source:not-allowed")
  fi

  if [[ -z "$origin" ]]; then
    [[ " ${reasons[*]} " == *" origin:not-string "* ]] || reasons+=("origin:missing")
  elif ! _a8_in_list "$origin" "$A8_ORIGINS_KNOWN"; then
    reasons+=("origin:invalid")
  fi

  # Порожній рядок і рядок із самих пробілів — однаково «оракула немає».
  if [[ -z "${oracle//[[:space:]]/}" && " ${reasons[*]} " != *" oracle:not-string "* ]]; then
    reasons+=("oracle:missing")
  fi
  if [[ -z "${prompt//[[:space:]]/}" && " ${reasons[*]} " != *" prompt:not-string "* ]]; then
    reasons+=("prompt:missing")
  fi

  # Поля немає — claude. Є, але не з переліку (зокрема порожнє) — відмова.
  if jq -e 'has("executor") and (.executor | type) == "string"' "$file" >/dev/null &&
    ! _a8_in_list "$(jq -r '.executor' "$file")" "$A8_EXECUTORS_KNOWN"; then
    reasons+=("executor:invalid")
  fi

  # Шлях тесту приймання — відносний, без `..` і без порожніх частин (тож і без
  # провідного «/» — він дає порожню першу частину; частина з самих пробілів —
  # теж порожня, рецензія Flash PR #277): інакше
  # backstop порівнював би не ті рядки, що дає `git diff --name-only`, і
  # мовчки нічого не захищав.
  if jq -e 'has("acceptance_tests") and (.acceptance_tests | type) != "array"' "$file" >/dev/null; then
    reasons+=("acceptance_tests:not-array")
  elif jq -e '(.acceptance_tests // [])
      | any(type != "string" or . == "" or test("\n")
            or (rtrimstr("/") | split("/") | any(test("^[[:space:]]*$") or . == "." or . == "..")))' \
    "$file" >/dev/null; then
    reasons+=("acceptance_tests:invalid")
  fi

  if jq -e 'has("oracle_failures") and
      ((.oracle_failures | type) != "number" or .oracle_failures < 0 or .oracle_failures != (.oracle_failures | floor))' \
    "$file" >/dev/null; then
    reasons+=("oracle_failures:invalid")
  fi

  if ((${#reasons[@]} > 0)); then
    local IFS=,
    echo "reject ${reasons[*]}"
    return 3
  fi
  echo "ok"
}

# ─── Коди a8-guard ──────────────────────────────────────────────────────────
# Три стани НЕ зливаються в одне «не працює»: пауза після падінь і вичерпаний
# ліміт лікуються по-різному (перше — людина дивиться журнал, друге — чекати
# доби). Невідомий код — guard_error, не «ok»: fail closed.
a8_guard_state() {
  case "$1" in
    0) echo ok ;;
    10) echo kill_switch ;;
    11) echo daily_limit ;;
    12) echo paused ;;
    *) echo guard_error ;;
  esac
}

# ─── Класифікатор виходу (ADR-039 §4) ───────────────────────────────────────
# Матчимо ЛИШЕ сигнатури, реально бачені в логах проєкту. 401 — дослівно
# (docs/13_PROGRESS_LOG.md, п'ять прогонів 2026-07; docs/17 §9):
#   `Failed to authenticate. API Error: 401 Invalid bearer token`, миттєвий
#   `is_error`, 0–1 turn, `total_cost_usd: 0`.
# Клас «quota» — ЛИШЕ за сигнатурою, баченою тричі (runs.log A8: 062 15.11 13:03Z,
# 058 17.11 22:41Z, 062 17.11 22:56Z; дослівно — hart-inbox #14, 19.11):
#   rc=1, JSON-результат з `terminal_reason: "api_error"` і `api_error_status: 429`
#   (поле `subtype` там було `success` — на нього НЕ спираємось).
# Збігаються лише службові поля CLI, не текст `result`: агент, що процитував «429»
# чи «rate limit», квотою не стає. Сирий вивід без JSON-результату — теж ні: такої
# форми 429 не бачили. Усе інше невідоме → failed (CLAUDE.md §0 п.3). Що тік
# робить із quota (прибрати дерево, повернути в чергу, пауза) — a8-tick.sh.j2, крок 6.
#
# НА ВХОДІ — ЛИШЕ вивід `claude` (демон пише його в окремий файл), а не спільний
# лог тіку: там `git fetch`, `pnpm install`, `check-hook-loud`.
#
# Коли вивід — JSON-результат (`--output-format json`), 401 визнається лише за
# ДОКУМЕНТОВАНОЮ формою: `is_error: true`, `num_turns` ≤ 1 і текст сигнатури в
# полі `result`. Агент, який читав ADR-039 чи docs/13 і процитував рядок —
# в успішному прогоні або в прогоні, що впав з іншої причини після багатьох
# кроків, — чергу не зупиняє (знайдено незалежним рев'ю №2 демона).
# Якщо JSON-результату немає зовсім (CLI впав раніше), шукаємо повну фразу в
# сирому виводі — формат такого падіння CLI у проєкті не виміряний.
#
# Коди 10/11/12 від a8-run-agent означають, що запобіжник спрацював уже в
# обгортці (між перевіркою демона і запуском контейнера) — це стоп, не падіння.
A8_SIG_401='Failed to authenticate. API Error: 401 Invalid bearer token'

# ПРИЧИНА ПАДІННЯ — у деталь (#10, 14.11: 058, 059, 060 упали як «rc=1», і причину
# бачив лише журнал на A8, куди оркестратор не має доступу). До деталі `failed …`
# дописуються ЛИШЕ короткі службові поля JSON-результату CLI: subtype,
# terminal_reason, api_error_status, error — значення-переліки на кшталт
# `error_max_turns`, `api_error`, `529`, `rate_limit_error`. Вільний текст `result`
# не береться: це остання відповідь агента, і в ній може бути що завгодно. Кожне
# значення — лише [A-Za-z0-9_.-], до 40 символів; поле без значення пропускається.
# Деталь іде в runs.log, а його хвіст показує `a8-ctl status`.
a8_result_why() { # a8_result_why <файл виводу> → « k=v …» або нічого
  jq -rR 'fromjson? | select(type == "object" and has("is_error"))
    | [ ("subtype", "terminal_reason", "api_error_status", "error") as $k
        | (.[$k] // empty | tostring | gsub("[^A-Za-z0-9_.-]"; "") | .[0:40]) as $v
        | select($v != "") | "\($k)=\($v)" ]
    | join(" ")' "$1" 2>/dev/null | tail -n 1 | sed 's/^./ &/'
}

#
# Виконавець gemini (agy) — третій аргумент: вивід agy НЕ розбирається як JSON
# Claude CLI зовсім — ні результат (is_error), ні 401, ні 429, ні службові поля.
# agy викликається без --output-format json, тож такий JSON у його виводі може
# бути лише цитатою (агент читав ADR-039 чи фікстуру тесту): STOP із ліками
# «claude setup-token», пауза черги через квоту Claude чи `failed is_error` на
# успішній сесії були б не з тієї причини (рецензія Argon №3, PR #277).
# Сигнатур відмов самого agy на A8 ще не бачили — тож для нього рішення лише за
# кодом виходу: 0 — ok, решта — failed.
a8_classify() { # a8_classify <rc> <вивід> [виконавець]
  local line
  line="$(a8_classify_core "$@")"
  if [[ "${3:-claude}" != gemini ]] && [[ "$line" == "failed "* || "$line" == "quota "* ]]; then
    line+="$(a8_result_why "$2")"
  fi
  echo "$line"
}

a8_classify_core() {
  local rc="$1" out="$2" executor="${3:-claude}" res="" is_error=0 auth=0
  # Останній JSON-об'єкт із полем is_error — результат прогону.
  # Порядково і толерантно: поруч із JSON-результатом бувають рядки stderr, а
  # звичайний `jq` на першому не-JSON рядку зупинився б і результату не знайшов.
  # Лише для Claude: для gemini res, is_error і auth лишаються порожніми (вище).
  if [[ "$executor" != gemini ]]; then
    res="$(jq -cR 'fromjson? | select(type == "object" and has("is_error"))' "$out" 2>/dev/null | tail -n 1)"
    if [[ -n "$res" ]]; then
      [[ "$(jq -r '.is_error' <<<"$res")" == true ]] && is_error=1
      if ((is_error)) &&
        jq -e --arg s "$A8_SIG_401" '(.result // "" | tostring | contains($s)) and ((.num_turns // 0) <= 1)' \
          <<<"$res" >/dev/null; then
        auth=1
      fi
    elif [[ "$rc" != 0 ]] && grep -Fq "$A8_SIG_401" "$out" 2>/dev/null; then
      auth=1
    fi
  fi

  if ((auth)); then
    echo "auth_stop 401"
    return
  fi
  case "$rc" in
    10 | 11 | 12)
      echo "stopped $(a8_guard_state "$rc")"
      return
      ;;
  esac
  # quota — сигнатура Claude CLI; для gemini res порожній (вище), тож agy, що
  # працює на іншому пулі, паузу черги через квоту Claude не поставить.
  if [[ "$rc" == 1 && -n "$res" ]] &&
    jq -e '.terminal_reason == "api_error" and ((.api_error_status // "") | tostring) == "429"' \
      <<<"$res" >/dev/null 2>&1; then
    echo "quota 429"
    return
  fi
  if [[ "$rc" == 0 ]] && ((!is_error)); then
    echo "ok -"
  elif [[ "$rc" == 124 ]]; then
    echo "failed timeout"
  elif [[ "$rc" == 0 ]]; then
    echo "failed is_error"
  else
    echo "failed rc=$rc"
  fi
}

# ─── Пауза після N падінь поспіль ───────────────────────────────────────────
# Та сама нормалізація, що в a8-guard (порожні рядки, \r, хвостові пробіли) —
# інакше демон і guard рахували б падіння по-різному, і пауза вмикалась би не
# на тому кроці, на якому її читає guard.
a8_should_pause() { # a8_should_pause <limit> <файл last-results>
  local limit="$1" file="$2" n
  [[ -r "$file" ]] || { echo continue; return 1; }
  n="$(tr -d '\r' <"$file" | sed 's/[[:space:]]*$//' | grep -v '^$' |
    tail -n "$limit" | grep -c '^failed$' || true)"
  if ((n >= limit)); then
    echo pause
    return 0
  fi
  echo continue
  return 1
}

# ─── Тести приймання: backstop виконавця (§8 п.1) ──────────────────────────
# a8_acceptance_violations <task.json> — на stdin змінені шляхи (як дає
# `git diff --name-only`), на stdout — ті з них, що є тестами приймання задачі
# або лежать у їхній теці. Є хоч один → exit 1. Поля немає → нічого не захищено,
# exit 0: задача без переліку — така сама, як до смуги.
a8_acceptance_violations() {
  local file="$1" path t hit=0
  local -a tests
  mapfile -t tests < <(jq -r '(.acceptance_tests // [])[] | rtrimstr("/")' "$file")
  while IFS= read -r path; do
    [[ -z "$path" ]] && continue
    for t in "${tests[@]}"; do
      if [[ "$path" == "$t" || "$path" == "$t/"* ]]; then
        echo "$path"
        hit=1
        break
      fi
    done
  done
  ((hit == 0))
}

# ─── Профіль agy «виконавець» ───────────────────────────────────────────────
# a8_agy_settings <налаштування agy> <шаблон> <worktree> — друкує налаштування agy,
# у яких розділ permissions ЗАМІНЕНО профілем з шаблону (@WT@ → worktree задачі).
# Решту налаштувань (модель, довірені теки) не чіпає — так само, як
# install-agy-permissions.sh для профілю рецензента.
#
# Охорона шаблону (fail closed — профіль ширший за задум не віддається):
#   - читання і запис — рівно worktree задачі;
#   - команди — command(<ім'я>) без пробілів або рівно command(*): рішення yurii
#     28.12.2026 для всіх задач Gemini, бо їхня межа — контейнер, як у Claude (README);
#   - command(*) — лише разом із deny command(agy): agy, що запускає себе, обходить
#     власні дозволи (install-agy-permissions.sh); самого command(agy) в allow немає;
#   - deny write_file(/tmp): agy пускає /tmp сам, без правила (зонд 2026-09-24).
a8_agy_settings() {
  local settings="$1" template="$2" wt="$3" want bad
  [[ "$wt" == /* && "$wt" != *[\(\)\*\ ]* ]] || {
    echo "відмова: worktree '$wt' — не абсолютний шлях або має ( ) * чи пробіл" >&2
    return 1
  }
  [[ -f "$settings" ]] || { echo "відмова: немає налаштувань agy $settings" >&2; return 1; }
  want="$(jq --arg wt "$wt" '{allow: [.allow[] | gsub("@WT@"; $wt)], deny: ((.deny // []) | if type == "array" then . else error("deny") end)}' "$template" 2>/dev/null)" || {
    echo "відмова: шаблон $template не читається як JSON з масивами allow і deny" >&2
    return 1
  }
  bad="$(jq -r --arg r "read_file($wt)" --arg w "write_file($wt)" '.allow[]
    | select(. != $r and . != $w and . != "command(*)" and (test("^command\\([A-Za-z0-9._-]+\\)$") | not))' <<<"$want")"
  bad+="$(jq -r '.allow[] | select(. == "command(agy)")' <<<"$want")"
  if [[ -n "$bad" ]]; then
    echo "відмова: у шаблоні дозвіл, якого профіль виконавця не має:" >&2
    sed 's/^/  ✗ /' <<<"$bad" >&2
    return 1
  fi
  jq -e '(.allow | index("command(*)")) == null or (.deny | index("command(agy)")) != null' <<<"$want" >/dev/null || {
    echo "відмова: у шаблоні command(*) без deny command(agy)" >&2
    return 1
  }
  jq -e '.deny | index("write_file(/tmp)") != null' <<<"$want" >/dev/null || {
    echo "відмова: у шаблоні немає deny write_file(/tmp)" >&2
    return 1
  }
  jq --argjson p "$want" '.permissions = $p' "$settings"
}

# ─── Значення входу Google ──────────────────────────────────────────────────
# a8_login_chunks <тека налаштувань agy> — уривки довгих випадкових рядків із теки
# (токени входу), по одному на рядок. Тік звіряє з ними коміти перед push. УВАГА:
# вивід — секрет; викликач тримає його у змінній, не в журналі й не в аргументах.
#
# Уривок — 24 знаки зсередини рядка від 40 знаків (з 8-го, далі кроком 24): так збіг не
# залежить від сусіднього знака, переносу посередині чи того, що взяли лише частину.
# Уривок мусить мати великі й малі літери та цифри — шляхи й назви сюди не потрапляють.
# Історія розмов і логи входу не містять, а чужих рядків у них багато, тож їх пропущено.
# Формату файлів agy не знаємо, тож читаємо всі решту. Жодного уривка — код 1: звіряти
# нічим, і викликач відмовляє (fail closed).
a8_login_chunks() {
  local out
  out="$(find "$1" \( -name conversations -o -name brain -o -iname log -o -iname logs -o -name '*.log' \) -prune -o \
    -type f -size -5120k -print0 2>/dev/null |
    LC_ALL=C xargs -0 -r grep -ahoE '[A-Za-z0-9_+/.~-]{40,}' 2>/dev/null |
    LC_ALL=C awk '{ for (i = 9; i + 23 <= length($0); i += 24) {
      c = substr($0, i, 24); if (c ~ /[A-Z]/ && c ~ /[a-z]/ && c ~ /[0-9]/) print c } }' |
    LC_ALL=C sort -u)"
  [[ -n "$out" ]] || return 1
  printf '%s\n' "$out"
}

# ─── Пауза після quota ──────────────────────────────────────────────────────
# Після класу quota тік пише в quota-until момент (epoch, секунди), раніше за
# який задач не бере — жодних, і невідкладних теж: квота спільна. Тут лише
# рішення від вмісту файлу й «зараз»; файл пише й прибирає тік.
#   wait <epoch>  (exit 0) — ще рано;
#   go expired    (exit 1) — момент минув: файл можна прибрати;
#   go invalid    (exit 1) — у файлі не число: не чекаємо вічно на сміття, файл
#                            прибираємо, подія в журналі (тихо застрягла черга
#                            гірша за один зайвий прогін, що знову отримає 429);
#   go            (exit 1) — файлу немає.
a8_quota_wait() { # a8_quota_wait <файл quota-until> <зараз, epoch>
  local file="$1" now="$2" v
  [[ -e "$file" ]] || { echo go; return 1; }
  v="$(tr -d '[:space:]' <"$file" 2>/dev/null)"
  if [[ ! "$v" =~ ^[0-9]{1,12}$ ]]; then
    echo "go invalid"
    return 1
  fi
  if ((now < 10#$v)); then
    echo "wait $((10#$v))"
    return 0
  fi
  echo "go expired"
  return 1
}

# ─── CLI ────────────────────────────────────────────────────────────────────
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then
  cmd="${1:-}"
  shift || true
  case "$cmd" in
    validate) a8_validate_task "$@" ;;
    guard-state) a8_guard_state "$@" ;;
    classify) a8_classify "$@" ;;
    should-pause) a8_should_pause "$@" ;;
    acceptance-violations) a8_acceptance_violations "$@" ;;
    agy-settings) a8_agy_settings "$@" ;;
    login-chunks) a8_login_chunks "$@" ;;
    quota-wait) a8_quota_wait "$@" ;;
    *)
      echo "використання: $0 {validate|guard-state|classify|should-pause|acceptance-violations|agy-settings|login-chunks|quota-wait} ..." >&2
      exit 1
      ;;
  esac
fi
