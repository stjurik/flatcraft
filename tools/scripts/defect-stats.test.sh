#!/usr/bin/env bash
# defect-stats.test.sh — тест обліку вад: розбір запису вади, автор за гілкою, рецензенти
# з журналу agy (лише рядки «PR #n», без «тіні» й без збоїв, з архівом), правило трьох без
# стану, вади на 10 злитих PR.
#
# Що СПРАВЖНЄ: tools/scripts/defect-stats.sh. Що ПІДМІНЕНО: gh — заглушка, що віддає
# фікстури issue, PR і пошуку й записує свої виклики. Мережі тест не торкається. Скрипт
# кличеться через $DEFECT_STATS_SH — мутанти наприкінці підставляють сюди змінені копії, і
# кожна мусить почервонити тест.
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
mkdir -p "$T/bin" "$T/stats" "$T/fc"

cat >"$T/bin/gh" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB/calls"
case "$*" in
  "api -X GET repos/x/y/issues "*"--paginate") cat "$STUB/issues.json" ;;
  "api -X GET search/issues "*) cat "$STUB/search.json" ;;
  "api repos/x/y/pulls/"*) f="$STUB/pr-${2##*/}.json"; [[ -f "$f" ]] && cat "$f" || exit 1 ;;
  *) echo "gh-заглушка: несподіваний виклик: $*" >&2; exit 9 ;;
esac
EOS
chmod +x "$T/bin/gh"

b64() { printf '%s' "$1" | base64 -w0; }
issue() { # issue <n> <заголовок> <тіло> [pr|not_planned]
  jq -nc --argjson n "$1" --arg t "$2" --arg b "$3" --arg k "${4:-}" \
    '{number:$n, title:$t, body:$b, state_reason:(if $k == "not_planned" then "not_planned" else null end)}
     + (if $k == "pr" then {pull_request:{}} else {} end)'
}
pr() { # pr <n> <гілка> <злито: так|ні>
  jq -nc --arg r "$2" --arg m "$3" '{head:{ref:$r}, merged_at:(if $m == "так" then "2026-12-01T00:00:00Z" else null end)}' \
    >"$STUB/pr-$1.json"
}
row() { # row <задача> <модель> [результат] — рядок журналу agy
  printf '| 2026-12-01 | %s | %s | %s | ✅ | 1 / 0 | 0 | 1 |\n' "$1" "$2" "${3:-ok — межі чисті}"
}

# fixture <каталог> — повний набір фікстур: валідні вади і по одній на кожну причину
# невалідності.
fixture() {
  export STUB="$1"
  mkdir -p "$STUB"
  : >"$STUB/calls"
  printf '%s\n' \
    "$(issue 10 "Фільтр полів дублює ключі" $'Що сталося: …\n**Внесено в PR:** #352\nКлас: no-caller\n')" \
    "$(issue 11 $'Ще\tодна' $'Внесено в PR: #400\nКлас: no-caller\nВиконавець: gemini')" \
    "$(issue 16 "Третя того ж класу" $'Внесено в PR: #401\nКлас: no-caller')" \
    "$(issue 17 "Інший клас" $'Внесено в PR: #352\nКлас: cmd-from-text')" \
    "$(issue 21 "Двічі А" $'Внесено в PR: #352\nКлас: two-class')" \
    "$(issue 22 "Двічі Б" $'Внесено в PR: #401\nКлас: two-class')" \
    | jq -s . >"$STUB/page1.json"
  printf '%s\n' \
    "$(issue 12 "Без поля PR" $'Клас: no-caller\nВнесено в PR — не пам'"'"'ятаю')" \
    "$(issue 13 "PR не існує" $'Внесено в PR: #999\nКлас: no-caller')" \
    "$(issue 14 "Це PR, не вада" $'Внесено в PR: #352' pr)" \
    "$(issue 15 "Ін'єкція в класі" $'Внесено в PR: #352\nКлас: no-caller; rm -rf /')" \
    "$(issue 18 "Не злитий PR" $'Внесено в PR: #402\nКлас: no-caller')" \
    "$(issue 19 "Незареєстрований клас" $'Внесено в PR: #352\nКлас: new-class')" \
    "$(issue 20 "Закрито як не вада" $'Внесено в PR: #352\nКлас: no-caller' not_planned)" \
    | jq -s . >"$STUB/page2.json"
  # --paginate віддає масиви сторінок підряд.
  cat "$STUB/page1.json" "$STUB/page2.json" >"$STUB/issues.json"
  echo '{"total_count": 40}' >"$STUB/search.json"
  pr 352 claude/agent-orchestration-planning-w06nh9-344 так
  pr 400 ai/k-factor-by-material так
  pr 401 ai/other так
  pr 402 claude/not-merged ні
}
fixture "$T/s1"
export GH="$T/bin/gh" DEFECT_REPO=x/y AGY_STATS_DIR="$T/stats" AGY_STATS_ARCHIVE="$T/archive.md" FAIL_CLASSES_DIR="$T/fc"
{
  row "PR #352 — рецензія основна" "Gemini 4 Hydrogen (High)"
  row "PR #352 — повтор тієї ж рецензії" "Gemini 4 Hydrogen (High)"
  row "PR #352 — тінь контрприкладів" "Gemini 4 Neon (Medium)"
  row "PR #352 — контрприклади" "\`Gemini 4 Argon (Medium)\`"
  row "PR #352 — безпека" "Claude Sonnet 5.5 (High)" "збій — квота вичерпана"
  row "PR #185 — чужий PR у файлі гілки" "Чужа модель A"
  row "виклик без PR" "Чужа модель B"
} >"$T/stats/claude-agent-orchestration-planning-w06nh9-344.md"
row "PR #400 — рецензія основна" "Gemini 3.8 Flash (High)" >"$T/stats/ai-k-factor-by-material.md"
{
  row "PR #400 — рецензія основна (архів)" "Gemini 3.1 Pro (High)"
  row "PR #4000 — інший PR" "Чужа модель C"
  row "PR #352 — тінь" "Тіньова модель"
} >"$T/archive.md"
printf 'no-caller\tкод є, запускає його ніщо\t-\ncmd-from-text\tкоманда з тексту\t285\ntwo-class\tдва випадки\t-\n' >"$T/fc/classes.tsv"

out="$(bash "$SCRIPT" report 2>"$T/err")"
rc=$?
r() { grep "^#$1	" <<<"$out"; }

[[ $rc == 2 ]] && ok "є невалідні вади → rc=2" || bad "report rc=$rc, чекали 2"
[[ "$(r 10)" == $'#10\t#352\tclaude-сесія\tGemini 4 Argon (Medium); Gemini 4 Hydrogen (High)\tno-caller\tok' ]] &&
  ok "«**Внесено в PR:** #352»: claude-сесія; рецензенти — лише «PR #352», без тіні, збою, повторів і чужих рядків" ||
  bad "рядок #10: «$(r 10)»"
[[ "$(r 11)" == $'#11\t#400\tA8:gemini\tGemini 3.1 Pro (High); Gemini 3.8 Flash (High)\tno-caller\tok' ]] &&
  ok "ai/* з «Виконавець: gemini» → A8:gemini; рецензенти — файл гілки + архів, без «PR #4000»" ||
  bad "рядок #11: «$(r 11)»"
[[ "$(r 16)" == $'#16\t#401\tA8\t-\tno-caller\tok' ]] && ok "ai/* без виконавця → A8; без рецензентів → «-»" || bad "рядок #16: «$(r 16)»"
[[ "$(r 12)" == *$'\tневалідна: немає «Внесено в PR: #n»' ]] && ok "без «Внесено в PR: #n» → невалідна" || bad "#12: $(r 12)"
[[ "$(r 13)" == *$'\tневалідна: PR #999 не знайдено' ]] && ok "PR не знайдено → невалідна" || bad "#13: $(r 13)"
[[ -z "$(r 14)" ]] && ok "PR з міткою вада — не вада" || bad "#14 у звіті"
[[ -z "$(r 20)" ]] && ok "закрите як not_planned — не вада" || bad "#20 у звіті"
[[ "$(r 15)" == *$'\tневалідна: клас не розібрано'* ]] && ok "клас з ін'єкцією → невалідна, не «ok»" || bad "#15: $(r 15)"
[[ "$(r 18)" == *$'\tневалідна: PR #402 не злито'* ]] && ok "не злитий PR → невалідна" || bad "#18: $(r 18)"
[[ "$(r 19)" == *$'\tневалідна: клас «new-class» не зареєстровано'* ]] && ok "незареєстрований клас → невалідна" || bad "#19: $(r 19)"
grep -qx $'автор claude-сесія\t3' <<<"$out" && grep -qx $'автор A8:gemini\t1' <<<"$out" && grep -qx $'автор A8\t2' <<<"$out" &&
  ok "автори — лише валідні вади: claude-сесія 3, A8:gemini 1, A8 2" || bad "автори: $(grep '^автор' <<<"$out" | tr '\n' ' ')"
grep -qx $'рецензент Gemini 4 Hydrogen (High)\t3' <<<"$out" && ! grep -q 'Neon\|Тіньова\|Чужа\|Sonnet' <<<"$out" &&
  ok "рецензенти: Hydrogen 3; тінь, збій і чужі рядки не рахуються" || bad "рецензенти: $(grep '^рецензент' <<<"$out" | tr '\n' ' ')"
grep -qx $'клас no-caller\t3\tПОРІГ: задачі «Змінити процес» немає' <<<"$out" &&
  ok "третя валідна вада класу без задачі → ПОРІГ" || bad "клас no-caller: $(grep '^клас no-caller' <<<"$out")"
grep -qx $'клас cmd-from-text\t1\t#285' <<<"$out" && ok "клас із задачею → номер задачі" ||
  bad "клас cmd-from-text: $(grep '^клас cmd' <<<"$out")"
grep -qx $'клас two-class\t2\t-' <<<"$out" && ok "дві вади класу — ще не поріг" ||
  bad "клас two-class: $(grep '^клас two' <<<"$out")"
grep -qx $'злитих PR\t40' <<<"$out" && grep -qx $'вад на 10 злитих PR\t1.5' <<<"$out" &&
  ok "6 валідних вад на 40 злитих PR → 1.5 на 10" || bad "на 10 PR: $(grep 'PR	' <<<"$out" | tr '\n' ' ')"
grep -q -- '--paginate' "$STUB/calls" && ok "список вад — з --paginate (друга сторінка врахована)" || bad "без --paginate"
[[ -z "$(find "$T/stats" "$T/fc" "$T/archive.md" -newer "$T/s1/calls")" ]] && ok "скрипт нічого не пише (без стану)" || bad "скрипт змінив файли"

# Лише валідні вади → rc=0; без аргументу → використання, rc=2.
fixture "$T/s2"
jq '.' "$STUB/page1.json" >"$STUB/issues.json"
bash "$SCRIPT" report >/dev/null 2>&1
rc=$?
[[ $rc == 0 ]] && ok "усі вади валідні → rc=0" || bad "валідні вади дали rc=$rc"
bash "$SCRIPT" >/dev/null 2>&1
rc=$?
[[ $rc == 2 ]] && ok "без аргументу → rc=2" || bad "без аргументу rc=$rc"
# Пошук gh не відповів → чесне «НЕ ПЕРЕВІРЕНО», а не число.
echo 'не JSON' >"$STUB/search.json"
grep -q $'злитих PR\tНЕ ПЕРЕВІРЕНО' <<<"$(bash "$SCRIPT" report 2>/dev/null)" && ok "пошук не відповів → НЕ ПЕРЕВІРЕНО" || bad "пошук без відповіді"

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
  mutate "тінь рахується" 's/ && \$3 !~ \/тінь\/ / /'
  mutate "збій рахується" 's/ && \$5 !~ \/збій\|timeout\|помилка\/ / /'
  mutate "рядки без «PR #n» рахуються" 's/if \(i && substr/if (1 || i \&\& substr/'
  mutate "«PR #4000» як «PR #400»" 's/substr\(\$3, i \+ length\(pr\), 1\) !~ \/\[0-9\]\//1/'
  mutate "без sort -u" 's/sort -u \| paste/sort | paste/'
  mutate "архів не читається" 's/for src in "\$f" "\$ARCHIVE"; do/for src in "\$f"; do/'
  mutate "PR як вада" 's/select\(\.pull_request == null\) \| //'
  mutate "not_planned як вада" 's/ \| select\(\.state_reason != "not_planned"\)//'
  mutate "без --paginate" 's/ --paginate \\\n/ \\\n/'
  mutate "не злитий PR — ok" 's/state="невалідна: PR #\$pr не злито[^"]*"/state=ok/'
  mutate "незареєстрований клас — ok" 's/state="невалідна: клас «\$class» не зареєстровано в classes.tsv"/state=ok/'
  mutate "клас без строгого шаблону" 's/\^\[a-z0-9\]\[a-z0-9-\]\*\$/^.+\$/'
  mutate "невалідна вада не валить rc" 's/rc=2/rc=0/g'
  mutate "rc=2 з самого початку" 's/^rc=0$/rc=2/m'
  mutate "виконавець не впливає на автора" 's/\[\[ -n "\$2" \]\] && echo "A8:\$2" \|\| echo "A8"/echo "A8:gemini"/'
  mutate "автори з невалідних вад" 's/\$6 == "ok" \{ n\[\$3\]\+\+ \}/{ n[\$3]++ }/'
  mutate "поріг з 2" 's/\(\(n >= 3\)\)/((n >= 2))/'
  mutate "задача класу не враховується" 's/if \[\[ "\$issue" =~ \^\[0-9\]\+\$ \]\]; then/if false; then/'
  mutate "вади на 10 PR — без множника" 's/v \* 10 \/ m/v \/ m/'
fi

if ((fail)); then
  echo "✗ є провали" >&2
  exit 1
fi
[[ -n "${DEFECT_STATS_SH:-}" ]] || echo "Усі тести пройдено."
