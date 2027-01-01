#!/usr/bin/env bash
# install-dash-timer.test.sh — таймер пульта вмикається лише після вдалого пробного запуску,
# код бере з окремого клону main і чужого не чіпає (#459). systemctl і loginctl — заглушки,
# git справжній: адресу GitHub підмінено локальним репозиторієм.
# Запуск: bash tools/scripts/install-dash-timer.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
T="$(mktemp -d)"
trap 'rm -rf "$T"' EXIT
fail=0
ok() { [[ -n "${QUIET:-}" ]] || echo "✓ $1"; }
bad() {
  [[ -n "${QUIET:-}" ]] && exit 1
  echo "✗ $1"
  fail=1
}
check() { if eval "$2"; then ok "$1"; else bad "$1 — [$rc] «$out»"; fi; }

mkdir -p "$T/bin" "$T/hart/tools/scripts"
cp -r "$ROOT/tools/systemd" "$T/hart/tools/"
SCRIPT="$T/hart/tools/scripts/install-dash-timer.sh"
cat >"$T/bin/systemctl" <<'STUB'
#!/usr/bin/env bash
echo "$*" >>"$W/ctl.log"
[[ "$1" == --user ]] || exit 9
shift
case "$*" in
  show-environment) [[ ! -e "$W/no-systemd" ]] ;;
  "start hart-pult.service") [[ ! -e "$W/start-fail" ]] ;;
  "enable hart-pult.timer") touch "$W/enabled" ;;
  "restart hart-pult.timer") touch "$W/active" ;;
  "disable --now hart-pult.timer") rm -f "$W/enabled" "$W/active" ;;
  "is-enabled --quiet hart-pult.timer") [[ -e "$W/enabled" ]] ;;
  "is-active --quiet hart-pult.timer") [[ -e "$W/active" ]] ;;
  daemon-reload) ;;
  *) exit 9 ;;
esac
STUB
printf '#!/usr/bin/env bash\ncat "$W/linger"\n' >"$T/bin/loginctl"
for t in gh node agy; do printf '#!/bin/sh\n' >"$T/bin/$t"; done
chmod +x "$T/bin/"*

URL=https://github.com/stjurik/flatcraft.git
git init -q -b main "$T/origin"
git -C "$T/origin" -c user.name=t -c user.email=t@example.com commit -q --allow-empty -m main
cat >"$T/gitconfig" <<CFG
[url "$T/origin"]
  insteadOf = $URL
CFG

n=0
new() {
  n=$((n + 1))
  W="$T/w$n"
  mkdir -p "$W/home"
  export W
  echo yes >"$W/linger"
  U="$W/home/.config/systemd/user"
}
run() {
  rc=0
  out="$(HOME="$W/home" GIT_CONFIG_GLOBAL="$T/gitconfig" PATH="${RUN_PATH:-$T/bin:$PATH}" \
    bash "$SCRIPT" "$@" 2>&1)" || rc=$?
}
nothing() { [[ ! -e "$U" && ! -e "$W/home/hart-pult-src" && ! -e "$W/enabled" ]]; }

run_scenarios() {
  new; run
  check "встановлення → код 0, таймер увімкнено" '[[ $rc == 0 && -e "$W/enabled" && -e "$W/active" ]]'
  check "пробний запуск — до ввімкнення" \
    '[[ "$(grep -nm1 "start hart-pult.service" "$W/ctl.log" | cut -d: -f1)" -lt "$(grep -nm1 "enable hart" "$W/ctl.log" | cut -d: -f1)" ]]'
  check "юніти — як у git" 'cmp -s "$U/hart-pult.service" "$ROOT/tools/systemd/hart-pult.service" && cmp -s "$U/hart-pult.timer" "$ROOT/tools/systemd/hart-pult.timer"'
  check "PATH служби бачить gh і системні теки" 'grep -q "^Environment=\"PATH=.*$T/bin.*:/usr/bin" "$U/hart-pult.service.d/path.conf"'
  check "клон — з GitHub, окремо" '[[ "$(git -C "$W/home/hart-pult-src" config remote.origin.url)" == "$URL" ]]'
  check "про linger мовчить, коли він є" '[[ "$out" != *linger* ]]'
  run --check; check "--check після встановлення → OK" '[[ $rc == 0 && "$out" == OK* ]]'
  run; check "повторний запуск → код 0" '[[ $rc == 0 ]]'
  echo '# чуже' >>"$U/hart-pult.timer"
  run --check; check "--check бачить змінений юніт" '[[ $rc == 1 && "$out" == *hart-pult.timer* ]]'
  run; run --check; check "повторний запуск виправляє юніт" '[[ $rc == 0 ]]'
  echo '# чуже' >>"$U/hart-pult.service.d/path.conf"
  run --check; check "--check бачить застарілий PATH" '[[ $rc == 1 && "$out" == *PATH* ]]'
  run; rm "$W/active"
  run --check; check "--check бачить зупинений таймер" '[[ $rc == 1 && "$out" == *"не ввімкнено"* ]]'
  run --uninstall
  check "--uninstall зупиняє і прибирає юніти" '[[ $rc == 0 && ! -e "$W/enabled" && -z "$(ls -A "$U")" ]]'
  check "--uninstall лишає клон" '[[ -d "$W/home/hart-pult-src/.git" ]]'
  run --uninstall; check "--uninstall двічі → код 0" '[[ $rc == 0 ]]'

  new; echo no >"$W/linger"; run
  check "без linger — попередження, не збій" '[[ $rc == 0 && "$out" == *enable-linger* ]]'
  new; touch "$W/start-fail"; run
  check "пробний запуск упав → таймер не вмикається" '[[ $rc == 1 && ! -e "$W/enabled" && "$out" == *journalctl* ]]'
  new; run; touch "$W/start-fail"; run
  check "оновлення: пробний запуск упав → таймер вимкнено" '[[ $rc == 1 && ! -e "$W/enabled" && ! -e "$W/active" && "$out" == *"таймер вимкнено"* ]]'
  new; run; rm -rf "$W/home/hart-pult-src"; run --check
  check "--check бачить, що клону немає" '[[ $rc == 1 && "$out" == *hart-pult-src* ]]'
  new; git clone -q "$T/origin" "$W/home/hart"; git -C "$W/home/hart" remote set-url origin "$URL"
  ln -s "$W/home/hart" "$W/home/hart-pult-src"; run
  check "симлінк на робоче дерево → відмова" '[[ $rc == 2 && ! -e "$U" ]]'
  new; ln -s "$W/nema" "$W/home/hart-pult-src"; run
  check "битий симлінк → відмова" '[[ $rc == 2 && ! -e "$U" && ! -e "$W/nema" ]]'
  new; touch "$W/no-systemd"; run
  check "немає systemd користувача → нічого не змінено" '[[ $rc == 2 ]] && nothing'
  new; mkdir "$W/home/hart-pult-src"; echo моє >"$W/home/hart-pult-src/f"; run
  check "чужа тека на місці клону → відмова" '[[ $rc == 2 && -e "$W/home/hart-pult-src/f" && ! -e "$U" ]]'
  new; git init -q "$W/home/hart-pult-src"; git -C "$W/home/hart-pult-src" remote add origin https://example.com/x.git; run
  check "клон іншого репозиторію → відмова" '[[ $rc == 2 && ! -e "$U" ]]'
  new; run --check; check "--check до встановлення → 1, нічого не змінено" '[[ $rc == 1 ]] && nothing'
  new; run --chek; check "невідомий аргумент → відмова" '[[ $rc == 2 ]] && nothing'
  new; run --check зайве; check "зайвий аргумент → відмова" '[[ $rc == 2 ]] && nothing'
  new; RUN_PATH="$T/bin-no-gh" run; check "немає gh → відмова" '[[ $rc == 2 && "$out" == *"програми gh"* ]] && nothing'
  new; RUN_PATH="$T/bin %h:$PATH" run; check "незвичний шлях → відмова" '[[ $rc == 2 && "$out" == *незвичний* ]] && nothing'
}

# Тека без gh: решта потрібного — посиланнями.
mkdir -p "$T/bin-no-gh"
for t in bash env cat dirname id jq python3 git flock; do ln -s "$(type -P "$t")" "$T/bin-no-gh/$t"; done
cp "$T/bin/"{systemctl,loginctl,node} "$T/bin-no-gh/"
cp -r "$T/bin" "$T/bin %h"

cp "$HERE/install-dash-timer.sh" "$SCRIPT"
run_scenarios

# ─── юніти ───
S="$ROOT/tools/systemd/hart-pult.service"
rc=0 out=""
check "служба працює в окремому клоні й лише на origin/main" \
  'grep -qx "WorkingDirectory=%h/hart-pult-src" "$S" && grep -q "^ExecStartPre=.*checkout .*--detach refs/remotes/origin/main$" "$S" && ! grep -v "^#" "$S" | grep -q "%h/hart/"'
check "служба кличе dash-publish.sh" 'grep -q "^ExecStart=/usr/bin/bash tools/scripts/dash-publish.sh$" "$S"'
if command -v systemd-analyze >/dev/null; then
  out="$(systemd-analyze calendar '*:0/15' 2>&1)" || rc=$?
  check "розклад розбирається systemd" '[[ $rc == 0 ]] && grep -qx "OnCalendar=\*:0/15" "$ROOT/tools/systemd/hart-pult.timer"'
fi

# ─── мутанти ───
mutant() { # mutant <назва> <perl-вираз>
  # Зіпсований вираз чи синтаксис «вбивається» задарма.
  if ! perl -0pe "$2" "$HERE/install-dash-timer.sh" >"$SCRIPT" || ! bash -n "$SCRIPT"; then bad "мутант «$1» зламано"; return; fi
  if cmp -s "$HERE/install-dash-timer.sh" "$SCRIPT"; then bad "мутант «$1» нічого не змінив"; return; fi
  if (QUIET=1; run_scenarios) >/dev/null 2>&1; then bad "мутант «$1» вижив"; else ok "мутант «$1» убито"; fi
}
mutant "оновлення лишає таймер зі зламаною службою" 's/  systemctl --user disable --now hart-pult\.timer \|\| state.*\n//'
mutant "симлінк прийнято" 's/! -L "\$CLONE" && //'
mutant "--check не дивиться на клон" 's/clone_ok \|\| die 1/clone_ok || : 1/'
mutant "битий симлінк не помічено" 's/ \|\| -L "\$CLONE"//'
mutant "пробний запуск упав — усе одно вмикає" 's/die 1 "пробний запуск/: 1 "пробний запуск/'
mutant "systemd не перевірено" 's/die 2 "systemd/: 2 "systemd/'
mutant "чужу теку прийнято" 's/die 2 "\$CLONE/: 2 "\$CLONE/'
mutant "адресу клону не звірено" 's/ &&\n    "\$\(git -C "\$CLONE" config --get remote\.origin\.url\)" == "\$URL"//'
mutant "--check не звіряє юнітів" 's/die 1 "\$u/: 1 "\$u/'
mutant "--check не звіряє PATH" 's/die 1 "PATH/: 1 "PATH/'
mutant "--check не дивиться, чи таймер активний" 's/ && systemctl --user is-active --quiet hart-pult\.timer//'
mutant "PATH служби не пишеться" 's/^  printf .%s.n. "\$dropin_text".*\n//m'
mutant "--uninstall не зупиняє" 's/systemctl --user disable --now hart-pult\.timer \|\| die/true || die/'
mutant "--uninstall стирає клон" 's/^(  rm -f -- )/  rm -rf -- "\$CLONE"\n$1/m'
mutant "брак програми пропущено" 's/die 2 "немає програми/continue; : "немає програми/'
mutant "незвичний шлях прийнято" 's/die 2 "тека програми/: 2 "тека програми/'
mutant "linger не згадано" 's/!= yes/== ніколи/'

((fail == 0)) && echo "усі сценарії зелені"
exit "$fail"
