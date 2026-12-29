#!/usr/bin/env bash
# check-backup-script.test.sh — бекап зберігає обидві бази: основну і `umami`.
#
# Навіщо: до 28.12.2026 скрипт робив дамп лише $POSTGRES_DB, а статистика відвідувань живе в
# сусідній базі `umami` того самого Postgres — із сервером зникла б і вона.
#
# Як: шаблон рендериться Jinja зі змінними ролі; `docker`, `age` і `rclone` підмінено. Команду для
# контейнера підмінений `docker` справді виконує, з фальшивим `pg_dump`, що пише ім'я бази в дамп.
# Чого не доводить: що справжній дамп відновлюється (це #191).
#
# Запуск: tools/scripts/check-backup-script.test.sh [шлях до backup.sh.j2]
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
TPL="${1:-$ROOT/infra/ansible/roles/backups/templates/backup.sh.j2}"
python3 -c 'import jinja2' 2>/dev/null || {
  echo "✗ немає python3-модуля jinja2 — перевірити бекап неможливо"
  exit 1
}
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
fail=0
check() { # check <назва> <команда…>
  local name=$1
  shift
  if "$@"; then echo "✓ $name"; else
    echo "✗ $name"
    fail=1
  fi
}

cat >"$tmp/bin/docker" <<'SH'
#!/usr/bin/env bash
[[ "$*" == "compose --env-file /app/.env.prod -f /app/infra/compose/docker-compose.prod.yml exec -T postgres sh -c "* ]] || exit 90
while [[ "$1" != postgres ]]; do shift; done
shift
POSTGRES_USER=u POSTGRES_PASSWORD=p POSTGRES_DB=maindb exec "$@"
SH
cat >"$tmp/bin/pg_dump" <<'SH'
#!/usr/bin/env bash
[[ "$1 $2 $3" == "-U u -Fc" && $# == 4 && "$PGPASSWORD" == p ]] || exit 91
echo "PGDMP $4"
[[ "${FAIL:-}" != "dump:$4" ]]
SH
cat >"$tmp/bin/age" <<'SH'
#!/usr/bin/env bash
[[ "$1 $2 $3" == "-r age1test -o" ]] || exit 92
sed 's/^PGDMP/ENC/' "$5" >"$4"
[[ -z "${FAIL:-}" || "$FAIL" != "age:$(cut -d' ' -f2 "$4")" ]]
SH
cat >"$tmp/bin/rclone" <<'SH'
#!/usr/bin/env bash
src=${*: -2:1}
[[ "$3" == copy && "${*: -1}" == r2:bucket/ ]] || exit 93
[[ "${FAIL:-}" == "rclone:$(cut -d' ' -f2 "$src")" ]] && exit 1
cp "$src" "$R2/"
SH
# Прибирання старих копій: збій `find` не має ховатись за `Backup OK`.
cat >"$tmp/bin/find" <<'SH'
#!/usr/bin/env bash
[[ -n "${FAIL:-}" && "$FAIL" == "find:"* && "$*" == *"flatcraft-${FAIL#find:}-"* ]] && exit 1
exec /usr/bin/find "$@"
SH
chmod +x "$tmp"/bin/*

run() { # run <сценарій> [збій] — тека L з копіями по 10 днів і добі для обох баз
  D="$tmp/$1"
  mkdir -p "$D/L" "$D/R2"
  python3 - "$TPL" "$D/L" >"$D/backup.sh" <<'PY'
import sys, jinja2
env = jinja2.Environment(trim_blocks=True, keep_trailing_newline=True, undefined=jinja2.StrictUndefined)
sys.stdout.write(env.from_string(open(sys.argv[1], encoding="utf-8").read()).render(
    ansible_managed="test", backup_cron_hour="3", backup_cron_minute="0",
    backups_local_dir=sys.argv[2], backup_local_retention_days=3,
    s3_bucket_backups="bucket", vault_age_public_key="age1test", app_dir="/app"))
PY
  local l
  for l in db umami; do
    touch -d '10 days ago' "$D/L/flatcraft-$l-old.dump.age"
    touch -d '1 day ago' "$D/L/flatcraft-$l-fresh.dump.age"
  done
  R2="$D/R2" FAIL="${2:-}" PATH="$tmp/bin:$PATH" bash "$D/backup.sh" >"$D/log" 2>&1
  code=$?
}
r2_is() { # r2_is <вміст…> — у сховищі рівно ці бази, з правильними іменами
  local f got=()
  for f in "$D"/R2/*; do
    [[ -e "$f" ]] || continue
    [[ "${f##*/}" =~ ^flatcraft-(db|umami)-[0-9]{8}T[0-9]{6}Z\.dump\.age$ ]] || return 1
    got+=("${BASH_REMATCH[1]}=$(cat "$f")")
  done
  [[ "${got[*]-}" == "$*" ]]
}
no_plain() { [[ -z "$(find "$D/L" -name '*.dump')" ]]; }
old_left() { [[ "$(cd "$D/L" && echo flatcraft-*-old.dump.age)" == "$1" ]]; }
MAIN="db=ENC maindb" UMAMI="umami=ENC umami"

run ok
check "обидві бази у сховищі, код 0" eval '[[ $code == 0 ]] && r2_is "$MAIN" "$UMAMI"'
check "незашифрованого дампа на диску немає" no_plain
check "старі локальні копії прибрано, свіжі лишились" \
  eval 'old_left "flatcraft-*-old.dump.age" && [[ $(ls "$D"/L/*fresh* | wc -l) == 2 ]]'

for step in dump age rclone; do
  run "umami-$step" "$step:umami"
  check "umami, збій $step: основна база у сховищі, код 1" eval '[[ $code == 1 ]] && r2_is "$MAIN"'
  check "umami, збій $step: дампа без шифру немає, старі копії umami цілі" \
    eval 'no_plain && old_left flatcraft-umami-old.dump.age'
  check "umami, збій $step: у журналі FAILED" grep -q "FAILED: umami" "$D/log"
  run "main-$step" "$step:maindb"
  check "основна, збій $step: umami у сховищі, код 1" eval '[[ $code == 1 ]] && r2_is "$UMAMI"'
  check "основна, збій $step: дампа без шифру немає, старі копії цілі" \
    eval 'no_plain && old_left flatcraft-db-old.dump.age'
  check "основна, збій $step: у журналі FAILED" grep -q "FAILED: основна база" "$D/log"
done

for l in db umami; do
  run "find-$l" "find:$l"
  check "$l, збій прибирання: обидві копії у сховищі, код 1, FAILED" \
    eval '[[ $code == 1 ]] && r2_is "$MAIN" "$UMAMI" && [[ $(grep -c "Backup OK" "$D/log") == 1 ]] && grep -q FAILED "$D/log"'
done

((fail)) && exit 1
echo "check-backup-script: усі перевірки пройдено"
