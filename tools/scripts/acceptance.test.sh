#!/usr/bin/env bash
# acceptance.test.sh — прогін тестів приймання смуги Gemini (tools/acceptance/) у CI.
#
# ЧОМУ ЦЕ ІСНУЄ. Тести приймання для смуги Gemini пише Claude ДО запуску задачі, і на
# main вони червоні (orchestrator-autonomy.md §4 «Оракул і мутанти», §8 п.1). Покласти
# такий тест у tools/scripts/ — зробити червоним CI для всіх. Не запускати його в CI
# зовсім — клас «код є, запускає його ніщо» (#285). Тому окрема тека і цей прогін:
#   - тест, записаний у tools/acceptance-pending.txt (задача ще не злита), мусить бути
#     ЧЕРВОНИМ — кодом 1 («НЕ прийнято»). Зелений означає, що задачу вже виконано, і
#     рядок з переліку треба прибрати; код 2 і більше — збій середовища, а не «червоний»;
#   - решта тестів теки мусить бути зеленою: після merge тест приймання стає звичайним
#     регресійним тестом.
# PR виконавця прибирає рядок своєї задачі з переліку — інакше цей прогін червоний.
# Перелік лежить ПОЗА текою тестів: усю теку tools/acceptance/ задача захищає полем
# acceptance_tests, а рядок переліку виконавець мусить прибрати сам.
#
# Формат переліку: рядок «<ім'я файла тесту> <#issue>»; порожні рядки й «#…» на початку
# рядка — коментарі. Кожен названий файл мусить існувати.
#
# ACCEPTANCE_DIR — тека тестів (дефолт tools/acceptance), ACCEPTANCE_PENDING — перелік
# (дефолт tools/acceptance-pending.txt); обидва задає самоперевірка нижче.
#
# Запуск: bash tools/scripts/acceptance.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
DIR="${ACCEPTANCE_DIR:-$HERE/../acceptance}"
PENDING_FILE="${ACCEPTANCE_PENDING:-$HERE/../acceptance-pending.txt}"
TIMEOUT_S="${ACCEPTANCE_TIMEOUT_S:-300}"
fail=0
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}

[[ -d "$DIR" ]] || {
  echo "✗ немає теки $DIR"
  exit 1
}

declare -A pending=()
if [[ -f "$PENDING_FILE" ]]; then
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ "$line" =~ ^[[:space:]]*(#|$) ]] && continue
    name="${line%%[[:space:]]*}"
    if [[ "$name" == */* || "$name" != *.test.sh ]]; then
      bad "перелік: «$line» — ім'я файла теки, *.test.sh, без шляху"
      continue
    fi
    if [[ ! -f "$DIR/$name" ]]; then
      bad "перелік: «$name» — такого тесту в теці немає"
      continue
    fi
    pending["$name"]=1
  done <"$PENDING_FILE"
fi

LOG="$(mktemp)" || exit 2
S=""
# Прибирання і при сигналі посеред прогону (рецензія #379, Hydrogen п. 9).
trap 'rm -f "$LOG"; [[ -n "$S" && -d "$S" ]] && rm -rf "$S"' EXIT
shopt -s nullglob
ran=0
for t in "$DIR"/*.test.sh; do
  name="$(basename "$t")"
  ran=$((ran + 1))
  timeout "$TIMEOUT_S" bash "$t" >"$LOG" 2>&1
  rc=$?
  if [[ -n "${pending[$name]:-}" ]]; then
    case "$rc" in
      1) ok "$name — у переліку, червоний (задачу ще не виконано)" ;;
      0) bad "$name — у переліку, але зелений: задачу виконано, приберіть рядок з tools/acceptance-pending.txt" ;;
      *)
        bad "$name — у переліку, код $rc: збій середовища чи тайм-аут, а не «не прийнято»"
        tail -5 "$LOG"
        ;;
    esac
  elif [[ $rc -eq 0 ]]; then
    ok "$name — зелений"
  else
    bad "$name — червоний (код $rc), хоча задачу вважають виконаною (рядка в переліку немає)"
    tail -20 "$LOG"
  fi
done
# Порожня тека — не «усе прийнято»: тести зникли, а прогін мовчав би.
((ran > 0)) || bad "у $DIR немає жодного *.test.sh — нічого не перевірено"

# ─── Самоперевірка: прогін справді розрізняє (лише на справжній теці) ────────
if [[ -z "${ACCEPTANCE_DIR:-}" ]]; then
  S="$(mktemp -d)" || exit 2
  [[ -n "$S" && -d "$S" ]] || exit 2
  self() { # self <назва> <очікуваний код прогону: 0|1> <перелік> <файл=код>...
    local name="$1" want="$2" pend="$3" d f
    shift 3
    d="$S/$RANDOM$RANDOM"
    mkdir -p "$d"
    printf '%s\n' "$pend" >"$d.pending"
    for f in "$@"; do
      printf '#!/usr/bin/env bash\nexit %s\n' "${f#*=}" >"$d/${f%%=*}"
    done
    ACCEPTANCE_DIR="$d" ACCEPTANCE_PENDING="$d.pending" bash "$HERE/acceptance.test.sh" >/dev/null 2>&1
    if [[ $? -eq $want ]]; then ok "самоперевірка: $name"; else bad "самоперевірка: $name — прогін не розрізнив"; fi
  }
  self "у переліку і червоний — прогін зелений" 0 "a.test.sh #1" a.test.sh=1
  self "у переліку, але зелений — прогін червоний" 1 "a.test.sh #1" a.test.sh=0
  self "у переліку, код 2 (збій) — прогін червоний" 1 "a.test.sh #1" a.test.sh=2
  self "не в переліку і червоний — прогін червоний" 1 "" a.test.sh=1
  self "не в переліку і зелений — прогін зелений" 0 "# коментар" a.test.sh=0
  self "перелік називає неіснуючий тест — прогін червоний" 1 "b.test.sh #2" a.test.sh=0
  self "у теці немає жодного тесту — прогін червоний" 1 ""
fi

exit "$fail"
