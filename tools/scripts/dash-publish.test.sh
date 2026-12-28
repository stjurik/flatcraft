#!/usr/bin/env bash
# dash-publish.test.sh — пульт пише лише тіло одного запису, лише в приватний репозиторій і
# лише новий перевірений текст (#459). gh, збирач і dash-text.sh — заглушки; check-leak.sh
# справжній. Наприкінці — мутанти: зламаний скрипт мусить зробити набір червоним.
# Запуск: bash tools/scripts/dash-publish.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail=0
ok() { [[ -n "${QUIET:-}" ]] || echo "✓ $1"; }
bad() {
  [[ -n "${QUIET:-}" ]] && exit 1 # мутанту досить одного падіння
  echo "✗ $1"
  fail=1
}
check() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

mkdir -p "$T/bin" "$T/s"
cp "$HERE/check-leak.sh" "$T/s/"
# gh: виклик — рядок у gh.log, тіло запиту — у patch.json; відповіді — з файлів сценарію.
cat >"$T/bin/gh" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$W/gh.log"
case "$*" in
  "api repos/stjurik/hart-inbox") [[ ! -e "$W/repo-fail" ]] || exit 1; cat "$W/repo.json" ;;
  "api -X GET repos/stjurik/hart-inbox/issues -f labels=пульт -f state=open -f per_page=100")
    cat "$W/issues.json"; [[ ! -e "$W/list-fail" ]] ;;
  "api -X PATCH repos/stjurik/hart-inbox/issues/"*" --input "*)
    cp "${@: -1}" "$W/patch.json"; [[ ! -e "$W/patch-fail" ]] ;;
  *) echo "gh-заглушка: невідомий виклик $*" >&2; exit 9 ;;
esac
STUB
cat >"$T/s/dash-collect.sh" <<'STUB'
#!/usr/bin/env bash
[[ -z "${DASH_LEAK_FILE:-}${DASH_COLLECTORS_DIR:-}" ]] || exit 9
[[ "$1 $2 $3" == "--out $HOME/hart-pult --now" ]] || exit 9
[[ ! -e "$W/collect-stale" ]] || exit 0
echo "{\"collected_at\":\"$4\",\"sections\":[]}" >"$2/snapshot.json"
[[ ! -e "$W/collect-fail" ]]
STUB
cat >"$T/s/dash-text.sh" <<'STUB'
#!/usr/bin/env bash
[[ "$*" == "$HOME/hart-pult/snapshot.json" ]] || exit 9
cat "$W/text.md"
[[ ! -e "$W/text-fail" ]]
STUB
chmod +x "$T/bin/gh"

issue() { # issue <номер> [<поле>:<значення jq>] — запис з міткою «пульт»
  jq -nc --argjson n "$1" "{number:\$n, state:\"open\", labels:[{name:\"пульт\"}]} + {${2:-}}"
}
n=0
new() { # new — чиста домашня тека, де все гаразд
  n=$((n + 1))
  W="$T/w$n"
  mkdir -p "$W/home/.flatcraft/leak" "$W/home/hart-pult"
  export W
  echo 'vidoma.example' >"$W/home/.flatcraft/leak/origin-host"
  echo '{"collected_at":"2026-01-01T00:00:00Z","sections":[]}' >"$W/home/hart-pult/snapshot.json"
  printf '# Пульт розробки\n\nРядок «з лапками» "і" \\n та $HOME\n' >"$W/text.md"
  echo '{"private":true}' >"$W/repo.json"
  issues "$(issue 7)"
}
issues() { printf '%s\n' "$@" | jq -s . >"$W/issues.json"; }
run() { # run [аргументи] → $rc, $out
  rc=0
  out="$(HOME="$W/home" PATH="$T/bin:$PATH" bash "$SCRIPT" "$@" 2>&1)" || rc=$?
}
wrote() { [[ -e "$W/patch.json" ]]; }
refused() { # refused <назва> <код> <фрагмент причини>
  run
  if [[ "$rc" == "$2" && "$out" == *"$3"* && "$out" == *"запис не змінено"* ]] && ! wrote; then ok "$1"; else
    bad "$1 — очікував [$2] «$3» без запису, отримав [$rc] «$out»"
  fi
}

run_scenarios() {
  new; run
  check "усе гаразд → код 0" '[[ $rc == 0 && "$out" == *"запис #7 оновлено"* ]]'
  check "записано рівно текст і лише тіло" \
    'wrote && [[ "$(jq -c keys "$W/patch.json")" == "[\"body\"]" ]] && jq -j .body "$W/patch.json" | cmp -s - "$W/text.md"'
  check "одна зміна на GitHub, і саме запису 7" \
    '[[ "$(grep -cE -- "-X (PATCH|POST|PUT|DELETE)" "$W/gh.log")" == 1 ]] && grep -q "^api -X PATCH repos/stjurik/hart-inbox/issues/7 " "$W/gh.log"'

  # ─── куди ───
  new; echo '{"private":false}' >"$W/repo.json"; refused "публічний репозиторій" 2 "не приватний"
  new; echo '{}' >"$W/repo.json"; refused "приватність невідома" 2 "не приватний"
  new; echo '{"private":"true"}' >"$W/repo.json"; refused "приватність — рядок, а не true" 2 "не приватний"
  new; touch "$W/repo-fail"; refused "репозиторій не прочитано" 1 "не прочитано"
  new; issues; refused "жодного запису" 2 "«пульт»: 0,"
  new; issues "$(issue 7)" "$(issue 8)"; refused "два записи" 2 "«пульт»: 2,"
  new; issues "$(issue 7 'state:"closed"')"; refused "запис закрито" 2 "«пульт»: 0,"
  new; issues "$(issue 7 'labels:[{name:"спринт"}]')"; refused "фільтр мітки не спрацював" 2 "«пульт»: 0,"
  new; issues "$(issue 7 'pull_request:{}')"; refused "це PR, а не запис" 2 "«пульт»: 0,"
  new; touch "$W/list-fail"; refused "перелік обірвався помилкою" 1 "не прочитано"
  new; echo 'не JSON' >"$W/issues.json"; refused "перелік — не JSON" 1 "не розібрано"

  # ─── що ───
  new; touch "$W/collect-fail"; refused "збір упав, знімок новий" 1 "збір упав"
  new; touch "$W/collect-stale"; refused "збір «вдався», а знімок старий" 1 "не з цього збору"
  new; touch "$W/text-fail"; refused "текст надруковано, але з помилкою" 1 "текст не зроблено"
  new; printf ' \n\n' >"$W/text.md"; refused "порожній текст" 1 "порожній"
  new; echo 'сервер vidoma.example' >>"$W/text.md"; refused "відома адреса в тексті" 1 "check-leak"
  export LEAK_ORIGIN_FILE=none DASH_LEAK_FILE=/dev/null DASH_COLLECTORS_DIR=/nonexistent
  new; echo 'сервер vidoma.example' >>"$W/text.md"; refused "звірку адреси не вимкнути з оточення" 1 "check-leak"
  unset LEAK_ORIGIN_FILE DASH_LEAK_FILE DASH_COLLECTORS_DIR
  check "адреси немає у виводі" '[[ "$out" != *vidoma* ]]'
  new; rm "$W/home/.flatcraft/leak/origin-host"; refused "перевірити витік нічим" 1 "check-leak"

  # ─── виклик ───
  new; touch "$W/patch-fail"; run
  check "GitHub відмовив → код 1" '[[ $rc == 1 && "$out" == *"не підтвердив"* ]]'
  new; run зайве
  check "зайвий аргумент → відмова" '[[ $rc == 2 ]] && ! wrote'
  new
  exec 8>"$W/home/hart-pult/.publish.lock"; flock 8
  refused "інший запуск триває" 2 "ще триває"
  exec 8>&-
  run; check "після нього — знову працює" '[[ $rc == 0 ]] && wrote'
}

SCRIPT="$T/s/dash-publish.sh"
cp "$HERE/dash-publish.sh" "$SCRIPT"
run_scenarios

mv "$T/s/dash-text.sh" "$T/text.off"
new; refused "dash-text.sh ще немає" 2 "немає dash-text.sh"
mv "$T/text.off" "$T/s/dash-text.sh"

# Заглушка збирача має ту саму угоду, що справжній: --out і --now, час у collected_at.
mkdir -p "$T/none" "$T/real"
DASH_COLLECTORS_DIR="$T/none" HOME="$T/real" bash "$HERE/dash-collect.sh" \
  --out "$T/real/hart-pult" --now 2026-12-27T10:00:00Z >/dev/null 2>&1
check "справжній dash-collect.sh пише в знімок переданий час" \
  '[[ "$(jq -r .collected_at "$T/real/hart-pult/snapshot.json")" == 2026-12-27T10:00:00Z ]]'

# ─── мутанти ───
mutant() { # mutant <назва> <perl-вираз>
  # Зіпсований вираз чи синтаксис «вбивається» задарма.
  if ! perl -0pe "$2" "$HERE/dash-publish.sh" >"$SCRIPT" || ! bash -n "$SCRIPT"; then bad "мутант «$1» зламано"; return; fi
  if cmp -s "$HERE/dash-publish.sh" "$SCRIPT"; then bad "мутант «$1» нічого не змінив"; return; fi
  if (QUIET=1; run_scenarios) >/dev/null 2>&1; then bad "мутант «$1» вижив"; else ok "мутант «$1» убито"; fi
}
mutant "приватність не звіряється" 's/^jq -e .\.private.*\n//m'
mutant "приватність: будь-яке непорожнє" 's/\.private == true/.private/'
mutant "збій читання репозиторію пропущено" 's/(repo\.json") \|\| die 1/$1 || : 1/'
mutant "два записи годяться" 's/\^\[1-9\]\[0-9\]\*\$/^[1-9]/'
mutant "стан запису не звіряється" 's/ and \.state == "open"//'
mutant "мітка не звіряється" 's/ and any\(.*?\)\)/)/'
mutant "PR теж годиться" 's/\.pull_request == null and //'
mutant "збій переліку пропущено" 's/(issues\.json") \|\|\n  die 1/$1 ||\n  : 1/'
mutant "збій збору пропущено" 's/die 1 "збір упав/: 1 "збір упав/'
mutant "старий знімок годиться" 's/die 1 "знімок на диску/: 1 "знімок на диску/'
mutant "збій тексту пропущено" 's/die 1 "текст не зроблено/: 1 "текст не зроблено/'
mutant "порожній текст годиться" 's/die 1 "текст порожній/: 1 "текст порожній/'
mutant "витік не спиняє" 's/die 1 "check-leak/: 1 "check-leak/'
mutant "звіт check-leak у виводі" 's/^bash "\$HERE\/check-leak.*?\{/bash "\$HERE\/check-leak.sh" "\$T\/text.md" || { cat "\$T\/text.md"/ms'
mutant "пише ще й назву" 's/\{body: \.\}/{body: ., title: "x"}/'
mutant "відмову GitHub не помічено" 's/(підтвердив[^\n]*\n)  exit 1/$1  :/'
mutant "оточення вимикає звірку адреси" 's/^unset LEAK_ORIGIN_FILE /unset /m'
mutant "оточення вимикає звірку в збирачі" 's/ DASH_LEAK_FILE DASH_COLLECTORS_DIR$//m'
mutant "замка немає" 's/^flock.*\n//m'
mutant "аргументи ігноруються" 's/^\(\(\$# == 0.*\n//m'

((fail == 0)) && echo "усі сценарії зелені"
exit "$fail"
