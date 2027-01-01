#!/usr/bin/env bash
# install-dash-timer.sh — поставити або зняти на T470 таймер пульта (#459).
#
# Ставить у systemd КОРИСТУВАЧА (без sudo) юніти з tools/systemd/ і доповнення з PATH: служба
# не читає ~/.bashrc, тож не бачила б node з nvm чи gh з ~/.local/bin. Код пульта таймер бере
# з окремого клону ~/hart-pult-src, який сам тримає на main (причина — у hart-pult.service).
#
# Таймер вмикається лише після вдалого пробного запуску: інакше «встановлено» означало б
# службу, яка падає кожні 15 хвилин. Повторний запуск безпечний — так само й оновлюють.
#
# Використання (з ~/hart, на main): install-dash-timer.sh [--check | --uninstall]
#   --check     — лише сказати, чи встановлене збігається з git; нічого не змінює.
#   --uninstall — зупинити таймер і прибрати юніти. Клон і ~/hart-pult лишаються.
# Вихід: 0 — гаразд; 1 — не встановлено чи пробний запуск упав; 2 — відмова.
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SRC="$ROOT/tools/systemd"
UNITS="$HOME/.config/systemd/user"
DROPIN="$UNITS/hart-pult.service.d/path.conf"
CLONE="$HOME/hart-pult-src"
URL="https://github.com/stjurik/flatcraft.git"

die() { # die <код> <причина>
  echo "відмова: $2" >&2
  exit "$1"
}

MODE="${1:-}"
(($# <= 1)) && [[ -z "$MODE" || "$MODE" == --check || "$MODE" == --uninstall ]] ||
  die 2 "використання: install-dash-timer.sh [--check | --uninstall]"
systemctl --user show-environment >/dev/null 2>&1 ||
  die 2 "systemd користувача тут не працює (у WSL — «systemd=true» в /etc/wsl.conf) — нічого не змінено"

clone_ok() { # справжній окремий клон flatcraft. Симлінк на ~/hart теж «клон», але служба стерла б там правки
  [[ ! -L "$CLONE" && "$(git -C "$CLONE" rev-parse --show-toplevel 2>/dev/null)" == "$(realpath "$CLONE")" &&
    "$(git -C "$CLONE" config --get remote.origin.url)" == "$URL" ]]
}

if [[ "$MODE" == --uninstall ]]; then
  if [[ -e "$UNITS/hart-pult.timer" ]]; then
    systemctl --user disable --now hart-pult.timer || die 1 "таймер не зупинено — юніти лишились"
  fi
  rm -f -- "$UNITS/hart-pult.timer" "$UNITS/hart-pult.service" "$DROPIN"
  [[ ! -d "${DROPIN%/*}" ]] || rmdir --ignore-fail-on-non-empty -- "${DROPIN%/*}"
  systemctl --user daemon-reload || die 1 "systemd не перечитав юнітів"
  echo "знято. Лишились $CLONE і ~/hart-pult — за потреби приберіть руками"
  exit 0
fi

# PATH для служби: теки потрібних програм і системні.
path=""
for tool in node gh jq python3 git flock agy; do
  bin="$(type -P "$tool")" || {
    [[ "$tool" == agy ]] && continue # без нього «Довідка» чесно пише, що моделей не виміряно
    die 2 "немає програми $tool — нічого не змінено"
  }
  dir="$(cd "$(dirname "$bin")" && pwd)"
  # У юніті «%» і лапки мають власне значення, а «:» розриває PATH.
  [[ "$dir" =~ ^[A-Za-z0-9/._+@-]+$ ]] || die 2 "тека програми $tool має незвичний шлях — нічого не змінено"
  [[ ":$path:" == *":$dir:"* ]] || path="${path:+$path:}$dir"
done
for dir in /usr/local/bin /usr/bin /bin; do
  [[ ":$path:" == *":$dir:"* ]] || path="$path:$dir"
done
dropin_text="$(printf '[Service]\nEnvironment="PATH=%s"' "$path")"

if [[ "$MODE" == --check ]]; then
  for u in hart-pult.service hart-pult.timer; do
    cmp -s -- "$SRC/$u" "$UNITS/$u" || die 1 "$u не встановлено або відрізняється від git"
  done
  [[ "$(cat -- "$DROPIN" 2>/dev/null)" == "$dropin_text" ]] || die 1 "PATH служби застарів — запустіть без --check"
  clone_ok || die 1 "$CLONE немає або це не клон flatcraft"
  systemctl --user is-enabled --quiet hart-pult.timer && systemctl --user is-active --quiet hart-pult.timer ||
    die 1 "таймер не ввімкнено"
  echo "OK: таймер пульта встановлено і ввімкнено"
  exit 0
fi

if [[ -e "$CLONE" || -L "$CLONE" ]]; then
  # Служба робить тут checkout --force, тож чужа тека втратила б правки.
  clone_ok || die 2 "$CLONE існує, але це не клон flatcraft — нічого не змінено"
else
  git clone --quiet "$URL" "$CLONE" || die 1 "клон не вдався — таймер не встановлено"
fi

mkdir -p -- "${DROPIN%/*}" &&
  cp -- "$SRC/hart-pult.service" "$SRC/hart-pult.timer" "$UNITS/" &&
  printf '%s\n' "$dropin_text" >"$DROPIN" &&
  systemctl --user daemon-reload || die 1 "юніти не встановлено"

echo "пробний запуск (до 5 хв)…"
systemctl --user start hart-pult.service || {
  # Під час оновлення таймер уже ввімкнено, а службу щойно перезаписано.
  state="таймер вимкнено"
  systemctl --user disable --now hart-pult.timer || state="ТАЙМЕР МІГ ЛИШИТИСЬ УВІМКНЕНИМ"
  die 1 "пробний запуск упав, $state. Причина: journalctl --user -u hart-pult.service -n 20"
}
systemctl --user enable hart-pult.timer && systemctl --user restart hart-pult.timer ||
  die 1 "таймер не ввімкнено"
echo "встановлено: пульт оновлюється кожні 15 хвилин"
if [[ "$(loginctl show-user "$(id -un)" -p Linger --value 2>/dev/null)" != yes ]]; then
  echo "увага: без входу в систему таймер не працює. Щоб працював: sudo loginctl enable-linger $(id -un)"
fi
