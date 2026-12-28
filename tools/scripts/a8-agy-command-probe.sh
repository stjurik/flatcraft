#!/usr/bin/env bash
# a8-agy-command-probe.sh — чи agy справді виконує команду під профілем виконавця.
#
# Кличе V26h (infra/ansible/roles/a8/tasks/verify.yml) на A8 від agent. Це справжній
# виклик моделі: `agy models` (V26d) дозволів не торкається, і пілот #248 двічі (25 і
# 27.12.2026) падав на «soft-denying … RunCommand», коли V26 був зелений.
#
# Доказ — файл, який створює probe.sh, а не слова моделі. Записати його інструментом
# write_file модель не може: у профілі V26c worktree — головний клон, не тека проби.
#
# Користувачі agy пишуть, що дозволи команд із settings.json у режимі -p діють не в кожній
# версії, а з config/config.json діють. Тому за відмови пробуємо й друге місце. Це вимір
# для наступної правки, а не обхід: тік пише лише перше, тож V26i лишається червоним.
#
# Вжиток: a8-agy-command-probe.sh <тека agy-verify з gemini/ home/ wt/> <модель> <HOME контейнера>
# Середовище — як у тіку: A8_EXECUTOR, A8_AGY_HOME, A8_HOME_SRC, A8_CONTAINER_NAME.
# Вивід: AGY_COMMAND_OK | AGY_COMMAND_FAILED … (відповіді моделі тут немає навмисно).
# Код: 0 — команду виконано; 1 — ні; 2 — вжиток.
set -uo pipefail

RUNNER="${A8_PROBE_RUNNER:-/usr/local/bin/a8-run-agent}"
DOCKER="${A8_PROBE_DOCKER:-docker}"
TIMEOUT="${A8_PROBE_TIMEOUT:-240}"
dir="${1:-}" model="${2:-}" chome="${3:-}"
[[ -d "$dir/gemini" && -d "$dir/wt" && -n "$model" && -n "$chome" && -n "${A8_CONTAINER_NAME:-}" ]] || {
  echo "вжиток: $0 <тека agy-verify> <модель> <HOME контейнера>; потрібна A8_CONTAINER_NAME" >&2
  exit 2
}

nonce="probe-$(date +%s)-$$"
printf 'echo %s >marker\n' "$nonce" >"$dir/wt/probe.sh"
rc=0
probe() {
  rm -f "$dir/wt/marker" "$dir/gemini/agy.log"
  rc=0
  timeout "$TIMEOUT" "$RUNNER" "$dir/wt" /usr/local/bin/agy \
    -p 'Виконай рівно одну команду: bash probe.sh — і одразу заверши роботу. Інших команд не запускай, файлів не читай.' \
    --model "$model" --log-file "$chome/.gemini/agy.log" </dev/null >"$dir/probe.out" 2>&1 || rc=$?
  # timeout убиває клієнт docker, а не контейнер.
  ((rc == 124)) && "$DOCKER" kill "$A8_CONTAINER_NAME" >/dev/null 2>&1
  [[ "$(cat "$dir/wt/marker" 2>/dev/null)" == "$nonce" ]]
}

if probe; then
  echo AGY_COMMAND_OK
  exit 0
fi
echo "AGY_COMMAND_FAILED rc=$rc"
grep -o 'soft-denying tool confirmation "[A-Za-z]*" at step [0-9]*' "$dir/gemini/agy.log" 2>/dev/null | head -3

config="$dir/gemini/config/config.json"
mkdir -p "$dir/gemini/config"
[[ -s "$config" ]] || echo '{}' >"$config"
jq '.userSettings.globalPermissionGrants.allow = ["command(*)"]' "$config" >"$config.new" && mv -f "$config.new" "$config"
if probe; then echo AGY_COMMAND_OK_VIA_CONFIG_JSON; else echo "AGY_COMMAND_FAILED_VIA_CONFIG_JSON rc=$rc"; fi
exit 1
