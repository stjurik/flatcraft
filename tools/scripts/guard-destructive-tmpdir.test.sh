#!/usr/bin/env bash
# guard-destructive-tmpdir.test.sh — регресія 09.12: guard-destructive.test.sh з неіснуючим HOME
# не мусить чіпати теку, з якої його запустили.
#
# ЩО СТАЛОСЯ. Тест хука бере тимчасову теку `mktemp -d "$HOME/…"`. З неіснуючим HOME `mktemp`
# падав, `T` ставало порожнім, `cd ""` лишало тест у теці виклику, і прибирання тесту стерло
# робоче дерево, з якого його запустили (хмарна сесія Архітектора, PR #369).
#
# ЯК ПЕРЕВІРЯЄ. Запуск — у свіжій теці-пісочниці з файлом-маркером (тож навіть якщо захист
# зламано, постраждає лише пісочниця). Справжній тест мусить відмовитись (rc≠0), маркер — цілий.
# Контроль: копія тесту без захисту на тому самому вході стирає маркер — інакше ця перевірка
# нічого б не доводила.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
fail=0
ok() { echo "✓ $1"; }
bad() { echo "✗ $1" >&2; fail=1; }

run_in_sandbox() { # run_in_sandbox <скрипт тесту> → друкує «rc маркер»
  local box rc
  box="$(mktemp -d)" || { echo "x x"; return; }
  echo keep >"$box/marker"
  (cd "$box" && HOME="$box/no-such-home" timeout 120 bash "$1" >/dev/null 2>&1)
  rc=$?
  if [[ -e "$box/marker" ]]; then echo "$rc є"; else echo "$rc нема"; fi
  rm -rf "$box"
}

read -r rc marker <<<"$(run_in_sandbox "$HERE/guard-destructive.test.sh")"
[[ "$rc" != 0 && "$marker" == є ]] && ok "неіснуючий HOME → тест відмовився (rc=$rc), тека виклику ціла" ||
  bad "неіснуючий HOME: rc=$rc, маркер $marker"

C="$(mktemp -d)" || exit 2
trap 'rm -rf "$C"' EXIT
perl -0pe 's/\)" \|\| \{ echo "✗ не вдалося створити[^\n]*\n\[\[ -n "\$T"[^\n]*\n/)"\n/; s/pwd -P\)" \|\| exit 2/pwd -P)"/' \
  "$HERE/guard-destructive.test.sh" >"$C/unguarded.test.sh"
cp "$HERE/guard-destructive.sh" "$C/guard-destructive.sh"
if cmp -s "$C/unguarded.test.sh" "$HERE/guard-destructive.test.sh"; then
  bad "контроль: захист у тесті не знайдено — регулярка застаріла"
else
  read -r rc marker <<<"$(run_in_sandbox "$C/unguarded.test.sh")"
  [[ "$marker" == нема ]] && ok "контроль: без захисту тека виклику стерта — перевірка розрізняє" ||
    bad "контроль: без захисту маркер лишився ($marker) — перевірка нічого не доводить"
fi

((fail)) && exit 1
echo "Усі тести пройдено."
