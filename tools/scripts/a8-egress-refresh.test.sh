#!/usr/bin/env bash
# a8-egress-refresh.test.sh — набір дозволених адрес і закріплені адреси контейнерів A8.
#
# ЩО ДОВОДИТЬ. Виконується СПРАВЖНІЙ шаблон, відрендерений Jinja; підмінено ipset (пам'ятає
# набори у файлах), getent, curl, date. Після ротації DNS стара адреса лишається дозволеною,
# кожна закріплена адреса — у наборі, збій DNS не стирає ні набору, ні закріплень, а
# домен, прибраний зі списку, зникає одразу. Правила примусу повертаються за будь-якого збою
# (замок зайнятий, запис не вдався), а завислий DNS не тримає замка. Правила — теж справжній
# шаблон a8-egress-rules, проти підробленого iptables.
# ЧОГО НЕ ДОВОДИТЬ. Що docker і agy беруть адресу з --add-host і що Google на ній відповідає:
# це V9 і V26d у verify.yml на живій A8. Передачу в docker тримає a8-run-agent.test.sh.
#
# Запуск: tools/scripts/a8-egress-refresh.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TPL_REPO="$HERE/../../infra/ansible/roles/a8/templates/a8-egress-refresh.sh.j2"
TPL="${EGRESS_UNDER_TEST:-$TPL_REPO}"
RULES_REPO="$HERE/../../infra/ansible/roles/a8/templates/a8-egress-rules.sh.j2"
RULES_TPL="${RULES_UNDER_TEST:-$RULES_REPO}"
R="$(mktemp -d)"
trap 'rm -rf "$R"' EXIT
fail=0
ok() { [[ -n "${QUIET:-}" ]] || echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
  # Копії з мутацією досить першого провалу.
  [[ -z "${MUTANT:-}" ]] || exit 1
}
check() {
  local n="$1"
  shift
  if "$@"; then ok "$n"; else bad "$n"; fi
}
mkdir -p "$R/bin" "$R/sets"

# render <куди> <домен>…
render() {
  python3 - "$TPL" "$R" "$@" <<'PY'
import os, sys, jinja2
tpl, root, dst, *domains = sys.argv[1:]
env = jinja2.Environment(trim_blocks=True, keep_trailing_newline=True, undefined=jinja2.StrictUndefined)
env.filters["bool"] = bool
text = env.from_string(open(tpl, encoding="utf-8").read()).render(
    ansible_managed="test", a8_egress_bridge="docker0", a8_egress_lock_file=f"{root}/lock", a8_egress_dns_timeout_s=3, a8_egress_ipset="tset", a8_egress_keep_hours="24.9", a8_egress_refresh_minutes=30,
    a8_egress_state_dir=f"{root}/state", a8_egress_hosts_file=f"{root}/run/hosts",
    a8_egress_domains=domains, a8_egress_extra_cidrs=[], a8_egress_enforce=os.environ.get("ENFORCE", "1") == "1")
# Правила — журнал викликів у теці тесту; межа очікування замка — секунда, а не 300.
text = text.replace("/usr/local/bin/a8-egress-rules", f"{root}/bin/a8-egress-rules").replace("-w 300 9", f"-w {os.environ.get('LOCK_W', '300')} 9")
open(dst, "w", encoding="utf-8").write(text)
PY
}
cat >"$R/bin/ipset" <<SH
#!/usr/bin/env bash
d="$R/sets"
case "\$1" in
  create) touch "\$d/\$2" ;;
  flush) : >"\$d/\$2"; echo flush >>"$R/flushes" ;;
  add) echo "\$3" >>"\$d/\$2" ;;
  swap) mv "\$d/\$2" "\$d/x"; mv "\$d/\$3" "\$d/\$2"; mv "\$d/x" "\$d/\$3"
    # Мить swap: закріплень, яких ще немає в наборі, бути не може.
    cp "$R/run/hosts" "$R/hosts-at-swap" 2>/dev/null ;;
  destroy) rm -f "\$d/\$2" ;;
  list) cat "\$d/\$2" ;;
esac
exit 0
SH
# getent: відповідь DNS — з файла dns/<домен>; немає файла — збій резолву.
cat >"$R/bin/getent" <<SH
#!/usr/bin/env bash
# hold: перший запуск завис на DNS (не довше 20 с), щоб другий застав його посередині.
[[ -e "$R/hang-\$2" ]] && exec sleep 30
for ((i = 0; i < 200; i++)); do [[ -e "$R/hold" ]] || break; : >"$R/held"; sleep 0.1; done
[[ -f "$R/dns/\$2" ]] || exit 2
sed 's/\$/ STREAM/' "$R/dns/\$2"
SH
printf '#!/usr/bin/env bash\nexit 22\n' >"$R/bin/curl"
printf '#!/usr/bin/env bash\ncat "%s/now"\n' "$R" >"$R/bin/date"
cat >"$R/bin/a8-egress-rules" <<SH
#!/usr/bin/env bash
echo "\$1" >>"$R/rules-calls"
[[ ! -e "$R/rules-fail" ]]
SH
chmod +x "$R"/bin/*

dns() { # dns <домен> <адреса>…
  local d="$1"
  shift
  mkdir -p "$R/dns"
  printf '%s\n' "$@" >"$R/dns/$d"
}
step() { # step <година> [скрипт]
  echo $((1800000000 + $1 * 3600)) >"$R/now"
  PATH="$R/bin:$PATH" bash "${2:-$R/refresh}" >"$R/out" 2>&1 || bad "година $1: скрипт упав: $(tail -n 2 "$R/out")"
}
in_set() { grep -qxF "$1/32" "$R/sets/tset"; }
not_in_set() { ! in_set "$1"; }
hosts_are() { [[ "$(sort "$R/run/hosts" 2>/dev/null)" == "$(printf '%s\n' "$@" | sort)" ]]; }
pins_allowed() {
  local ip
  while read -r _ ip; do in_set "$ip" || return 1; done <"$R/run/hosts"
}

render "$R/refresh" oauth.test pypi.test || { bad "шаблон не рендериться"; exit 1; }
render "$R/refresh-short" pypi.test

dns oauth.test 192.0.2.1
dns pypi.test 192.0.2.50 192.0.2.51
step 0
check "перший запуск: адреси дозволено" in_set 192.0.2.1
check "перший запуск: закріплено всі адреси домену" hosts_are "oauth.test 192.0.2.1" "pypi.test 192.0.2.50" "pypi.test 192.0.2.51"
check "файл закріплень читає не лише root" test "$(stat -c %a "$R/run/hosts")" = 644

dns oauth.test 192.0.2.2
step 1
check "ротація: стара адреса ще дозволена (контейнер на ній працює)" in_set 192.0.2.1
check "ротація: нова адреса дозволена" in_set 192.0.2.2
check "ротація: закріплено лише нову" hosts_are "oauth.test 192.0.2.2" "pypi.test 192.0.2.50" "pypi.test 192.0.2.51"
check "закріплення пишуться після swap" grep -qx "oauth.test 192.0.2.1" "$R/hosts-at-swap"

rm "$R/dns/oauth.test"
step 2
check "збій DNS: адреса лишилась дозволеною" in_set 192.0.2.2
check "збій DNS: закріплення лишилось" grep -qx "oauth.test 192.0.2.2" "$R/run/hosts"

dns oauth.test 192.0.2.3
step 24
check "24 год після останнього резолву: ще дозволена" in_set 192.0.2.1
step 26
check "понад 24 год: прибрано" not_in_set 192.0.2.1
check "кожна закріплена адреса дозволена" pins_allowed

rm "$R/run/hosts" # ребут: /run порожній, SEEN лишився
step 27
check "після ребуту закріплення відновлено" grep -qx "oauth.test 192.0.2.3" "$R/run/hosts"

printf 'сміття\n1800097200 oauth.test 192.0.2.0/24\n9999999999 oauth.test 192.0.2.99\n' >>"$R/state/seen"
step 27
check "мережа зі стану не потрапляє в набір" bash -c '! grep -qF "192.0.2.0/" "$1"' _ "$R/sets/tset"
check "час із майбутнього відкинуто" not_in_set 192.0.2.99

step 28 "$R/refresh-short"
check "домен прибрано зі списку: адреса зникла одразу" not_in_set 192.0.2.3
check "домен прибрано зі списку: закріплення зникло" hosts_are "pypi.test 192.0.2.50" "pypi.test 192.0.2.51"

# Дві назви на одній адресі (спільний CDN): закріплено обидві, рядків-дублікатів немає.
render "$R/refresh" oauth.test pypi.test
dns oauth.test 192.0.2.60 192.0.2.60
dns pypi.test 192.0.2.60
step 29
step 29 # та сама секунда: рядок із пам'яті й свіжий мають однаковий час
check "спільна адреса: закріплено обидва домени без дублікатів" hosts_are "oauth.test 192.0.2.60" "pypi.test 192.0.2.60"
check "тека закріплень 0755, замок 0600 поза нею" test "$(stat -c %a "$R/run") $(stat -c %a "$R/lock") $(ls "$R/run")" = "755 600 hosts"

# Немаршрутизовні адреси з DNS: ні в наборі, ні в закріпленнях. Сусідні з ними — публічні.
# Межі діапазонів — вигадані адреси, складені з частин під час запуску: літералів у файлі
# немає, як у check-leak.test.sh (рішення yurii 2026-10-09).
bad_ips=("0 0 0 1" "10 0 0 5" "100 64 0 1" "100 127 255 1" "127 0 0 1" "169 254 1 1" "172 16 0 1" "172 31 0 1" "192 168 7 7" "192 0 0 8" "192 88 99 1" "198 18 0 1" "198 19 255 1" "224 0 0 1" "255 255 255 255" "100 1 1 256")
good_ips=("1 0 0 1" "9 0 0 1" "11 0 0 1" "100 63 0 1" "100 128 0 1" "126 0 0 1" "128 0 0 1" "169 253 0 1" "169 255 0 1" "172 15 0 1" "172 32 0 1"
  "192 0 1 1" "192 88 98 1" "192 88 100 1" "192 167 0 1" "192 169 0 1" "198 17 0 1" "198 20 0 1" "223 0 0 1" "100 1 1 255")
bad_ips=("${bad_ips[@]// /.}")
good_ips=("${good_ips[@]// /.}")
dns oauth.test "${bad_ips[@]}" "${good_ips[@]}"
step 30
for ip in "${bad_ips[@]}"; do
  check "DNS відповів $ip: відкинуто" bash -c '! grep -qF "$1" "$2" && ! grep -qF "$1" "$3"' _ "$ip" "$R/sets/tset" "$R/run/hosts"
done
for ip in "${good_ips[@]}"; do check "DNS відповів $ip: дозволено" in_set "$ip"; done

# Годинник назад: до 5 хв пам'ять лишається, далі — ні.
dns oauth.test 192.0.2.61
step 31
rm "$R/dns/oauth.test"
echo $((1800000000 + 31 * 3600 - 300)) >"$R/now"
PATH="$R/bin:$PATH" bash "$R/refresh" >"$R/out" 2>&1
check "годинник на 300 с назад: адреса й закріплення лишились" bash -c 'grep -qxF 192.0.2.61/32 "$1" && grep -qx "oauth.test 192.0.2.61" "$2"' _ "$R/sets/tset" "$R/run/hosts"
echo $((1800000000 + 31 * 3600 - 301)) >"$R/now"
PATH="$R/bin:$PATH" bash "$R/refresh" >"$R/out" 2>&1
check "годинник на 301 с назад: пам'ять відкинуто" not_in_set 192.0.2.61

# Правила примусу — за будь-якого виходу. run_rc: код виходу, а виклики правил — у rules-calls.
run_rc() {
  : >"$R/rules-calls"
  PATH="$R/bin:$PATH" bash "$1" >"$R/out" 2>&1
  rc=$?
}
applied() { [[ "$(cat "$R/rules-calls")" == apply ]]; }
dns oauth.test 192.0.2.62
echo $((1800000000 + 40 * 3600)) >"$R/now"
run_rc "$R/refresh"
check "звичайний запуск: правила застосовано один раз, код 0" bash -c '[[ $1 == 0 && "$2" == apply ]]' _ "$rc" "$(cat "$R/rules-calls")"

ENFORCE=0 render "$R/refresh-off" oauth.test pypi.test
run_rc "$R/refresh-off"
check "примус вимкнено: набір оновлено, правил не застосовано, код 0" test "$(wc -l <"$R/rules-calls") $rc $(grep -cxF 192.0.2.62/32 "$R/sets/tset")" = "0 0 1"

LOCK_W=1 render "$R/refresh-lock" oauth.test pypi.test
: >"$R/flushes"
exec 8<>"$R/lock"
flock 8
run_rc "$R/refresh-lock"
exec 8>&-
check "замок зайнятий: правила застосовано" applied
check "замок зайнятий: код ненульовий, набору не чіпано" test "$((rc != 0)) $(wc -l <"$R/flushes")" = "1 0"

dns oauth.test 192.0.2.63
mkdir "$R/state/seen.new"
run_rc "$R/refresh"
check "пам'ять не записалась: правила застосовано, код ненульовий" test "$(cat "$R/rules-calls") $((rc != 0))" = "apply 1"
check "пам'ять не записалась: закріплення все одно свіжі" grep -qx "oauth.test 192.0.2.63" "$R/run/hosts"
rmdir "$R/state/seen.new"
mkdir "$R/run/hosts.new"
run_rc "$R/refresh"
check "закріплення не записались: правила застосовано, код ненульовий" test "$(cat "$R/rules-calls") $((rc != 0))" = "apply 1"
rmdir "$R/run/hosts.new"
: >"$R/rules-fail"
run_rc "$R/refresh"
check "правила не застосувались: код ненульовий" test "$rc" != 0
rm "$R/rules-fail"

# Завислий DNS одного домену: скрипт закінчує за межею timeout, решта доменів оновлена.
: >"$R/hang-oauth.test"
dns pypi.test 192.0.2.64
SECONDS=0
run_rc "$R/refresh"
check "завислий DNS: скрипт не довший за межу ($SECONDS с), код 0" test "$((SECONDS < 15)) $rc" = "1 0"
check "завислий DNS: інший домен оновлено" in_set 192.0.2.64
rm "$R/hang-oauth.test"

# Правила: справжній шаблон проти підробленого ланцюга DOCKER-USER.
cat >"$R/bin/iptables" <<SH
#!/usr/bin/env bash
c="$R/chain"
op="\$1"; shift 2
case "\$op" in
  -L) awk '{t = /-j RETURN/ ? "RETURN" : "DROP"; print NR, t, \$0}' "\$c" ;;
  -C) grep -qxF -- "\$*" "\$c" ;;
  -I) n="\$1"; shift; { head -n "\$((n - 1))" "\$c"; echo "\$*"; tail -n +"\$n" "\$c"; } >"\$c.n"; mv "\$c.n" "\$c" ;;
  -D) n="\$(grep -nxF -m1 -- "\$*" "\$c" | cut -d: -f1)"; [[ -n "\$n" ]] || exit 1; sed -i "\${n}d" "\$c" ;;
esac
SH
chmod +x "$R/bin/iptables"
TPL="$RULES_TPL" render "$R/rules"
base=('-m conntrack --ctstate RELATED,ESTABLISHED -j RETURN' '-i enp1s0 -j DROP' '-j RETURN')
allow='-i docker0 -m set --match-set tset dst -j RETURN'
drop='-i docker0 -j DROP'
chain_is() { [[ "$(cat "$R/chain")" == "$(printf '%s\n' "$@")" ]]; }
rules() { PATH="$R/bin:$PATH" bash "$R/rules" "$1" >"$R/out" 2>&1; }
sed -i 's/^  list) .*/  list) if [[ "$2" == -n ]]; then ls "$d"; else cat "$d\/$2"; fi ;;/' "$R/bin/ipset"
printf '%s\n' "${base[@]}" >"$R/chain"
rules apply
check "правила: дозвіл і DROP одразу після зворотного трафіку" chain_is "${base[0]}" "$allow" "$drop" "${base[@]:1}"
rules apply
check "правила: повторний apply нічого не дублює" chain_is "${base[0]}" "$allow" "$drop" "${base[@]:1}"
printf '%s\n' "${base[0]}" "$allow" "$drop" "$drop" "$allow" "${base[@]:1}" >"$R/chain"
rules remove
check "правила: remove знімає й подвійні копії (два одночасні apply)" chain_is "${base[@]}"
dns oauth.test 192.0.2.3

# Два запуски водночас: другий не чіпає набору, доки перший не закінчив.
: >"$R/flushes"
: >"$R/hold"
PATH="$R/bin:$PATH" bash "$R/refresh" >"$R/out1" 2>&1 &
p1=$!
for ((i = 0; i < 100; i++)); do [[ -e "$R/held" ]] && break; sleep 0.1; done
PATH="$R/bin:$PATH" bash "$R/refresh" >"$R/out2" 2>&1 &
p2=$!
sleep 1
check "другий запуск чекає на перший" test "$(wc -l <"$R/flushes")" = 1
rm -f "$R/hold"
wait "$p1"; rc1=$?
wait "$p2"; rc2=$?
check "обидва запуски завершились успішно, другий теж оновив набір" test "$rc1 $rc2 $(wc -l <"$R/flushes")" = "0 0 2"
check "після двох запусків кожна закріплена адреса дозволена" pins_allowed

if [[ -z "${MUTANT:-}" && $fail == 0 ]]; then
  # Кожна мутація — своя тека (mktemp у копії тесту), тож ідуть паралельно, по чотири.
  mutate() { # mutate <назва> <perl-вираз> [шаблон: TPL_REPO | RULES_REPO]
    local n="$((++mutants))" src="${3:-$TPL_REPO}" var=EGRESS_UNDER_TEST
    [[ "$src" == "$RULES_REPO" ]] && var=RULES_UNDER_TEST
    while (($(jobs -rp | wc -l) >= 4)); do wait -n; done
    (
      m="$R/mutant$n.j2"
      perl -0pe "$2" "$src" >"$m"
      if cmp -s "$m" "$src"; then
        echo "✗ мутація «$1» не застосувалась"
      elif env QUIET=1 MUTANT=1 "$var=$m" bash "$0" >/dev/null 2>&1; then
        echo "✗ мутація «$1» вижила"
      else
        echo "✓ мутація «$1» убита"
      fi >"$R/mutant$n.res"
    ) &
  }
  mutants=0
  mutate "без пам'яті старих адрес" 's/\[\[ -f "\$SEEN" \]\] && old=/false && old=/'
  mutate "пам'ять без строку" 's/ && \$1 >= min//'
  mutate "без замка" 's/flock -w 300 9/true/'
  mutate "замок спільний, а не винятковий" 's/flock -w 300 9/flock -s -w 300 9/'
  mutate "час із майбутнього" 's/ && \$1 <= max//'
  mutate "крок годинника стирає пам'ять" 's/now \+ SKEW_S/now/'
  mutate "домен поза списком лишається" 's/ && index\(domains, " " \$2 " "\)//'
  mutate "адреса без перевірки" 's/public\(\$3\) && //'
  for cond in 'o\[1\] == 0' 'o\[1\] == 10' 'o\[1\] == 127' 'o\[1\] >= 224' 'o\[1\] == 100' 'o\[1\] == 169' 'o\[1\] == 172' 'o\[1\] == 192 && o\[2\] == 168' 'o\[1\] == 192 && o\[2\] == 0' 'o\[1\] == 192 && o\[2\] == 88' 'o\[1\] == 198' 'o\[2\] == 18' 'o\[2\] == 19' 'o\[i\] > 255'; do
    mutate "пропущено діапазон $cond" "s/$cond/0/"
  done
  mutate "192.0.0/24 ширший" 's/ && o\[3\] == 0//'
  mutate "192.88.99/24 ширший" 's/ && o\[3\] == 99//'
  mutate "192.168/16 ширший" 's/(o\[1\] == 192) && o\[2\] == 168/$1/'
  mutate "169.254/16 ширший" 's/ && o\[2\] == 254//'
  mutate "198.18/15 ширший" 's/ && \(o\[2\] == 18 \|\| o\[2\] == 19\)//'
  mutate "завищений SKEW_S" 's/SKEW_S=300/SKEW_S=3600/'
  mutate "дробові години пам'яті" 's/KEEP_S=(.*?) \| int/KEEP_S=$1/'
  mutate "правила при вимкненому примусі" 's/if a8_egress_enforce \| bool/if true/'
  mutate "CGNAT ширший за /10" 's/o\[2\] >= 64 && o\[2\] <= 127/1/'
  mutate "172.16/12 ширший" 's/o\[2\] >= 16 && o\[2\] <= 31/1/'
  mutate "дублікати рядків" 's/ && !dup\[\$2 " " \$3\]\+\+//'
  mutate "дублікати за адресою, а не парою" 's/dup\[\$2 " " \$3\]/dup[\$3]/'
  mutate "без timeout на DNS" 's/timeout -k 2 \S+ \S+ \S+ getent/getent/'
  mutate "правила лише після успіху" 's/^trap finish EXIT\n//m; s/\z/finish\n/'
  mutate "зайнятий замок — код 0" 's/(набору не чіпаю" >&2\n  exit) 1/$1 0/'
  mutate "збій запису — код 0" 's/^  failed=1\n//m'
  mutate "збій правил — код 0" 's/ \|\| \{ \(\(rc\)\) \|\| rc=1; \}/ || true/'
  mutate "закріплення з файла пам'яті" 's/printf \x27%s\\n\x27 "\$seen" \|\n  awk/cat "\$SEEN" |\n  awk/'
  mutate "замок читає agent" 's/^chmod 0600 "\$LOCK"\n//m; s/umask 077/umask 022/'
  mutate "remove знімає одну копію" 's/while (have "\$\{rule_drop\[@\]\}"); do(.*?)done/if $1; then$2fi/s' "$RULES_REPO"
  mutate "DROP перед дозволом" 's/\$\(\(pos \+ 1\)\) "\$\{rule_drop/"\$pos" "\${rule_drop/' "$RULES_REPO"
  mutate "закріплено й старі адреси" 's/if \(\$1 == last\[\$2\]\) //'
  mutate "закріплення не пишуться" 's/ && mv -f "\$HOSTS\.new" "\$HOSTS"/ \&\& true/'
  mutate "файл закріплень лише для root" 's/chmod 0644 "\$HOSTS\.new"/chmod 0600 "\$HOSTS.new"/'
  mutate "закріплення до swap" 's/(ipset swap "\$TMP" "\$SET"\n)(.*?попередні закріплення"\nfi\n)/$2$1/s'
  wait
  cat "$R"/mutant*.res
  [[ "$(cat "$R"/mutant*.res | grep -c '^✓')" == "$mutants" ]] || fail=1
fi

if ((fail)); then
  echo "a8-egress-refresh.test: ЧЕРВОНИЙ"
  exit 1
fi
echo "a8-egress-refresh.test: OK"
