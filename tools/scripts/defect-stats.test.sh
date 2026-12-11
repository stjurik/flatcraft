#!/usr/bin/env bash
# defect-stats.test.sh — тест обліку вад: розбір запису вади, автор за гілкою, рецензенти з
# усього журналу agy (лише задачі «PR #n…», результат «ok…», без тіні), вікно й знаменники
# «на 10 PR», одна лічба правила трьох (cases.tsv ∪ вади) і ідемпотентне `open`.
#
# Що СПРАВЖНЄ: tools/scripts/defect-stats.sh. Що ПІДМІНЕНО: gh (фікстури issue, PR, списку
# злитих PR і пошуку) і safe-publish (записує виклик, «створює» issue для пошуку). Мережі тест
# не торкається. Скрипт кличеться через $DEFECT_STATS_SH — мутанти наприкінці підставляють
# змінені копії, і кожна мусить почервонити тест.
#
# Запуск: tools/scripts/defect-stats.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="${DEFECT_STATS_SH:-$HERE/defect-stats.sh}"
fail=0
ok() { [[ -n "${DEFECT_STATS_SH:-}" ]] || echo "✓ $1"; }
bad() {
  echo "✗ $1" >&2
  fail=1
  [[ -z "${DEFECT_STATS_SH:-}" ]] || exit 1
}

T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/stats" "$T/fc" "$T/stub"
export STUB="$T/stub"

cat >"$T/bin/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB/calls"
case "$*" in
  "api -X GET repos/x/y/issues "*"--paginate") cat "$STUB/issues.json" ;;
  "api -X GET repos/x/y/pulls -f state=closed "*"--paginate") cat "$STUB/pulls.json" ;;
  "api -X GET search/issues "*)
    [[ -f "$STUB/created.tsv" ]] || { echo '{"items":[]}'; exit 0; }
    jq -Rn '{items: [inputs | split("\t") | {title: .[0], number: (.[1] | tonumber)}]}' "$STUB/created.tsv" ;;
  "api repos/x/y/pulls/500") echo "HTTP 502: Bad Gateway" >&2; exit 1 ;;
  "api repos/x/y/pulls/"*) f="$STUB/pr-${2##*/}.json"; [[ -f "$f" ]] && cat "$f" || { echo "HTTP 404: Not Found" >&2; exit 1; } ;;
  *) echo "gh-заглушка: несподіваний виклик: $*" >&2; exit 9 ;;
esac
EOS
cat >"$T/bin/sp" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB/published"
[[ -e "$STUB/publish-fail" ]] && { echo "check-leak: блок" >&2; exit 1; }
all="$*"; title="${all##*--title }"
k=$(($(wc -l <"$STUB/published") + 899))
printf '%s\t%s\n' "$title" "$k" >>"$STUB/created.tsv"
echo "check-leak: ok 12 рядків"
echo "https://github.com/x/y/issues/$k"
EOS
chmod +x "$T/bin/gh" "$T/bin/sp"
export GH="$T/bin/gh" SAFE_PUBLISH="$T/bin/sp" DEFECT_REPO=x/y AGY_STATS_DIR="$T/stats" \
  AGY_STATS_ARCHIVE="$T/archive.md" FAIL_CLASSES_DIR="$T/fc"

issue() { # issue <n> <заголовок> <тіло> [pr|not_planned|duplicate]
  jq -nc --argjson n "$1" --arg t "$2" --arg b "$3" --arg k "${4:-}" \
    '{number:$n, html_url:("https://github.com/x/y/issues/"+($n|tostring)), title:$t, body:$b,
      state_reason:(if ($k == "not_planned" or $k == "duplicate") then $k else null end)}
     + (if $k == "pr" then {pull_request:{}} else {} end)'
}
pr() { # pr <n> <гілка> <злито: дата|-> [база]
  jq -nc --argjson n "$1" --arg r "$2" --arg m "$3" --arg b "${4:-main}" \
    '{number:$n, head:{ref:$r}, base:{ref:$b}, merged_at:(if $m == "-" then null else ($m + "T10:00:00Z") end)}' |
    tee "$STUB/pr-$1.json"
}
row() { # row <задача> <модель> [результат] — рядок журналу agy
  printf '| 2026-12-01 | %s | %s | %s | ✅ | 1 / 0 | 0 | 1 |\n' "$1" "$2" "${3:-ok — межі чисті}"
}

# ── Фікстури ───────────────────────────────────────────────────────────────
printf '%s\n' \
  "$(issue 10 "Фільтр полів дублює ключі" $'Що сталося: …\n**Внесено в PR:** #352\nКлас: no-caller\n')" \
  "$(issue 11 $'Ще\tодна' $'Внесено в PR: #400\nКлас: no-caller\nВиконавець: gemini')" \
  "$(issue 16 "A8 без виконавця" $'Внесено в PR: #401\nКлас: no-caller\nВиконавець: codex')" \
  "$(issue 17 "Клас із задачею" $'Внесено в PR: #352\nКлас: cmd-from-text')" \
  "$(issue 21 "Двічі А" $'Внесено в PR: #352\nКлас: two-class')" \
  "$(issue 22 "Двічі Б" $'Внесено в PR: #401\nКлас: two-class')" \
  "$(issue 23 "Цілим жирним, інший префікс" $'**Внесено в PR: #403**\nКласифікація: зайве\nКлас: no-caller')" \
  | jq -s . >"$STUB/page1.json"
printf '%s\n' \
  "$(issue 24 "Поза вікном" $'Внесено в PR: #404\nКлас: no-caller')" \
  "$(issue 25 "A8 claude" $'Внесено в PR: #400\nКлас: two-class\nВиконавець: claude')" \
  "$(issue 30 "PR без решітки" $'Внесено в PR: 401\nКлас: cmd-from-text')" \
  "$(issue 31 "Два рядки класу" $'Внесено в PR: #352\nКлас: two-class\nКлас: no-caller')" \
  "$(issue 12 "Без поля PR" $'Клас: no-caller\nВнесено в PR — не пам'"'"'ятаю')" \
  "$(issue 13 "PR не існує" $'Внесено в PR: #999\nКлас: no-caller')" \
  "$(issue 14 "Це PR, не вада" $'Внесено в PR: #352' pr)" \
  "$(issue 15 "Ін'єкція в класі" $'Внесено в PR: #352\nКлас: no-caller; rm -rf /')" \
  "$(issue 18 "Не злитий PR" $'Внесено в PR: #402\nКлас: no-caller')" \
  "$(issue 19 "Незареєстрований клас" $'Внесено в PR: #352\nКлас: new-class')" \
  "$(issue 20 "Закрито як не вада" $'Внесено в PR: #352\nКлас: no-caller' not_planned)" \
  "$(issue 26 "Дублікат" $'Внесено в PR: #352\nКлас: no-caller' duplicate)" \
  "$(issue 27 "Злито не в main" $'Внесено в PR: #405\nКлас: no-caller')" \
  "$(issue 28 "gh не відповів" $'Внесено в PR: #500\nКлас: no-caller')" \
  "$(issue 29 "TAB у класі" $'Внесено в PR: #352\nКлас: no-caller\tok')" \
  | jq -s . >"$STUB/page2.json"
cat "$STUB/page1.json" "$STUB/page2.json" >"$STUB/issues.json"
{
  pr 352 claude/x-344 2026-12-06
  pr 400 ai/k-factor 2026-12-07
  pr 401 ai/other 2026-12-05
  pr 402 claude/not-merged -
  pr 403 feature/y 2026-12-06
  pr 404 claude/old 2026-11-20
  pr 405 claude/to-dev 2026-12-06 dev
  pr 406 claude/clean 2026-12-06
} | jq -s '.[0:4]' >"$STUB/pulls1.json"
jq -s '.' "$STUB"/pr-40[3-6].json >"$STUB/pulls2.json"
cat "$STUB/pulls1.json" "$STUB/pulls2.json" >"$STUB/pulls.json"
{
  row "PR #352 — контрприклади" "\`Gemini 4 Argon (Medium)\`"
  row "PR #352 — Тінь контрприкладів" "Тіньова модель"
  row "PR #352 — безпека" "Claude Sonnet 5.5 (High)" "збій — квота вичерпана"
  row "PR #352 — повтор" "Модель квоти" "квота 429"
  row "PR #352 — тіньовий аналіз меж" "Модель Тіньова-ні"
  row "PR #352 — основна" "Модель OK-T" "ok (повільно, без timeout)"
  row "PR #185 — згадка PR #352" "Чужа модель A"
} >"$T/stats/claude-x-344.md"
{
  row "PR #352 — рецензія основна" "Gemini 4 Hydrogen (High)"
  row "PR #352 — рецензія дельти" "Gemini 4 Hydrogen (High)"
} >"$T/stats/claude-x-344-pr352.md"
row "PR #406 — рецензія основна" "Gemini 4 Hydrogen (High)" >"$T/stats/claude-clean.md"
row "PR #400 — рецензія основна" "Gemini 3.8 Flash (High)" >"$T/stats/ai-k-factor.md"
{
  row "PR #400 — рецензія основна (архів)" "Gemini 3.1 Pro (High)"
  row "PR #4000 — інший PR" "Чужа модель C"
} >"$T/archive.md"
printf 'no-caller\tкод є, запускає його ніщо\t-\ncmd-from-text\tкоманда з тексту\t285\ntwo-class\tдва випадки\t-\npair-class\tпара\t-\n' >"$T/fc/classes.tsv"
printf '2026-11-01\tno-caller\tстарий випадок\thttps://e.org/1\n2026-12-06\tno-caller\tта сама вада\thttps://github.com/x/y/issues/10\n2026-11-02\tpair-class\tперший\thttps://e.org/p\n2026-11-03\tpair-class\tдругий\thttps://e.org/p\n' >"$T/fc/cases.tsv"

# ── report ─────────────────────────────────────────────────────────────────
out="$(bash "$SCRIPT" report 2>"$T/err")"
rc=$?
r() { grep "^#$1	" <<<"$out"; }
has() { grep -qxF -- "$1" <<<"$out"; }
R352='Gemini 4 Argon (Medium); Gemini 4 Hydrogen (High); Модель OK-T; Модель Тіньова-ні'

[[ $rc == 2 ]] && ok "є невалідні вади → rc=2" || bad "report rc=$rc, чекали 2"
[[ "$(r 10)" == "#10	#352	claude-сесія	$R352	no-caller	так	ok" ]] &&
  ok "рецензенти PR #352: і з файлу з суфіксом; без тіні («Тінь»), збою, «квота 429», чужого PR; «тіньовий» і «ok (…timeout)» — рахуються" ||
  bad "рядок #10: «$(r 10)»"
[[ "$(r 11)" == $'#11\t#400\tA8:gemini\tGemini 3.1 Pro (High); Gemini 3.8 Flash (High)\tno-caller\tтак\tok' ]] &&
  ok "ai/* з «Виконавець: gemini» → A8:gemini; файл гілки + архів, без «PR #4000»" || bad "рядок #11: «$(r 11)»"
[[ "$(r 25)" == $'#25\t#400\tA8:claude\t'* ]] && ok "«Виконавець: claude» → A8:claude" || bad "рядок #25: «$(r 25)»"
[[ "$(r 16)" == $'#16\t#401\tA8\t-\tno-caller\tтак\tok' ]] && ok "невідомий виконавець → A8; без рецензентів → «-»; межа вікна включно" || bad "рядок #16: «$(r 16)»"
[[ "$(r 23)" == $'#23\t#403\tінше:feature\t-\tno-caller\tтак\tok' ]] &&
  ok "цілий рядок жирним розібрано; «Класифікація:» не перехопила «Клас»; інший префікс гілки" || bad "рядок #23: «$(r 23)»"
[[ "$(r 24)" == $'#24\t#404\tclaude-сесія\t-\tno-caller\tні\tok' ]] && ok "PR, злитий до вікна → «у вікні: ні»" || bad "рядок #24: «$(r 24)»"
[[ "$(r 30)" == $'#30\t#401\tA8\t-\tcmd-from-text\tтак\tok' ]] && ok "«Внесено в PR: 401» без решітки" || bad "рядок #30: «$(r 30)»"
[[ "$(r 31)" == $'#31\t#352\tclaude-сесія\t'*$'\ttwo-class\tтак\tok' ]] && ok "два рядки «Клас» → перший" || bad "рядок #31: «$(r 31)»"
[[ "$(r 12)" == *$'\tневалідна: немає «Внесено в PR: #n»' ]] && ok "без «Внесено в PR: #n» → невалідна" || bad "#12: $(r 12)"
[[ "$(r 13)" == *$'\tневалідна: PR #999 не знайдено' ]] && ok "404 → «не знайдено»" || bad "#13: $(r 13)"
[[ "$(r 28)" == *$'\tневалідна: НЕ ПЕРЕВІРЕНО — gh не відповів на PR #500' ]] && ok "інший збій gh → «НЕ ПЕРЕВІРЕНО», не «не знайдено»" || bad "#28: $(r 28)"
[[ -z "$(r 14)$(r 20)$(r 26)" ]] && ok "PR, not_planned і duplicate — не вади" || bad "#14/#20/#26 у звіті"
[[ "$(r 15)" == *$'\tневалідна: клас не розібрано'* ]] && ok "клас з ін'єкцією → невалідна" || bad "#15: $(r 15)"
[[ "$(r 29)" == *$'\tневалідна: клас не розібрано'* && "$(r 29 | awk -F'\t' '{print NF}')" == 7 ]] &&
  ok "TAB у «Клас» не зсуває колонки й не робить ваду валідною" || bad "#29: $(r 29)"
[[ "$(r 18)" == *$'\tневалідна: PR #402 не злито'* ]] && ok "не злитий PR → невалідна" || bad "#18: $(r 18)"
[[ "$(r 27)" == *$'\tневалідна: PR #405 злито в «dev», не в main' ]] && ok "злито не в main → невалідна" || bad "#27: $(r 27)"
[[ "$(r 19)" == *$'\tневалідна: клас «new-class» не зареєстровано'* ]] && ok "незареєстрований клас → невалідна" || bad "#19: $(r 19)"
has $'вікно з 2026-12-05: злитих у main PR\t5' && ok "знаменник: 5 PR, злитих у main у вікні (без незлитого, старого й не-main)" ||
  bad "знаменник: $(grep '^вікно' <<<"$out")"
has $'автор claude-сесія\t4 вад / 2 PR\t20.0 на 10 PR' && has $'автор A8\t5 вад / 2 PR\t25.0 на 10 PR' &&
  has $'автор інше:feature\t1 вад / 1 PR\t10.0 на 10 PR' &&
  ok "на 10 PR за автором: лише вади у вікні, A8:* зведено в A8" || bad "автори: $(grep '^автор' <<<"$out" | tr '\n' '|')"
has $'рецензент Gemini 4 Hydrogen (High)\t4 вад / 2 PR\t20.0 на 10 PR' && has $'рецензент Gemini 3.8 Flash (High)\t2 вад / 1 PR\t20.0 на 10 PR' &&
  ! grep -q 'Тіньова модель\|Чужа\|Sonnet\|квоти' <<<"$out" &&
  ok "на 10 PR за рецензентом: знаменник — злиті PR, які модель рецензувала" || bad "рецензенти: $(grep '^рецензент' <<<"$out" | tr '\n' '|')"
has $'разом\t10 вад / 5 PR\t20.0 на 10 PR' && ok "разом у вікні: 10 вад на 5 PR" || bad "разом: $(grep '^разом' <<<"$out")"
has $'клас no-caller\t6\tПОРІГ: задачі «Змінити процес» немає' &&
  ok "одна лічба: 5 вад + 1 випадок cases.tsv (дубль за посиланням не рахується) → ПОРІГ" || bad "no-caller: $(grep '^клас no' <<<"$out")"
has $'клас cmd-from-text\t2\t#285' && ok "клас із задачею → її номер" || bad "cmd-from-text: $(grep '^клас cmd' <<<"$out")"
has $'клас pair-class\t2\t-' && ok "два випадки cases.tsv з тим самим посиланням — два, ще не поріг" || bad "pair-class: $(grep '^клас pair' <<<"$out")"
has $'клас two-class\t4\tПОРІГ: задачі «Змінити процес» немає' && ok "чотири вади без задачі → ПОРІГ" || bad "two-class: $(grep '^клас two' <<<"$out")"
grep -q -- '--paginate' "$STUB/calls" && ok "списки — з --paginate" || bad "без --paginate"
[[ ! -e "$STUB/published" ]] && ok "report нічого не публікує" || bad "report публікував"

# Вікно задається; зайві аргументи — помилка використання.
has2() { grep -qxF -- "$1" <<<"$(bash "$SCRIPT" report --since 2026-12-06 2>/dev/null)"; }
has2 $'вікно з 2026-12-06: злитих у main PR\t4' && ok "--since 2026-12-06 → 4 PR у вікні" || bad "--since"
for args in "report extra" "report --since 5.12" "open --since"; do
  bash "$SCRIPT" $args >/dev/null 2>&1
  rc=$?
  [[ $rc == 2 ]] || bad "«$args» дав rc=$rc"
done
ok "зайві й хибні аргументи → rc=2"

# ── open: створює задачу на ПОРІГ, повторно — ні; збій публікації → rc=3 ───
touch "$STUB/publish-fail"
bash "$SCRIPT" open >"$T/o1" 2>&1
rc=$?
[[ $rc == 3 ]] && grep -q $'клас two-class\t4\tПОРІГ: публікація не вдалася' "$T/o1" && ok "збій публікації → rc=3, ПОРІГ лишився" || bad "open зі збоєм rc=$rc"
rm -f "$STUB/publish-fail" "$STUB/published" "$STUB/created.tsv"
bash "$SCRIPT" open >"$T/o2" 2>&1
grep -q $'клас no-caller\t6\tстворено #9' "$T/o2" && grep -q $'клас two-class\t4\tстворено #9' "$T/o2" &&
  [[ "$(wc -l <"$STUB/published")" == 2 ]] && grep -q -- '--title Змінити процес (правило трьох): два випадки' "$STUB/published" &&
  ok "open: дві задачі на два класи з порогом; заголовок — за назвою класу" || bad "open: $(cat "$T/o2" "$STUB/published" 2>&1 | tail -5)"
bash "$SCRIPT" open >"$T/o3" 2>&1
[[ "$(wc -l <"$STUB/published")" == 2 ]] && grep -q $'клас two-class\t4\t#9' "$T/o3" &&
  ok "повторний open: задачу знайдено пошуком, другої немає" || bad "повторний open: $(tail -3 "$T/o3")"

# Лише валідні вади і gh-список злитих PR не відповів → «НЕ ПЕРЕВІРЕНО», rc=2.
jq '.' "$STUB/page1.json" >"$STUB/issues.json"
out="$(bash "$SCRIPT" report 2>/dev/null)"
rc=$?
[[ $rc == 0 ]] && ok "усі вади валідні → rc=0" || bad "валідні вади дали rc=$rc"
echo 'не JSON' >"$STUB/pulls.json"
out="$(bash "$SCRIPT" report 2>/dev/null)"
rc=$?
grep -q $'злитих у main PR\tНЕ ПЕРЕВІРЕНО' <<<"$out" && [[ $rc == 2 ]] && ok "список PR не відповів → НЕ ПЕРЕВІРЕНО, rc=2" || bad "без списку PR: rc=$rc"

# ── Мутанти (лише в основному прогоні) ────────────────────────────────────
if [[ -z "${DEFECT_STATS_SH:-}" ]]; then
  M="$(mktemp -d)"
  trap 'rm -rf "$T" "$M"' EXIT
  mutate() { # mutate <назва> <perl-вираз>
    local m="$M/m.sh"
    perl -0pe "$2" "$HERE/defect-stats.sh" >"$m"
    if cmp -s "$m" "$HERE/defect-stats.sh"; then
      bad "мутація «$1» не застосувалась (застаріла)"
    elif DEFECT_STATS_SH="$m" bash "$0" >/dev/null 2>&1; then
      bad "мутація «$1» вижила"
    else
      ok "мутація «$1» убита"
    fi
  }
  mutate "тінь рахується" 's/      if \(t ~ \/\(\^\| \|\\\(\)\[Тт\]ін\(ь\|і\)\( \|,\|\\\)\|\$\)\/\) next\n//'
  mutate "результат не перевіряється" 's/      if \(r !~ \/\^ok\/\) next\n//'
  mutate "згадка PR будь-де в задачі" 's/index\(t, pr\) != 1/index(t, pr) == 0/'
  mutate "«PR #4000» як «PR #400»" 's/ \|\| substr\(t, length\(pr\) \+ 1, 1\) ~ \/\[0-9\]\///'
  mutate "лише файл гілки" 's/cat "\$STATS_DIR"\/\*\.md "\$ARCHIVE"/cat "\$ARCHIVE"/'
  mutate "без sort -u" 's/sort -u \| paste/sort | paste/'
  mutate "PR як вада" 's/select\(\.pull_request == null\)\n/select(true)\n/'
  mutate "duplicate як вада" 's/IN\("not_planned", "duplicate"\)/IN("not_planned")/'
  mutate "без --paginate у вадах" 's/per_page=100 --paginate \\\n  >"\$T\/issues.json"/per_page=100 \\\n  >"\$T\/issues.json"/'
  mutate "двокрапка необов'язкова" 's/\^\$2\(\\\*\\\*\)\?:/^\$2(\\*\\*)?:?/'
  mutate "без head -n 1" 's/\\\\3\/p" \| head -n 1/\\\\3\/p"/'
  mutate "TAB не замінюється" "s/tr '\\\\t' ' ' \\| //"
  mutate "без зняття жирного" 's/s\/\^\[\[:space:\]\*\]\+\/\/; s\/\[\[:space:\]\*\]\+\$\/\/\x27/s\/^[[:space:]]+\/\/\x27/'
  mutate "збій gh як «не знайдено»" "s/grep -q -E '404\\|Not Found'/true/"
  mutate "не злитий PR — ok" 's/state="невалідна: PR #\$pr не злито[^"]*"/state=ok/'
  mutate "база не перевіряється" 's/elif \[\[ "\$base" != main \]\]; then/elif false; then/'
  mutate "незареєстрований клас — ok" 's/state="невалідна: клас «\$class» не зареєстровано в classes.tsv"/state=ok/'
  mutate "клас без строгого шаблону" 's/\^\[a-z0-9\]\[a-z0-9-\]\*\$/^.+\$/'
  mutate "невалідні не валять rc" 's/\| grep -q \. && rc=2/| grep -q . \&\& :/'
  mutate "виконавець не впливає на автора" 's/\[\[ -n "\$2" \]\] && echo "A8:\$2" \|\| echo "A8"/echo "A8"/'
  mutate "вікно — вся історія" 's/\[\[ -n "\$merged" && ! "\$\{merged:0:10\}" < "\$SINCE" \]\] && inwin=так/[[ -n "\$merged" ]] \&\& inwin=так/'
  mutate "знаменник — вся історія" 's/ and \.merged_at\[0:10\] >= \$s//'
  mutate "знаменник — і не main" 's/ and \.base\.ref == "main"//'
  mutate "автори A8:* не зведено" 's/who = \$3; if \(who ~ \/\^A8:\/\) who = "A8"/who = \$3/'
  mutate "на 10 PR без множника" 's/n\[k\] \* 10 \/ den/n[k] \/ den/'
  mutate "лічба без cases.tsv" 's/  awk -F\x27\\t\x27 \x27NF >= 4 \{ print \$2 \}\x27 "\$cases"\n//'
  mutate "вада, вже внесена в cases.tsv, рахується вдруге" 's/ && !\(\$8 in seen\)//'
  mutate "випадки cases.tsv — без повторів за посиланням" 's/NF >= 4 \{ print \$2 \}/NF >= 4 { print \$2 "\\t" \$4 }/'
  mutate "поріг з 2" 's/\(\(n >= 3\)\)/((n >= 2))/'
  mutate "поріг рівно 3" 's/\(\(n >= 3\)\)/((n == 3))/'
  mutate "задача з classes.tsv не враховується" 's/  if \[\[ "\$issue" =~ \^\[0-9\]\+\$ \]\]; then\n    echo "\$issue"\n    return\n  fi\n//'
  mutate "пошук задачі не враховується" 's/\[\.items\[\]\? \| select\(\.title == \$t\)\]\[0\]\.number \/\/ empty/empty/'
  mutate "збій публікації не валить rc" 's/        rc=3\n/        :\n/'
fi

if ((fail)); then
  echo "✗ є провали" >&2
  exit 1
fi
[[ -n "${DEFECT_STATS_SH:-}" ]] || echo "Усі тести пройдено."
