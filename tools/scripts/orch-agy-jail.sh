#!/bin/bash -p
# orch-agy-jail.sh — один виклик agy для оркестратора A8 в ізольованому просторі (bwrap).
#
# ЧОМУ ТАК. Рішення yurii 2026-12-22: крок оркестратора іде через agy, на квоті Google. У agy
# немає ні хуків, ні власної пісочниці ОС, а його список дозволів — обіцянка самої програми.
# Тому межу тримає ядро: agy бачить рівно те, що змонтовано нижче, і нічого більше.
#
#   видно на читання  — /usr, сертифікати, клон ~/hart, тека ~/input з даними кроку;
#   видно на запис    — ~/outbox (план дій і тексти), тимчасова копія ~/.gemini, власна /tmp;
#   видно в мережі    — лише сервери Google з orch-egress.py, і лише HTTPS;
#   НЕ існує всередині — ключ GitHub App, ключ a8-ctl (/etc/a8), логін Claude Code, ~/state,
#                       теки інших користувачів, процеси хоста, його мережа й сокети.
#
# Команд у ПРОФІЛІ agy немає (orchestrator-permissions.json), хоча програми з /usr усередині
# лежать: якби agy порушив профіль, його тримали б лише монтування й мережа вище. Дії назовні виконує крок поза
# ізоляцією, перевіривши кожен рядок плану. Справжня ~/.gemini всередину не йде — лише копія,
# яку після виклику видалено, тож виклик не змінить ні логіну, ні профілю наступного.
#
# МЕЖА. agy бачить копію свого логіну Google і може звертатись до дозволених серверів Google:
# вкрадений логін діє з будь-якої машини, доки його не відкликано. Тому акаунт — окремий.
#
#   orch-agy-jail.sh <модель> <тайм-аут, с> <промпт> <тека звіту>
# Відповідь agy — <тека звіту>/agy.out, лог — agy.log, звернення в мережу — egress.log (там само). Код — код agy (124 — тайм-аут);
# 126 — відмова до запуску. Шви ORCH_* діють лише в копії з /tmp/, як у дверях.
set -uo pipefail
umask 077
PATH=/usr/local/bin:/usr/bin:/bin

HOME="$(getent passwd "$(id -u)" | cut -d: -f6)"
AGY=/usr/local/bin/agy
BWRAP=/usr/bin/bwrap
EGRESS=/usr/local/libexec/a8-orch/orch-egress.py
TEMPLATE=/usr/local/libexec/a8-orch/orchestrator-permissions.json
if [[ "$(readlink -f -- "${BASH_SOURCE[0]}")" == /tmp/* ]]; then
  HOME="${ORCH_HOME:-$HOME}"
  AGY="${ORCH_AGY:-$AGY}"
  BWRAP="${ORCH_BWRAP:-$BWRAP}"
  EGRESS="${ORCH_EGRESS:-$EGRESS}"
  TEMPLATE="${ORCH_TEMPLATE:-$TEMPLATE}"
fi

refuse() {
  echo "orch-agy-jail: ВІДХИЛЕНО — $*" >&2
  exit 126
}
(($# == 4)) || refuse "потрібні модель, тайм-аут, промпт і тека звіту"
model="$1" timeout_s="$2" prompt="$3" report="$4"
[[ "$model" =~ ^[a-z0-9][a-z0-9.-]{2,60}$ ]] || refuse "модель поза форматом"
[[ "$timeout_s" =~ ^[1-9][0-9]{0,3}$ ]] || refuse "тайм-аут поза форматом"
[[ -n "$prompt" && -d "$report" && ! -L "$report" ]] || refuse "порожній промпт чи немає теки звіту"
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
# Копії логіну, які лишив виклик, убитий без прибирання. Довше трьох годин виклик не триває.
find "$HOME/.cache" -maxdepth 1 -name 'orch-agy.*' -mmin +180 -exec chmod -R u+rwX -- {} + -exec rm -rf -- {} + 2>/dev/null
jail_pid="" egress_pid=""
cleanup() {
  [[ -n "$jail_pid" ]] && kill "$jail_pid" 2>/dev/null && wait "$jail_pid" 2>/dev/null
  [[ -n "$egress_pid" ]] && kill "$egress_pid" 2>/dev/null && wait "$egress_pid" 2>/dev/null
  # Без chmod тека з правами 0000, яку agy лишив би в копії, не дала б видалити логін.
  chmod -R u+rwX -- "$run" 2>/dev/null
  rm -rf -- "$run"
}
trap cleanup EXIT
trap 'exit 143' TERM INT HUP
cp -a "$HOME/.gemini" "$run/gemini" || refuse "логін agy не скопійовано"
settings="$run/gemini/antigravity-cli/settings.json"
[[ -L "$settings" ]] && refuse "settings.json agy — симлінк"
# Порожній чи зіпсований файл — теж «немає»: інакше agy стартував би без профілю.
jq -es 'length == 1 and (.[0] | type == "object")' "$settings" >/dev/null 2>&1 || echo '{}' >"$settings"
jq --argjson p "$perms" '.permissions = $p' "$settings" >"$run/settings.json" 2>/dev/null &&
  jq -es --argjson p "$perms" 'length == 1 and .[0].permissions == $p' "$run/settings.json" >/dev/null 2>&1 &&
  mv -f "$run/settings.json" "$settings" || refuse "профіль agy не записано"
rm -f -- "$run/gemini/agy.log" "$report"/{agy.out,agy.log}
# Журнал мережі дописуємо: інакше відхилене в першому колі зникло б після другого.
echo "== $(date -u +%FT%TZ) $model" >>"$report/egress.log" || refuse "журнал мережі не відкрито"

# Вихід у мережу: посередник поза ізоляцією, усередину йде лише його сокет.
clean=(env -i PATH="$PATH" LANG=C.UTF-8)
"${clean[@]}" "$EGRESS" outside "$run/egress.sock" "$report/egress.log" </dev/null >/dev/null 2>&1 &
egress_pid=$!
for ((i = 0; i < 100; i++)); do
  [[ -S "$run/egress.sock" ]] || ! kill -0 "$egress_pid" 2>/dev/null && break
  sleep 0.1
done
[[ -S "$run/egress.sock" ]] || refuse "посередник мережі не стартував"

JAIL=("$BWRAP" --unshare-all --die-with-parent --new-session --clearenv
  --setenv PATH /usr/local/bin:/usr/bin:/bin --setenv HOME "$HOME" --setenv LANG C.UTF-8
  --ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/sbin /sbin
  --symlink usr/lib /lib --symlink usr/lib64 /lib64
  --ro-bind /etc/ssl/certs /etc/ssl/certs --ro-bind /etc/passwd /etc/passwd --ro-bind /etc/hosts /etc/hosts
  --ro-bind-try /etc/nsswitch.conf /etc/nsswitch.conf --ro-bind-try /etc/ca-certificates /etc/ca-certificates
  --ro-bind-try /etc/alternatives /etc/alternatives
  --proc /proc --dev /dev --tmpfs /tmp
  --ro-bind "$HOME/hart" "$HOME/hart" --ro-bind "$HOME/input" "$HOME/input"
  --bind "$HOME/outbox" "$HOME/outbox" --bind "$run/gemini" "$HOME/.gemini"
  --ro-bind "$EGRESS" /run/egress.py --ro-bind "$run/egress.sock" /run/egress.sock
  --remount-ro / --chdir "$HOME/hart")

rc=0
timeout --kill-after=30 "$timeout_s" "${JAIL[@]}" /run/egress.py inside /run/egress.sock "$AGY" -p "$prompt" --model "$model" \
  --log-file "$HOME/.gemini/agy.log" </dev/null >"$report/agy.out" 2>&1 &
jail_pid=$!
wait "$jail_pid" || rc=$?
jail_pid=""
# Лог — шлях, який писав agy: беремо лише звичайний файл.
if [[ -f "$run/gemini/agy.log" && ! -L "$run/gemini/agy.log" ]]; then
  cp --no-dereference "$run/gemini/agy.log" "$report/agy.log"
else
  : >"$report/agy.log"
fi
exit "$rc"
