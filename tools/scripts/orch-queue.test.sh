#!/usr/bin/env bash
# orch-queue.test.sh — двері оркестратора до черги (orch-queue.sh) і читання файла з
# outbox (orch-outbox-read.py), S3b′, ADR-044 п.3.
#
# СПРАВЖНЄ: обидва скрипти з репозиторію, запущені НАПРЯМУ (за шебангом — так їх кличе
# Claude Code, і так діють `bash -p` і `python3 -I`). Копії лежать у /tmp: лише там
# скрипти беруть шви ORCH_*. ПІДМІНЕНО: ssh — заглушка, що пише argv, stdin і своє
# середовище у файли (чи ssh взагалі викликали — головне питання кожної відмови);
# outbox — тимчасова тека. Порожній HOME, cwd поза клоном: скрипти libexec не читають
# файлів клону. Наприкінці — мутанти: кожна перевірка тримається хоч одним сценарієм.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
SRC_Q="${ORCH_QUEUE_UNDER_TEST:-$HERE/orch-queue.sh}"
SRC_R="${ORCH_READER_UNDER_TEST:-$HERE/orch-outbox-read.py}"
fail=0
W="$(mktemp -d /tmp/orch-queue-test.XXXXXX)"
NT=""
trap 'rm -rf "$W" ${NT:+"$NT"}' EXIT
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
  [[ -z "${ORCH_QUEUE_UNDER_TEST:-}${ORCH_READER_UNDER_TEST:-}" ]] || exit 1
}

mkdir -p "$W/bin" "$W/outbox" "$W/home" "$W/etc" "$W/evilbin" "$W/evilpy" "$W/tmp"
Q="$W/orch-queue.sh"
R="$W/orch-outbox-read.py"
cp "$SRC_Q" "$Q" && cp "$SRC_R" "$R" && chmod 755 "$Q" "$R"
cat >"$W/bin/ssh" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"$SSH_LOG.argv"
env >"$SSH_LOG.env"
cat >"$SSH_LOG.stdin"
echo "черга: stub"
EOF
chmod +x "$W/bin/ssh"
# Заглушка читача — лише щоб побачити, з яким середовищем двері його запускають.
cat >"$W/bin/reader" <<'EOF'
#!/usr/bin/env bash
env >"$READER_LOG"
cat -- "$ORCH_OUTBOX/$1"
EOF
chmod +x "$W/bin/reader"
PASSWD_HOME="$(getent passwd "$(id -u)" | cut -d: -f6)"
: >"$W/etc/ssh_config"
OUT="$W/outbox"

run() { # run [ENV=…]… -- аргументи → $rc, $out; лог ssh у $W/ssh.*
  local envs=()
  while [[ "$1" != -- ]]; do envs+=("$1"); shift; done
  shift
  rm -f "$W/ssh.argv" "$W/ssh.stdin" "$W/ssh.env"
  out="$(cd / && env -i PATH=/usr/bin:/bin HOME="$W/home" SSH_LOG="$W/ssh" \
    ORCH_SSH="$W/bin/ssh" ORCH_CTL_DIR="$W/etc" ORCH_OUTBOX="$OUT" \
    ORCH_OUTBOX_READER="$R" ORCH_TMP="$W/tmp" "${envs[@]}" "$Q" "$@" 2>&1 </dev/null)"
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

# ─── Умова 2: чисте середовище дверей (ADR-044 п.5) ─────────────────────────
# Маркер-бібліотека для умови 2: конструктор пише рядок у $MARK_FILE — доказ, що LD_PRELOAD
# справді завантажився; двері після цього мусять відмовити, нічого не зробивши.
build_marker() { # build_marker <шлях.so> — 0, якщо зібрано
  command -v cc >/dev/null || return 1
  printf '%s\n' '#include <stdio.h>' '#include <stdlib.h>' \
    '__attribute__((constructor)) static void m(void){const char*p=getenv("MARK_FILE");if(p){FILE*f=fopen(p,"a");if(f){fputs("loaded\n",f);fclose(f);}}}' |
    cc -shared -fPIC -o "$1" -x c - 2>/dev/null
}
for kv in LD_PRELOAD=/nonexistent.so PYTHONPATH=/tmp GIT_DIR=/tmp/x ENV=/tmp/x; do
  run "$kv" -- status
  [[ $rc == 126 ]] && ! called && ok "середовище з ${kv%%=*} → 126, ssh не викликано" || bad "середовище ${kv%%=*}: rc=$rc $out"
done
run LD_LIBRARY_PATH= PYTHONPATH= GIT_DIR= -- status
[[ $rc == 0 ]] && called && ok "порожні LD_LIBRARY_PATH, PYTHONPATH, GIT_DIR — не відмова (рецензія #377, G)" ||
  bad "порожні змінні: rc=$rc $out"
printf 'echo ran >>"%s"\n' "$W/bashenv.log" >"$W/bashenv.sh"
run BASH_ENV="$W/bashenv.sh" -- status
[[ $rc == 126 ]] && ! called && [[ ! -e "$W/bashenv.log" ]] &&
  ok "BASH_ENV → 126; сам файл не виконано (bash -p)" || bad "BASH_ENV: rc=$rc $(cat "$W/bashenv.log" 2>/dev/null) $out"
if build_marker "$W/marker.so"; then
  run LD_PRELOAD="$W/marker.so" MARK_FILE="$W/marker.log" -- status
  [[ $rc == 126 ]] && ! called && [[ -s "$W/marker.log" ]] &&
    ok "LD_PRELOAD з маркер-бібліотекою: завантажилась, але двері — 126 без ssh" || bad "маркер: rc=$rc $out"
else
  echo "· LD_PRELOAD з маркер-бібліотекою — пропущено (немає cc)"
fi

# ─── Дозволене ─────────────────────────────────────────────────────────────
run -- status
[[ $rc == 0 && "$(argv)" == "-F $W/etc/ssh_config a8-local status" ]] &&
  ok "status на A8 — ssh -F <конфіг дверей> a8-local status" || bad "status: rc=$rc argv=$(called && argv) $out"
run ORCH_CTL_DIR="$W/none" -- status
[[ $rc == 0 && "$(argv)" == "a8-ctl status" ]] && ok "status на T470 (теки дверей немає) — ssh a8-ctl status" ||
  bad "T470: argv=$(called && argv)"
mkdir -p "$W/etc-empty"
run ORCH_CTL_DIR="$W/etc-empty" -- status
[[ $rc == 126 ]] && ! called && ok "A8 без конфігу дверей — відмова, а не тихий шлях T470" || bad "без конфігу: rc=$rc $(called && argv)"
printf '{"id":"t-1"}' >"$OUT/task.json"
run -- enqueue task.json
[[ $rc == 0 && "$(argv)" == "-F $W/etc/ssh_config a8-local enqueue" ]] && cmp -s "$OUT/task.json" "$W/ssh.stdin" &&
  ok "enqueue <ім'я> — вміст файла з outbox у stdin ssh байт у байт" || bad "enqueue: rc=$rc argv=$(called && argv)"
printf 'a\0b\n\n\n' >"$OUT/bytes.json"
run -- enqueue bytes.json
called && cmp -s "$OUT/bytes.json" "$W/ssh.stdin" && ok "enqueue — NUL і кінцеві переноси не губляться" ||
  bad "enqueue змінив байти: $(od -c "$W/ssh.stdin" 2>/dev/null | head -2)"
run -- enqueue "$OUT/task.json"
[[ $rc == 0 ]] && called && ok "enqueue <outbox>/<ім'я> — теж" || bad "enqueue повним шляхом: $out"
run -- requeue a1 b-2.x
[[ $rc == 0 && "$(argv)" == "-F $W/etc/ssh_config a8-local requeue a1 b-2.x" ]] && ok "requeue кількох id" || bad "requeue: $(called && argv)"
# LD_PRELOAD тепер — відмова ще до ssh (умова 2, вище); тут — решта середовища моделі.
run FROM_MODEL=1 -- status
called && ! grep -q '^FROM_MODEL=' "$W/ssh.env" && ok "ssh стартує з чистим середовищем (env -i)" ||
  bad "середовище моделі дійшло до ssh: $(grep -E 'FROM_MODEL' "$W/ssh.env" 2>/dev/null)"

run ORCH_CTL_DIR="$W/none" FROM_MODEL=1 -- status
called && ! grep -q '^FROM_MODEL=' "$W/ssh.env" && ok "T470: ssh теж з чистим середовищем" || bad "T470: середовище моделі дійшло до ssh"
run HOME=/from-model -- status
called && grep -qx "HOME=$PASSWD_HOME" "$W/ssh.env" && ok "HOME для ssh — з passwd, не від викликача" ||
  bad "HOME для ssh: $(grep '^HOME=' "$W/ssh.env" 2>/dev/null)"
run ORCH_OUTBOX_READER="$W/bin/reader" READER_LOG="$W/reader.env" FROM_MODEL=1 -- enqueue task.json
[[ -f "$W/reader.env" ]] && ! grep -q '^FROM_MODEL=' "$W/reader.env" && ok "читач стартує з чистим середовищем (env -i)" ||
  bad "середовище моделі дійшло до читача"
run TMPDIR="$OUT" -- enqueue task.json
run -- enqueue nonexistent.json
leftover=("$W"/tmp/* "$OUT"/orch-queue.*)
[[ ! -e "${leftover[0]}" && ! -e "${leftover[1]}" ]] && ok "після enqueue (успіх і відмова) тимчасових файлів не лишається; TMPDIR не діє" ||
  bad "лишились тимчасові файли: ${leftover[*]}"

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
expect_deny "requeue: перевіряється кожен id, не лише перший" requeue ok "a;b"
expect_deny "enqueue без файла" enqueue
expect_deny "enqueue з двома аргументами" enqueue task.json x
run -- "secret-\$(cat key)"
[[ $rc == 126 && "$out" != *secret* ]] && ok "відмова не повторює аргументи моделі" || bad "відмова луною: $out"
for a in "enqueue secretA.json" "enqueue ../secretB" "requeue ok secretC;x"; do
  # shellcheck disable=SC2086 # аргументи навмисно розбиваються на слова
  run -- $a
  [[ $rc == 126 && "$out" != *secret* ]] && ok "відмова «${a%% *}» не повторює аргументи моделі (і читач теж)" ||
    bad "луна в «$a»: $out"
done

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
[[ $rc == 0 ]] && called && cmp -s "$OUT/max.json" "$W/ssh.stdin" && ok "enqueue рівно 64 КіБ — проходить цілим" || bad "64 КіБ: $out"
: >"$OUT/empty.json"
expect_deny "enqueue порожнього файла" enqueue empty.json
echo '{}' >"$OUT/.hidden.json"
expect_deny "enqueue прихованого файла" enqueue .hidden.json
printf '{}' >"$OUT/nl.json"$'\n'
expect_deny "enqueue імені з переносом рядка в кінці" enqueue "nl.json"$'\n'
mkfifo "$OUT/fifo.json"
expect_deny "enqueue FIFO без письменника — не звичайний файл, без зависання" enqueue fifo.json
# FIFO з даними: тримаємо його відкритим на запис, щоб у ньому були байти — тоді
# відмову дає саме перевірка «звичайний файл», а не «порожній».
# Дані в каналі, письменника вже немає (fd 8 — лише читання — тримає канал живим), тож
# читач дочитає до кінця без EAGAIN, і відмову дасть саме перевірка «звичайний файл».
exec 9<>"$OUT/fifo.json"
exec 8<"$OUT/fifo.json"
printf '{"fifo":1}' >&9
exec 9>&-
expect_deny "enqueue FIFO з даними — не звичайний файл" enqueue fifo.json
exec 8<&-
run ORCH_OWNER_UID=65533 -- enqueue task.json
[[ $rc == 126 ]] && ! called && ok "enqueue чужого файла (власник не той, хто запускає)" || bad "чужий власник: rc=$rc"
mv "$OUT" "$W/outbox.real" && ln -s "$W/outbox.real" "$OUT"
expect_deny "enqueue, коли сама outbox — симлінк" enqueue task.json
rm "$OUT" && mv "$W/outbox.real" "$OUT"

# ─── Самозахист: bash -p, PATH, python -I, шви лише в /tmp ──────────────────
printf 'touch %q\n' "$W/bash_env.ran" >"$W/benv"
run BASH_ENV="$W/benv" -- status
[[ ! -e "$W/bash_env.ran" ]] && ok "bash -p: BASH_ENV не виконується" || bad "BASH_ENV виконано"
printf '#!/bin/sh\ntouch %q\nexec /usr/bin/realpath "$@"\n' "$W/path.ran" >"$W/evilbin/realpath"
chmod +x "$W/evilbin/realpath"
run PATH="$W/evilbin:/usr/bin:/bin" -- status
[[ ! -e "$W/path.ran" ]] && ok "PATH моделі не діє — свій PATH до першої команди" || bad "realpath з PATH моделі виконано"
printf 'open("%s", "w").close()\nraise ImportError("evil")\n' "$W/python.ran" >"$W/evilpy/re.py"
(cd / && PYTHONPATH="$W/evilpy" ORCH_OUTBOX="$OUT" "$R" task.json >/dev/null 2>&1)
[[ ! -e "$W/python.ran" ]] && ok "python -I: PYTHONPATH моделі не діє" || bad "re.py з PYTHONPATH виконано"
NT="$(mktemp -d "${HOME:-/root}/.orch-queue-nontmp.XXXXXX")"
cp "$SRC_Q" "$NT/orch-queue.sh" && chmod 755 "$NT/orch-queue.sh"
rm -f "$W/ssh.argv"
(cd / && env -i PATH=/usr/bin:/bin HOME="$W/home" SSH_LOG="$W/ssh" ORCH_SSH="$W/bin/ssh" ORCH_CTL_DIR="$W/etc" \
  timeout 30 "$NT/orch-queue.sh" status >/dev/null 2>&1 </dev/null)
! called && ok "поза /tmp шви ORCH_* вимкнено — заглушку ssh не викликано (fail closed)" || bad "шви діють поза /tmp"
cp "$SRC_R" "$NT/orch-outbox-read.py" && chmod 755 "$NT/orch-outbox-read.py"
(cd / && ORCH_OUTBOX="$OUT" "$NT/orch-outbox-read.py" task.json >/dev/null 2>&1)
[[ $? != 0 ]] && ok "читач поза /tmp ігнорує ORCH_OUTBOX (fail closed)" || bad "читач узяв файл з ORCH_OUTBOX поза /tmp"

# ─── Мутанти ───────────────────────────────────────────────────────────────
mutant() { # mutant <файл: Q|R> <назва> <було> <стало>
  local which="$1" name="$2" from="$3" to="$4" src m
  [[ $which == Q ]] && src="$SRC_Q" || src="$SRC_R"
  m="$W/mut.$RANDOM"
  python3 - "$src" "$m" "$from" "$to" <<'PY' || { bad "мутант «$name»: текст не знайдено рівно раз"; return; }
import sys
s, d, a, b = sys.argv[1:5]
t = open(s).read()
assert t.count(a) == 1
open(d, "w").write(t.replace(a, b))
PY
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
  mutant Q "двері без перевірки середовища" '      if [[ -n "${!_v}" ]]; then' '      if false; then'
  mutant Q "середовище: і порожні змінні" '      if [[ -n "${!_v}" ]]; then' '      if true; then'
  mutant Q "середовище: лише LD_*" '    LD_* | BASH_ENV | ENV | PYTHON* | GIT_*)' '    LD_*)'
  mutant Q "середовище: без GIT_*" '    LD_* | BASH_ENV | ENV | PYTHON* | GIT_*)' '    LD_* | BASH_ENV | ENV | PYTHON*)'
  mutant Q "id без перевірки" '      [[ "$id" =~ $ID_RE ]] || deny' '      true || deny'
  mutant Q "перевірка лише першого id" '    for id in "$@"; do' '    for id in "$1"; do'
  mutant Q "status з аргументами" '    (($# == 0)) || deny "status без аргументів"' '    :'
  mutant Q "enqueue без рідера" '    "${CLEAN_ENV[@]}" "$READER" "$1" >&3 || deny' '    cat -- "$1" >&3 || deny'
  mutant Q "порожній файл іде в чергу" '    [[ -s /dev/fd/4 ]] || deny "файл порожній"' '    :'
  mutant Q "байти через змінну" '    "${T[@]}" enqueue <&4' '    c="$(cat <&4)"; printf "%s\n" "$c" | "${T[@]}" enqueue'
  mutant Q "читач без env -i" '    "${CLEAN_ENV[@]}" "$READER" "$1" >&3' '    "$READER" "$1" >&3'
  mutant Q "T470 без env -i" '  T=("${CLEAN_ENV[@]}" "$SSH" a8-ctl)' '  T=("$SSH" a8-ctl)'
  mutant Q "HOME від викликача" 'HOME="${HOME_DIR:-/nonexistent}"' 'HOME="${HOME:-/nonexistent}"'
  mutant Q "тимчасовий файл не видаляється" $'    rm -f -- "$tmp"\n' ''
  mutant Q "відмова requeue луною" 'deny "id поза [A-Za-z0-9._-]"' 'deny "id «$id» поза [A-Za-z0-9._-]"'
  mutant R "читач повторює аргумент" "refuse(f\"аргумент — не ім'я" "refuse(f\"«{arg}» — не ім'я"
  mutant R "читач повторює назву файла" 'refuse(f"файл: {e.strerror}' 'refuse(f"{name}: {e.strerror}'
  mutant Q "без конфігу на A8 — шлях T470" '  [[ -f "$CTL_DIR/ssh_config" ]] || deny' '  [[ -f "$CTL_DIR/ssh_config" ]] || true'
  mutant Q "шви діють будь-де" '[[ "$self" == /tmp/* ]] && seams=1' 'seams=1'
  mutant Q "без -p у шебангу" '#!/bin/bash -p' '#!/bin/bash'
  mutant Q "без свого PATH" 'export PATH=/usr/local/bin:/usr/bin:/bin' ':'
  mutant Q "ssh без env -i" '  T=("${CLEAN_ENV[@]}" "$SSH" -F' '  T=(env "$SSH" -F'
  mutant Q "відмова луною" '  *) deny "дієслово — лише status, enqueue, requeue" ;;' '  *) deny "дієслово «$verb»" ;;'
  mutant R "підтеки дозволені" 'if parent not in ("", outbox) or not NAME.match(name):' 'if not NAME.match(name):'
  mutant R "симлінк теки дозволено" 'os.O_RDONLY | os.O_DIRECTORY | os.O_NOFOLLOW)' 'os.O_RDONLY | os.O_DIRECTORY)'
  mutant R "симлінк файла дозволено" 'os.O_RDONLY | os.O_NOFOLLOW | os.O_NONBLOCK' 'os.O_RDONLY | os.O_NONBLOCK'
  mutant R "st_nlink не перевіряється" 'if st.st_nlink != 1:' 'if False:'
  mutant R "власник не перевіряється" 'if st.st_uid != owner:' 'if False:'
  mutant R "розмір не обмежено" 'if len(data) > MAX:' 'if False:'
  mutant R "межа читання на 1 байт менша" 'MAX = 64 * 1024' 'MAX = 64 * 1024 - 1'
  mutant R "не лише звичайний файл" 'if not stat.S_ISREG(st.st_mode):' 'if False:'
  mutant R "приховані файли дозволено" 'NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*\Z")' 'NAME = re.compile(r"[A-Za-z0-9.][A-Za-z0-9._-]*\Z")'
  mutant R "\$ замість \\Z (перенос рядка в імені)" 'NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*\Z")' 'NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]*$")'
  mutant R "без -I у шебангу" '#!/usr/bin/python3 -I' '#!/usr/bin/python3'
  mutant R "шви діють будь-де" 'seams = os.path.realpath(__file__).startswith("/tmp/")' 'seams = True'
fi

[[ $fail == 0 ]] && echo "orch-queue: усі сценарії пройдено" || { echo "orch-queue: є падіння"; exit 1; }
