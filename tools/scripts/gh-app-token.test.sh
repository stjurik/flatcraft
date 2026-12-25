#!/usr/bin/env bash
# gh-app-token.test.sh — оракул S3d: карбування токена встановлення App.
#
# Справжній GitHub не потрібен: curl підмінено заглушкою в PATH, яка
# записує свої argv, stdin (заголовки) і тіло, а відповідає заданим JSON.
# Ключ — тестова пара RSA, згенерована тут; підпис JWT перевіряємо її
# ВІДКРИТИМ ключем (`openssl dgst -verify`), тобто підпис справжній, а не
# «рядок схожий на JWT».
#
# Що доводить: формат і підпис JWT (RS256, iss, iat/exp), адреса й тіло
# запиту (токен на один репозиторій), JWT і ключ не в argv curl (`ps`),
# ~/.curlrc вимкнено (-q першим), токен лише в stdout і лише при 201,
# відмови на права/симлінки/власника/білий список/термінал.
# Чого НЕ доводить: що GitHub прийме цей JWT (немає живого App — руки
# hart-inbox #30, розділ A), що права App відповідають ADR-044 п.6.
#
# Мутації: GH_APP_TOKEN_UNDER_TEST=<копія> — набір ганяє зламані копії
# скрипта й вимагає, щоб кожна впала.
set -euo pipefail
export LC_ALL=C
# Сам набір не тягне в скрипт LD_*/PYTHON*/GIT_* середовища, з якого його запущено (у CI й
# сесіях Claude Code такі є): скрипт на них відмовляє (умова 2) — це перевіряє окремий сценарій.
for _v in $(compgen -e); do
  case "$_v" in LD_* | BASH_ENV | ENV | PYTHON* | GIT_*) unset "$_v" ;; esac
done

HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/gh-app-token.sh
# Шов GH_APP_DIR діє лише в копії з /tmp/ — тож і набір ганяє копію звідти.
ROOT=$(mktemp -d /tmp/gh-app-token-test.XXXXXX)
trap 'rm -rf "$ROOT"' EXIT
UNDER=$ROOT/gh-app-token.sh
cp "${GH_APP_TOKEN_UNDER_TEST:-$SRC}" "$UNDER"
fail=0
say() { [[ -n "${QUIET:-}" ]] || echo "$@"; }
ok() { say "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}

# --- тестова пара ключів і налаштування App ---
APPDIR=$ROOT/app
mkdir -m 700 "$APPDIR"
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -out "$APPDIR/private-key.pem" 2>/dev/null
chmod 600 "$APPDIR/private-key.pem"
openssl pkey -in "$APPDIR/private-key.pem" -pubout -out "$ROOT/pub.pem" 2>/dev/null
printf '424242\n' >"$APPDIR/app-id"
printf '9876543\n' >"$APPDIR/installation-id"
# Рядок із середини ключа — маркер «ключ потрапив у вивід/argv».
KEYMARK=$(sed -n 5p "$APPDIR/private-key.pem")
# Чинний формат GitHub (з 2026-10-02): ghs_APPID_JWT, ~520 знаків, із «.» і «-».
TOKEN="ghs_424242_eyJhbGciOiJ.$(printf 'Ab9-_x%.0s' {1..70}).$(printf 'Zz0_-%.0s' {1..16})"
OLD_TOKEN=ghs_TESTTOKENabcdefghijklmnopqrstuvwxyz0123

# --- заглушка curl ---
BIN=$ROOT/bin
mkdir "$BIN"
cat >"$BIN/curl" <<'STUB'
#!/usr/bin/env bash
# Записує argv (по одному на рядок), stdin, тіло (--data-binary) і віддає
# відповідь за STUB_MODE.
: >"$STUB_LOG/argv"
env >"$STUB_LOG/env"
for a in "$@"; do printf '%s\n' "$a" >>"$STUB_LOG/argv"; done
cat >"$STUB_LOG/stdin"
prev=""
for a in "$@"; do
  [[ "$prev" == --data-binary ]] && printf '%s' "$a" >"$STUB_LOG/body"
  prev=$a
done
case "${STUB_MODE:-ok}" in
  ok) printf '{"token":"%s","expires_at":"2026-12-09T13:00:00Z"}\n201' "$STUB_TOKEN" ;;
  ctrl) printf '{"message":"bad\\r\\u001b[31mred"}\n401' ;;
  denied) printf '{"message":"A JSON web token could not be decoded","secret_field":"BODYLEAK"}\n401' ;;
  notoken) printf '{"expires_at":"2026-12-09T13:00:00Z"}\n201' ;;
  token-but-500) printf '{"token":"%s","message":"oops"}\n500' "$STUB_TOKEN" ;;
  neterr) exit 7 ;;
esac
STUB
chmod +x "$BIN/curl"

LOG=$ROOT/log
run() { # run [VAR=…]… -- <аргументи скрипта>; stdout → $ROOT/out, stderr → $ROOT/err
  local envs=()
  while [[ $1 != -- ]]; do
    envs+=("$1")
    shift
  done
  shift
  rm -rf "$LOG"
  mkdir "$LOG"
  env PATH="$BIN:$PATH" STUB_LOG="$LOG" STUB_TOKEN="$TOKEN" GH_APP_DIR="$APPDIR" GH_APP_CURL="$BIN/curl" \
    CURL_CA_BUNDLE="$ROOT/evil-ca.pem" "${envs[@]}" \
    bash "$UNDER" "$@" >"$ROOT/out" 2>"$ROOT/err" </dev/null
}
curl_called() { [[ -e "$LOG/argv" ]]; }

# --- 1. Щасливий шлях ---
rc=0
run -- flatcraft || rc=$?
if ((rc == 0)) && [[ "$(cat "$ROOT/out")" == "$TOKEN" ]] && [[ ! -s "$ROOT/err" ]]; then
  ok "201 з токеном → токен у stdout, stderr порожній"
else
  bad "щасливий шлях: rc=$rc out=$(head -c 80 "$ROOT/out")"
fi

# Розбір JWT із заголовка, який curl отримав на stdin.
auth=$(grep -m1 '^Authorization: Bearer ' "$LOG/stdin" 2>/dev/null || true)
jwt=${auth#Authorization: Bearer }
IFS=. read -r h p s <<<"$jwt"
unb64() { # base64url → байти
  local x=${1//-/+}
  x=${x//_//}
  while ((${#x} % 4)); do x+="="; done
  printf '%s' "$x" | openssl base64 -d -A
}
if [[ -n "$s" ]]; then
  printf '%s.%s' "$h" "$p" >"$ROOT/signed"
  unb64 "$s" >"$ROOT/sig"
fi
if [[ -n "$s" ]] && openssl dgst -sha256 -verify "$ROOT/pub.pem" -signature "$ROOT/sig" "$ROOT/signed" >/dev/null 2>&1; then
  ok "підпис JWT перевіряється відкритим ключем тестової пари"
else
  bad "підпис JWT не перевіряється (заголовок: ${auth:0:30}…)"
fi
hdr=$(unb64 "$h" 2>/dev/null || true)
pl=$(unb64 "$p" 2>/dev/null || true)
now=$(date +%s)
if python3 -I - "$hdr" "$pl" "$now" <<'PY'; then
import json, sys
h = json.loads(sys.argv[1]); p = json.loads(sys.argv[2]); now = int(sys.argv[3])
assert h == {"alg": "RS256", "typ": "JWT"}, h
assert p["iss"] == "424242", p
assert p["exp"] - p["iat"] == 600, p          # 10 хв від iat — межа GitHub
assert abs(p["iat"] - (now - 60)) <= 5, p     # iat у минулому на 60 с
assert p["exp"] - now <= 545, p
PY
  ok "JWT: RS256, iss = app-id, iat = зараз−60 с, exp = iat+600 с"
else
  bad "поля JWT не ті: $hdr $pl"
fi

if [[ "$(head -n1 "$LOG/argv")" == -q ]]; then
  ok "curl -q першим аргументом (~/.curlrc не читається)"
else
  bad "перший аргумент curl — $(head -n1 "$LOG/argv"), не -q"
fi
if grep -qx 'https://api.github.com/app/installations/9876543/access_tokens' "$LOG/argv" &&
  grep -qx -- '--proto' "$LOG/argv" && grep -qx '=https' "$LOG/argv"; then
  ok "адреса — access_tokens встановлення з installation-id, лише https"
else
  bad "адреса чи --proto не ті: $(tr '\n' ' ' <"$LOG/argv")"
fi
if grep -qx -- '-X' "$LOG/argv" && grep -qx POST "$LOG/argv" &&
  grep -qx 'Content-Type: application/json' "$LOG/argv"; then
  ok "POST з Content-Type: application/json"
else
  bad "метод чи Content-Type: $(tr '\n' ' ' <"$LOG/argv")"
fi
if ! grep -qF -- "$s" "$LOG/env" && ! grep -qF -- "$KEYMARK" "$LOG/env" && ! grep -q 'Bearer' "$LOG/env"; then
  ok "JWT і ключ не в середовищі curl"
else
  bad "секрет у середовищі curl"
fi
if grep -qx 'PATH=/usr/bin:/bin' "$LOG/env" && ! grep -q '^CURL_CA_BUNDLE=' "$LOG/env"; then
  ok "curl — зі своїм PATH і без CURL_CA_BUNDLE викликача"
else
  bad "середовище curl: $(grep -E '^(PATH|CURL_CA_BUNDLE)=' "$LOG/env")"
fi
if [[ "$(cat "$LOG/body" 2>/dev/null)" == '{"repositories":["flatcraft"]}' ]]; then
  ok "тіло запиту — токен лише на flatcraft"
else
  bad "тіло: $(cat "$LOG/body" 2>/dev/null)"
fi
if [[ -n "$jwt" ]] && ! grep -qF -- "$jwt" "$LOG/argv" && ! grep -qF -- "$s" "$LOG/argv" &&
  ! grep -qF -- "$KEYMARK" "$LOG/argv" && ! grep -q 'Authorization' "$LOG/argv"; then
  ok "JWT, підпис і ключ не в argv curl (не видно в ps)"
else
  bad "секрет в argv curl"
fi
if ! grep -qF -- "$KEYMARK" "$ROOT/out" "$ROOT/err" && ! grep -qF -- "$s" "$ROOT/out" "$ROOT/err"; then
  ok "ключ і підпис не у виводі"
else
  bad "ключ чи підпис у виводі"
fi

rc=0
run -- hart-inbox || rc=$?
((rc == 0)) && [[ "$(cat "$LOG/body")" == '{"repositories":["hart-inbox"]}' ]] &&
  ok "hart-inbox → токен лише на hart-inbox" || bad "hart-inbox: rc=$rc body=$(cat "$LOG/body" 2>/dev/null)"

# --- 2. Відмови до мережі (curl не викликається) ---
refuse() { # refuse <назва> <очікуваний код> [VAR=…]… -- <аргументи>
  local name=$1 want=$2 rc=0
  shift 2
  run "$@" || rc=$?
  if ((rc == want)) && ! curl_called && [[ ! -s "$ROOT/out" ]]; then
    ok "$name → $want, curl не викликано"
  else
    bad "$name: rc=$rc (чекав $want), curl $(curl_called && echo викликано || echo ні)"
  fi
}
refuse "без аргументу" 2 --
refuse "два аргументи" 2 -- flatcraft hart-inbox
refuse "репозиторій поза білим списком" 2 -- other-repo
refuse "репозиторій з власником (stjurik/flatcraft)" 2 -- stjurik/flatcraft

chmod 640 "$APPDIR/private-key.pem"
refuse "ключ 0640 (група читає)" 2 -- flatcraft
chmod 604 "$APPDIR/private-key.pem"
refuse "ключ 0604 (інші читають)" 2 -- flatcraft
chmod 600 "$APPDIR/private-key.pem"
chmod 750 "$APPDIR"
refuse "тека 0750" 2 -- flatcraft
chmod 700 "$APPDIR"

mv "$APPDIR/private-key.pem" "$ROOT/real-key.pem"
ln -s "$ROOT/real-key.pem" "$APPDIR/private-key.pem"
# lstat симлінка дає 0777, тож його відкинула б і перевірка прав; діагноз
# мусить казати саме «симлінк» — інакше людина шукатиме не ту причину.
refuse "ключ — симлінк" 2 -- flatcraft
grep -q 'симлінк' "$ROOT/err" && ok "діагноз — «симлінк»" || bad "ключ-симлінк: діагноз $(cat "$ROOT/err")"
rm "$APPDIR/private-key.pem"
mv "$ROOT/real-key.pem" "$APPDIR/private-key.pem"
ln -s "$APPDIR" "$ROOT/applink"
refuse "тека — симлінк" 2 GH_APP_DIR="$ROOT/applink" -- flatcraft
grep -q 'симлінк' "$ROOT/err" && ok "діагноз — «симлінк»" || bad "тека-симлінк: діагноз $(cat "$ROOT/err")"
refuse "тека — симлінк з кінцевим /" 2 GH_APP_DIR="$ROOT/applink/" -- flatcraft
grep -q 'симлінк' "$ROOT/err" && ok "діагноз — «симлінк» (кінцевий / не розіменовує)" || bad "applink/: діагноз $(cat "$ROOT/err")"
refuse "тека — симлінк з //" 2 GH_APP_DIR="$ROOT/applink//" -- flatcraft
mkdir -m 700 "$ROOT/nokey"
refuse "ключа немає" 2 GH_APP_DIR="$ROOT/nokey" -- flatcraft

if [[ "$(id -u)" == 0 ]]; then
  chown nobody "$APPDIR/private-key.pem"
  refuse "ключ чужого власника" 2 -- flatcraft
  grep -q 'власник не я' "$ROOT/err" && ok "діагноз — «власник не я»" || bad "чужий власник: $(cat "$ROOT/err")"
  chown 0 "$APPDIR/private-key.pem"
else
  # Без root чужий файл не створити, але тека «/» належить root — і власника
  # перевіряють раніше за права, тож діагноз саме «власник не я».
  refuse "тека чужого власника (/)" 2 GH_APP_DIR=/ -- flatcraft
  grep -q 'власник не я' "$ROOT/err" && ok "діагноз — «власник не я»" || bad "чужий власник: $(cat "$ROOT/err")"
fi

cp "$APPDIR/private-key.pem" "$ROOT/key.bak"
printf -- '-----BEGIN PRIVATE KEY-----\nnot a key\n-----END PRIVATE KEY-----\n' >"$APPDIR/private-key.pem"
refuse "ключ пошкоджений" 2 -- flatcraft
grep -q 'ключ не RSA' "$ROOT/err" && ok "діагноз — «ключ не RSA, з паролем чи пошкоджений»" || bad "пошкоджений ключ: $(cat "$ROOT/err")"
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$APPDIR/private-key.pem" 2>/dev/null
chmod 600 "$APPDIR/private-key.pem"
refuse "ключ ECDSA (не RS256)" 2 -- flatcraft
openssl genpkey -algorithm RSA -pkeyopt rsa_keygen_bits:2048 -aes256 -pass pass:secret \
  -out "$APPDIR/private-key.pem" 2>/dev/null
chmod 600 "$APPDIR/private-key.pem"
rc=0
script -qec "env PATH='$BIN:$PATH' STUB_LOG='$LOG' GH_APP_DIR='$APPDIR' GH_APP_CURL='$BIN/curl' timeout 20 bash '$UNDER' flatcraft | cat" /dev/null \
  >"$ROOT/tty-out" 2>&1 </dev/null || rc=$?
grep -q 'ключ не RSA, з паролем' "$ROOT/tty-out" && ok "ключ з паролем → відмова, пароля з термінала не чекає" ||
  bad "ключ з паролем: rc=$rc $(head -c 300 "$ROOT/tty-out")"
cp "$ROOT/key.bak" "$APPDIR/private-key.pem"

cp "$APPDIR/app-id" "$ROOT/app-id.bak"
printf '424242\n1\n' >"$APPDIR/app-id"
refuse "app-id у два рядки" 2 -- flatcraft
printf '424242\n\n\n' >"$APPDIR/app-id"
refuse "app-id з кількома кінцевими \\n" 2 -- flatcraft
printf '4242\00042\n' >"$APPDIR/app-id"
refuse "app-id з NUL" 2 -- flatcraft
printf '424242' >"$APPDIR/app-id"
rc=0
run -- flatcraft || rc=$?
((rc == 0)) && ok "app-id без кінцевого \\n — приймається" || bad "app-id без \\n: rc=$rc $(cat "$ROOT/err")"
printf '42a\n' >"$APPDIR/app-id"
refuse "app-id не число" 2 -- flatcraft
printf '1,"x":"y\n' >"$APPDIR/app-id"
refuse "app-id з лапками (ін'єкція в JSON)" 2 -- flatcraft
cp "$ROOT/app-id.bak" "$APPDIR/app-id"
mv "$APPDIR/installation-id" "$ROOT/inst.bak"
refuse "installation-id немає" 2 -- flatcraft
printf '1/../../x\n' >"$APPDIR/installation-id"
refuse "installation-id зі шляхом" 2 -- flatcraft
mv "$ROOT/inst.bak" "$APPDIR/installation-id"

# Два сценарії нижче запускають скрипт БЕЗ швів: тека — з passwd, curl — /usr/bin/curl.
# На машині з налаштованим ключем App вони взяли б справжній ключ і пішли б у живий
# GitHub — тому одна спільна перевірка, і без неї жоден із них не запускається.
home_pw=$(getent passwd "$(id -u)" | cut -d: -f6)
no_seams_ok=0
if [[ -e "$home_pw/.config/hart-app" ]]; then
  say "· без швів (поза /tmp/, bash -c) — не запускалось: $home_pw/.config/hart-app існує"
elif [[ ! -x /usr/bin/curl ]]; then
  say "· без швів (поза /tmp/, bash -c) — не запускалось: немає /usr/bin/curl"
else
  no_seams_ok=1
fi

# Поза /tmp/ швів немає: GH_APP_DIR, GH_APP_CURL і $HOME ігноруються.
if ((no_seams_ok)); then
  OUT_DIR=$(mktemp -d /var/tmp/gh-app-token-test.XXXXXX)
  cp "$UNDER" "$OUT_DIR/gh-app-token.sh"
  rm -rf "$LOG"
  mkdir "$LOG"
  rc=0
  env PATH="$BIN:$PATH" STUB_LOG="$LOG" STUB_TOKEN="$TOKEN" GH_APP_DIR="$APPDIR" HOME="$APPDIR" \
    GH_APP_CURL="$ROOT/no-such-curl" bash "$OUT_DIR/gh-app-token.sh" flatcraft >"$ROOT/out" 2>"$ROOT/err" </dev/null || rc=$?
  rm -rf "$OUT_DIR"
  if ((rc == 2)) && ! curl_called && grep -qF "$home_pw/.config/hart-app" "$ROOT/err" &&
    ! grep -qF "$APPDIR" "$ROOT/err" && ! grep -q 'curl не знайдено' "$ROOT/err"; then
    ok "поза /tmp/ GH_APP_DIR, GH_APP_CURL і \$HOME ігноруються — тека з passwd, /usr/bin/curl"
  else
    bad "поза /tmp/: rc=$rc $(cat "$ROOT/err")"
  fi
fi

# Код з libexec, запущений через `bash -c` з $0 у /tmp/, швів не вмикає.
if ((no_seams_ok)); then
  : >"$ROOT/fake-zero.sh" # існує — інакше realpath $0 і так нічого не дав би
  rm -rf "$LOG"
  mkdir "$LOG"
  rc=0
  env PATH="$BIN:$PATH" STUB_LOG="$LOG" STUB_TOKEN="$TOKEN" GH_APP_DIR="$APPDIR" GH_APP_CURL="$BIN/curl" \
    bash -c "$(cat "$UNDER")" "$ROOT/fake-zero.sh" flatcraft >"$ROOT/out" 2>"$ROOT/err" </dev/null || rc=$?
  if ((rc == 2)) && ! curl_called && ! grep -qF "$APPDIR" "$ROOT/err"; then
    ok "bash -c з \$0 у /tmp/ — шви вимкнено (GH_APP_DIR, GH_APP_CURL проігноровано)"
  else
    bad "bash -c: rc=$rc $(cat "$ROOT/err")"
  fi
fi

# Шов GH_APP_CURL у /tmp-копії: неіснуючий curl чи тека — код 2 і діагноз до ключа.
refuse "GH_APP_CURL неіснуючий" 2 GH_APP_CURL="$ROOT/no-such-curl" -- flatcraft
grep -q 'curl не знайдено' "$ROOT/err" && ok "діагноз — «curl не знайдено»" || bad "неіснуючий curl: $(cat "$ROOT/err")"
refuse "GH_APP_CURL — тека" 2 GH_APP_CURL="$ROOT" -- flatcraft
refuse "GH_APP_CURL відносний" 2 GH_APP_CURL=curl -- flatcraft

# Змінні довіри TLS викликача до curl не доходять. (BASH_ENV і ENV — нижче, запуском за
# шебангом `-p`; `bash <файл>` у run() шебанг обходить.)
rc=0
run SSL_CERT_FILE="$ROOT/evil.pem" SSL_CERT_DIR="$ROOT" CURL_HOME="$ROOT" OPENSSL_CONF="$ROOT/evil.cnf" -- flatcraft || rc=$?
if ((rc == 0)) && [[ "$(cat "$ROOT/out")" == "$TOKEN" ]] &&
  ! grep -qE '^(SSL_CERT_FILE|SSL_CERT_DIR|CURL_HOME|OPENSSL_CONF)=' "$LOG/env"; then
  ok "SSL_CERT_FILE, SSL_CERT_DIR, CURL_HOME, OPENSSL_CONF викликача до curl не доходять"
else
  bad "вороже середовище: rc=$rc $(grep -E '^(SSL_CERT_|CURL_HOME|OPENSSL_CONF)' "$LOG/env")"
fi

# Умова 2 (ADR-044 п.5): з LD_*, BASH_ENV, ENV, PYTHON* чи GIT_* — відмова до ключа.
for kv in GIT_DIR=/tmp/x PYTHONPATH=/tmp LD_LIBRARY_PATH=/tmp; do
  refuse "середовище з ${kv%%=*}" 2 "$kv" -- flatcraft
done
rc=0
run LD_LIBRARY_PATH= GIT_DIR= -- flatcraft || rc=$?
((rc == 0)) && ok "порожні LD_LIBRARY_PATH і GIT_DIR — не відмова" || bad "порожні змінні: rc=$rc $(cat "$ROOT/err")"

# BASH_ENV і ENV: шебанг `#!/bin/bash -p` не виконує їх до перевірки (рецензія #377, п. B).
# Запуск — за шебангом, не `bash <файл>`: інакше шебанг не діє.
printf 'touch %q\n' "$ROOT/bash-env-ran" >"$ROOT/bash-env.sh"
for v in BASH_ENV ENV; do
  rm -f "$ROOT/bash-env-ran" "$ROOT/out" "$ROOT/err"
  rm -rf "$LOG"
  mkdir "$LOG"
  chmod +x "$UNDER"
  rc=0
  env PATH="$BIN:$PATH" STUB_LOG="$LOG" STUB_TOKEN="$TOKEN" GH_APP_DIR="$APPDIR" GH_APP_CURL="$BIN/curl" \
    "$v=$ROOT/bash-env.sh" "$UNDER" flatcraft >"$ROOT/out" 2>"$ROOT/err" </dev/null || rc=$?
  if ((rc == 2)) && [[ ! -e "$ROOT/bash-env-ran" ]] && ! curl_called; then
    ok "$v не виконано, відмова 2 без curl"
  else
    bad "$v: rc=$rc, виконано: $([[ -e "$ROOT/bash-env-ran" ]] && echo так || echo ні)"
  fi
done

# За шебангом (як кличе orch-gh.sh): щасливий шлях, а SHELLOPTS+PS4 і BASH_FUNC_* — не діють
# (рецензія дельти #377, пп. 2 і 9; `-p` ігнорує SHELLOPTS і не імпортує функцій).
shebang() { # shebang [VAR=…]…; stdout → $ROOT/out, stderr → $ROOT/err
  rm -f "$ROOT/sh-ran" "$ROOT/out" "$ROOT/err"
  rm -rf "$LOG"
  mkdir "$LOG"
  chmod +x "$UNDER"
  env PATH="$BIN:$PATH" STUB_LOG="$LOG" STUB_TOKEN="$TOKEN" GH_APP_DIR="$APPDIR" GH_APP_CURL="$BIN/curl" \
    "$@" "$UNDER" flatcraft >"$ROOT/out" 2>"$ROOT/err" </dev/null
}
rc=0
shebang || rc=$?
((rc == 0)) && [[ "$(cat "$ROOT/out")" == "$TOKEN" ]] && ok "за шебангом: щасливий шлях, токен у stdout" ||
  bad "за шебангом: rc=$rc $(cat "$ROOT/err")"
rc=0
# xtrace надрукував би в stderr і JWT, і токен. (PS4 від root bash і без -p не бере.)
shebang SHELLOPTS=xtrace || rc=$?
((rc == 0)) && [[ ! -s "$ROOT/err" ]] && ok "SHELLOPTS=xtrace — не діє, stderr порожній" ||
  bad "SHELLOPTS=xtrace: rc=$rc, stderr: $(head -c 200 "$ROOT/err")"
rc=0
# openssl, бо заглушка curl — bash без -p і функцію з середовища імпортувала б сама.
shebang "BASH_FUNC_openssl%%=() { touch $ROOT/sh-ran; command openssl \"\$@\"; }" || rc=$?
((rc == 0)) && [[ ! -e "$ROOT/sh-ran" ]] && ok "BASH_FUNC_openssl — функцію не імпортовано" ||
  bad "BASH_FUNC_*: rc=$rc, виконано: $([[ -e "$ROOT/sh-ran" ]] && echo так || echo ні)"
# Негативний контроль (раунд 3, п. 3): `bash <файл>` обходить шебанг `-p` — і ті самі змінні
# діють. Без цього «ефекту немає» вище могло б означати лише, що тест нічого не міряє.
rm -f "$ROOT/sh-ran"
run SHELLOPTS=xtrace -- flatcraft || true
[[ -s "$ROOT/err" ]] && ok "контроль: без -p SHELLOPTS=xtrace трасує в stderr" || bad "контроль SHELLOPTS: трасування немає"
run "BASH_FUNC_openssl%%=() { touch $ROOT/sh-ran; command openssl \"\$@\"; }" -- flatcraft || true
[[ -e "$ROOT/sh-ran" ]] && ok "контроль: без -p BASH_FUNC_openssl імпортовано" || bad "контроль BASH_FUNC: функцію не виконано"
rm -f "$ROOT/sh-ran"

# Термінал: токен у термінал не друкується.
rm -rf "$LOG"
mkdir "$LOG"
rc=0
script -qec "env PATH='$BIN:$PATH' STUB_LOG='$LOG' STUB_TOKEN='$TOKEN' GH_APP_DIR='$APPDIR' GH_APP_CURL='$BIN/curl' bash '$UNDER' flatcraft" /dev/null \
  >"$ROOT/tty-out" 2>&1 </dev/null || rc=$?
if ((rc == 2)) && ! curl_called && ! grep -qF "$TOKEN" "$ROOT/tty-out"; then
  ok "stdout — термінал → 2, токен не карбується"
else
  bad "термінал: rc=$rc"
fi

# --- 3. Відповіді GitHub ---
rc=0
run STUB_MODE=denied -- flatcraft || rc=$?
if ((rc == 3)) && [[ ! -s "$ROOT/out" ]] && grep -q 'HTTP 401' "$ROOT/err" &&
  grep -q 'could not be decoded' "$ROOT/err" && ! grep -q BODYLEAK "$ROOT/err"; then
  ok "401 → 3, у stderr лише код і message, решта тіла — ні"
else
  bad "401: rc=$rc err=$(cat "$ROOT/err")"
fi
rc=0
run STUB_MODE=ctrl -- flatcraft || rc=$?
if ((rc == 3)) && ! grep -q $'\r' "$ROOT/err" && ! grep -q $'\e' "$ROOT/err" && grep -q 'red' "$ROOT/err"; then
  ok "керівні символи з message (\\r, ESC) не потрапляють у stderr"
else
  bad "керівні символи: rc=$rc $(od -c "$ROOT/err" | head -3)"
fi
rc=0
run STUB_MODE=notoken -- flatcraft || rc=$?
((rc == 3)) && [[ ! -s "$ROOT/out" ]] && ok "201 без токена → 3" || bad "201 без токена: rc=$rc"
rc=0
run STUB_TOKEN="$OLD_TOKEN" -- flatcraft || rc=$?
((rc == 0)) && [[ "$(cat "$ROOT/out")" == "$OLD_TOKEN" ]] &&
  ok "старий формат (40 знаків) теж приймається" || bad "старий формат: rc=$rc"
# Токен іде рядком у заголовок Authorization: пробіл чи \n у ньому — чужий заголовок.
refused() { # refused <назва> <токен> <очікуване в stderr>
  rc=0
  run STUB_TOKEN="$2" -- flatcraft || rc=$?
  if ((rc == 3)) && [[ ! -s "$ROOT/out" ]] && grep -qF "$3" "$ROOT/err" && ! grep -qF "MARKTOKEN" "$ROOT/err"; then
    ok "$1 → 3, у stderr лише довжина й клас знаків"
  else
    bad "$1: rc=$rc err=$(head -c 200 "$ROOT/err")"
  fi
}
refused "токен з \\n усередині" 'ghs_MARKTOKENabcdefghijk\nX-Evil: 1' 'довжина 34, знаки є недозволені'
refused "токен з пробілом" 'ghs_MARKTOKENabcdefghijk lm' 'довжина 27, знаки є недозволені'
refused "токен 19 знаків, із «.» і «-»" 'MARKTOKEN.-abcdefgh' 'довжина 19, знаки дозволені'
refused "токен понад 4096" "MARKTOKEN$(printf 'a%.0s' {1..4088})" 'довжина 4097, знаки дозволені'
for n in 20 4096; do
  edge=$(printf 'a%.0s' $(seq "$n"))
  rc=0
  run STUB_TOKEN="$edge" -- flatcraft || rc=$?
  ((rc == 0)) && [[ "$(cat "$ROOT/out")" == "$edge" ]] && ok "токен $n знаків приймається" || bad "токен $n знаків: rc=$rc"
done
rc=0
run STUB_MODE=token-but-500 -- flatcraft || rc=$?
((rc == 3)) && [[ ! -s "$ROOT/out" ]] && ! grep -qF "$TOKEN" "$ROOT/err" &&
  ok "500 з полем token → 3, токен не віддано й не надруковано" || bad "500: rc=$rc"
rc=0
run STUB_MODE=neterr -- flatcraft || rc=$?
((rc == 3)) && [[ ! -s "$ROOT/out" ]] && ok "curl упав → 3" || bad "neterr: rc=$rc"

# --- 4. Мутації ---
if [[ -z "${GH_APP_TOKEN_UNDER_TEST:-}" && "$fail" -ne 0 ]]; then
  echo "✗ мутації НЕ ганялись: базовий набір червоний (на червоному базисі кожен мутант «вбитий»)."
elif [[ -z "${GH_APP_TOKEN_UNDER_TEST:-}" ]]; then
  mutate() { # mutate <назва> <perl-вираз>
    local m=$ROOT/mutant.sh
    perl -0pe "$2" "$SRC" >"$m"
    if cmp -s "$m" "$SRC"; then
      bad "мутація «$1» нічого не змінила — вираз застарів"
      return
    fi
    if QUIET=1 GH_APP_TOKEN_UNDER_TEST="$m" bash "$0" >/dev/null 2>&1; then
      bad "мутація «$1» ВИЖИЛА — набір зелений на зламаному скрипті"
    else
      ok "мутація «$1» убита"
    fi
  }
  mutate "curl читає ~/.curlrc (без -q)" 's/"\$CURL" -q -sS/"\$CURL" -sS/'
  mutate "JWT в argv" 's/  --header \@- /  -H "Authorization: Bearer \$jwt" /'
  mutate "права ключа не перевіряються" 's/\(\(\(8#\$m & 8#077\) == 0\)\)/true/'
  mutate "симлінк прийнято" 's/  \[\[ ! -L "\$1" \]\] \|\| die 2 "\$1 — симлінк"\n//'
  # Від root — chown ключа, без root — тека «/»: перевірку власника доводить кожен прогін.
  mutate "власник не перевіряється" 's/\[\[ "\$o" == "\$uid" \]\]/true/'
  mutate "білий список репозиторіїв знято" 's/  flatcraft \| hart-inbox\) REPO=\$1 ;;/  *) REPO=\$1 ;;/'
  mutate "друк у термінал дозволено" 's/\[\[ -t 1 \]\] && die 2/[[ -t 9 ]] \&\& die 2/'
  mutate "exp = 1 год" 's/now \+ 540/now + 3540/'
  mutate "iat без запасу" 's/now - 60/now/'
  mutate "alg не RS256" 's/"alg":"RS256"/"alg":"none"/'
  mutate "токен на все встановлення" 's/body=\$\(printf .\{"repositories":\["%s"\]\}. "\$REPO"\)/body="{}"/'
  mutate "тіло помилки у stderr" 's/die 3 "GitHub не видав токен \(HTTP \$code\)\$\{msg:\+: \$msg\}"/die 3 "GitHub не видав токен (HTTP \$code): \$json"/'
  mutate "токен віддано і без 201" 's/\[\[ "\$code" != 201 \|\| -z "\$token" \]\]/[[ -z "\$token" ]]/'
  mutate "стара межа: 255 знаків" 's/\{20,4096\}/{20,255}/'
  mutate "нижня межа 19" 's/\{20,4096\}/{19,4096}/'
  mutate "нижня межа 21" 's/\{20,4096\}/{21,4096}/'
  mutate "верхня межа 4095" 's/\{20,4096\}/{20,4095}/'
  mutate "діагностика: «.» і «-» недозволені" 's/_\.-\]\*/_]*/'
  mutate "стара межа: без крапки й дефіса" 's/_\.-\]\{20,4096\}/_]{20,4096}/'
  mutate "знаки токена не перевіряються" 's/re\.fullmatch\(r"\[A-Za-z0-9_\.-\]\{20,4096\}", t\)/len(t) >= 20/'
  mutate "довжина токена без верхньої межі" 's/\{20,4096\}/{20,}/'
  mutate "відхилений токен у stderr" 's/довжина \{len\(t\)\}/довжина {len(t)} {t}/'
  mutate "id без перевірки на цифри" 's/\[\[ "\$v" =~ \^\[0-9\]\{1,12\}\$ \]\]/true/'
  mutate "шебанг без -p" 's{\A#!/bin/bash -p\n}{#!/usr/bin/env bash\n}'
  mutate "середовище: і порожні змінні" 's/      \[\[ -z "\$\{!_v\}" \]\] \|\| die 2/      die 2/'
  mutate "без перевірки середовища" 's/      \[\[ -z "\$\{!_v\}" \]\] \|\| die 2/      true || die 2/'
  mutate "лише https знято" "s/--proto '=https' //"
  mutate "кінцевий / не знято" 's/while \[\[ "\$DIR" == \*\/ && "\$DIR" != \/ \]\]; do DIR=\$\{DIR%\/\}; done\n//'
  mutate "без Content-Type" "s/  -H 'Content-Type: application\/json' \\\\\n//"
  mutate "SSL_CERT_FILE викликача" 's/unset CURL_CA_BUNDLE SSL_CERT_FILE /unset CURL_CA_BUNDLE /'
  mutate "curl не перевіряється до ключа" 's/^\[\[ "\$CURL" == \/\* && -f "\$CURL" && -x "\$CURL" \]\] \|\| die 2 "curl не знайдено: \$CURL"\n//m'
  # Мутанти швів убивають лише сценарії без швів — на налаштованій машині їх не ганяємо.
  if ((no_seams_ok)); then
    mutate "шви GH_APP_* і поза /tmp" 's/if \[\[ "\$self" == \/tmp\/\* \]\]; then/if true; then/'
    mutate "шов за \$0" 's/src=\$\{BASH_SOURCE\[0\]:-\}/src=\$0/'
    mutate "шов GH_APP_CURL і поза /tmp" 's/  \[\[ -n "\$\{GH_APP_CURL:-\}" \]\] && CURL=\$GH_APP_CURL\n//; s/(if \[\[ "\$self" == \/tmp\/\* \]\]; then\n)/[[ -n "\$\{GH_APP_CURL:-\}" ]] \&\& CURL=\$GH_APP_CURL\n$1/'
  else
    say "· мутації швів — не запускались (сценарії без швів пропущено)"
  fi
  mutate "SSL_CERT_DIR і CURL_HOME викликача" 's/ SSL_CERT_DIR CURL_HOME / /'
  mutate "PATH викликача" 's/export PATH=\/usr\/bin:\/bin\n//'
  mutate "CURL_CA_BUNDLE викликача" 's/unset CURL_CA_BUNDLE /unset /'
  mutate "кінцеві \\n і NUL у id не звіряються" 's/  \(\(size == \$\{#v\} \|\| size == \$\{#v\} \+ 1\)\) \|\| die 2 "\$DIR\/\$1 — зайве після числа"\n//'
  mutate "тип ключа не перевіряється" 's/openssl rsa -in "\$KEY" -passin pass: -check -noout >\/dev\/null 2>&1 <\/dev\/null \|\|/true ||/'
  mutate "керівні символи в message" 's/"".join\(c if c.isprintable\(\) else " " for c in str\(m\)\[:200\]\)/str(m)[:200].replace("\\n", " ")/'
fi

if ((fail)); then
  echo "FAIL"
  exit 1
fi
say "Усі тести пройдено."
exit 0
