#!/usr/bin/env bash
# backup-watch.test.sh — тест приймання задачі flatcraft #394: сторож свіжості бекапу в R2.
#
# ЩО ДОВОДИТЬ. Шаблон ролі backups `backup-watch.sh.j2` лише читає список об'єктів бакета
# (`rclone lsjson --files-only`, жодної іншої підкоманди) і:
#   - знаходить найновіший дамп за ЧАСОМ В ІМЕНІ `flatcraft-db-РРРРММДДTГГХХССZ.dump.age`
#     (UTC, ім'я цілком, не тека), а не за ModTime і не за порядком у списку;
#   - вважає його старим, коли вік у секундах більший за поріг × 3600 (рівно поріг — свіжий);
#   - алертить у вебхук алертів з кодом 1, коли дампа немає, він старий, замалий, з неможливою
#     датою, або R2 не прочитано; сирого виводу rclone немає ні в алерті, ні у виводі скрипта;
#   - на свіжому дампі пише «OK: <ім'я>, N год тому», код 0, без POST;
#   - роль ставить jq і curl, скрипт `root:{{ app_user }}` 0750, cron 09:17 зі змінних
#     `group_vars`, лог у logrotate, у README — розділ про сторожа.
#
# ЧОГО НЕ ДОВОДИТЬ. Що ключ R2 з vault справді бачить бакет на сервері і що він не має права
# запису (межа варіанта Б, #394): `rclone` і `curl` тут підмінено. Перше перевіряє yurii очима на
# staging, друге — лише відкликання зайвих прав ключа в Cloudflare.
#
# Правити цей файл виконавцю задачі заборонено (tools/acceptance/README.md).
#
# Запуск: bash tools/acceptance/backup-watch.test.sh  (вихід 0 — прийнято, 1 — ні, 2 — середовище)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ROLE="$ROOT/infra/ansible/roles/backups"
TPL="$ROLE/templates/backup-watch.sh.j2"
fail=0
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}

for dep in jq python3 date; do
  command -v "$dep" >/dev/null || {
    echo "✗ немає $dep"
    exit 2
  }
done
python3 -c 'import jinja2, yaml' 2>/dev/null || {
  echo "✗ немає python3-модулів jinja2 і yaml"
  exit 2
}
if [[ ! -r "$TPL" ]]; then
  echo "✗ немає infra/ansible/roles/backups/templates/backup-watch.sh.j2"
  echo "НЕ прийнято."
  exit 1
fi

unset BACKUP_WATCH_NOW
# Сервер живе в Europe/Kyiv, а час в імені дампа — UTC: розбір без -u тут дає зсув 2 год.
export TZ=Europe/Kyiv

T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin" "$T/home/.config/rclone"

ALERT_URL="http://alert.invalid/hook-ALERTSECRET"
NOW="$(date -u -d '2026-12-18 12:00:00' +%s)"

# render <куди> [поріг, год] [бакет] [мінімум, байт]: рендер як у модуля template (trim_blocks, StrictUndefined).
render() {
  python3 - "$TPL" "$1" "${2:-26}" "${3:-flatcraft-backups}" "$ALERT_URL" "${4:-1024}" <<'PY'
import sys, jinja2
tpl, dst, max_h, bucket, alert, min_b = sys.argv[1:7]
env = jinja2.Environment(trim_blocks=True, keep_trailing_newline=True, undefined=jinja2.StrictUndefined)
out = env.from_string(open(tpl, encoding="utf-8").read()).render(
    ansible_managed="test",
    app_user="deploy",
    app_user_home="/home/deploy",
    s3_bucket_backups=bucket,
    backup_watch_max_age_hours=int(max_h),
    backup_watch_min_bytes=int(min_b),
    alert_webhook=alert,
)
open(dst, "w", encoding="utf-8").write(out)
PY
}

# Підмінений rclone: дописує argv (виклики розділено «--»); будь-що, крім lsjson, — код 97.
cat >"$T/bin/rclone" <<'SH'
#!/usr/bin/env bash
{ printf '%s\n' "$@"; echo "--"; } >>"$FAKE_DIR/rclone-args"
lsjson=0
for a in "$@"; do
  case $a in
    lsjson) lsjson=1 ;;
    copy | copyto | sync | move | moveto | delete | deletefile | purge | rcat | mkdir | rmdir | touch | rmdirs | cleanup) exit 97 ;;
  esac
done
[ "$lsjson" = 1 ] || exit 97
case "${FAKE_RCLONE:-list}" in
  list) cat "$FAKE_DIR/list.json" ;;
  fail) echo "SECRET-RCLONE-ERR access_key_id=AKIA" >&2; exit 1 ;;
  notjson) echo "SECRET-RCLONE-OUT <html>Forbidden</html>" ;;
esac
SH
cat >"$T/bin/curl" <<'SH'
#!/usr/bin/env bash
n=$(($(cat "$FAKE_DIR/curl-n" 2>/dev/null || echo 0) + 1))
echo "$n" >"$FAKE_DIR/curl-n"
printf '%s\n' "$@" >"$FAKE_DIR/curl-args.$n"
: >"$FAKE_DIR/curl-body.$n"
while [ $# -gt 0 ]; do
  case $1 in
    -d | --data | --data-raw | --data-binary)
      b=$2
      case $b in
        @-) cat >"$FAKE_DIR/curl-body.$n" ;;
        @*) cat "${b#@}" >"$FAKE_DIR/curl-body.$n" ;;
        *) printf '%s' "$b" >"$FAKE_DIR/curl-body.$n" ;;
      esac
      shift 2
      ;;
    *) shift ;;
  esac
done
exit "${FAKE_CURL_RC:-0}"
SH
chmod +x "$T/bin/rclone" "$T/bin/curl"

# dump <вік у секундах>: ім'я дампа, зробленого стільки секунд тому (UTC, як backup.sh.j2).
dump() { echo "flatcraft-db-$(date -u -d "@$((NOW - $1))" +%Y%m%dT%H%M%SZ).dump.age"; }
# obj <ім'я> [розмір] [IsDir] [ModTime]: об'єкт у форматі rclone lsjson.
obj() {
  jq -nc --arg n "$1" --argjson s "${2:-48213}" --argjson d "${3:-false}" --arg m "${4:-2026-12-18T11:00:00Z}" \
    '{Path:$n, Name:$n, Size:$s, MimeType:"application/octet-stream", ModTime:$m, IsDir:$d}'
}
# list <об'єкт>...: фікстура сценарію.
list() { jq -sc '.' <<<"$(printf '%s\n' "$@")"; }

# run <сценарій> <скрипт> <фікстура JSON або «-»> [ENV=...]
run() {
  local name=$1 script=$2 fixture=$3
  shift 3
  export FAKE_DIR="$T/$name"
  rm -rf "$FAKE_DIR"
  mkdir -p "$FAKE_DIR"
  [[ "$fixture" == "-" ]] || printf '%s\n' "$fixture" >"$FAKE_DIR/list.json"
  env PATH="$T/bin:$PATH" HOME="$T/home" FAKE_DIR="$FAKE_DIR" BACKUP_WATCH_NOW="$NOW" "$@" \
    bash "$script" >"$T/$name.out" 2>&1
  rc=$?
}
curl_calls() { cat "$FAKE_DIR/curl-n" 2>/dev/null || echo 0; }
curl_url() { grep -E '^https?://' "$FAKE_DIR/curl-args.$1" | head -1; }

# fresh <підпис> <ім'я> <год>: код 0, рядок OK, без POST (вихід — з останнього run).
fresh() {
  local name=$1 dn=$2 h=$3
  [[ $rc == 0 ]] && ok "$name: код 0" || bad "$name: код $rc, очікувався 0"
  [[ "$(curl_calls)" == 0 ]] && ok "$name: curl не викликано" || bad "$name: curl викликано $(curl_calls) раз(и)"
  grep -qF "OK: $dn, $h год тому" "$FAKE_DIR.out" && ok "$name: «OK: $dn, $h год тому»" ||
    bad "$name: немає рядка «OK: $dn, $h год тому»: $(head -c 300 "$FAKE_DIR.out")"
}
# alert_ok <сценарій> <текст>...: код 1, рівно один curl на вебхук алертів з --max-time ≤ 10,
# JSON-заголовком і embed-тілом, у description — кожен з текстів.
alert_ok() {
  local name=$1 a b mt w
  shift
  a="$FAKE_DIR/curl-args.1" b="$FAKE_DIR/curl-body.1"
  [[ $rc == 1 ]] && ok "$name: код 1" || bad "$name: код $rc, очікувався 1"
  [[ "$(curl_calls)" == 1 ]] || {
    bad "$name: curl викликано $(curl_calls) раз(и), очікувався один алерт"
    return
  }
  [[ "$(curl_url 1)" == "$ALERT_URL" ]] && ok "$name: алерт — на вебхук з шаблону" ||
    bad "$name: алерт пішов на «$(curl_url 1)»"
  mt="$(awk 'p{print; exit} /^(--max-time|-m)$/{p=1}' "$a")"
  [[ "$mt" =~ ^[0-9]+$ ]] && ((mt >= 1 && mt <= 10)) && ok "$name: curl --max-time $mt" ||
    bad "$name: curl без --max-time ≤ 10"
  grep -qixF 'Content-Type: application/json' "$a" && ok "$name: Content-Type: application/json" ||
    bad "$name: curl без Content-Type: application/json"
  if ! jq -e '(.embeds[0].description | type == "string") and (.embeds[0].color | type == "number")' "$b" >/dev/null 2>&1; then
    bad "$name: тіло алерту — не embed з description і числовим color"
    return
  fi
  for w in "$@"; do
    jq -r '.embeds[0].description' "$b" | grep -qF -- "$w" && ok "$name: в алерті «$w»" ||
      bad "$name: в алерті немає «$w»: $(jq -r '.embeds[0].description' "$b")"
  done
}
no_leak() {
  local name=$1 f
  for f in "$T/$name.out" "$FAKE_DIR"/curl-body.*; do
    [[ -e "$f" ]] || continue
    if grep -qE 'SECRET-RCLONE|AKIA|Forbidden|ALERTSECRET' "$f"; then
      bad "$name: сирий вивід rclone чи URL вебхука в $(basename "$f")"
      return
    fi
  done
  ok "$name: сирого виводу rclone і URL вебхука немає"
}

# Перший рендер: шаблон, що не рендериться (синтаксис, змінна поза переліком задачі), — це «не
# прийнято», а не збій середовища: jinja2 і yaml перевірено вище.
render "$T/watch.sh" || {
  echo "✗ шаблон не рендериться зі змінними задачі"
  echo "НЕ прийнято."
  exit 1
}
H=3600

# ── 1. Кілька дампів не за порядком, чужий об'єкт; найновіший — 3 год ─────────────────────
# ModTime навмисно бреше: у найстаршого він найсвіжіший.
D3="$(dump $((3 * H)))"
run several "$T/watch.sh" "$(list "$(obj "$(dump $((27 * H)))" 48000 false 2026-12-18T11:59:00Z)" \
  "$(obj "$D3" 48213 false 2026-12-10T00:00:00Z)" "$(obj README.txt 12)" "$(obj "$(dump $((51 * H)))")")"
fresh "3 год" "$D3" 3
no_leak several

# ── 2. Найновіший — 27 год ─────────────────────────────────────────────────────────────────
D27="$(dump $((27 * H)))"
run old27 "$T/watch.sh" "$(list "$(obj "$(dump $((51 * H)))")" "$(obj "$D27" 48213 false 2026-12-18T11:59:00Z)")"
alert_ok "27 год" "$D27" "27"

# ── 3. Межа: рівно 26 год — свіжий; 26 год 1 хв — старий ──────────────────────────────────
D26="$(dump $((26 * H)))"
run edge26 "$T/watch.sh" "$(list "$(obj "$D26")")"
fresh "рівно 26 год" "$D26" 26
D2601="$(dump $((26 * H + 60)))"
run edge2601 "$T/watch.sh" "$(list "$(obj "$D2601")")"
alert_ok "26 год 1 хв" "$D2601"

# ── 4. Поріг і бакет — зі змінних ──────────────────────────────────────────────────────────
render "$T/watch-10.sh" 10 custom-backups || exit 2
D11="$(dump $((11 * H)))"
run custom "$T/watch-10.sh" "$(list "$(obj "$D11")")"
alert_ok "поріг 10, дамп 11 год" "$D11" "10"
grep -qxF 'r2:custom-backups/' "$FAKE_DIR/rclone-args" 2>/dev/null && ok "поріг 10: rclone читає r2:custom-backups/" ||
  bad "поріг 10: rclone читає не r2:custom-backups/ (бакет захардкоджено?)"

# ── 5. Немає дампів ────────────────────────────────────────────────────────────────────────
run empty "$T/watch.sh" "[]"
alert_ok "порожній бакет" "немає жодного дампа"
run foreign "$T/watch.sh" "$(list "$(obj README.txt 12)" "$(obj flatcraft-db-latest.dump.age)")"
alert_ok "лише чужі об'єкти" "немає жодного дампа"

# ── 6. Що не є дампом ──────────────────────────────────────────────────────────────────────
D30="$(dump $((30 * H)))"
DF="$(dump $((1 * H)))"
run zero "$T/watch.sh" "$(list "$(obj "$DF" 0)")"
alert_ok "свіжий дамп 0 байт" "$DF" "байт"
render "$T/watch-5000.sh" 26 flatcraft-backups 5000 || exit 2
run small "$T/watch-5000.sh" "$(list "$(obj "$DF" 4999)")"
alert_ok "мінімум 5000, свіжий дамп 4999 байт" "$DF" "4999" "5000"
run minedge "$T/watch-5000.sh" "$(list "$(obj "$DF" 5000)")"
fresh "мінімум 5000, дамп рівно 5000 байт" "$DF" 1
run isdir "$T/watch.sh" "$(list "$(obj "$DF" 0 true)" "$(obj "$D30")")"
alert_ok "свіжа тека з іменем дампа + справжній 30 год" "$D30" "30"
run similar "$T/watch.sh" "$(list "$(obj "tmp-$DF")" "$(obj "$DF.partial")" "$(obj "${DF%.age}")" "$(obj "$D30")")"
alert_ok "схожі імена свіжі + справжній 30 год" "$D30" "30"
run baddate "$T/watch.sh" "$(list "$(obj flatcraft-db-20269999T999999Z.dump.age)")"
alert_ok "неможлива дата в імені" "не розібрав" "flatcraft-db-20269999T999999Z.dump.age"

# ── 7. R2 не прочитано ─────────────────────────────────────────────────────────────────────
run rcfail "$T/watch.sh" - FAKE_RCLONE=fail
alert_ok "rclone → 1" "не прочитав"
no_leak rcfail
run notjson "$T/watch.sh" - FAKE_RCLONE=notjson
alert_ok "rclone віддав не JSON" "не прочитав"
no_leak notjson

# ── 8. Discord недоступний ─────────────────────────────────────────────────────────────────
run curlfail "$T/watch.sh" "$(list "$(obj "$D27")")" FAKE_CURL_RC=22
[[ $rc == 1 ]] && ok "curl → 22: код 1" || bad "curl → 22: код $rc, очікувався 1"
grep -qF WARNING "$T/curlfail.out" && ok "curl → 22: WARNING про невдалий алерт" || bad "curl → 22: немає WARNING"
no_leak curlfail

# ── 9. argv rclone ─────────────────────────────────────────────────────────────────────────
FAKE_DIR="$T/several"
calls="$(grep -c '^--$' "$FAKE_DIR/rclone-args" 2>/dev/null)"
[[ "${calls:-0}" == 1 ]] && ok "argv: rclone викликано рівно раз" || bad "argv: rclone викликано ${calls:-0} раз(и)"
for want in lsjson --files-only r2:flatcraft-backups/; do
  grep -qxF -- "$want" "$FAKE_DIR/rclone-args" && ok "argv: є $want" || bad "argv: немає $want"
done
awk 'p{print; exit} /^--config$/{p=1}' "$FAKE_DIR/rclone-args" | grep -q 'rclone/rclone\.conf$' &&
  ok "argv: --config …/rclone/rclone.conf" || bad "argv: немає --config …/rclone/rclone.conf"

# ── 10. Роль ───────────────────────────────────────────────────────────────────────────────
python3 - "$ROOT" <<'PY' || fail=1
import re, sys, yaml
root = sys.argv[1]
role = f"{root}/infra/ansible/roles/backups"
bad = 0
def ok(m): print(f"✓ роль: {m}")
def no(m):
    global bad
    print(f"✗ роль: {m}"); bad = 1
norm = lambda s: " ".join(str(s).split())

tasks = yaml.safe_load(open(f"{role}/tasks/main.yml", encoding="utf-8")) or []
def mod(t, name):
    return t.get(f"ansible.builtin.{name}") or t.get(name)

pkgs = set()
for t in tasks:
    m = mod(t, "apt")
    if isinstance(m, dict):
        n = m.get("name") or m.get("pkg") or []
        pkgs.update([n] if isinstance(n, str) else n)
for p in ("jq", "curl"):
    (ok if p in pkgs else no)(f"apt ролі ставить {p}")

tpl = [t for t in tasks if isinstance(mod(t, "template"), dict) and mod(t, "template").get("src") == "backup-watch.sh.j2"]
if len(tpl) != 1:
    no(f"задач template з src backup-watch.sh.j2: {len(tpl)}, очікувалась одна")
else:
    t = tpl[0]; m = mod(t, "template")
    want = {"dest": "/usr/local/bin/flatcraft-backup-watch.sh", "owner": "root", "group": "{{ app_user }}", "mode": "0750"}
    for k, v in want.items():
        (ok if str(m.get(k)) == v else no)(f"template {k} = {m.get(k)!r} (треба {v!r})")
    vars_ = {k: norm(v) for k, v in (t.get("vars") or {}).items()}
    (ok if vars_ == {"alert_webhook": "{{ vault_discord_webhook_url }}"} else no)(f"vars: {vars_}")

crons = [mod(t, "cron") for t in tasks if isinstance(mod(t, "cron"), dict) and mod(t, "cron").get("name") == "flatcraft backup watch"]
if len(crons) != 1:
    no(f"cron «flatcraft backup watch»: {len(crons)}, очікувався один")
else:
    c = crons[0]
    want = {
        "user": "{{ app_user }}",
        "hour": "{{ backup_watch_cron_hour }}",
        "minute": "{{ backup_watch_cron_minute }}",
        "job": "/usr/local/bin/flatcraft-backup-watch.sh >> /var/log/flatcraft/backup-watch.log 2>&1",
    }
    for k, v in want.items():
        (ok if norm(c.get(k)) == v else no)(f"cron {k} = {c.get(k)!r}")
    for k in ("weekday", "day", "month"):
        (ok if c.get(k) in (None, "*") else no)(f"cron {k} не обмежено (щодня)")

for f in ("all.yml", "all.yml.example"):
    gv = yaml.safe_load(open(f"{root}/infra/ansible/group_vars/{f}", encoding="utf-8")) or {}
    want = {"backup_watch_cron_hour": "9", "backup_watch_cron_minute": "17", "backup_watch_max_age_hours": "26", "backup_watch_min_bytes": "1024"}
    for k, v in want.items():
        (ok if str(gv.get(k)) == v else no)(f"{f}: {k} = {gv.get(k)!r} (треба {v!r})")

rot = [mod(t, "copy") for t in tasks if isinstance(mod(t, "copy"), dict) and str(mod(t, "copy").get("dest", "")).startswith("/etc/logrotate.d/")]
(ok if any("/var/log/flatcraft/backup-watch.log" in str(c.get("content", "")) for c in rot) else no)("backup-watch.log у logrotate ролі")

src = open(f"{role}/templates/backup-watch.sh.j2", encoding="utf-8").read()
# Виклик — лише слово на місці команди: згадка rclone в тексті алерту чи в коментарі викликом не є.
src = re.sub(r"\\\n\s*", " ", src)
call = re.compile(r"(?:^|[;|&`]|\$\(|^\s*\(|\b(?:then|do|else|if|elif|while|until|exec|command)\b|!)\s*"
                  r"(?:(?:env|\w+=\S*|timeout(?:\s+-\S+)*\s+\S+)\s+)*(?:/\S*/)?rclone(?:\s|$)")
lines = [l for l in src.splitlines() if call.search(l) and not l.lstrip().startswith("#")]
(ok if lines and all("lsjson" in l for l in lines) else no)(f"у шаблоні кожен виклик rclone — з lsjson ({len(lines)} рядк.)")

readme = open(f"{role}/README.md", encoding="utf-8").read()
(ok if re.search(r"^#+ .*[Сс]торож", readme, re.M) else no)("README ролі має розділ про сторожа")
sys.exit(bad)
PY

if [[ $fail == 0 ]]; then
  echo "Прийнято."
  exit 0
fi
echo "НЕ прийнято."
exit 1
