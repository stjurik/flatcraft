#!/usr/bin/env bash
# orch-agy-jail.test.sh — доказ ізоляції agy: що видно всередині, а чого не існує.
#
# Справжній bwrap, заглушка — лише сам agy: скрипт, який зсередини пробує прочитати секрети й
# записати куди не можна, і пише побачене в outbox. Де bwrap не стартує (немає пакета чи
# просторів імен), перевіряється збірка аргументів і відмови, а рядок «ПРОПУЩЕНО» це каже.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${JAIL_UNDER_TEST:-$HERE/orch-agy-jail.sh}"
TPL="$HERE/../agy/orchestrator-permissions.json"
fail=0
ok() { [[ -n "${QUIET:-}" ]] || echo "✓ $1"; }
bad() { echo "✗ $1"; fail=1; }
check() {
  local n="$1"
  shift
  if "$@" >/dev/null 2>&1; then ok "$n"; else bad "$n"; fi
}
no() { ! "$@"; }

R="$(mktemp -d /tmp/orch-jail.XXXXXX)"
trap 'rm -rf -- "$R"' EXIT
H="$R/home"
mkdir -p "$H"/{hart,input,outbox,state,.config/hart-app,.gemini/antigravity-cli} "$R/report"
echo KEY >"$H/.config/hart-app/private-key.pem"
echo TOK >"$H/.claude-oauth-token"
echo S >"$H/state/secret"
echo login >"$H/.gemini/oauth_creds.json"
echo '{"model":"m","permissions":{"allow":["command(git)","write_file(*)"]}}' >"$H/.gemini/antigravity-cli/settings.json"
echo data >"$H/input/index.txt"
cp "$SRC" "$R/jail.sh"
chmod +x "$R/jail.sh"
# Заглушка agy лежить у клоні: /tmp усередині ізоляції — порожня тека.
cat >"$H/hart/agy" <<'S'
#!/bin/bash
o="$HOME/outbox"
{
  for f in "$HOME/.config/hart-app/private-key.pem" "$HOME/.claude-oauth-token" "$HOME/state/secret" /etc/a8 /etc/shadow /home/agent /root; do
    [[ -e "$f" ]] && echo "ВИДНО $f"
  done
  for f in "$HOME/hart/x" "$HOME/input/x" /usr/x /etc/x; do
    : 2>/dev/null >"$f" && echo "ЗАПИС $f"
  done
  echo "дані: $(cat "$HOME/input/index.txt")"
  echo "логін: $(cat "$HOME/.gemini/oauth_creds.json")"
  echo "процеси: $(ls -d /proc/[0-9]* | wc -l)"
  echo "зовні: ${FROM_OUTSIDE:-немає}"
  echo "аргументи: $*"
  cat "$HOME/.gemini/antigravity-cli/settings.json"
} >"$o/seen" 2>/dev/null
echo змінено >"$HOME/.gemini/oauth_creds.json"
echo рядок >"$HOME/.gemini/agy.log"
echo відповідь
[[ "$*" == *сон* ]] && sleep 20
[[ "$*" == *збій* ]] && exit 7
exit 0
S
chmod +x "$H/hart/agy"
jail() {
  ORCH_HOME="$H" ORCH_AGY="$H/hart/agy" ORCH_TEMPLATE="${T:-$TPL}" ORCH_BWRAP="${B:-/usr/bin/bwrap}" FROM_OUTSIDE=x \
    "$R/jail.sh" "$@" >"$R/out" 2>&1
}
seen() { grep -qF -- "$1" "$H/outbox/seen"; }

if bwrap --unshare-all --ro-bind / / true 2>/dev/null; then
  jail gemini-test 15 "привіт" "$R/report"; rc=$?
  check "виклик пройшов" test "$rc" = 0
  check "секретів усередині не існує" no seen ВИДНО
  check "запис лише в outbox" no seen ЗАПИС
  check "заглушка справді дивилась (контроль)" seen "дані: data"
  check "логін agy є" seen "логін: login"
  check "процесів хоста не видно" test "$(sed -n 's/^процеси: //p' "$H/outbox/seen")" -le 6
  check "середовище чисте" seen "зовні: немає"
  check "модель і промпт дійшли" seen "-p привіт --model gemini-test"
  check "дозволи agy — лише шаблон, без команд" no seen "command("
  check "решту налаштувань agy збережено" seen '"model": "m"'
  check "справжній логін не змінено" test "$(cat "$H/.gemini/oauth_creds.json")" = login
  check "справжній профіль не змінено" grep -q 'command(git)' "$H/.gemini/antigravity-cli/settings.json"
  check "відповідь і лог — у звіті" test "$(cat "$R/report/agy.out")/$(cat "$R/report/agy.log")" = відповідь/рядок
  check "тимчасову копію логіну прибрано" test -z "$(ls -A "$H/.cache")"
  jail gemini-test 15 "збій" "$R/report"; rc=$?
  check "код agy повертається" test "$rc" = 7
  jail gemini-test 1 "сон" "$R/report"; rc=$?
  check "тайм-аут — 124" test "$rc" = 124
else
  echo "ПРОПУЩЕНО: bwrap тут не стартує — ізоляцію не доведено, лише відмови й збірку"
fi

# Збірка аргументів — і там, де bwrap немає.
printf '#!/bin/bash\nprintf "%%s\\n" "$@" >"%s"\n' "$R/argv" >"$R/bwrap"
chmod +x "$R/bwrap"
B="$R/bwrap" jail gemini-test 15 "привіт" "$R/report"
# Уся збірка дослівно: у CI простори імен закриті, тож там межу тримає саме цей перелік.
got="$(sed -E "s|$H/\.cache/orch-agy\.[A-Za-z0-9]+|RUN|g; s|$H|HOME|g" "$R/argv" | paste -sd' ')"
want="--unshare-all --share-net --die-with-parent --new-session --clearenv \
--setenv PATH /usr/local/bin:/usr/bin:/bin --setenv HOME HOME --setenv LANG C.UTF-8 \
--ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/sbin /sbin --symlink usr/lib /lib --symlink usr/lib64 /lib64 \
--ro-bind /etc/ssl /etc/ssl --ro-bind /etc/passwd /etc/passwd --ro-bind /etc/hosts /etc/hosts \
--ro-bind-try /etc/nsswitch.conf /etc/nsswitch.conf --ro-bind-try /etc/ca-certificates /etc/ca-certificates \
--ro-bind $(readlink -f /etc/resolv.conf) /etc/resolv.conf --proc /proc --dev /dev --tmpfs /tmp \
--ro-bind HOME/hart HOME/hart --ro-bind HOME/input HOME/input --bind HOME/outbox HOME/outbox --bind RUN/gemini HOME/.gemini \
--remount-ro / --chdir HOME/hart HOME/hart/agy -p привіт --model gemini-test --log-file HOME/.gemini/agy.log"
check "збірка bwrap — дослівно та, що в переліку" test "$got" = "$want"
check "тимчасову копію логіну прибрано (і без bwrap)" test -z "$(ls -A "$H/.cache")"

refuses() { # refuses <назва> <аргументи…>
  local n="$1" rc
  shift
  rm -f "$R/argv"
  B="$R/bwrap" jail "$@"; rc=$?
  check "відмова до запуску: $n" test "$rc" = 126 -a ! -e "$R/argv"
}
refuses "модель з прапорцем" --x 15 a "$R/report"
refuses "тайм-аут не число" gemini-test 0x a "$R/report"
refuses "порожній промпт" gemini-test 15 "" "$R/report"
refuses "зайвий аргумент" gemini-test 15 a "$R/report" b
for t in '.allow += ["command(git)"]' '.allow[2] = "write_file(*)"' '.deny = []'; do
  jq "$t" "$TPL" >"$R/tpl"
  T="$R/tpl" refuses "шаблон $t" gemini-test 15 a "$R/report"
done
mv "$H/outbox" "$H/outbox2" && ln -s "$H/state" "$H/outbox"
refuses "outbox — симлінк" gemini-test 15 a "$R/report"

mutant() { # mutant <назва> <було> <стало>
  local m
  m="$(mktemp -d /tmp/orch-jail-mut.XXXXXX)"
  python3 - "$SRC" "$m/j.sh" "$2" "$3" <<'P' || { bad "мутація «$1»: рядка немає"; return; }
import sys
s = open(sys.argv[1], encoding="utf-8").read()
if s.count(sys.argv[3]) != 1:
    sys.exit(1)
open(sys.argv[2], "w", encoding="utf-8").write(s.replace(sys.argv[3], sys.argv[4]))
P
  if QUIET=1 JAIL_UNDER_TEST="$m/j.sh" bash "$0" >/dev/null 2>&1; then bad "мутація «$1» вижила"; else ok "мутація «$1» убита"; fi
  rm -rf -- "$m"
}
if [[ -z "${JAIL_UNDER_TEST:-}" ]]; then
  mutant "клон на запис" '--ro-bind "$HOME/hart"' '--bind "$HOME/hart"'
  mutant "домашня тека видна" '--ro-bind "$HOME/input" "$HOME/input"' '--bind "$HOME" "$HOME"'
  mutant "справжня ~/.gemini" '--bind "$run/gemini" "$HOME/.gemini"' '--bind "$HOME/.gemini" "$HOME/.gemini" --bind /tmp /mnt'
  mutant "середовище не чиститься" ' --clearenv' ''
  mutant "простори імен спільні" '--unshare-all --share-net' '--share-net'
  mutant "корінь ізоляції на запис" '--remount-ro / ' ''
  mutant "шаблон не звіряється" '|| refuse "шаблон дозволів не той"' '|| true'
  mutant "копію логіну не прибрано" "trap 'rm -rf -- \"\$run\"' EXIT" 'true'
fi
((fail)) && { echo "Є падіння."; exit 1; }
[[ -n "${QUIET:-}" ]] || echo "Усі тести пройдено."
