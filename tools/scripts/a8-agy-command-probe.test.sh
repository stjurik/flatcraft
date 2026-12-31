#!/usr/bin/env bash
# a8-agy-command-probe.test.sh — тест проби V26h на заглушці обгортки: без docker, без agy.
# Чого НЕ доводить: що справжній agy пускає команду — це каже лише сама проба на A8.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="${A8_PROBE_UNDER_TEST:-$HERE/a8-agy-command-probe.sh}"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
fail=0
ok() { [[ -n "${QUIET:-}" ]] || echo "✓ $1"; }
bad() { [[ -n "${QUIET:-}" ]] || echo "✗ $1"; fail=1; }

cat >"$TMP/runner" <<'S'
#!/usr/bin/env bash
# STUB: ok — виконує команду; denied — відмова; config — виконує лише з config.json;
# talk — модель каже, що виконала, але файла немає; hang — зависає.
echo "$*" >>"$STUB_LOG"
echo "$A8_CONTAINER_NAME" >>"$STUB_LOG.names"
wt="$1"
v="${wt%/wt}"
run() { (cd "$wt" && bash probe.sh); }
deny() { echo 'I1227 x.go:1] Print mode: soft-denying tool confirmation "RunCommand" at step 2 user@example.com' >"$v/gemini/agy.log"; }
case "$STUB" in
  ok) run ;;
  denied) deny ;;
  config) if jq -e '.userSettings.globalPermissionGrants.allow == ["command(*)"] and .keep == 1' "$v/gemini/config/config.json" >/dev/null 2>&1; then run; else deny; fi ;;
  fake) sed 's/^ln -s //; s/ marker$//' "$wt/probe.sh" >"$wt/marker" ;;
  rule) echo "command(x) Matches user-configured deny rule" ;;
  talk) echo "Готово, виконано bash probe.sh" ;;
  hang) sleep 5 ;;
esac
S
# Контейнер зникає лише з третього inspect: так видно, чи скрипт справді чекає.
cat >"$TMP/docker" <<'S'
#!/usr/bin/env bash
echo "$*" >>"$DOCKER_LOG"
[[ "$1" != inspect || "$(grep -c '^inspect' "$DOCKER_LOG")" -lt 3 ]]
S
chmod +x "$TMP/runner" "$TMP/docker"
export A8_PROBE_RUNNER="$TMP/runner" A8_PROBE_DOCKER="$TMP/docker" A8_CONTAINER_NAME=probe-c A8_KILL_WAIT_S=0
export STUB_LOG="$TMP/calls" DOCKER_LOG="$TMP/docker-calls"

case_() { # case_ <заглушка> — свіжа тека, запуск; out і rc
  rm -rf "$TMP/v" "$STUB_LOG" "$STUB_LOG.names" "$DOCKER_LOG"
  mkdir -p "$TMP/v/gemini/config" "$TMP/v/wt" "$TMP/v/home"
  echo '{"keep":1}' >"$TMP/v/gemini/config/config.json"
  [[ -z "${CONFIG:-}" ]] || echo "$CONFIG" >"$TMP/v/gemini/config/config.json"
  case "${LINK:-}" in
    config) rm -r "$TMP/v/gemini/config" && ln -s "$TMP/outside" "$TMP/v/gemini/config" ;;
    config/config.json) ln -sf "$TMP/outside/config.json" "$TMP/v/gemini/config/config.json" ;;
  esac
  rc=0
  out="$(STUB="$1" A8_PROBE_TIMEOUT="${2:-10}" bash "$SCRIPT" "$TMP/v" gemini-x /c/home 2>&1)" || rc=$?
}

case_ ok
[[ $rc -eq 0 && "$out" == AGY_COMMAND_OK && "$(wc -l <"$STUB_LOG")" -eq 1 ]] &&
  grep -q -- "/usr/local/bin/agy -p .*bash probe.sh.* --model gemini-x --log-file /c/home/.gemini/agy.log" "$STUB_LOG" &&
  ok "команду виконано → OK, один виклик моделі" || bad "ok: rc=$rc $out"
case_ denied
[[ $rc -eq 1 && "$out" == *'soft-denying tool confirmation "RunCommand" at step 2'* && "$out" == *"AGY_COMMAND_FAILED_VIA_CONFIG_JSON"* ]] &&
  ok "відмова → код 1 і назва інструмента" || bad "denied: rc=$rc $out"
[[ "$out" != *example.com* ]] && ok "решти рядка логу (акаунт) у виводі немає" || bad "у виводі зайве: $out"
case_ config
[[ $rc -eq 1 && "$out" == *AGY_COMMAND_OK_VIA_CONFIG_JSON* && "$out" == AGY_COMMAND_FAILED* ]] &&
  ok "спрацювало лише config.json → названо, але код 1; решту config.json збережено" || bad "config: rc=$rc $out"
[[ "$(paste -sd' ' "$STUB_LOG.names")" == "probe-c-1 probe-c-2" ]] &&
  ok "друга спроба — під іншим ім'ям контейнера" || bad "імена: $(paste -sd' ' "$STUB_LOG.names")"
for link in config config/config.json; do
  rm -rf "$TMP/outside"
  mkdir -p "$TMP/outside"
  echo '{"host":1}' >"$TMP/outside/config.json"
  LINK="$link" case_ denied
  [[ $rc -eq 1 && "$out" == *AGY_CONFIG_SYMLINK* && "$(cat "$TMP/outside/config.json")" == '{"host":1}' && "$(wc -l <"$STUB_LOG")" -eq 1 ]] &&
    ok "симлінк $link → відмова, ціль не змінено" || bad "симлінк $link: rc=$rc $out; $(cat "$TMP/outside/config.json")"
done
CONFIG='[]' case_ denied
[[ $rc -eq 1 && "$out" == *AGY_CONFIG_INVALID* && "$out" != *VIA_CONFIG_JSON* && "$(wc -l <"$STUB_LOG")" -eq 1 ]] &&
  ok "config.json не об'єкт → названо, другого виклику моделі немає" || bad "config []: rc=$rc $out"
case_ talk
[[ $rc -eq 1 && "$out" != *AGY_COMMAND_OK* && "$out" != *Готово* ]] && ok "слова моделі без файла — не доказ" || bad "talk: rc=$rc $out"
case_ fake
[[ $rc -eq 1 && "$out" != *AGY_COMMAND_OK* ]] && ok "файл, записаний без команди, — не доказ" || bad "fake: rc=$rc $out"
case_ rule
[[ $rc -eq 1 && "$out" == *"правило deny профілю"* ]] && ok "відмова за правилом deny названа" || bad "rule: rc=$rc $out"
case_ hang 1
[[ $rc -eq 1 && "$out" == *"rc=124"* ]] && grep -qx "kill probe-c-1" "$DOCKER_LOG" &&
  [[ "$(wc -l <"$STUB_LOG")" -eq 1 && "$(grep -c '^inspect probe-c-1$' "$DOCKER_LOG")" -eq 3 ]] &&
  ok "тайм-аут → контейнер убито, дочекались зникнення, другого виклику моделі немає" || bad "hang: rc=$rc $out"
rc=0
bash "$SCRIPT" "$TMP/nema" m /c >/dev/null 2>&1 || rc=$?
[[ $rc -eq 2 ]] && ok "немає теки → код 2" || bad "вжиток: rc=$rc"

if [[ -z "${A8_PROBE_UNDER_TEST:-}" ]]; then
  if ((fail)); then
    echo "✗ мутації не ганялись: базовий набір червоний"
    exit 1
  fi
  n=0
  mutate() { # mutate <назва> <perl-вираз>
    n=$((n + 1))
    perl -0pe "$2" "$SCRIPT" >"$TMP/m$n.sh"
    if cmp -s "$TMP/m$n.sh" "$SCRIPT" || ! bash -n "$TMP/m$n.sh" 2>/dev/null; then
      bad "мутація «$1» застаріла"
    elif QUIET=1 A8_PROBE_UNDER_TEST="$TMP/m$n.sh" bash "$0" >/dev/null 2>&1; then
      bad "мутація «$1» вижила"
    else
      ok "мутація «$1» убита"
    fi
  }
  mutate "вірить коду виходу, а не файлу" 's/  \[\[ "\$\(readlink "\$dir\/wt\/marker".*\n/  ((rc == 0))\n/'
  mutate "контейнер лишається після тайм-ауту" 's/    "\$DOCKER" kill .*\n//'
  mutate "зникнення контейнера не чекає" 's/ \|\| break\n/; break\n/'
  mutate "негодний config.json — друга спроба" 's/(AGY_CONFIG_INVALID.*\n)  exit 1\n/$1/'
  mutate "одне ім'я контейнера на дві спроби" 's/"\$base-\$1"/"\$base"/'
  mutate "друга спроба за будь-якого збою" 's/\[\[ -n "\$denied" \]\] \|\| exit 1\n//'
  mutate "доказ — будь-який файл" 's/readlink/cat/'
  mutate "симлінк теки config не перевірено" 's/-L "\$dir\/gemini\/config" \|\| //'
  mutate "симлінк config.json не перевірено" 's/-L "\$config" \|\| //'
  mutate "друге місце видано за успіх" 's/exit 1\n$/exit 0\n/'
  mutate "друкує весь лог" 's/grep -o /grep /'
  mutate "config.json перезаписано" 's/\[\[ -s "\$config" \]\] \|\| //'
fi
((fail == 0)) && echo "Усі тести пройдено."
exit "$fail"
