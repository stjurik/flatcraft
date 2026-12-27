#!/usr/bin/env bash
# agy-call.test.sh — власний тест agy-call.sh. Заглушка agy, без мережі й квот.
#
# Скрипт під тестом береться через AGY_CALL_SH (дефолт — поруч), бо оракул
# приймання підставляє сюди мутанти-обгортки: кожен мусить почервонити цей
# тест. Усі потрібні змінні (AGY, AGY_CALL_LOGS, AGY_CALL_ROOTS) тест
# експортує сам — оракул запускає його з чистим середовищем.
#
# Запуск: tools/scripts/agy-call.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="${AGY_CALL_SH:-$HERE/agy-call.sh}"

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
FAIL=0

mkdir -p "$TMP/bin" "$TMP/logs" "$TMP/wt/docs/promts/inputs"
git init -q "$TMP/wt"
git -C "$TMP/wt" -c user.name=t -c user.email=t@t commit -q --allow-empty -m init

# Заглушка agy: /usage — один рядок TSV; робочий виклик пише лог у форматі
# справжнього agy (ранній «resolved via default», потім «Propagating …» —
# джерело мітки) і за STUB_SCOPE=1 пише файл поза докладеним — межі мають
# зреагувати.
cat >"$TMP/bin/agy" <<'EOS'
#!/usr/bin/env bash
mkdir -p "$STUB_DIR/calls"
n=$(ls "$STUB_DIR/calls" 2>/dev/null | wc -l)
printf '%s\n' "$@" >"$STUB_DIR/calls/$((n + 1))"
if [ "$1" = "-p" ] && [ "$2" = "/usage" ]; then
  printf 'Gemini Models\tWeekly Limit Remaining\t90%%\t2026-11-01T00:00:00Z\n'
  exit 0
fi
model="" log=""
while [ $# -gt 0 ]; do
  case "$1" in
    --model) model="$2"; shift 2 ;;
    --log-file) log="$2"; shift 2 ;;
    *) shift ;;
  esac
done
case "$model" in
  gemini-3.8-flash-high) label="Gemini 3.8 Flash (High)" ;;
  gemini-4-hydrogen-high) label="${STUB_HYDROGEN_LABEL:-Gemini 4 Hydrogen (High)}" ;;
  gemini-4-neon-medium) label="${STUB_NEON_LABEL:-Gemini 4 Neon (Medium)}" ;;
  *) label="Unknown" ;;
esac
{
  echo 'I resolved via default: label="Gemini 3.1 Pro (High)"'
  [ -n "${STUB_NO_PROPAGATE:-}" ] || echo "I Propagating selected model override to backend: label=\"$label\""
} >"$log"
if [ "${STUB_SCOPE:-0}" = 1 ]; then
  echo x >"$STUB_WT/rogue-from-test.txt"
fi
if [ -n "${STUB_APPEND:-}" ]; then
  echo "дописано agy" >>"$STUB_APPEND"
fi
echo "Вердикт: ✅ готово"
EOS
chmod +x "$TMP/bin/agy"

export STUB_DIR="$TMP" STUB_WT="$TMP/wt"
export AGY="$TMP/bin/agy"
export AGY_CALL_LOGS="$TMP/logs"
export AGY_CALL_ROOTS="$TMP"

ctx() { # ctx <ім'я> — створити свіжий файл контексту, надрукувати шлях
  local f="$TMP/wt/docs/promts/inputs/_agy-$1.md"
  printf 'контекст %s\n' "$1" >"$f"
  printf '%s' "$f"
}
calls_n() { ls "$TMP/calls" 2>/dev/null | wc -l | tr -d ' '; }
reset_calls() { rm -rf "$TMP/calls"; }

check() {
  local name="$1" ok="$2"
  if [ "$ok" = 1 ]; then
    echo "✓ $name"
  else
    echo "✗ $name"
    FAIL=1
  fi
}

# 1. Щасливий шлях: rc=0, рівно 4 рядки stdout, рядок журналу є і каже «ok —».
reset_calls
c1="$(ctx happy)"
out="$("$SCRIPT" "$TMP/wt" "$c1" gemini-3.8-flash-high happy1)"
rc=$?
[ "$rc" = 0 ] && ok1=1 || ok1=0
check "happy: rc=0" "$ok1"
[ "$(printf '%s\n' "$out" | wc -l)" = 4 ] && ok2=1 || ok2=0
check "happy: рівно 4 рядки stdout" "$ok2"
row1="$TMP/logs/happy1.row.md"
[ -f "$row1" ] && ok3=1 || ok3=0
check "happy: рядок журналу існує" "$ok3"
if [ -f "$row1" ] && grep -qF 'ok —' "$row1"; then ok4=1; else ok4=0; fi
check "happy: рядок журналу містить «ok —»" "$ok4"

# 1h. Нові моделі (рішення 2026-12-02): Hydrogen і Neon — у таблиці, мітка звіряється.
reset_calls
ch="$(ctx hydro)"
"$SCRIPT" "$TMP/wt" "$ch" gemini-4-hydrogen-high hydro1 >/dev/null 2>&1
[ "$?" = 0 ] && okh=1 || okh=0
check "Hydrogen: модель у таблиці, мітка збіглась → rc=0" "$okh"
cn="$(ctx neon)"
STUB_NEON_LABEL="Gemini 4 Argon (Medium)" "$SCRIPT" "$TMP/wt" "$cn" gemini-4-neon-medium neon1 >/dev/null 2>&1
[ "$?" = 5 ] && okn=1 || okn=0
check "Neon: у лозі мітка іншої моделі → rc=5" "$okn"
cn2="$(ctx neon2)"
"$SCRIPT" "$TMP/wt" "$cn2" gemini-4-neon-medium neon2 >/dev/null 2>&1
[ "$?" = 0 ] && okn2=1 || okn2=0
check "Neon: модель у таблиці, мітка збіглась → rc=0" "$okn2"
# Назва без «4», яку agy пише з 2026-12-23, — та сама модель; у журнал іде стара назва,
# інакше agy-stats-summary.sh порахував би її новою моделлю.
for pair in "HYDROGEN|gemini-4-hydrogen-high|Gemini Hydrogen (High)|Gemini 4 Hydrogen (High)" \
  "NEON|gemini-4-neon-medium|Gemini Neon (Medium)|Gemini 4 Neon (Medium)"; do
  IFS='|' read -r who id short full <<<"$pair"
  ca="$(ctx "alias$who")"
  env "STUB_${who}_LABEL=$short" "$SCRIPT" "$TMP/wt" "$ca" "$id" "alias-${who,,}" >/dev/null 2>&1
  [ "$?" = 0 ] && oka=1 || oka=0
  check "$short: інша назва тієї самої моделі → rc=0" "$oka"
  if grep -qF "| $full |" "$TMP/logs/alias-${who,,}.row.md" 2>/dev/null; then oka=1; else oka=0; fi
  check "$short: у журнал пишеться «$full»" "$oka"
done
# Псевдонім не послаблює звірку: чужа модель, інший рівень чи невідома назва — код 5.
i=0
for bad in "Gemini Hydrogen (High)" "Gemini Neon (High)" "Gemini 5 Neon (Medium)"; do
  i=$((i + 1))
  cb="$(ctx "aliasbad$i")"
  STUB_NEON_LABEL="$bad" "$SCRIPT" "$TMP/wt" "$cb" gemini-4-neon-medium "alias-bad$i" >/dev/null 2>&1
  [ "$?" = 5 ] && okb=1 || okb=0
  check "Neon: у лозі «$bad» → rc=5" "$okb"
done
# Рядка «Propagating …» немає → сумнів іде проти моделі ЗА ЗАМОВЧУВАННЯМ (поле `model` у
# settings.json agy, рішення yurii 2026-09-23), а не запитаної; ідентифікатор — міткою
# (рецензія #342).
printf '{"model":"gemini-4-hydrogen-high"}\n' >"$TMP/agy-settings.json"
cn3="$(ctx neon3)"
AGY_SETTINGS="$TMP/agy-settings.json" STUB_NO_PROPAGATE=1 "$SCRIPT" "$TMP/wt" "$cn3" gemini-4-neon-medium neon3 >/dev/null 2>&1
if grep -qF '| невідомо → Gemini 4 Hydrogen (High) |' "$TMP/logs/neon3.row.md" 2>/dev/null; then okn3=1; else okn3=0; fi
check "без мітки в лозі: «невідомо → <модель за замовчуванням>» міткою, не запитана модель" "$okn3"
cn4="$(ctx neon4)"
AGY_SETTINGS="$TMP/no-such.json" STUB_NO_PROPAGATE=1 "$SCRIPT" "$TMP/wt" "$cn4" gemini-4-neon-medium neon4 >/dev/null 2>&1
if grep -qE '\| невідомо → \|' "$TMP/logs/neon4.row.md" 2>/dev/null && ! grep -qF 'Neon' "$TMP/logs/neon4.row.md"; then okn4=1; else okn4=0; fi
check "налаштувань немає: «невідомо →» без моделі, запитану не підставлено" "$okn4"

# 2. Відмова ДО виклику agy: поганий виклик (не 4 аргументи) → rc=2, agy не викликано.
reset_calls
c2="$(ctx refuse)"
"$SCRIPT" "$TMP/wt" "$c2" gemini-3.8-flash-high >/dev/null 2>&1
rc=$?
[ "$rc" = 2 ] && ok5=1 || ok5=0
check "відмова: rc=2" "$ok5"
[ "$(calls_n)" = 0 ] && ok6=1 || ok6=0
check "відмова: agy жодного разу не викликано" "$ok6"

# 3. Межі порушено: agy пише файл поза докладеним → rc=3, stdout «межі: ПОРУШЕНО»,
#    у рядку журналу — «межі ПОРУШЕНО».
reset_calls
c3="$(ctx scope)"
out3="$(STUB_SCOPE=1 "$SCRIPT" "$TMP/wt" "$c3" gemini-3.8-flash-high scope1 2>&1)"
rc=$?
rm -f "$TMP/wt/rogue-from-test.txt"
[ "$rc" = 3 ] && ok7=1 || ok7=0
check "межі: rc=3" "$ok7"
if printf '%s\n' "$out3" | grep -qF 'межі: ПОРУШЕНО'; then ok8=1; else ok8=0; fi
check "межі: stdout «межі: ПОРУШЕНО»" "$ok8"
row3="$TMP/logs/scope1.row.md"
if [ -f "$row3" ] && grep -qF 'межі ПОРУШЕНО' "$row3"; then ok9=1; else ok9=0; fi
check "межі: рядок журналу містить «межі ПОРУШЕНО»" "$ok9"

# 4. Межі на не-ASCII шляху (рецензія #307): файл з кириличною назвою брудний ДО
#    виклику, agy дописує в нього → rc=3. Без core.quotePath=false git бере шлях у
#    вісімкові лапки, sha_of бачить MISSING і до, і після — зміна непомітна.
reset_calls
printf 'до\n' >"$TMP/wt/тест.md"
git -C "$TMP/wt" add -- "тест.md" && git -C "$TMP/wt" -c user.name=t -c user.email=t@t commit -q -m cyr
printf 'брудний до виклику\n' >>"$TMP/wt/тест.md"
c4="$(ctx cyr)"
STUB_APPEND="$TMP/wt/тест.md" "$SCRIPT" "$TMP/wt" "$c4" gemini-3.8-flash-high cyr1 >/dev/null 2>&1
rc=$?
git -C "$TMP/wt" checkout -q -- "тест.md"
[ "$rc" = 3 ] && ok10=1 || ok10=0
check "межі: дописування в брудний не-ASCII файл → rc=3" "$ok10"

if [ "$FAIL" = 0 ]; then
  echo "Усі тести пройдено"
  exit 0
else
  echo "ТЕСТИ ЧЕРВОНІ"
  exit 1
fi
