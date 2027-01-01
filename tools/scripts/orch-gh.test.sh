#!/usr/bin/env bash
# orch-gh.test.sh — оракул дверей orch-gh.sh (S3b′-2, ADR-044 п.4, п.6).
#
# GitHub не потрібен: curl — заглушка, яка пише кожен виклик (метод, адреса, заголовок з
# токеном, тіло, argv, ключі середовища) і відповідає фікстурами; gh-app-token.sh —
# заглушка, що видає тестовий токен і пише, на який репозиторій. Двері й читач outbox
# скопійовано в /tmp (шви діють лише там).
#
# Що доводить: дозволені дієслова йдуть рівно тими запитами, які названо; відмови —
# 126 без жодного запиту і без карбування токена; мітки — білий список з libexec і
# вшита відмова на ai-*/STOP/спринт, мітка в DELETE закодована; пагінація до кінця
# (31+100+101), понад 1000 — помилка, чужий хост у Link — помилка без запиту туди;
# токен не в argv, не у виводі. Чого НЕ доводить: що справжній GitHub відповідає
# саме так (форми відповідей — з документації REST/GraphQL), що токен має потрібні права.
#
# Мутації: ORCH_GH_UNDER_TEST=<копія> — набір ганяє зламані копії й вимагає падіння.
set -euo pipefail
export LC_ALL=C.UTF-8

HERE=$(cd "$(dirname "$0")" && pwd)
SRC=$HERE/orch-gh.sh
UNDER=${ORCH_GH_UNDER_TEST:-$SRC}
ROOT=$(mktemp -d /tmp/orch-gh-test.XXXXXX)
trap 'rm -rf "$ROOT"' EXIT
fail=0
say() { [[ -n "${QUIET:-}" ]] || echo "$@"; }
ok() { say "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}
# Чинний формат GitHub: ghs_APPID_JWT, ~520 знаків, із «.» і «-».
TOKEN="ghs_1234567_eyJhbGciOiJ.$(printf 'Ab9-_x%.0s' {1..70}).$(printf 'Zz0_-%.0s' {1..16})"

LX=$ROOT/libexec
mkdir -p "$LX" "$ROOT/outbox" "$ROOT/fix" "$ROOT/log"
cp "$UNDER" "$LX/orch-gh.sh"
cp "$HERE/orch-outbox-read.py" "$HERE/orch-labels.tsv" "$HERE/check-leak.sh" "$LX/"
chmod 755 "$LX/orch-gh.sh" "$LX/orch-outbox-read.py" "$LX/check-leak.sh"
# «Відома адреса» для check-leak — з документаційного діапазону: інша така ж лише попередження.
echo 203.0.113.77 >"$ROOT/origin-host"
cat >"$LX/gh-app-token.sh" <<EOF
#!/bin/bash
printf '%s\n' "\$1" >>"\$STUB_LOG/tokens"
env >"\$STUB_LOG/token.env"
printf '%s\n' "$TOKEN"
EOF
chmod 755 "$LX/gh-app-token.sh"

# Заглушка curl: argv → виклик у calls.jsonl; відповідь — фікстура за «МЕТОД адреса».
cat >"$ROOT/curl" <<'STUB'
#!/usr/bin/python3 -I
import json, os, sys, urllib.parse
a = sys.argv[1:]
method, url, auth, body = "GET", a[-1], None, None
for i, x in enumerate(a):
    if x == "-X":
        method = a[i + 1]
    if x == "--header" and a[i + 1].startswith("@"):
        with open(a[i + 1][1:]) as f:
            auth = f.read().strip()
    if x == "--data-binary" and a[i + 1] == "@-":
        body = sys.stdin.read()
log = os.environ["STUB_LOG"]
# Двері мусять ходити лише https, без globbing і з форматом -w, який вони розбирають;
# інакше заглушка «ламає мережу» — і сценарій червоніє.
W = "\n@@ORCH@@%{http_code} %header{link}"
if not ("-g" in a and ["--proto", "=https"] == a[a.index("--proto"):a.index("--proto") + 2]
        and "-w" in a and a[a.index("-w") + 1] == W and "--max-time" in a
        and not {"-L", "--location", "--location-trusted"} & set(a)):
    sys.exit(2)
if "/issues/42" in url:  # запис 42 — проба stderr curl з керівними символами
    sys.stderr.write("curl: warn\r\x1b[2Jline\n")
with open(os.path.join(log, "calls.jsonl"), "a") as f:
    f.write(json.dumps({"method": method, "url": url, "auth": auth, "body": body,
                        "argv": a, "env": sorted(os.environ)}, ensure_ascii=False) + "\n")
name = urllib.parse.quote(f"{method} {url}", safe="")
p = os.path.join(os.environ["STUB_FIX"], name)
if os.path.exists(p):
    with open(p, "rb") as f:
        head, _, rest = f.read().partition(b"\n")
    code, _, link = head.decode().partition(" ")
else:
    code, link, rest = "404", "", b'{"message":"Not Found"}'
sys.stdout.buffer.write(rest + b"\n@@ORCH@@" + code.encode() + b" " + link.encode())
STUB
chmod 755 "$ROOT/curl"

API=https://api.github.com
R=$API/repos/stjurik
fix() { # fix <МЕТОД> <адреса> <код> <link> <тіло>
  local name
  name=$(python3 -I -c 'import sys,urllib.parse;print(urllib.parse.quote(sys.argv[1],safe=""))' "$1 $2")
  printf '%s %s\n%s' "$3" "$4" "$5" >"$ROOT/fix/$name"
}
EXTRA=() # додаткові змінні середовища для одного run (умова 2)
run() { # run <аргументи дверей>; stdout → out, stderr → err, код → $rc
  rm -f "$ROOT/log/"*
  rc=0
  env -i PATH=/usr/bin:/bin LANG=C.UTF-8 "${EXTRA[@]}" ORCH_LIBEXEC="$LX" ORCH_CURL="$ROOT/curl" \
    ORCH_LEAK_FILE="${LEAK_FILE:-$ROOT/origin-host}" STUB_LOG="$ROOT/log" STUB_FIX="$ROOT/fix" ORCH_OUTBOX="$ROOT/outbox" ORCH_GIT_TMP="${GIT_TMP:-$ROOT/gittmp}" \
    ${ORCH_GIT_BIN:+ORCH_GIT_BIN="$ORCH_GIT_BIN"} ${ORCH_GIT_TIMEOUT:+ORCH_GIT_TIMEOUT="$ORCH_GIT_TIMEOUT"} \
    ${ORCH_GIT_URL:+ORCH_GIT_URL="$ORCH_GIT_URL"} \
    "$LX/orch-gh.sh" "$@" >"$ROOT/out" 2>"$ROOT/err" </dev/null || rc=$?
}
calls() { [[ -f "$ROOT/log/calls.jsonl" ]] && wc -l <"$ROOT/log/calls.jsonl" || echo 0; }
q() { python3 -I -c "$1" "$ROOT/log/calls.jsonl" "$ROOT/out" "${@:2}"; } # q <python> — перевірка викликів
no_secret() { ! grep -qF "$TOKEN" "$ROOT/out" "$ROOT/err" && q '
import json,sys
for l in open(sys.argv[1]):
    c=json.loads(l)
    assert not any("'"$TOKEN"'" in x for x in c["argv"]), "токен в argv"
' 2>/dev/null; }

echoes() { # echoes <аргументи> — чи повторює stderr аргумент моделі (крім дієслова й назв репо)
  local a
  for a in "${@:2}"; do
    [[ ${#a} -lt 2 || "$a" == --* || "$a" == flatcraft || "$a" == hart-inbox ]] && continue
    grep -qF -- "$a" "$ROOT/err" && return 0
  done
  return 1
}
refused() { # refused <назва> <аргументи> — 126, жодного запиту, токен не карбовано, аргумент не повторено
  local name=$1
  shift
  run "$@"
  if ((rc == 126)) && [[ "$(calls)" == 0 && ! -e "$ROOT/log/tokens" && ! -s "$ROOT/out" ]] && ! echoes "$@"; then
    ok "$name → 126 без запиту"
  else
    bad "$name: rc=$rc викликів=$(calls) $(head -c 200 "$ROOT/err")"
  fi
}

# --- comment -------------------------------------------------------------------------
printf 'Звіт кроку.\nрядок 2 — $(id) `x` ;\n' >"$ROOT/outbox/note.md"
fix POST "$R/hart-inbox/issues/35/comments" 201 "" '{"id":77,"html_url":"https://github.com/stjurik/hart-inbox/issues/35#issuecomment-77"}'
run comment hart-inbox 35 note.md
if ((rc == 0)) && q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
assert len(cs)==1, cs
c=cs[0]
assert c["method"]=="POST" and c["url"].endswith("/repos/stjurik/hart-inbox/issues/35/comments")
assert json.loads(c["body"])=={"body":open(sys.argv[3]).read()}
assert c["auth"]=="Authorization: Bearer '"$TOKEN"'"
assert c["argv"][0]=="-q"
assert json.load(open(sys.argv[2]))["id"]==77
' "$ROOT/outbox/note.md"; then
  ok "comment: один POST, тіло = файл байт у байт, токен у заголовку з fd, -q першим"
else
  bad "comment: rc=$rc $(cat "$ROOT/err")"
fi
no_secret && ok "токен не в argv curl і не у виводі" || bad "токен просочився"
q '
import json,sys
c=json.loads(open(sys.argv[1]).readline())
extra=set(c["env"])-{"PATH","LANG","HOME","STUB_LOG","STUB_FIX","ORCH_OUTBOX","ORCH_OWNER_UID","PWD","SHLVL","_","LC_CTYPE"}
assert not extra, extra
' && ok "curl стартує з чистим середовищем" || bad "середовище curl: $(head -c 300 "$ROOT/log/calls.jsonl")"
[[ "$(cat "$ROOT/log/tokens")" == hart-inbox ]] && ok "токен карбовано на hart-inbox, не на все встановлення" ||
  bad "токен на: $(cat "$ROOT/log/tokens")"

# Серцебиття пишуть лише двері кроку: текст із заголовком серцебиття — відмова (і з пробілами,
# BOM, нульовою шириною чи іншим регістром попереду).
for hbtext in '## Серцебиття оркестратора\nhost: T470\nat: 2999-01-01T00:00:00Z\nok_at: —\n' \
  '  \n## Серцебиття оркестратора\n' '\xef\xbb\xbf## Серцебиття оркестратора\n' \
  '\xe2\x80\x8b## серцебиття оркестратора\n' '\v\f## Серцебиття оркестратора\n' \
  '\xc2\xa0\xe2\x80\xa8## Серцебиття оркестратора\n' '\x01## Серцебиття оркестратора\n' \
  '\xef\xbc\x83\xef\xbc\x83 Серцебиття оркестратора\n'; do
  printf '%b' "$hbtext" >"$ROOT/outbox/hb.md"
  refused "comment: текст серцебиття ($(printf '%b' "$hbtext" | head -c 12 | od -An -c | tr -s ' ' | head -c 30))" comment hart-inbox 35 hb.md
done
rm -f "$ROOT/outbox/hb.md"

# Публічний flatcraft: текст спершу проходить check-leak (ADR-044 п.5, умова 6).
fix POST "$R/flatcraft/issues/12/comments" 201 "" '{"id":78,"html_url":"x"}'
fix POST "$R/hart-inbox/issues/12/comments" 201 "" '{"id":79,"html_url":"x"}'
printf 'Чисто: приклад 198.51.100.5.\n' >"$ROOT/outbox/pub.md"
run comment flatcraft 12 pub.md
((rc == 0)) && [[ "$(calls)" == 1 ]] && ok "comment flatcraft: текст без адреси → один POST" ||
  bad "comment flatcraft: rc=$rc $(cat "$ROOT/err")"
# Умова 2(б2) і для check-leak: стороння змінна викликача до нього не доходить (рецензія #429, п. 2).
cp "$LX/check-leak.sh" "$ROOT/check-leak.orig"
printf '#!/bin/bash\nenv >"$STUB_LOG/leak.env"\nexec /bin/bash %q "$@"\n' "$ROOT/check-leak.orig" >"$LX/check-leak.sh"
EXTRA=(FROM_MODEL=x)
run comment flatcraft 12 pub.md
EXTRA=()
cp "$ROOT/check-leak.orig" "$LX/check-leak.sh"
if ((rc == 0)) && [[ -s "$ROOT/log/leak.env" ]] && ! grep -qE '^(FROM_MODEL|ORCH_LIBEXEC|ORCH_CURL)=' "$ROOT/log/leak.env"; then
  ok "умова 2(б2): FROM_MODEL не доходить до check-leak"
else
  bad "умова 2(б2), check-leak: rc=$rc $(grep -E '^(FROM_MODEL|ORCH_)' "$ROOT/log/leak.env" 2>/dev/null) $(head -c 200 "$ROOT/err")"
fi
LEAK_FILE=$ROOT/no-such refused "comment flatcraft: немає файла відомої адреси" comment flatcraft 12 pub.md
mv "$LX/check-leak.sh" "$ROOT/check-leak.real"
refused "comment flatcraft: check-leak немає в libexec" comment flatcraft 12 pub.md
# shellcheck disable=SC2016
printf '#!/bin/sh\npwd >"%s"\nexit 1\n' "$ROOT/leak-cwd" >"$LX/check-leak.sh"
chmod 755 "$LX/check-leak.sh"
refused "comment flatcraft: check-leak відмовив" comment flatcraft 12 pub.md
[[ "$(cat "$ROOT/leak-cwd")" == / ]] && ok "check-leak запущено з /" || bad "check-leak: тека $(cat "$ROOT/leak-cwd")"
mv "$ROOT/check-leak.real" "$LX/check-leak.sh"
printf 'сервер 203.0.113.77\n' >"$ROOT/outbox/known.md"
refused "comment flatcraft: відома адреса" comment flatcraft 12 known.md
grep -qF 203.0.113.77 "$ROOT/err" && bad "відома адреса надрукована у stderr" || ok "відома адреса у stderr не друкується"
printf 'перший рядок\nадреса %s.%s\n' 10.20 30.40 >"$ROOT/outbox/other.md"
refused "comment flatcraft: інша адреса" comment flatcraft 12 other.md
run comment hart-inbox 12 other.md
((rc == 0)) && ok "comment hart-inbox: приватний запис check-leak не проходить" || bad "hart-inbox: rc=$rc $(cat "$ROOT/err")"
rm -f "$ROOT/outbox/"{pub,known,other}.md
refused "comment: файл поза outbox (../x)" comment hart-inbox 35 ../note.md
refused "comment: абсолютний шлях поза outbox" comment hart-inbox 35 /etc/passwd
ln -s "$ROOT/outbox/note.md" "$ROOT/outbox/link.md"
refused "comment: симлінк в outbox" comment hart-inbox 35 link.md
grep -q 'orch-outbox-read: ВІДХИЛЕНО' "$ROOT/err" && ok "причина читача outbox доходить до stderr дверей" ||
  bad "stderr читача: $(cat "$ROOT/err")"
ln "$ROOT/outbox/note.md" "$ROOT/outbox/hard.md"
refused "comment: жорстке посилання" comment hart-inbox 35 hard.md
rm "$ROOT/outbox/hard.md"
: >"$ROOT/outbox/empty.md"
refused "comment: порожній файл" comment hart-inbox 35 empty.md
printf '\xff\xfe' >"$ROOT/outbox/bin.md"
refused "comment: не UTF-8" comment hart-inbox 35 bin.md
refused "comment: репозиторій поза переліком" comment other 35 note.md
refused "comment: n з ;" comment hart-inbox '35;id' note.md
refused "comment: n з \$(…)" comment hart-inbox '$(id)' note.md
# Умова 2(б2), ADR-044 п.5: стороння змінна викликача (FROM_MODEL) не доходить до жодного
# дочірнього процесу — ні до карбування токена, ні до читача outbox, ні до curl.
cp "$LX/orch-outbox-read.py" "$ROOT/reader.real"
printf '#!/bin/bash\nenv >"$STUB_LOG/reader.env"\nexec /usr/bin/python3 -I %q "$@"\n' "$ROOT/reader.real" >"$LX/orch-outbox-read.py"
EXTRA=(FROM_MODEL=x)
run comment hart-inbox 35 note.md
EXTRA=()
cp "$ROOT/reader.real" "$LX/orch-outbox-read.py"
leak=$(grep -lE '^(FROM_MODEL|ORCH_LIBEXEC|ORCH_CURL)=' "$ROOT/log/token.env" "$ROOT/log/reader.env" 2>&1 || true)
if ((rc == 0)) && [[ -s "$ROOT/log/token.env" && -s "$ROOT/log/reader.env" && -z "$leak" ]] && q '
import json,sys
c=json.loads(open(sys.argv[1]).readline())
assert not {"FROM_MODEL","ORCH_LIBEXEC","ORCH_CURL"} & set(c["env"]), c["env"]
'; then
  ok "умова 2(б2): FROM_MODEL не доходить до токена, читача outbox і curl"
else
  bad "умова 2(б2): rc=$rc, витік у: ${leak:-curl?} $(head -c 200 "$ROOT/err")"
fi
refused "comment: n — шлях" comment hart-inbox '../1' note.md
refused "comment: зайвий аргумент" comment hart-inbox 35 note.md x

# --- умова 2: чисте середовище дверей (ADR-044 п.5) ------------------------------------
# Маркер-бібліотека для умови 2: конструктор пише рядок у $MARK_FILE — доказ, що LD_PRELOAD
# справді завантажився; двері після цього мусять відмовити, нічого не зробивши.
build_marker() { # build_marker <шлях.so> — 0, якщо зібрано
  command -v cc >/dev/null || return 1
  printf '%s\n' '#include <stdio.h>' '#include <stdlib.h>' \
    '__attribute__((constructor)) static void m(void){const char*p=getenv("MARK_FILE");if(p){FILE*f=fopen(p,"a");if(f){fputs("loaded\n",f);fclose(f);}}}' |
    cc -shared -fPIC -o "$1" -x c - 2>/dev/null
}
for kv in LD_PRELOAD=/nonexistent.so LD_LIBRARY_PATH=/tmp BASH_ENV=/tmp/x ENV=/tmp/x PYTHONPATH=/tmp \
  PYTHONSTARTUP=/tmp/x GIT_DIR=/tmp/x GIT_EDITOR=true; do
  EXTRA=("$kv")
  refused "середовище з ${kv%%=*}" pr 7
done
EXTRA=(LD_LIBRARY_PATH=)
run pr 999999
((rc == 1)) && ok "порожня LD_LIBRARY_PATH — не підстава для відмови" || bad "порожня змінна: rc=$rc $(cat "$ROOT/err")"
if build_marker "$ROOT/marker.so"; then
  EXTRA=(LD_PRELOAD="$ROOT/marker.so" MARK_FILE="$ROOT/marker.log")
  refused "LD_PRELOAD з маркер-бібліотекою" pr 7
  [[ -s "$ROOT/marker.log" ]] && ok "маркер-бібліотека справді завантажилась — двері після неї нічого не зробили" ||
    bad "маркер-бібліотека не завантажилась — сценарій нічого не довів"
else
  say "· LD_PRELOAD з маркер-бібліотекою — пропущено (немає cc)"
fi
EXTRA=()

# --- дієслова поза переліком ---------------------------------------------------------
refused "без дієслова"
refused "невідоме дієслово" api repos/stjurik/flatcraft
refused "merge (немає такого дієслова)" merge 1

# --- label ---------------------------------------------------------------------------
fix POST "$R/hart-inbox/issues/40/labels" 200 "" '[]'
run label hart-inbox 40 +в-роботі +чекає-yurii
((rc == 0)) && q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
assert len(cs)==1 and cs[0]["method"]=="POST", cs
assert json.loads(cs[0]["body"])=={"labels":["в-роботі","чекає-yurii"]}
' && ok "label +в-роботі +чекає-yurii → один POST з обома" || bad "label add: rc=$rc $(cat "$ROOT/err")"
enc='%D0%BA%D0%BE%D1%88%D0%B8%D0%BA%3A%D0%BF%D1%83%D0%BB%D1%8C%D1%82'
fix DELETE "$R/flatcraft/issues/12/labels/$enc" 200 "" '[]'
run label flatcraft 12 -кошик:пульт
((rc == 0)) && q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
assert [c["method"] for c in cs]==["DELETE"], cs
assert cs[0]["url"]=="'"$R/flatcraft/issues/12/labels/$enc"'", cs[0]["url"]
' && ok "label -кошик:пульт → DELETE з закодованою назвою (і «:»)" || bad "label rm: rc=$rc $(cat "$ROOT/err")"
refused "label +ai-approved" label flatcraft 12 +ai-approved
refused "label -AI-fix (регістр)" label flatcraft 12 -AI-fix
refused "label -STOP" label hart-inbox 40 -STOP
refused "label +спринт" label hart-inbox 40 +спринт
refused "label -спринт" label hart-inbox 40 -спринт
refused "label поза списком" label hart-inbox 40 +bug
refused "label -клас-A (ставить і знімає лише людина)" label hart-inbox 40 -клас-A
refused "label кошик: на hart-inbox (список — по репозиторію)" label hart-inbox 40 +кошик:пульт
refused "label -кошик:../../git/refs/heads/main" label flatcraft 12 -кошик:../../git/refs/heads/main
refused "label -кошик:%2e%2e" label flatcraft 12 -кошик:%2e%2e
refused "label з /" label flatcraft 12 +кошик/пульт
refused "label без знака" label flatcraft 12 кошик:пульт
refused "label з чужим знаком (xв-роботі ≠ -в-роботі)" label hart-inbox 40 xв-роботі
fix DELETE "$R/hart-inbox/issues/40/labels/%D0%BD%D0%BE%D0%B2%D0%B5" 200 "" '[]'
run label hart-inbox 40 +в-роботі -нове
((rc == 0)) && q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
assert [c["method"] for c in cs]==["POST","DELETE"], cs
assert json.loads(cs[0]["body"])=={"labels":["в-роботі"]}
' && ok "label +в-роботі -нове → POST і DELETE" || bad "змішане label: rc=$rc $(cat "$ROOT/err")"
mv "$LX/orch-labels.tsv" "$ROOT/labels.bak"
refused "списку міток у libexec немає" label hart-inbox 40 +в-роботі
: >"$LX/orch-labels.tsv"
refused "список міток порожній" label hart-inbox 40 +в-роботі
printf 'hart-inbox\t\xff\xfe\n' >"$LX/orch-labels.tsv"
run label hart-inbox 40 +в-роботі
((rc == 126)) && [[ "$(calls)" == 0 ]] && ! grep -q Traceback "$ROOT/err" &&
  ok "список міток не в UTF-8 → 126, без traceback" || bad "не-UTF-8 список: rc=$rc $(head -c 300 "$ROOT/err")"
mv "$ROOT/labels.bak" "$LX/orch-labels.tsv"
refused "label: одна погана серед добрих — нічого не йде" label hart-inbox 40 +в-роботі +ai-approved
printf 'hart-inbox\tai-approved\nhart-inbox\tспринт\nhart-inbox\tSTOP\n' >>"$LX/orch-labels.tsv"
refused "STOP у списку libexec — однаково відмова" label hart-inbox 40 -STOP
refused "ai-approved у списку libexec — однаково відмова (вшито)" label hart-inbox 40 +ai-approved
refused "спринт у списку libexec — однаково відмова" label hart-inbox 40 +спринт
cp "$HERE/orch-labels.tsv" "$LX/orch-labels.tsv"
mkdir -p "$ROOT/clone/tools/scripts"
printf 'hart-inbox\tзайва\n' >"$ROOT/clone/tools/scripts/orch-labels.tsv"
(cd "$ROOT/clone" && run label hart-inbox 40 +зайва)
((rc == 126)) && [[ "$(calls)" == 0 ]] && ok "список з клону (cwd) не читається — лише libexec" || bad "список з клону: rc=$rc"

# --- ready / draft / update-branch ---------------------------------------------------
HEAD_SHA=$(printf 'b%.0s' {1..40})
fix GET "$R/flatcraft/pulls/7" 200 "" '{"number":7,"draft":true,"node_id":"PR_node7","head":{"sha":"'"$HEAD_SHA"'"},"state":"open","merged":false,"user":{"login":"stjurik"},"base":{"ref":"main"}}'
fix POST "$API/graphql" 200 "" '{"data":{"x":{"pullRequest":{"number":7,"isDraft":false}}}}'
run ready 7
((rc == 0)) && q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
assert [(c["method"],c["url"].rsplit("/",1)[-1]) for c in cs]==[("GET","7"),("POST","graphql")], cs
b=json.loads(cs[1]["body"])
assert b["variables"]=={"id":"PR_node7"}
assert b["query"].startswith("mutation($id:ID!){markPullRequestReadyForReview(input:{pullRequestId:$id})")
' && ok "ready 7 (чернетка) → GET + фіксована мутація markPullRequestReadyForReview" || bad "ready: rc=$rc $(cat "$ROOT/err")"
run draft 7
((rc == 0)) && [[ "$(calls)" == 1 ]] && grep -q '"changed": false' "$ROOT/out" &&
  ok "draft 7 (уже чернетка) → лише GET, мутації немає" || bad "draft noop: rc=$rc calls=$(calls)"
fix GET "$R/flatcraft/pulls/8" 200 "" '{"number":8,"draft":false,"node_id":"PR_node8","head":{"sha":"'"$HEAD_SHA"'"}}'
fix POST "$API/graphql" 200 "" '{"data":{"x":{"pullRequest":{"number":8,"isDraft":true}}}}'
run draft 8
((rc == 0)) && q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
assert "convertPullRequestToDraft" in json.loads(cs[1]["body"])["query"]
' && ok "draft 8 → convertPullRequestToDraft" || bad "draft: rc=$rc"
fix PUT "$R/flatcraft/pulls/7/update-branch" 202 "" '{"message":"Updating pull request branch."}'
run update-branch 7
((rc == 0)) && q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
puts=[c for c in cs if c["method"]=="PUT"]
assert len(puts)==1 and len(cs)==2, cs
assert json.loads(puts[0]["body"])=={"expected_head_sha":"'"$HEAD_SHA"'"}
' && ok "update-branch 7 → рівно один PUT з expected_head_sha = голова" || bad "update-branch: rc=$rc $(cat "$ROOT/err")"
refused "ready з репозиторієм" ready flatcraft 7
fix GET "$R/flatcraft/pulls/9" 200 "" '{"number":9,"draft":false,"node_id":"PR_node9","head":{"sha":"'"$HEAD_SHA"'"}}'
fix PUT "$R/flatcraft/pulls/9/update-branch" 422 "" '{"message":"expected head sha didn\u0027t match\r\u001b[2J"}'
run update-branch 9
((rc == 1)) && grep -q 'HTTP 422' "$ROOT/err" && ! grep -q $'\r' "$ROOT/err" && ! grep -q $'\e' "$ROOT/err" &&
  ok "update-branch: 422 → 1, message без керівних символів" || bad "422: rc=$rc $(od -c "$ROOT/err" | head -3)"
fix GET "$R/flatcraft/pulls/10" 200 "" '{"number":10,"draft":true,"node_id":"PR_node10","head":"not-a-dict","base":[]}'
run ready 10
fix POST "$API/graphql" 200 "" '{"errors":[{"message":"Resource not accessible by integration"}]}'
run ready 10
((rc == 1)) && grep -q 'GraphQL повернув помилку' "$ROOT/err" && ok "GraphQL з errors → 1" || bad "GraphQL errors: rc=$rc $(cat "$ROOT/err")"
fix POST "$API/graphql" 200 "" '{"data":{"x":{"pullRequest":{"number":7,"isDraft":false}}}}'
run update-branch 10
((rc == 1)) && grep -q 'ПОМИЛКА' "$ROOT/err" && ! grep -q Traceback "$ROOT/err" &&
  ok "head — не об'єкт → 1 (ApiError), без traceback" || bad "head не об'єкт: rc=$rc $(head -c 300 "$ROOT/err")"
run pr 10
((rc == 1)) && ! grep -q Traceback "$ROOT/err" && ok "pr з head/base не-об'єктами → 1, без traceback" || bad "pr не-об'єкти: rc=$rc"
refused "update-branch 0" update-branch 0
refused "update-branch 07" update-branch 07

# --- читання: issue з пагінацією 31+100+101 ------------------------------------------
gen() { python3 -I -c 'import json,sys;a,b=int(sys.argv[1]),int(sys.argv[2]);print(json.dumps([{"user":{"login":"u"},"created_at":"t","body":"c%d"%i} for i in range(a,b)]))' "$@"; }
fix GET "$R/hart-inbox/issues/35" 200 "" '{"number":35,"title":"T","state":"open","user":{"login":"stjurik"},"labels":[{"name":"справа"}],"body":"тіло"}'
P=$R/hart-inbox/issues/35/comments
fix GET "$P?per_page=100" 200 "<$P?per_page=100&page=2>; rel=\"next\", <$P?per_page=100&page=3>; rel=\"last\"" "$(gen 0 31)"
fix GET "$P?per_page=100&page=2" 200 "<$P?per_page=100&page=3>; rel=\"next\"" "$(gen 31 131)"
fix GET "$P?per_page=100&page=3" 200 "<$P?per_page=100&page=1>; rel=\"first\"" "$(gen 131 232)"
run issue hart-inbox 35
((rc == 0)) && q '
import json,sys
d=json.load(open(sys.argv[2]))
assert [c["body"] for c in d["comments"]]==["c%d"%i for i in range(232)], len(d["comments"])
assert d["author"]=="stjurik" and d["labels"]==["справа"] and d["body"]=="тіло"
' && ok "issue: три сторінки (31+100+101) — усі 232 коментарі, по порядку" || bad "пагінація: rc=$rc $(cat "$ROOT/err")"
fix GET "$P?per_page=100&since=2026-12-01T00:00:00Z" 200 "" "$(gen 0 2)"
run issue hart-inbox 35 --since 2026-12-01T00:00:00Z
((rc == 0)) && q '
import json,sys
assert json.loads(open(sys.argv[1]).readlines()[-1])["url"].endswith("since=2026-12-01T00:00:00Z")
' && ok "issue --since → since у запиті коментарів" || bad "since: rc=$rc"
refused "issue --since не ISO" issue hart-inbox 35 --since yesterday
refused "issue --since з &" issue hart-inbox 35 --since '2026-12-01T00:00:00Z&per_page=1'
refused "issue з невідомим ключем" issue hart-inbox 35 --until 2026-12-01T00:00:00Z

# Понад 1000 — помилка, не обрізання.
Q=$R/hart-inbox/issues/36/comments
fix GET "$R/hart-inbox/issues/36" 200 "" '{"number":36}'
for i in $(seq 1 11); do
  url="$Q?per_page=100"
  ((i > 1)) && url="$Q?per_page=100&page=$i"
  fix GET "$url" 200 "<$Q?per_page=100&page=$((i + 1))>; rel=\"next\"" "$(gen 0 100)"
done
run issue hart-inbox 36
((rc == 1)) && [[ ! -s "$ROOT/out" ]] && grep -q 'понад 1000' "$ROOT/err" &&
  ok "1001+ коментарів → помилка (1), вивід порожній" || bad "межа 1000: rc=$rc $(cat "$ROOT/err")"

# Link на чужий хост — помилка, туди запиту немає.
E=$R/hart-inbox/issues/37/comments
fix GET "$R/hart-inbox/issues/37" 200 "" '{"number":37}'
fix GET "$E?per_page=100" 200 '<https://evil.example/repos/stjurik/x?page=2>; rel="next"' "$(gen 0 1)"
run issue hart-inbox 37
((rc == 1)) && ! grep -q evil "$ROOT/log/calls.jsonl" &&
  ok "Link на чужий хост → помилка, токен туди не піде" || bad "чужий хост: rc=$rc"
fix GET "$E?per_page=100" 200 "<$API/repos/other/x/issues?page=2>; rel=\"next\"" "$(gen 0 1)"
run issue hart-inbox 37
((rc == 1)) && [[ "$(calls)" == 2 ]] && ok "Link на чужий репозиторій → помилка" || bad "чужий репо: rc=$rc calls=$(calls)"

# Порожня сторінка з rel="next" на саму себе — помилка, а не вічний цикл.
Z=$R/hart-inbox/issues/38/comments
fix GET "$R/hart-inbox/issues/38" 200 "" '{"number":38}'
fix GET "$Z?per_page=100" 200 "<$Z?per_page=100>; rel=\"next\"" '[]'
rc=0
env -i PATH=/usr/bin:/bin LANG=C.UTF-8 ORCH_LIBEXEC="$LX" ORCH_CURL="$ROOT/curl" STUB_LOG="$ROOT/log" \
  STUB_FIX="$ROOT/fix" ORCH_OUTBOX="$ROOT/outbox" timeout 20 "$LX/orch-gh.sh" issue hart-inbox 38 \
  >"$ROOT/out" 2>"$ROOT/err" </dev/null || rc=$?
((rc == 1)) && grep -q 'зациклилась' "$ROOT/err" && ok "Link на ту саму сторінку → 1, не вічний цикл" ||
  bad "цикл пагінації: rc=$rc (124 — завис)"
# Понад 11 сторінок навіть з порожніми — помилка.
Y=$R/hart-inbox/issues/39/comments
fix GET "$R/hart-inbox/issues/39" 200 "" '{"number":39}'
for i in $(seq 1 13); do
  url="$Y?per_page=100"
  ((i > 1)) && url="$Y?per_page=100&page=$i"
  fix GET "$url" 200 "<$Y?per_page=100&page=$((i + 1))>; rel=\"next\"" '[]'
done
run issue hart-inbox 39
((rc == 1)) && [[ "$(calls)" == 12 ]] && ok "понад 11 сторінок → 1 (12-й запит — issue, далі не йде)" ||
  bad "межа сторінок: rc=$rc calls=$(calls)"
# Link на інший репозиторій stjurik — токен на hart-inbox туди не піде.
fix GET "$E?per_page=100" 200 "<$R/flatcraft/issues/1/comments?page=2>; rel=\"next\"" "$(gen 0 1)"
run issue hart-inbox 37
((rc == 1)) && [[ "$(calls)" == 2 ]] && ok "Link на інший репозиторій stjurik → 1" || bad "інший репо stjurik: rc=$rc calls=$(calls)"

# Link з `..` чи закодованим `%2e%2e` — вихід за межі репозиторію; next у незнайомій формі.
for bad_link in "<$R/hart-inbox/issues/37/comments/../../../../flatcraft/pulls?page=2>; rel=\"next\"" \
  "<$R/hart-inbox/%2e%2e/flatcraft/pulls?page=2>; rel=\"next\"" \
  "<$R/hart-inbox/issues/37//comments?page=2>; rel=\"next\"" \
  "<$R/hart-inbox/issues%2f37/comments?page=2>; rel=\"next\"" \
  "<$R/hart-inbox/issues/37%5ccomments?page=2>; rel=\"next\"" \
  "<$R/hart-inbox/%252e%252e/flatcraft/pulls?page=2>; rel=\"next\"" \
  "<$API/repos/stjurik/HART-INBOX/issues/37/comments?page=2>; rel=\"next\"" \
  "<$R/hart-inbox/issues/37/comments?page=2#frag>; rel=\"next\"" \
  "<$R/hart-inbox/issues/37/comments?page=2#>; rel=\"next\"" \
  "<$R/hart-inbox/issues/37/comments?page=2>; rel=next"; do
  fix GET "$E?per_page=100" 200 "$bad_link" "$(gen 0 1)"
  run issue hart-inbox 37
  ((rc == 1)) && [[ "$(calls)" == 2 ]] && ok "Link «${bad_link:${#R}:40}…» → 1, далі не йде" ||
    bad "Link $bad_link: rc=$rc calls=$(calls)"
done

# Справжній курсор GitHub у запиті (`after=…%3D`) — не відмова: обмежено лише шлях.
fix GET "$E?per_page=100" 200 "<$E?per_page=100&after=Y3Vyc29yOnYy%3D&page=2>; rel=\"next\"" "$(gen 0 1)"
fix GET "$E?per_page=100&after=Y3Vyc29yOnYy%3D&page=2" 200 "" "$(gen 1 2)"
run issue hart-inbox 37
((rc == 0)) && [[ "$(calls)" == 3 ]] && ok "Link з курсором %3D у запиті → друга сторінка прочитана" ||
  bad "курсор у запиті: rc=$rc calls=$(calls) $(cat "$ROOT/err")"

# GitHub називає наступну сторінку через номер репозиторію: читаємо її своїм шляхом. Саме на
# цьому крок A8 падав 26.12.2026, щойно коментарів спринту за вікно стало понад 100.
BYID=$API/repositories/123456
fix GET "$E?per_page=100" 200 "<$BYID/issues/37/comments?per_page=100&page=2>; rel=\"next\", <$BYID/issues/37/comments?per_page=100&page=2>; rel=\"last\"" "$(gen 0 100)"
fix GET "$E?per_page=100&page=2" 200 "" "$(gen 100 3)"
run issue hart-inbox 37
((rc == 0)) && [[ "$(calls)" == 3 ]] && ! grep -q '/repositories/' "$ROOT/log/calls.jsonl" && q '
import json,sys
assert json.loads(open(sys.argv[1]).readlines()[-1])["url"].endswith("/repos/stjurik/hart-inbox/issues/37/comments?per_page=100&page=2")
' && ok "Link /repositories/<id>/… → друга сторінка прочитана своїм шляхом" ||
  bad "Link /repositories/: rc=$rc calls=$(calls) $(cat "$ROOT/err")"
for bad_link in "$BYID/issues/38/comments?page=2" "$BYID/x/issues/37/comments?page=2" "$BYID/issues/37/comments" \
  "$API/repositories/abc/issues/37/comments?page=2" "$R/hart-inbox/issues/38/comments?page=2" \
  "$BYID/issues/37/comments?page=2 x" "$API.evil.example/repositories/1/issues/37/comments?page=2"; do
  fix GET "$E?per_page=100" 200 "<$bad_link>; rel=\"next\"" "$(gen 0 1)"
  run issue hart-inbox 37
  ((rc == 1)) && [[ "$(calls)" == 2 ]] && ok "Link «${bad_link#https://}» → 1, далі не йде" ||
    bad "Link $bad_link: rc=$rc calls=$(calls)"
done

# Відповіді не тієї форми — помилка 1 без traceback, а не «успіх» з порожніми полями.
fix GET "$R/hart-inbox/issues/41" 200 "" '["not","an","object"]'
fix GET "$R/hart-inbox/issues/41/comments?per_page=100" 200 "" '[]'
run issue hart-inbox 41
((rc == 1)) && [[ ! -s "$ROOT/out" ]] && ! grep -q Traceback "$ROOT/err" &&
  ok "issue: 200 з не-об'єктом → 1" || bad "issue не-об'єкт: rc=$rc $(head -c 200 "$ROOT/out")"
fix POST "$API/graphql" 200 "" '{"data":null}'
run ready 7
((rc == 1)) && grep -q 'не підтвердив' "$ROOT/err" && ok "ready: GraphQL 200 без нового стану → 1, не «changed»" ||
  bad "ready data null: rc=$rc $(cat "$ROOT/out" "$ROOT/err")"
fix POST "$API/graphql" 200 "" '{"data":{"x":{"pullRequest":{"number":7,"isDraft":true}}}}'
run ready 7
((rc == 1)) && ok "ready: GitHub лишив чернетку → 1" || bad "ready isDraft true: rc=$rc"
fix POST "$API/graphql" 200 "" '{"data":{"x":{"pullRequest":{"number":7,"isDraft":false}}}}'

# Збій карбування токена — 1, curl не викликано.
cp "$LX/gh-app-token.sh" "$ROOT/tok.bak"
printf '#!/bin/bash\nexit 3\n' >"$LX/gh-app-token.sh"
run inbox-list
((rc == 1)) && [[ "$(calls)" == 0 ]] && grep -q 'токен App не викарбувано' "$ROOT/err" &&
  ok "gh-app-token.sh упав → 1, curl не викликано" || bad "збій токена: rc=$rc calls=$(calls)"
# Код 0, але вивід — не токен: другий шар дверей, на випадок зміни скрипта токена (рецензія #434).
tok_out() { # tok_out <назва> <вивід скрипта токена> <очікувано: 0 чи 1>
  printf '#!/bin/bash\nprintf "%%b\\n" %q\n' "$2" >"$LX/gh-app-token.sh"
  run inbox-list
  if [[ "$3" == 0 ]]; then
    ! grep -q 'токен App не викарбувано' "$ROOT/err" && [[ "$(calls)" != 0 ]] && ok "$1 → приймається" ||
      bad "$1: rc=$rc calls=$(calls) $(head -c 200 "$ROOT/err")"
  else
    ((rc == 1)) && [[ "$(calls)" == 0 ]] && grep -q 'токен App не викарбувано' "$ROOT/err" &&
      ! grep -q MARKTOKEN "$ROOT/out" "$ROOT/err" && ok "$1 → 1, curl не викликано" ||
      bad "$1: rc=$rc calls=$(calls) $(head -c 200 "$ROOT/err")"
  fi
}
tok_out "токен з пробілом" 'ghs_MARKTOKENabcdefghijk lm' 1
tok_out "токен з \\n усередині" 'ghs_MARKTOKENabcdefghijk\nX-Evil: 1' 1
tok_out "токен 19 знаків" "MARKTOKEN$(printf 'a%.0s' {1..10})" 1
tok_out "токен 20 знаків" "MARKTOKEN$(printf 'a%.0s' {1..11})" 0
tok_out "токен 4096 знаків" "MARKTOKEN$(printf 'a%.0s' {1..4087})" 0
tok_out "токен 4097 знаків" "MARKTOKEN$(printf 'a%.0s' {1..4088})" 1
cp "$ROOT/tok.bak" "$LX/gh-app-token.sh"

# Поза /tmp/ швів немає: ORCH_CURL і ORCH_LIBEXEC ігноруються.
OUTSIDE=$(mktemp -d /var/tmp/orch-gh-test.XXXXXX)
cp "$LX/orch-gh.sh" "$OUTSIDE/orch-gh.sh"
rm -f "$ROOT/log/"*
rc=0
env -i PATH=/usr/bin:/bin LANG=C.UTF-8 ORCH_LIBEXEC="$LX" ORCH_CURL="$ROOT/curl" STUB_LOG="$ROOT/log" \
  STUB_FIX="$ROOT/fix" "$OUTSIDE/orch-gh.sh" inbox-list >"$ROOT/out" 2>"$ROOT/err" </dev/null || rc=$?
rm -rf "$OUTSIDE"
if [[ -x /usr/local/libexec/a8-orch/gh-app-token.sh ]]; then
  say "· поза /tmp/ — пропущено: тут є справжній libexec"
elif ((rc == 1)) && [[ "$(calls)" == 0 && ! -e "$ROOT/log/tokens" ]]; then
  ok "поза /tmp/ шви ORCH_* ігноруються (заглушки не викликано)"
else
  bad "поза /tmp/: rc=$rc calls=$(calls)"
fi

# Читач outbox чи curl не запустились — 126 / 1 без traceback.
mv "$LX/orch-outbox-read.py" "$ROOT/reader.bak"
refused "читача outbox немає" comment hart-inbox 35 note.md
mv "$ROOT/reader.bak" "$LX/orch-outbox-read.py"
rm -f "$ROOT/log/"*
rc=0
env -i PATH=/usr/bin:/bin LANG=C.UTF-8 ORCH_LIBEXEC="$LX" ORCH_CURL="$ROOT/no-curl" STUB_LOG="$ROOT/log" \
  "$LX/orch-gh.sh" inbox-list >"$ROOT/out" 2>"$ROOT/err" </dev/null || rc=$?
((rc == 1)) && grep -q 'curl не запустився' "$ROOT/err" && ! grep -q Traceback "$ROOT/err" &&
  ok "curl не запустився → 1 без traceback" || bad "без curl: rc=$rc $(head -c 300 "$ROOT/err")"

# stderr curl доходить до моделі лише друкованими символами.
fix GET "$R/hart-inbox/issues/42" 200 "" '{"number":42}'
fix GET "$R/hart-inbox/issues/42/comments?per_page=100" 200 "" '[]'
run issue hart-inbox 42
((rc == 0)) && grep -q 'curl: warn' "$ROOT/err" && ! grep -q $'\r' "$ROOT/err" && ! grep -q $'\e' "$ROOT/err" &&
  ok "stderr curl — лише друковані символи" || bad "stderr curl: rc=$rc $(od -c "$ROOT/err" | head -3)"

# --- inbox-list і pr -----------------------------------------------------------------
L=$R/hart-inbox/issues
fix GET "$L?state=open&per_page=100" 200 "" '[{"number":1,"title":"a","labels":[{"name":"спринт"}],"updated_at":"t1"},{"number":2,"title":"pr","pull_request":{},"labels":[]},{"number":3,"title":"b","labels":null,"updated_at":"t3"}]'
run inbox-list
((rc == 0)) && q '
import json,sys
assert json.load(open(sys.argv[2]))==[{"number":1,"title":"a","labels":["спринт"],"updated_at":"t1"},{"number":3,"title":"b","labels":[],"updated_at":"t3"}]
' && ok "inbox-list: відкриті записи без PR, поля номер/заголовок/мітки/час" || bad "inbox-list: rc=$rc $(cat "$ROOT/out")"
refused "inbox-list з аргументом" inbox-list flatcraft
C=$R/flatcraft/commits/$HEAD_SHA
fix GET "$C/statuses?per_page=100" 200 "" '[{"context":"review","state":"success","creator":{"login":"hart-orchestrator[bot]"}}]'
fix GET "$C/check-runs?per_page=100" 200 "" '{"total_count":1,"check_runs":[{"name":"ci","status":"completed","conclusion":"success","app":{"slug":"github-actions"}}]}'
fix GET "$R/flatcraft/pulls/7/reviews?per_page=100" 200 "" '[{"user":{"login":"x"},"state":"COMMENTED","commit_id":"c","submitted_at":"t"}]'
run pr 7
((rc == 0)) && q '
import json,sys
d=json.load(open(sys.argv[2]))
assert d["head"]=="'"$HEAD_SHA"'" and d["draft"] is True and d["author"]=="stjurik" and d["base"]=="main"
assert d["statuses"]==[{"context":"review","state":"success","creator":"hart-orchestrator[bot]"}]
assert d["checks"][0]["conclusion"]=="success" and d["checks"][0]["app"]=="github-actions"
assert d["reviews"][0]["state"]=="COMMENTED"
' && ok "pr 7: голова, чернетка, автор, база, статуси, перевірки, рецензії" || bad "pr: rc=$rc $(cat "$ROOT/err")"
refused "pr з sha замість n" pr "$HEAD_SHA"

# --- pr-list -------------------------------------------------------------------------
fix GET "$R/flatcraft/pulls?state=open&per_page=100" 200 "" '[{"number":7,"title":"т","head":{"sha":"'"$HEAD_SHA"'","ref":"claude/x"},"base":{"ref":"main"},"draft":true,"user":{"login":"stjurik"},"labels":[{"name":"кошик:пульт"}],"updated_at":"t7","body":"зайве"},null]'
run pr-list
((rc == 0)) && q '
import json,sys
assert json.load(open(sys.argv[2]))==[{"number":7,"title":"т","head":"'"$HEAD_SHA"'","branch":"claude/x","base":"main","draft":True,"author":"stjurik","labels":["кошик:пульт"],"updated_at":"t7"}]
' && [[ "$(calls)" == 1 ]] && ok "pr-list: відкриті PR одним запитом, лише названі поля" || bad "pr-list: rc=$rc $(cat "$ROOT/out" "$ROOT/err")"
refused "pr-list з аргументом" pr-list hart-inbox

# --- inbox-new, inbox-close ----------------------------------------------------------
INEW=$R/hart-inbox/issues
printf '# [руки yurii] Змерджити $(id) `x`\n\nТіло; рядок.\n' >"$ROOT/outbox/new.md"
fix POST "$INEW" 201 "" '{"number":90,"html_url":"https://github.com/stjurik/hart-inbox/issues/90"}'
run inbox-new new.md чекає-yurii справа чекає-yurii
((rc == 0)) && q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
assert [c["method"] for c in cs]==["GET","POST"], cs
assert cs[1]["url"].endswith("/repos/stjurik/hart-inbox/issues")
assert json.loads(cs[1]["body"])=={"title":"[руки yurii] Змерджити $(id) `x`","body":"Тіло; рядок.\n","labels":["чекає-yurii","справа"]}
assert json.load(open(sys.argv[2]))["number"]==90
' && no_secret && ok "inbox-new: заголовок з першого рядка, тіло й мітки — дослівно" || bad "inbox-new: rc=$rc $(cat "$ROOT/err")"
printf '#   A  \nтіло\n' >"$ROOT/outbox/dup.md" # «a» уже відкрито (фікстура inbox-list)
run inbox-new dup.md справа
((rc == 4)) && [[ "$(calls)" == 1 ]] && ok "inbox-new: такий заголовок уже відкрито → 4 без POST" || bad "inbox-new дубль: rc=$rc calls=$(calls)"
refused "inbox-new без мітки" inbox-new new.md
for lb in спринт STOP ai-approved; do # повідомлення саме про вшиту заборону, а не про список
  run inbox-new new.md справа "$lb"
  ((rc == 126)) && [[ "$(calls)" == 0 && ! -e "$ROOT/log/tokens" ]] && grep -q 'двері не чіпають' "$ROOT/err" &&
    ok "inbox-new з міткою $lb → 126, вшита заборона" || bad "inbox-new з міткою $lb: rc=$rc $(cat "$ROOT/err")"
done
refused "inbox-new з міткою поза списком" inbox-new new.md клас-A
refused "inbox-new з міткою чужого репозиторію" inbox-new new.md кошик:пульт
printf '# pr\nтіло\n' >"$ROOT/outbox/like-pr.md" # «pr» у фікстурі inbox-list — назва PR, не запису
run inbox-new like-pr.md справа
((rc == 0)) && ok "inbox-new: така сама назва в PR — не дубль" || bad "inbox-new like-pr: rc=$rc $(cat "$ROOT/err")"
refused "inbox-new з файлом поза outbox" inbox-new ../new.md справа
# process-issue: публічна задача «правило трьох», лише з фіксованим початком назви
PI=$R/flatcraft/issues
printf '# Змінити процес (правило трьох): дрейф теки\n\n## Випадки\nрядок\n' >"$ROOT/outbox/pi.md"
PT='"title":"Змінити процес (правило трьох): дрейф теки"'
fix GET "$PI?state=open&per_page=100" 200 "" '[{"number":3,'"$PT"',"user":{"login":"stranger"},"html_url":"u3"},{"number":4,'"$PT"',"user":{"login":"hart-orchestrator[bot]"},"pull_request":{},"html_url":"u4"}]'
fix POST "$PI" 201 "" '{"number":91,"html_url":"https://github.com/stjurik/flatcraft/issues/91"}'
run process-issue pi.md
((rc == 0)) && q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
assert [c["method"] for c in cs]==["GET","POST"], cs
assert cs[1]["url"].endswith("/repos/stjurik/flatcraft/issues")
assert json.loads(cs[1]["body"])=={"title":"Змінити процес (правило трьох): дрейф теки","body":"## Випадки\nрядок\n"}
assert json.load(open(sys.argv[2]))["number"]==91
' && no_secret && ok "process-issue: задача у flatcraft; чужа з такою назвою і PR — не наші" || bad "process-issue: rc=$rc $(cat "$ROOT/err")"
fix GET "$PI?state=open&per_page=100" 200 "" '[{"number":5,'"$PT"',"user":{"login":"hart-orchestrator[bot]"},"html_url":"u5"}]'
run process-issue pi.md
((rc == 0)) && [[ "$(calls)" == 1 ]] && q '
import json,sys
assert json.load(open(sys.argv[2]))=={"number":5,"html_url":"u5","created":False}
' && ok "process-issue: своя відкрита задача — той самий номер, без POST" || bad "process-issue повтор: rc=$rc calls=$(calls)"
printf '# Реклама\nтіло\n' >"$ROOT/outbox/pi2.md"
refused "process-issue з іншою назвою" process-issue pi2.md
printf '# Змінити процес (правило трьох): x\n' >"$ROOT/outbox/pi3.md"
refused "process-issue без тіла" process-issue pi3.md
printf '# Змінити процес (правило трьох): x\nсервер 203.0.113.77\n' >"$ROOT/outbox/pi4.md"
refused "process-issue з адресою" process-issue pi4.md
printf '# Змінити процес (правило трьох): x\nнапрям\u202eтексту\n' >"$ROOT/outbox/pi5.md"
refused "process-issue з невидимим знаком у тілі" process-issue pi5.md
new_bad() { # new_bad <назва> <вміст через printf>
  # shellcheck disable=SC2059 # формат — і є вміст
  printf "$2" >"$ROOT/outbox/nb.md"
  refused "inbox-new: $1" inbox-new nb.md справа
}
new_bad "без «# » у першому рядку" 'Заголовок\nтіло\n'
new_bad "порожній заголовок" '#  \nтіло\n'
new_bad "без тіла" '# Заголовок\n \n'
new_bad "керівний символ у заголовку" '# За\033[2Jголовок\nтіло\n'
new_bad "заголовок понад 200" "# $(printf 'x%.0s' {1..201})\\nтіло\\n"
new_bad "тіло-серцебиття" '# Заголовок\n\n## Серцебиття оркестратора\nhost: A8\n'
fix GET "$INEW/80" 200 "" '{"number":80,"state":"open","labels":[{"name":"справа"}]}'
fix PATCH "$INEW/80" 200 "" '{"number":80,"state":"closed"}'
run inbox-close 80
((rc == 0)) && q '
import json,sys
cs=[json.loads(l) for l in open(sys.argv[1])]
assert [(c["method"],c["body"]) for c in cs]==[("GET",None),("PATCH","{\"state\": \"closed\"}")], cs
' && ok "inbox-close: рівно state=closed" || bad "inbox-close: rc=$rc $(cat "$ROOT/err")"
fix GET "$INEW/81" 200 "" '{"number":81,"state":"closed","labels":[]}'
run inbox-close 81
((rc == 0)) && [[ "$(calls)" == 1 ]] && grep -q '"changed": false' "$ROOT/out" && ok "inbox-close закритого — без запису" || bad "inbox-close 81: rc=$rc"
for lb in спринт stop клас-A; do # захищена мітка — поруч зі звичайною
  fix GET "$INEW/82" 200 "" '{"number":82,"state":"open","labels":[{"name":"справа"},{"name":"'"$lb"'"}]}'
  run inbox-close 82
  ((rc == 4)) && [[ "$(calls)" == 1 ]] && ok "inbox-close: запис «$lb» → 4 без PATCH" || bad "inbox-close «$lb»: rc=$rc calls=$(calls)"
done
fix GET "$INEW/83" 200 "" '{"number":83,"state":"open","labels":null}'
run inbox-close 83
((rc == 1)) && [[ "$(calls)" == 1 ]] && ok "inbox-close: міток не видно → помилка, не закриття" || bad "inbox-close 83: rc=$rc"
fix GET "$INEW/84" 200 "" '{"number":84,"state":"open","labels":[]}'
fix PATCH "$INEW/84" 200 "" '{"number":84,"state":"closed"}'
run inbox-close 84
((rc == 4)) && [[ "$(calls)" == 1 ]] && grep -q 'без міток' "$ROOT/err" && ok "inbox-close: відкритий запис без міток → 4 без PATCH" || bad "inbox-close 84: rc=$rc calls=$(calls)"
fix GET "$INEW/85" 200 "" '{"number":85,"state":"open","labels":[{"name":"справа"}],"pull_request":{}}'
fix PATCH "$INEW/85" 200 "" '{"number":85,"state":"closed"}'
run inbox-close 85
((rc == 4)) && [[ "$(calls)" == 1 ]] && grep -q 'це PR' "$ROOT/err" && ok "inbox-close: PR → 4 без PATCH" || bad "inbox-close 85: rc=$rc calls=$(calls)"
for lb in '{}' 'null' '"справа"' '{"name":""}'; do
  fix GET "$INEW/86" 200 "" '{"number":86,"state":"open","labels":[{"name":"справа"},'"$lb"']}'
  run inbox-close 86
  ((rc == 1)) && [[ "$(calls)" == 1 ]] && ok "inbox-close: мітка $lb → помилка, не закриття" || bad "inbox-close 86 $lb: rc=$rc calls=$(calls)"
done
fix GET "$INEW/87" 200 "" '{"number":87,"state":"open","labels":[{"name":"справа"}]}'
fix PATCH "$INEW/87" 200 "" '{"number":87,"state":"open"}'
run inbox-close 87
((rc == 1)) && grep -q 'не підтвердив закриття' "$ROOT/err" && ok "inbox-close: стан у відповіді не closed → помилка" || bad "inbox-close 87: rc=$rc"
refused "inbox-close з репозиторієм" inbox-close flatcraft 80

# --- помилка GitHub ------------------------------------------------------------------
run issue hart-inbox 999
((rc == 1)) && grep -q 'HTTP 404: Not Found' "$ROOT/err" && [[ ! -s "$ROOT/out" ]] &&
  ok "404 → 1, лише код і message" || bad "404: rc=$rc $(cat "$ROOT/err")"
no_secret && ok "токен не у виводі помилки" || bad "токен у виводі помилки"

# --- review-status ---------------------------------------------------------------------
# Справжній git: робоча копія → голий «origin» з refs/pull/<n>/head; двері тягнуть звідти
# (шов ORCH_GIT_URL діє лише в копії з /tmp/). API — заглушки.
G=$ROOT/gsrc
g() { git -C "$G" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
git init -q -b main "$G"
printf 'a\nb\nc\n' >"$G/f.txt"
g add f.txt && g commit -q -m base
g checkout -q -b pr
printf 'x\n' >"$G/pr.txt" && g add pr.txt && g commit -q -m pr-work
REV=$(g rev-parse HEAD)
g checkout -q main
printf 'main\n' >"$G/main.txt" && g add main.txt && g commit -q -m main-work
MAIN=$(g rev-parse HEAD)
g checkout -q pr && g merge -q --no-ff --no-edit main
MERGE=$(g rev-parse HEAD)                                   # чисте злиття (REV, MAIN)
g checkout -q --detach "$REV" && g merge -q --no-ff --no-commit main >/dev/null 2>&1 && printf 'sneak\n' >"$G/pr.txt" &&
  g add pr.txt && g commit -q -m manual
MANUAL=$(g rev-parse HEAD)                                  # злиття з ручною зміною
g checkout -q --detach "$MAIN~1" && printf 'a\nB\nc\n' >"$G/f.txt" && g commit -q -am conflict-side
CSIDE=$(g rev-parse HEAD)
g checkout -q main && printf 'a\nM\nc\n' >"$G/f.txt" && g commit -q -am main-line
MAIN2=$(g rev-parse HEAD)
g checkout -q --detach "$CSIDE" && { g merge -q --no-ff --no-edit main >/dev/null 2>&1 || true; } &&
  printf 'a\nBM\nc\n' >"$G/f.txt" && g add f.txt && g commit -q --no-edit -m resolved
CONF=$(g rev-parse HEAD)                                    # злиття з конфліктом (розв'язаним руками)
g checkout -q --detach "$REV" && printf 'y\n' >>"$G/pr.txt" && g commit -q -am single
SINGLE=$(g rev-parse HEAD)                                  # не merge-коміт
g checkout -q --detach "$REV~1" && printf 's\n' >"$G/side.txt" && g add side.txt && g commit -q -m side
SIDE=$(g rev-parse HEAD)
g checkout -q --detach "$REV" && g merge -q --no-ff --no-edit "$SIDE"
NOTMAIN=$(g rev-parse HEAD)                                 # другий батько не з main
g checkout -q --detach "$MAIN" && g merge -q --no-ff --no-edit "$REV"
SWAP=$(g rev-parse HEAD)                                    # рецензований — другим батьком
# Коміти, зібрані commit-tree, — щоб кожна перевірка мала свій випадок, який ловить лише вона:
# дерево рівно як у merge-tree (з маркерами конфлікту) — ловить лише код merge-tree;
# дерево чистого злиття REV+MAIN, але перший батько — інший коміт — ловить лише перевірка батька.
MARK_TREE=$(git -C "$G" merge-tree --write-tree "$CSIDE" "$MAIN2" | head -n1 || true)
MARKERS=$(g commit-tree "$MARK_TREE" -p "$CSIDE" -p "$MAIN2" -m markers)
CLEAN_TREE=$(git -C "$G" merge-tree --write-tree "$REV" "$MAIN" | head -n1)
WRONGP=$(g commit-tree "$CLEAN_TREE" -p "$SINGLE" -p "$MAIN" -m wrong-first-parent)
# main тепер MAIN2 (після main-line); MERGE і MANUAL зливали MAIN — предок MAIN2.
g update-ref refs/keep/markers "$MARKERS" && g update-ref refs/keep/wrongp "$WRONGP"
git clone -q --mirror "$G" "$ROOT/origin.git"
n=20
for c in "$MERGE" "$MANUAL" "$CONF" "$SINGLE" "$NOTMAIN" "$SWAP" "$MARKERS" "$WRONGP"; do
  git -C "$ROOT/origin.git" update-ref "refs/pull/$n/head" "$c"
  n=$((n + 1))
done
ORIGIN_URL="file://$ROOT/origin.git"
RS=$R/flatcraft
fix GET "$RS/branches/main" 200 "" "{\"commit\":{\"sha\":\"$MAIN2\"}}"
okstatus() { fix GET "$RS/commits/$1/statuses?per_page=100" 200 "" "[{\"context\":\"review\",\"state\":\"success\",\"creator\":{\"login\":\"hart-orchestrator[bot]\"}}]"; }
pr_head() { # pr_head <n> <sha> [state] [base]
  fix GET "$RS/pulls/$1" 200 "" "{\"number\":$1,\"draft\":false,\"state\":\"${3:-open}\",\"base\":{\"ref\":\"${4:-main}\"},\"head\":{\"sha\":\"$2\"}}"
}
nostatus() { fix GET "$RS/commits/$1/statuses?per_page=100" 200 "" '[]'; }
okstatus "$REV"
okstatus "$CSIDE"
okstatus "$MAIN"
i=20
for c in "$MERGE" "$MANUAL" "$CONF" "$SINGLE" "$NOTMAIN" "$SWAP" "$MARKERS" "$WRONGP"; do
  pr_head "$i" "$c"
  nostatus "$c"
  fix POST "$RS/statuses/$c" 201 "" '{"state":"success"}'
  i=$((i + 1))
done
posted() { q 'import json,sys
assert [c for c in map(json.loads, open(sys.argv[1])) if c["method"]=="POST"], "POST немає"' 2>/dev/null; }
not_posted() { ! posted; }

ORCH_GIT_URL=$ORIGIN_URL run review-status 20 "$MERGE" --after-update "$REV"
((rc == 0)) && posted && q 'import json,sys
c=[c for c in map(json.loads, open(sys.argv[1])) if c["method"]=="POST"][0]
b=json.loads(c["body"]); assert b["state"]=="success" and b["context"]=="review", b' &&
  ok "review-status --after-update: чисте злиття main → статус review = success на голові" ||
  bad "чисте злиття: rc=$rc $(cat "$ROOT/err")"
# git теж стартує з чистим середовищем: змінна сесії моделі до нього не доходить.
printf '#!/bin/bash\nenv >>%q\nexec /usr/bin/git "$@"\n' "$ROOT/git.env" >"$ROOT/envgit" && chmod 755 "$ROOT/envgit"
EXTRA=(FROM_MODEL=x)
ORCH_GIT_BIN=$ROOT/envgit ORCH_GIT_URL=$ORIGIN_URL run review-status 20 "$MERGE" --after-update "$REV"
EXTRA=()
((rc == 0)) && [[ -s "$ROOT/git.env" ]] && ! grep -q '^FROM_MODEL=' "$ROOT/git.env" &&
  ok "review-status: git стартує з чистим середовищем" || bad "середовище git: rc=$rc $(head -c 300 "$ROOT/err")"
unmet() { # unmet <назва> <аргументи> — 4, статус не поставлено
  local name=$1
  shift
  ORCH_GIT_URL=$ORIGIN_URL run "$@"
  if ((rc == 4)) && not_posted; then ok "$name → 4, статус не поставлено"; else bad "$name: rc=$rc $(head -c 300 "$ROOT/err")"; fi
}
unmet "злиття з ручною зміною" review-status 21 "$MANUAL" --after-update "$REV"
unmet "злиття з конфліктом (розв'язаним руками)" review-status 22 "$CONF" --after-update "$CSIDE"
unmet "не merge-коміт" review-status 23 "$SINGLE" --after-update "$REV"
unmet "другий батько не з main" review-status 24 "$NOTMAIN" --after-update "$REV"
unmet "рецензований — другим батьком" review-status 25 "$SWAP" --after-update "$REV"
unmet "злиття з маркерами конфлікту, дерево = merge-tree" review-status 26 "$MARKERS" --after-update "$CSIDE"
unmet "перший батько — інший коміт, дерево як у чистого злиття" review-status 27 "$WRONGP" --after-update "$REV"
unmet "sha — не голова PR" review-status 20 "$MANUAL" --after-update "$REV"
unmet "без --after-update: sha — не голова PR" review-status 20 "$REV"
fix GET "$RS/commits/$REV/statuses?per_page=100" 200 "" "[{\"context\":\"review\",\"state\":\"failure\",\"creator\":{\"login\":\"hart-orchestrator[bot]\"}},{\"context\":\"review\",\"state\":\"success\",\"creator\":{\"login\":\"hart-orchestrator[bot]\"}}]"
unmet "останній review на рецензованому — failure (старіший success не рахується)" review-status 20 "$MERGE" --after-update "$REV"
fix GET "$RS/commits/$REV/statuses?per_page=100" 200 "" "[{\"context\":\"ci\",\"state\":\"success\",\"creator\":{\"login\":\"hart-orchestrator[bot]\"}},{\"context\":\"review\",\"state\":\"success\",\"creator\":{\"login\":\"stranger\"}}]"
unmet "review success не від App" review-status 20 "$MERGE" --after-update "$REV"
okstatus "$REV"
fix GET "$RS/branches/main" 200 "" "{\"commit\":{\"sha\":\"$MAIN\"}}"
unmet "main з git не збігається з API" review-status 20 "$MERGE" --after-update "$REV"
fix GET "$RS/branches/main" 200 "" "{\"commit\":{\"sha\":\"$MAIN2\"}}"
# Рецензованого статусу на R немає зовсім → 4.
nostatus "$REV"
unmet "на рецензованому коміті немає жодного review" review-status 20 "$MERGE" --after-update "$REV"
okstatus "$REV"
# Голова з API ≠ refs/pull/<n>/head з git (PR оновили між запитами) → 4.
git -C "$ROOT/origin.git" update-ref refs/pull/28/head "$MANUAL"
pr_head 28 "$MERGE"
unmet "refs/pull з git ≠ голова з API" review-status 28 "$MERGE" --after-update "$REV"
# PR закритий / база не main → 4.
pr_head 29 "$MERGE" closed
unmet "PR закритий" review-status 29 "$MERGE" --after-update "$REV"
pr_head 29 "$MERGE" open release
unmet "база PR — не main" review-status 29 "$MERGE" --after-update "$REV"
# На голові вже review = failure (людина чи рецензент) — не перекривати.
fix GET "$RS/commits/$MERGE/statuses?per_page=100" 200 "" "[{\"context\":\"review\",\"state\":\"failure\",\"creator\":{\"login\":\"stjurik\"}}]"
unmet "на голові review = failure — не перекривається" review-status 20 "$MERGE" --after-update "$REV"
fix GET "$RS/commits/$MERGE/statuses?per_page=100" 200 "" "[{\"context\":\"review\",\"state\":\"pending\",\"creator\":{\"login\":\"stjurik\"}}]"
unmet "на голові review = pending — не перекривається" review-status 20 "$MERGE" --after-update "$REV"
nostatus "$MERGE"
# git завис → ApiError за тайм-аутом; тека тимчасових репозиторіїв — симлінк чи 0755 → відмова.
# Зависаючий «git» з нащадком: за тайм-аутом має зникнути вся група, не лише git.
MARK=orch-gh-orphan-$$
printf '#!/bin/bash\nbash -c "exec -a %s sleep 30" &\nsleep 30\n' "$MARK" >"$ROOT/slowgit" && chmod 755 "$ROOT/slowgit"
t0=$SECONDS
ORCH_GIT_BIN=$ROOT/slowgit ORCH_GIT_TIMEOUT=1 ORCH_GIT_URL=$ORIGIN_URL run review-status 20 "$MERGE" --after-update "$REV"
took=$((SECONDS - t0))
# Нащадок, що пережив git, тримав би канал — двері чекали б його ~30 с.
((took < 15)) && ok "тайм-аут git спрацював швидко (${took} с), канал не тримає нащадок" || bad "тайм-аут git тривав ${took} с"
((rc == 1)) && grep -q 'не вклався' "$ROOT/err" && not_posted && ok "git завис → 1 за тайм-аутом, статус не поставлено" ||
  bad "тайм-аут git: rc=$rc $(cat "$ROOT/err")"
sleep 1
if pgrep -f "$MARK" >/dev/null; then
  bad "після тайм-ауту лишився нащадок git (група не вбита)"
  pkill -f "$MARK" || true
else
  ok "після тайм-ауту нащадків git не лишилось (вбито всю групу)"
fi
mkdir -m 700 "$ROOT/realtmp" && ln -s "$ROOT/realtmp" "$ROOT/linktmp"
GIT_TMP=$ROOT/linktmp ORCH_GIT_URL=$ORIGIN_URL run review-status 20 "$MERGE" --after-update "$REV"
((rc == 1)) && not_posted && ok "тека тимчасових репозиторіїв — симлінк → 1" || bad "симлінк tmp: rc=$rc"
: >"$ROOT/filetmp"
GIT_TMP=$ROOT/filetmp ORCH_GIT_URL=$ORIGIN_URL run review-status 20 "$MERGE" --after-update "$REV"
((rc == 1)) && grep -q 'недоступна' "$ROOT/err" && ! grep -q Traceback "$ROOT/err" && not_posted &&
  ok "на місці теки tmp — файл → 1 без traceback" || bad "файл замість tmp: rc=$rc $(head -c 300 "$ROOT/err")"
mkdir -m 755 "$ROOT/opentmp"
GIT_TMP=$ROOT/opentmp ORCH_GIT_URL=$ORIGIN_URL run review-status 20 "$MERGE" --after-update "$REV"
((rc == 1)) && not_posted && ok "тека тимчасових репозиторіїв 0755 → 1" || bad "0755 tmp: rc=$rc"
pr_head 30 "$REV"
fix POST "$RS/statuses/$REV" 201 "" '{"state":"success"}'
run review-status 30 "$REV"
((rc == 0)) && posted && ok "review-status без --after-update: голова PR → статус success" || bad "без after-update: rc=$rc $(cat "$ROOT/err")"
refused "review-status: sha коротке" review-status 30 "${REV:0:12}"
refused "review-status: --after-update не sha" review-status 30 "$REV" --after-update main
refused "review-status: невідомий ключ" review-status 30 "$REV" --force "$REV"
refused "review-status: n не число" review-status 'x' "$REV"
[[ -d "$ROOT/gittmp" && -z "$(ls -A "$ROOT/gittmp")" ]] && [[ "$(stat -c %a "$ROOT/gittmp")" == 700 ]] &&
  ok "тимчасовий git-репозиторій прибрано; тека 0700" || bad "gittmp: $(ls -la "$ROOT/gittmp" 2>&1 | head -3)"

# --- мутації -------------------------------------------------------------------------
if [[ -z "${ORCH_GH_UNDER_TEST:-}" && "$fail" -ne 0 ]]; then
  echo "✗ мутації НЕ ганялись: базовий набір червоний (на червоному базисі кожен мутант «вбитий»)."
elif [[ -z "${ORCH_GH_UNDER_TEST:-}" ]]; then
  mutate() { # mutate <назва> <perl-вираз>
    local m=$ROOT/mutant.py
    perl -0pe "$2" "$SRC" >"$m"
    if cmp -s "$m" "$SRC"; then
      bad "мутація «$1» нічого не змінила — вираз застарів"
      return
    fi
    if QUIET=1 ORCH_GH_UNDER_TEST="$m" bash "$0" >/dev/null 2>&1; then
      bad "мутація «$1» ВИЖИЛА — набір зелений на зламаних дверях"
    else
      ok "мутація «$1» убита"
    fi
  }
  mutate "ai-*/STOP/спринт не вшито" 's/return low.startswith\("ai-"\) or low in \("stop", "спринт"\)/return False/'
  mutate "стара межа токена: 255 знаків" 's/\{20,4096\}/{20,255}/'
  mutate "нижня межа токена 19" 's/\{20,4096\}/{19,4096}/'
  mutate "нижня межа токена 21" 's/\{20,4096\}/{21,4096}/'
  mutate "верхня межа токена 4095" 's/\{20,4096\}/{20,4095}/'
  mutate "верхньої межі токена немає" 's/\{20,4096\}/{20,}/'
  mutate "знаки токена не перевіряються" 's/not re\.fullmatch\(r"\[A-Za-z0-9_\.-\]\{20,4096\}", t\)/not 20 <= len(t) <= 4096/'
  mutate "стара межа токена: без крапки й дефіса" 's/_\.-\]\{20,4096\}/_]{20,4096}/'
  mutate "мітка в DELETE не кодується" "s/urllib.parse.quote\(name, safe=''\)/name/"
  mutate "пагінація — лише перша сторінка" 's/        following = next_link\(link\)\n/        following = None\n/'
  mutate "межу 1000 знято" 's/if len\(items\) > MAX_ITEMS:/if False:/'
  mutate "Link на будь-що: відмову знято" 's/        if following is not None and url is None:/        if False:/'
  mutate "Link із шляхом, якого не звірено" 's/    if link_path != base and not re.fullmatch\([^\n]*\n        return None\n//'
  mutate "Link /repositories/ з будь-яким хвостом" 's/\{re.escape\(tail\)\}/.*/'
  mutate "Link /repositories/ відкинуто (вада 26.12.2026)" 's/if link_path != base and not re.fullmatch\([^\n]*:\n/if link_path != base:\n/'
  mutate "шлях беремо з Link, а не свій" 's/return f"\{API\}\{base\}\?\{query\}"/return url/'
  mutate "запит із Link не звірено" 's/    if not re.fullmatch\(r"\[A-Za-z0-9%[^\n]*\n        return None\n//'
  mutate "без захисту від циклу пагінації" 's/if url in seen or len\(seen\) >= MAX_PAGES:/if False:/'
  mutate "curl без -g" 's/"-sS", "-g", "--proto"/"-sS", "--proto"/'
  mutate "шви ORCH_* і поза /tmp" 's/SEAMS = os.path.realpath\(__file__\).startswith\("\/tmp\/"\)/SEAMS = True/'
  mutate "зіпсований список міток — traceback" 's/except \(OSError, UnicodeDecodeError\):/except OSError:/'
  mutate "керівні символи в message" 's/return "".join\(c if c.isprintable\(\) else " " for c in str\(s\)\[:n\]\)/return str(s)[:n]/'
  mutate "head не об\x27єкт — traceback" 's/    return x if isinstance\(x, dict\) else \{\}/    return x/'
  mutate "лише STOP знято з вшитих" 's/low in \("stop", "спринт"\)/low in ("спринт",)/'
  mutate "stderr читача outbox не передається" 's/        refuse\("читач outbox не запустився"\)\n    relay_stderr\(r.stderr\)/        refuse("читач outbox не запустився")/'
  mutate "comment пропускає серцебиття" 's/    if looks_like_heartbeat\(text\):\n        refuse\([^\n]*\n//'
  mutate "comment flatcraft без check-leak" 's/    if repo == "flatcraft":\n        leak_check\(text\)\n//'
  mutate "check-leak: результат не звіряється" 's/(refuse\("check-leak не.*?)    if r.returncode != 0:/$1    if False:/s'
  mutate "check-leak: блок — відмова, «не перевірено» — ні" 's/(refuse\("check-leak не.*?)    if r.returncode != 0:/$1    if r.returncode == 1:/s'
  mutate "check-leak: лише збій запуску не відмова" 's/        refuse\("check-leak не відпрацював[^\n]*\n/        return\n/'
  mutate "середовище викликача в check-leak" 's/env=\{\*\*CLEAN_ENV, "LEAK_ORIGIN_FILE": LEAK_FILE\}/env={**os.environ, **CLEAN_ENV, "LEAK_ORIGIN_FILE": LEAK_FILE}/'
  mutate "check-leak без файла відомої адреси" 's/"LEAK_ORIGIN_FILE": LEAK_FILE/"LEAK_ORIGIN_FILE": "none"/'
  mutate "check-leak і для приватного hart-inbox" 's/    if repo == "flatcraft":\n        leak_check/    if True:\n        leak_check/'
  mutate "review: git із середовищем викликача" 's/cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,\n            env=env,/cmd, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE,\n            env=dict(os.environ, **env),/'
  mutate "серцебиття за керівним символом" 's/ or unicodedata.category\(text\[i\]\) in \("Cc", "Cf"\)//'
  mutate "серцебиття без NFKC" 's/head = unicodedata.normalize\("NFKC", text\[i : i \+ 64\]\).casefold\(\)/head = text[i : i + 64].casefold()/'
  mutate "review: ручні зміни не звіряються" 's/        if tree != rev\(gdir, f"\{sha\}\^\{\{tree\}\}"\):\n            raise Unmet\([^\n]*\n//'
  mutate "review: конфлікт merge-tree дозволено" 's/        if mt.returncode != 0:\n            raise Unmet\([^\n]*\n//'
  mutate "review: другий батько не з main дозволено" 's/        if git\(gdir, "merge-base", "--is-ancestor", merged, main_sha, check=False\).returncode != 0:\n            raise Unmet\([^\n]*\n//'
  mutate "review: перший батько не перевіряється" 's/ or parents\[0\] != reviewed:/:/'
  mutate "review: голова PR не перевіряється" 's/    if head != sha:\n        raise Unmet\([^\n]*\n//'
  mutate "review: статус не від App дозволено" 's/ or login\(st.get\("creator"\)\) != APP_LOGIN:/:/'
  mutate "review: будь-який success, не останній" 's/        if isinstance\(st, dict\) and st.get\("context"\) == REVIEW_CONTEXT:\n            return st/        if isinstance(st, dict) and st.get("context") == REVIEW_CONTEXT and st.get("state") == "success":\n            return st/'
  mutate "review: main з git не звіряється з API" 's/ or rev\(gdir, "refs\/orch\/main"\) != main_sha:/:/'
  mutate "review: refs/pull не звіряється з API" 's/        if rev\(gdir, "refs\/orch\/pr"\) != sha or /        if /'
  mutate "review: немає статусу на R — не відмова" 's/    if not st or st.get\("state"\) != "success"/    if st and st.get("state") != "success"/'
  mutate "review: закритий PR чи інша база" 's/    if pr.get\("state"\) != "open" or obj\(pr.get\("base"\)\).get\("ref"\) != "main":\n        raise Unmet\([^\n]*\n//'
  mutate "review: failure на голові перекривається" 's/    if cur is not None and cur.get\("state"\) != "success":\n        raise Unmet\([^\n]*\n//'
  mutate "review: тайм-аут убиває лише git, не групу" 's/            os.killpg\(p.pid, signal.SIGKILL\)/            p.kill()/'
  mutate "review: pending на голові перекривається" 's/    if cur is not None and cur.get\("state"\) != "success":/    if cur is not None and cur.get("state") in ("failure", "error"):/'
  mutate "review: тека tmp — traceback" 's/    except OSError:\n        # Файл чи битий симлінк на місці теки[^\n]*\n        raise ApiError\([^\n]*\n/    except FileNotFoundError:\n        raise\n/'
  mutate "review: git без тайм-ауту" 's/out, err = p.communicate\(timeout=GIT_TIMEOUT\)/out, err = p.communicate()/'
  mutate "review: тека tmp без перевірки" 's/        if bad_base:\n            raise ApiError\([^\n]*\n//'
  mutate "review: тимчасовий репозиторій не прибирається" 's/        shutil.rmtree\(tmp, ignore_errors=True\)/        pass/'
  mutate "двері без перевірки середовища" 's/        if dirty_env\(\):\n            refuse\([^\n]*\n//'
  mutate "середовище: лише LD_*" 's/k.startswith\(\("LD_", "PYTHON", "GIT_"\)\) or k in \("BASH_ENV", "ENV"\)/k.startswith("LD_")/'
  mutate "середовище: і порожні змінні" 's/        if v and \(k.startswith/        if (k.startswith/'
  mutate "next у незнайомій формі мовчки" 's/            raise ApiError\("заголовок Link з next у незнайомій формі"\)/            pass/'
  mutate "ready без перевірки нового стану" 's/    if obj\(pr_after\).get\("isDraft"\) is not want_draft:/    if False:/'
  mutate "issue з не-об\x27єктом — успіх" 's/    if not isinstance\(doc, dict\):\n        raise ApiError\("запис — не об\x27єкт"\)\n    d = doc/    d = doc if isinstance(doc, dict) else {}/'
  mutate "labels: null — TypeError" 's/    return x if isinstance\(x, list\) else \[\]/    return x/'
  mutate "читач outbox без try" 's/    except OSError:\n        refuse\("читач outbox не запустився"\)\n//'
  mutate "curl без --proto =https" 's/"-g", "--proto", "=https", /"-g", /'
  mutate "curl без --max-time" 's/"--max-time", "60", //'
  mutate "curl з -L (за редиректами)" 's/CURL, "-q", "-sS", "-g"/CURL, "-q", "-sS", "-g", "-L"/'
  mutate "білий список міток знято" 's/        if name not in allowed:\n            refuse\([^\n]*\n//'
  mutate "stderr curl без printable" 's/print\(f"  \{printable\(line, 300\)\}", file=sys.stderr\)/print(f"  {line}", file=sys.stderr)/'
  mutate "GraphQL errors проігноровано" 's/ or doc.get\("errors"\)//'
  mutate "токен в argv" 's/"--header", f"\@\/dev\/fd\/\{hfd\}",/"-H", f"Authorization: Bearer {token(repo)}",/'
  mutate "curl без -q" 's/CURL, "-q", "-sS"/CURL, "-sS"/'
  mutate "список міток з клону" 's/os.path.join\(LIBEXEC, "orch-labels.tsv"\)/"tools\/scripts\/orch-labels.tsv" if os.path.exists("tools\/scripts\/orch-labels.tsv") else os.path.join(LIBEXEC, "orch-labels.tsv")/'
  mutate "n — будь-що" 's/NUM = re.compile\(r"\[1-9\]\[0-9\]\{0,6\}\\Z"\)/NUM = re.compile(r".+\\Z")/'
  mutate "--since без перевірки" 's/        if not ISO.match\(args\[3\]\):\n            refuse\([^\n]*\n//'
  mutate "update-branch без expected_head_sha" 's/\{"expected_head_sha": head\}/{}/'
  mutate "середовище викликача в карбування токена" 's/\n {16}env=CLEAN_ENV,\n {16}check=False,/\n                env=dict(os.environ, **CLEAN_ENV),\n                check=False,/'
  mutate "середовище викликача в читач outbox" 's/\n {12}env=CLEAN_ENV,\n {12}check=False,/\n            env=dict(os.environ, **CLEAN_ENV),\n            check=False,/'
  mutate "середовище викликача в curl" 's/stderr=subprocess.PIPE, env=CLEAN_ENV,\n/stderr=subprocess.PIPE, env=dict(os.environ, **CLEAN_ENV),\n/'
  mutate "токен на все встановлення" 's/\[os.path.join\(LIBEXEC, "gh-app-token.sh"\), repo\]/[os.path.join(LIBEXEC, "gh-app-token.sh"), "flatcraft"]/'
  mutate "ready без перевірки стану" 's/    if bool\(pr.get\("draft"\)\) == want_draft:\n        return[^\n]*\n//'
  mutate "файл не з outbox-читача" 's/\[os.path.join\(LIBEXEC, "orch-outbox-read.py"\), name\]/["\/bin\/cat", name]/'
  mutate "process-issue: будь-яка назва" 's/not title.startswith\(PROCESS_TITLE\) or //'
  mutate "process-issue: без перевірки адрес" 's/(def v_process_issue.*?)    leak_check\(text\)\n/$1/s'
  mutate "process-issue: невидимі знаки в тілі" 's/if not all\(line.isprintable\(\) for line in body.split\("\\n"\)\)/if False/'
  mutate "process-issue: чужа задача — своя" 's/ and login\(i.get\("user"\)\) == APP_LOGIN//'
  mutate "process-issue: PR — задача" 's/"pull_request" not in i and i.get\("title"\)/i.get("title")/'
  mutate "inbox-new: дубль заголовка дозволено" 's/            raise Unmet\(f"відкритий запис[^\n]*\n/            pass\n/'
  mutate "inbox-new: мітка поза списком" 's/(def v_inbox_new.*?)        if name not in allowed:\n            refuse\([^\n]*\n/$1/s'
  mutate "inbox-new: вшиту заборону знято" 's/(def v_inbox_new.*?)        if hard_denied\(name\):\n            refuse\([^\n]*\n/$1/s'
  mutate "inbox-new: серцебиття в тілі" 's/    if looks_like_heartbeat\(body\):\n        refuse\([^\n]*\n//'
  mutate "inbox-new: заголовок без перевірки" 's/ or len\(title\) > MAX_TITLE or not title.isprintable\(\):/:/'
  mutate "inbox-close: спринт і STOP закриваються" 's/    if names & \{"спринт", "stop", "клас-a"\}:/    if False:/'
  mutate "inbox-close: регістр мітки" 's/str\(obj\(lb\).get\("name"\) or ""\).casefold\(\)/str(obj(lb).get("name") or "")/'
  mutate "inbox-close: невидимі мітки — закриття" 's/ or not isinstance\(doc.get\("labels"\), list\):/:/; s/for lb in doc\["labels"\]\}/for lb in lst(doc.get("labels"))}/'
  mutate "inbox-close: запис без міток" 's/    if not names:\n        raise Unmet/    if False:\n        raise Unmet/'
  mutate "inbox-close: мітка без назви" 's/    if "" in names:/    if False:/'
  mutate "inbox-close: відповідь не звірено" 's/    if obj\(done\).get\("state"\) != "closed":/    if False:/'
  mutate "check-leak: робоча тека викликача" 's/cwd="\/", timeout=LEAK_TIMEOUT/timeout=LEAK_TIMEOUT/'
  mutate "inbox-close: закриває PR" 's/    if "pull_request" in doc:/    if False:/'
  mutate "мітка без знака прийнята" 's/if sign not in \("\+", "-"\) or not name:/if not name:/'
fi

if ((fail)); then
  echo "FAIL"
  exit 1
fi
say "Усі тести пройдено."
exit 0
