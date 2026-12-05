#!/usr/bin/env bash
# defect-stats.test.sh — тест обліку вад: розбір запису вади, автор за гілкою,
# рецензенти з журналу agy (без «тіні», з архівом), передача в fail-classes без повторів.
#
# Що СПРАВЖНЄ: tools/scripts/defect-stats.sh і fail-classes.sh. Що ПІДМІНЕНО: gh —
# заглушка, що віддає фікстури issue і PR; safe-publish — заглушка, що лише пише свій
# виклик. Мережі тест не торкається. Скрипт кличеться через $DEFECT_STATS_SH — мутанти
# наприкінці підставляють сюди змінені копії, і кожна мусить почервонити тест.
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

cat >"$T/bin/gh" <<'EOS'
#!/usr/bin/env bash
case "$*" in
  "api -X GET repos/x/y/issues "*) cat "$STUB/issues.json" ;;
  "api repos/x/y/pulls/"*) f="$STUB/pr-${2##*/}.json"; [[ -f "$f" ]] && cat "$f" || exit 1 ;;
  *) echo "gh-заглушка: несподіваний виклик: $*" >&2; exit 9 ;;
esac
EOS
cat >"$T/bin/sp" <<'EOS'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"$STUB/published"
case "$*" in *"issue create"*) echo "https://github.com/x/y/issues/900" ;; *) echo "https://github.com/x/y/issues/900#c1" ;; esac
EOS
chmod +x "$T/bin/gh" "$T/bin/sp"

export STUB="$T/stub" GH="$T/bin/gh" DEFECT_REPO=x/y AGY_STATS_DIR="$T/stats" \
  AGY_STATS_ARCHIVE="$T/archive.md" FAIL_CLASSES_SH="$HERE/fail-classes.sh" \
  FAIL_CLASSES_DIR="$T/fc" SAFE_PUBLISH="$T/bin/sp"

b64() { printf '%s' "$1" | base64 -w0; }
issue() { # issue <n> <заголовок> <тіло> [pr] — JSON одного issue (pr — це PR, не issue)
  jq -nc --argjson n "$1" --arg t "$2" --arg b "$3" --arg p "${4:-}" \
    '{number:$n, html_url:("https://github.com/x/y/issues/"+($n|tostring)), title:$t, body:$b}
     + (if $p == "" then {} else {pull_request:{}} end)'
}
pr() { # pr <n> <гілка> <злито: так|ні>
  jq -nc --arg r "$2" --arg m "$3" '{head:{ref:$r}, merged_at:(if $m == "так" then "2026-12-01T00:00:00Z" else null end)}' \
    >"$STUB/pr-$1.json"
}
row() { # row <задача> <модель> — рядок журналу agy
  printf '| 2026-12-01 | %s | %s | ok | ✅ | 1 / 0 | 0 | 1 |\n' "$1" "$2"
}

# ── Фікстури ───────────────────────────────────────────────────────────────
{
  echo "["
  issue 10 "Фільтр полів дублює ключі" $'Що сталося: …\n**Внесено в PR:** #352\nКлас: no-caller\n'
  echo ","
  issue 11 $'Ще\tодна' $'Внесено в PR: #400\nКлас: no-caller\nВиконавець: gemini'
  echo ","
  issue 12 "Без поля PR" $'Клас: no-caller\nВнесено в PR — не пам'"'"'ятаю'
  echo ","
  issue 13 "PR не існує" $'Внесено в PR: #999\nКлас: no-caller'
  echo ","
  issue 14 "Це PR, не вада" $'Внесено в PR: #352' pr
  echo ","
  issue 15 "Ін'єкція в класі" $'Внесено в PR: #352\nКлас: no-caller; rm -rf /'
  echo "]"
} >"$STUB/issues.json"
pr 352 claude/agent-orchestration-planning-w06nh9-344 так
pr 400 ai/k-factor-by-material так
{
  row "PR #352 — рецензія основна" "Gemini 4 Hydrogen (High)"
  row "PR #352 — тінь контрприкладів" "Gemini 4 Neon (Medium)"
  row "PR #352 — контрприклади" "\`Gemini 4 Argon (Medium)\`"
} >"$T/stats/claude-agent-orchestration-planning-w06nh9-344.md"
row "PR #400 — рецензія основна" "Gemini 3.8 Flash (High)" >"$T/stats/ai-k-factor-by-material.md"
{
  row "PR #400 — рецензія основна (архів)" "Gemini 3.1 Pro (High)"
  row "PR #4000 — інший PR" "Чужа модель"
  row "PR #352 — тінь" "Тіньова модель"
} >"$T/archive.md"
printf 'no-caller\tкод є, запускає його ніщо\t-\n' >"$T/fc/classes.tsv"
printf '2026-12-01\tno-caller\tстарий випадок\thttps://e.org/1\n' >"$T/fc/cases.tsv"

# ── report ─────────────────────────────────────────────────────────────────
out="$(bash "$SCRIPT" report 2>"$T/err")"
rc=$?
r10="$(grep '^#10	' <<<"$out")"
r11="$(grep '^#11	' <<<"$out")"

[[ $rc == 2 ]] && ok "є невалідні вади → rc=2" || bad "report rc=$rc, чекали 2"
[[ "$r10" == $'#10\t#352\tclaude-сесія\tGemini 4 Argon (Medium); Gemini 4 Hydrogen (High)\tno-caller\tok' ]] &&
  ok "вада з «**Внесено в PR:** #352»: автор claude-сесія, рецензенти без «тіні» й без зворотних лапок" ||
  bad "рядок #10: «$r10»"
[[ "$r11" == $'#11\t#400\tA8:gemini\tGemini 3.1 Pro (High); Gemini 3.8 Flash (High)\tno-caller\tok' ]] &&
  ok "гілка ai/* з «Виконавець: gemini» → A8:gemini; рецензенти — файл гілки + архів за «PR #400», без «PR #4000»" ||
  bad "рядок #11: «$r11»"
grep -q $'^#12\t-\t-\t-\tno-caller\tневалідна: немає' <<<"$out" &&
  ok "без рядка «Внесено в PR: #n» → невалідна" || bad "#12: $(grep '^#12' <<<"$out")"
grep -q $'^#13\t#999\t.*невалідна: PR #999 не знайдено' <<<"$out" &&
  ok "PR не знайдено → невалідна" || bad "#13: $(grep '^#13' <<<"$out")"
! grep -q '^#14' <<<"$out" && ok "PR з міткою вада не рахується як вада" || bad "#14 у звіті"
grep -q $'^#15\t#352\t.*\t-\tбез класу$' <<<"$out" &&
  ok "клас з ін'єкцією не розібрано → «без класу»" || bad "#15: $(grep '^#15' <<<"$out")"
grep -qx $'автор claude-сесія\t2' <<<"$out" && grep -qx $'автор A8:gemini\t1' <<<"$out" &&
  ok "підсумок за автором: claude-сесія 2, A8:gemini 1 (невалідні не рахуються)" ||
  bad "підсумок авторів: $(grep '^автор' <<<"$out" | tr '\n' ' ')"
grep -qx $'рецензент Gemini 4 Hydrogen (High)\t2' <<<"$out" && ! grep -q 'Neon\|Тіньова\|Чужа' <<<"$out" &&
  ok "підсумок за рецензентом: Hydrogen 2; тінь і чужий PR не рахуються" ||
  bad "підсумок рецензентів: $(grep '^рецензент' <<<"$out" | tr '\n' ' ')"

# ── feed ───────────────────────────────────────────────────────────────────
bash "$SCRIPT" feed >/dev/null 2>"$T/err"
rc=$?
n_cases="$(grep -c 'issues/1[01]$' "$T/fc/cases.tsv")"
[[ $rc == 2 && $n_cases == 2 ]] && ok "feed: дві валідні вади з класом — у cases.tsv, rc=2 через невалідні" ||
  bad "feed rc=$rc, випадків $n_cases; $(cat "$T/err")"
! grep -q 'issues/1[2345]$' "$T/fc/cases.tsv" && ! grep -q 'fail-classes відмовив' "$T/err" &&
  ok "feed: невалідні й без класу не передано, fail-classes для них не кликано" ||
  bad "feed передав зайве: $(cat "$T/fc/cases.tsv")"
grep -q 'issue create' "$STUB/published" 2>/dev/null &&
  ok "третій випадок класу → fail-classes публікує «Змінити процес»" || bad "публікації не було"
grep -q $'\tвада #10 (внесено в PR #352, автор claude-сесія): Фільтр полів дублює ключі\t' "$T/fc/cases.tsv" &&
  ok "опис випадку: номер вади, PR, автор, заголовок" || bad "опис: $(grep 'issues/10$' "$T/fc/cases.tsv")"
grep -q 'вада #11 .*: Ще одна' "$T/fc/cases.tsv" && ok "TAB у заголовку → пробіл, TSV цілий" || bad "TAB у заголовку"
bash "$SCRIPT" feed >/dev/null 2>&1
[[ "$(grep -c 'issues/1[01]$' "$T/fc/cases.tsv")" == 2 ]] && ok "повторний feed не множить випадки" ||
  bad "повторний feed: $(grep -c 'issues/1[01]$' "$T/fc/cases.tsv")"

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
  mutate "тінь рахується" 's/ && \$3 !~ \/тінь\/ \{ print \$4 \}/ { print \$4 }/'
  mutate "архів за префіксом PR (#4000 як #400)" 's/substr\(\$3, i \+ length\(pr\), 1\) !~ \/\[0-9\]\//1/'
  mutate "архів не читається" 's/\[\[ -f "\$ARCHIVE" \]\] &&/false \&\&/'
  mutate "PR як вада" 's/select\(\.pull_request == null\)/select(true)/'
  mutate "feed без перевірки повторів" 's/\$4 == u \{ f = 1 \}/0 { f = 1 }/'
  mutate "feed передає й без класу (стан не перевіряється)" 's/\[\[ "\$state" == ok \|\| "\$state" == увага:\* \]\] \|\| continue/[[ "\$state" != невалідна* ]] || continue/'
  mutate "невалідна вада не валить rc" 's/    rc=2\n    continue/    :\n    continue/g'
  mutate "клас без строгого шаблону" "s/'\\[a-z0-9\\]\\[a-z0-9-\\]\\*'/'.+'/"
  mutate "виконавець не впливає на автора" 's/\[\[ -n "\$2" \]\] && echo "A8:\$2" \|\| echo "A8"/echo A8/'
fi

if ((fail)); then
  echo "✗ є провали" >&2
  exit 1
fi
[[ -n "${DEFECT_STATS_SH:-}" ]] || echo "Усі тести пройдено."
