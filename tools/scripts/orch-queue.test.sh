#!/usr/bin/env bash
# orch-queue.test.sh — двері оркестратора до черги (orch-queue.sh) і читання файла з
# outbox (orch-outbox-read.py), S3b′, ADR-044 п.3.
#
# СПРАВЖНЄ: обидва скрипти з репозиторію. ПІДМІНЕНО: ssh — заглушка, що пише argv і
# stdin у файл (чи ssh взагалі викликали — головне питання кожної відмови); outbox —
# тимчасова тека. Порожній HOME і cwd поза клоном: скрипти libexec не читають файлів
# клону. Наприкінці — мутанти: кожна перевірка тримається хоч одним сценарієм.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
Q="${ORCH_QUEUE_UNDER_TEST:-$HERE/orch-queue.sh}"
R="${ORCH_READER_UNDER_TEST:-$HERE/orch-outbox-read.py}"
fail=0
W="$(mktemp -d)"
trap 'rm -rf "$W"' EXIT
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
  [[ -z "${ORCH_QUEUE_UNDER_TEST:-}${ORCH_READER_UNDER_TEST:-}" ]] || exit 1
}

mkdir -p "$W/bin" "$W/outbox" "$W/home" "$W/etc"
cat >"$W/bin/ssh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$SSH_LOG.argv"
cat >"$SSH_LOG.stdin"
echo "черга: stub"
EOF
chmod +x "$W/bin/ssh"
: >"$W/etc/ssh_config"
OUT="$W/outbox"

run() { # run [ENV=…]… -- аргументи → $rc, $out; лог ssh у $W/ssh.*
  local envs=()
  while [[ "$1" != -- ]]; do envs+=("$1"); shift; done
  shift
  rm -f "$W/ssh.argv" "$W/ssh.stdin"
  out="$(cd / && env -i PATH=/usr/bin:/bin HOME="$W/home" SSH_LOG="$W/ssh" \
    ORCH_SSH="$W/bin/ssh" ORCH_CTL_CONFIG="$W/etc/ssh_config" ORCH_OUTBOX="$OUT" \
    ORCH_OUTBOX_READER="$R" "${envs[@]}" bash "$Q" "$@" 2>&1 </dev/null)"
  rc=$?
}
called() { [[ -f "$W/ssh.argv" ]]; }
argv() { paste -sd' ' "$W/ssh.argv"; }
expect_deny() { # expect_deny <назва> <аргументи…>
  local name="$1"
  shift
  run -- "$@"
  if [[ $rc == 126 ]] && ! called; then ok "$name"; else bad "$name — rc=$rc, ssh викликано: $(called && argv): $out"; fi
}

# ─── Дозволене ─────────────────────────────────────────────────────────────
run -- status
[[ $rc == 0 && "$(argv)" == "-F $W/etc/ssh_config a8-local status" ]] &&
  ok "status на A8 — ssh -F <конфіг дверей> a8-local status" || bad "status: rc=$rc argv=$(called && argv)"
run ORCH_CTL_CONFIG="$W/etc/none" -- status
[[ $rc == 0 && "$(argv)" == "a8-ctl status" ]] && ok "status на T470 (конфігу дверей немає) — ssh a8-ctl status" ||
  bad "T470: argv=$(called && argv)"
printf '{"id":"t-1"}' >"$OUT/task.json"
run -- enqueue task.json
[[ $rc == 0 && "$(argv)" == "-F $W/etc/ssh_config a8-local enqueue" && "$(cat "$W/ssh.stdin")" == '{"id":"t-1"}' ]] &&
  ok "enqueue <ім'я> — вміст файла з outbox у stdin ssh" || bad "enqueue: rc=$rc argv=$(called && argv) stdin=$(cat "$W/ssh.stdin" 2>/dev/null)"
run -- enqueue "$OUT/task.json"
[[ $rc == 0 ]] && called && ok "enqueue <outbox>/<ім'я> — теж" || bad "enqueue повним шляхом: $out"
run -- requeue a1 b-2.x
[[ $rc == 0 && "$(argv)" == "-F $W/etc/ssh_config a8-local requeue a1 b-2.x" ]] && ok "requeue кількох id" || bad "requeue: $(called && argv)"

# ─── Дієслова й ін'єкції — відмова без ssh ─────────────────────────────────
expect_deny "без дієслова"
expect_deny "pause — не дієслово дверей" pause
expect_deny "«status; id» одним аргументом" "status; id"
expect_deny "status з аргументом" status -o
expect_deny "requeue без id" requeue
expect_deny "requeue «a;b»" requeue "a;b"
expect_deny "requeue «\$(id)»" requeue '$(id)'
expect_deny "requeue --reset-pause" requeue --reset-pause x
expect_deny "requeue шлях замість id" requeue ../x
expect_deny "enqueue без файла" enqueue
expect_deny "enqueue з двома аргументами" enqueue task.json x

# ─── Файл не з outbox — відмова без ssh ────────────────────────────────────
echo secret >"$W/home/key.pem"
expect_deny "enqueue файла поза outbox" enqueue "$W/home/key.pem"
expect_deny "enqueue з .." enqueue "../home/key.pem"
expect_deny "enqueue <outbox>/../…" enqueue "$OUT/../home/key.pem"
ln -s "$W/home/key.pem" "$OUT/link.json"
expect_deny "enqueue симлінка в outbox" enqueue link.json
mkdir "$OUT/sub" && echo '{}' >"$OUT/sub/t.json"
expect_deny "enqueue з підтеки" enqueue sub/t.json
# Файл з тим самим ім'ям лежить і прямо в outbox: двері мусять відмовити за шляхом,
# а не тихо взяти «однойменний» файл з outbox.
echo '{}' >"$OUT/t.json" && mkdir -p "$W/other" && echo secret >"$W/other/t.json"
expect_deny "enqueue <інша тека>/<ім'я з outbox>" enqueue "$W/other/t.json"
expect_deny "enqueue sub/<ім'я з outbox>" enqueue sub/t.json
ln "$W/home/key.pem" "$OUT/hard.json"
expect_deny "enqueue жорсткого посилання (st_nlink 2)" enqueue hard.json
head -c 65537 /dev/zero | tr '\0' a >"$OUT/big.json"
expect_deny "enqueue > 64 КіБ" enqueue big.json
head -c 65536 /dev/zero | tr '\0' a >"$OUT/max.json"
run -- enqueue max.json
[[ $rc == 0 ]] && called && ok "enqueue рівно 64 КіБ — проходить" || bad "64 КіБ відхилено: $out"
echo '{}' >"$OUT/.hidden.json"
expect_deny "enqueue прихованого файла" enqueue .hidden.json
mkfifo "$OUT/fifo.json"
expect_deny "enqueue FIFO — не звичайний файл, без зависання" enqueue fifo.json
run ORCH_OWNER_UID=65533 -- enqueue task.json
[[ $rc == 126 ]] && ! called && ok "enqueue чужого файла (власник не той, хто запускає)" || bad "чужий власник: rc=$rc"
mv "$OUT" "$W/outbox.real" && ln -s "$W/outbox.real" "$OUT"
expect_deny "enqueue, коли сама outbox — симлінк" enqueue task.json
rm "$OUT" && mv "$W/outbox.real" "$OUT"

# ─── Шви не діють у копії з libexec ─────────────────────────────────────────
# Справжній /usr/local/libexec тут недоступний; тримаємо форму перевірки статично.
grep -qxF '[[ "$self" == "$LIBEXEC/"* ]] && seams=0' "$Q" &&
  grep -qF 'seams = not os.path.realpath(__file__).startswith(LIBEXEC)' "$R" &&
  ok "шви ORCH_* вимикаються для копії в /usr/local/libexec/a8-orch" || bad "шви не прив'язані до шляху поза libexec"
head -1 "$Q" | grep -qxF '#!/bin/bash -p' && ok "двері під bash -p (BASH_ENV не читається)" || bad "shebang без -p"

# ─── Мутанти ───────────────────────────────────────────────────────────────
mutant() { # mutant <файл: Q|R> <назва> <було> <стало>
  local which="$1" name="$2" from="$3" to="$4" src m
  [[ $which == Q ]] && src="$Q" || src="$R"
  m="$W/mut.$RANDOM"
  python3 - "$src" "$m" "$from" "$to" <<'PY' || { bad "мутант «$name»: текст не знайдено рівно раз"; return; }
import sys
s, d, a, b = sys.argv[1:5]
t = open(s).read()
assert t.count(a) == 1
open(d, "w").write(t.replace(a, b))
PY
  chmod +x "$m"
  local var=ORCH_QUEUE_UNDER_TEST
  [[ $which == R ]] && var=ORCH_READER_UNDER_TEST
  if env "$var=$m" bash "$HERE/orch-queue.test.sh" >/dev/null 2>&1; then
    bad "мутант ВИЖИВ: $name"
  else
    ok "мутанта вбито: $name"
  fi
}
if [[ -z "${ORCH_QUEUE_UNDER_TEST:-}${ORCH_READER_UNDER_TEST:-}" && $fail == 0 ]]; then
  mutant Q "дієслово pause пропускається" '  *) deny "дієслово' '  pause) exec "${T[@]}" pause ;; *) deny "дієслово'
  mutant Q "id без перевірки" '      [[ "$id" =~ $ID_RE ]] || deny' '      true || deny'
  mutant Q "status з аргументами" '    (($# == 0)) || deny "status без аргументів"' '    :'
  mutant Q "enqueue без рідера" '    content="$("$READER" "$1")" || deny' '    content="$(cat -- "$1")" || deny'
  mutant Q "шви діють і в libexec" '[[ "$self" == "$LIBEXEC/"* ]] && seams=0' ':'
  mutant R "підтеки дозволені" 'if parent not in ("", outbox) or not NAME.match(name):' 'if not NAME.match(name):'
  mutant R "симлінк теки дозволено" 'os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)' 'os.O_RDONLY | os.O_DIRECTORY)'
  mutant R "симлінк файла дозволено" 'os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK' 'os.O_RDONLY | os.O_NONBLOCK'
  mutant R "st_nlink не перевіряється" 'if st.st_nlink != 1:' 'if False:'
  mutant R "власник не перевіряється" 'if st.st_uid != owner:' 'if False:'
  mutant R "розмір не обмежено" 'if len(data) > MAX:' 'if False:'
  mutant R "межа читання на 1 байт менша" 'MAX = 64 * 1024' 'MAX = 64 * 1024 - 1'
  mutant R "не лише звичайний файл" 'if not stat.S_ISREG(st.st_mode):' 'if False:'
  mutant R "приховані файли дозволено" 'NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*\Z")' 'NAME = re.compile(r"[A-Za-z0-9.][A-Za-z0-9._-]*\Z")'
fi

[[ $fail == 0 ]] && echo "orch-queue: усі сценарії пройдено" || { echo "orch-queue: є падіння"; exit 1; }
