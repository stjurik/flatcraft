#!/bin/bash -p
# orch-queue.sh — двері оркестратора до черги A8 з фіксованими дієсловами (S3b′, ADR-044 п.3).
#
# ЧОМУ. На A8 модель кроку працює в пісочниці Claude Code і ключа a8-ctl не бачить
# (S3b). Чергу вона змінює лише через ці двері: вони йдуть поза пісочницею
# (excludedCommands), а allow профілю A8 називає їх абсолютним шляхом у libexec
# (root, модель файл не змінить). Модель бачить дієслова, а не ssh.
#
#   orch-queue.sh status
#   orch-queue.sh enqueue <файл з ~/outbox>    # запис задачі; файл — orch-outbox-read.py
#   orch-queue.sh requeue <id>…
#
# Транспорт: на A8 — `ssh -F /etc/a8/orchestrator-ctl/ssh_config a8-local` (ключ S3a,
# forced-command a8-ctl на боці agent), на T470 (файла немає) — `ssh a8-ctl`. Інших
# дієслів, параметрів ssh і перенаправлень немає; вихід 126 — відмова до будь-якого
# запиту, інакше — код самого a8-ctl.
#
# `bash -p`: BASH_ENV і ENV не читаються. PATH задано тут. Шви ORCH_* — лише для тесту
# і лише коли скрипт лежить НЕ в /usr/local/libexec/a8-orch.
set -euo pipefail
export PATH=/usr/local/bin:/usr/bin:/bin
LIBEXEC=/usr/local/libexec/a8-orch
self="$(realpath -- "$0")"
seams=1
[[ "$self" == "$LIBEXEC/"* ]] && seams=0
seam() { # seam <змінна> <типово> — значення шва лише поза libexec
  if ((seams)) && [[ -n "${!1:-}" ]]; then printf '%s' "${!1}"; else printf '%s' "$2"; fi
}
SSH="$(seam ORCH_SSH /usr/bin/ssh)"
CTL_CONFIG="$(seam ORCH_CTL_CONFIG /etc/a8/orchestrator-ctl/ssh_config)"
READER="$(seam ORCH_OUTBOX_READER "$LIBEXEC/orch-outbox-read.py")"

deny() {
  echo "orch-queue: ВІДХИЛЕНО — $1" >&2
  exit 126
}

if [[ -f "$CTL_CONFIG" ]]; then
  T=("$SSH" -F "$CTL_CONFIG" a8-local)
else
  T=("$SSH" a8-ctl)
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
    # Спершу весь файл — у пам'ять; ssh стартує лише після успішного читання.
    content="$("$READER" "$1")" || deny "файл «$1» не пройшов перевірки outbox"
    printf '%s\n' "$content" | "${T[@]}" enqueue
    ;;
  requeue)
    (($# >= 1)) || deny "requeue <id>…"
    for id in "$@"; do
      [[ "$id" =~ $ID_RE ]] || deny "id «$id» поза [A-Za-z0-9._-]"
    done
    exec "${T[@]}" requeue "$@" </dev/null
    ;;
  *) deny "дієслово «$verb» — лише status, enqueue, requeue" ;;
esac
