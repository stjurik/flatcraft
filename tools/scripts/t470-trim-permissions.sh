#!/usr/bin/env bash
# t470-trim-permissions.sh — прибрати накопичені дозволи Claude Code на T470 і лишити
# рівно профіль оркестратора (рішення yurii, hart-inbox #32, варіант 1, 2026-12-02).
#
# ЧОМУ ЦЕ ІСНУЄ. На T470 трекований `.claude/settings.json` має незакомічену правку:
# замість `{}` (як у git) там десятки дозволів «не питати», серед них адміністраторський
# вхід на A8, довільний Python і будь-який запит до GitHub токеном yurii. Сесія в `~/hart`
# могла робити це без кліку. Просто повернути файл до `{}` було не можна: там і лише там
# жило правило черги A8 (`ssh a8-ctl …`), без якого оркестратор втратив би чергу. Тепер
# три точні правила черги — у профілі оркестратора в git, тож порядок такий:
#
#   1. `install-orchestrator-profile.sh --replace` — особистий `.claude/settings.local.json`
#      стає РІВНО профілем: allow, additionalDirectories і хуки — з профілю; власні
#      deny/ask yurii лишаються (так працює --replace; копію робить сам інсталятор);
#   2. трекований `.claude/settings.json` — байт у байт як у коміті HEAD, і в робочому
#      дереві, і в індексі (копія — поза репо);
#   3. `install-orchestrator-profile.sh --check` — профіль на місці.
#
# Крок 1 іде першим навмисно: якщо інсталятор відмовить (немає зв'язку з origin,
# небезпечний профіль), не змінено нічого, і черга A8 не губиться.
#
# ЩО ПЕРЕВІРЯЄ ДО БУДЬ-ЯКОЇ ЗМІНИ (рецензії #343). Скрипт виконується під uid yurii, а
# оркестратор у `~/hart` може без кліку перемкнути гілку й закомітити (`git switch`,
# `git commit` у профілі). Тому код, який тут виконується, мусить бути кодом main на GitHub:
#   - дерево — саме `~/hart` (з іншого worktree скрипт обрізав би не той файл);
#   - гілка `main`, і HEAD == `origin/main` після свіжого `git fetch`;
#   - цей скрипт, інсталятор, профіль і хуки в робочому дереві й індексі — як у HEAD.
#
# Використання (з ~/hart, на main):
#   bash tools/scripts/t470-trim-permissions.sh           # лише показати, що зміниться
#   bash tools/scripts/t470-trim-permissions.sh --apply   # змінити (з копіями)
#
# Відкат: команди друкуються наприкінці --apply.
set -euo pipefail

MODE="${1:-}"
if (($# > 1)) || [[ -n "$MODE" && "$MODE" != --apply ]]; then
  echo "використання: $(basename "$0") [--apply]" >&2
  exit 2
fi
die() { # die <код> <повідомлення>
  echo "відмова: $2 — нічого не змінено" >&2
  exit "$1"
}

# Середовище не вибирає, ЯКИЙ репозиторій звіряти (рецензія #351): git — лише за текою.
unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY GIT_COMMON_DIR \
  GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_CONFIG_PARAMETERS GIT_CONFIG_COUNT
ROOT="$(git rev-parse --show-toplevel)" || die 2 "не git-дерево"
# Підміни для тесту діють лише з TRIM_TEST=1; у житті — ~/hart і інсталятор з цього дерева.
if [[ "${TRIM_TEST:-}" == 1 ]]; then
  HART_DIR="${TRIM_HART_DIR:-$HOME/hart}"
else
  HART_DIR="$HOME/hart"
fi
[[ "$(realpath "$ROOT")" == "$(realpath -m "$HART_DIR")" ]] ||
  die 2 "скрипт запущено з $ROOT, а обрізати треба $HART_DIR (запускайте з нього)"
SELF_REL="tools/scripts/t470-trim-permissions.sh"
INSTALLER_REL="tools/scripts/install-orchestrator-profile.sh"
[[ "$(realpath "$0")" == "$(realpath "$ROOT/$SELF_REL")" ]] ||
  die 2 "запущено не $ROOT/$SELF_REL, а $(realpath "$0")"

TRACKED_REL=".claude/settings.json"
TRACKED="$ROOT/$TRACKED_REL"
LOCAL="$ROOT/.claude/settings.local.json"
PROFILE_REL=".claude/settings.orchestrator.json"
# Той самий каталог копій, що й в інсталятора: поза репозиторієм.
BACKUP_DIR="${FLATCRAFT_BACKUP_DIR:-$HOME/.flatcraft-backups}"
INSTALLER="$ROOT/$INSTALLER_REL"
[[ "${TRIM_TEST:-}" == 1 && -n "${TRIM_INSTALLER:-}" ]] && INSTALLER="$TRIM_INSTALLER"
# Правила черги A8, без яких оркестратор не працює (рішення yurii #231).
A8_CTL_RULES=('Bash(ssh a8-ctl status)' 'Bash(ssh a8-ctl enqueue)' 'Bash(ssh a8-ctl requeue *)')

branch="$(git -C "$ROOT" symbolic-ref --short -q HEAD || true)"
[[ "$branch" == main ]] || die 2 "у $ROOT гілка «${branch:-detached}», а треба main"
git -C "$ROOT" fetch -q origin main || die 2 "git fetch origin main не вдався — нема з чим звірити"
[[ "$(git -C "$ROOT" rev-parse HEAD)" == "$(git -C "$ROOT" rev-parse FETCH_HEAD)" ]] ||
  die 2 "HEAD не збігається з origin/main — спершу git pull --ff-only"
# Код і дані, які виконуються чи читаються далі: робоче дерево й індекс — як у HEAD.
for f in "$SELF_REL" "$INSTALLER_REL" "$PROFILE_REL" tools/scripts/guard-destructive.sh \
  tools/scripts/log-permission-request.sh; do
  [[ -z "$(git -C "$ROOT" status --porcelain -- "$f")" ]] ||
    die 2 "$f змінено відносно HEAD (git status) — запускається лише код з main"
done

want_tracked="$(git -C "$ROOT" show "HEAD:$TRACKED_REL" 2>/dev/null)" ||
  die 2 "у коміті HEAD немає $TRACKED_REL"
profile="$(git -C "$ROOT" show "HEAD:$PROFILE_REL" 2>/dev/null)" ||
  die 2 "у коміті HEAD немає $PROFILE_REL"
for r in "${A8_CTL_RULES[@]}"; do
  jq -e --arg r "$r" '(.permissions.allow // []) | index($r) != null' <<<"$profile" >/dev/null ||
    die 2 "у профілі оркестратора на HEAD немає «$r»; без нього оркестратор втратить чергу A8"
done

# Порожній, відсутній чи зіпсований файл читаємо як `{}` — лише для ПОКАЗУ; чи
# відновлювати трекований файл, вирішує git, а не нормалізований JSON.
read_json() { # read_json <файл>
  if [[ -s "$1" ]] && jq -e 'type == "object"' "$1" >/dev/null 2>&1; then cat "$1"; else echo '{}'; fi
}
cur_tracked="$(read_json "$TRACKED")"
cur_local="$(read_json "$LOCAL")"
if [[ -s "$LOCAL" ]] && ! jq -e 'type == "object"' "$LOCAL" >/dev/null 2>&1; then
  die 2 "$LOCAL — не JSON-об'єкт"
fi
# Робоче дерево й індекс — байт у байт як HEAD? (відсутній, порожній, переформатований
# чи проіндексований файл — НЕ «той самий», рецензії #343).
tracked_same=0
[[ -z "$(git -C "$ROOT" status --porcelain -- "$TRACKED_REL")" ]] && tracked_same=1

# Різниця множин списку `permissions.<ключ>`: «було мінус стане».
minus() { # minus <json-a> <json-b> <ключ>
  jq -rn --argjson a "$1" --argjson b "$2" --arg k "$3" \
    '((($a.permissions[$k] // []) - ($b.permissions[$k] // [])) | unique)[]'
}
list() { # list <рядки> — маркований перелік або «—»
  if [[ -n "$1" ]]; then sed 's/^/     • /' <<<"$1"; else echo "     —"; fi
}
count() { # count <рядки>
  if [[ -n "$1" ]]; then wc -l <<<"$1" | tr -d ' '; else echo 0; fi
}

echo "1. Особистий .claude/settings.local.json → рівно профіль оркестратора"
echo "   (allow, additionalDirectories і хуки — з профілю; ваші deny/ask лишаються)."
for k in allow additionalDirectories; do
  gone="$(minus "$cur_local" "$profile" "$k")"
  new="$(minus "$profile" "$cur_local" "$k")"
  echo "   $k — прибирається: $(count "$gone")"
  list "$gone"
  echo "   $k — додається з профілю: $(count "$new")"
  list "$new"
done
echo
echo "2. Трекований .claude/settings.json → байт у байт як у git (коміт HEAD)."
if ((tracked_same)); then
  echo "   Уже як у git — без змін."
else
  want_json="$want_tracked"
  jq -e 'type == "object"' <<<"$want_json" >/dev/null 2>&1 || want_json='{}'
  for k in allow deny ask additionalDirectories; do
    gone="$(minus "$cur_tracked" "$want_json" "$k")"
    [[ -z "$gone" && "$k" != allow ]] && continue
    echo "   $k — прибирається: $(count "$gone")"
    list "$gone"
  done
  other="$(jq -rn --argjson a "$cur_tracked" --argjson b "$want_json" \
    '[$a | keys[] | select(. != "permissions" and ($a[.] != $b[.]))] | join(", ")')"
  [[ -z "$other" ]] || echo "   Інші ключі, що повертаються до git: $other"
  [[ -e "$TRACKED" ]] || echo "   Файла немає — буде відновлено з git."
  git -C "$ROOT" diff --cached --quiet -- "$TRACKED_REL" ||
    echo "   Правку проіндексовано (git add) — індекс теж повернеться до HEAD."
fi
echo

if [[ "$MODE" != --apply ]]; then
  echo "Нічого не змінено. Застосувати: bash tools/scripts/t470-trim-permissions.sh --apply"
  exit 0
fi

# ── --apply ──────────────────────────────────────────────────────────────────
umask 077
mkdir -p "$BACKUP_DIR" || die 1 "не вдалося створити $BACKUP_DIR"
stamp="$(date +%Y%m%dT%H%M%S)"

# Крок 1 — інсталятор. Він сам робить копію локального файла і сам відмовляє, не
# змінивши нічого. Відмова тут = стоп до будь-якої зміни трекованого файла.
rollback_hint() { # що вже змінено, якщо дальший крок упав
  echo "  Особистий файл уже рівно профіль; його копія — найновіша settings.local.*.json у $BACKUP_DIR" >&2
}
if ! bash "$INSTALLER" --replace; then
  echo "відмова: інсталятор не застосував профіль — .claude/settings.json не змінено" >&2
  exit 1
fi

# Крок 2 — трекований файл. Копія поза репо (одразу з правами 600), запис через
# тимчасовий файл, який прибирається за будь-якого виходу.
tracked_backup=""
if ((!tracked_same)); then
  if [[ -e "$TRACKED" ]]; then
    tracked_backup="$BACKUP_DIR/settings.json.$stamp.json"
    install -m 600 "$TRACKED" "$tracked_backup" ||
      { echo "НЕ ВДАЛОСЯ: копія $TRACKED → $tracked_backup; settings.json не змінено" >&2; rollback_hint; exit 1; }
  fi
  # Проіндексована версія може відрізнятися від робочої — її теж у копію. Без копії індекс
  # не скидаємо: `git reset` нижче її знищив би (рецензія #351).
  if ! git -C "$ROOT" diff --cached --quiet -- "$TRACKED_REL"; then
    git -C "$ROOT" show ":$TRACKED_REL" >"$BACKUP_DIR/settings.json.$stamp.staged.json" ||
      { echo "НЕ ВДАЛОСЯ: копія проіндексованої версії; settings.json не змінено" >&2; rollback_hint; exit 1; }
  fi
  trap 'rm -f "$TRACKED.tmp"' EXIT
  # Байти — прямо з git, а не через змінну: $(…) зрізає кінцеві переводи рядка.
  git -C "$ROOT" show "HEAD:$TRACKED_REL" >"$TRACKED.tmp" ||
    { echo "НЕ ВДАЛОСЯ: git show HEAD:$TRACKED_REL; settings.json не змінено" >&2; rollback_hint; exit 1; }
  mv "$TRACKED.tmp" "$TRACKED"
  # Проіндексована правка лишилася б в індексі: повертаємо індекс цього файла до HEAD.
  git -C "$ROOT" reset -q -- "$TRACKED_REL"
fi

# Крок 3 — перевірка.
echo
rc=0
bash "$INSTALLER" --check || rc=$?
if [[ -n "$(git -C "$ROOT" status --porcelain -- "$TRACKED_REL")" ]]; then
  echo "НЕ ВДАЛОСЯ: .claude/settings.json і далі відрізняється від git" >&2
  rc=1
fi
echo
if ((rc == 0)); then
  echo "Готово: дозволи — рівно профіль оркестратора, .claude/settings.json — як у git."
  echo "Перезапустіть сесію оркестратора, щоб Claude Code перечитав налаштування."
else
  echo "Перевірка не пройшла (код $rc) — див. вище." >&2
fi
echo "Відкат:"
[[ -z "$tracked_backup" ]] || echo "  cp '$tracked_backup' '$TRACKED'"
echo "  копія особистого файла — найновіша settings.local.*.json у $BACKUP_DIR"
exit "$rc"
