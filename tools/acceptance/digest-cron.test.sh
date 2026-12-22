#!/usr/bin/env bash
# digest-cron.test.sh — тест приймання задачі flatcraft #393: щотижневий digest за розкладом.
#
# ЩО ДОВОДИТЬ. Шаблон ролі monitoring `digest.sh.j2` запускає наявний раннер
# `dist/scripts/weekly-digest.js` через `docker compose exec` в контейнері api:
#   - вебхук digest'а передає через середовище (`-e DIGEST_WEBHOOK_URL` без значення), а не в argv;
#   - коли digest не пішов, алертить у вебхук АЛЕРТІВ, з кодом, що називає причину:
#     2 — вебхук не задано (порожній, пробіли, плейсхолдер `__REPLACE_`),
#     3 — раннер надрукував `[dry-run]` (вебхук не дійшов до контейнера; раннер тоді виходить з 0),
#     4 — exec упав або завис довше за `digest_timeout_s`;
#   - алерт — валідний Discord-embed з `--max-time` ≤ 10 і `Content-Type: application/json`;
#   - сирий вивід раннера (там буває адреса бази) не потрапляє ні в алерт, ні у вивід скрипта;
#   - роль ставить скрипт `root:{{ app_user }}` 0750 з двома вебхуками у `vars:`, cron неділі 18:00
#     зі змінних `group_vars`, лог у logrotate; `tsconfig.build.json` збирає `src/scripts`.
#
# ЧОГО НЕ ДОВОДИТЬ. Що digest справді приходить у Discord, що SQL раннера правильний на живій
# базі і що `docker compose exec -e NAME` бере значення з середовища: `docker` і `curl` тут
# підмінено. Це перевіряє yurii очима на staging (розділ «Як перевірити очима» в #393) і
# `apps/api/src/lib/digest.test.ts`.
#
# Правити цей файл виконавцю задачі заборонено (tools/acceptance/README.md).
#
# Запуск: bash tools/acceptance/digest-cron.test.sh  (вихід 0 — прийнято, 1 — ні, 2 — середовище)
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
ROLE="$ROOT/infra/ansible/roles/monitoring"
TPL="$ROLE/templates/digest.sh.j2"
TASKS="$ROLE/tasks/main.yml"
fail=0
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}

for dep in jq python3 timeout; do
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
  echo "✗ немає infra/ansible/roles/monitoring/templates/digest.sh.j2"
  echo "НЕ прийнято."
  exit 1
fi

# Змінні середовища запуску не мають потрапити в скрипт замість значень з шаблону.
unset DIGEST_WEBHOOK_URL
export TZ=Europe/Kyiv

T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/bin"

DIGEST_URL="http://digest.invalid/hook-DIGESTSECRET"
ALERT_URL="http://alert.invalid/hook-ALERTSECRET"
APP_DIR="/srv/flatcraft"

# render <куди> <digest_webhook> [timeout_s]: рендер як у модуля template (trim_blocks).
# StrictUndefined: змінна шаблону, якої немає тут, — падіння тесту, а не порожній рядок.
render() {
  python3 - "$TPL" "$1" "$2" "${3:-600}" "$ALERT_URL" "$APP_DIR" <<'PY'
import sys, jinja2
tpl, dst, digest, tmo, alert, app_dir = sys.argv[1:7]
env = jinja2.Environment(trim_blocks=True, keep_trailing_newline=True, undefined=jinja2.StrictUndefined)
out = env.from_string(open(tpl, encoding="utf-8").read()).render(
    ansible_managed="test",
    app_dir=app_dir,
    app_user="deploy",
    digest_timeout_s=int(tmo),
    digest_webhook=digest,
    alert_webhook=alert,
)
open(dst, "w", encoding="utf-8").write(out)
PY
}

# Підмінений docker: кожен виклик дописує argv (по аргументу на рядок, виклики розділено «--»)
# і значення DIGEST_WEBHOOK_URL у своєму середовищі. Поведінка — з FAKE_DOCKER.
cat >"$T/bin/docker" <<'SH'
#!/usr/bin/env bash
{ printf '%s\n' "$@"; echo "--"; } >>"$FAKE_DIR/docker-args"
printf '%s\n' "${DIGEST_WEBHOOK_URL-<unset>}" >>"$FAKE_DIR/docker-env"
case "${FAKE_DOCKER:-ok}" in
  ok) echo "digest відправлено; SECRET-RUNNER-OUT postgres://flatcraft:pw@postgres/db"; exit 0 ;;
  dryrun) echo "[dry-run] DIGEST_WEBHOOK_URL не задано — markdown нижче:"; echo "## digest"; exit 0 ;;
  fail) echo "SECRET-RUNNER-ERR postgres://flatcraft:pw@postgres/db" >&2; exit 1 ;;
  hang) exec sleep 30 ;;
esac
SH
# Підмінений curl: кожен виклик — окремий файл з argv; тіло (-d/--data*) — окремо.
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
chmod +x "$T/bin/docker" "$T/bin/curl"

# run <сценарій> <скрипт> [ENV=...]: свіжа тека заглушок, вихід → $T/<сц>.out, $rc, $secs.
run() {
  local name=$1 script=$2
  shift 2
  export FAKE_DIR="$T/$name"
  rm -rf "$FAKE_DIR"
  mkdir -p "$FAKE_DIR"
  local t0=$SECONDS
  env PATH="$T/bin:$PATH" FAKE_DIR="$FAKE_DIR" "$@" bash "$script" >"$T/$name.out" 2>&1
  rc=$?
  secs=$((SECONDS - t0))
}
curl_calls() { cat "$FAKE_DIR/curl-n" 2>/dev/null || echo 0; }
docker_calls() {
  local n
  n="$(grep -c '^--$' "$FAKE_DIR/docker-args" 2>/dev/null)"
  echo "${n:-0}"
}
curl_url() { grep -E '^https?://' "$FAKE_DIR/curl-args.$1" | head -1; }

# alert_ok <сценарій> <текст, який має бути в description>: рівно один curl, на вебхук алертів,
# з --max-time ≤ 10 і JSON-заголовком, тіло — embed з числовим color.
alert_ok() {
  local name=$1 want=$2 a="$FAKE_DIR/curl-args.1" b="$FAKE_DIR/curl-body.1"
  [[ "$(curl_calls)" == 1 ]] || {
    bad "$name: curl викликано $(curl_calls) раз(и), очікувався один алерт"
    return
  }
  [[ "$(curl_url 1)" == "$ALERT_URL" ]] && ok "$name: алерт — на вебхук алертів" ||
    bad "$name: алерт пішов на «$(curl_url 1)», а не на вебхук алертів"
  local mt
  mt="$(awk 'p{print; exit} /^(--max-time|-m)$/{p=1}' "$a")"
  [[ "$mt" =~ ^[0-9]+$ ]] && ((mt >= 1 && mt <= 10)) && ok "$name: curl --max-time $mt" ||
    bad "$name: curl без --max-time ≤ 10"
  grep -qixF 'Content-Type: application/json' "$a" && ok "$name: Content-Type: application/json" ||
    bad "$name: curl без заголовка Content-Type: application/json"
  if jq -e '(.embeds[0].description | type == "string") and (.embeds[0].color | type == "number")' "$b" >/dev/null 2>&1; then
    ok "$name: тіло — Discord-embed (description, числовий color)"
    jq -r '.embeds[0].description' "$b" | grep -qF -- "$want" && ok "$name: в алерті «$want»" ||
      bad "$name: в алерті немає «$want»: $(jq -r '.embeds[0].description' "$b")"
  else
    bad "$name: тіло алерту — не embed з description і числовим color"
  fi
}
# no_leak <сценарій>: ні вивід скрипта, ні тіло алерту не несуть сирого виводу раннера й URL.
no_leak() {
  local name=$1 f
  for f in "$T/$name.out" "$FAKE_DIR"/curl-body.*; do
    [[ -e "$f" ]] || continue
    if grep -qE 'SECRET-RUNNER|postgres://|DIGESTSECRET|ALERTSECRET' "$f"; then
      bad "$name: сирий вивід раннера чи URL вебхука в $(basename "$f")"
      return
    fi
  done
  ok "$name: сирого виводу раннера й URL вебхуків немає"
}

# Перший рендер: шаблон, що не рендериться (синтаксис, змінна поза переліком задачі), — це «не
# прийнято», а не збій середовища: jinja2 і yaml перевірено вище.
render "$T/digest.sh" "$DIGEST_URL" || {
  echo "✗ шаблон не рендериться зі змінними задачі"
  echo "НЕ прийнято."
  exit 1
}

# ── 1. Успіх ─────────────────────────────────────────────────────────────────────────────
run ok "$T/digest.sh" FAKE_DOCKER=ok
[[ $rc == 0 ]] && ok "успіх: код 0" || bad "успіх: код $rc, очікувався 0"
expected="$(printf '%s\n' compose --env-file "$APP_DIR/.env.prod" -f "$APP_DIR/infra/compose/docker-compose.prod.yml" exec -T -e DIGEST_WEBHOOK_URL api node dist/scripts/weekly-digest.js --)"
[[ "$(cat "$FAKE_DIR/docker-args" 2>/dev/null)" == "$expected" ]] && ok "успіх: docker викликано рівно з argv п. 2" ||
  bad "успіх: argv docker інший: $(tr '\n' ' ' <"$FAKE_DIR/docker-args" 2>/dev/null)"
[[ "$(cat "$FAKE_DIR/docker-env" 2>/dev/null)" == "$DIGEST_URL" ]] && ok "успіх: DIGEST_WEBHOOK_URL у середовищі docker — з шаблону" ||
  bad "успіх: у середовищі docker DIGEST_WEBHOOK_URL = «$(cat "$FAKE_DIR/docker-env" 2>/dev/null)»"
grep -qF DIGESTSECRET "$FAKE_DIR/docker-args" 2>/dev/null && bad "успіх: URL вебхука в argv docker (видно в ps)" ||
  ok "успіх: URL вебхука немає в argv"
[[ "$(curl_calls)" == 0 ]] && ok "успіх: curl не викликано" || bad "успіх: curl викликано $(curl_calls) раз(и)"
grep -qF 'OK: digest надіслано' "$T/ok.out" && ok "успіх: рядок «OK: digest надіслано»" ||
  bad "успіх: немає рядка «OK: digest надіслано»"
no_leak ok

# ── 2. Раннер у dry-run (вебхук не дійшов до контейнера) ───────────────────────────────────
run dryrun "$T/digest.sh" FAKE_DOCKER=dryrun
[[ $rc == 3 ]] && ok "dry-run: код 3" || bad "dry-run: код $rc, очікувався 3"
alert_ok dry-run "не надіслано"

# ── 3. exec упав ───────────────────────────────────────────────────────────────────────────
run fail "$T/digest.sh" FAKE_DOCKER=fail
[[ $rc == 4 ]] && ok "exec упав: код 4" || bad "exec упав: код $rc, очікувався 4"
alert_ok "exec упав" "код 1"
no_leak fail

# ── 4. exec завис ──────────────────────────────────────────────────────────────────────────
render "$T/digest-t2.sh" "$DIGEST_URL" 2 || exit 2
run hang "$T/digest-t2.sh" FAKE_DOCKER=hang
((secs <= 10)) && ok "exec завис: скрипт завершився за ${secs} с" || bad "exec завис: скрипт ішов ${secs} с (timeout не спрацював)"
[[ $rc == 4 ]] && ok "exec завис: код 4" || bad "exec завис: код $rc, очікувався 4"
alert_ok "exec завис" "не надіслано"

# ── 5. Вебхук digest'а не задано ───────────────────────────────────────────────────────────
i=0
for v in "" "   " "https://discord.com/api/webhooks/__REPLACE_with_digest_webhook__"; do
  i=$((i + 1))
  render "$T/digest-e$i.sh" "$v" || exit 2
  run "empty$i" "$T/digest-e$i.sh" FAKE_DOCKER=ok
  label="вебхук «$v»"
  [[ $rc == 2 ]] && ok "$label: код 2" || bad "$label: код $rc, очікувався 2"
  [[ "$(docker_calls)" == 0 ]] && ok "$label: docker не викликано" || bad "$label: docker викликано"
  alert_ok "$label" "вебхук не задано"
done

# ── 6. exec упав і Discord недоступний ─────────────────────────────────────────────────────
run curlfail "$T/digest.sh" FAKE_DOCKER=fail FAKE_CURL_RC=22
((secs <= 15)) && ok "curl → 22: завершився за ${secs} с" || bad "curl → 22: ішов ${secs} с"
[[ $rc == 4 ]] && ok "curl → 22: код 4" || bad "curl → 22: код $rc, очікувався 4"
grep -qF 'WARNING' "$T/curlfail.out" && ok "curl → 22: WARNING про невдалий алерт" ||
  bad "curl → 22: немає WARNING про невдалий алерт"
no_leak curlfail

# ── 7. Роль ────────────────────────────────────────────────────────────────────────────────
python3 - "$ROOT" <<'PY' || fail=1
import fnmatch, json, sys, yaml
root = sys.argv[1]
role = f"{root}/infra/ansible/roles/monitoring"
bad = 0
def ok(m): print(f"✓ роль: {m}")
def no(m):
    global bad
    print(f"✗ роль: {m}"); bad = 1

tasks = yaml.safe_load(open(f"{role}/tasks/main.yml", encoding="utf-8")) or []
def mod(t, name):
    return t.get(f"ansible.builtin.{name}") or t.get(name)

tpl = [t for t in tasks if isinstance(mod(t, "template"), dict) and mod(t, "template").get("src") == "digest.sh.j2"]
if len(tpl) != 1:
    no(f"задач template з src digest.sh.j2: {len(tpl)}, очікувалась одна")
else:
    t = tpl[0]; m = mod(t, "template")
    want = {"dest": "/usr/local/bin/flatcraft-digest.sh", "owner": "root", "group": "{{ app_user }}", "mode": "0750"}
    for k, v in want.items():
        (ok if str(m.get(k)) == v else no)(f"template {k} = {m.get(k)!r} (треба {v!r})")
    norm = lambda s: " ".join(str(s).split())
    vars_ = {k: norm(v) for k, v in (t.get("vars") or {}).items()}
    want_vars = {
        "digest_webhook": "{{ vault_digest_webhook_url | default('', true) }}",
        "alert_webhook": "{{ vault_discord_webhook_url }}",
    }
    (ok if vars_ == want_vars else no)(f"vars: {vars_}")

crons = [mod(t, "cron") for t in tasks if isinstance(mod(t, "cron"), dict) and mod(t, "cron").get("name") == "flatcraft weekly digest"]
if len(crons) != 1:
    no(f"cron «flatcraft weekly digest»: {len(crons)}, очікувався один")
else:
    c = crons[0]
    want = {
        "user": "{{ app_user }}",
        "weekday": "{{ digest_cron_weekday }}",
        "hour": "{{ digest_cron_hour }}",
        "minute": "{{ digest_cron_minute }}",
        "job": "/usr/local/bin/flatcraft-digest.sh >> /var/log/flatcraft/digest.log 2>&1",
    }
    for k, v in want.items():
        (ok if " ".join(str(c.get(k)).split()) == v else no)(f"cron {k} = {c.get(k)!r}")
    (ok if c.get("state", "present") == "present" else no)("cron state present")

for f in ("all.yml", "all.yml.example"):
    gv = yaml.safe_load(open(f"{root}/infra/ansible/group_vars/{f}", encoding="utf-8")) or {}
    want = {"digest_cron_weekday": "0", "digest_cron_hour": "18", "digest_cron_minute": "0"}
    for k, v in want.items():
        (ok if str(gv.get(k)) == v else no)(f"{f}: {k} = {gv.get(k)!r} (треба {v!r})")
    tmo = gv.get("digest_timeout_s")
    (ok if isinstance(tmo, int) and 60 <= tmo <= 3600 else no)(f"{f}: digest_timeout_s = {tmo!r} (ціле, 60–3600)")

rot = [mod(t, "copy") for t in tasks if isinstance(mod(t, "copy"), dict) and str(mod(t, "copy").get("dest", "")).startswith("/etc/logrotate.d/")]
(ok if any("/var/log/flatcraft/digest.log" in str(c.get("content", "")) for c in rot) else no)("digest.log у logrotate ролі")

ts = json.load(open(f"{root}/apps/api/tsconfig.build.json", encoding="utf-8"))
excl = [p for p in ts.get("exclude", []) if fnmatch.fnmatch("src/scripts/weekly-digest.ts", p) or p.rstrip("/*") in ("src", "src/scripts")]
(ok if not excl else no)(f"tsconfig.build.json не виключає src/scripts (заважають: {excl})")
sys.exit(bad)
PY

if [[ $fail == 0 ]]; then
  echo "Прийнято."
  exit 0
fi
echo "НЕ прийнято."
exit 1
