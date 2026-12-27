#!/usr/bin/env bash
# check-forbidden-paths.test.sh — unit-прогін ADR-035 verification-step
# з тестовим diff'ом (синтетичний список файлів, формат `git diff --name-only`).
# Запуск: tools/scripts/check-forbidden-paths.test.sh
set -euo pipefail

SCRIPT="$(dirname "$0")/check-forbidden-paths.sh"
fail=0

assert_exit() {
  local name="$1" expected="$2"
  shift 2
  local actual=0
  "$SCRIPT" <<<"$*" >/tmp/check-forbidden-paths.test.out 2>&1 || actual=$?
  if [[ "$actual" -eq "$expected" ]]; then
    echo "✓ $name"
  else
    echo "✗ $name — очікував exit $expected, отримав $actual"
    cat /tmp/check-forbidden-paths.test.out
    fail=1
  fi
}

# Тест 1: тестовий diff БЕЗ заборонених шляхів → exit 0.
assert_exit "allowed-only diff → 0" 0 "$(printf 'apps/web/src/components/foo.tsx\ndocs/13_PROGRESS_LOG.md\nworkers/cad/flatcraft_cad/templates/l_bracket.py\n')"

# Тест 2: тестовий diff з drizzle-міграцією → exit 1.
assert_exit "migration → 1" 1 "$(printf 'apps/web/src/components/foo.tsx\npackages/db/src/migrations/0004_new.sql\n')"

# Тест 3: тестовий diff з .github/workflows → exit 1.
assert_exit ".github → 1" 1 "$(printf '.github/workflows/ci.yml\n')"

# Тест 4: тестовий diff з CLAUDE.md → exit 1.
assert_exit "CLAUDE.md → 1" 1 "$(printf 'CLAUDE.md\n')"

# Тест 5: тестовий diff з DXF-снапшотом → exit 1.
assert_exit "dxf snapshot → 1" 1 "$(printf 'workers/cad/tests/snapshots/l_bracket.dxf\n')"

# Тест 6: файл з ІМ'ЯМ, що лише ЧАСТКОВО збігається з забороненим (напр.
# CLAUDE.md.bak) — НЕ має фолсово спрацювати (якірні $ у regex).
assert_exit "CLAUDE.md.bak → 0 (no false positive)" 0 "$(printf 'CLAUDE.md.bak\ndocs/03_DECISIONS.md.draft\n')"

# Тест 7: порожній diff → exit 0.
assert_exit "empty diff → 0" 0 ""

# Тест 8: bend-матриця — єдине джерело істини для гибки (CLAUDE.md §13).
# До 2026-09-26 скрипт мав 8 шаблонів проти 9 місць у §6.1, і саме цього бракувало.
assert_exit "bend-machine-esi.yaml → 1" 1 "$(printf 'packages/cad-engine/data/bend-machine-esi.yaml\n')"

# Тест 8b: каталог без кінцевого «/» — так git показує субмодуль (gitlink) на
# місці каталогу. І навпаки: схожа назва не має спрацьовувати.
assert_exit "infra (gitlink без /) → 1" 1 "infra"
assert_exit ".github (gitlink без /) → 1" 1 ".github"
assert_exit "workers/cad/tests/snapshots (без /) → 1" 1 "workers/cad/tests/snapshots"
assert_exit "packages/db/src/migrations (без /) → 1" 1 "packages/db/src/migrations"
assert_exit "infrastructure/x → 0 (схожа назва — не заборонена)" 0 "infrastructure/x"
assert_exit ".githubx/y → 0" 0 ".githubx/y"

# Тест 9: паритет із контрактом. Кожне місце з CLAUDE.md §6.1 «Не робить НІКОЛИ»
# мусить блокуватись. Перелік береться з самого CLAUDE.md, а не переписується
# сюди: інакше нове місце в контракті знову лишилось би без шаблону.
CLAUDE_MD="$(dirname "$0")/../../CLAUDE.md"
# Шляхом вважається лише те, що існує в репозиторії (файл або каталог): так
# `drizzle-kit` з того самого абзацу відпадає, а кореневий файл без «/» і без
# .md (скажімо, `package.json`) — ні. Перша редакція фільтрувала за «/ або .md»
# і такий файл пропустила б (знайшов рецензент agy, Gemini 3.8 Flash).
REPO_ROOT="$(dirname "$0")/../.."
mapfile -t contract_paths < <(
  awk '/^❌ \*\*Не робить НІКОЛИ/ { on = 1; next } on && /^- Не виконує/ { exit } on' "$CLAUDE_MD" |
    grep -oE '`[^`]+`' | tr -d '`' | while IFS= read -r t; do
    p="${t%/\*\*}"
    [[ -e "$REPO_ROOT/$p" ]] || continue
    if [[ "$p" != "$t" ]]; then echo "$p/x"; else echo "$p"; fi
  done
)
# Порожній або скорочений перелік — поломка розбору, а не «усе гаразд».
if [[ ${#contract_paths[@]} -lt 9 ]]; then
  echo "✗ паритет із CLAUDE.md §6.1: розібрано ${#contract_paths[@]} місць, очікувалось щонайменше 9"
  fail=1
else
  for p in "${contract_paths[@]}"; do
    assert_exit "§6.1: $p → 1" 1 "$p"
  done
fi

# #302 D: скрипти, які роль A8 ставить на хост, і сам backstop — заборонені;
# сусідні скрипти tools/scripts (не a8-*) — ні.
assert_exit "a8-git-lib.sh (обгортка git на хості) → 1" 1 "tools/scripts/a8-git-lib.sh"
assert_exit "a8-queue.sh / a8-requeue.sh → 1" 1 "$(printf 'tools/scripts/a8-queue.sh\ntools/scripts/a8-requeue.sh\n')"
assert_exit "a8-*.test.sh (тест межі) → 1" 1 "tools/scripts/a8-tick.test.sh"
assert_exit "сам check-forbidden-paths.sh → 1" 1 "tools/scripts/check-forbidden-paths.sh"
assert_exit "check-forbidden-paths.test.sh → 1" 1 "tools/scripts/check-forbidden-paths.test.sh"
assert_exit "guards-plan.sh → 1" 1 "tools/scripts/guards-plan.sh"
assert_exit "guards-plan.test.sh → 1" 1 "tools/scripts/guards-plan.test.sh"
assert_exit "сусідні скрипти (agy-call.sh, daily-digest.sh) → 0" 0 "$(printf 'tools/scripts/agy-call.sh\ntools/scripts/daily-digest.sh\n')"
assert_exit "a8- лише як частина назви (tools/scripts/x-a8-y.sh) → 0" 0 "tools/scripts/x-a8-y.sh"

# Рецензія Flash PR #277: профілі дозволів agy — межа виконавця gemini і рецензента.
assert_exit "tools/agy/executor-permissions.json (шаблон профілю виконавця) → 1" 1 "tools/agy/executor-permissions.json"
assert_exit "tools/agy/permissions.json (профіль рецензента) → 1" 1 "tools/agy/permissions.json"
assert_exit "новий файл у tools/agy/ → 1" 1 "tools/agy/new-profile.json"
assert_exit "tools/agy лише як префікс назви (tools/agyx.md) → 0" 0 "tools/agyx.md"
assert_exit "gh-app-token.sh (карбування токена App) → 1" 1 "tools/scripts/gh-app-token.sh"
assert_exit "gh-app-token.test.sh (його оракул) → 1" 1 "tools/scripts/gh-app-token.test.sh"
assert_exit "gh-app-token лише як частина назви (tools/scripts/x-gh-app-token.sh) → 0" 0 "tools/scripts/x-gh-app-token.sh"
assert_exit "orch-queue.sh (двері оркестратора, libexec) → 1" 1 "tools/scripts/orch-queue.sh"
assert_exit "orchestrator-step.sh (крок оркестратора, libexec) → 1" 1 "tools/scripts/orchestrator-step.sh"
assert_exit "orchestrator-step.test.sh → 1" 1 "tools/scripts/orchestrator-step.test.sh"
assert_exit "orchestrator-step.md (інструкція оркестратора A8) → 1" 1 "docs/promts/orchestrator-step.md"
assert_exit "orchestrator-review.md (інструкція рецензента A8) → 1" 1 "docs/promts/orchestrator-review.md"
assert_exit "orch-outbox-read.py (читання outbox для дверей) → 1" 1 "tools/scripts/orch-outbox-read.py"
assert_exit "check-agy-scope.sh (інструмент з allow A8) → 1" 1 "tools/scripts/check-agy-scope.sh"
assert_exit "check-leak.sh (перевірка дверей перед публікацією) → 1" 1 "tools/scripts/check-leak.sh"
assert_exit "check-leak.test.sh (її оракул) → 1" 1 "tools/scripts/check-leak.test.sh"
assert_exit "check-leak лише як початок назви (tools/scripts/check-leaks.sh) → 0" 0 "tools/scripts/check-leaks.sh"
assert_exit "review-class.sh (клас PR у кроці, libexec) → 1" 1 "tools/scripts/review-class.sh"
assert_exit "journal-rules.sh (клас PR у кроці, libexec) → 1" 1 "tools/scripts/journal-rules.sh"
assert_exit "agy-stats-summary.sh (клас PR у кроці, libexec) → 1" 1 "tools/scripts/agy-stats-summary.sh"
assert_exit "agy-opus-budget.sh (клас PR у кроці, libexec) → 1" 1 "tools/scripts/agy-opus-budget.sh"
assert_exit "fail-classes.sh (лічильник у кроці, libexec) → 1" 1 "tools/scripts/fail-classes.sh"
assert_exit "orch- не на початку назви (tools/scripts/x-orch-y.sh) → 0" 0 "tools/scripts/x-orch-y.sh"

if [[ "$fail" -eq 1 ]]; then
  echo "FAIL"
  exit 1
fi
echo "Усі тести пройдено."
