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
#   2. трекований `.claude/settings.json` — як у коміті HEAD (копія — поза репо);
#   3. `install-orchestrator-profile.sh --check` — профіль на місці.
#
# Крок 1 іде першим навмисно: якщо інсталятор відмовить (немає зв'язку з origin,
# небезпечний профіль), не змінено нічого, і черга A8 не губиться.
#
# Використання (з кореня ~/hart, на main):
#   bash tools/scripts/t470-trim-permissions.sh           # лише показати, що зміниться
#   bash tools/scripts/t470-trim-permissions.sh --apply   # змінити (з копіями)
#
# Відкат: команди `cp …` друкуються наприкінці --apply.
set -euo pipefail

ROOT="$(git rev-parse --show-toplevel)"
TRACKED="$ROOT/.claude/settings.json"
LOCAL="$ROOT/.claude/settings.local.json"
PROFILE_PATH=".claude/settings.orchestrator.json"
# Той самий каталог копій, що й в інсталятора: поза репозиторієм.
BACKUP_DIR="${FLATCRAFT_BACKUP_DIR:-$HOME/.flatcraft-backups}"
# Тест підміняє інсталятор заглушкою; у житті — файл із цього ж дерева.
INSTALLER="${TRIM_INSTALLER:-$ROOT/tools/scripts/install-orchestrator-profile.sh}"
# Правила черги A8, без яких оркестратор не працює (рішення yurii #231).
A8_CTL_RULES=('Bash(ssh a8-ctl status)' 'Bash(ssh a8-ctl enqueue)' 'Bash(ssh a8-ctl requeue *)')

MODE="${1:-}"
if (($# > 1)) || [[ -n "$MODE" && "$MODE" != --apply ]]; then
  echo "використання: $(basename "$0") [--apply]" >&2
  exit 2
fi

# Що в git: settings.json і профіль — з коміту HEAD, а не з робочого дерева, бо саме
# робоче дерево тут і зіпсоване.
want_tracked="$(git -C "$ROOT" show "HEAD:.claude/settings.json" 2>/dev/null)" || {
  echo "відмова: у коміті HEAD немає .claude/settings.json — нічого не змінено" >&2
  exit 2
}
profile="$(git -C "$ROOT" show "HEAD:$PROFILE_PATH" 2>/dev/null)" || {
  echo "відмова: у коміті HEAD немає $PROFILE_PATH — нічого не змінено" >&2
  exit 2
}
for r in "${A8_CTL_RULES[@]}"; do
  jq -e --arg r "$r" '(.permissions.allow // []) | index($r) != null' <<<"$profile" >/dev/null || {
    echo "відмова: у профілі оркестратора на HEAD немає «$r»." >&2
    echo "  Без нього оркестратор втратить чергу A8. Спершу оновіть main (git pull) — нічого не змінено" >&2
    exit 2
  }
done
# Робоче дерево профілю мусить збігатися з HEAD: інсталятор читає саме файл.
if ! git -C "$ROOT" diff --quiet HEAD -- "$PROFILE_PATH"; then
  echo "відмова: $PROFILE_PATH у робочому дереві відрізняється від HEAD — нічого не змінено" >&2
  exit 2
fi

# Порожній чи відсутній файл читаємо як `{}`.
read_json() { # read_json <файл>
  if [[ -s "$1" ]]; then cat "$1"; else echo '{}'; fi
}
cur_tracked="$(read_json "$TRACKED")"
cur_local="$(read_json "$LOCAL")"
jq -e 'type == "object"' <<<"$cur_tracked" >/dev/null 2>&1 || {
  echo "відмова: $TRACKED — не JSON-об'єкт; нічого не змінено" >&2
  exit 2
}
jq -e 'type == "object"' <<<"$cur_local" >/dev/null 2>&1 || {
  echo "відмова: $LOCAL — не JSON-об'єкт; нічого не змінено" >&2
  exit 2
}

# Різниця множин allow: «було мінус стане».
minus() { # minus <json-a> <json-b> — allow з a, яких немає в b, по рядку
  jq -rn --argjson a "$1" --argjson b "$2" \
    '((($a.permissions.allow // []) - ($b.permissions.allow // [])) | unique)[]'
}
tracked_gone="$(minus "$cur_tracked" "$want_tracked")"
tracked_same=0
[[ "$(jq -S . <<<"$cur_tracked")" == "$(jq -S . <<<"$want_tracked")" ]] && tracked_same=1
local_gone="$(minus "$cur_local" "$profile")"
local_new="$(minus "$profile" "$cur_local")"

list() { # list <рядки> — маркований перелік або «—»
  if [[ -n "$1" ]]; then sed 's/^/     • /' <<<"$1"; else echo "     —"; fi
}
count() { # count <рядки>
  if [[ -n "$1" ]]; then wc -l <<<"$1" | tr -d ' '; else echo 0; fi
}

echo "1. Особистий .claude/settings.local.json → рівно профіль оркестратора"
echo "   (allow, additionalDirectories і хуки — з профілю; ваші deny/ask лишаються)."
echo "   Прибирається дозволів: $(count "$local_gone")"
list "$local_gone"
echo "   Додається з профілю: $(count "$local_new")"
list "$local_new"
echo
echo "2. Трекований .claude/settings.json → як у git (коміт HEAD)."
if ((tracked_same)); then
  echo "   Уже як у git — без змін."
else
  echo "   Прибирається дозволів: $(count "$tracked_gone")"
  list "$tracked_gone"
  other="$(jq -rn --argjson a "$cur_tracked" --argjson b "$want_tracked" \
    '[$a | keys[] | select(. != "permissions" and ($a[.] != $b[.]))] | join(", ")')"
  [[ -z "$other" ]] || echo "   Інші ключі, що повертаються до git: $other"
fi
echo

if [[ "$MODE" != --apply ]]; then
  echo "Нічого не змінено. Застосувати: bash tools/scripts/t470-trim-permissions.sh --apply"
  exit 0
fi

# ── --apply ──────────────────────────────────────────────────────────────────
umask 077
mkdir -p "$BACKUP_DIR"
stamp="$(date +%Y%m%dT%H%M%S)"

# Крок 1 — інсталятор. Він сам робить копію локального файла і сам відмовляє, не
# змінивши нічого. Відмова тут = стоп до будь-якої зміни трекованого файла.
if ! bash "$INSTALLER" --replace; then
  echo "відмова: інсталятор не застосував профіль — .claude/settings.json не змінено" >&2
  exit 1
fi

# Крок 2 — трекований файл. Копія поза репо, запис через тимчасовий файл.
tracked_backup=""
if ((!tracked_same)); then
  if [[ -e "$TRACKED" ]]; then
    tracked_backup="$BACKUP_DIR/settings.json.$stamp.json"
    cp -p "$TRACKED" "$tracked_backup"
    chmod 600 "$tracked_backup"
  fi
  # Байти — прямо з git, а не через змінну: $(…) зрізає кінцеві переводи рядка.
  git -C "$ROOT" show "HEAD:.claude/settings.json" >"$TRACKED.tmp"
  mv "$TRACKED.tmp" "$TRACKED"
fi

# Крок 3 — перевірка.
echo
rc=0
bash "$INSTALLER" --check || rc=$?
if [[ -n "$(git -C "$ROOT" status --porcelain -- .claude/settings.json)" ]]; then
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
