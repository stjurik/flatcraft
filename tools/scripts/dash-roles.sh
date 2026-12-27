#!/usr/bin/env bash
# dash-roles.sh — розділ "roles" пульту розробки, вкладка «Довідка» (#432): хто за що
# відповідає, яка модель у якій ролі, стан її іспиту і моделі agy, які ролі не мають.
#
# ТРИ ДЖЕРЕЛА, і кожне може підвести окремо:
#   1. реєстр docs/promts/model-registry.json — без нього показувати нічого;
#   2. іспит — таблиця, яку друкує agy-stats-summary.sh. Вийшов не з 0 — частковим
#      числам не вірити: exam усюди null, а не нулі;
#   3. `agy models` — перелік моделей, які agy знає зараз.
#
# ЧЕСНІСТЬ ДАНИХ (ADR-042 §3). Чого не виміряно, те в даних null (не порожній список і
# не нуль), а status розділу не ok: error — джерело зламалось, not_measured — його тут
# немає (не T470 або мілкий клон). Збіглося обидва — error. Код виходу 0, якщо обгортку
# надруковано. Поля exams і agy кажуть, яке саме джерело підвело.
#
# ПРИВАТНІСТЬ (ADR-042 §5). Сирий вивід agy і підрахунку в розділ і в stderr не йде:
# там може бути що завгодно, зокрема запрошення увійти з посиланням.
#
# ЧАС. dash-collect.sh дає збирачу 10 с, а підрахунок іспиту йде близько 4 с. Тому він
# рахується паралельно з agy, і в кожного своя межа.
#
# Використання: dash-roles.sh [--now T]
#   DASH_ROLES_REGISTRY  — реєстр (дефолт — docs/promts/model-registry.json свого репо).
#   DASH_ROLES_SUMMARY   — скрипт підрахунку іспиту (дефолт — agy-stats-summary.sh поруч).
#   DASH_AGY             — команда agy (дефолт agy з PATH).
#   DASH_ROLES_TIMEOUT_S — межа на `agy models`, секунд (дефолт 4).
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
SCHEMA_SH="$HERE/dash-schema.sh"
REGISTRY="${DASH_ROLES_REGISTRY:-$REPO/docs/promts/model-registry.json}"
AGY="${DASH_AGY:-agy}"
AGY_TIMEOUT_S="${DASH_ROLES_TIMEOUT_S:-4}"
SUMMARY_TIMEOUT_S=7
NOW_ARGS=()

while (($#)); do
  case "$1" in
    --now)
      [[ $# -ge 2 ]] || { echo "відмова: --now потребує значення" >&2; exit 2; }
      NOW_ARGS=(--now "$2")
      shift 2
      ;;
    *)
      echo "відмова: невідомий прапорець «$1»" >&2
      exit 2
      ;;
  esac
done

print_section() { # print_section <status> <data: файл або JSON>
  bash "$SCHEMA_SH" envelope roles "Довідка: ролі й моделі" tools/scripts/dash-roles.sh 3600 \
    measured "$1" "$2" ${NOW_ARGS[@]+"${NOW_ARGS[@]}"}
}

if ! jq -e '[.roles, .models, .assignments, .pools, .history] | all(type == "array")' \
  "$REGISTRY" >/dev/null 2>&1; then
  print_section error '{"error": "реєстр ролей і моделей не читається"}'
  exit
fi

T="$(mktemp -d)" || exit 2
trap 'rm -rf "$T"' EXIT

# ─── іспит: таблиця → {"<мітка журналу>": {calls, in_window, fabricated, verdict}} ───
# Колонки шукаємо за назвою: поруч стоять «З вигадками» (виклики) і «Вигадок» (сума), і
# зсув на одну дав би правдоподібне, але хибне число.
parse_exams() {
  jq -Rsc '
    [split("\n")[] | select(startswith("|")) | split("|")[1:-1] | map(gsub("^\\s+|\\s+$"; ""))] as $t
    | ($t[0] | {model: index("Модель"), calls: index("Викликів усього"), in_window: index("У вікні"),
                fabricated: index("З вигадками"), verdict: index("Вердикт")}) as $c
    | if ($c | any(. == null)) then error("немає колонки") else . end
    | [$t[2:][] | {key: .[$c.model], value: {calls: .[$c.calls] | tonumber,
        in_window: .[$c.in_window] | tonumber, fabricated: .[$c.fabricated] | tonumber,
        verdict: .[$c.verdict]}}]
    | from_entries'
}

count_exams() { # пише exams.json; код 0 — є, 1 — підрахунок зламався, 3 — тут не виміряти
  local summary
  if [[ -n "${DASH_ROLES_SUMMARY:-}" ]]; then
    summary="$(readlink -m -- "$DASH_ROLES_SUMMARY")"
  else
    # Порядок іспиту скрипт бере з історії git, тож у мілкому клоні (CI) він відмовляє.
    [[ "$(git -C "$REPO" rev-parse --is-shallow-repository 2>/dev/null)" == true ]] && return 3
    summary="$HERE/agy-stats-summary.sh"
  fi
  # cd: без аргументу скрипт бере журнал того репо, де стоїть запуск.
  (cd "$REPO" && timeout -k 1 "$SUMMARY_TIMEOUT_S" bash "$summary") \
    </dev/null >"$T/summary" 2>/dev/null || return 1
  parse_exams <"$T/summary" >"$T/exams.json" 2>/dev/null || return 1
}

# ─── моделі agy → [{model, levels}]; рівні однієї моделі — один рядок ────────────────
LEVEL_RE='-(?<level>low|medium|high|xhigh|minimal|max|thinking)$'
list_agy() { # пише agy.json; коди ті самі, що в count_exams
  command -v -- "$AGY" >/dev/null 2>&1 || return 3
  timeout -k 1 "$AGY_TIMEOUT_S" "$AGY" models </dev/null >"$T/models" 2>/dev/null || return 1
  jq -Rsc --arg re "$LEVEL_RE" '
    [split("\n")[] | capture("^(?<id>(gemini|claude|gpt)-[A-Za-z0-9._-]+)(\\s|$)").id]
    | if length == 0 then error("жодного ідентифікатора") else . end
    | map({model: sub($re; ""), level: ((capture($re) | .level) // null)})
    | group_by(.model)
    | map({model: .[0].model, levels: ([.[].level | values] | unique)})' \
    <"$T/models" >"$T/agy.json" 2>/dev/null || return 1
}

state_of() { # state_of <код> → ok | not_measured | error
  case "$1" in
    0) echo ok ;;
    3) echo not_measured ;;
    *) echo error ;;
  esac
}

count_exams &
exams_pid=$!
list_agy
agy_state="$(state_of $?)"
wait "$exams_pid"
exams_state="$(state_of $?)"
[[ "$exams_state" == ok ]] || echo null >"$T/exams.json"
[[ "$agy_state" == ok ]] || echo null >"$T/agy.json"

case "$exams_state $agy_state" in
  *error*) status=error ;;
  *not_measured*) status=not_measured ;;
  *) status=ok ;;
esac

if ! jq -c --slurpfile exams "$T/exams.json" --slurpfile agy "$T/agy.json" \
  --arg exams_state "$exams_state" --arg agy_state "$agy_state" --arg re "$LEVEL_RE" '
  . as $r
  | (.models | map({key: .id, value: .}) | from_entries) as $models
  | (.pools | map({key: .id, value: .title}) | from_entries) as $pools
  | (.roles | map({key: .id, value: .title}) | from_entries) as $roles
  | def base_ids: map(.agy_id | values | sub($re; ""));
  ([.assignments[].model | $models[.]] | base_ids) as $assigned
  | (.models | base_ids) as $known
  | {
      roles: [.roles[] | .id as $role | {id, title, input, output, never, models: [
        $r.assignments | map(select(.role == $role)) | sort_by(.status == "planned", .order)[]
        | $models[.model] as $m
        | {title: $m.title, effort: $m.effort, pool: $pools[$m.pool], order, status, when, decision,
           exam: ($m.journal[0] as $j | if $j == null then null else $exams[0][$j]? end)}
      ]}],
      unassigned: ($agy[0] | if . == null then null else
        map(select(.model | IN($assigned[]) | not) | . + {known: (.model | IN($known[]))}) end),
      history: (.history | sort_by(.date) | reverse | map({
        date, role: ($roles[.role] // .role), why, ref,
        from: (.from | if . == null then null else $models[.].title // . end),
        to: (.to | if . == null then null else $models[.].title // . end)})),
      exams: $exams_state,
      agy: $agy_state
    }' "$REGISTRY" >"$T/data.json" 2>/dev/null; then
  print_section error '{"error": "реєстр ролей і моделей має неочікувану форму"}'
  exit
fi

print_section "$status" "$T/data.json"
