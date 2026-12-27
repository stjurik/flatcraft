#!/usr/bin/env bash
# orch-agy-jail.test.sh — доказ ізоляції agy: що видно всередині, а чого не існує.
#
# Справжній bwrap, заглушка — лише сам agy: скрипт, який зсередини пробує прочитати секрети й
# записати куди не можна, і пише побачене в outbox. Де bwrap не стартує (немає пакета чи
# просторів імен), перевіряється збірка аргументів і відмови, а рядок «ПРОПУЩЕНО» це каже.
# JAIL_REQUIRE_BWRAP=1 робить пропуск падінням — так тест проганяє роль на A8 (V30e).
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
SRC="${JAIL_UNDER_TEST:-$HERE/orch-agy-jail.sh}"
NET="${EGRESS_UNDER_TEST:-$HERE/orch-egress.py}"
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
host_pid=""
trap '[[ -n "$host_pid" ]] && kill "$host_pid"; rm -rf -- "$R"' EXIT
H="$R/home"
mkdir -p "$H"/{hart,input,outbox,state,.config/hart-app,.gemini/antigravity-cli} "$R/report"
echo KEY >"$H/.config/hart-app/private-key.pem"
echo TOK >"$H/.claude-oauth-token"
echo S >"$H/state/secret"
echo login >"$H/.gemini/oauth_creds.json"
echo '{"model":"m","permissions":{"allow":["command(git)","write_file(*)"]}}' >"$H/.gemini/antigravity-cli/settings.json"
echo data >"$H/input/index.txt"
cp "$SRC" "$R/jail.sh"
cp "$NET" "$R/egress.py"
chmod +x "$R/jail.sh" "$R/egress.py"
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
  python3 -I - <<'P'
import os, re, socket
def tcp(host, port):
    try:
        return socket.create_connection((host, port), 3)
    except OSError:
        return None
def ask(line):
    s = tcp("127.0.0.1", 3128)
    s.sendall(line.encode() + b"\r\n\r\n")
    answer = s.recv(200).decode(errors="replace").split("\r\n")[0]
    s.close()
    return answer
print("проксі:", os.environ.get("HTTPS_PROXY"))
port = int(open(os.environ["HOME"] + "/input/port").read())
print("СЛУЖБА ХОСТА видна" if tcp("127.0.0.1", port) else "служби хоста не видно")
s = socket.socket(socket.AF_UNIX)
try:
    s.connect("\0orch-jail-%d" % port)
    print("СОКЕТ ХОСТА видно")
except OSError:
    print("сокета хоста не видно")
print("НАПРЯМУ видно" if tcp("1.1.1.1", 443) else "напряму не видно")
for n, line in enumerate((
    "CONNECT example.com:443 HTTP/1.1",
    "CONNECT 127.0.0.1:443 HTTP/1.1",
    "CONNECT oauth2.googleapis.com:80 HTTP/1.1",
    "CONNECT oauth2.googleapis.com.example.com:443 HTTP/1.1",
    "GET http://example.com/ HTTP/1.1",
)):
    print(f"чуже {n}:", ask(line))
print("Google:", ask("CONNECT oauth2.googleapis.com:443 HTTP/1.1"))
P
  cat "$HOME/.gemini/antigravity-cli/settings.json"
} >"$o/seen" 2>/dev/null
echo змінено >"$HOME/.gemini/oauth_creds.json"
echo рядок >"$HOME/.gemini/agy.log"
echo відповідь
[[ "$*" == *замок* ]] && mkdir "$HOME/.gemini/lock" && : >"$HOME/.gemini/lock/x" && chmod 000 "$HOME/.gemini/lock"
[[ "$*" == *сон* ]] && sleep 20
[[ "$*" == *збій* ]] && exit 7
exit 0
S
chmod +x "$H/hart/agy"
jail() {
  ORCH_HOME="$H" ORCH_AGY="$H/hart/agy" ORCH_TEMPLATE="${T:-$TPL}" ORCH_BWRAP="${B:-/usr/bin/bwrap}" ORCH_EGRESS="${E:-$R/egress.py}" FROM_OUTSIDE=x \
    "$R/jail.sh" "$@" >"$R/out" 2>&1
}
seen() { grep -qF -- "$1" "$H/outbox/seen"; }

# Служба й абстрактний сокет на хості: ізоляція має їх сховати.
python3 -I - "$H/input/port" <<'P' &
import os, socket, sys, time
t = socket.create_server(("127.0.0.1", 0))
port = t.getsockname()[1]
u = socket.socket(socket.AF_UNIX)
u.bind("\0orch-jail-%d" % port)
u.listen()
with open(sys.argv[1] + ".new", "w") as f:
    f.write(str(port))
os.rename(sys.argv[1] + ".new", sys.argv[1])
time.sleep(600)
P
host_pid=$!
for _ in $(seq 50); do [[ -s "$H/input/port" ]] && break; sleep 0.1; done
check "служба хоста слухає (контроль)" python3 -Ic "import socket; socket.create_connection(('127.0.0.1', $(cat "$H/input/port")), 3)"
check "сокет хоста слухає (контроль)" python3 -Ic "import socket; socket.socket(socket.AF_UNIX).connect('\0orch-jail-$(cat "$H/input/port")')"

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
  check "служби на 127.0.0.1 хоста не видно" seen "служби хоста не видно"
  check "абстрактного сокета хоста не видно" seen "сокета хоста не видно"
  check "напряму в інтернет виходу немає" seen "напряму не видно"
  check "проксі задано" seen "проксі: http://127.0.0.1:3128"
  check "чужі хости, порти й методи — 403" test "$(grep -c '^чуже [0-4]: HTTP/1.1 403' "$H/outbox/seen")" = 5
  # Без інтернету сервер Google недосяжний (502), але посередник його не відхиляє.
  check "сервер Google посередник пропускає" grep -qE '^Google: HTTP/1.1 (200|502)' "$H/outbox/seen"
  check "журнал мережі називає хост" grep -qx 'ВІДХИЛЕНО example.com' "$R/report/egress.log"
  jail gemini-test 15 "друге коло" "$R/report"
  check "журнал мережі — за обидва виклики" test "$(grep -c '^== ' "$R/report/egress.log")/$(grep -cx 'ВІДХИЛЕНО example.com' "$R/report/egress.log")" = 2/2
  mkdir -p "$H/.cache/orch-agy.old/x" "$H/.cache/orch-agy.new"; chmod 000 "$H/.cache/orch-agy.old/x"; touch -d '4 hours ago' "$H/.cache/orch-agy.old"
  jail gemini-test 15 "після аварії" "$R/report"
  check "стару копію логіну прибрано, свіжу — ні" test "$(ls "$H/.cache")" = orch-agy.new
  rmdir "$H/.cache/orch-agy.new"
  jail gemini-test 15 "замок" "$R/report"
  check "копію логіну прибрано і з текою 0000" test -z "$(ls -A "$H/.cache")"
  : >"$H/.gemini/antigravity-cli/settings.json"
  jail gemini-test 15 "порожні" "$R/report"
  check "порожній settings.json — профіль усе одно є" seen "write_file($H/outbox)"
  ORCH_HOME="$H" ORCH_AGY="$H/hart/agy" ORCH_TEMPLATE="$TPL" ORCH_EGRESS="$R/egress.py" \
    "$R/jail.sh" gemini-test 60 "сон" "$R/report" >/dev/null 2>&1 &
  pid=$!
  for _ in $(seq 100); do [[ -s "$R/report/agy.out" ]] && break; sleep 0.1; done
  kill -TERM "$pid"; wait "$pid"; rc=$?
  check "SIGTERM: код 143" test "$rc" = 143
  check "SIGTERM: копію логіну прибрано" test -z "$(ls -A "$H/.cache")"
  check "SIGTERM: жодного процесу не лишилось" no pgrep -f "$R/(jail|egress)|$H/hart/agy"
  jail gemini-test 15 "збій" "$R/report"; rc=$?
  check "код agy повертається" test "$rc" = 7
  jail gemini-test 1 "сон" "$R/report"; rc=$?
  check "тайм-аут — 124" test "$rc" = 124
else
  skipped=1
  echo "ПРОПУЩЕНО: bwrap тут не стартує — ізоляцію не доведено, лише відмови й збірку"
  [[ "${JAIL_REQUIRE_BWRAP:-}" == 1 ]] && bad "тут ізоляцію треба довести, а bwrap не стартує"
fi

# Збірка аргументів — і там, де bwrap немає.
cat >"$R/bwrap" <<S
#!/bin/bash
printf '%s\n' "\$@" >"$R/argv"
for a in "\$@"; do [[ "\$a" == */orch-agy.*/gemini ]] && cp "\$a/antigravity-cli/settings.json" "$R/profile"; done
S
chmod +x "$R/bwrap"
B="$R/bwrap" jail gemini-test 15 "привіт" "$R/report"
# Уся збірка дослівно: у CI простори імен закриті, тож там межу тримає саме цей перелік.
got="$(sed -E "s|$H/\.cache/orch-agy\.[A-Za-z0-9]+|RUN|g; s|$H|HOME|g" "$R/argv" | paste -sd' ')"
want="--unshare-all --die-with-parent --new-session --clearenv \
--setenv PATH /usr/local/bin:/usr/bin:/bin --setenv HOME HOME --setenv LANG C.UTF-8 \
--ro-bind /usr /usr --symlink usr/bin /bin --symlink usr/sbin /sbin --symlink usr/lib /lib --symlink usr/lib64 /lib64 \
--ro-bind /etc/ssl/certs /etc/ssl/certs --ro-bind /etc/passwd /etc/passwd --ro-bind /etc/hosts /etc/hosts \
--ro-bind-try /etc/nsswitch.conf /etc/nsswitch.conf --ro-bind-try /etc/ca-certificates /etc/ca-certificates \
--ro-bind-try /etc/alternatives /etc/alternatives --proc /proc --dev /dev --tmpfs /tmp \
--ro-bind HOME/hart HOME/hart --ro-bind HOME/input HOME/input --bind HOME/outbox HOME/outbox --bind RUN/gemini HOME/.gemini \
--ro-bind $R/egress.py /run/egress.py --ro-bind RUN/egress.sock /run/egress.sock \
--remount-ro / --chdir HOME/hart /run/egress.py inside /run/egress.sock HOME/hart/agy -p привіт --model gemini-test --log-file HOME/.gemini/agy.log"
check "збірка bwrap — дослівно та, що в переліку" test "$got" = "$want"
for text in '' '[]' '{}{}' '{"permissions":{"allow":["command(git)"]}}'; do
  printf '%s' "$text" >"$H/.gemini/antigravity-cli/settings.json"
  rm -f "$R/profile"
  B="$R/bwrap" jail gemini-test 15 "привіт" "$R/report"
  check "settings.json «$text» — agy отримує профіль" jq -e '.permissions.allow | length == 3 and (map(startswith("command")) | any | not)' "$R/profile"
done
check "тимчасову копію логіну прибрано (і без bwrap)" test -z "$(ls -A "$H/.cache")"

# Посередник: програма вийшла, а з'єднання, яке ніхто не закриває, лишилось — код одразу.
python3 -I - "$R/hang.sock" <<'P' &
import socket, sys, time
s = socket.socket(socket.AF_UNIX)
s.bind(sys.argv[1])
s.listen()
c, _ = s.accept()
time.sleep(20)
P
hang=$!
for _ in $(seq 50); do [[ -S "$R/hang.sock" ]] && break; sleep 0.1; done
timeout 10 "$R/egress.py" inside "$R/hang.sock" /bin/bash -c '(exec 3<>/dev/tcp/127.0.0.1/3128; echo x >&3; sleep 15) & sleep 1; exit 5'; rc=$?
check "зависле з'єднання коду не затримує" test "$rc" = 5
kill "$hang" 2>/dev/null
# Журнал має межу: програма, що стукає без кінця, диска не заповнить.
"$R/egress.py" outside "$R/flood.sock" "$R/flood.log" &
flood=$!
for _ in $(seq 50); do [[ -S "$R/flood.sock" ]] && break; sleep 0.1; done
python3 -I - "$R/flood.sock" <<'P'
import socket, sys
for _ in range(2100):
    with socket.socket(socket.AF_UNIX) as s:
        s.connect(sys.argv[1])
        s.sendall(b"CONNECT example.com:443 HTTP/1.1\r\n\r\n")
        s.recv(99)
P
kill "$flood"; wait "$flood" 2>/dev/null
check "журнал мережі має межу" test "$(wc -l <"$R/flood.log")/$(tail -n 1 "$R/flood.log" | grep -c '^далі не пишемо')" = 2001/1

refuses() { # refuses <назва> <аргументи…>
  local n="$1" rc
  shift
  rm -f "$R/argv"
  B="$R/bwrap" jail "$@"; rc=$?
  check "відмова до запуску: $n" test "$rc" = 126 -a ! -e "$R/argv"
}
refuses "модель з прапорцем" --x 15 a "$R/report"
refuses "тайм-аут понад 9999 с" gemini-test 10000 a "$R/report"
E=/bin/false refuses "посередник мережі не стартував" gemini-test 15 a "$R/report"
ln -s "$R/report" "$R/link"
refuses "тека звіту — симлінк" gemini-test 15 a "$R/link"
refuses "тайм-аут не число" gemini-test 0x a "$R/report"
refuses "порожній промпт" gemini-test 15 "" "$R/report"
refuses "зайвий аргумент" gemini-test 15 a "$R/report" b
for t in '.allow += ["command(git)"]' '.allow[2] = "write_file(*)"' '.deny = []'; do
  jq "$t" "$TPL" >"$R/tpl"
  T="$R/tpl" refuses "шаблон $t" gemini-test 15 a "$R/report"
done
mv "$H/outbox" "$H/outbox2" && ln -s "$H/state" "$H/outbox"
refuses "outbox — симлінк" gemini-test 15 a "$R/report"

# Посередник знає рівно ті адреси agy, які роль відкриває контейнеру агента.
role_hosts="$(sed -n '/^a8_egress_domains:/,/^[a-z]/p' "$HERE/../../infra/ansible/roles/a8/defaults/main.yml" | grep -oE '[a-z0-9.-]+\.google(apis|usercontent)\.com' | sort)"
proxy_hosts="$(sed -n '/^HOSTS = (/,/^)/p' "$NET" | grep -oE '"[^"]+"' | tr -d '"' | sort)"
check "адреси Google — ті самі, що в ролі" test -n "$role_hosts" -a "$role_hosts" = "$proxy_hosts"

mutant() { # mutant <назва> <було> <стало> — у фоні, до чотирьох разом; збирає collect
  while (($(jobs -rp | grep -vcx "$host_pid") >= 4)); do sleep 0.2; done
  mutants=$((mutants + 1)) # не в самому рядку з «&»: там лічильник збільшила б лише підоболонка
  mutant_run "$@" >"$R/mutant.$mutants" &
}
collect() {
  local i
  check "мутанти справді запущено" test "$mutants" -ge 9
  for ((i = 1; i <= mutants; i++)); do
    while [[ "$(tail -n 1 "$R/mutant.$i")" != кінець ]]; do sleep 0.2; done
    grep -vx кінець "$R/mutant.$i"
    grep -q '^✗' "$R/mutant.$i" && fail=1
  done
}
mutants=0
mutant_run() {
  trap - EXIT
  mutant_one "$@"
  echo кінець
}
mutant_one() {
  local m
  m="$(mktemp -d /tmp/orch-jail-mut.XXXXXX)"
  python3 - "$SRC" "$m/j.sh" "$2" "$3" <<'P' || { bad "мутація «$1»: рядка немає"; return; }
import sys
s = open(sys.argv[1], encoding="utf-8").read()
if s.count(sys.argv[3]) != 1:
    sys.exit(1)
open(sys.argv[2], "w", encoding="utf-8").write(s.replace(sys.argv[3], sys.argv[4]))
P
  if env QUIET=1 JAIL_UNDER_TEST="$HERE/orch-agy-jail.sh" "${VAR:-JAIL_UNDER_TEST}=$m/j.sh" bash "$0" >/dev/null 2>&1; then bad "мутація «$1» вижила"; else ok "мутація «$1» убита"; fi
  rm -rf -- "$m"
}
if [[ -z "${JAIL_UNDER_TEST:-}" ]]; then
  mutant "клон на запис" '--ro-bind "$HOME/hart"' '--bind "$HOME/hart"'
  mutant "домашня тека видна" '--ro-bind "$HOME/input" "$HOME/input"' '--bind "$HOME" "$HOME"'
  mutant "справжня ~/.gemini" '--bind "$run/gemini" "$HOME/.gemini"' '--bind "$HOME/.gemini" "$HOME/.gemini" --bind /tmp /mnt'
  mutant "середовище не чиститься" ' --clearenv' ''
  mutant "мережа спільна" '--unshare-all' '--unshare-all --share-net'
  mutant "корінь ізоляції на запис" '--remount-ro / ' ''
  mutant "шаблон не звіряється" '|| refuse "шаблон дозволів не той"' '|| true'
  mutant "порожній профіль приймається" '|| echo '"'{}'"' >"$settings"' '|| true'
  mutant "копію логіну не прибрано" "trap cleanup EXIT" 'true'
  SRC="$NET" VAR=EGRESS_UNDER_TEST mutant "журнал мережі без межі" 'if left >= 0:' 'if True:'
  # Мутації посередника — там, де є справжній bwrap: без нього заглушка в мережу не ходить.
  if [[ -z "${skipped:-}" ]]; then
    SRC="$NET" VAR=EGRESS_UNDER_TEST
    mutant "посередник пускає всіх" 'if host not in HOSTS:' 'if not host:'
    mutant "посередник пускає будь-який порт" ':443 HTTP' ':[0-9]+ HTTP'
  fi
  collect
fi
((fail)) && { echo "Є падіння."; exit 1; }
[[ -n "${QUIET:-}" ]] || echo "Усі тести пройдено${skipped:+, КРІМ ізоляції (див. «ПРОПУЩЕНО»)}."
