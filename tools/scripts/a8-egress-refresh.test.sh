#!/usr/bin/env bash
# a8-egress-refresh.test.sh — набір дозволених адрес і закріплені адреси контейнерів A8.
#
# ЩО ДОВОДИТЬ. Виконується СПРАВЖНІЙ шаблон, відрендерений Jinja; підмінено ipset (пам'ятає
# набори у файлах), getent, curl, date. Після ротації DNS стара адреса лишається дозволеною,
# кожна закріплена адреса — у наборі, збій DNS не стирає ні набору, ні закріплень, а
# домен, прибраний зі списку, зникає одразу.
# ЧОГО НЕ ДОВОДИТЬ. Що docker і agy беруть адресу з --add-host і що Google на ній відповідає:
# це V9 і V26d у verify.yml на живій A8. Передачу в docker тримає a8-run-agent.test.sh.
#
# Запуск: tools/scripts/a8-egress-refresh.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TPL_REPO="$HERE/../../infra/ansible/roles/a8/templates/a8-egress-refresh.sh.j2"
TPL="${EGRESS_UNDER_TEST:-$TPL_REPO}"
R="$(mktemp -d)"
trap 'rm -rf "$R"' EXIT
fail=0
ok() { [[ -n "${QUIET:-}" ]] || echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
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
import sys, jinja2
tpl, root, dst, *domains = sys.argv[1:]
env = jinja2.Environment(trim_blocks=True, keep_trailing_newline=True, undefined=jinja2.StrictUndefined)
env.filters["bool"] = bool
open(dst, "w", encoding="utf-8").write(env.from_string(open(tpl, encoding="utf-8").read()).render(
    ansible_managed="test", a8_egress_ipset="tset", a8_egress_keep_hours=24, a8_egress_refresh_minutes=30,
    a8_egress_state_dir=f"{root}/state", a8_egress_hosts_file=f"{root}/run/hosts",
    a8_egress_domains=domains, a8_egress_extra_cidrs=[], a8_egress_enforce=False))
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
for ((i = 0; i < 200; i++)); do [[ -e "$R/hold" ]] || break; : >"$R/held"; sleep 0.1; done
[[ -f "$R/dns/\$2" ]] || exit 2
sed 's/\$/ STREAM/' "$R/dns/\$2"
SH
printf '#!/usr/bin/env bash\nexit 22\n' >"$R/bin/curl"
printf '#!/usr/bin/env bash\ncat "%s/now"\n' "$R" >"$R/bin/date"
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

# Два запуски водночас: другий не чіпає набору, доки перший не закінчив.
render "$R/refresh" oauth.test pypi.test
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

if [[ -z "${EGRESS_UNDER_TEST:-}" && $fail == 0 ]]; then
  mutate() { # mutate <назва> <perl-вираз>
    local m="$R/mutant.j2"
    perl -0pe "$2" "$TPL_REPO" >"$m"
    if cmp -s "$m" "$TPL_REPO"; then
      bad "мутація «$1» не застосувалась"
    elif QUIET=1 EGRESS_UNDER_TEST="$m" bash "$0" >/dev/null 2>&1; then
      bad "мутація «$1» вижила"
    else
      ok "мутація «$1» убита"
    fi
  }
  mutate "без пам'яті старих адрес" 's/\[\[ -f "\$SEEN" \]\] && old=/false && old=/'
  mutate "пам'ять без строку" 's/ && \$1 >= min//'
  mutate "без замка" 's/flock -w 300 9/true/'
  mutate "замок спільний, а не винятковий" 's/flock -w 300 9/flock -s -w 300 9/'
  mutate "час із майбутнього" 's/ && \$1 <= max//'
  mutate "домен поза списком лишається" 's/ && index\(domains, " " \$2 " "\)//'
  mutate "адреса без перевірки" 's/\$3 ~ re && //'
  mutate "закріплено й старі адреси" 's/if \(\$1 == last\[\$2\]\) //'
  mutate "закріплення не пишуться" 's/ && mv -f "\$HOSTS\.new" "\$HOSTS"//'
  mutate "файл закріплень лише для root" 's/chmod 0644 "\$HOSTS\.new"/chmod 0600 "\$HOSTS.new"/'
  mutate "закріплення до swap" 's/(ipset swap "\$TMP" "\$SET"\n)(.*?mv -f "\$HOSTS\.new" "\$HOSTS"\n)/$2$1/s'
fi

if ((fail)); then
  echo "a8-egress-refresh.test: ЧЕРВОНИЙ"
  exit 1
fi
echo "a8-egress-refresh.test: OK"
