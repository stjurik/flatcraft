#!/bin/bash -p
# orchestrator-step.sh — ОДИН крок оркестратора на A8 (S3c; ADR-044 п.4): перевірити, чи
# можна крокувати, зібрати дані, запустити свіжу сесію agy, виконати її план, записати
# серцебиття, померти. Кличе його orchestrator-step.timer (стан — змінна ролі) від
# користувача orchestrator.
#
#   orchestrator-step.sh             — крок
#   orchestrator-step.sh --dry-run   — усе локальне без моделі й без запису в GitHub
#
# МОДЕЛЬ НЕ ВИКОНУЄ КОМАНД (рішення yurii 2026-12-22: agy, квота Google). Вона читає теку
# ~/input, яку наповнює цей скрипт, і пише в ~/outbox тексти та файл `actions` — план, один
# виклик дверей на рядок. Скрипт перевіряє рядок і кличе двері масивом аргументів, без shell.
# agy ізольовано (orch-agy-jail.sh): ключів App, a8-ctl і Claude Code в ньому не існує.
#
# ПОРЯДОК — контракт, кожен пункт під orchestrator-step.test.sh:
#   1. flock — один крок одночасно; далі все під ним.
#   2. ~/STOP, пауза квоти, мітка STOP у hart-inbox → кроку немає. STOP посеред кроку: після
#      кожної відповіді моделі й перед рецензією — обидва, перед кожною дією — файл.
#   3. Один оркестратор: серцебиття T470 молодше години → пропуск.
#   4. Клон → свіжий origin/main (промпт кроку — звідти).
#   5. Дані кроку. Нічого не змінилось від останнього вдалого — модель не кличемо.
#      Текст PR і коментарів сторонніх людей модель не бачить: лише номер.
#   6. До трьох кіл: agy → план → двері. Нове коло — лише коли план просив щось прочитати.
#   7. Рецензія, якщо план просив `review <n> <роль>`: окрема сесія agy в тій самій ізоляції
#      читає diff і нічого приватного. Її текст іде ПРИВАТНО у запис спринту й у пам'ять
#      кроку: він може описувати невиправлену ваду (рішення yurii 2026-12-06). У PR його
#      дослівно кладе рядок плану `publish <n> <роль> <файл>` — після перевірки тверджень.
#   8. Серцебиття. ok_at рухається лише після ok: крок, що щоразу падає, лишає його
#      старим, і сторож це бачить.
#
# Коди: 0 — крок пройшов або свідомо пропущений; 1 — крок не вдався; 126 — не той виклик.
# Шви ORCH_* для тестів діють лише в копії з /tmp/ (fail closed), як у дверях.
set -uo pipefail
umask 077
PATH=/usr/local/bin:/usr/bin:/bin

HOME="$(getent passwd "$(id -u)" | cut -d: -f6)"
LIBEXEC=/usr/local/libexec/a8-orch
LOGIC=/usr/local/lib/a8/a8-tick-logic.sh
CONF=/etc/a8/orchestrator-step.conf
LEAK_FILE=/etc/a8/orch-leak/origin-host
if [[ "$(readlink -f -- "${BASH_SOURCE[0]}")" == /tmp/* ]]; then
  HOME="${ORCH_HOME:-$HOME}"
  LIBEXEC="${ORCH_LIBEXEC:-$LIBEXEC}"
  LOGIC="${ORCH_LOGIC:-$LOGIC}"
  CONF="${ORCH_CONF:-$CONF}"
  LEAK_FILE="${ORCH_LEAK_FILE:-$LEAK_FILE}"
fi
CLONE="$HOME/hart"
INPUT="$HOME/input"
OUTBOX="$HOME/outbox"
STATE="$HOME/state"
STOP_FILE="$HOME/STOP"
PROMPT_PATH=docs/promts/orchestrator-step.md
REVIEW_PROMPT_PATH=docs/promts/orchestrator-review.md
MAX_DIFF=600000 # байт; більший PR одна сесія чесно не прочитає
MAX_ANSWER=49152 # байт рецензії: разом із таблицею мусить пройти межу дверей 64 КіБ
MAX_ROUNDS=3
MAX_ACTIONS=15 # на крок, у всіх колах разом
MAX_FAIL_DAY=6 # випадків лічильника на добу
MAX_CREATED_DAY=10 # нових записів hart-inbox на добу (CLAUDE.md §0 п.4)
QUIET_MAX_S=21600 # без змін модель усе одно кличемо раз на 6 год: доводить, що логін живий

say() { echo "orch-step: $*"; }
die() {
  say "ПОМИЛКА — $*"
  exit 1
}
clean() { env -i PATH="$PATH" LANG=C.UTF-8 HOME="$HOME" USER="$(id -un)" "$@" 9>&-; }
door() { # door <скрипт з libexec> <аргументи…>
  local d="$1"
  shift
  # Без stdin (інакше двері з'їли б решту плану) і не довше двох хвилин.
  clean timeout --kill-after=10 120 "$LIBEXEC/$d" "$@" </dev/null
}
short() { head -c "$1" | iconv -c -f UTF-8 -t UTF-8; } # не довше N байт, без розрізаного символу
# -L — бо STOP-симлінк у нікуди теж STOP.
stop_file() { [[ -e "$STOP_FILE" || -L "$STOP_FILE" ]]; }
halted() { # STOP посеред кроку: файл або мітка; мітку не прочитано — теж зупинка, але вже збій
  halt_class=stopped
  stop_file && return 0
  case "$(door orch-step-gh.sh state 2>/dev/null | jq -r .stop 2>/dev/null)" in
    false) return 1 ;;
    true) return 0 ;;
    *) halt_class=failed ;;
  esac
}
wipe() { # теки обміну з моделлю; тека без прав, яку вона могла лишити, не має зупинити крок назавжди
  chmod -R u+rwX -- "$INPUT" "$OUTBOX" 2>/dev/null
  find "$INPUT" "$OUTBOX" -mindepth 1 -delete
}

MODE=step
if (($# == 1)) && [[ "$1" == --dry-run ]]; then
  MODE=dry-run
elif (($# > 0)); then
  echo "використання: orchestrator-step.sh [--dry-run]" >&2
  exit 126
fi

# ─── 1. Один крок одночасно ─────────────────────────────────────────────────
mkdir -p "$STATE/reviews" "$INPUT" "$OUTBOX" || die "тек кроку немає"
exec 9>"$STATE/step.lock" || die "lock не відкрито"
flock -n 9 || { say "зайнято: попередній крок ще йде"; exit 0; }

# Налаштування — дані, не код: рядки «ключ=значення», файл під root.
conf() { # conf <ключ> <regex> — значення або порожньо
  local v
  v="$(sed -n "s/^$1=//p" "$CONF" 2>/dev/null)"
  [[ "$v" =~ ^($2)$ ]] && echo "$v"
}
MODEL="$(conf model '[a-z0-9][a-z0-9.-]{2,60}')"
TIMEOUT_S="$(conf timeout_s '[1-9][0-9]{0,3}')" # та сама межа, що в orch-agy-jail.sh
COOLDOWN_S="$(conf quota_cooldown_s '[1-9][0-9]{0,5}')"
# Модель рецензії — за роллю (orchestrator-autonomy.md §3.1); порожньо — ролі немає.
declare -A REVIEW_MODEL=()
for role in main counter claude; do
  REVIEW_MODEL[$role]="$(conf "review_$role" '[a-z0-9][a-z0-9.-]{2,60}')"
done
REVIEW_MODEL[main-claude]="${REVIEW_MODEL[claude]}"
REVIEW_MODEL[counter-claude]="${REVIEW_MODEL[claude]}"
REVIEW_MODEL[security]="${REVIEW_MODEL[claude]}"
[[ -n "$MODEL" && -n "$TIMEOUT_S" && -n "$COOLDOWN_S" ]] || die "$CONF: бракує model, timeout_s чи quota_cooldown_s"

# ─── 2–3. Чи можна крокувати ────────────────────────────────────────────────
stop_file && { say "STOP: є $STOP_FILE, кроку немає"; exit 0; }
if quota="$(clean "$LOGIC" quota-wait "$STATE/quota-until" "$(date +%s)")"; then
  say "пауза квоти до $(date -u -d "@${quota#wait }" +%FT%TZ), кроку немає"
  exit 0
fi

state="$(door orch-step-gh.sh state)"
rc=$?
if [[ "$rc" == 3 && "$MODE" == dry-run ]]; then
  say "пропущено: немає ключа App"
elif [[ "$rc" != 0 ]] || ! jq -e 'type == "object" and (.stop | type) == "boolean"' <<<"$state" >/dev/null 2>&1; then
  die "стан hart-inbox не прочитано (rc=$rc), сесії немає"
else
  [[ "$(jq -r .stop <<<"$state")" == false ]] || { say "STOP: мітка STOP у hart-inbox, кроку немає"; exit 0; }
  sprint="$(jq -r '.sprint // empty' <<<"$state")"
  [[ "$sprint" =~ ^[0-9]+$ ]] || { say "пропуск: немає єдиного запису з міткою «спринт»"; exit 0; }
  # Читаємо лише чужий хост: своє серцебиття кроку не заважає.
  if [[ "$(jq -r '.heartbeat.host // empty' <<<"$state")" == T470 ]]; then
    # Лише повний час UTC: `date -d` без нагляду приймає і порожнє, і «tomorrow».
    at="$(jq -r .heartbeat.at <<<"$state")"
    [[ "$at" =~ ^20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] && at="$(date -d "$at" +%s 2>/dev/null)" &&
      ((at <= $(date +%s) + 300)) || die "час серцебиття T470 не розібрано"
    (($(date +%s) - at >= 3600)) || { say "пропуск: оркестратор T470 живий (серцебиття молодше години)"; exit 0; }
  fi
fi

# ─── 4. Клон ────────────────────────────────────────────────────────────────
# Ті самі ключі, що в задачах ролі для цього клону: хуки, fsmonitor і помічники вимкнено.
g() {
  clean GIT_CONFIG_NOSYSTEM=1 GIT_TERMINAL_PROMPT=0 timeout --kill-after=10 300 git -C "$CLONE" -c core.hooksPath=/dev/null -c core.fsmonitor=false \
    -c core.sshCommand=false -c credential.helper= -c protocol.ext.allow=never -c gc.auto=0 -c maintenance.auto=false "$@"
}
g fetch --quiet --upload-pack=git-upload-pack origin +refs/heads/main:refs/remotes/origin/main &&
  g checkout --quiet --force --detach 'refs/remotes/origin/main^{commit}' || die "клон не оновлено до origin/main, сесії немає"
[[ -s "$CLONE/$PROMPT_PATH" && ! -L "$CLONE/$PROMPT_PATH" ]] || die "у main немає $PROMPT_PATH"
prompt="Прочитай через read_file файл $CLONE/$PROMPT_PATH і виконай описаний там крок. \
Дані кроку — у теці $INPUT, почни з $INPUT/index.txt. Пиши лише в $OUTBOX. Команд не запускай: їх немає."

if [[ "$MODE" == dry-run ]]; then
  [[ -s "$HOME/.gemini/oauth_creds.json" ]] || say "пропущено: немає логіну agy"
  say "модель $MODEL, тайм-аут кола $TIMEOUT_S с"
  say "dry-run: OK, клон на $(g rev-parse --short HEAD)"
  exit 0
fi

# ─── 5. Дані кроку ──────────────────────────────────────────────────────────
wipe || die "теки input і outbox не очищено"
since="$(date -u -d '-48 hours' +%FT%TZ)"
get() { # get <файл> <двері> <аргументи…> — GitHub не відповів: кроку немає, а не крок наосліп
  local f="$INPUT/$1"
  shift
  door "$@" >"$f" 2>"$STATE/door.err" || die "$*: $(head -n 1 "$STATE/door.err")"
}
get inbox.json orch-gh.sh inbox-list
get sprint.json orch-gh.sh issue hart-inbox "$sprint" --since "$since"
get prs.json orch-gh.sh pr-list
# Репозиторій публічний: PR чи коментар може написати будь-хто, а сесія поруч бачить приватні
# записи й планує дії. Тому текст сторонніх до моделі не доходить зовсім — лише номер. Від
# github-actions[bot] своїми є лише PR з гілок ai/ (їх відкриває a8-pr.yml): інші його PR
# і коментарі переказують чужі issue.
OWN='["stjurik", "hartworke", "hart-orchestrator[bot]"]'
HIDDEN='сторонній автор: текст приховано, лише для Архітектора'
mask_prs() {
  jq --argjson own "$OWN" --arg h "$HIDDEN" 'map(if (.author as $a | $own | index([$a])) or
    (.author == "github-actions[bot]" and ((.branch // "") | startswith("ai/"))) then . else {number, outsider: true, note: $h} end)'
}
# Відповідь про один PR гілки не називає, тож «свій» — той, хто свій у переліку на початку кроку.
mask_pr() { jq --argjson own "$own_numbers" --arg h "$HIDDEN" 'if .number as $n | $own | index([$n]) then . else {number, outsider: true, note: $h} end'; }
mask_issue() {
  jq --argjson own "$OWN" --arg h "$HIDDEN" 'def mine: .author as $a | $own | index([$a]);
    (if mine then . else .title = $h | .body = $h end) | .comments |= map(if mine then . else .body = $h end)'
}
mask_prs <"$INPUT/prs.json" >"$STATE/masked" && mv -f -- "$STATE/masked" "$INPUT/prs.json" || die "перелік PR не розібрано"
own_numbers="$(jq -c 'map(select(.outsider | not) | .number)' "$INPUT/prs.json")"
own_prs="$(jq -r '.[]' <<<"$own_numbers" | head -n 30)"
for n in $(jq -r '.[] | select(.labels | index("чекає-yurii")) | .number' "$INPUT/inbox.json" | head -n 20); do
  get "inbox-$n.json" orch-gh.sh issue hart-inbox "$n"
done
for n in $own_prs; do
  get "pr-$n.json" orch-gh.sh pr "$n"
done
# Пам'ять рецензій: рядок «PR, роль, голова, зміст, опубліковано, модель» і текст поруч.
# Закритий PR з пам'яті зникає; для відкритого контрприклади лишаються одні на весь PR.
REVIEWS="$STATE/reviews/index.tsv"
touch "$REVIEWS" || die "пам'ять рецензій не відкрито"
open_prs=" $(jq -r '.[].number' "$INPUT/prs.json" | paste -sd' ') "
awk -F'\t' -v open="$open_prs" 'index(open, " " $1 " ")' "$REVIEWS" >"$REVIEWS.new" && mv -f -- "$REVIEWS.new" "$REVIEWS" ||
  die "пам'ять рецензій не прочитано"
for f in "$STATE"/reviews/*.md; do
  [[ -f "$f" ]] || continue
  n="${f##*/}"
  if [[ "$open_prs" == *" ${n%%-*} "* ]]; then cp -- "$f" "$INPUT/review-$n"; else rm -f -- "$f"; fi
done

# Посилання закритих PR прибираємо: інакше їх об'єкти лишались би в клоні назавжди.
g for-each-ref --format='%(refname)' refs/orch/ | while IFS= read -r ref; do
  [[ "$open_prs" == *" ${ref#refs/orch/pr-} "* ]] || g update-ref -d "$ref"
done
# Diff PR. Код гілки не виписуємо й не виконуємо: лише окреме посилання і git diff.
pr_diff() { g diff --no-ext-diff --no-textconv --no-color --no-renames --binary "$@"; }
write_diff() { # write_diff <n> <файл> — 1: git не вдався; 2: понад MAX_DIFF (файла немає)
  local rc
  pr_diff "$base" "refs/orch/pr-$1" | head -c $((MAX_DIFF + 1)) >"$2"
  rc="${PIPESTATUS[0]}"
  (($(stat -c %s "$2") <= MAX_DIFF)) || { rm -f -- "$2"; return 2; }
  ((rc == 0)) || { rm -f -- "$2"; return 1; }
}
fetch_pr() { # fetch_pr <n> <sha з API> — refs/orch/pr-<n>, merge-base з main у $base
  [[ "$2" =~ ^[0-9a-f]{40}$ ]] &&
    g fetch --quiet --upload-pack=git-upload-pack origin "+refs/pull/$1/head:refs/orch/pr-$1" &&
    [[ "$(g rev-parse "refs/orch/pr-$1")" == "$2" ]] &&
    base="$(g merge-base refs/remotes/origin/main "refs/orch/pr-$1")"
}
# Зміст PR без номерів рядків і хешів: чисте злиття main його не змінює, правка — змінює.
# Назва функції після «@@» лишається: той самий рядок, перенесений в іншу функцію, — інший зміст.
content_id() { pr_diff "$base" "refs/orch/pr-$1" | sed -E '/^index /d; s/^@@ [^@]* @@/@@/' | sha256sum | cut -c1-16; }
author_of() { # чия модель писала код — за підписами комітів. Підпис ставить сам автор: це підказка
  local t unsigned
  t="$(g log --no-merges --format='%(trailers:key=Co-Authored-By,valueonly,separator=%x20)' "$base..refs/orch/pr-$1"; echo .)"
  # Крапка: без неї $(…) зрізав би порожні рядки найстаріших комітів, саме тих, що без підпису.
  unsigned="$(printf %s "${t%.}" | grep -c '^[[:space:]]*$')" t="${t%.}"
  t="$(sed '/^[[:space:]]*$/d' <<<"$t")"
  if grep -qi 'neon' <<<"$t"; then echo "Gemini (Neon)"
  elif grep -qi 'gemini' <<<"$t"; then echo Gemini
  elif [[ -n "$t" ]] && ! grep -qvi 'claude' <<<"$t"; then echo Claude
  else echo "не названо"; fi
  [[ -z "$t" || "$unsigned" == 0 ]] || echo "Комітів без підпису моделі: $unsigned"
}
describe_pr() { # describe_pr <n> — усе, чого модель без команд сама не дізнається
  local n="$1" sha id base names
  sha="$(jq -r '.head // empty' "$INPUT/pr-$n.json")"
  fetch_pr "$n" "$sha" 2>/dev/null || { echo "ПОМИЛКА: голову PR не прочитано — клас, автора і зміст НЕ ПЕРЕВІРЕНО"; return; }
  id="$(content_id "$n")"
  echo "Голова: $sha"
  echo "Зміст: $id"
  echo "Автор коду: $(author_of "$n")"
  echo "Комітів main, яких немає в гілці: $(g rev-list --count "refs/orch/pr-$n..refs/remotes/origin/main")"
  echo "Рецензії цього кроку:"
  awk -F'\t' -v n="$n" -v id="$id" '$1 == n { any = 1
    printf "- %s, голова %s, %s, %s, %s; текст: review-%s-%s.md\n", $2, substr($3, 1, 8), $6, ($4 == id ? "чинна" : "ЗАСТАРІЛА: зміст PR змінився"), ($5 == "yes" ? "у PR опубліковано" : "у PR ще НЕ опубліковано"), n, $2 }
    END { if (!any) print "- немає" }' "$REVIEWS"
  # Перелік і скрипт класу — з libexec (root), а не з клону чи гілки PR.
  names="$(g -c core.quotePath=false diff --name-only --no-renames "$base" "refs/orch/pr-$n")"
  # Ім'я в лапках — керівні символи в шляху: правила класу такого шляху не впізнають.
  if grep -q '^"' <<<"$names"; then
    echo "клас: ризиковий — у PR є файл із керівними символами в назві"
  else
    (cd "$CLONE" && clean REVIEW_CLASS_BASE=refs/remotes/origin/main REVIEW_CLASS_HEAD="refs/orch/pr-$n" \
      bash "$LIBEXEC/review-class.sh" <<<"$names" 2>&1) || echo "клас: ризиковий — review-class.sh не відповів, сумнів проти PR"
  fi
  echo "Коміти (новіші — вище):"
  g log --format='- %h %cI %s' "$base..refs/orch/pr-$n" | head -n 40
  echo "Файли:"
  g diff --no-ext-diff --no-textconv --no-color --stat=200 "$base" "refs/orch/pr-$n"
  write_diff "$n" "$INPUT/pr-$n.diff" || echo "Файла pr-$n.diff немає: diff завеликий або не прочитано."
}
for n in $own_prs; do
  describe_pr "$n" >"$INPUT/pr-$n-change.txt"
done
# Черга — на самій A8: якщо двері впали, модель має це побачити, а не втратити весь крок.
door orch-queue.sh status >"$INPUT/queue.txt" 2>&1 || echo "ПОМИЛКА: черга не відповіла" >>"$INPUT/queue.txt"
# Кілька останніх кроків, а не один: інакше відмова забулась би вже через крок.
cat "$STATE/history.txt" "$STATE/last-results.txt" >"$INPUT/previous-results.txt" 2>/dev/null
index() {
  { echo "Час: $(date -u +%FT%TZ). Запис спринту: hart-inbox $sprint. Коло $1 з $MAX_ROUNDS."
    echo "Файли:"
    find "$INPUT" -type f ! -name index.txt -printf '%f %s Б\n' | sort; } >"$INPUT/index.txt"
}

# Лічильник повторних помилок (правило трьох, CLAUDE.md §0 п.6). Реєстр живе в стані кроку, бо в
# git його рядки вносить Архітектор. Щокроку: усе з main і наші рядки, яких там ще немає;
# номер задачі, який ми вже записали, порожній «-» з main не стирає.
FAILS="$STATE/fail-classes"
sync_fails() {
  local src="$CLONE/docs/promts/inputs/fail-classes" f
  mkdir -p "$FAILS" || return 1
  for f in classes.tsv cases.tsv; do
    [[ -f "$src/$f" && ! -L "$src/$f" ]] && touch "$FAILS/$f" || return 1
  done
  # FILENAME, а не NR == FNR: з порожнім першим файлом awk сплутав би їх і мовчки все загубив.
  awk -F'\t' -v OFS='\t' 'FILENAME == ARGV[1] { mine[$1] = $0; issue[$1] = $3; next }
    { if ($3 == "-" && issue[$1] ~ /^[0-9]+$/) $3 = issue[$1]; print; delete mine[$1] }
    END { for (c in mine) print mine[c] }' "$FAILS/classes.tsv" "$src/classes.tsv" >"$FAILS/new" &&
    mv -f -- "$FAILS/new" "$FAILS/classes.tsv" || return 1
  # Той самий випадок — клас і посилання: опис Архітектор у main міг виправити.
  awk -F'\t' 'FILENAME == ARGV[1] { main[$2 FS $4] = 1; print; next } !(($2 FS $4) in main)' "$src/cases.tsv" "$FAILS/cases.tsv" >"$FAILS/new" &&
    mv -f -- "$FAILS/new" "$FAILS/cases.tsv" || return 1
  { echo "Класи: клас, випадків, задача «Змінити процес», назва"
    awk -F'\t' -v OFS='\t' 'FILENAME == ARGV[1] { n[$2]++; next } { print $1, n[$1] + 0, $3, $2 }' "$FAILS/cases.tsv" "$FAILS/classes.tsv"
    echo "Рядки, яких ще немає в main:"
    for f in classes.tsv cases.tsv; do
      awk -v f="$f" 'FILENAME == ARGV[1] { main[$0] = 1; next } !($0 in main) { print f ": " $0 }' "$src/$f" "$FAILS/$f"
    done; } >"$INPUT/fail-classes.txt"
}
sync_fails || { fails_broken=1; echo "ПОМИЛКА: реєстр лічильника не прочитано" >"$INPUT/fail-classes.txt"; }

# Опис і назва йдуть у публічну задачу. Перелік дозволеного, а не забороненого: без розмітки, згадок,
# посилань, невидимих знаків і знаків зміни напряму. «www.» GitHub сам робить посиланням.
public_line() { # public_line <текст> <межа знаків>
  (($(LC_ALL=C.UTF-8 wc -m <<<"$1") <= $2 + 1)) &&
    LC_ALL=C.UTF-8 grep -qP "^[A-Za-z0-9А-Яа-яЁёІіЇїЄєҐґ .,;:()«»—–%+='’/§~≈-]+$" <<<"$1" &&
    ! grep -qi 'www\.\|://' <<<"$1"
}

fail_case() { # fail_case <клас> <файл outbox> — рядки файла: опис, посилання, для нового класу ще назва
  local class="$1" note="fail-case $1 $2" text desc link name known="" repo n rc=0 today
  today="$(date -u +%F)"
  [[ -z "${fails_broken:-}" ]] || { refused "$note" "реєстр лічильника не прочитано"; return 1; }
  # Випадок — твердження моделі, а третій створює публічну задачу. Тому за крок — один на клас,
  # на добу — MAX_FAIL_DAY, і задача не більш як одна на добу.
  [[ "$fail_seen" != *" $class "* ]] || { refused "$note" "за крок — один випадок на клас"; return 1; }
  (($(awk -v d="$today" '$1 == d' "$STATE/fail-log" 2>/dev/null | wc -l) < MAX_FAIL_DAY)) ||
    { refused "$note" "за добу — до $MAX_FAIL_DAY випадків"; return 1; }
  text="$(door orch-outbox-read.py "$2" 2>/dev/null)" || { refused "$note" "файла немає"; return 1; }
  { read -r desc; read -r link; read -r name; } <<<"$text"
  public_line "$desc" 300 && { [[ -z "$name" ]] || public_line "$name" 100; } ||
    { refused "$note" "опис — один рядок до 300 знаків (назва — до 100): літери, цифри й прості розділові, без адрес"; return 1; }
  # Той самий check-leak, що й у дверях: інакше клас застряг би на третьому випадку.
  printf '%s\n' "$desc" "$name" >"$STATE/fail-text"
  clean LEAK_ORIGIN_FILE="$LEAK_FILE" timeout --kill-after=10 60 "$LIBEXEC/check-leak.sh" "$STATE/fail-text" </dev/null >/dev/null 2>&1 ||
    { refused "$note" "опис не пройшов check-leak"; return 1; }
  [[ "$link" =~ ^https://github\.com/stjurik/(flatcraft|hart-inbox)/(issues|pull)/([1-9][0-9]{0,5})(#issuecomment-[1-9][0-9]{0,14})?$ ]] ||
    { refused "$note" "другий рядок — посилання на запис, PR чи коментар проєкту"; return 1; }
  repo="${BASH_REMATCH[1]}" n="${BASH_REMATCH[3]}"
  if awk -F'\t' -v c="$class" -v l="$link" '$2 == c && $4 == l { f = 1 } END { exit !f }' "$FAILS/cases.tsv"; then
    refused "$note" "цей випадок уже внесено"
    return 1
  fi
  door orch-gh.sh issue "$repo" "$n" --since "$(date -u +%FT%TZ)" >/dev/null 2>&1 || { refused "$note" "запису за посиланням не знайдено"; return 1; }
  known="$(awk -F'\t' -v c="$class" '$1 == c { print $3; exit }' "$FAILS/classes.tsv")"
  if [[ "$known" == - ]] && (($(awk -F'\t' -v c="$class" '$2 == c' "$FAILS/cases.tsv" | wc -l) >= 2)) &&
    awk -v d="$today" '$1 == d && $2 == "issue" { f = 1 } END { exit !f }' "$STATE/fail-log" 2>/dev/null; then
    refused "$note" "сьогодні вже створено задачу «Змінити процес»: внесіть завтра"
    return 1
  fi
  fails() { clean FAIL_CLASSES_DIR="$FAILS" SAFE_PUBLISH="$LIBEXEC/orch-fail-publish.sh" timeout --kill-after=10 300 "$LIBEXEC/fail-classes.sh" "$@" </dev/null; }
  if [[ -z "$known" ]]; then
    [[ -n "$name" ]] || { refused "$note" "такого класу немає; новий — третім рядком файла назва"; return 1; }
    fails register "$class" "$name" >"$STATE/door.out" 2>"$STATE/door.err" || { refused "$note" "$(head -n 1 "$STATE/door.err")"; return 1; }
  fi
  fails add "$class" "$desc" "$link" >"$STATE/door.out" 2>"$STATE/door.err" || rc=$?
  fail_seen+="$class "
  echo "$today $(grep -q '^issue #' "$STATE/door.out" && echo issue || echo case)" >>"$STATE/fail-log"
  # 3 — рядок збережено, не вийшла лише публікація: повторювати випадок не можна.
  { echo "$note → код $rc$([[ "$rc" == 3 ]] && echo ', випадок збережено, задачі не опубліковано: скажіть Архітектору')"
    short 400 <"$STATE/door.out"
    short 400 <"$STATE/door.err"; } >>"$STATE/last-results.txt"
  [[ "$rc" == 0 || "$rc" == 3 ]]
}

# Відбиток даних: без власного серцебиття (його коментар рухає й час запису спринту) і без
# часу в першому рядку стану черги, інакше кожен крок виглядав би новим.
fingerprint() {
  {
    g rev-parse HEAD
    jq -cS --argjson s "$sprint" 'map(if .number == $s then del(.updated_at) else . end)' "$INPUT/inbox.json"
    jq -cS '.body, (.comments | map(select(.body // "" | startswith("## Серцебиття") | not)) | last)' "$INPUT/sprint.json"
    find "$INPUT" -name '*-*.json' -print0 | sort -z | xargs -0r cat
    jq -cS 'map(del(.updated_at))' "$INPUT/prs.json"
    sed 1d "$INPUT/queue.txt"
    cat "$REVIEWS"
  } | sha256sum | cut -d' ' -f1
}
print="$(fingerprint)"
now_s="$(date +%s)"
seen="" seen_at=0
[[ -f "$STATE/seen" ]] && read -r seen seen_at <"$STATE/seen"
[[ "$seen_at" =~ ^[0-9]{1,12}$ ]] || seen_at=0

# ─── 6. Кола: agy → план → двері ────────────────────────────────────────────
WRITES=' gh:comment gh:ready gh:draft gh:update-branch gh:label gh:inbox-new gh:inbox-close gh:review-status queue:enqueue queue:requeue '
READS=' gh:inbox-list gh:pr-list gh:issue gh:pr queue:status '
actions=0 enqueued=0 created=0 acted=0 door_failed=0 fail_seen=" "
review_n="" review_role=""
refused() { echo "ВІДХИЛЕНО кроком: $(short 300 <<<"$1") — $2" >>"$STATE/last-results.txt"; }

created_today() { # скільки нових записів крок уже створив сьогодні (UTC)
  local d="" c=0
  [[ -f "$STATE/created" ]] && read -r d c <"$STATE/created"
  [[ "$d" == "$(date -u +%F)" && "$c" =~ ^[0-9]{1,4}$ ]] && echo "$c" || echo 0
}

publish() { # publish <n> <роль> <файл таблиці з outbox> — дослівна рецензія з пам'яті + перевірка
  local n="$1" role="$2" note="publish $1 $2 $3" row sha model table fence longest base stale="" rc=0
  row="$(awk -F'\t' -v n="$n" -v r="$role" '$1 == n && $2 == r' "$REVIEWS")"
  [[ -n "$row" && -s "$STATE/reviews/$n-$role.md" ]] || { refused "$note" "такої рецензії в пам'яті немає"; return 1; }
  [[ "$(cut -f5 <<<"$row")" == no ]] || { refused "$note" "уже опубліковано"; return 1; }
  sha="$(cut -f3 <<<"$row")" model="$(cut -f6 <<<"$row")"
  # Вердикт стосується змісту, який рецензент бачив. Автор міг запушити вже під час цього кроку,
  # тож звіряємо з поточною головою; стару рецензію публікуємо, але з прямою позначкою.
  fetch_pr "$n" "$(door orch-gh.sh pr "$n" 2>/dev/null | mask_pr | jq -r '.head // empty')" 2>/dev/null || { door_failed=1; refused "$note" "голову PR не прочитано"; return 1; }
  [[ "$(content_id "$n")" == "$(cut -f4 <<<"$row")" ]] || stale=$'\n\n**Застаріла:** після цієї рецензії зміст PR змінився, вердикт не стосується поточної голови.'
  # Таблицю пише модель, яка читала чужий текст: у публічний PR іде лише таблиця, без згадок, посилань, HTML
  # і керівних знаків (CR для Markdown — теж кінець рядка). Чи правдива вона, крок не знає: це звіряють оркестратор і Архітектор.
  table="$(door orch-outbox-read.py "$3" 2>/dev/null | sed '/^[[:space:]]*$/d')"
  if [[ "$(wc -l <<<"$table")" -lt 3 || ! "$(sed -n 2p <<<"$table")" =~ ^\|[\ :|-]*---[\ :|-]*$ ]] ||
    grep -qv '^|' <<<"$table" || LC_ALL=C grep -q '[[:cntrl:]]' <<<"$table" ||
    LC_ALL=C grep -qP '\xe2\x80[\x8b-\x8f\xaa-\xae]|\xe2\x81[\xa0-\xaf]|\xef\xbb\xbf' <<<"$table"; then # невидимі знаки й зміна напряму
    refused "$note" "файл перевірки — не таблиця (заголовок, |---|, рядки; кожен з «|»)"
    return 1
  fi
  # «&» — бо Markdown розгорнув би &#64; назад у «@»; посилання й зображення — бо адреса вела б назовні.
  table="${table//&/＆}" table="${table//@/＠}" table="${table//</＜}"
  table="${table//#/＃}" table="${table//](/]（}" table="${table//:\/\//:／／}" table="${table//[wW][wW][wW]./www．}"
  # Текст рецензента — в огорожі, довшій за будь-яку його власну: дослівно, але без розмітки й згадок.
  longest="$(grep -o '`*' "$STATE/reviews/$n-$role.md" | awk '{ if (length > m) m = length } END { print m + 0 }')"
  fence="$(printf '`%.0s' $(seq $((longest < 3 ? 4 : longest + 1))))"
  rm -f -- "$OUTBOX/publish-comment.md"
  { printf '## Рецензія: %s, %s\n\nГолова `%s`.%s\n\n### Перевірка тверджень оркестратором\n\n%s\n\n### Текст рецензента дослівно\n\n%stext\n' "$role" "$model" "$sha" "$stale" "$table" "$fence"
    cat "$STATE/reviews/$n-$role.md"
    echo "$fence"; } >"$OUTBOX/publish-comment.md"
  (($(stat -c %s "$OUTBOX/publish-comment.md") <= 65536)) || { refused "$note" "коментар понад 64 КіБ: скоротіть таблицю"; return 1; }
  door orch-gh.sh comment flatcraft "$n" publish-comment.md >"$STATE/door.out" 2>"$STATE/door.err" || rc=$?
  [[ "$rc" == 0 || "$rc" == 126 || "$rc" == 4 ]] || door_failed=1
  [[ "$rc" == 0 ]] ||
    { refused "$note" "не опубліковано: $(head -n 1 "$STATE/door.err")"; return 1; }
  awk -F'\t' -v OFS='\t' -v n="$n" -v r="$role" '$1 == n && $2 == r { $5 = "yes" } 1' "$REVIEWS" >"$REVIEWS.new" &&
    mv -f -- "$REVIEWS.new" "$REVIEWS"
  echo "$note → опубліковано" >>"$STATE/last-results.txt"
}

run_plan() { # run_plan <коло> — 0, якщо план просив читання
  local round="$1" line verb key out rc wants=1 i
  local -a w
  while IFS= read -r line || [[ -n "$line" ]]; do
    [[ -z "$line" || "$line" == "#"* || "$line" == нічого ]] && continue
    i=$((++actions))
    if stop_file; then
      refused "решта плану" "STOP"
      break
    fi
    if ((i > MAX_ACTIONS)); then
      refused "решта плану" "понад $MAX_ACTIONS дій"
      break
    fi
    # Рецензія — не двері: крок зробить її сам після кіл, одну за крок.
    if [[ "$line" =~ ^review\ ([1-9][0-9]{0,5})\ (main|counter|main-claude|counter-claude|security)$ ]]; then
      if [[ -n "$review_n" ]]; then
        refused "$line" "за крок — одна рецензія"
      elif [[ -z "${REVIEW_MODEL[${BASH_REMATCH[2]}]}" ]]; then
        refused "$line" "моделі для цієї ролі не налаштовано"
      else
        review_n="${BASH_REMATCH[1]}" review_role="${BASH_REMATCH[2]}"
      fi
      continue
    fi
    if [[ "$line" =~ ^publish\ ([1-9][0-9]{0,5})\ (main|counter|main-claude|counter-claude|security)\ ([A-Za-z0-9][A-Za-z0-9._-]{0,60})$ ]]; then
      publish "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" "${BASH_REMATCH[3]}" && acted=1
      continue
    fi
    if [[ "$line" =~ ^fail-case\ ([a-z0-9][a-z0-9-]{1,40})\ ([A-Za-z0-9][A-Za-z0-9._-]{0,60})$ ]]; then
      fail_case "${BASH_REMATCH[1]}" "${BASH_REMATCH[2]}" && acted=1
      continue
    fi
    # Рядок — слова через один пробіл. Shell його не бачить: read ділить, масив іде дверям.
    if [[ ! "$line" =~ ^orch-(gh|queue)\.sh(\ [^[:space:][:cntrl:]]+){1,9}$ ]]; then
      refused "рядок $i" "не «двері дієслово аргументи»"
      continue
    fi
    key="${BASH_REMATCH[1]}"
    read -ra w <<<"$line"
    verb="${w[1]}" key+=":${w[1]}"
    if [[ "$READS" == *" $key "* ]]; then
      out="$INPUT/r$round-$i.txt"
      wants=0
    elif [[ "$WRITES" == *" $key "* ]]; then
      out="$STATE/door.out"
      # Стелі кроку: помилка моделі в одному кроці не заллє ні чергу, ні вхідні yurii.
      if [[ "$verb" == enqueue ]] && ((++enqueued > 1)); then
        refused "$line" "за крок — одна нова задача"
        continue
      fi
      if [[ "$verb" == inbox-new ]] && ((++created > 3)); then
        refused "$line" "за крок — до трьох нових записів"
        continue
      fi
      if [[ "$verb" == inbox-new ]] && (($(created_today) >= MAX_CREATED_DAY)); then
        refused "$line" "за добу — до $MAX_CREATED_DAY нових записів"
        continue
      fi
      acted=1
    else
      refused "рядок $i" "такого дієслова в цих дверей немає"
      continue
    fi
    rc=0
    door "${w[@]}" >"$out" 2>"$STATE/door.err" || rc=$?
    # Незалежно від коду: файл відповіді модель прочитає й тоді, коли двері впали на півдорозі.
    if [[ "$key" == gh:pr-list || "$key" == gh:pr || "$key ${w[2]:-}" == "gh:issue flatcraft" ]]; then
      case "$verb" in pr-list) mask_prs ;; pr) mask_pr ;; *) mask_issue ;; esac <"$out" >"$STATE/masked" 2>/dev/null ||
        { ((rc)) || rc=1; : >"$STATE/masked"; }
      mv -f -- "$STATE/masked" "$out" || rm -f -- "$out"
    fi
    say "двері: $line → $rc"
    # 126 — відмова дверей, 4 — умову не виконано (запис уже є, голова не та): самі не минуть.
    # Решта (GitHub, ssh, час) варта нового кроку.
    [[ "$rc" == 0 || "$rc" == 126 || "$rc" == 4 ]] || door_failed=1
    [[ "$verb" == inbox-new && "$rc" == 0 ]] && echo "$(date -u +%F) $(($(created_today) + 1))" >"$STATE/created"
    { echo "$(short 300 <<<"$line") → код $rc"
      [[ "$out" == "$INPUT/"* ]] && echo "відповідь: ${out##*/}"
      short 400 <"$STATE/door.err"
      [[ "$out" == "$STATE/door.out" ]] && short 400 <"$out"
      echo; } >>"$STATE/last-results.txt"
  done
  return "$wants"
}

# Логін Google в ізоляції є — без нього agy не працює, — а outbox звідти йде в коментарі. Тож
# кожен файл outbox звіряємо зі значеннями логіну (самі літери й цифри, без розділових) і з формами
# токенів Google. Це сигналізація від помилки, а не бар'єр: навмисно закодований чи розбитий
# на дрібні частини токен вона не зловить, тому акаунт Google окремий.
# Код 9 — збіг, 2 — логіну не знайдено, решта (виняток Python — 1) — перевірка не вдалась.
SCAN='
import json, os, re, stat, sys
squash = lambda b: re.sub(rb"[^A-Za-z0-9]", b"", b)
def looks_like_token(raw):
    if re.search(rb"ya29\.[\w-]{20}|1//0[\w-]{20}", raw): return True
    # Розбитий пробілами чи розміткою. Інших знаків не пропускаємо: інакше згадка «1//0» у звіті
    # злипається з датами й номерами PR наступного рядка таблиці.
    joined = re.sub(rb"[\s`*~]", b"", raw)
    return any(len(re.findall(rb"\d", m)) >= 3 for m in re.findall(rb"(?:ya29\.|1//0)([\w-]{40})", joined))
def leaves(x, key=""):
    if isinstance(x, dict):
        for k, v in x.items(): yield from leaves(v, k)
    elif isinstance(x, list):
        for v in x: yield from leaves(v, key)
    elif isinstance(x, str) and re.search("token|secret", key, re.I) and not x.startswith("https://"): yield x
outbox, home = sys.argv[1:]
secrets = set()
for name in ("oauth_creds.json", "antigravity-cli/antigravity-oauth-token"):
    try: text = open(os.path.join(home, name), encoding="utf-8").read()
    except FileNotFoundError: continue
    try: found = list(leaves(json.loads(text)))
    except ValueError: found = [text]
    secrets |= {v for v in (squash(f.encode()) for f in found) if len(v) >= 20}
if not secrets: sys.exit(2)
parts = {v[i : i + 24] for v in secrets for i in range(max(1, len(v) - 23))}
for top, _, files in os.walk(outbox):
    for f in files:
        path = os.path.join(top, f)
        if not stat.S_ISREG(os.lstat(path).st_mode): continue
        raw = os.fsencode(f) + b"\n" + open(path, "rb").read(4 << 20)
        data = squash(raw)
        if looks_like_token(raw) or any(p in data for p in parts): sys.exit(9)
'

call_agy() { # call_agy <модель> <промпт> <файл відповіді в outbox> — відповідь у $answer, клас у $agy_class
  local rc=0 scan
  answer=""
  # Вивід минулого виклику не має вирішувати клас цього (стара квота — хибна пауза).
  rm -f -- "$STATE/agy.out" "$STATE/agy.log"
  clean "$LIBEXEC/orch-agy-jail.sh" "$1" "$TIMEOUT_S" "$2" "$STATE" || rc=$?
  chmod -R u+rwX -- "$OUTBOX" 2>/dev/null
  scan=0
  clean /usr/bin/python3 -I -c "$SCAN" "$OUTBOX" "$HOME/.gemini" 2>/dev/null || scan=$?
  if [[ "$scan" != 0 ]]; then
    wipe
    agy_class=failed
    if [[ "$scan" == 9 ]]; then
      agy_class=leak
      echo "логін Google в outbox, $(date -u +%FT%TZ): змінити логін, розібрати ~/state/agy.log" >"$STOP_FILE" || say "ПОМИЛКА: $STOP_FILE не записано"
      refused "відповідь моделі" "у ній логін Google; поставлено STOP"
    else
      refused "відповідь моделі" "перевірка на логін не вдалась (код $scan; 2 — логіну agy не знайдено)"
    fi
    return 1
  fi
  # Відповідь читає той самий читач, що й двері: не симлінк, мій, до 64 КіБ. Немає її — виклик
  # не вдався, хоч би з яким кодом: agy, який спіткнувся об заборону, виходить з 0.
  if answer="$(door orch-outbox-read.py "$3" 2>/dev/null)" && [[ "$rc" == 0 && -n "$answer" ]]; then
    agy_class=ok
  elif [[ "$rc" == 124 ]]; then
    agy_class=timeout
  elif grep -q 'RESOURCE_EXHAUSTED' "$STATE/agy.out" "$STATE/agy.log" 2>/dev/null; then
    agy_class=quota
  elif [[ "$rc" == 0 ]]; then
    agy_class=no_plan
  else
    agy_class=failed
  fi
  [[ "$agy_class" == ok ]]
}

run_review() { # рецензія review_n у ролі review_role; 0 — записано в пам'ять і в спринт
  local model="${REVIEW_MODEL[$review_role]}" sha base id label note="review $review_n $review_role"
  local -a meta
  # Назва — з переліку відкритих PR цього кроку: закритий чи чужий номер рецензії не отримує.
  mapfile -t meta < <(jq -r --argjson n "$review_n" '.[] | select(.number == $n and (.outsider | not)) | .title' "$INPUT/prs.json")
  ((${#meta[@]} == 1)) || { refused "$note" "серед відкритих PR проєкту такого немає"; return 1; }
  sha="$(door orch-gh.sh pr "$review_n" 2>/dev/null | jq -r '.head // empty')"
  fetch_pr "$review_n" "$sha" || { refused "$note" "голову PR не прочитано"; return 1; }
  id="$(content_id "$review_n")"
  # Контрприклади — одні на PR (CLAUDE.md §0 п.2); друге коло вирішує yurii.
  if [[ "$review_role" == counter* ]] && awk -F'\t' -v n="$review_n" '$1 == n && $2 ~ /^counter/ { f = 1 } END { exit !f }' "$REVIEWS"; then
    refused "$note" "контрприклади на цей PR уже були"
    return 0
  fi
  if awk -F'\t' -v n="$review_n" -v r="$review_role" -v id="$id" '$1 == n && $2 == r && $4 == id { f = 1 } END { exit !f }' "$REVIEWS"; then
    refused "$note" "цей зміст PR у цій ролі вже прорецензовано"
    return 0
  fi
  # Текст рецензента згодом іде в публічний PR, тож приватних записів hart-inbox він бачити не має.
  wipe || return 1
  write_diff "$review_n" "$INPUT/review.diff" || { refused "$note" "diff завеликий для однієї рецензії або не прочитано"; return 1; }
  g diff --no-ext-diff --no-textconv --no-color --stat=200 "$base" "refs/orch/pr-$review_n" >"$INPUT/review-files.txt" &&
    jq -n --arg n "$review_n" --arg t "${meta[0]}" --arg s "$sha" --arg r "$review_role" \
      '{pr: ($n | tonumber), title: $t, head: $s, role: $r}' >"$INPUT/review.json" || { refused "$note" "diff не зібрано"; return 1; }
  [[ -s "$CLONE/$REVIEW_PROMPT_PATH" && ! -L "$CLONE/$REVIEW_PROMPT_PATH" ]] || { refused "$note" "у main немає $REVIEW_PROMPT_PATH"; return 1; }
  call_agy "$model" "Прочитай через read_file файл $CLONE/$REVIEW_PROMPT_PATH і зроби описану там рецензію. \
Роль і дані — у $INPUT/review.json. Відповідь пиши лише в $OUTBOX/review.md. Команд не запускай: їх немає." review.md || {
    refused "$note" "рецензія не вдалась: $agy_class"
    return 1
  }
  # Модель — з лога, а не з налаштувань: лише цей рядок називає ту, що справді відповіла.
  if halted; then
    # Рецензія вже є — збережемо її нижче, а коментар і решту зробить людина чи наступний крок.
    class="$halt_class"
  fi
  label="$(sed -n 's/.*Propagating selected model override to backend: label="\([^"]*\)".*/\1/p' "$STATE/agy.log" 2>/dev/null | head -n 1)"
  # Лог може містити й чужий текст, а назва йде в публічний заголовок: лише форма назви моделі.
  [[ "$label" =~ ^[A-Za-z0-9][A-Za-z0-9\ ().+_-]{0,59}$ && ! "$label" =~ [wW][wW][wW]\. ]] || label=""
  label="${label:-модель у лозі не названа (просили $model)}"
  (($(wc -c <<<"$answer") <= MAX_ANSWER)) ||
    answer="$(short "$MAX_ANSWER" <<<"$answer")"$'\n\n[обрізано кроком: текст довший за 48 КіБ]'
  # Спершу пам'ять, потім коментар: якщо GitHub відмовить, рецензію не доведеться повторювати.
  { printf '%s\n' "$answer" >"$STATE/reviews/$review_n-$review_role.md" &&
    awk -F'\t' -v n="$review_n" -v r="$review_role" '!($1 == n && $2 == r)' "$REVIEWS" >"$REVIEWS.new" &&
    printf '%s\t%s\t%s\t%s\tno\t%s\n' "$review_n" "$review_role" "$sha" "$id" "$label" >>"$REVIEWS.new" &&
    mv -f -- "$REVIEWS.new" "$REVIEWS"; } || { refused "$note" "рецензію не записано"; return 1; }
  [[ "$class" == ok ]] || { refused "$note" "рецензія є в пам'яті кроку, коментаря немає: зупинка ($class)"; return 1; }
  rm -f -- "$OUTBOX/review-comment.md"
  printf '## Рецензія PR %s: %s, %s\n\nГолова `%s`. Нижче — текст моделі дослівно; її твердження ще не перевірено, у PR не опубліковано.\n\n---\n\n%s\n' \
    "$review_n" "$review_role" "$label" "$sha" "$answer" >"$OUTBOX/review-comment.md"
  door orch-gh.sh comment hart-inbox "$sprint" review-comment.md >"$STATE/door.out" 2>"$STATE/door.err" ||
    { refused "$note" "рецензія є в пам'яті кроку, у запис спринту не потрапила: $(head -n 1 "$STATE/door.err")"; return 1; }
  echo "$note → готова, голова $sha, $label" >>"$STATE/last-results.txt"
}

class=ok
if [[ "$print" == "$seen" ]] && ((now_s - seen_at < QUIET_MAX_S)); then
  say "без змін від останнього вдалого кроку: модель не кличу"
else
  [[ -s "$STATE/last-results.txt" ]] && cat "$STATE/last-results.txt" >>"$STATE/history.txt" &&
    tail -n 150 "$STATE/history.txt" >"$STATE/history.new" && mv -f -- "$STATE/history.new" "$STATE/history.txt"
  echo "=== крок $(date -u +%FT%TZ)" >"$STATE/last-results.txt"
  rm -f -- "$STATE/egress.log" # журнал мережі — за весь крок: agy-jail лише дописує
  say "крок: модель $MODEL, main $(g rev-parse --short HEAD), спринт $sprint"
  for ((round = 1; round <= MAX_ROUNDS; round++)); do
    index "$round"
    rm -f -- "$OUTBOX/actions"
    if call_agy "$MODEL" "$prompt" actions; then
      if halted; then
        class="$halt_class"
        say "зупинка посеред кроку ($class): план кола $round не виконано"
        break
      fi
      more=0
      run_plan "$round" <<<"$answer" || more=1
      if stop_file; then
        class=stopped
        say "STOP посеред плану кола $round"
        break
      fi
      ((more == 0)) || break
      cp -- "$STATE/last-results.txt" "$INPUT/results.txt"
      continue
    fi
    class="$agy_class"
    say "коло $round: $class"
    break
  done
  review_ok=1
  if [[ "$class" == ok && -n "$review_n" ]] && halted; then
    class="$halt_class"
    say "зупинка посеред кроку ($class): рецензії немає"
  fi
  if [[ "$class" == ok && -n "$review_n" ]]; then
    run_review || review_ok=0
    [[ "$agy_class" == leak ]] && class=leak
    say "рецензія $review_n $review_role: $([[ $review_ok == 1 ]] && echo готово || echo "не вдалась")"
  fi
  # Квота одна на крок і рецензію (пул Google); рецензії Claude мають свій пул.
  if [[ "$class" == quota ]] || [[ "$review_ok" == 0 && "${agy_class:-}" == quota && "$review_role" != *claude && "$review_role" != security ]]; then
    echo "$(($(date +%s) + COOLDOWN_S))" >"$STATE/quota-until"
  fi
  # Після власних дій дані вже інші, тож наступний крок перевірить їх наслідки сам.
  [[ "$class" == ok && "$review_ok" == 1 && "$door_failed" == 0 ]] && echo "$print $now_s" >"$STATE/seen"
  say "результат: $class, кіл $((round > MAX_ROUNDS ? MAX_ROUNDS : round)), дії назовні: $acted"
fi

# ─── 8. Серцебиття ──────────────────────────────────────────────────────────
now="$(date -u +%FT%TZ)"
[[ "$class" == ok ]] && echo "$now" >"$STATE/ok-at"
ok_at="$(cat "$STATE/ok-at" 2>/dev/null)"
printf 'host: A8\nat: %s\nresult: %s\nok_at: %s\n' "$now" "$class" "${ok_at:-—}" >"$STATE/heartbeat"
door orch-step-gh.sh heartbeat "$STATE/heartbeat" || die "серцебиття не записано (результат кроку: $class)"
[[ "$class" == ok || "$class" == quota || "$class" == stopped ]]
