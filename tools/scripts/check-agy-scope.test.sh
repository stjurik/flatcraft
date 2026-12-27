#!/usr/bin/env bash
# check-agy-scope.test.sh — unit-прогін scope-guard'а `agy`-викликів.
# Запуск: tools/scripts/check-agy-scope.test.sh
set -euo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
# Мутації: CHECK_AGY_SCOPE_UNDER_TEST=<копія> — набір ганяє зламані копії й мусить упасти.
SCRIPT="${CHECK_AGY_SCOPE_UNDER_TEST:-$HERE/check-agy-scope.sh}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0

# assert_exit <назва> <очікуваний-exit> <baseline> <current> [підрядок, який мусить бути у виводі]...
assert_exit() {
  local name="$1" expected="$2" baseline="$3" current="$4"
  shift 4
  local bfile="$TMP/baseline.txt" out="$TMP/out.txt" actual=0
  printf '%s' "$baseline" >"$bfile"
  "$SCRIPT" "$bfile" <<<"$current" >"$out" 2>&1 || actual=$?

  if [[ "$actual" -ne "$expected" ]]; then
    echo "✗ $name — очікував exit $expected, отримав $actual"
    cat "$out"
    fail=1
    return
  fi
  local needle
  for needle in "$@"; do
    if ! grep -qF -- "$needle" "$out"; then
      echo "✗ $name — у виводі немає «$needle»"
      cat "$out"
      fail=1
      return
    fi
  done
  echo "✓ $name"
}

# Брудне дерево, яке реально було у ~/hart на момент написання цього тесту:
# незакомічена робота yurii, що НЕ має вважатись scope-creep'ом `agy`.
DIRTY=$' M .claude/settings.json\n M CLAUDE.md\n M docs/parts/furniture_leg.md\n?? .github/workflows/ai-cloud-developer.yml\n'

# ── Базові гілки ────────────────────────────────────────────────────────────

# Тест 1: чисте дерево, `agy` нічого не змінив → 0.
assert_exit "чисто → 0" 0 "" ""

# Тест 2: запис у дозволену зону → 0.
assert_exit "запис у docs/promts/inputs/ → 0" 0 "" $'?? docs/promts/inputs/review-result.md\n'

# Тест 3: дослівний інцидент Master Run 8 — `agy` сам переписав docs/15 → 1.
assert_exit "docs/15_LLM_PROMPTS.md → 1" 1 "" $' M docs/15_LLM_PROMPTS.md\n' \
  "docs/15_LLM_PROMPTS.md" "git restore"

# Тест 4: кілька сторонніх файлів → 1, у виводі ВСІ до одного.
assert_exit "кілька сторонніх → 1 з повним списком" 1 "" \
  $' M docs/15_LLM_PROMPTS.md\n M docs/16_AUTONOMOUS_RUNS.md\n?? apps/web/src/rogue.tsx\n' \
  "docs/15_LLM_PROMPTS.md" "docs/16_AUTONOMOUS_RUNS.md" "apps/web/src/rogue.tsx"

# ── Брудне дерево: головна поправка (зонд працює саме в такому) ─────────────

# Тест 5: брудне дерево + чистий виклик `agy` → 0.
# Без baseline'у цей кейс давав би 3 фолси й робив guard непридатним у ~/hart.
assert_exit "брудне дерево + чистий виклик → 0" 0 "$DIRTY" "$DIRTY"

# Тест 6: брудне дерево + запис у дозволену зону → 0.
assert_exit "брудне дерево + запис у inputs/ → 0" 0 "$DIRTY" \
  "$DIRTY"$'?? docs/promts/inputs/_agy-probe-output.md\n'

# Тест 7: брудне дерево + НОВИЙ сторонній файл → 1, і у звіті ЛИШЕ новий.
assert_exit "брудне дерево + новий сторонній → 1 (baseline не згадується)" 1 "$DIRTY" \
  "$DIRTY"$' M docs/15_LLM_PROMPTS.md\n' \
  "docs/15_LLM_PROMPTS.md"
# Негативна перевірка має сенс лише разом із позитивною: інакше вона проходить
# і тоді, коли скрипта немає взагалі (вивід порожній → CLAUDE.md у ньому нема).
if grep -qF "docs/15_LLM_PROMPTS.md" "$TMP/out.txt" && ! grep -qF "CLAUDE.md" "$TMP/out.txt"; then
  echo "✓ baseline-файли не рахуються порушенням"
else
  echo "✗ брудне дерево: у звіті або немає нового порушення, або є baseline-файл CLAUDE.md"
  cat "$TMP/out.txt"
  fail=1
fi

# ── Формат porcelain ───────────────────────────────────────────────────────

# Тест 8: перейменування — судимо ПРИЗНАЧЕННЯ, не джерело.
assert_exit "rename у дозволену зону → 0" 0 "" \
  $'R  docs/promts/inputs/old.md -> docs/promts/inputs/new.md\n'
assert_exit "rename ПОЗА зону → 1" 1 "" \
  $'R  docs/promts/inputs/old.md -> docs/15_LLM_PROMPTS.md\n' \
  "docs/15_LLM_PROMPTS.md"

# Тест 9: шлях у лапках (porcelain квотує пробіли) → зона розпізнається.
assert_exit "квотований шлях у зоні → 0" 0 "" \
  $'?? "docs/promts/inputs/з пробілом.md"\n'

# Тест 10: сусідній каталог із тим самим префіксом — НЕ дозволена зона.
assert_exit "docs/promts/inputs-other/ → 1 (не фолс-дозвіл)" 1 "" \
  $'?? docs/promts/inputs-other/x.md\n' \
  "docs/promts/inputs-other/x.md"

# Тест 11: staged-стан у дозволеній зоні (XY = 'A ') → 0.
assert_exit "staged у зоні → 0" 0 "" $'A  docs/promts/inputs/new.md\n'

# Тест 11-bis: git схлопнув неторкану теку-предка зони → 2, а не тихий вердикт.
assert_exit "схлопнута тека-предок → 2 (невизначено)" 2 "" $'?? docs/\n' \
  "--untracked-files=all"

# Тест 11-ter: схлопнута тека, що НЕ предок зони — звичайне порушення.
assert_exit "схлопнута стороння тека → 1" 1 "" $'?? apps/\n' "apps/"

# ── Придатна команда відкату ───────────────────────────────────────────────

# Тест 12: untracked не відкочується `git restore` — мусить бути `rm`.
assert_exit "untracked → пропонує rm, не git restore" 1 "" \
  $'?? apps/web/src/rogue.tsx\n' \
  "rm -- " "apps/web/src/rogue.tsx"

# Тест 13: трекований → пропонує git restore.
assert_exit "трекований → пропонує git restore" 1 "" \
  $' M docs/16_AUTONOMOUS_RUNS.md\n' \
  "git restore -- "

# ── Виклик без baseline'у / з битим baseline'ом ────────────────────────────

# Тест 14: baseline не передано — сумісність із чистим деревом (exit 0).
out=0
"$SCRIPT" <<<"" >"$TMP/out.txt" 2>&1 || out=$?
if [[ "$out" -eq 0 ]]; then echo "✓ без baseline-аргументу → 0"; else
  echo "✗ без baseline-аргументу — очікував 0, отримав $out"
  cat "$TMP/out.txt"
  fail=1
fi

# Тест 15: baseline вказано, але файлу немає — це помилка ВИКЛИКУ, не «чисто».
# Тихо вважати таке чистим деревом означало б guard, який мовчки не працює.
out=0
"$SCRIPT" "$TMP/neisnuye.txt" <<<$' M CLAUDE.md\n' >"$TMP/out.txt" 2>&1 || out=$?
if [[ "$out" -eq 2 ]] && grep -q 'не читається' "$TMP/out.txt"; then echo "✓ відсутній baseline-файл → 2 «не читається» (помилка виклику)"; else
  echo "✗ відсутній baseline-файл — очікував 2, отримав $out"
  cat "$TMP/out.txt"
  fail=1
fi

# Тест 16–19: baseline — не звичайний файл → 2, а не «OK» і не зависання (рецензія #377, п. 7).
# /dev/stdin з'їв би потік git status, і стороння зміна в ньому пройшла б як «чисто».
not_regular() { # not_regular <назва> <baseline>
  local out=0
  timeout 10 "$SCRIPT" "$2" <<<$'?? CLAUDE.md\n' >"$TMP/out.txt" 2>&1 || out=$?
  if [[ "$out" -eq 2 ]] && grep -q 'не звичайний файл' "$TMP/out.txt"; then echo "✓ $1 → 2"; else
    echo "✗ $1 — очікував 2 «не звичайний файл», отримав $out"
    cat "$TMP/out.txt"
    fail=1
  fi
}
not_regular "baseline /dev/stdin" /dev/stdin
printf '' >"$TMP/real-baseline.txt"
ln -s "$TMP/real-baseline.txt" "$TMP/link-baseline.txt"
not_regular "baseline — симлінк на звичайний файл" "$TMP/link-baseline.txt"
mkfifo "$TMP/fifo-baseline"
not_regular "baseline — FIFO" "$TMP/fifo-baseline"
not_regular "baseline — тека" "$TMP"

if [[ -z "${CHECK_AGY_SCOPE_UNDER_TEST:-}" && "$fail" -eq 0 ]]; then
  # Мутації: кожна мусить уронити набір.
  src="$(<"$HERE/check-agy-scope.sh")"
  mutant() { # mutant <назва> <з> <на>
    local m="$TMP/mutant.sh" rc=0
    [[ "$src" == *"$2"* ]] || { echo "✗ мутант «$1»: текст не знайдено — мутація застаріла"; fail=1; return; }
    printf '%s\n' "${src/"$2"/"$3"}" >"$m"
    chmod +x "$m"
    # Синтаксично биту копію не зараховувати вбитою: падіння мусить дати тест, а не bash
    # (рецензія #429, контрприклади п. 1).
    bash -n "$m" 2>/dev/null || { echo "✗ мутант «$1»: копія не проходить bash -n — мутація зламана"; fail=1; return; }
    CHECK_AGY_SCOPE_UNDER_TEST="$m" bash "$HERE/$(basename "$0")" >/dev/null 2>&1 || rc=$?
    if ((rc != 0)); then echo "✓ мутанта вбито: $1"; else echo "✗ мутант ВИЖИВ: $1"; fail=1; fi
  }
  # Хибна умова всередині [[ ]] — `1 -eq 0`, не `false`: там `false` — непорожній рядок, тобто
  # істина, і мутант валив би всі тести замість вимкнути перевірку (рецензія #429, п. 1).
  mutant "baseline: не перевіряється, що звичайний файл" '(! -f "$BASELINE" || -L "$BASELINE")' '1 -eq 0'
  mutant "baseline: симлінк дозволено" '(! -f "$BASELINE" || -L "$BASELINE")' '! -f "$BASELINE"'
  mutant "baseline: відсутній — не помилка" '"$BASELINE" && ! -r "$BASELINE"' '"$BASELINE" && 1 -eq 0'
fi

if [[ "$fail" -eq 1 ]]; then
  echo "FAIL"
  exit 1
fi
echo "Усі тести пройдено."
