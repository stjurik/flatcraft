#!/usr/bin/env bash
# orch-step-gh.test.sh — оракул дверей кроку orch-step-gh.sh (S3b′, Б11).
#
# Як і orch-gh.test.sh: curl і gh-app-token.sh — заглушки, двері, orch-gh.sh і читач
# скопійовано в /tmp (шви діють лише там). Заглушка curl пише кожен виклик і відповідає
# фікстурами «МЕТОД адреса».
#
# Що доводить: state — STOP-мітка на будь-якому записі, STOP-файл без мережі й токена, один
# запис «спринт» → номер, два чи нуль → null, серцебиття — найновіше за `at` від App чи
# людини з дозволеним host, чужі автори й зіпсовані поля відкинуто; без ключа App — код 3 і
# токен не карбується; heartbeat — строгий файл (4 рядки, host/at/result/ok_at), текст
# складають двері, своє попереднє серцебиття оновлюється PATCH, перше — POST; без спринту —
# помилка без запису. Чого НЕ доводить: справжній логін App (App ще немає), що GitHub
# відповідає саме так.
#
# Мутації: ORCH_STEP_UNDER_TEST=<копія>.
set -euo pipefail
export LC_ALL=C.UTF-8

HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/orch-step-gh.sh
UNDER=${ORCH_STEP_UNDER_TEST:-$SRC}
ROOT=$(mktemp -d /tmp/orch-step-gh-test.XXXXXX)
trap 'rm -rf "$ROOT"' EXIT
fail=0
say() { [[ -n "${QUIET:-}" ]] || echo "$@"; }
ok() { say "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}
TOKEN=ghs_STUBTOKEN0123456789abcdefghijklmnop

LX=$ROOT/libexec
mkdir -p "$LX" "$ROOT/fix" "$ROOT/log" "$ROOT/app"
cp "$UNDER" "$LX/orch-step-gh.sh"
cp "$HERE/orch-gh.sh" "$HERE/orch-outbox-read.py" "$HERE/orch-labels.tsv" "$LX/"
chmod 755 "$LX/orch-step-gh.sh" "$LX/orch-gh.sh" "$LX/orch-outbox-read.py"
head -c 256 /dev/urandom >"$ROOT/app/private-key.pem" # «ключ App»: з нього двері виводять ключ підпису
cat >"$LX/gh-app-token.sh" <<EOF
#!/bin/bash
printf '%s\n' "\$1" >>"\$STUB_LOG/tokens"
printf '%s\n' "$TOKEN"
EOF
chmod 755 "$LX/gh-app-token.sh"

cat >"$ROOT/curl" <<'STUB'
#!/usr/bin/python3 -I
import json, os, sys, urllib.parse
a = sys.argv[1:]
method, url, body = "GET", a[-1], None
for i, x in enumerate(a):
    if x == "-X":
        method = a[i + 1]
    if x == "--data-binary" and a[i + 1] == "@-":
        body = sys.stdin.read()
with open(os.path.join(os.environ["STUB_LOG"], "calls.jsonl"), "a") as f:
    f.write(json.dumps({"method": method, "url": url, "body": body}, ensure_ascii=False) + "\n")
p = os.path.join(os.environ["STUB_FIX"], urllib.parse.quote(f"{method} {url}", safe=""))
if os.path.exists(p):
    with open(p, "rb") as f:
        head, _, rest = f.read().partition(b"\n")
    code, _, link = head.decode().partition(" ")
else:
    code, link, rest = "404", "", b'{"message":"Not Found"}'
sys.stdout.buffer.write(rest + b"\n@@ORCH@@" + code.encode() + b" " + link.encode())
STUB
chmod 755 "$ROOT/curl"

R=https://api.github.com/repos/stjurik/hart-inbox
fix() { # fix <МЕТОД> <адреса> <код> <тіло> [Link]
  local name
  name=$(python3 -I -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1 $2")
  printf '%s %s\n%s' "$3" "${5:-}" "$4" >"$ROOT/fix/$name"
}
run() {
  rm -f "$ROOT/log/"*
  rc=0
  env -i PATH=/usr/bin:/bin LANG=C.UTF-8 ORCH_LIBEXEC="$LX" ORCH_CURL="$ROOT/curl" \
    ORCH_APP_DIR="${APP_DIR:-$ROOT/app}" ORCH_STOP_FILE="${STOP_FILE:-$ROOT/STOP}" ORCH_NOW=2026-12-14T00:00:00Z \
    STUB_LOG="$ROOT/log" STUB_FIX="$ROOT/fix" "${EXTRA[@]}" \
    "$LX/orch-step-gh.sh" "$@" >"$ROOT/out" 2>"$ROOT/err" </dev/null || rc=$?
}
EXTRA=()
calls() { [[ -f "$ROOT/log/calls.jsonl" ]] && wc -l <"$ROOT/log/calls.jsonl" || echo 0; }
out_is() { python3 -I -c 'import json,sys; assert json.load(open(sys.argv[1]))==json.loads(sys.argv[2]), open(sys.argv[1]).read()' "$ROOT/out" "$1"; }
q() { python3 -I -c "$1" "$ROOT/log/calls.jsonl" "$ROOT/out"; }

ISSUES="$R/issues?state=open&per_page=100"
hb() { # hb <host> <at> [ok_at] — текст коментаря-серцебиття
  printf '## Серцебиття оркестратора\\n\\nhost: %s\\nat: %s\\nresult: ok\\nok_at: %s\\n' "$1" "$2" "${3:-—}"
}
sigof() { # sigof <host> <at> <result> <ok_at> — підпис, як його рахують двері (спринт ${SPRINT:-5})
  python3 -I -c '
import hashlib, hmac, json, sys
k = hashlib.sha256(b"hart-heartbeat-v1\n" + open(sys.argv[1], "rb").read()).digest()
n = int(sys.argv[2]); h, a, r, o = sys.argv[3:7]
print(hmac.new(k, json.dumps([n, h, a, r, o], ensure_ascii=False).encode(), hashlib.sha256).hexdigest())
' "$ROOT/app/private-key.pem" "${SPRINT:-5}" "$@"
}
hbapp() { # hbapp <host> <at> [ok_at] — серцебиття App з чинним підписом
  printf '## Серцебиття оркестратора\\n\\nhost: %s\\nat: %s\\nresult: ok\\nok_at: %s\\nsig: %s\\n' \
    "$1" "$2" "${3:-—}" "$(sigof "$1" "$2" ok "${3:-—}")"
}
C5="$R/issues/5/comments?per_page=100&since=2026-12-12T00:00:00Z"
APP='{"login":"hart-orchestrator[bot]"}'
YU='{"login":"stjurik"}'

# Коментар App створено першим (своє серцебиття App оновлює PATCH), людини — пізніше зі
# старшим `at`: обирати треба за `at`, а не за порядком створення.
# --- state -----------------------------------------------------------------------------
fix GET "$ISSUES" 200 '[{"number":5,"labels":[{"name":"спринт"}]},{"number":9,"labels":[{"name":"STOP"}]},{"number":10,"pull_request":{},"labels":[{"name":"спринт"}]}]'
fix GET "$C5" 200 "[{\"id\":2,\"user\":$APP,\"body\":\"$(hbapp A8 2026-12-10T12:00:00Z 2026-12-10T11:30:00Z)\"},{\"id\":1,\"user\":$YU,\"body\":\"$(hb T470 2026-12-10T10:00:00Z)\"},{\"id\":3,\"user\":{\"login\":\"stranger\"},\"body\":\"$(hb A8 2026-12-11T00:00:00Z)\"},{\"id\":4,\"user\":$APP,\"body\":\"$(hbapp MARS 2026-12-12T00:00:00Z)\"}]"
run state
((rc == 0)) && out_is '{"stop":true,"sprint":5,"heartbeat":{"at":"2026-12-10T12:00:00Z","ok_at":"2026-12-10T11:30:00Z","host":"A8"}}' &&
  ok "state: STOP на іншому записі → stop; PR з «спринт» не рахується; серцебиття — найновіше від App/людини, чужий автор і чужий host відкинуто" ||
  bad "state: rc=$rc $(cat "$ROOT/out" "$ROOT/err")"
[[ "$(cat "$ROOT/log/tokens")" == hart-inbox ]] && ok "токен — лише на hart-inbox" || bad "токен на: $(cat "$ROOT/log/tokens" 2>/dev/null)"
q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
assert all(c["method"]=="GET" for c in cs), cs
' && ok "state — лише GET" || bad "state пише"

# Людина (T470) найновіша за `at`, у неї `ok_at: —` → null; коментар без заголовка — не серцебиття.
fix GET "$C5" 200 "[{\"id\":7,\"user\":$YU,\"body\":\"просто коментар\\nhost: A8\\nat: 2026-12-13T00:00:00Z\"},{\"id\":2,\"user\":$APP,\"body\":\"$(hbapp A8 2026-12-10T12:00:00Z 2026-12-10T11:30:00Z)\"},{\"id\":1,\"user\":$YU,\"body\":\"$(hb T470 2026-12-11T08:00:00Z)\"}]"
run state
((rc == 0)) && out_is '{"stop":true,"sprint":5,"heartbeat":{"at":"2026-12-11T08:00:00Z","ok_at":null,"host":"T470"}}' &&
  ok "state: найновіше — людини (T470), ok_at «—» → null, коментар без заголовка відкинуто" ||
  bad "state людина найновіша: rc=$rc $(cat "$ROOT/out")"

# Регістр міток: на GitHub `stop` і `STOP` — одна мітка; `Спринт` — той самий спринт.
fix GET "$ISSUES" 200 '[{"number":5,"labels":[{"name":"Спринт"}]},{"number":9,"labels":[{"name":"stop"}]}]'
run state
((rc == 0)) && python3 -I -c 'import json,sys; d=json.load(open(sys.argv[1])); assert d["stop"] is True and d["sprint"]==5, d' "$ROOT/out" &&
  ok "state: мітки «stop» і «Спринт» в іншому регістрі розпізнано (STOP не fail-open)" || bad "регістр міток: rc=$rc $(cat "$ROOT/out")"

# Не серцебиття: заголовок лише як префікс, без ok_at, неіснуюча дата — відкинуто.
fix GET "$ISSUES" 200 '[{"number":5,"labels":[{"name":"спринт"}]}]'
fix GET "$C5" 200 "[{\"id\":2,\"user\":$APP,\"body\":\"$(hbapp A8 2026-12-10T12:00:00Z)\"},{\"id\":3,\"user\":$YU,\"body\":\"## Серцебиття оркестратора (архів)\\n\\nhost: T470\\nat: 2026-12-12T00:00:00Z\\nok_at: —\"},{\"id\":4,\"user\":$YU,\"body\":\"## Серцебиття оркестратора\\n\\nhost: T470\\nat: 2026-12-13T00:00:00Z\"},{\"id\":5,\"user\":$YU,\"body\":\"$(hb T470 2026-99-99T99:99:99Z)\"}]"
run state
((rc == 0)) && out_is '{"stop":false,"sprint":5,"heartbeat":{"at":"2026-12-10T12:00:00Z","ok_at":null,"host":"A8"}}' &&
  ok "state: заголовок-префікс, без ok_at, дата 2026-99-99 — не серцебиття" || bad "не серцебиття: rc=$rc $(cat "$ROOT/out")"

# Підробка через `comment` (рецензія безпеки): коментар від App із заголовком і полями, але
# без чинного підпису чи з чужим — не серцебиття; `at` з майбутнього — теж ні.
fix GET "$ISSUES" 200 '[{"number":5,"labels":[{"name":"спринт"}]}]'
FORGED_SIG=$(printf '%064d' 0)
fix GET "$C5" 200 "[{\"id\":2,\"user\":$APP,\"body\":\"$(hbapp A8 2026-12-10T12:00:00Z)\"},{\"id\":8,\"user\":$APP,\"body\":\"$(hb T470 2026-12-13T23:00:00Z)\"},{\"id\":9,\"user\":$APP,\"body\":\"$(hb A8 2026-12-13T23:30:00Z)sig: $FORGED_SIG\\n\"},{\"id\":10,\"user\":$YU,\"body\":\"$(hb T470 2999-01-01T00:00:00Z)\"},{\"id\":11,\"user\":$APP,\"body\":\"$(hbapp A8 2999-01-01T00:00:00Z)\"}]"
run state
((rc == 0)) && out_is '{"stop":false,"sprint":5,"heartbeat":{"at":"2026-12-10T12:00:00Z","ok_at":null,"host":"A8"}}' &&
  ok "state: серцебиття App без підпису чи з чужим підписом, а також з майбутнього — відкинуто (підробка через comment)" ||
  bad "підробка: rc=$rc $(cat "$ROOT/out")"
printf 'host: A8\nat: 2026-12-13T23:59:00Z\nresult: ok\nok_at: —\n' >"$ROOT/hb"
fix PATCH "$R/issues/comments/2" 200 '{"id":2}'
run heartbeat "$ROOT/hb"
((rc == 0)) && python3 -I -c '
import json,sys
w=[json.loads(l) for l in open(sys.argv[1]) if json.loads(l)["method"]!="GET"]
assert len(w)==1 and w[0]["url"].endswith("/issues/comments/2"), w
' "$ROOT/log/calls.jsonl" && ok "heartbeat: PATCH лише свого підписаного, не підробленого (id 8, 9)" || bad "PATCH підробки: rc=$rc"

# Межа «з майбутнього» — рівно 5 хв (зараз = 2026-12-14T00:00:00Z); підпис іншого спринту,
# не-ASCII `sig`, result поза форматом у людини — не серцебиття (без traceback).
fix GET "$C5" 200 "[{\"id\":2,\"user\":$APP,\"body\":\"$(hbapp A8 2026-12-10T12:00:00Z)\"},{\"id\":12,\"user\":$APP,\"body\":\"$(hbapp A8 2026-12-14T00:04:00Z)\"},{\"id\":13,\"user\":$APP,\"body\":\"$(hbapp A8 2026-12-14T00:06:00Z)\"}]"
run state
((rc == 0)) && grep -q '"at": "2026-12-14T00:04:00Z"' "$ROOT/out" && ok "state: at = зараз+4 хв прийнято, +6 хв — ні (межа 5 хв)" ||
  bad "межа 5 хв: rc=$rc $(cat "$ROOT/out")"
fix GET "$C5" 200 "[{\"id\":2,\"user\":$APP,\"body\":\"$(hbapp A8 2026-12-10T12:00:00Z)\"},{\"id\":14,\"user\":$APP,\"body\":\"$(SPRINT=6 hbapp A8 2026-12-13T00:00:00Z)\"},{\"id\":15,\"user\":$APP,\"body\":\"## Серцебиття оркестратора\\nhost: A8\\nat: 2026-12-13T01:00:00Z\\nresult: ok\\nok_at: —\\nsig: ключ\\n\"},{\"id\":16,\"user\":$YU,\"body\":\"## Серцебиття оркестратора\\nhost: T470\\nat: 2026-12-13T02:00:00Z\\nresult: OK;x\\nok_at: —\\n\"}]"
run state
((rc == 0)) && out_is '{"stop":false,"sprint":5,"heartbeat":{"at":"2026-12-10T12:00:00Z","ok_at":null,"host":"A8"}}' &&
  ! grep -q Traceback "$ROOT/err" &&
  ok "state: підпис іншого спринту, sig «ключ» (не-ASCII), result «OK;x» — відкинуто без traceback" ||
  bad "sig/спринт/result: rc=$rc $(cat "$ROOT/out" "$ROOT/err" | head -c 400)"
[[ ! -e "$LX/__pycache__" ]] && ok "у libexec не з'явилось __pycache__ (dont_write_bytecode)" || bad "__pycache__ у libexec"

# Ключ App — тека, порожній файл, FIFO → 3 (не traceback, не зависання, не відомий підпис).
for kind in dir empty fifo; do
  rm -rf "$ROOT/badkey" && mkdir -p "$ROOT/badkey"
  case $kind in
    dir) mkdir "$ROOT/badkey/private-key.pem" ;;
    empty) : >"$ROOT/badkey/private-key.pem" ;;
    fifo) mkfifo "$ROOT/badkey/private-key.pem" ;;
  esac
  rm -f "$ROOT/log/"*
  rc=0
  env -i PATH=/usr/bin:/bin LANG=C.UTF-8 ORCH_LIBEXEC="$LX" ORCH_CURL="$ROOT/curl" ORCH_APP_DIR="$ROOT/badkey" \
    ORCH_STOP_FILE="$ROOT/STOP" ORCH_NOW=2026-12-14T00:00:00Z STUB_LOG="$ROOT/log" STUB_FIX="$ROOT/fix" \
    timeout 20 "$LX/orch-step-gh.sh" state >"$ROOT/out" 2>"$ROOT/err" </dev/null || rc=$?
  ((rc == 3)) && [[ "$(calls)" == 0 ]] && ok "ключ App — $kind → 3 без запиту" || bad "ключ $kind: rc=$rc $(head -c 300 "$ROOT/err")"
done

# Збій карбування токена — 1, curl не викликано.
cp "$LX/gh-app-token.sh" "$ROOT/tok.bak"
printf '#!/bin/bash\nexit 3\n' >"$LX/gh-app-token.sh"
run state
((rc == 1)) && [[ "$(calls)" == 0 ]] && ok "state: gh-app-token.sh упав → 1, запиту немає" || bad "збій токена: rc=$rc calls=$(calls)"
cp "$ROOT/tok.bak" "$LX/gh-app-token.sh"

# Поза /tmp/ швів немає: ORCH_LIBEXEC проігноровано → orch-gh.sh шукається в справжньому libexec.
if [[ -e /usr/local/libexec/a8-orch/orch-gh.sh ]]; then
  say "· поза /tmp/ — не запускалось: тут є справжній libexec"
else
  OUTSIDE=$(mktemp -d /var/tmp/orch-step-gh-test.XXXXXX)
  cp "$LX/orch-step-gh.sh" "$OUTSIDE/"
  rm -f "$ROOT/log/"*
  rc=0
  env -i PATH=/usr/bin:/bin LANG=C.UTF-8 ORCH_LIBEXEC="$LX" ORCH_CURL="$ROOT/curl" ORCH_APP_DIR="$ROOT/app" \
    ORCH_STOP_FILE="$ROOT/STOP" STUB_LOG="$ROOT/log" STUB_FIX="$ROOT/fix" \
    "$OUTSIDE/orch-step-gh.sh" state >"$ROOT/out" 2>"$ROOT/err" </dev/null || rc=$?
  rm -rf "$OUTSIDE"
  ((rc == 1)) && [[ "$(calls)" == 0 ]] && grep -q '/usr/local/libexec/a8-orch не завантажено' "$ROOT/err" &&
    ! grep -q Traceback "$ROOT/err" && ok "поза /tmp/ шви ORCH_* ігноруються (libexec — справжній), без traceback" ||
    bad "поза /tmp/: rc=$rc $(head -c 300 "$ROOT/err")"
fi

fix GET "$ISSUES" 200 '[{"number":5,"labels":[{"name":"спринт"}]},{"number":6,"labels":[{"name":"спринт"}]}]'
run state
((rc == 0)) && out_is '{"stop":false,"sprint":null,"heartbeat":null}' &&
  ok "два записи «спринт» → sprint: null, серцебиття не читається" || bad "два спринти: rc=$rc $(cat "$ROOT/out")"
fix GET "$ISSUES" 200 '[{"number":5,"labels":null}]'
run state
((rc == 0)) && out_is '{"stop":false,"sprint":null,"heartbeat":null}' && ok "жодного «спринт» → sprint: null" || bad "нуль спринтів: rc=$rc"

: >"$ROOT/STOP"
APP_DIR=$ROOT/no-app run state
((rc == 0)) && [[ "$(calls)" == 0 && ! -e "$ROOT/log/tokens" ]] && out_is '{"stop":true,"sprint":null,"heartbeat":null}' &&
  ok "файл ~/STOP → stop без мережі й токена (навіть без ключа App)" || bad "STOP-файл: rc=$rc calls=$(calls)"
rm "$ROOT/STOP"
if [[ "$(id -u)" != 0 ]]; then
  mkdir -m 000 "$ROOT/locked"
  STOP_FILE=$ROOT/locked/STOP APP_DIR=$ROOT/no-app run state
  chmod 700 "$ROOT/locked"
  ((rc == 0)) && [[ "$(calls)" == 0 ]] && grep -q '"stop": true' "$ROOT/out" &&
    ok "STOP-файл не перевірити (EACCES) → stop, без мережі" || bad "STOP EACCES: rc=$rc $(cat "$ROOT/out" "$ROOT/err")"
else
  say "· STOP-файл з EACCES — пропущено (root не отримує EACCES)"
fi
APP_DIR=$ROOT/no-app run state
((rc == 3)) && [[ "$(calls)" == 0 && ! -e "$ROOT/log/tokens" ]] && grep -q 'немає ключа App' "$ROOT/err" &&
  ok "без ключа App → 3, токен не карбується" || bad "без ключа: rc=$rc"
run state extra
((rc == 126)) && [[ "$(calls)" == 0 ]] && ok "state з аргументом → 126" || bad "state extra: rc=$rc"
run
((rc == 126)) && ok "без дієслова → 126" || bad "без дієслова: rc=$rc"
run comment hart-inbox 1 x
((rc == 126)) && [[ "$(calls)" == 0 ]] && ok "дієслова orch-gh тут немає → 126" || bad "чуже дієслово: rc=$rc"

# Умова 2 (ADR-044 п.5): двері кроку теж не стартують із брудним середовищем.
for kv in LD_PRELOAD=/nonexistent.so PYTHONSTARTUP=/tmp/x GIT_DIR=/tmp/x BASH_ENV=/tmp/x; do
  EXTRA=("$kv")
  run state
  ((rc == 126)) && [[ "$(calls)" == 0 && ! -e "$ROOT/log/tokens" ]] && ok "state із ${kv%%=*} → 126 без запиту" ||
    bad "state ${kv%%=*}: rc=$rc"
done
EXTRA=(LD_LIBRARY_PATH= PYTHONPATH= GIT_DIR=)
run state
grep -q 'середовище з' "$ROOT/err" && bad "порожні змінні дали відмову середовища" ||
  ok "порожні LD_LIBRARY_PATH, PYTHONPATH, GIT_DIR — не відмова середовища (рецензія #377, G)"
EXTRA=()

# --- heartbeat --------------------------------------------------------------------------
fix GET "$ISSUES" 200 '[{"number":5,"labels":[{"name":"спринт"}]}]'
printf 'host: A8\nat: 2026-12-11T09:00:00Z\nresult: ok\nok_at: 2026-12-11T09:00:00Z\n' >"$ROOT/hb"
fix PATCH "$R/issues/comments/2" 200 '{"id":2}'
run heartbeat "$ROOT/hb"
SIG=$(sigof A8 2026-12-11T09:00:00Z ok 2026-12-11T09:00:00Z)
((rc == 0)) && python3 -I -c '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
w=[c for c in cs if c["method"]!="GET"]
assert len(w)==1 and w[0]["method"]=="PATCH" and w[0]["url"].endswith("/issues/comments/2"), w
want="## Серцебиття оркестратора\n\nhost: A8\nat: 2026-12-11T09:00:00Z\nresult: ok\nok_at: 2026-12-11T09:00:00Z\nsig: "+sys.argv[2]+"\n"
assert json.loads(w[0]["body"])["body"]==want, w[0]["body"]
' "$ROOT/log/calls.jsonl" "$SIG" && out_is '{"sprint":5,"comment":2,"updated":true}' &&
  ok "heartbeat: своє серцебиття App оновлено PATCH, текст складено дверима; відповідь — {sprint, comment, updated}" || bad "heartbeat PATCH: rc=$rc $(cat "$ROOT/err")"

fix GET "$C5" 200 "[{\"id\":1,\"user\":$YU,\"body\":\"$(hb T470 2026-12-10T10:00:00Z)\"}]"
fix POST "$R/issues/5/comments" 201 '{"id":77}'
printf 'host: A8\nat: 2026-12-11T09:30:00Z\nresult: failed\nok_at: —\n' >"$ROOT/hb"
run heartbeat "$ROOT/hb"
((rc == 0)) && q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
w=[c for c in cs if c["method"]!="GET"]
assert len(w)==1 and w[0]["method"]=="POST", w
assert "result: failed\nok_at: —\n" in json.loads(w[0]["body"])["body"]
' && out_is '{"sprint":5,"comment":77,"updated":false}' &&
  ok "heartbeat: свого серцебиття немає (лише людини) → POST, не PATCH чужого" || bad "heartbeat POST: rc=$rc $(cat "$ROOT/err")"

# Понад 100 коментарів у вікні: своє серцебиття — на другій сторінці, яку GitHub називає через
# номер репозиторію. Так 26.12.2026 замовк крок на A8: і state, і heartbeat виходили з 1.
NEXT="<https://api.github.com/repositories/123456/issues/5/comments?per_page=100&since=2026-12-12T00%3A00%3A00Z&page=2>; rel=\"next\""
fix GET "$C5" 200 "$(python3 -I -c 'import json; print(json.dumps([{"id": 1000 + i, "user": {"login": "stjurik"}, "body": "x"} for i in range(100)]))')" "$NEXT"
fix GET "$R/issues/5/comments?per_page=100&since=2026-12-12T00%3A00%3A00Z&page=2" 200 "[{\"id\":2,\"user\":$APP,\"body\":\"$(hbapp A8 2026-12-10T12:00:00Z)\"}]"
run state
((rc == 0)) && out_is '{"stop":false,"sprint":5,"heartbeat":{"at":"2026-12-10T12:00:00Z","ok_at":null,"host":"A8"}}' &&
  ok "state: понад 100 коментарів, Link /repositories/<id>/ → серцебиття з другої сторінки" || bad "state, друга сторінка: rc=$rc $(cat "$ROOT/err")"
run heartbeat "$ROOT/hb"
((rc == 0)) && out_is '{"sprint":5,"comment":2,"updated":true}' &&
  ok "heartbeat: своє серцебиття на другій сторінці → PATCH, не другий коментар" || bad "heartbeat, друга сторінка: rc=$rc $(cat "$ROOT/err")"

# id коментаря App — не ціле (bool) → новий POST, а не PATCH навмання.
fix GET "$C5" 200 "[{\"id\":true,\"user\":$APP,\"body\":\"$(hbapp A8 2026-12-10T12:00:00Z)\"}]"
run heartbeat "$ROOT/hb"
((rc == 0)) && q '
import json,sys
w=[json.loads(l) for l in open(sys.argv[1]) if json.loads(l)["method"]!="GET"]
assert len(w)==1 and w[0]["method"]=="POST", w
' && ok "heartbeat: id коментаря — bool → POST, не PATCH" || bad "bool id: rc=$rc $(cat "$ROOT/err")"

hb_refused() { # hb_refused <назва> <вміст файла>
  printf '%b' "$2" >"$ROOT/hb"
  run heartbeat "$ROOT/hb"
  ((rc == 126)) && [[ "$(calls)" == 0 ]] && ok "heartbeat: $1 → 126 без запиту" || bad "heartbeat $1: rc=$rc calls=$(calls)"
}
hb_refused "чужий host" 'host: MARS\nat: 2026-12-11T09:00:00Z\nresult: ok\nok_at: —\n'
hb_refused "at не ISO" 'host: A8\nat: вчора\nresult: ok\nok_at: —\n'
hb_refused "ok_at не ISO" 'host: A8\nat: 2026-12-11T09:00:00Z\nresult: ok\nok_at: now\n'
hb_refused "зайвий рядок" 'host: A8\nat: 2026-12-11T09:00:00Z\nresult: ok\nok_at: —\nnote: x\n'
hb_refused "повтор host" 'host: A8\nhost: T470\nat: 2026-12-11T09:00:00Z\nresult: ok\nok_at: —\n'
hb_refused "бракує result" 'host: A8\nat: 2026-12-11T09:00:00Z\nok_at: —\n'
hb_refused "result з пробілом" 'host: A8\nat: 2026-12-11T09:00:00Z\nresult: ok now\nok_at: —\n'
hb_refused "роздільник \\r" 'host: A8\rat: 2026-12-11T09:00:00Z\nresult: ok\nok_at: —\n'
hb_refused "роздільник \\x0c" 'host: A8\x0cat: 2026-12-11T09:00:00Z\nresult: ok\nok_at: —\n'
hb_refused "неіснуюча дата at" 'host: A8\nat: 2026-99-99T99:99:99Z\nresult: ok\nok_at: —\n'
hb_refused "неіснуюча дата ok_at" 'host: A8\nat: 2026-12-11T09:00:00Z\nresult: ok\nok_at: 2026-02-30T00:00:00Z\n'
hb_refused "result з великих літер" 'host: A8\nat: 2026-12-11T09:00:00Z\nresult: OK\nok_at: —\n'
ln -sf "$ROOT/hb" "$ROOT/hb-link"
printf 'host: A8\nat: 2026-12-11T09:00:00Z\nresult: ok\nok_at: —\n' >"$ROOT/hb"
run heartbeat "$ROOT/hb-link"
((rc == 126)) && [[ "$(calls)" == 0 ]] && ok "heartbeat: файл-симлінк → 126" || bad "симлінк: rc=$rc"
head -c 5000 /dev/zero | tr '\0' 'x' >"$ROOT/big"
run heartbeat "$ROOT/big"
((rc == 126)) && ok "heartbeat: файл > 4 КіБ → 126" || bad "великий: rc=$rc"
mkdir "$ROOT/hbdir"
run heartbeat "$ROOT/hbdir"
((rc == 126)) && [[ "$(calls)" == 0 ]] && ok "heartbeat: тека замість файла → 126" || bad "тека: rc=$rc"
printf 'host: A8\nat: \xff\n' >"$ROOT/hb-bin"
run heartbeat "$ROOT/hb-bin"
((rc == 126)) && [[ "$(calls)" == 0 ]] && ok "heartbeat: не UTF-8 → 126" || bad "не UTF-8: rc=$rc"
if [[ "$(id -u)" == 0 ]]; then
  printf 'host: A8\nat: 2026-12-11T09:00:00Z\nresult: ok\nok_at: —\n' >"$ROOT/hb-other"
  chown nobody "$ROOT/hb-other"
  run heartbeat "$ROOT/hb-other"
  ((rc == 126)) && [[ "$(calls)" == 0 ]] && ok "heartbeat: файл чужого власника → 126" || bad "чужий власник: rc=$rc"
else
  say "· heartbeat: чужий власник — пропущено (потрібен root для chown)"
fi
run heartbeat "$ROOT/nope"
((rc == 126)) && ok "heartbeat: файла немає → 126" || bad "немає файла: rc=$rc"
run heartbeat
((rc == 126)) && ok "heartbeat без файла → 126" || bad "без аргументу: rc=$rc"

fix GET "$ISSUES" 200 '[{"number":5,"labels":[{"name":"спринт"}]},{"number":6,"labels":[{"name":"спринт"}]}]'
run heartbeat "$ROOT/hb"
((rc == 1)) && q '
import json,sys
assert all(json.loads(l)["method"]=="GET" for l in open(sys.argv[1]))
' && ok "heartbeat: немає єдиного спринту → 1, нічого не записано" || bad "heartbeat без спринту: rc=$rc"
APP_DIR=$ROOT/no-app run heartbeat "$ROOT/hb"
((rc == 3)) && [[ "$(calls)" == 0 ]] && ok "heartbeat без ключа App → 3 без запиту" || bad "heartbeat без ключа: rc=$rc"

# --- мутації ---------------------------------------------------------------------------
if [[ -z "${ORCH_STEP_UNDER_TEST:-}" && "$fail" -ne 0 ]]; then
  echo "✗ мутації НЕ ганялись: базовий набір червоний."
elif [[ -z "${ORCH_STEP_UNDER_TEST:-}" ]]; then
  mutate() {
    local m=$ROOT/mutant.py
    perl -0pe "$2" "$SRC" >"$m"
    if cmp -s "$m" "$SRC"; then
      bad "мутація «$1» нічого не змінила — вираз застарів"
      return
    fi
    if QUIET=1 ORCH_STEP_UNDER_TEST="$m" bash "$0" >/dev/null 2>&1; then
      bad "мутація «$1» ВИЖИЛА"
    else
      ok "мутація «$1» убита"
    fi
  }
  mutate "перший спринт замість єдиного" 's/if len\(found\) == 1 and/if len(found) >= 1 and/'
  mutate "STOP лише на записі спринту" 's/stop = any\("stop" in labels\(i\) for i in issues\)/stop = False/'
  mutate "серцебиття від будь-кого" 's/ not in \(gh.APP_LOGIN, HUMAN_LOGIN\):/ is None:/'
  mutate "host не перевіряється при читанні" 's/    if host not in HOSTS or not iso_ok\(at\):/    if not iso_ok(at):/'
  mutate "останнє за створенням, не за at" 's/hb = max\(\(h for _, h in found\), key=lambda h: h\["at"\]\)/hb = found[-1][1]/'
  mutate "STOP-файл не дивимось" 's/    if local_stop:\n/    if False:\n/'
  mutate "ключ App не перевіряється" 's/        raise NoAppKey\(\) from None/        return b""/'
  mutate "host файла не перевіряється" 's/if fields\["host"\] not in HOSTS or not iso_ok\(fields\["at"\]\):/if not iso_ok(fields["at"]):/'
  mutate "result без формату" 's/    if not RESULT.match\(fields\["result"\]\):\n        gh.refuse\([^\n]*\n//'
  mutate "зайві рядки дозволено" 's/        if not m or m.group\(1\) in fields:\n            gh.refuse\([^\n]*\n/        if not m:\n            continue\n/'
  mutate "PATCH чужого серцебиття" 's/mine = \[c for c, _ in heartbeats\(sprint, key\) if gh.login\(c.get\("user"\)\) == gh.APP_LOGIN\]/mine = [c for c, _ in heartbeats(sprint, key)]/'
  mutate "перше серцебиття, не найновіше" 's/hb = max\(\(h for _, h in found\), key=lambda h: h\["at"\]\)/hb = found[0][1]/'
  mutate "bool як id коментаря" 's/    if type\(cid\) is int:/    if isinstance(cid, int):/'
  mutate "не-UTF-8 файл — traceback" 's/    except UnicodeDecodeError:\n        gh.refuse\("файл серцебиття не в UTF-8"\)\n/    except ValueError:\n        raise\n/'
  mutate "мітки з урахуванням регістру" 's/str\(lb.get\("name"\)\).casefold\(\)/str(lb.get("name"))/'
  mutate "заголовок як префікс" 's/    if lines\[0\].rstrip\("\\r"\) != HEADER:/    if not body.startswith(HEADER):/'
  mutate "серцебиття без ok_at" 's/    if ok_at != "—" and not iso_ok\(ok_at\):  # немає ok_at/    if ok_at is not None and ok_at != "—" and not iso_ok(ok_at):  # немає ok_at/'
  mutate "дата лише за регуляркою" 's/        datetime.datetime.strptime\(s, "%Y-%m-%dT%H:%M:%SZ"\)/        pass/'
  mutate "керівні символи у файлі" 's/    if any\(c != "\\n" and not c.isprintable\(\) for c in text\):\n        gh.refuse\([^\n]*\n/    text = text.replace("\\r", "\\n")\n/'
  mutate "підпис App не перевіряється" 's/            if "result" not in raw or not hmac.compare_digest\(\n.*?\n            \):\n                continue\n//s'
  mutate "at з майбутнього прийнято" 's/if hb is None or hb\["at"\] > limit:/if hb is None:/'
  mutate "серцебиття без sig у записі" 's/        f"sig: \{sign\(key, sprint, f\)\}\\n"\n//'
  if [[ "$(id -u)" != 0 ]]; then
    mutate "STOP-файл: EACCES = немає" 's/    except OSError:\n        local_stop = True\n/    except OSError:\n        local_stop = False\n/'
  else
    say "· мутація «STOP-файл: EACCES = немає» — лише без root (root не отримує EACCES)"
  fi
  mutate "межа майбутнього 10 хв" 's/FUTURE_SLACK = datetime.timedelta\(minutes=5\)/FUTURE_SLACK = datetime.timedelta(minutes=10)/'
  mutate "підпис без спринту" 's/        \[sprint, f\["host"\]/        [f["host"]/'
  mutate "compare_digest на рядках" 's/                got.encode\(\), sign\(key, n, raw\).encode\(\)/                got, sign(key, n, raw)/'
  mutate "result людини без формату" 's/    if "result" in fields and not RESULT.match\(fields\["result"\]\):\n        return None\n//'
  mutate "__pycache__ у libexec" 's/    sys.dont_write_bytecode = True[^\n]*\n//'
  mutate "порожній ключ App" 's/    if not data:\n        raise NoAppKey\(\)\n//'
  mutate "двері кроку без перевірки середовища" 's/        if gh.dirty_env\(\):\n            gh.refuse\([^\n]*\n//'
  mutate "файл-симлінк прийнято" 's/fd = os.open\(path, os.O_RDONLY \| os.O_NOFOLLOW \| os.O_NONBLOCK\)/fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)/'
fi

if ((fail)); then
  echo "FAIL"
  exit 1
fi
say "Усі тести пройдено."
exit 0
