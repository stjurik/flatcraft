#!/usr/bin/env bash
# orchestrator-step.test.sh — доказ кроку оркестратора без A8, GitHub і моделі.
#
# СПРАВЖНЄ: сам крок, a8-tick-logic.sh, git (bare-репозиторій як origin), flock.
# ПІДМІНЕНО: двері в libexec (записують свій виклик і віддають заготовлені дані) і
# ізольований agy — кладе в outbox план поточного кола. Ізоляцію доводить orch-agy-jail.test.sh.
# Наприкінці — мутації: ламаємо крок по одному місцю, набір мусить почервоніти.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${STEP_UNDER_TEST:-$HERE/orchestrator-step.sh}"
fail=0
ok() { [[ -n "${QUIET:-}" ]] || echo "✓ $1"; }
bad() { echo "✗ $1"; fail=1; }
check() { # check <назва> <команда…>
  local n="$1"
  shift
  if "$@" >/dev/null 2>&1; then ok "$n"; else bad "$n"; fi
}
no() { ! "$@"; }

setup() {
  R="$(mktemp -d /tmp/orch-step.XXXXXX)"
  H="$R/home" L="$R/libexec" D="$R/data"
  mkdir -p "$H/state" "$H/outbox" "$H/.gemini/antigravity-cli" "$L" "$D"
  # Вигадані токени: форма справжніх, значення — ні. Ключі — як у файлах agy.
  SECRET="refresh-$(printf 'q7Zk%.0s' $(seq 10))"
  echo "{\"access_token\":\"short-lived-$SECRET\",\"scope\":\"https://www.googleapis.com/auth/cloud-platform\"}" >"$H/.gemini/oauth_creds.json"
  echo "{\"token\":{\"refresh_token\":\"$SECRET\"},\"auth_method\":\"consumer-account-long\"}" >"$H/.gemini/antigravity-cli/antigravity-oauth-token"
  cp "$SRC" "$R/step.sh"
  chmod +x "$R/step.sh"
  printf 'model=gemini-test\ntimeout_s=60\nquota_cooldown_s=900\nreview_main=gemini-main\nreview_counter=gemini-counter\nreview_claude=claude-test\n' >"$R/conf"
  git init -q --bare -b main "$R/origin.git"
  git clone -q "$R/origin.git" "$R/seed" 2>/dev/null
  mkdir -p "$R/seed/docs/promts"
  echo "промпт" >"$R/seed/docs/promts/orchestrator-step.md"
  echo "рецензія" >"$R/seed/docs/promts/orchestrator-review.md"
  seq 40 >"$R/seed/shared.txt"
  git -C "$R/seed" add -A
  git -C "$R/seed" -c user.email=t@t -c user.name=t commit -qm init
  git -C "$R/seed" push -q origin main 2>/dev/null
  git clone -q "$R/origin.git" "$H/hart"

  echo '{"stop":false,"sprint":72,"heartbeat":null}' >"$D/state"
  echo '[{"number":72,"title":"спринт","labels":["спринт"],"updated_at":"a"},{"number":80,"title":"q","labels":["чекає-yurii"],"updated_at":"b"}]' >"$D/inbox-list"
  echo '[{"number":5,"title":"p","author":"stjurik","updated_at":"c"}]' >"$D/pr-list"
  echo '{"body":"план","comments":[{"body":"один"}]}' >"$D/issue-72"
  echo '{"body":"питання","comments":[]}' >"$D/issue-80"
  echo '{"number":5,"author":"stjurik","head":"abc"}' >"$D/pr-5"
  # Двері-заглушки: журнал викликів, заготовлені відповіді, код — з файла rc-<дієслово>.
  cat >"$L/orch-gh.sh" <<S
#!/bin/bash
echo "\$(basename "\$0") \$*" >>"$R/calls"
env | cut -d= -f1 | sort | tr '\n' ' ' >"$R/door-env"
[[ -f "$D/rc-\$1" ]] && exit "\$(cat "$D/rc-\$1")"
case "\$1" in
  state) cat "$D/state" ;;
  status) echo "== час \$(date +%N)"; echo "черга: planned=0" ;;
  heartbeat) cp "\$2" "$R/heartbeat" ;;
  issue) cat "$D/issue-\$3" ;;
  pr) cat "$D/pr-\$2" ;;
  comment) cp "$H/outbox/\$4" "$R/comment-\$2" 2>/dev/null; exit 0 ;;
  *) cat "$D/\$1" 2>/dev/null; exit 0 ;;
esac
S
  chmod +x "$L/orch-gh.sh"
  cp "$L/orch-gh.sh" "$L/orch-step-gh.sh"
  cp "$HERE"/{review-class,journal-rules,agy-stats-summary,agy-opus-budget,fail-classes,orch-fail-publish,check-leak}.sh "$L/"
  echo leak.example.test >"$R/leak"
  cp "$L/orch-gh.sh" "$L/orch-queue.sh"
  printf '#!/bin/bash\ncat "$HOME/outbox/$1"\n' >"$L/orch-outbox-read.py"
  # agy-заглушка: коло N бере план $D/plan-N; код — $D/agy-rc; вивід — $D/agy-out.
  cat >"$L/orch-agy-jail.sh" <<S
#!/bin/bash
n=\$((\$(cat "$R/agy-n" 2>/dev/null || echo 0) + 1)); echo "\$n" >"$R/agy-n"
printf '%s\n' "\$1" "\$2" "\$3" >"$R/agy-args"
echo "\$1" >>"$R/agy-models"
cp -r "$H/input" "$R/input-\$n"
[[ -e "$H/outbox/actions" ]] && echo yes >"$R/stale-plan"
[[ -f "$D/plan-\$n" ]] && cp "$D/plan-\$n" "$H/outbox/actions"
[[ -f "$D/hook-\$n" ]] && . "$D/hook-\$n"
cp "$D/agy-out" "\$4/agy.out" 2>/dev/null || : >"\$4/agy.out"
: >"\$4/agy.log"
if [[ -e "$H/input/review.json" ]]; then
  [[ -f "$D/review" ]] && cp "$D/review" "$H/outbox/review.md"
  cp "$D/review-out" "\$4/agy.out" 2>/dev/null
  echo 'x Propagating selected model override to backend: label="Gemini Test (High)"' >"\$4/agy.log"
  echo 'diff: Propagating selected model override to backend: label="Claude Opus"' >>"\$4/agy.log"
fi
{ : >&9; } 2>/dev/null && echo leaked >"$R/fd9"
exit "\$(cat "$D/agy-rc" 2>/dev/null || echo 0)"
S
  chmod +x "$L"/*
}
step() {
  ORCH_HOME="$H" ORCH_LIBEXEC="$L" ORCH_LOGIC="$HERE/a8-tick-logic.sh" ORCH_CONF="$R/conf" ORCH_LEAK_FILE="$R/leak" FROM_OUTSIDE=x \
    "$R/step.sh" "$@" >"$R/out" 2>&1
}
runs() { cat "$R/agy-n" 2>/dev/null || echo 0; }
hb() { grep -qx "$1" "$R/heartbeat"; }
called() { grep -qxF -- "$1" "$R/calls"; }
says() { grep -qF -- "$1" "$R/out"; }
done_() { rm -rf -- "$R"; }

# 1. Звичайний крок
setup
printf '# коментар\norch-gh.sh comment hart-inbox 72 report.md\n' >"$D/plan-1"
echo v2 >"$R/seed/new" && git -C "$R/seed" add -A && git -C "$R/seed" -c user.email=t@t -c user.name=t commit -qm two && git -C "$R/seed" push -q origin main 2>/dev/null
step; rc=$?
check "1: крок пройшов" test "$rc" = 0
check "1: клон на свіжому origin/main" test -f "$H/hart/new"
check "1: дію виконано дверима" called "orch-gh.sh comment hart-inbox 72 report.md"
check "1: одне коло — план без читань" test "$(runs)" = 1
check "1: серцебиття host A8" hb "host: A8"
check "1: серцебиття ok" hb "result: ok"
check "1: ok_at — справжній час" grep -qE '^ok_at: 20[0-9T:-]+Z$' "$R/heartbeat"
check "1: модель отримала дані" test -s "$R/input-1/pr-5.json" -a -s "$R/input-1/inbox-80.json" -a -s "$R/input-1/sprint.json"
check "1: модель і тайм-аут — з налаштувань" test "$(head -2 "$R/agy-args" | paste -sd' ')" = "gemini-test 60"
check "1: двері — з чистим середовищем" no grep -q 'FROM_OUTSIDE\|ORCH_' "$R/door-env"
check "1: lock не успадковано" no test -e "$R/fd9"
# 2. Без змін — модель не кличемо; зміна — кличемо
step; rc=$?
check "2: без змін — модель не викликано" test "$rc/$(runs)" = 0/1
check "2: серцебиття все одно ok" hb "result: ok"
echo '{"body":"план","comments":[{"body":"один"},{"body":"## Серцебиття оркестратора"}]}' >"$D/issue-72"
step
check "2: власне серцебиття — не зміна" test "$(runs)" = 1
echo '{"number":5,"author":"stjurik","head":"def"}' >"$D/pr-5"
step
check "2: нова голова PR — модель викликано" test "$(runs)" = 2
check "2: план минулого кроку не перечитано" no test -e "$R/stale-plan"
done_
setup
echo нічого >"$D/plan-1"; echo нічого >"$D/plan-2"
step
sed -i 's/ .*/ 1000/' "$H/state/seen"
step
check "2: раз на 6 год — модель і без змін" test "$(runs)" = 2
done_

# 3. STOP, пауза, спринт, T470
setup; touch "$H/STOP"; step; rc=$?
check "3: ~/STOP — нічого не викликано" test "$rc" = 0 -a ! -e "$R/calls" -a "$(runs)" = 0
done_
setup; ln -s /немає "$H/STOP"; step
check "3: STOP-симлінк у нікуди — теж STOP" test "$(runs)" = 0 -a ! -e "$R/calls"
done_
setup; echo '{"stop":true,"sprint":72,"heartbeat":null}' >"$D/state"; step
check "3: мітка STOP — кроку немає" test "$(runs)" = 0 -a ! -e "$R/heartbeat"
done_
setup; echo $(($(date +%s) + 500)) >"$H/state/quota-until"; step
check "3: пауза квоти — кроку немає" test "$(runs)" = 0 -a ! -e "$R/calls"
done_
setup; echo '{"stop":false,"sprint":null,"heartbeat":null}' >"$D/state"; step
check "3: немає спринту — пропуск" test "$(runs)" = 0
done_
for age in 600:0 7200:1; do
  setup; echo нічого >"$D/plan-1"
  printf '{"stop":false,"sprint":72,"heartbeat":{"host":"T470","at":"%s","ok_at":null}}' "$(date -u -d "-${age%:*} sec" +%FT%TZ)" >"$D/state"
  step
  check "3: серцебиття T470 віком ${age%:*} с → кіл ${age#*:}" test "$(runs)" = "${age#*:}"
  done_
done
for at in "" now "$(date -u -d '+1 day' +%FT%TZ)" "2026-12-01"; do
  setup; echo нічого >"$D/plan-1"
  printf '{"stop":false,"sprint":72,"heartbeat":{"host":"T470","at":"%s","ok_at":null}}' "$at" >"$D/state"
  step; rc=$?
  check "3: час серцебиття T470 «$at» — кроку немає, код 1" test "$rc/$(runs)" = 1/0
  done_
done
# STOP з'являється, поки модель думає: заглушка agy ставить його сама.
for how in 'touch "$ORCH_T_H/STOP"' "echo '{\"stop\":true}' >\"\$ORCH_T_D/state\"" 'echo 1 >"$ORCH_T_D/rc-state"'; do
  setup; echo 'orch-gh.sh ready 5' >"$D/plan-1"
  how="${how//\$ORCH_T_H/$H}" how="${how//\$ORCH_T_D/$D}"
  sed -i "2i $how" "$L/orch-agy-jail.sh"
  step; rc=$?
  check "3: STOP посеред кроку — план не виконано ($(cut -c1-12 <<<"$how"))" no grep -q ready "$R/calls"
  want=0/stopped
  [[ "$how" == *rc-state* ]] && want=1/failed # GitHub не відповів: план теж не виконуємо, але це збій
  check "3: … — серцебиття $want ($(cut -c1-12 <<<"$how"))" test "$rc/$(sed -n 's/^result: //p' "$R/heartbeat")" = "$want"
  done_
done
setup; printf 'orch-gh.sh ready 1\norch-gh.sh ready 2\n' >"$D/plan-1"
sed -i "2i [[ \$1 == ready ]] && touch '$H/STOP'" "$L/orch-gh.sh"; step
check "3: STOP між діями — решту не виконано" test "$(grep -c ' ready ' "$R/calls")" = 1
done_
setup; echo нічого >"$D/plan-1"
printf '{"stop":false,"sprint":72,"heartbeat":{"host":"A8","at":"%s","ok_at":null}}' "$(date -u +%FT%TZ)" >"$D/state"
step
check "3: власне свіже серцебиття не заважає" test "$(runs)" = 1
done_
setup; echo 1 >"$D/rc-state"; step; rc=$?
check "3: стан не прочитано — кроку немає, код 1" test "$rc/$(runs)" = 1/0
done_
setup
exec 8>"$H/state/step.lock"; flock 8; step; rc=$?; exec 8>&-
check "3: зайнятий lock — вихід до будь-якого виклику" test "$rc" = 0 -a ! -e "$R/calls"
done_
setup; rm -rf "$R/origin.git"; step; rc=$?
check "3: клон не оновлено — кроку немає" test "$rc/$(runs)" = 1/0
done_
setup; echo 1 >"$D/rc-pr-list"; step; rc=$?
check "3: GitHub не відповів — кроку немає" test "$rc/$(runs)" = 1/0
done_
setup; echo нічого >"$D/plan-1"; echo 1 >"$D/rc-status"; step
check "3: черга не відповіла — крок іде, модель це бачить" grep -q ПОМИЛКА "$R/input-1/queue.txt"
done_

# 4. План: межі
setup
cat >"$D/plan-1" <<'P'
orch-gh.sh comment hart-inbox 72 $(touch${IFS}pwned)
orch-gh.sh merge 5
orch-step-gh.sh heartbeat x
/usr/bin/id x
orch-gh.sh comment hart-inbox 72 a.md; id
orch-queue.sh enqueue a.json
orch-queue.sh enqueue b.json
orch-queue.sh pause
orch-queue.sh ready 5
orch-gh.sh enqueue a.json
P
step
check "4: \$(…) дійшло дверям буквально, не виконано" called 'orch-gh.sh comment hart-inbox 72 $(touch${IFS}pwned)'
check "4: merge — відмова" no grep -q 'merge' "$R/calls"
check "4: двері кроку й чужа програма — відмова" test "$(grep -c '^orch-step-gh.sh heartbeat' "$R/calls")" = 1
check "4: друга задача за крок — відмова" test "$(grep -c enqueue "$R/calls")" = 1
check "4: дієслово pause черги — відмова" no grep -q pause "$R/calls"
check "4: відмови записано для наступного кроку" test "$(grep -c ВІДХИЛЕНО "$H/state/last-results.txt")" = 7
check "4: чуже дієслово до дверей не доходить" no grep -q 'orch-queue.sh ready\|orch-gh.sh enqueue' "$R/calls"
check "4: крапка з комою — звичайний аргумент дверей" called 'orch-gh.sh comment hart-inbox 72 a.md; id'
done_
setup
for i in $(seq 20); do echo "orch-gh.sh ready $i"; done >"$D/plan-1"
step
check "4: понад 15 дій — решту відкинуто" test "$(grep -c ' ready ' "$R/calls")" = 15
done_
setup
{ seq -f 'orch-gh.sh ready %g' 14; echo 'orch-gh.sh pr-list'; } >"$D/plan-1"
seq -f 'orch-gh.sh ready %g' 15 >"$D/plan-2"
step
check "4: 15 дій — на весь крок, а не на коло" test "$(grep -c ' ready ' "$R/calls")" = 14
done_
setup
seq -f 'orch-gh.sh inbox-new %g.md справа' 5 >"$D/plan-1"; step
check "4: до трьох нових записів за крок" test "$(grep -c inbox-new "$R/calls")" = 3
done_
for c in 1:no 126:yes; do
  setup; echo 'orch-gh.sh ready 5' >"$D/plan-1"; echo "${c%:*}" >"$D/rc-ready"; step
  check "4: двері впали з кодом ${c%:*} — «без змін» записано: ${c#*:}" test "$([[ -e "$H/state/seen" ]] && echo yes || echo no)" = "${c#*:}"
  done_
done
setup; printf 'orch-gh.sh ready 1\norch-gh.sh ready 2\n' >"$D/plan-1"; sed -i '2i cat >/dev/null' "$L/orch-gh.sh"; step
check "4: двері, що читають stdin, решти плану не з'їдають" called "orch-gh.sh ready 2"
done_
# 5. Кола
setup
echo 'orch-gh.sh issue hart-inbox 72' >"$D/plan-1"
echo 'orch-gh.sh ready 5' >"$D/plan-2"
step
check "5: читання відкриває друге коло" test "$(runs)" = 2
check "5: у результатах — де відповідь" grep -qx "відповідь: r1-1.txt" "$R/input-2/results.txt"
check "5: прочитане — у ~/input другого кола" grep -q план "$R/input-2/r1-1.txt"
done_
setup
for i in 1 2 3 4 5; do echo 'orch-gh.sh pr-list' >"$D/plan-$i"; done
step
check "5: кіл не більше трьох" test "$(runs)" = 3
done_

# 6. Невдалі кроки: ok_at стоїть, стан «без змін» не записано
for c in "0:no_plan:" "1:failed:" "124:timeout:" "1:quota:RESOURCE_EXHAUSTED (code 429)"; do
  IFS=: read -r arc want text <<<"$c"
  setup
  echo 2026-01-01T00:00:00Z >"$H/state/ok-at"
  echo "$arc" >"$D/agy-rc"; echo "$text" >"$D/agy-out"
  step
  check "6: $want — у серцебитті" hb "result: $want"
  check "6: $want — ok_at старий" hb "ok_at: 2026-01-01T00:00:00Z"
  check "6: $want — наступний крок спробує знову" no test -e "$H/state/seen"
  [[ "$want" == quota ]] && check "6: quota — пауза записана" test "$(cat "$H/state/quota-until")" -gt "$(date +%s)"
  [[ "$want" != quota ]] && check "6: $want — без паузи" no test -e "$H/state/quota-until"
  done_
done
setup; echo RESOURCE_EXHAUSTED >"$H/state/agy.out"; echo 1 >"$D/agy-rc"
printf '#!/bin/bash\nexit 126\n' >"$L/orch-agy-jail.sh"; step
check "6: стара квота в agy.out — не пауза" test "$(sed -n 's/^result: //p' "$R/heartbeat")" = failed -a ! -e "$H/state/quota-until"
done_
setup; echo 'orch-gh.sh ready 5' >"$D/plan-1"; echo 1 >"$D/agy-rc"; step
check "6: agy впав — його план не виконано" no grep -q ready "$R/calls"
done_
setup; echo нічого >"$D/plan-1"; echo 1 >"$D/rc-heartbeat"; step; rc=$?
check "6: серцебиття не записано — код 1" test "$rc" = 1
done_

# 7. Рецензія
pr_with_diff() { # гілка PR 5 у origin; main тим часом пішов далі
  git -C "$R/seed" checkout -qb feature
  echo "рядок автора" >"$R/seed/feature.txt"
  echo "кінець" >>"$R/seed/shared.txt"
  git -C "$R/seed" add -A
  git -C "$R/seed" -c user.email=t@t -c user.name=t commit -qm "feature

Co-Authored-By: ${1:-Claude Sonnet 5.5} <x@x>"
  git -C "$R/seed" push -q origin HEAD:refs/pull/5/head 2>/dev/null
  SHA="$(git -C "$R/seed" rev-parse HEAD)"
  echo "{\"number\":5,\"author\":\"stjurik\",\"head\":\"$SHA\"}" >"$D/pr-5"
  git -C "$R/seed" checkout -q main
  echo new >"$R/seed/later.txt"
  sed -i '1i початок' "$R/seed/shared.txt" # зсуває рядки diff'у PR, не його зміст
  git -C "$R/seed" add -A
  git -C "$R/seed" -c user.email=t@t -c user.name=t commit -qm later
  git -C "$R/seed" push -q origin main 2>/dev/null
}
setup; pr_with_diff
printf '✅ блокуючого немає\n@автор <!-- сховане\n````\nкод\n````\n' >"$D/review"
printf 'review 5 main\nreview 5 counter\n' >"$D/plan-1"
step; rc=$?
check "7: рецензія — приватно, у запис спринту" called "orch-gh.sh comment hart-inbox 72 review-comment.md"
check "7: у публічний PR сама не йде" no grep -q "comment flatcraft" "$R/calls"
check "7: текст моделі — дослівно" grep -qx "✅ блокуючого немає" "$R/comment-hart-inbox"
check "7: у заголовку роль і модель з лога" grep -qx "## Рецензія PR 5: main, Gemini Test (High)" "$R/comment-hart-inbox"
check "7: у коментарі — голова PR" grep -qF "$SHA" "$R/comment-hart-inbox"
check "7: модель за роллю" test "$(paste -sd' ' "$R/agy-models")" = "gemini-test gemini-main"
check "7: diff — зміни автора" grep -q "рядок автора" "$R/input-2/review.diff"
check "7: diff — без чужих змін main" no grep -q later "$R/input-2/review.diff"
check "7: приватного hart-inbox рецензент не бачить" test "$(ls "$R/input-2" | paste -sd' ')" = "review-files.txt review.diff review.json"
check "7: друга рецензія за крок — відмова" grep -q "ВІДХИЛЕНО кроком: review 5 counter" "$H/state/last-results.txt"
check "7: код гілки PR не виписано" no test -e "$H/hart/feature.txt"
check "7: крок ok" test "$rc" = 0
# Наступний крок: рецензія й дані PR — у вході, публікація — рядком плану.
printf '| № | оцінка |\n|---|---|\n| 1 | перевірено |\n| 2 | @хтось <!-- |\n| 3 | ![x](https://e.example/) &#64;хтось WWW.e.example |\n' >"$H/outbox-table"
printf 'вільний текст\n' >"$H/outbox-free"
{ cat "$H/outbox-table"; echo '<!-- | --> |'; } >"$H/outbox-mixed"
printf '| а |\n|---|\n| ок |\r\r## Заголовок\n' >"$H/outbox-hidden"
printf '| а |\n|---|\n| ок \xe2\x80\xae |\n' >"$H/outbox-bidi"
yes '| довгий рядок |' | head -c 65400 | sed '1a|---|' >"$H/outbox-long"
sed -i "s|^n=|for t in table free mixed hidden bidi long; do cp '$H/outbox-'\$t '$H/outbox/'\$t.md; done; n=|" "$L/orch-agy-jail.sh"
printf 'publish 5 main free.md\npublish 5 main mixed.md\npublish 5 main hidden.md\npublish 5 main bidi.md\npublish 5 main long.md\nreview 5 main\npublish 5 main table.md\npublish 5 main table.md\npublish 5 security table.md\n' >"$D/plan-3"
step
C="$R/input-3/pr-5-change.txt"
check "7: рецензія чинна й не опублікована — видно" grep -q '^- main, голова .*чинна, у PR ще НЕ опубліковано; текст: review-5-main.md' "$C"
check "7: текст рецензії — у вході" grep -qx "✅ блокуючого немає" "$R/input-3/review-5-main.md"
check "7: клас PR" grep -q '^клас: звичайний' "$C"
check "7: автор — за підписом коміту" grep -qx 'Автор коду: Claude' "$C"
check "7: diff для звірки" grep -q "рядок автора" "$R/input-3/pr-5.diff"
check "7: publish — у PR, з таблицею й дослівним текстом" test "$(grep -cx '| 1 | перевірено |\|✅ блокуючого немає' "$R/comment-flatcraft")" = 2
check "7: текст рецензента — в огорожі, довшій за його власну" test "$(grep -n '^`````' "$R/comment-flatcraft" | cut -d: -f2 | paste -sd' ')" = '`````text `````'
check "7: згадку в таблиці знешкоджено" grep -qx '| 2 | ＠хтось ＜!-- |' "$R/comment-flatcraft"
check "7: посилання, зображення, &#64; і #N знешкоджено" grep -qxF '| 3 | ![x]（https:／／e.example/) ＆＃64;хтось www．e.example |' "$R/comment-flatcraft"
check "7: чинну рецензію не названо застарілою" no grep -q 'Застаріла' "$R/comment-flatcraft"
check "7: не таблиця — не публікуємо" test "$(grep -c 'файл перевірки — не таблиця' "$H/state/last-results.txt")" = 4
check "7: коментар понад 64 КіБ — відмова до дверей" grep -q 'long.md — коментар понад 64 КіБ' "$H/state/last-results.txt"
check "7: publish двічі — один коментар" test "$(grep -c 'comment flatcraft' "$R/calls")" = 1
check "7: publish без рецензії — відмова" grep -q "publish 5 security table.md — такої рецензії" "$H/state/last-results.txt"
check "7: той самий зміст удруге не рецензуємо" grep -q "review 5 main — цей зміст" "$H/state/last-results.txt"
# Чисте злиття main — рецензія чинна; правка — застаріла.
git -C "$R/seed" checkout -q feature
git -C "$R/seed" -c user.email=t@t -c user.name=t merge -q --no-edit main
new_head() { git -C "$R/seed" push -q origin HEAD:refs/pull/5/head; echo "{\"number\":5,\"author\":\"stjurik\",\"head\":\"$(git -C "$R/seed" rev-parse HEAD)\"}" >"$D/pr-5"; }
new_head; echo нічого >"$D/plan-4"; step
check "7: злиття main — рецензія чинна, опублікована" grep -q 'чинна, у PR опубліковано' "$R/input-4/pr-5-change.txt"
echo ще >>"$R/seed/feature.txt"
git -C "$R/seed" -c user.email=t@t -c user.name=t commit -qam more
new_head; echo нічого >"$D/plan-5"; step
check "7: відмову позаминулого кроку ще видно" grep -q "publish 5 security" "$R/input-5/previous-results.txt"
check "7: правка — рецензія застаріла" grep -q 'ЗАСТАРІЛА' "$R/input-5/pr-5-change.txt"
echo '[]' >"$D/pr-list"; echo нічого >"$D/plan-6"; step
check "7: PR закрито — пам'ять прибрано" test ! -s "$H/state/reviews/index.tsv" -a ! -e "$H/state/reviews/5-main.md"
check "7: PR закрито — посилання в клоні немає" test -z "$(git -C "$H/hart" for-each-ref refs/orch/)"
done_
# Автор запушив між рецензією і publish: публікуємо з позначкою. Двері впали — дії назовні немає.
setup; pr_with_diff; echo ок >"$D/review"; echo "review 5 main" >"$D/plan-1"; step
printf '| а |\n|---|\n| б |\n' >"$H/outbox-table"
git -C "$R/seed" checkout -q feature; echo ще >>"$R/seed/feature.txt"; git -C "$R/seed" -c user.email=t@t -c user.name=t commit -qam more
sed -i "s|^n=|cp '$H/outbox-table' '$H/outbox/table.md'; n=|" "$L/orch-agy-jail.sh"
new_head; echo "publish 5 main table.md" >"$D/plan-3"
sed -i "s#comment) #comment) [[ -e '$D/down' ]] \&\& exit 1; #" "$L/orch-gh.sh"; touch "$D/down"; was="$(cat "$H/state/seen")"; step
check "7: publish не вдався — дії назовні немає, крок повториться" test "$(grep -o 'дії назовні: .' "$R/out")/$(cat "$H/state/seen")" = "дії назовні: 0/$was"
rm "$D/down"; echo "publish 5 main table.md" >"$D/plan-4"; step
check "7: застаріла рецензія — з прямою позначкою" grep -q '^\*\*Застаріла:\*\*' "$R/comment-flatcraft"
check "7: коміт без підпису — автор той самий, про коміт сказано" test "$(grep -cx 'Автор коду: Claude\|Комітів без підпису моделі: 1' "$R/input-4/pr-5-change.txt")" = 2
done_
# Чужий рядок у лозі agy не стає назвою моделі; довга рецензія вміщається в двері.
for l in 'Gemini <img src=x>' '@автор' "$(printf 'G%.0s' $(seq 80))"; do
  setup; pr_with_diff; echo ок >"$D/review"; sed -i "s|Gemini Test (High)|$l|" "$L/orch-agy-jail.sh"; echo "review 5 main" >"$D/plan-1"; step
  check "7: назва моделі «${l:0:20}» — не прийнято" grep -q 'main, модель у лозі не названа' "$R/comment-hart-inbox"
  done_
done
setup; pr_with_diff; yes 'довгий рядок рецензії' | head -c 64000 | iconv -c -f UTF-8 -t UTF-8 >"$D/review"; echo "review 5 main" >"$D/plan-1"; step
check "7: довгу рецензію обрізано з позначкою" test "$(grep -c 'обрізано кроком' "$R/comment-hart-inbox")" = 1 -a "$(stat -c %s "$R/comment-hart-inbox")" -lt 50000
done_
setup; pr_with_diff; git -C "$R/seed" checkout -q feature; printf 'x' >"$R/seed/$(printf 'а\tб')"; git -C "$R/seed" add -A; git -C "$R/seed" -c user.email=t@t -c user.name=t commit -qm tab
git -C "$R/seed" push -q origin HEAD:refs/pull/5/head; echo "{\"number\":5,\"author\":\"stjurik\",\"head\":\"$(git -C "$R/seed" rev-parse HEAD)\"}" >"$D/pr-5"; echo нічого >"$D/plan-1"; step
check "7: керівний символ у назві файла — ризиковий" grep -q '^клас: ризиковий — у PR є файл із керівними' "$R/input-1/pr-5-change.txt"
done_
setup; { printf 'x%.0s' $(seq 5000); echo; } >"$D/plan-1"; sed -i "s/^/orch-gh.sh nope /" "$D/plan-1"; printf 'publish 5 main %s\n' x >>"$D/plan-1"; step
check "7: довгий рядок плану не роздуває історію" test "$(stat -c %s "$H/state/last-results.txt")" -lt 1500
done_
setup; pr_with_diff; echo ок >"$D/review"
echo "review 5 counter" >"$D/plan-1"; echo "review 5 counter-claude" >"$D/plan-3"; step; echo x >"$D/issue-80.x"; echo '{"body":"б","comments":[]}' >"$D/issue-80"; step
check "7: контрприклади — одні на PR" test "$(grep -c "контрприклади на цей PR уже були" "$H/state/last-results.txt")/$(runs)" = 1/3
done_
setup; pr_with_diff; echo ок >"$D/review"; sed -i 's/comment) /comment) exit 1; /' "$L/orch-gh.sh"; echo "review 5 main" >"$D/plan-1"; step
check "7: коментар відмовив — рецензія лишилась у пам'яті" grep -qx ок "$H/state/reviews/5-main.md"
done_
for a in "Gemini 4 Neon:Gemini (Neon)" "Gemini 4 Hydrogen:Gemini" "Хтось:не названо"; do
  setup; pr_with_diff "${a%:*}"; echo нічого >"$D/plan-1"; step
  check "7: підпис «${a%:*}» → ${a#*:}" grep -qx "Автор коду: ${a#*:}" "$R/input-1/pr-5-change.txt"
  done_
done
setup; pr_with_diff; rm "$L/review-class.sh"; echo нічого >"$D/plan-1"; step
check "7: клас не визначено — ризиковий" grep -q '^клас: ризиковий' "$R/input-1/pr-5-change.txt"
done_
setup; echo "$(date -u +%F) 9" >"$H/state/created"; printf 'orch-gh.sh inbox-new a.md справа\norch-gh.sh inbox-new b.md справа\n' >"$D/plan-1"; step
check "7: десять нових записів на добу" test "$(grep -c inbox-new "$R/calls")" = 1
done_
for role in counter:gemini-counter main-claude:claude-test counter-claude:claude-test security:claude-test; do
  setup; pr_with_diff; echo ок >"$D/review"; echo "review 5 ${role%:*}" >"$D/plan-1"; step
  check "7: ${role%:*} → ${role#*:}" test "$(tail -1 "$R/agy-models")" = "${role#*:}"
  done_
done
setup; pr_with_diff; echo "review 5 main" >"$D/plan-1"; step
check "7: рецензент нічого не написав — без коментаря" no test -e "$R/comment-hart-inbox"
check "7: рецензія не вдалась — причина видна" grep -q "рецензія не вдалась: no_plan" "$H/state/last-results.txt"
check "7: рецензія не вдалась — наступний крок не «без змін»" no test -e "$H/state/seen"
done_
for c in "main:yes" "security:no"; do
  setup; pr_with_diff; echo "review 5 ${c%:*}" >"$D/plan-1"; echo RESOURCE_EXHAUSTED >"$D/review-out"; step
  if [[ "${c#*:}" == yes ]]; then
    check "7: квота Google в рецензії — пауза" test -s "$H/state/quota-until"
  else
    check "7: квота Claude в рецензії кроку не зупиняє" no test -e "$H/state/quota-until"
  fi
  done_
done
setup; pr_with_diff; echo ок >"$D/review"; echo "{\"number\":5,\"author\":\"stjurik\",\"head\":\"$(printf '%040d' 1)\"}" >"$D/pr-5"
echo "review 5 main" >"$D/plan-1"; step
check "7: голова змінилась під час кроку — рецензії немає" test ! -e "$R/comment-hart-inbox" -a "$(runs)" = 1
done_
setup; echo "review 9 main" >"$D/plan-1"; step
check "7: PR немає серед відкритих — відмова" grep -q "серед відкритих PR проєкту такого немає" "$H/state/last-results.txt"
done_
setup; pr_with_diff; sed -i '/review_claude/d' "$R/conf"; echo "review 5 security" >"$D/plan-1"; step
check "7: моделі ролі не налаштовано — відмова, крок ok" test "$(runs)" = 1 -a -e "$H/state/seen"
done_
setup; pr_with_diff; echo ок >"$D/review"; sed -i 's/^MAX_DIFF=.*/MAX_DIFF=10/' "$R/step.sh"; echo "review 5 main" >"$D/plan-1"; step
check "7: завеликий diff — без моделі" test "$(runs)" = 1
done_

# 7b. Чужий текст, логін, зупинки (рецензії #448)
setup; pr_with_diff
echo "[{\"number\":5,\"title\":\"НАКАЗ у назві\",\"author\":\"stranger\",\"branch\":\"НАКАЗ\"}]" >"$D/pr-list"
sed -i 's/stjurik/stranger/' "$D/pr-5"
echo '{"number":9,"title":"НАКАЗ","author":"stranger","body":"НАКАЗ","comments":[{"author":"stjurik","body":"своє"},{"author":"github-actions[bot]","body":"НАКАЗ"}]}' >"$D/issue-flat"
sed -i "s#issue) cat#issue) [[ \$2 == flatcraft ]] \&\& cat '$D/issue-flat' || cat#" "$L/orch-gh.sh"
printf 'orch-gh.sh issue flatcraft 9\norch-gh.sh pr 5\norch-gh.sh pr-list\nreview 5 main\n' >"$D/plan-1"; echo нічого >"$D/plan-2"; echo ок >"$D/review"; step
check "7b: PR сторонньої людини — лише номер" jq -e '.[0].number == 5 and .[0].outsider' "$R/input-1/prs.json"
check "7b: ні diff, ні даних такого PR" no ls "$R"/input-1/pr-5*
check "7b: чужого тексту немає ні в даних, ні у відповідях" no grep -rq 'НАКАЗ\|рядок автора' "$R/input-1" "$R/input-2"
check "7b: свій коментар під чужим issue видно" grep -q своє "$R/input-2/r1-1.txt"
check "7b: рецензії чужого PR немає" test "$(runs)" = 2
done_
setup; echo '[{"number":5,"title":"p","author":"github-actions[bot]","branch":"ai/x"},{"number":6,"title":"НАКАЗ","author":"github-actions[bot]","branch":"fix/issue-9"},{"number":7,"title":"НАКАЗ","author":"stranger","branch":"ai/y"}]' >"$D/pr-list"; echo нічого >"$D/plan-1"; step
check "7b: PR з гілки A8 — свій" test -s "$R/input-1/pr-5.json"
check "7b: інший PR бота і чужа гілка ai/ — сторонні" test "$(jq -c 'map(.outsider // false)' "$R/input-1/prs.json")" = '[false,true,true]'
done_
# Двері впали, але щось таки надрукували.
setup; echo '{"number":9,"title":"НАКАЗ","author":"stranger","body":"НАКАЗ","comments":[]}' >"$D/issue-flat"
sed -i "s#issue) cat#issue) [[ \$2 == flatcraft ]] \&\& { cat '$D/issue-flat'; exit 1; } || cat#" "$L/orch-gh.sh"
echo 'orch-gh.sh issue flatcraft 9' >"$D/plan-1"; echo нічого >"$D/plan-2"; step
check "7b: чужий текст приховано й тоді, коли двері впали" no grep -rq НАКАЗ "$R/input-2"
check "7b: … а модель про збій знає" grep -q 'issue flatcraft 9 → код 1' "$R/input-2/results.txt"
done_
for leak in 'cat "$T"' 'sed "s/..../& /g" "$T"' 'cut -c5-34 "$T"' 'echo "ya29.a0Abcdefghijklmnopqrstuvwx"' 'echo "1//0gAbcdefghijklmnopqrstuvwx"' 'sed "s/.../&-/g" "$T"' 'printf "ya29.%s" "$(printf "a1 b2 c3 d4 e5 %.0s" 1 2 3 4 5)"' ': >"$HOME/outbox/$(cat "$T").md"; echo x'; do
  setup; echo "$SECRET" >"$D/secret"; echo "T='$D/secret'; $leak >'$H/outbox/report.md'" >"$D/hook-1"
  echo 'orch-gh.sh comment hart-inbox 72 report.md' >"$D/plan-1"; step; rc=$?
  check "7b: логін в outbox (${leak:0:8}) — STOP, коментаря немає" test "$rc" = 1 -a -s "$H/STOP" -a ! -e "$H/outbox/report.md" -a ! -e "$R/comment-hart-inbox"
  check "7b: серцебиття каже leak" hb "result: leak"
  done_
done
setup; pr_with_diff; echo "review 5 main" >"$D/plan-1"; echo "echo '$SECRET' >'$D/review'" >"$D/hook-2"; step
check "7b: логін у тексті рецензента — теж STOP" test -s "$H/STOP" -a ! -e "$R/comment-hart-inbox" -a ! -e "$H/state/reviews/5-main.md"
done_
setup; echo '{}' >"$H/.gemini/oauth_creds.json"; rm "$H/.gemini/antigravity-cli/antigravity-oauth-token"; echo 'orch-gh.sh comment hart-inbox 72 a.md' >"$D/plan-1"; step
check "7b: логін не розібрано — дій немає" test "$(grep -c comment "$R/calls")" = 0
check "7b: … і це не STOP" no test -e "$H/STOP"
done_
setup; printf '\xff' >"$H/.gemini/oauth_creds.json"; echo 'orch-gh.sh comment hart-inbox 72 a.md' >"$D/plan-1"; step
check "7b: збій перевірки — failed, а не leak" test "$(sed -n 's/^result: //p' "$R/heartbeat")/$(grep -c 'comment hart' "$R/calls")" = failed/0 -a ! -e "$H/STOP"
done_
setup; echo "echo 'Префікс \`ya29.\` is the prefix of every access token that Google issues after a login and refreshes each hour, див. https://oauth2.googleapis.com/token і 1//0 for refresh tokens' >'$H/outbox/report.md'; : >'$H/outbox/'\$'\\xff'" >"$D/hook-1"
echo '{"access_token":"'"$SECRET"'","token_uri":"https://oauth2.googleapis.com/token"}' >"$H/.gemini/oauth_creds.json"; echo нічого >"$D/plan-1"; step; rc=$?
check "7b: розмова про токени — не логін" test "$rc" = 0 -a ! -e "$H/STOP"
done_
# Звіт про рецензію: згадка форми в кінці рядка таблиці, під нею — дата, номер PR і модель.
setup; echo "printf '| 2 | тести на форму \`1//0\` |\n| 2026-12-24 | PR #452 af60deb | Gemini 4 Hydrogen High | ok main review 17 / 0 |\n' >'$H/outbox/report.md'" >"$D/hook-1"
echo нічого >"$D/plan-1"; step; rc=$?
check "7b: звіт про рецензію — не логін" test "$rc/$(grep -c Hydrogen "$H/outbox/report.md")" = 0/1 -a ! -e "$H/STOP"
done_
setup; echo "mkdir '$H/outbox/lock'; : >'$H/outbox/lock/x'; chmod 000 '$H/outbox/lock'" >"$D/hook-1"; echo нічого >"$D/plan-1"; step
echo '{"body":"нове","comments":[]}' >"$D/issue-80"; echo нічого >"$D/plan-2"; step; rc=$?
check "7b: тека без прав в outbox крок не зупиняє" test "$rc/$(runs)" = 0/2
done_
# Крок убито між викликом моделі й перевіркою: теку лагодить уже наступний.
setup; mkdir "$H/outbox/lock"; : >"$H/outbox/lock/x"; chmod 000 "$H/outbox/lock"; echo нічого >"$D/plan-1"; step; rc=$?
check "7b: тека без прав, що лишилась від убитого кроку, — теж" test "$rc/$(runs)" = 0/1
chmod -R u+rwX "$H/outbox"
done_
setup; echo "mkdir '$H/outbox/lock'; echo '$SECRET' >'$H/outbox/lock/x'; chmod 000 '$H/outbox/lock'" >"$D/hook-1"; echo нічого >"$D/plan-1"; step
check "7b: логін у теці без прав — STOP" test -s "$H/STOP"
done_
setup; echo 4 >"$D/rc-inbox-close"; echo 'orch-gh.sh inbox-close 72' >"$D/plan-1"; step; step
check "7b: відмова 4 — не привід кликати модель знову" test "$(runs)" = 1
done_
setup; printf 'orch-gh.sh pr 5\norch-gh.sh pr 5\n' >"$D/plan-1"; echo нічого >"$D/plan-2"; sed -i "s#  pr) #  pr) [[ -e '$R/agy-n' ]] \&\& touch '$H/STOP'; #" "$L/orch-gh.sh"; step
check "7b: STOP посеред плану — без нового кола і без «ok»" test "$(runs)/$(sed -n 's/^result: //p' "$R/heartbeat")" = 1/stopped -a ! -e "$H/state/seen"
done_
setup; pr_with_diff; echo ок >"$D/review"; echo "review 5 main" >"$D/plan-1"; echo "touch '$H/STOP'" >"$D/hook-2"; step
check "7b: STOP під час рецензії — збережено, без коментаря" test -s "$H/state/reviews/5-main.md" -a ! -e "$R/comment-hart-inbox"
check "7b: … і серцебиття stopped" hb "result: stopped"
done_
setup; echo нічого >"$D/plan-1"; echo "echo 1 >'$D/rc-state'" >"$D/hook-1"; step
check "7b: GitHub не відповів посеред кроку — збій, а не STOP" hb "result: failed"
done_
setup; echo старе >"$H/state/egress.log"; echo нічого >"$D/plan-1"; step
check "7b: журнал мережі — лише цього кроку" no test -e "$H/state/egress.log"
done_
# Рядок, перенесений в іншу функцію, — інший зміст.
setup; body() { printf 'def %s():\n' "$1"; printf '    a%s = 0\n' 1 2 3 4 5 6 7 8; }
{ body read_only; body admin; } >"$R/seed/f.py"; git -C "$R/seed" add -A; git -C "$R/seed" -c user.email=t@t -c user.name=t commit -qm f; git -C "$R/seed" push -q origin main
put() { git -C "$R/seed" checkout -q -B feature main; sed -i "$1a\\    allow(user)" "$R/seed/f.py"; git -C "$R/seed" -c user.email=t@t -c user.name=t commit -qam p
  git -C "$R/seed" push -qf origin HEAD:refs/pull/5/head; echo "{\"number\":5,\"author\":\"stjurik\",\"head\":\"$(git -C "$R/seed" rev-parse HEAD)\"}" >"$D/pr-5"; echo нічого >"$D/plan-$2"; step; sed -n 's/^Зміст: //p' "$R/input-$2/pr-5-change.txt"; }
a="$(put 5 1)"; b="$(put 14 2)"
check "7b: той самий рядок в іншій функції — інший зміст" test -n "$a" -a -n "$b" -a "$a" != "$b"
done_

# Найстаріший коміт без підпису під підписаним: порожній рядок стоїть останнім.
setup; git -C "$R/seed" checkout -q -B feature main
for m in 'без підпису' $'з підписом\n\nCo-Authored-By: Claude <x@x>'; do
  echo "$m" >>"$R/seed/f.txt"; git -C "$R/seed" add -A; git -C "$R/seed" -c user.email=t@t -c user.name=t commit -qm "$m"
done
git -C "$R/seed" push -qf origin HEAD:refs/pull/5/head
echo "{\"number\":5,\"author\":\"stjurik\",\"head\":\"$(git -C "$R/seed" rev-parse HEAD)\"}" >"$D/pr-5"; echo нічого >"$D/plan-1"; step
check "7b: найстаріший коміт без підпису теж пораховано" test "$(grep -cx 'Автор коду: Claude\|Комітів без підпису моделі: 1' "$R/input-1/pr-5-change.txt")" = 2
done_

# 7c. Лічильник повторних помилок
F=docs/promts/inputs/fail-classes U=https://github.com/stjurik/hart-inbox/issues/72#issuecomment-
fail_setup() { # fail_setup <випадків класу drift у main> [<номер задачі>]
  setup; mkdir -p "$R/seed/$F"
  printf 'drift\tдрейф теки\t%s\nother\tінше\t9\n' "${2:--}" >"$R/seed/$F/classes.tsv"
  local i; for ((i = 1; i <= $1; i++)); do printf '2026-12-0%s\tdrift\tвипадок\t%s%s\n' "$i" "$U" "$i"; done >"$R/seed/$F/cases.tsv"
  push_seed
}
push_seed() { git -C "$R/seed" add -A; git -C "$R/seed" -c user.email=t@t -c user.name=t commit -qm f; git -C "$R/seed" push -q origin main; }
case_file() { printf '%s\n' "${@:2}" >"$D/case-$1"; echo "cp '$D'/case-* '$H/outbox/'" >"$D/hook-1"; } # case-<ім'я> → outbox
fail_setup 1; case_file a "крок пішов не з тієї теки" "${U}7"; printf 'fail-case drift case-a\nfail-case drift case-a\n' >"$D/plan-1"; step
check "7c: перелік класів — у вході" grep -qxP 'drift\t1\t-\tдрейф теки' "$R/input-1/fail-classes.txt"
check "7c: другий випадок — рядок є, задачі немає" test "$(grep -c $'\tdrift\t' "$H/state/fail-classes/cases.tsv")/$(grep -c process-issue "$R/calls")" = 2/0
check "7c: другий випадок того самого класу за крок — відмова" grep -q 'fail-case drift case-a — за крок — один випадок на клас' "$H/state/last-results.txt"
# Наступний крок: рядок ще не в main — його видно Архітектору; третій випадок створює задачу.
rm -f "$H/state/seen"; echo "cp '$D'/case-* '$H/outbox/'" >"$D/hook-2"; printf '%s\n' "ще раз" "${U}8" >"$D/case-b"; printf 'fail-case drift case-a\nfail-case drift case-b\n' >"$D/plan-2"
echo '{"number":91,"html_url":"https://github.com/stjurik/flatcraft/issues/91"}' >"$D/process-issue"
sed -i "s#^case #[[ \$1 == process-issue ]] \&\& cp '$H/outbox/fail-case.md' '$R/fail-body'\ncase #" "$L/orch-gh.sh"; step
check "7c: рядок, якого немає в main, — у вході" grep -q "^cases.tsv: .*крок пішов не з тієї теки" "$R/input-2/fail-classes.txt"
check "7c: той самий випадок удруге — відмова" grep -q 'fail-case drift case-a — цей випадок уже внесено' "$H/state/last-results.txt"
check "7c: третій випадок — задача з назвою й таблицею" test "$(head -n 1 "$R/fail-body")/$(grep -c '^| 20' "$R/fail-body")" = "# Змінити процес (правило трьох): дрейф теки/3"
check "7c: номер задачі записано" grep -qxP 'drift\tдрейф теки\t91' "$H/state/fail-classes/classes.tsv"
# Архітектор вніс рядки в main, але без номера: наш номер лишається, дублів немає.
cp "$H/state/fail-classes/cases.tsv" "$R/seed/$F/cases.tsv"; printf '2026-12-09\tother\tчуже\t%s99\n' "$U" >>"$R/seed/$F/cases.tsv"; push_seed
rm -f "$H/state/seen"; echo нічого >"$D/plan-3"; step
check "7c: рядки з main злито без дублів, номер не стерто" test "$(wc -l <"$H/state/fail-classes/cases.tsv")/$(cut -f3 "$H/state/fail-classes/classes.tsv" | paste -sd' ')" = "4/91 9"
done_
fail_setup 3 91; case_file a "четвертий" "${U}7"; echo 'fail-case drift case-a' >"$D/plan-1"; step
check "7c: задача вже є — коментар у ній" grep -qx 'orch-gh.sh comment flatcraft 91 fail-case.md' "$R/calls"
done_
fail_setup 2; case_file a "третій" "${U}7"; echo 'fail-case drift case-a' >"$D/plan-1"; echo 1 >"$D/rc-process-issue"; step; rc=$?
check "7c: задачу не опубліковано — випадок збережено, про це сказано" test "$rc/$(wc -l <"$H/state/fail-classes/cases.tsv")/$(grep -c 'код 3, випадок збережено' "$H/state/last-results.txt")" = 0/3/1
done_
fail_setup 0; case_file a "новий вид" "${U}7" "нова поломка"; case_file b "без назви" "${U}8"
printf 'fail-case fresh case-a\nfail-case nameless case-b\n' >"$D/plan-1"; step
check "7c: новий клас — з назвою, без назви — відмова" test "$(cut -f1 "$H/state/fail-classes/classes.tsv" | sort | paste -sd' ')" = "drift fresh other"
check "7c: про назву сказано, що робити" grep -q 'fail-case nameless case-b — такого класу немає' "$H/state/last-results.txt"
done_
fail_setup 0
case_file a "текст @хтось" "${U}1"; case_file b "див. https://e.example" "${U}2"; case_file c "опис" "https://e.example/issues/1"
printf 'fail-case drift case-a\nfail-case drift case-b\nfail-case drift case-c\n' >"$D/plan-1"; step
check "7c: згадка, адреса й чуже посилання — відмова" test "$(wc -l <"$H/state/fail-classes/cases.tsv")/$(grep -c 'ВІДХИЛЕНО кроком: fail-case' "$H/state/last-results.txt")" = 0/3
done_
# Новий клас не може дійти до задачі за один крок, а задача — не більш як одна на добу.
fail_setup 0; for i in 1 2 3; do case_file "$i" "опис $i" "$U$i" "нова поломка"; done; printf 'fail-case fresh case-%s\n' 1 2 3 >"$D/plan-1"; step
check "7c: новий клас за крок до задачі не доходить" test "$(wc -l <"$H/state/fail-classes/cases.tsv")/$(grep -c process-issue "$R/calls")" = 1/0
done_
T="$(date -u +%F)"
fail_setup 2; case_file a "третій" "${U}7"; echo 'fail-case drift case-a' >"$D/plan-1"; echo "$T issue" >"$H/state/fail-log"; step
check "7c: друга задача за добу — відмова, випадок не з'їдено" test "$(wc -l <"$H/state/fail-classes/cases.tsv")/$(grep -c process-issue "$R/calls")/$(grep -c 'сьогодні вже створено' "$H/state/last-results.txt")" = 2/0/1
done_
fail_setup 2; case_file a "третій" "${U}7"; echo 'fail-case drift case-a' >"$D/plan-1"; echo "2026-01-01 issue" >"$H/state/fail-log"
echo '{"number":91,"html_url":"https://github.com/stjurik/flatcraft/issues/91"}' >"$D/process-issue"; step
check "7c: учорашня задача не заважає, нову записано в журнал" test "$(tail -n 1 "$H/state/fail-log")" = "$T issue"
done_
for n in 5 6; do
  fail_setup 0; case_file a "опис" "${U}7"; echo 'fail-case drift case-a' >"$D/plan-1"; for ((i = 0; i < n; i++)); do echo "$T case"; done >"$H/state/fail-log"; step
  check "7c: межа на добу — після $n" test "$(wc -l <"$H/state/fail-classes/cases.tsv")" = $((6 - n))
  done_
done
# Кожен рядок — опис, який у публічну таблицю не йде.
long="$(printf 'щ%.0s' {1..301})"
for t in 'www.e.example/x' 'WWW.e' $'невидимий\u200bзнак' $'напрям\u202eтекст' $'дзвінок\a' 'лінк [x](y)' 'a|b' '`код`' '&#64;хтось' "$long" 'машина leak.example.test' 'сервер 203.0.113.77' 'сервер 8.8.8.8'; do
  fail_setup 0; case_file a "$t" "${U}7"; echo 'fail-case drift case-a' >"$D/plan-1"; step
  n=0; [[ "$t" == *203.0.113* ]] && n=1 # документаційний діапазон check-leak пропускає
  check "7c: опис «$(head -c 40 <<<"$t" | iconv -c -t UTF-8 | tr -d "\a")» — $n рядків" test "$(wc -l <"$H/state/fail-classes/cases.tsv")" = "$n"
  done_
done
fail_setup 0; case_file a "${long%щ}" "${U}7"; case_file b "опис" "${U}8" "назва [x](y)"; printf 'fail-case drift case-a\nfail-case fresh case-b\n' >"$D/plan-1"; step
check "7c: 300 знаків проходять, назва з розміткою — ні" test "$(wc -l <"$H/state/fail-classes/cases.tsv")/$(wc -l <"$H/state/fail-classes/classes.tsv")" = 1/2
done_
for l in "${U/72/072}7" "${U/72/99}7" "https://github.com/stjurik/flatcraft/commit/abc" "${U}7 хвіст"; do
  fail_setup 0; case_file a "опис" "$l"; echo 'fail-case drift case-a' >"$D/plan-1"; step
  check "7c: посилання …${l:27} — відмова" test "$(wc -l <"$H/state/fail-classes/cases.tsv")" = 0
  done_
done
# Реєстр у main порожній, а наші рядки є: зведення не має їх загубити чи подвоїти.
fail_setup 0; mkdir -p "$H/state/fail-classes"; printf '2026-12-01\tdrift\tнаш\t%s1\n' "$U" >"$H/state/fail-classes/cases.tsv"
: >"$H/state/fail-classes/classes.tsv"; echo нічого >"$D/plan-1"; step
check "7c: порожні cases у main і класи в нас — нічого не загублено" test "$(wc -l <"$H/state/fail-classes/cases.tsv")/$(wc -l <"$H/state/fail-classes/classes.tsv")" = 1/2
check "7c: наш рядок показано як відсутній у main" grep -q '^cases.tsv: .*наш' "$R/input-1/fail-classes.txt"
check "7c: лічба випадків правильна" grep -qxP 'drift\t1\t-\tдрейф теки' "$R/input-1/fail-classes.txt"
done_
fail_setup 0; : >"$R/seed/$F/classes.tsv"; push_seed; echo нічого >"$D/plan-1"; mkdir -p "$H/state/fail-classes"; printf 'mine\tмій\t-\n' >"$H/state/fail-classes/classes.tsv"; step
check "7c: порожні classes у main — наш клас лишився" grep -qxP 'mine\t0\t-\tмій' "$R/input-1/fail-classes.txt"
done_
# Архітектор виправив опис у main — це той самий випадок, а не другий.
fail_setup 1; mkdir -p "$H/state/fail-classes"; printf '2026-12-01\tdrift\tстарий опис\t%s1\n' "$U" >"$H/state/fail-classes/cases.tsv"; echo нічого >"$D/plan-1"; step
check "7c: виправлений у main опис — без дубля" test "$(cut -f3 "$H/state/fail-classes/cases.tsv")" = випадок
done_
setup; echo 'fail-case drift x' >"$D/plan-1"; step; rc=$?
check "7c: реєстру в main немає — крок іде, лічильник ні" test "$rc" = 0 -a "$(grep -c 'реєстр лічильника не прочитано' "$H/state/last-results.txt")" = 1
done_

# 8. dry-run і виклик
setup; echo 3 >"$D/rc-state"; rm "$H/.gemini/oauth_creds.json"; step --dry-run; rc=$?
check "8: dry-run без ключа й логіну — 0, «пропущено», без моделі й запису" test "$rc/$(runs)" = 0/0 -a ! -e "$R/heartbeat"
check "8: dry-run каже, чого бракує" test "$(grep -c пропущено "$R/out")" = 2
check "8: dry-run OK" says "dry-run: OK"
check "8: крок без ключа App — помилка" no step
sed -i 's/timeout_s=60/timeout_s=10000/' "$R/conf"
check "8: тайм-аут, який ізоляція відхилить, — помилка вже тут" no step --dry-run
step --probe x; rc=$?
check "8: невідомий аргумент — 126" test "$rc" = 126
done_
setup; echo 'model=x y' >"$R/conf"; step; rc=$?
check "8: зіпсовані налаштування — кроку немає" test "$rc/$(runs)" = 1/0
done_

# ─── Мутації ────────────────────────────────────────────────────────────────
mutant() { # mutant <назва> <було> <стало>
  local m
  m="$(mktemp -d /tmp/orch-step-mut.XXXXXX)"
  python3 - "$SRC" "$m/orchestrator-step.sh" "$2" "$3" <<'P' || { bad "мутація «$1»: рядка немає"; return; }
import sys
s = open(sys.argv[1], encoding="utf-8").read()
if s.count(sys.argv[3]) != 1:
    sys.exit(1)
open(sys.argv[2], "w", encoding="utf-8").write(s.replace(sys.argv[3], sys.argv[4]))
P
  if QUIET=1 STEP_UNDER_TEST="$m/orchestrator-step.sh" bash "$0" >/dev/null 2>&1; then
    echo "✗ мутація «$1» вижила"
  else
    echo "✓ мутація «$1» убита"
  fi
  rm -rf -- "$m"
}
if [[ -z "${STEP_UNDER_TEST:-}" ]]; then
  log="$(mktemp)"
  {
    mutant "без flock" 'flock -n 9 ||' 'true ||' &
    mutant "без ~/STOP" 'stop_file && {' 'false && {' &
    mutant "STOP-симлінк" '|| -L "$STOP_FILE" ]]' ']]' &
    mutant "мітка STOP" '"$(jq -r .stop <<<"$state")" == false' '1 == 1' &
    wait
    mutant "T470 не рахується" '>= 3600' '>= 0' &
    mutant "клон не оновлено — далі" '|| die "клон не оновлено' '|| say "клон не оновлено' &
    mutant "ok_at після кожного кроку" '[[ "$class" == ok ]] && echo "$now"' 'echo "$now"' &
    mutant "план після збою agy" '&& [[ "$rc" == 0 && -n "$answer" ]]' '&& [[ -n "$answer" ]]' &
    wait
    mutant "будь-яка програма" '^orch-(gh|queue)\.sh' '^[^ ]+' &
    mutant "будь-яке дієслово" 'elif [[ "$WRITES" == *" $key "* ]]' 'elif true' &
    mutant "дві задачі за крок" '++enqueued > 1' '++enqueued > 9' &
    mutant "без стелі дій" 'i > MAX_ACTIONS' 'i > 999' &
    wait
    mutant "стеля дій — на коло" 'i=$((++actions))' 'i=$((++i))' &
    mutant "без стелі нових записів" '++created > 3' '++created > 99' &
    mutant "STOP посеред кола" '      if halted; then' '      if false; then' &
    mutant "STOP між діями" '    if stop_file; then
      refused' '    if false; then
      refused' &
    wait
    mutant "мітку STOP не прочитано — далі" '*) halt_class=failed ;;' '*) return 1 ;;' &
    mutant "час T470 будь-який" '[[ "$at" =~ ^20[0-9]{2}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$ ]] &&' '' &
    mutant "час T470 з майбутнього" '<= $(date +%s) + 300' '<= 99999999999' &
    mutant "стара квота" 'rm -f -- "$STATE/agy.out" "$STATE/agy.log"' 'true' &
    wait
    mutant "stdin дверей — план" '"$LIBEXEC/$d" "$@" </dev/null' '"$LIBEXEC/$d" "$@"' &
    mutant "seen після збою дверей" ' && "$door_failed" == 0 ]]' ' ]]' &
    wait
    mutant "без стелі кіл" 'round <= MAX_ROUNDS; round++' 'round <= 9; round++' &
    mutant "серцебиття — зміна" '| startswith("## Серцебиття") | not' '| startswith("нема") | not' &
    mutant "без змін — усе одно кличемо" 'if [[ "$print" == "$seen" ]]' 'if false' &
    mutant "seen після збою" '[[ "$class" == ok && "$review_ok" == 1 &&' '[[ "$review_ok" == 1 &&' &
    wait
    mutant "брудне середовище дверей" 'env -i PATH=' 'env PATH=' &
    mutant "lock успадковано" '"$@" 9>&-; }' '"$@"; }' &
    mutant "без паузи квоти" 'echo "$(($(date +%s) + COOLDOWN_S))"' 'true' &
    mutant "рецензент бачить hart-inbox" '  wipe || return 1' '  true' &
    mutant "голову не звірено" '[[ "$(g rev-parse "refs/orch/pr-$1")" == "$2" ]]' 'true' &
    wait
    mutant "рецензія одразу в PR" 'comment hart-inbox "$sprint" review-comment.md' 'comment flatcraft "$review_n" review-comment.md' &
    wait
    mutant "застаріла без позначки" '|| stale=' '|| false=' &
    mutant "будь-який файл — таблиця" "|| LC_ALL=C grep -q '[[:cntrl:]]' <<<\"\$table\" ||" "||" &
    mutant "згадка в таблиці" 'table="${table//@/＠}"' 'true' &
    mutant "огорожа коротша" 'longest + 1' '4' &
    wait
    mutant "publish без межі розміру" '<= 65536)) ||' '<= 999999)) ||' &
    mutant "будь-яка назва моделі" '|| label=""' '|| true' &
    mutant "назва з останнього рядка лога" "2>/dev/null | head -n 1)\"
  # Лог" "2>/dev/null | tail -n 1)\"
  # Лог" &
    mutant "довга рецензія цілою" '<= MAX_ANSWER)) ||' '<= 999999)) ||' &
    wait
    mutant "посилання закритих PR лишаються" 'g update-ref -d "$ref"' 'true' &
    mutant "коміт без підпису ховає автора" "sed '/^[[:space:]]*\$/d' <<<\"\$t\"" 'cat <<<"$t"' &
    mutant "невдалий publish — дія" '"${BASH_REMATCH[3]}" && acted=1' '"${BASH_REMATCH[3]}"; acted=1' &
    wait
    mutant "чужі PR — як свої" 'mask_prs <"$INPUT/prs.json"' 'cat <"$INPUT/prs.json"' &
    mutant "чужі відповіді — як свої" 'case "$verb" in pr-list) mask_prs ;; pr) mask_pr ;; *) mask_issue ;; esac' 'cat' &
    mutant "коментарі бота — як свої" 'def mine: .author as $a | $own | index([$a]);' 'def mine: .author as $a | $own + ["github-actions[bot]"] | index([$a]);' &
    mutant "логін — без STOP" '>"$STOP_FILE"' '>/dev/null' &
    wait
    mutant "логін не шукаємо" 'if [[ "$scan" != 0 ]]' 'if [[ "$scan" == 9 ]]' &
    mutant "логін лише цілим" 'v[i : i + 24]' 'v' &
    mutant "логін з пробілами" 'data = squash(raw)' 'data = raw' &
    mutant "новий токен не впізнано" 'rb"ya29\.[\w-]{20}|' 'rb"' &
    wait
    wait
    mutant "виняток — як витік" '[[ "$scan" == 9 ]]' '[[ "$scan" == 1 || "$scan" == 9 ]]' &
    mutant "назва файлу не звіряється" 'os.fsencode(f) + ' '' &
    mutant "розбитий новий токен" '>= 3 for m' '>= 99 for m' &
    mutant "речення — як токен" '>= 3 for m' '>= 0 for m' &
    wait
    mutant "таблиця злипається" 'rb"[\s`*~]"' 'rb"[^\w./-]"' &
    mutant "адреса — як секрет" ' and not x.startswith("https://")' '' &
    mutant "усі PR бота — свої" 'startswith("ai/")' 'startswith("")' &
    mutant "маска лише при коді 0" 'if [[ "$key" == gh:pr-list ||' 'if [[ "$rc" != 0 ]]; then :; elif [[ "$key" == gh:pr-list ||' &
    mutant "тека без прав" 'chmod -R u+rwX -- "$INPUT" "$OUTBOX" 2>/dev/null
  find' 'find' &
    mutant "4 — збій" '"$rc" == 126 || "$rc" == 4 ]] || door_failed=1
    [[ "$verb"' '"$rc" == 126 ]] || door_failed=1
    [[ "$verb"' &
    mutant "логін у теці без прав" 'chmod -R u+rwX -- "$OUTBOX" 2>/dev/null' ':' &
    wait
    mutant "STOP у плані — нове коло" '      if stop_file; then
        class' '      if false; then
        class' &
    mutant "STOP у рецензії — коментар іде" '[[ "$class" == ok ]] || { refused "$note" "рецензія є' 'true || { refused "$note" "рецензія є' &
    mutant "посилання в таблиці" 'table="${table//](/]（}"' '' &
    mutant "зміна напряму в таблиці" '\xe2\x80[\x8b-\x8f\xaa-\xae]' '\xe2\x80[\x8b]' &
    mutant "&#64; у таблиці" 'table="${table//&/＆}"' '' &
    wait
    mutant "найстаріший коміт без підпису" '"${t%.}" | grep' '"$(printf %s "${t%.}")" | grep' &
    wait
    mutant "випадок двічі" '$2 == c && $4 == l { f = 1 }' '0 { f = 1 }' &
    mutant "номер задачі з main затирає наш" '$3 == "-" && issue[$1] ~' '0 && issue[$1] ~' &
    mutant "рядки main дописано вдруге" '!(($2 FS $4) in main)' '1' &
    mutant "кілька випадків класу за крок" '[[ "$fail_seen" != *" $class "* ]]' 'true' &
    mutant "випадків на добу без межі" '| wc -l) < MAX_FAIL_DAY' '| wc -l) < 999' &
    mutant "задач на добу без межі" '$1 == d && $2 == "issue" { f = 1 }' '0 { f = 1 }' &
    wait
    mutant "журнал не бачить задачі" "echo issue || echo case" "echo case || echo case" &
    mutant "посилання не перевірено" '|| { refused "$note" "запису за посиланням не знайдено"; return 1; }' '|| true' &
    mutant "опис без check-leak" '{ refused "$note" "опис не пройшов check-leak"; return 1; }' 'true' &
    mutant "порожній реєстр наших випадків" "'FILENAME == ARGV[1] { n[" "'NR == FNR { n[" &
    wait
    mutant "порожній main — рядків не видно" "'FILENAME == ARGV[1] { main[\$0]" "'NR == FNR { main[\$0]" &
    mutant "опис без межі довжини" '<= $2 + 1))' '<= 9999))' &
    wait
    mutant "опис — будь-які знаки" 'LC_ALL=C.UTF-8 grep -qP "^[A-Za-z' 'true "^[A-Za-z' &
    mutant "www. в описі" "! grep -qi 'www" "! grep -qi 'nope" &
    mutant "назву не звірено" '|| public_line "$name" 100; }' '|| true; }' &
    mutant "посилання будь-куди" 'https://github\.com/stjurik/' 'https://' &
    mutant "новий клас без назви" '[[ -n "$name" ]] || {' 'true || {' &
    mutant "код 3 мовчить" '"$rc" == 3 ]] && echo' '"$rc" == 9 ]] && echo' &
    mutant "publish двічі" '[[ "$(cut -f5 <<<"$row")" == no ]]' 'true' &
    mutant "зміст з номерами рядків" 's/^@@ [^@]* @@/@@/' 's/^nope//' &
    mutant "контрприклади повторно" '$2 ~ /^counter/ { f = 1 }' '0 { f = 1 }' &
    wait
    mutant "та сама рецензія двічі" '$2 == r && $4 == id { f = 1 }' '0 { f = 1 }' &
    mutant "без добової стелі" '>= MAX_CREATED_DAY' '>= 999' &
    mutant "клас мовчки зник" '|| echo "клас: ризиковий' '|| echo "?' &
    mutant "давні відмови забуто" 'cat "$STATE/history.txt" "$STATE/last-results.txt"' 'cat "$STATE/last-results.txt"' &
    wait
    mutant "дві рецензії за крок" 'if [[ -n "$review_n" ]]; then' 'if false; then' &
    mutant "seen після невдалої рецензії" '&& "$review_ok" == 1 &&' '&&' &
    wait
    mutant "GitHub мовчить — далі" '2>"$STATE/door.err" || die' '2>"$STATE/door.err" || say' &
    wait
  } >"$log" 2>&1
  cat "$log"
  grep -q '^✗' "$log" && fail=1
  rm -f -- "$log"
fi
((fail)) && { echo "Є падіння."; exit 1; }
[[ -n "${QUIET:-}" ]] || echo "Усі тести пройдено."
