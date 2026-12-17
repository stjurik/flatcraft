#!/bin/bash -p
# orch-queue.sh — двері оркестратора до черги A8 з фіксованими дієсловами (S3b′, ADR-044 п.3).
#
# ЧОМУ. На A8 модель кроку працює в пісочниці Claude Code і ключа a8-ctl не бачить
# (S3b). Чергу вона змінює лише через ці двері: вони йдуть поза пісочницею
# (excludedCommands), лежать у libexec (root, модель файл не змінить). Модель бачить
# дієслова, а не ssh. allow на двері з'явиться разом із правилом «цілим рядком» у хуку
# (S3b′-3, рецензія #357, п.2) — до того кожен виклик дверей потребує дозволу.
#
#   orch-queue.sh status
#   orch-queue.sh enqueue <файл з ~/outbox>    # запис задачі; файл — orch-outbox-read.py
#   orch-queue.sh requeue <id>…
#
# Транспорт: на A8 (є /etc/a8/orchestrator-ctl) — `ssh -F <тека>/ssh_config a8-local`
# (ключ S3a, forced-command a8-ctl на боці agent); конфігу там немає — відмова, а не
# тихий шлях T470 (рецензія #357, п.5). На T470 (теки немає) — `ssh a8-ctl`. Інших
# дієслів, параметрів ssh і перенаправлень немає; відмова — 126 до будь-якого запиту,
# без повтору аргументів моделі в повідомленні; інакше — код самого a8-ctl.
#
# `bash -p`: BASH_ENV, ENV і функції з середовища не читаються. PATH — свій; ssh і
# читач стартують з `env -i` (без LD_*, SSH_*, LANG від моделі — рецензія #357, п.7);
# HOME — з passwd, а не від викликача; TMPDIR не читається (рецензія bc3fd80, п.5).
# Шви ORCH_* для тестів діють, лише коли скрипт лежить у /tmp/ (fail closed: копія в
# libexec, симлінк чи bind-mount шлях — швів немає, рецензія #357, п.8).
set -euo pipefail
export PATH=/usr/local/bin:/usr/bin:/bin
# Діапазони [A-Za-z0-9] в ID_RE — байтові, незалежно від локалі викликача (рецензія #357
# на 5f9ea6e, п.2).
export LC_ALL=C
# Чисте середовище (ADR-044 п.5, умова 2). Сигналізатор, не бар'єр: LD_PRELOAD діє ще на
# старті bash, до цього рядка (BASH_ENV і ENV тут не діють завдяки `-p`). Двері не лагодять
# середовище, а відмовляють до ssh. Бар'єр — не пустити змінну в процес: хук (умова 1) і
# проба S3f (рецензія #377, п. I).
for _v in $(compgen -e); do
  case "$_v" in
    LD_* | BASH_ENV | ENV | PYTHON* | GIT_*)
      if [[ -n "${!_v}" ]]; then
        echo "orch-queue: ВІДХИЛЕНО — середовище з LD_*, BASH_ENV, ENV, PYTHON* чи GIT_*" >&2
        exit 126
      fi
      ;;
  esac
done
unset _v
self="$(realpath -- "$0")"
seams=0
[[ "$self" == /tmp/* ]] && seams=1
seam() { # seam <змінна> <типово> — значення шва лише для копії в /tmp
  if ((seams)) && [[ -n "${!1:-}" ]]; then printf '%s' "${!1}"; else printf '%s' "$2"; fi
}
SSH="$(seam ORCH_SSH /usr/bin/ssh)"
CTL_DIR="$(seam ORCH_CTL_DIR /etc/a8/orchestrator-ctl)"
READER="$(seam ORCH_OUTBOX_READER /usr/local/libexec/a8-orch/orch-outbox-read.py)"
TMP_DIR="$(seam ORCH_TMP /tmp)"
HOME_DIR="$(seam ORCH_HOME "$(getent passwd "$EUID" | cut -d: -f6)")"
CLEAN_ENV=(env -i PATH=/usr/bin:/bin HOME="${HOME_DIR:-/nonexistent}" LANG=C.UTF-8)
((seams)) && CLEAN_ENV+=(SSH_LOG="${SSH_LOG:-}" ORCH_OUTBOX="${ORCH_OUTBOX:-}" ORCH_OWNER_UID="${ORCH_OWNER_UID:-}" READER_LOG="${READER_LOG:-}")

deny() {
  echo "orch-queue: ВІДХИЛЕНО — $1" >&2
  exit 126
}

if [[ -d "$CTL_DIR" ]]; then
  [[ -f "$CTL_DIR/ssh_config" ]] || deny "на A8 немає конфігу дверей $CTL_DIR/ssh_config"
  T=("${CLEAN_ENV[@]}" "$SSH" -F "$CTL_DIR/ssh_config" a8-local)
else
  T=("${CLEAN_ENV[@]}" "$SSH" a8-ctl)
fi
ID_RE='^[A-Za-z0-9][A-Za-z0-9._-]*$'

verb="${1:-}"
(($#)) && shift
case "$verb" in
  status)
    (($# == 0)) || deny "status без аргументів"
    exec "${T[@]}" status </dev/null
    ;;
  enqueue)
    (($# == 1)) || deny "enqueue <файл з outbox> — рівно один аргумент"
    # Байт у байт (рецензія #357, п.4): читач пише у тимчасовий файл, ssh бере stdin з
    # нього. ssh стартує лише після успішного й непорожнього читання. Файл відкрито двома
    # дескрипторами й одразу видалено (рецензія bc3fd80, пп.4–5): шляху, через який його
    # можна підмінити між читачем і ssh, немає, і після дверей нічого не лишається.
    tmp="$(mktemp "$TMP_DIR/orch-queue.XXXXXX")"
    exec 3>"$tmp" 4<"$tmp"
    rm -f -- "$tmp"
    # stderr читача — лише загальні причини, без імені файла (рецензія bc3fd80, п.1).
    "${CLEAN_ENV[@]}" "$READER" "$1" >&3 || deny "файл не пройшов перевірки outbox"
    exec 3>&-
    [[ -s /dev/fd/4 ]] || deny "файл порожній"
    "${T[@]}" enqueue <&4
    ;;
  requeue)
    (($# >= 1)) || deny "requeue <id>…"
    for id in "$@"; do
      [[ "$id" =~ $ID_RE ]] || deny "id поза [A-Za-z0-9._-]"
    done
    exec "${T[@]}" requeue "$@" </dev/null
    ;;
  *) deny "дієслово — лише status, enqueue, requeue" ;;
esac
