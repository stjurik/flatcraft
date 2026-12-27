#!/usr/bin/env bash
# dash-roles.test.sh — власний тест збирача «Довідка: ролі й моделі» (#432).
#
# Поведінку збирача за постановкою доводить tools/acceptance/dash-roles.test.sh. Тут:
#   1. випадки, яких там немає: поля exams/agy, паралельність, форма таблиці й реєстру;
#   2. мутанти: кожне правило збирача тримається цим тестом.
#
# Мутант — копія збирача в малому репо (без історії git і справжнього журналу), щоб
# прогін був швидкий. Мутанти йдуть паралельно.
#
# Запуск: bash tools/scripts/dash-roles.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SCRIPT="${DASH_ROLES_UNDER_TEST:-$HERE/dash-roles.sh}"
NOW=2026-12-24T12:00:00Z
fail=0
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}
unset DASH_AGY DASH_ROLES_TIMEOUT_S DASH_ROLES_REGISTRY DASH_ROLES_SUMMARY

T="$(mktemp -d)" || exit 2
trap 'rm -rf "$T"' EXIT

cat >"$T/registry.json" <<'JSON'
{
  "pools": [{ "id": "g", "title": "Пул" }],
  "models": [
    { "id": "a", "title": "А", "effort": "high", "pool": "g", "agy_id": "gemini-1-a-high", "journal": ["А (High)"] },
    { "id": "b", "title": "Б", "effort": "low", "pool": "g", "agy_id": "gemini-1-b-low", "journal": [] },
    { "id": "old", "title": "Стара", "effort": "low", "pool": "g", "agy_id": "gemini-0-old-low", "journal": [] }
  ],
  "roles": [{ "id": "r", "title": "Роль", "input": "i", "output": "o", "never": "n" }],
  "assignments": [
    { "role": "r", "model": "b", "order": 1, "when": null, "status": "planned", "decision": { "date": "2026-12-02", "ref": "x" } },
    { "role": "r", "model": "a", "order": 2, "when": null, "status": "active", "decision": { "date": "2026-12-01", "ref": "x" } }
  ],
  "history": [
    { "date": "2026-10-01", "role": "r", "from": "old", "to": "a", "why": "w", "ref": "x" },
    { "date": "2026-12-01", "role": "r", "from": "a", "to": null, "why": "w", "ref": "x" }
  ]
}
JSON
HEADER='| Модель | Викликів усього | У вікні | З вигадками | Частка | Вигадок | Знахідок | Вердикт |'
script() { # script <файл> <тіло> — заглушка, що виконується
  printf '#!/usr/bin/env bash\n%s\n' "$2" >"$1"
  chmod +x "$1"
}
script "$T/summary" "printf '%s\n' '$HEADER' '| --- |' '| А (High) | 12 | 10 | 1 | 10% | 7 | 9 | тримається |'"
script "$T/agy" 'printf "%s\t%s\n" gemini-1-a-high A gemini-1-b-low B gemini-0-old-low O gpt-9 G'

run() { # run <файл> [ENV=…]… → $rc
  local out="$1"
  shift
  env DASH_AGY="$T/agy" DASH_ROLES_REGISTRY="$T/registry.json" DASH_ROLES_SUMMARY="$T/summary" "$@" \
    timeout 30 bash "$SCRIPT" --now "$NOW" >"$out" 2>"$out.err"
  rc=$?
}
is() { # is <назва> <файл> <фільтр jq> <очікуваний compact JSON>; код 0 і порожній stderr — завжди
  local got
  got="$(jq -c "$3" "$2" 2>/dev/null)"
  if [[ $rc -eq 0 && ! -s "$2.err" && "$got" == "$4" ]]; then ok "$1"; else
    bad "$1 — rc=$rc, очікував $4, маю ${got:-нічого}; stderr: $(head -c 200 "$2.err")"
  fi
}

run "$T/1"
is "усе виміряно — ok; запланована модель остання, хоч order менший" "$T/1" \
  '[.status, .data.exams, .data.agy, [.data.roles[0].models[].title]]' '["ok","ok","ok",["А","Б"]]'
is "іспит — «З вигадками», а не сусідня «Вигадок»" "$T/1" '.data.roles[0].models[0].exam' \
  '{"calls":12,"in_window":10,"fabricated":1,"verdict":"тримається"}'
is "без ролі: знята — known, нова без рівня — порожні levels; запланована роль — теж роль" "$T/1" \
  '.data.unassigned' '[{"model":"gemini-0-old","levels":["low"],"known":true},{"model":"gpt-9","levels":[],"known":false}]'
is "заміна без наступника — to null, новіша вгорі" "$T/1" '[.data.history[] | [.from, .to]]' '[["А",null],["Стара","А"]]'

run "$T/2" DASH_AGY="$T/немає"
is "немає agy — іспит однаково пораховано" "$T/2" \
  '[.status, .data.exams, .data.agy, .data.roles[0].models[0].exam.calls]' '["not_measured","ok","not_measured",12]'
script "$T/summary-fail" "bash '$T/summary'; exit 3"
run "$T/3" DASH_AGY="$T/немає" DASH_ROLES_SUMMARY="$T/summary-fail"
is "одне джерело зламалось, другого немає — error" "$T/3" \
  '[.status, .data.exams, .data.agy, .data.roles[0].models[0].exam]' '["error","error","not_measured",null]'
script "$T/summary-shape" "echo '| Модель | Інше |'; echo '| --- | --- |'; echo '| А (High) | 1 |'"
run "$T/4" DASH_ROLES_SUMMARY="$T/summary-shape"
is "таблиця іспиту без потрібних колонок — error, а не нулі" "$T/4" '[.status, .data.exams]' '["error","error"]'
jq '.assignments[0].status = "active" | .roles = [1]' "$T/registry.json" >"$T/odd.json"
run "$T/5" DASH_ROLES_REGISTRY="$T/odd.json"
is "реєстр — JSON іншої форми — error з причиною" "$T/5" '[.status, (.data.error | length > 0)]' '["error",true]'
: >"$T/empty.json"
run "$T/6" DASH_ROLES_REGISTRY="$T/empty.json"
is "порожній реєстр — error" "$T/6" .status '"error"'
(cd "$T" && DASH_AGY="$T/agy" DASH_ROLES_REGISTRY="$T/registry.json" DASH_ROLES_SUMMARY=summary \
  bash "$SCRIPT" --now "$NOW" >"$T/7" 2>"$T/7.err")
rc=$?
is "DASH_ROLES_SUMMARY — і відносний шлях від теки запуску" "$T/7" .data.exams '"ok"'
script "$T/slow" "sleep 2; bash '$T/summary'"
script "$T/slow-agy" "sleep 2; exec '$T/agy'"
start=$(date +%s%N)
run "$T/8" DASH_ROLES_SUMMARY="$T/slow" DASH_AGY="$T/slow-agy"
took=$((($(date +%s%N) - start) / 1000000))
is "обидва джерела повільні — обидва виміряно" "$T/8" .status '"ok"'
if ((took < 3800)); then ok "джерела збираються паралельно"; else bad "джерела збираються по черзі: $took мс"; fi

bash "$SCRIPT" --дивний >/dev/null 2>&1
[[ $? -eq 2 ]] && ok "невідомий прапорець — код 2" || bad "невідомий прапорець — не код 2"
bash "$SCRIPT" --now >/dev/null 2>&1
[[ $? -eq 2 ]] && ok "--now без значення — код 2" || bad "--now без значення — не код 2"

# ─── Мутанти: кожного мусить відхилити цей тест ─────────────────────────────────────
if [[ -z "${DASH_ROLES_UNDER_TEST:-}" && $fail -eq 0 ]]; then
  src="$(<"$SCRIPT")"
  n=0
  pids=()
  names=()
  mutate() { # mutate <назва> <було> <стало> — «було» мусить стояти в скрипті рівно раз
    local d rest="${src#*"$2"}"
    if [[ "$rest" == "$src" || "$rest" == *"$2"* ]]; then
      bad "мутант «$1»: текст не знайдено рівно один раз — мутація застаріла"
      return
    fi
    d="$T/m$((++n))/tools"
    mkdir -p "$d/scripts" "$d/dashboard"
    cp "$HERE/dash-schema.sh" "$d/scripts/"
    cp "$ROOT/tools/dashboard/snapshot.schema.json" "$d/dashboard/"
    printf '%s\n' "${src/"$2"/"$3"}" >"$d/scripts/dash-roles.sh"
    DASH_ROLES_UNDER_TEST="$d/scripts/dash-roles.sh" bash "$HERE/dash-roles.test.sh" >"$T/m$n/out" 2>&1 &
    pids+=($!)
    names+=("$1")
  }
  mutate "зайва колонка іспиту" 'index("З вигадками")' 'index("Вигадок")'
  mutate "збій підрахунку не помічено" '2>/dev/null || return 1
  parse_exams' '2>/dev/null
  parse_exams'
  mutate "запланована не остання" 'sort_by(.status == "planned", .order)' 'sort_by(.order)'
  mutate "історія — старіші вгорі" 'sort_by(.date) | reverse' 'sort_by(.date)'
  mutate "рівень не відрізається" 'map({model: sub($re; "")' 'map({model: .'
  mutate "немає agy — помилка, а не «не виміряно»" '>/dev/null 2>&1 || return 3' '>/dev/null 2>&1 || return 1'
  mutate "not_measured переважає error" '*error*) status=error' '*error*error*) status=error'
  mutate "знята модель не впізнана" 'known: (.model | IN($known[]))' 'known: false'
  mutate "моделі з роллю не відсіяно" 'IN($assigned[]) | not' 'IN($assigned[]) | true'
  mutate "по черзі, а не паралельно" 'count_exams &
exams_pid=$!' 'count_exams; (exit $?) & exams_pid=$!'
  mutate "відносний шлях підрахунку губиться" 'readlink -m -- "$DASH_ROLES_SUMMARY"' 'echo "$DASH_ROLES_SUMMARY"'
  mutate "порожній реєстр прийнято" 'jq -e '"'"'[.roles' 'jq '"'"'[.roles'
  mutate "дивна форма реєстру — порожній вивід" \
    "  print_section error '{\"error\": \"реєстр ролей і моделей має неочікувану форму\"}'" '  true'
  for i in "${!pids[@]}"; do
    if wait "${pids[$i]}"; then bad "мутант ВИЖИВ: ${names[$i]}"; else ok "мутанта вбито: ${names[$i]}"; fi
    [[ -z "${DASH_ROLES_TEST_VERBOSE:-}" ]] || grep '✗' "$T/m$((i + 1))/out"
  done
fi

if ((fail)); then
  echo "FAIL"
  exit 1
fi
echo "Усі тести пройдено."
