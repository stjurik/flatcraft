#!/bin/bash -p
# orch-agy-jail.sh — один виклик agy для оркестратора A8 в ізольованому просторі (bwrap).
#
# ЧОМУ ТАК. Рішення yurii 2026-12-22: крок оркестратора іде через agy, на квоті Google. У agy
# немає ні хуків, ні власної пісочниці ОС, а його список дозволів — обіцянка самої програми.
# Тому межу тримає ядро: agy бачить рівно те, що змонтовано нижче, і нічого більше.
#
#   видно на читання  — /usr, сертифікати й DNS, клон ~/hart, тека ~/input з даними кроку;
#   видно на запис    — ~/outbox (план дій і тексти), тимчасова копія ~/.gemini;
#   НЕ існує всередині — ключ GitHub App, ключ a8-ctl (/etc/a8), логін Claude Code, ~/state,
#                       теки інших користувачів, процеси хоста.
#
# Команд у профілі agy немає (orchestrator-permissions.json): дії назовні виконує крок поза
# ізоляцією, перевіривши кожен рядок плану. Справжня ~/.gemini всередину не йде — лише копія,
# яку після виклику видалено, тож виклик не змінить ні логіну, ні профілю наступного.
#
# МЕЖА. Мережа спільна з хостом: без неї agy не дістане до Google. Команд і ключів усередині
# немає, але сам agy бачить свій логін Google.
#
#   orch-agy-jail.sh <модель> <тайм-аут, с> <промпт> <тека звіту>
# Відповідь agy — <тека звіту>/agy.out, лог — <тека звіту>/agy.log. Код — код agy (124 — тайм-аут);
# 126 — відмова до запуску. Шви ORCH_* діють лише в копії з /tmp/, як у дверях.
set -uo pipefail
umask 077
PATH=/usr/local/bin:/usr/bin:/bin

HOME="$(getent passwd "$(id -u)" | cut -d: -f6)"
AGY=/usr/local/bin/agy
BWRAP=/usr/bin/bwrap
TEMPLATE=/usr/local/libexec/a8-orch/orchestrator-permissions.json
if [[ "$(readlink -f -- "${BASH_SOURCE[0]}")" == /tmp/* ]]; then
  HOME="${ORCH_HOME:-$HOME}"
  AGY="${ORCH_AGY:-$AGY}"
  BWRAP="${ORCH_BWRAP:-$BWRAP}"
  TEMPLATE="${ORCH_TEMPLATE:-$TEMPLATE}"
fi

refuse() {
  echo "orch-agy-jail: ВІДХИЛЕНО — $*" >&2
  exit 126
}
(($# == 4)) || refuse "потрібні модель, тайм-аут, промпт і тека звіту"
model="$1" timeout_s="$2" prompt="$3" report="$4"
[[ "$model" =~ ^[a-z0-9][a-z0-9.-]{2,60}$ ]] || refuse "модель поза форматом"
[[ "$timeout_s" =~ ^[1-9][0-9]{0,4}$ ]] || refuse "тайм-аут поза форматом"
[[ -n "$prompt" && -d "$report" ]] || refuse "порожній промпт чи немає теки звіту"
for d in hart input outbox .gemini .gemini/antigravity-cli; do
  [[ -d "$HOME/$d" && ! -L "$HOME/$d" ]] || refuse "немає теки ~/$d (або це симлінк)"
done

# Профіль дозволів: рівно ці чотири правила. Ширший шаблон (command, write_file(*)) — відмова.
perms="$(sed "s|@HOME@|$HOME|g" "$TEMPLATE" 2>/dev/null)"
jq -e --arg h "$HOME" '. == {
    allow: ["read_file(\($h)/hart)", "read_file(\($h)/input)", "write_file(\($h)/outbox)"],
    deny: ["write_file(/tmp)"]}' <<<"$perms" >/dev/null 2>&1 || refuse "шаблон дозволів не той"

run="$(mktemp -d "$HOME/.cache/orch-agy.XXXXXX" 2>/dev/null)" || {
  mkdir -p "$HOME/.cache" && run="$(mktemp -d "$HOME/.cache/orch-agy.XXXXXX")" || refuse "немає тимчасової теки"
}
trap 'rm -rf -- "$run"' EXIT
cp -a "$HOME/.gemini" "$run/gemini" || refuse "логін agy не скопійовано"
settings="$run/gemini/antigravity-cli/settings.json"
[[ -L "$settings" ]] && refuse "settings.json agy — симлінк"
[[ -f "$settings" ]] || echo '{}' >"$settings"
jq --argjson p "$perms" '.permissions = $p' "$settings" >"$run/settings.json" 2>/dev/null &&
  mv -f "$run/settings.json" "$settings" || refuse "профіль agy не записано"
: >"$run/gemini/agy.log"

JAIL=("$BWRAP" --unshare-all --share-net --die-with-parent --new-session --clearenv
  --setenv PATH /usr/local/bin:/usr/bin:/bin --setenv HOME "$HOME" --setenv LANG C.UTF-8
  --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/sbin /sbin
  --symlink usr/lib /lib --symlink usr/lib64 /lib64
  --ro-bind /etc/ssl /etc/ssl --ro-bind /etc/passwd /etc/passwd --ro-bind /etc/hosts /etc/hosts
  --ro-bind-try /etc/nsswitch.conf /etc/nsswitch.conf --ro-bind-try /etc/ca-certificates /etc/ca-certificates
  --ro-bind "$(readlink -f /etc/resolv.conf)" /etc/resolv.conf
  --proc /proc --dev /dev --tmpfs /tmp
  --ro-bind "$HOME/hart" "$HOME/hart" --ro-bind "$HOME/input" "$HOME/input"
  --bind "$HOME/outbox" "$HOME/outbox" --bind "$run/gemini" "$HOME/.gemini"
  --remount-ro / --chdir "$HOME/hart")

rc=0
timeout --kill-after=30 "$timeout_s" "${JAIL[@]}" "$AGY" -p "$prompt" --model "$model" \
  --log-file "$HOME/.gemini/agy.log" </dev/null >"$report/agy.out" 2>&1 || rc=$?
# Лог — шлях, який писав agy: беремо лише звичайний файл.
if [[ -f "$run/gemini/agy.log" && ! -L "$run/gemini/agy.log" ]]; then
  cp --no-dereference "$run/gemini/agy.log" "$report/agy.log"
else
  : >"$report/agy.log"
fi
exit "$rc"
