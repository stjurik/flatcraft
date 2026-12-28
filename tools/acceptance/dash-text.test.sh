#!/usr/bin/env bash
# dash-text.test.sh — тест приймання текстового вигляду пульта (П-7 спринту 22.12, смуга Gemini).
#
# ЩО ДОВОДИТЬ. tools/scripts/dash-text.sh перетворює знімок пульта на Markdown, який можна
# читати з телефона: порядок розділів сталий, застаріле чи невиміряне ніколи не зелене, видно,
# до якого часу текст чинний, а чужий текст зі знімка не стає розміткою, посиланням чи згадкою.
#
# ЧОГО НЕ ДОВОДИТЬ. Що текст хтось публікує: це окрема задача (#459). І що збирачі дають саме такі
# дані: форму полів узято з постановок #166, #378, #436 і #456.
#
# Правити цей файл виконавцю задачі заборонено (orchestrator-autonomy.md §8 п.1).
#
# Запуск: bash tools/acceptance/dash-text.test.sh  (вихід 0 — прийнято)
# Для мутантів зразка: DASH_TEXT_UNDER_TEST — скрипт.
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SCRIPT="${DASH_TEXT_UNDER_TEST:-$ROOT/tools/scripts/dash-text.sh}"
fail=0
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
}
for c in jq node; do
  command -v "$c" >/dev/null || {
    echo "✗ немає $c"
    exit 2
  }
done
if [[ ! -r "$SCRIPT" ]]; then
  echo "✗ немає tools/scripts/dash-text.sh"
  echo "НЕ прийнято."
  exit 1
fi

T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT
export TZ=UTC
NOW=2026-12-22T12:05:00Z
Z=$'\xe2\x80\x8b' # невидимий пробіл U+200B: байтами, бо \u у локалі C не працює

run() { # run <знімок> [зараз] → OUT, ERR, RC
  OUT="$(timeout 20 bash "$SCRIPT" --now "${2:-$NOW}" "$1" 2>"$T/err")"
  RC=$?
  ERR="$(<"$T/err")"
}
has() { # has <назва> <текст> <рядок>…
  local s miss=""
  for s in "${@:3}"; do grep -qF -- "$s" <<<"$2" || miss+=" «$s»"; done
  if [[ -n "$2" && -z "$miss" ]]; then ok "$1"; else bad "$1 — немає$miss"; fi
}
hasnt() { # hasnt <назва> <текст> <рядок>…
  local s got=""
  for s in "${@:3}"; do grep -qF -- "$s" <<<"$2" && got+=" «$s»"; done
  if [[ -n "$2" && -z "$got" ]]; then ok "$1"; else bad "$1 — зайве$got (або порожньо)"; fi
}
line() { # line <назва> <текст> <рядок цілком>
  if grep -qxF -- "$3" <<<"$2"; then ok "$1"; else bad "$1 — немає рядка «$3»"; fi
}
sec() { # sec <заголовок> → текст розділу з OUT: від «## <заголовок> — » до наступного «## »
  awk -v h="## $1 — " 'index($0, "## ") == 1 {f = (index($0, h) == 1)} f' <<<"$OUT"
}

# ─── Базовий знімок: порядок розділів навмисно інший, ніж у тексті ──────────
cat >"$T/base.json" <<'JSON'
{"collected_at": "2026-12-22T12:00:00Z", "sections": [
 {"schema_version": 1, "section": "trend", "title": "Продукт і процес", "source": "s", "collected_at": "2026-12-22T12:00:00Z",
  "interval_s": 3600, "status": "ok", "origin": "measured", "data": {"weeks": [{"product": 987}]}},
 {"schema_version": 1, "section": "quotas", "title": "Квоти ШІ", "source": "s", "collected_at": "2026-12-22T12:00:00Z",
  "interval_s": 3600, "status": "ok", "origin": "measured", "data": {"pools": [
   {"pool": "Gemini", "window": "week", "remaining_pct": 92, "used_pct": 8, "reset_at": "2026-12-28T22:30:00Z", "elapsed_pct": 60, "pace": "under"},
   {"pool": "Claude", "window": "week", "remaining_pct": 7, "used_pct": 93, "reset_at": "2026-12-30T08:00:00Z", "elapsed_pct": 40, "pace": "over"},
   {"pool": "Other", "window": "week", "remaining_pct": 55, "used_pct": 45, "reset_at": null, "elapsed_pct": 45, "pace": "on"},
   {"pool": "Gemini", "window": "5h", "remaining_pct": 71, "used_pct": 29, "reset_at": "2026-12-22T13:15:00Z"}]}},
 {"schema_version": 1, "section": "a8", "title": "A8 зараз", "source": "s", "collected_at": "2026-12-22T11:58:00Z",
  "interval_s": 900, "status": "ok", "origin": "measured", "data": {"checks": [
   {"id": "work", "title": "Черга", "state": "ok", "note": "взято 3 з 12", "at": null},
   {"id": "tick", "title": "Таймер", "state": "warn", "note": "запізнився", "at": null},
   {"id": "last_run", "title": "Прогін", "state": "down", "note": "упав", "at": null},
   {"id": "disk", "title": "Диск", "state": "not_measured", "note": "без відповіді", "at": null}],
   "queue": {"running": [{"id": "now-4", "executor": "gemini", "since": null}],
    "waiting": [{"id": "hot-1", "executor": "gemini", "since": null, "urgent": true},
                {"id": "beta-2", "executor": "claude", "since": null, "urgent": false},
                {"id": "alpha-3", "executor": "claude", "since": null, "urgent": false}],
    "failed": 47, "rejected": 0}}},
 {"schema_version": 1, "section": "state", "title": "Стан: чи працює система", "source": "s", "collected_at": "2026-12-22T12:00:00Z",
  "interval_s": 900, "status": "ok", "origin": "measured", "data": {"checks": [
   {"id": "ci", "title": "CI", "state": "ok", "note": "коміт abcdef12", "at": null, "url": null}]}},
 {"schema_version": 1, "section": "inbox", "title": "Чекає на вас", "source": "s", "collected_at": "2026-12-22T12:00:00Z",
  "interval_s": 900, "status": "ok", "origin": "measured", "data": {"items": [
   {"class": 1, "kind": "pr", "number": 101, "title": "Перший", "why": "розблоковує", "url": "https://github.com/stjurik/flatcraft/pull/101"},
   {"class": 5, "kind": "record", "number": 54, "title": "Другий", "why": "ручний крок", "url": "https://github.com/stjurik/hart-inbox/issues/54"},
   {"class": 6, "kind": "pr", "number": 102, "title": "Чужий", "why": "CI іде", "url": "https://github.com/stjurik/flatcraft/pull/102"},
   {"class": 6, "kind": "pr", "number": 103, "title": "Іще чужий", "why": "чернетка", "url": "https://github.com/stjurik/flatcraft/pull/103"}]}}
]}
JSON
B="$T/base.json"
mod() { jq "$1" "$B" >"$T/m.json"; } # mod <jq> → $T/m.json
SEC='(.sections[] | select(.section == $k))'
modk() { jq --arg k "$1" "$SEC |= ($2)" "$B" >"$T/m.json"; } # modk <розділ> <jq>

# ─── 1. Шапка і порядок ─────────────────────────────────────────────────────
run "$B"
if [[ $RC -eq 0 && -z "$ERR" ]]; then ok "знімок прочитано: код 0, stderr порожній"; else bad "код $RC, stderr «$ERR»"; fi
if [[ "${OUT%%$'\n'*}" == "# Пульт розробки" ]]; then ok "перший рядок — назва"; else bad "перший рядок «${OUT%%$'\n'*}»"; fi
# Найраніше застаріває A8: 11:58 + 3 × 15 хв = 12:43 UTC = 14:43 Київ.
line "шапка: зібрано й чинне до — за Києвом" "$OUT" "Зібрано 22.12 о 14:00, чинне до 22.12 о 14:43 (Київ). Пізніше все нижче застаріле."
got="$(grep '^## ' <<<"$OUT")"
want='## Чекає на вас — ✅ дані свіжі
## Стан: чи працює система — ✅ дані свіжі
## A8 зараз — ✅ дані свіжі
## Квоти ШІ — ✅ дані свіжі
## Продукт і процес — ✅ дані свіжі'
if [[ "$got" == "$want" ]]; then ok "порядок розділів і стан словами"; else bad "заголовки: $got"; fi
FIRST="$OUT"
run "$B"
if [[ -n "$OUT" && "$OUT" == "$FIRST" ]]; then ok "той самий знімок — той самий текст"; else bad "два прогони дали різний текст"; fi
OUT="$(TZ=Asia/Tokyo timeout 20 bash "$SCRIPT" --now "$NOW" "$B" 2>/dev/null)"
if [[ -n "$OUT" && "$OUT" == "$FIRST" ]]; then ok "часовий пояс машини не впливає"; else bad "з іншим TZ текст інший"; fi
jq '(.. | strings) |= gsub("2026-12-22T"; "2026-07-22T")' "$B" >"$T/m.json"
run "$T/m.json" 2026-07-22T12:05:00Z
has "літній час Києва" "$OUT" "Зібрано 22.07 о 15:00, чинне до 22.07 о 15:43 (Київ)"

# ─── 2. Розділи ─────────────────────────────────────────────────────────────
run "$B"
S="$(sec "Чекає на вас")"
line "вхідні: перший, з посиланням і причиною" "$S" "1. [Перший](https://github.com/stjurik/flatcraft/pull/101) — розблоковує"
line "вхідні: другий, запис hart-inbox" "$S" "2. [Другий](https://github.com/stjurik/hart-inbox/issues/54) — ручний крок"
line "вхідні: чуже — лише числом" "$S" "Чекає не на вас: 2"
hasnt "вхідні: чужі рядки не перелічено" "$S" "ужий"
S="$(sec "Стан: чи працює система")"
line "стан: рядок" "$S" "- ✅ **CI** — працює: коміт abcdef12"
S="$(sec "A8 зараз")"
line "A8: ok" "$S" "- ✅ **Черга** — працює: взято 3 з 12"
line "A8: warn" "$S" "- ⚠️ **Таймер** — увага: запізнився"
line "A8: down" "$S" "- ❌ **Прогін** — не працює: упав"
line "A8: not_measured" "$S" "- ▫️ **Диск** — не виміряно: без відповіді"
line "A8: виконується" "$S" "- Виконується: now-4"
line "A8: чекають, порядок збережено" "$S" "- Чекають: hot-1 (терміново), beta-2, alpha-3"
line "A8: упало" "$S" "- Упало: 47"
S="$(sec "Квоти ШІ")"
line "квоти: згорить" "$S" "- **Gemini**, тиждень: лишилось 92%, скидання 29.12 о 00:30 — витрата відстає, частина згорить"
line "квоти: скінчиться" "$S" "- **Claude**, тиждень: лишилось 7%, скидання 30.12 о 10:00 — скінчиться раніше скидання"
line "квоти: рівно, скидання невідоме" "$S" "- **Other**, тиждень: лишилось 55%, скидання невідоме — витрата рівна"
line "квоти: 5 годин без темпу" "$S" "- **Gemini**, 5 годин: лишилось 71%, скидання 22.12 о 15:15"
S="$(sec "Продукт і процес")"
line "інший розділ: відсилання на сторінку" "$S" "Подробиці — на сторінці пульта."
hasnt "інший розділ: сирих даних немає" "$S" "987" "weeks"
modk trend '.section = "newone" | .title = "Новий" | .data.checks = [{id: "x", title: "Рядок", state: "ok", note: "є"}]'
run "$T/m.json"
line "невідомий розділ із checks показує рядки" "$(sec Новий)" "- ✅ **Рядок** — працює: є"

# ─── 3. Чесність ────────────────────────────────────────────────────────────
run "$B" 2026-12-22T12:43:00Z
has "рівно на межі — ще свіже" "$(sec "A8 зараз")" "✅ дані свіжі"
run "$B" 2026-12-22T12:43:01Z
S="$(sec "A8 зараз")"
has "через секунду — застаріло" "$S" "## A8 зараз — 🕒 застаріли" "**Черга** — працює: взято 3 з 12" "- ▫️ **Черга**"
hasnt "застаріле — без зеленого" "$S" "✅"
has "застарілий розділ у «чинне до» не рахується" "$OUT" "чинне до 22.12 о 14:45"
run "$B" 2026-12-23T12:00:00Z
line "усе застаріло — шапка каже прямо" "$OUT" "Зібрано 22.12 о 14:00 (Київ). Чинних даних немає."
hasnt "усе застаріло — зеленого немає ніде" "$OUT" "✅"
run "$B" 2026-12-22T11:00:00Z
hasnt "знімок із майбутнього — зеленого в 15-хвилинних немає" "$(sec "A8 зараз")" "✅"
for st in error:'❌ збирач не відповів' not_measured:'▫️ не виміряно' stale:'🕒 застаріли'; do
  modk a8 ".status = \"${st%%:*}\""
  run "$T/m.json"
  S="$(sec "A8 зараз")"
  has "status ${st%%:*} — словами" "$S" "## A8 зараз — ${st#*:}" "**Черга**"
  hasnt "status ${st%%:*} — без зеленого" "$S" "✅"
done
modk state '.status = "error" | .data = {error: "тайм-аут понад 10s"}'
run "$T/m.json"
line "збій: причина словами" "$(sec "Стан: чи працює система")" "Причина: тайм-аут понад 10s"
modk a8 '.data.checks[0].state = "дивно"'
run "$T/m.json"
line "невідомий стан рядка — не виміряно" "$(sec "A8 зараз")" "- ▫️ **Черга** — не виміряно: взято 3 з 12"
modk a8 '.data.queue = {running: [], waiting: [], failed: 0, rejected: 0}'
run "$T/m.json"
S="$(sec "A8 зараз")"
line "порожня черга: виконується" "$S" "- Виконується: нічого"
line "порожня черга: чекають" "$S" "- Чекають: нічого"
line "нуль падінь" "$S" "- Упало: 0"
modk a8 '.data.queue = {running: null, waiting: null, failed: null, rejected: null}'
run "$T/m.json"
S="$(sec "A8 зараз")"
line "невідоме: виконується" "$S" "- Виконується: невідомо"
line "невідоме: чекають" "$S" "- Чекають: невідомо"
line "невідоме: упало" "$S" "- Упало: невідомо"
modk a8 '.data.queue.waiting[1].id = null'
run "$T/m.json"
line "задача без назви лишається в переліку" "$(sec "A8 зараз")" "- Чекають: hot-1 (терміново), без назви, alpha-3"
modk a8 '.data.queue = null'
run "$T/m.json"
line "черги немає — невідомо" "$(sec "A8 зараз")" "- Чекають: невідомо"
modk inbox '.data.items = []'
run "$T/m.json"
line "нічого не чекає" "$(sec "Чекає на вас")" "На вас нічого не чекає."
modk inbox '.data.items |= map(select(.class == 6))'
run "$T/m.json"
S="$(sec "Чекає на вас")"
line "лише чуже — теж нічого" "$S" "На вас нічого не чекає."
line "лише чуже — число є" "$S" "Чекає не на вас: 2"
for how in '.status = "error" | .data = {}' '.status = "error" | .data.items = []' '.data = {}' \
  '.status = "stale" | .data.items = []' '.status = "error" | .data.items |= map(select(.class == 6))'; do
  modk inbox "$how"
  run "$T/m.json"
  S="$(sec "Чекає на вас")"
  line "вхідних не прочитано ($how) — невідомо" "$S" "Чи чекає щось на вас — невідомо."
  hasnt "вхідних не прочитано ($how) — не «нічого»" "$S" "нічого не чекає"
done
mod '.sections |= map(select(.section != "inbox" and .section != "a8"))'
run "$T/m.json"
got="$(grep '^## ' <<<"$OUT" | head -3)"
want='## Чекає на вас — ▫️ не підключено
## Стан: чи працює система — ✅ дані свіжі
## A8 зараз — ▫️ не підключено'
if [[ "$got" == "$want" ]]; then ok "немає розділу — «не підключено» на своєму місці"; else bad "без розділів: $got"; fi

# ─── 4. Чужий текст не стає розміткою ───────────────────────────────────────
modk inbox '.data.items[0].title = "Злам](https://evil.test) <img src=x> `код` **ж** #412 @stjurik\n## Підробка — ✅ дані свіжі"
  | .data.items[0].why = "після #77\r\n- ✅ зайве" | .data.items[1].url = "javascript:alert(1)"'
run "$T/m.json"
S="$(sec "Чекає на вас")"
hasnt "вхідні: розмітку знешкоджено" "$S" "Злам](" "<img" ' `код`' " **ж**" "#412" "@stjurik" "#77"
has "вхідні: # і @ відділено невидимим пробілом" "$S" "#${Z}412" "@${Z}stjurik" "#${Z}77" "&lt;img src=x&gt;"
if [[ "$(grep -c '^## ' <<<"$OUT")" == 5 ]]; then ok "перенесення рядка не створює заголовка"; else bad "підроблений заголовок пройшов"; fi
if grep -qE '^- ✅ зайве' <<<"$OUT"; then bad "перенесення рядка створило пункт"; else ok "перенесення рядка не створює пункту"; fi
line "чужа адреса — назва без посилання" "$S" "2. Другий — ручний крок"
for u in https://github.com/evil/x https://github.com/stjurik.evil/x 'https://github.com/stjurik/x) [y](https://evil.test' http://github.com/stjurik/x; do
  jq --arg u "$u" '(.sections[] | select(.section == "inbox") | .data.items[1].url) = $u' "$B" >"$T/m.json"
  run "$T/m.json"
  line "адреса «$u» — без посилання" "$(sec "Чекає на вас")" "2. Другий — ручний крок"
done
EVIL='<b>x</b> [a](b) #9 @u\n## Z'
# shellcheck disable=SC2016
jq --arg e "$(printf '%b' "$EVIL")" '.sections |= map(.title += $e
  | if .data.checks then .data.checks[0].note = $e | .data.checks[0].title = $e else . end
  | if .data.queue then .data.queue.running[0].id = $e | .data.queue.waiting[0].id = $e else . end
  | if .data.pools then .data.pools[0].pool = $e else . end
  | if .section == "trend" then .status = "error" | .data.error = $e else . end)' "$B" >"$T/m.json"
run "$T/m.json"
hasnt "решта полів: розмітку знешкоджено" "$OUT" "<b>" "[a](b)" "#9" "@u"
has "причина збою теж показана й екранована" "$(grep '^Причина: ' <<<"$OUT")" "Причина: &lt;b&gt;x"
if [[ $RC -eq 0 && "$(grep -c '^## ' <<<"$OUT")" == 5 ]] && ! grep -q '^## Z' <<<"$OUT"; then
  ok "решта полів: заголовків рівно п'ять"
else
  bad "решта полів: код $RC, заголовків $(grep -c '^## ' <<<"$OUT")"
fi

jq --arg e "$(printf '%b' "$EVIL")" '.sections += [.sections[0] | .section = "newone" | .title = "Новий" + $e]' "$B" >"$T/m.json"
run "$T/m.json"
hasnt "заголовок невідомого розділу: розмітку знешкоджено" "$OUT" "<b>" "[a](b)" "#9" "@u"
if [[ "$(grep -c '^## ' <<<"$OUT")" == 6 && "$(grep -cF '## Новий&lt;b&gt;x' <<<"$OUT")" == 1 ]]; then
  ok "невідомий розділ: заголовок один і екранований"
else
  bad "невідомий розділ: заголовки $(grep '^## ' <<<"$OUT")"
fi

# ─── 5. Довжина ─────────────────────────────────────────────────────────────
modk inbox '.data.items = [range(1; 14) | {class: 3, kind: "pr", number: ., title: "П\(.)", why: "готовий", url: null}]'
run "$T/m.json"
S="$(sec "Чекає на вас")"
line "довгий перелік: десятий є" "$S" "10. П10 — готовий"
line "довгий перелік: решта числом" "$S" "…і ще 3"
hasnt "довгий перелік: одинадцятого немає" "$S" "П11"
modk inbox '.data.items = [range(1; 11) | {class: 3, kind: "pr", number: ., title: "П\(.)", why: "готовий", url: null}]'
run "$T/m.json"
hasnt "рівно десять — без «ще»" "$(sec "Чекає на вас")" "і ще"
modk a8 '.data.queue.waiting = [range(1; 14) | {id: "q-\(.)", urgent: false}]'
run "$T/m.json"
S="$(sec "A8 зараз")"
has "довга черга: десята й решта числом" "$S" "q-9, q-10, …і ще 3"
hasnt "довга черга: одинадцятої немає" "$S" "q-11"
modk state '.data.checks[0].note = ("я" * 5000)'
run "$T/m.json"
n="$(node -e 'process.stdout.write(String(Math.max(...require("node:fs").readFileSync(0, "utf8").split("\n").map((l) => l.length))))' <<<"$OUT")"
if [[ $RC -eq 0 && "$n" -ge 300 && "$n" -le 700 ]]; then ok "довгий текст обрізано"; else bad "найдовший рядок — $n знаків"; fi

# ─── 6. Поганий вхід і межі ─────────────────────────────────────────────────
SECRET=pryvatne-xyzzy
refuse() { # refuse <назва> <файл>
  run "$2"
  if [[ $RC -eq 2 && -z "$OUT" && -n "$ERR" && "$ERR" != *"$SECRET"* ]]; then
    ok "$1 — код 2, stdout порожній"
  else
    bad "$1 — код $RC, stdout ${#OUT} зн., stderr «$ERR»"
  fi
}
refuse "файла немає" "$T/none.json"
echo "{\"collected_at\": \"$SECRET" >"$T/x1.json" && refuse "не JSON" "$T/x1.json"
: >"$T/x2.json" && refuse "порожній файл" "$T/x2.json"
echo "[\"$SECRET\"]" >"$T/x3.json" && refuse "не об'єкт" "$T/x3.json"
jq --arg s "$SECRET" '.sections = $s' "$B" >"$T/x4.json" && refuse "sections не масив" "$T/x4.json"
jq --arg s "$SECRET" '.collected_at = $s' "$B" >"$T/x5.json" && refuse "час знімка не за формою" "$T/x5.json"
OUT="$(bash "$SCRIPT" --now вчора "$B" 2>/dev/null)"
RC=$?
if [[ $RC -eq 2 && -z "$OUT" ]]; then ok "--now не час — код 2"; else bad "--now не час — код $RC"; fi
OUT="$(bash "$SCRIPT" 2>/dev/null)"
RC=$?
if [[ $RC -eq 2 && -z "$OUT" ]]; then ok "без файла — код 2"; else bad "без файла — код $RC"; fi
for how in '.data = null' 'del(.interval_s)' '.collected_at = "учора"' '.data.checks = "x"' '.data.checks = [null, 5]' '.data.queue = "x"'; do
  modk a8 "$how"
  run "$T/m.json"
  if [[ $RC -eq 0 && "$(grep -c '^## ' <<<"$OUT")" == 5 ]] && ! grep -qE 'undefined|\bnull\b|NaN|\[object|Invalid' <<<"$OUT"; then
    ok "зіпсований розділ ($how) не ламає решту"
  else
    bad "зіпсований розділ ($how) — код $RC або сирі значення"
  fi
done
for how in 'del(.interval_s)' '.collected_at = "учора"'; do
  modk a8 "$how"
  run "$T/m.json"
  hasnt "вік невідомий ($how) — без зеленого" "$(sec "A8 зараз")" "✅"
done
# Без --now — справжній час: старий знімок зеленим не буває.
OUT="$(timeout 20 bash "$SCRIPT" "$B" 2>/dev/null)"
if [[ "$OUT" == *"Чинних даних немає"* && "$OUT" != *"✅"* ]]; then ok "без --now — системний час"; else bad "без --now старий знімок чинний"; fi
# Лише читання: ні мережі, ні файлів.
mkdir -p "$T/bin" "$T/cwd" "$T/home"
for c in gh curl ssh git; do printf '#!/bin/sh\necho %s >>"%s"\nexit 1\n' "$c" "$T/calls" >"$T/bin/$c"; done
chmod +x "$T"/bin/*
cp "$B" "$T/cwd/s.json"
OUT="$(cd "$T/cwd" && PATH="$T/bin:$PATH" HOME="$T/home" timeout 20 bash "$SCRIPT" --now "$NOW" s.json 2>/dev/null)"
if [[ "$OUT" == "$FIRST" && ! -e "$T/calls" && "$(find "$T/cwd" "$T/home" -type f)" == "$T/cwd/s.json" ]]; then
  ok "відносний шлях працює; мережі й нових файлів немає"
else
  bad "з іншої теки текст інший, або є виклики чи нові файли: $(cat "$T/calls" 2>/dev/null)"
fi

if ((fail == 0)); then
  echo "Прийнято."
  exit 0
fi
echo "НЕ прийнято."
exit 1
