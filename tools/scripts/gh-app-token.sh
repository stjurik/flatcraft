#!/bin/bash -p
# gh-app-token.sh <repo> — токен встановлення GitHub App hart-orchestrator,
# обмежений одним репозиторієм (S3d, ADR-044 п.6).
#
# Викликається дверима оркестратора (orch-gh.sh, S3b′) на КОЖЕН виклик:
# токен живе ≤1 год у GitHub і секунди в нас — у змінній процесу, що його
# попросив. Сам скрипт токена не зберігає.
#
#   token=$(gh-app-token.sh flatcraft)
#
# Межі (чому так):
# - Вихід — лише в канал/файл, не в термінал: токен, надрукований у сесії,
#   потрапляє в журнал сесії. На tty — відмова.
# - JWT і токен не потрапляють в argv (видно в `ps` будь-якому користувачу):
#   заголовок Authorization curl читає зі stdin (`--header @-`), тіло запиту
#   не містить секретів. Ключ openssl отримує ШЛЯХОМ — шлях не секрет.
# - `curl -q` першим аргументом: ~/.curlrc не читається (інакше рядок
#   `trace`/`proxy` у ньому виніс би заголовок з JWT деінде).
# - Ключ — звичайний файл (не симлінк) власника-виклику, без прав групи й
#   інших; тека — так само 0700. Інакше відмова: ключ, який може прочитати
#   хтось ще, уже скомпрометований, і карбувати ним — значить це приховати.
# - Репозиторій — лише з білого списку: токен на один репо, а не на все
#   встановлення (найменші права).
# - Тіло відповіді при помилці не друкуємо: лише HTTP-код і поле `message`,
#   якщо воно є (у помилках GitHub токена немає, але тіло — чужі дані).
#
# Налаштування (не секрети, hart-inbox #30, розділ A): у теці
# <домашня з passwd>/.config/hart-app лежать private-key.pem, app-id,
# installation-id (лише цифри, один рядок). $HOME середовища не читається.
# Шов GH_APP_DIR для тесту діє, лише коли скрипт лежить у /tmp/ (fail closed,
# як у дверях orch-*: копія в libexec шва не має).
#
# Коди виходу: 0 — токен у stdout; 2 — використання/налаштування; 3 — GitHub
# відмовив або відповідь без токена.
set -euo pipefail
export LC_ALL=C
umask 077
# Свій PATH і без змінних, що міняють довіру TLS curl/openssl: підставний curl
# чи чужий CA-бандл від викликача отримали б JWT. Проксі-змінні лишаються:
# через HTTPS-проксі йде лише CONNECT, заголовок — усередині TLS.
export PATH=/usr/bin:/bin
unset CURL_CA_BUNDLE SSL_CERT_FILE SSL_CERT_DIR CURL_HOME OPENSSL_CONF

API=https://api.github.com

die() { # die <код> <повідомлення>
  echo "gh-app-token: $2" >&2
  exit "$1"
}

# Чисте середовище (ADR-044 п.5, умова 2): з такими змінними — відмова до ключа. Це
# сигналізатор, не бар'єр: LD_PRELOAD діє ще на старті bash. BASH_ENV і ENV не діють лише
# завдяки `-p` у шебанзі та абсолютному шляху до bash (рецензія #377, п. B). Бар'єр —
# не пустити змінну в процес: хук (умова 1) і проба S3f.
for _v in $(compgen -e); do
  case "$_v" in
    LD_* | BASH_ENV | ENV | PYTHON* | GIT_*)
      [[ -z "${!_v}" ]] || die 2 "середовище з LD_*, BASH_ENV, ENV, PYTHON* чи GIT_*"
      ;;
  esac
done
unset _v

[[ $# -eq 1 ]] || die 2 "використання: gh-app-token.sh <flatcraft|hart-inbox>"
case "$1" in
  flatcraft | hart-inbox) REPO=$1 ;;
  *) die 2 "репозиторій поза білим списком" ;;
esac
[[ -t 1 ]] && die 2 "stdout — термінал; токен віддаю лише в канал чи файл"

home=$(getent passwd "$(id -u)" | cut -d: -f6) || die 2 "немає запису в passwd"
[[ -n "$home" ]] || die 2 "немає домашньої теки в passwd"
DIR=$home/.config/hart-app
# Де лежить скрипт — з BASH_SOURCE, а не з $0: `bash -c "$(cat …)" /tmp/x` дає
# $0=/tmp/x, але порожній BASH_SOURCE — і швів тоді немає (fail closed).
src=${BASH_SOURCE[0]:-}
self=/nonexistent
[[ -n "$src" && -f "$src" ]] && { self=$(realpath -- "$src") || die 2 "не знаю, де лежу"; }
CURL=/usr/bin/curl
if [[ "$self" == /tmp/* ]]; then
  [[ -n "${GH_APP_DIR:-}" ]] && DIR=$GH_APP_DIR
  [[ -n "${GH_APP_CURL:-}" ]] && CURL=$GH_APP_CURL
fi
# Перевірка curl — до ключа: збій видно одразу, і тест бачить, який curl обрано.
[[ "$CURL" == /* && -f "$CURL" && -x "$CURL" ]] || die 2 "curl не знайдено: $CURL"
# Кінцевий «/» розіменував би симлінк у перевірках нижче — знімаємо.
while [[ "$DIR" == */ && "$DIR" != / ]]; do DIR=${DIR%/}; done
KEY=$DIR/private-key.pem
uid=$(id -u)

# Перевірка власника й прав: тека і ключ — не симлінки, власник — я,
# жодних бітів групи/інших.
check_private() { # check_private <шлях> <вид: -d|-f>
  [[ ! -L "$1" ]] || die 2 "$1 — симлінк"
  test "$2" "$1" || die 2 "$1 — немає або не той тип"
  local o m om
  om=$(stat -c '%u %a' -- "$1") || die 2 "$1 — stat не вдався"
  read -r o m <<<"$om"
  [[ "$o" == "$uid" ]] || die 2 "$1 — власник не я"
  (((8#$m & 8#077) == 0)) || die 2 "$1 — права $m, потрібно без групи й інших"
}
check_private "$DIR" -d
check_private "$KEY" -f

read_id() { # read_id <файл> — увесь файл: цифри і щонайбільше один кінцевий \n
  local v="" size
  [[ -f "$DIR/$1" && ! -L "$DIR/$1" ]] || die 2 "$DIR/$1 — немає"
  size=$(stat -c %s -- "$DIR/$1") || die 2 "$DIR/$1 — stat не вдався"
  v=$(head -c 64 -- "$DIR/$1") || die 2 "$DIR/$1 — не читається"
  [[ "$v" =~ ^[0-9]{1,12}$ ]] || die 2 "$DIR/$1 — не число"
  # $(…) зрізає всі кінцеві \n і NUL — тож звіряємо розмір файла з прочитаним.
  ((size == ${#v} || size == ${#v} + 1)) || die 2 "$DIR/$1 — зайве після числа"
  printf '%s' "$v"
}
APP_ID=$(read_id app-id)
INST_ID=$(read_id installation-id)

# Ключ — RSA без пароля: інакше підпис був би не RS256 (GitHub відмовить — код 3
# замість 2) чи openssl чекав би пароля з термінала.
openssl rsa -in "$KEY" -passin pass: -check -noout >/dev/null 2>&1 </dev/null ||
  die 2 "ключ не RSA, з паролем чи пошкоджений"

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# iat на 60 с у минулому — запас на розбіжність годинників (рекомендація
# GitHub); exp — 9 хв (межа GitHub — 10).
now=$(date +%s)
header=$(printf '%s' '{"alg":"RS256","typ":"JWT"}' | b64url)
payload=$(printf '{"iat":%d,"exp":%d,"iss":"%s"}' "$((now - 60))" "$((now + 540))" "$APP_ID" | b64url)
sig=$(printf '%s.%s' "$header" "$payload" | openssl dgst -sha256 -sign "$KEY" -passin pass: -binary 2>/dev/null | b64url) ||
  die 2 "підпис JWT не вдався (ключ пошкоджений чи не RSA)"
[[ -n "$sig" ]] || die 2 "підпис JWT не вдався"
jwt="$header.$payload.$sig"

body=$(printf '{"repositories":["%s"]}' "$REPO")
resp=$(printf 'Authorization: Bearer %s\n' "$jwt" | "$CURL" -q -sS --proto '=https' --max-time 30 \
  -X POST -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' \
  -H 'Content-Type: application/json' \
  --header @- --data-binary "$body" -w '\n%{http_code}' \
  "$API/app/installations/$INST_ID/access_tokens") || die 3 "curl не зміг (мережа чи TLS)"
unset jwt sig

code=${resp##*$'\n'}
json=${resp%$'\n'*}
unset resp
# Розбір JSON — python3 (є на A8: ним ходить ansible), без нових залежностей.
# -I: не читати теку скрипта, PYTHON* і user site — розбір чужих даних.
# Формат токена — справа GitHub, і він його міняє: з 2026-10-02 це `ghs_APPID_JWT`,
# близько 520 знаків, із крапками й дефісами (github.blog/changelog/2026-10-02-…), а
# до того — 40 знаків. Стара межа `[A-Za-z0-9_]{20,255}` відкидала справжній токен при 201.
# Тож перевіряємо лише те, що важить нам: один рядок знаків, безпечних для заголовка
# Authorization (без пробілів і \n), і розумну довжину. Та сама межа — в orch-gh.sh.
token=$(printf '%s' "$json" | python3 -I -c '
import json, re, sys
try:
    d = json.load(sys.stdin)
except Exception:
    sys.exit(1)
t = d.get("token") if isinstance(d, dict) else None
if isinstance(t, str) and re.fullmatch(r"[A-Za-z0-9_.-]{20,4096}", t):
    print(t)
else:
    # Причина без самого токена: лише довжина і чи всі знаки дозволені.
    if isinstance(t, str):
        chars = "дозволені" if re.fullmatch(r"[A-Za-z0-9_.-]*", t) else "є недозволені"
        sys.stderr.buffer.write(f"gh-app-token: поле token: довжина {len(t)}, знаки {chars}\n".encode())
    sys.exit(1)
') || token=""

if [[ "$code" != 201 || -z "$token" ]]; then
  msg=$(printf '%s' "$json" | python3 -I -c '
import json, sys
try:
    m = json.load(sys.stdin).get("message", "")
except Exception:
    m = ""
# Лише друковані символи: \r чи ESC з чужого поля не керують терміналом журналу.
print("".join(c if c.isprintable() else " " for c in str(m)[:200]))
' 2>/dev/null) || msg=""
  die 3 "GitHub не видав токен (HTTP $code)${msg:+: $msg}"
fi
printf '%s\n' "$token"
