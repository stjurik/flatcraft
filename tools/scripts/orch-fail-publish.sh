#!/bin/bash
# orch-fail-publish.sh — $SAFE_PUBLISH для fail-classes.sh на A8. Той кличе
#   <скрипт> gh <файл тіла> issue create --title <назва>
#   <скрипт> gh <файл тіла> issue comment <n>
# а `gh` і його логіну на A8 немає: публікують лише двері App. Тіло кладемо в ~/outbox, бо
# двері читають тільки звідти; check-leak для публічного flatcraft роблять вони самі.
# create друкує адресу задачі окремим рядком — саме його шукає fail-classes.sh.
set -uo pipefail
umask 077
PATH=/usr/local/bin:/usr/bin:/bin
LIBEXEC="$(cd "$(dirname "$(readlink -f -- "$0")")" && pwd)"
OUT="$HOME/outbox/fail-case.md"

[[ $# -ge 5 && "$1" == gh && "$3" == issue && -f "$2" ]] || { echo "orch-fail-publish: не той виклик" >&2; exit 2; }
rm -f -- "$OUT" || exit 1
case "$4" in
  create)
    [[ $# == 6 && "$5" == --title ]] || exit 2
    { printf '# %s\n\n' "$6"; cat -- "$2"; } >"$OUT" || exit 1
    doc="$("$LIBEXEC/orch-gh.sh" process-issue fail-case.md </dev/null)" || exit
    jq -er '.html_url' <<<"$doc"
    ;;
  comment)
    [[ $# == 5 ]] || exit 2
    cat -- "$2" >"$OUT" || exit 1
    "$LIBEXEC/orch-gh.sh" comment flatcraft "$5" fail-case.md </dev/null
    ;;
  *) exit 2 ;;
esac
