#!/usr/bin/env bash
# dash-publish.sh — пульт на телефоні (#459, П-7): зібрати знімок, зробити з нього текст
# і замінити ним тіло одного запису hart-inbox. Кличе його таймер hart-pult.timer.
#
# ДВІ МЕЖІ, ЗАРАДИ ЯКИХ ЦЕ СКРИПТ, А НЕ РЯДОК У ТАЙМЕРІ:
#   1. Текст іде лише в приватний репозиторій і лише після check-leak.sh. Приватність
#      звіряється щоразу: репозиторій можна відкрити одним кліком.
#   2. Змінюється лише тіло ОДНОГО відкритого запису з міткою «пульт». Нуль чи два — відмова:
#      скрипт не створює записів і не вгадує, який із двох правильний.
#
# ЗБІЙ БУДЬ-ДЕ ДО ОСТАННЬОГО КРОКУ — у записі лишається попередній текст, код не 0. Рядок
# «чинне до» в ньому сам покаже, що він застарів. Окремого «не вийшло» скрипт не пише.
#
# Репозиторій зашитий, без змінної оточення — з тієї ж причини, що в inbox-pull.sh.
#
# ЧОГО НЕ ДОВОДИТЬ. Що між звіркою приватності й записом репозиторій не відкрили (частки
# секунди); що в тексті немає секретів — їх вирізає dash-collect.sh, тут лише адреси.
#
# Використання: dash-publish.sh   (без аргументів; знімок і сторінка — у ~/hart-pult)
# Вихід: 0 — запис оновлено; 1 — збій кроку; 2 — відмова (аргументи, немає скрипта, інший
#        запуск ще триває, не приватний, запис не один).
set -uo pipefail

INBOX="stjurik/hart-inbox"
LABEL="пульт"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="$HOME/hart-pult"
GH_TIMEOUT_S=60
# У сесії агента LEAK_ORIGIN_FILE=none буває експортовано: звірка відомої адреси мовчки зникла б.
unset LEAK_ORIGIN_FILE DASH_LEAK_FILE DASH_COLLECTORS_DIR

die() { # die <код> <причина>
  echo "dash-publish: $2 — запис не змінено" >&2
  exit "$1"
}

(($# == 0)) || die 2 "аргументів немає"
for s in dash-collect.sh dash-text.sh check-leak.sh; do
  [[ -r "$HERE/$s" ]] || die 2 "немає $s"
done

mkdir -p -- "$OUT" || die 1 "не вдалося створити теку знімка"
# Ручний запуск поруч із таймером: старіший текст міг би лягти поверх новішого.
exec 9>"$OUT/.publish.lock" || die 1 "не вдалося відкрити замок"
flock -n 9 || die 2 "інший запуск ще триває"

T="$(mktemp -d)" || die 1 "немає тимчасової теки"
trap 'rm -rf "$T"' EXIT

NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
bash "$HERE/dash-collect.sh" --out "$OUT" --now "$NOW" >"$T/collect.log" 2>&1 9>&- ||
  die 1 "збір упав (код $?)"
# Код 0 — ще не новий знімок: на диску міг лишитись попередній.
[[ "$(jq -r '.collected_at' "$OUT/snapshot.json" 2>/dev/null)" == "$NOW" ]] ||
  die 1 "знімок на диску не з цього збору"

bash "$HERE/dash-text.sh" "$OUT/snapshot.json" >"$T/text.md" 9>&- || die 1 "текст не зроблено (код $?)"
grep -q '[^[:space:]]' "$T/text.md" || die 1 "текст порожній"

bash "$HERE/check-leak.sh" "$T/text.md" >"$T/leak.log" 2>&1 9>&- || {
  rc=$?
  # Звіт check-leak.sh самих адрес не друкує, але в журнал systemd іде лише код.
  die 1 "check-leak не пропустив текст (код $rc)"
}

api() { timeout "$GH_TIMEOUT_S" gh api "$@" 9>&-; }

api "repos/$INBOX" >"$T/repo.json" || die 1 "репозиторій не прочитано"
jq -e '.private == true' "$T/repo.json" >/dev/null 2>&1 || die 2 "репозиторій не приватний"

api -X GET "repos/$INBOX/issues" -f "labels=$LABEL" -f state=open -f per_page=100 >"$T/issues.json" ||
  die 1 "записів не прочитано"
# Ще раз звіряємо мітку й стан самі: порожній чи проігнорований фільтр дав би чужі записи.
numbers="$(jq -r --arg l "$LABEL" '
  .[] | select(.pull_request == null and .state == "open" and any(.labels[]; .name == $l)) | .number
' "$T/issues.json")" || die 1 "перелік записів не розібрано"
[[ "$numbers" =~ ^[1-9][0-9]*$ ]] ||
  die 2 "відкритих записів з міткою «$LABEL»: $(grep -c . <<<"$numbers"), а має бути рівно один"

jq -Rs '{body: .}' "$T/text.md" >"$T/patch.json" || die 1 "запит не складено"
api -X PATCH "repos/$INBOX/issues/$numbers" --input "$T/patch.json" >/dev/null || {
  # Без «не змінено»: тайм-аут міг настати вже після запису.
  echo "dash-publish: GitHub не підтвердив запису #$numbers" >&2
  exit 1
}
echo "пульт: запис #$numbers оновлено, знімок $NOW"
