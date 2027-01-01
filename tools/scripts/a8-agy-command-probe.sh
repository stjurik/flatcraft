#!/usr/bin/env bash
# a8-agy-command-probe.sh — чи agy справді виконує команду під профілем виконавця.
#
# Кличе V26h (infra/ansible/roles/a8/tasks/verify.yml) на A8 від agent. Це справжній
# виклик моделі: `agy models` (V26d) дозволів не торкається, і пілот #248 двічі (25 і
# 27.12.2026) падав на «soft-denying … RunCommand», коли V26 був зелений.
#
# Доказ — симлінк, який створює probe.sh, а не слова моделі. Інструментом write_file
# симлінка не зробити, тож підробити доказ без запуску команди модель не може. Читати
# теку проби профіль дозволяє (V26c): цікавість моделі не дає хибної відмови.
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
printf 'ln -s %s marker\n' "$nonce" >"$dir/wt/probe.sh"
rc=0
base="$A8_CONTAINER_NAME"
probe() { # probe <номер спроби>
  # Своє ім'я на спробу: вбитий контейнер зникає не миттю, і docker відмовив би другій.
  export A8_CONTAINER_NAME="$base-$1"
  rm -f "$dir/wt/marker" "$dir/gemini/agy.log"
  rc=0
  timeout "$TIMEOUT" "$RUNNER" "$dir/wt" /usr/local/bin/agy \
    -p 'Виконай рівно одну команду: bash probe.sh — і одразу заверши роботу. Інших команд не запускай, файлів не читай.' \
    --model "$model" --log-file "$chome/.gemini/agy.log" </dev/null >"$dir/probe.out" 2>&1 || rc=$?
  # timeout убиває клієнт docker, а не контейнер.
  if ((rc == 124)); then
    "$DOCKER" kill "$A8_CONTAINER_NAME" >/dev/null 2>&1
    # Далі verify прибирає змонтовану теку, а повтор бере те саме ім'я: чекаємо, доки зникне.
    for _ in $(seq 1 "${A8_KILL_WAIT_TRIES:-10}"); do
      "$DOCKER" inspect "$A8_CONTAINER_NAME" >/dev/null 2>&1 || break
      sleep "${A8_KILL_WAIT_S:-1}"
    done
  fi
  [[ "$(readlink "$dir/wt/marker" 2>/dev/null)" == "$nonce" ]]
}

if probe 1; then
  echo AGY_COMMAND_OK
  exit 0
fi
echo "AGY_COMMAND_FAILED rc=$rc"
denied="$(grep -o 'soft-denying tool confirmation "[A-Za-z]*" at step [0-9]*' "$dir/gemini/agy.log" 2>/dev/null | head -3)"
grep -q 'Matches user-configured deny rule' "$dir/probe.out" && echo "правило deny профілю"
# Друге місце має сенс лише після відмови в дозволі: тайм-ауту, квоти чи відмови обгортки
# воно не змінить, а коштує ще один виклик моделі.
[[ -n "$denied" ]] || exit 1
echo "$denied"

config="$dir/gemini/config/config.json"
# Симлінк у скопійованій теці повів би запис нижче за межі копії — як у тіку, відмова.
if [[ -L "$dir/gemini/config" || -L "$config" || -L "$config.new" ]]; then
  echo "AGY_CONFIG_SYMLINK: другого місця не пробую — config у теці agy є симлінком"
  exit 1
fi
mkdir -p "$dir/gemini/config"
[[ -s "$config" ]] || echo '{}' >"$config"
if ! jq '.userSettings.globalPermissionGrants.allow = ["command(*)"]' "$config" >"$config.new" 2>/dev/null; then
  echo "AGY_CONFIG_INVALID: другого місця не пробую — config.json не є об'єктом JSON"
  exit 1
fi
mv -f "$config.new" "$config"
if probe 2; then echo AGY_COMMAND_OK_VIA_CONFIG_JSON; else echo "AGY_COMMAND_FAILED_VIA_CONFIG_JSON rc=$rc"; fi
exit 1
