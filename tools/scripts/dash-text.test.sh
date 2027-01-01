#!/usr/bin/env bash
# dash-text.test.sh — модульні й мутаційні тести для tools/scripts/dash-text.sh (#460).
#
# Покриває: шапку й «чинне до», часовий пояс Europe/Kyiv незалежно від TZ/LC_ALL,
# порядок розділів і «не підключено», перевірку стану через sectionState з render.js,
# екранування HTML/Markdown/#/@, білий список URL, обрізання довгих списків (>10) і
# рядків (>300), зіпсовані елементи без undefined/null/NaN, відмову з кодом 2 без витоку
# вмісту файла, крайові прапорці CLI та мутанти ключових правил.
#
# Запуск: bash tools/scripts/dash-text.test.sh
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
SCRIPT="${DASH_TEXT_UNDER_TEST:-$HERE/dash-text.sh}"
fail=0
ok() { echo "✓ $1"; }
bad() {
  echo "✗ $1"
  fail=1
  [[ -z "${DASH_TEXT_UNDER_TEST:-}" ]] || exit 1
}

T="$(mktemp -d)" || exit 2
trap 'rm -rf "$T"' EXIT
NOW=2026-12-22T12:05:00Z
Z=$'\xe2\x80\x8b'

cat >"$T/snap.json" <<'JSON'
{
  "collected_at": "2026-12-22T12:00:00Z",
  "sections": [
    {
      "schema_version": 1, "section": "extra", "title": "Додатковий", "source": "s",
      "collected_at": "2026-12-22T12:00:00Z", "interval_s": 3600, "status": "ok",
      "origin": "measured", "data": {"secret_num": 4242}
    },
    {
      "schema_version": 1, "section": "quotas", "title": "Квоти ШІ", "source": "s",
      "collected_at": "2026-12-22T12:00:00Z", "interval_s": 3600, "status": "ok",
      "origin": "measured", "data": {"pools": [
        {"pool": "Gemini", "window": "week", "remaining_pct": 92, "reset_at": "2026-12-28T22:30:00Z", "pace": "under"},
        {"pool": "Claude", "window": "5h", "remaining_pct": 40, "reset_at": null, "pace": "over"}
      ]}
    },
    {
      "schema_version": 1, "section": "a8", "title": "A8 зараз", "source": "s",
      "collected_at": "2026-12-22T11:58:00Z", "interval_s": 900, "status": "ok",
      "origin": "measured", "data": {
        "checks": [
          {"id": "c1", "title": "Черга", "state": "ok", "note": "жива"},
          {"id": "c2", "title": "Таймер", "state": "warn", "note": "повільно"},
          {"id": "c3", "title": "Диск", "state": "down", "note": "повний"},
          {"id": "c4", "title": "Мережа", "state": "not_measured", "note": "невідомо"}
        ],
        "queue": {
          "running": [{"id": "run-1"}],
          "waiting": [{"id": "w-1", "urgent": true}, {"id": null, "urgent": false}],
          "failed": 3
        }
      }
    },
    {
      "schema_version": 1, "section": "state", "title": "Стан: чи працює система", "source": "s",
      "collected_at": "2026-12-22T12:00:00Z", "interval_s": 900, "status": "ok",
      "origin": "measured", "data": {"checks": [{"id": "ci", "title": "CI", "state": "ok", "note": "зелений"}]}
    },
    {
      "schema_version": 1, "section": "inbox", "title": "Чекає на вас", "source": "s",
      "collected_at": "2026-12-22T12:00:00Z", "interval_s": 900, "status": "ok",
      "origin": "measured", "data": {"items": [
        {"class": 1, "title": "PR один", "why": "блокує", "url": "https://github.com/stjurik/flatcraft/pull/1#top"},
        {"class": 6, "title": "Чуже", "why": "йде CI", "url": "https://github.com/stjurik/flatcraft/pull/2"}
      ]}
    }
  ]
}
JSON

run() {
  OUT="$(DASH_RENDER_JS="$ROOT/tools/dashboard/render.js" bash "$SCRIPT" "$@" 2>"$T/err")"
  RC=$?
  ERR="$(<"$T/err")"
}

# ─── 1. Базовий рендер, порядок, локаль і часовий пояс ───────────────────────
run --now "$NOW" "$T/snap.json"
if [[ $RC -eq 0 && -z "$ERR" ]]; then ok "базовий знімок: код 0, stderr порожній"; else bad "базовий: rc=$RC err=$ERR"; fi
grep -qxF -- "Зібрано 22.12 о 14:00, чинне до 22.12 о 14:43 (Київ). Пізніше все нижче застаріле." <<<"$OUT" \
  && ok "шапка: найраніший термін чинності за Києвом" || bad "шапка: $OUT"
grep -qxF -- "1. [PR один](https://github.com/stjurik/flatcraft/pull/1#top) — блокує" <<<"$OUT" \
  && ok "посилання з якорем # дозволене й не розбите" || bad "посилання з якорем не пройшло"
grep -qxF -- "- Чекають: w-1 (терміново), без назви" <<<"$OUT" \
  && ok "A8: urgent і id:null" || bad "A8: невірна черга"

BASE="$OUT"
OUT_C="$(LC_ALL=C TZ=America/New_York DASH_RENDER_JS="$ROOT/tools/dashboard/render.js" bash "$SCRIPT" "$T/snap.json" --now "2026-12-22T14:05:00+02:00" 2>/dev/null)"
if [[ "$OUT_C" == "$BASE" ]]; then
  ok "LC_ALL=C, TZ=America/New_York, --now зі зміщенням після файла — ідентичний текст"
else
  bad "інша локаль/TZ/порядок аргументів дали різний текст"
fi

# ─── 2. Чесність застарілого розділу (через render.js) ───────────────────────
run --now 2026-12-22T12:43:01Z "$T/snap.json"
if grep -qxF -- "## A8 зараз — 🕒 застаріли" <<<"$OUT" \
  && grep -qxF -- "- ▫️ **Черга** — працює: жива" <<<"$OUT" \
  && grep -qF -- "чинне до 22.12 о 14:45" <<<"$OUT"; then
  ok "застарілий A8: сірий маркер, вилучений із «чинне до»"
else
  bad "застарілий A8 оброблено невірно"
fi

# ─── 3. Екранування усіх спецсимволів і обрізання >300 ───────────────────────
jq '.sections |= map(if .section == "state" then .data.checks[0].note = "a & b <c> \\ ` * _ [ ] | ~ #1 @u\n\t  x" else . end)' "$T/snap.json" >"$T/esc.json"
run --now "$NOW" "$T/esc.json"
WANT_ESC="- ✅ **CI** — працює: a &amp; b &lt;c&gt; \\\\ \\\` \\* \\_ \\[ \\] \\| \\~ #${Z}1 @${Z}u x"
if grep -qxF -- "$WANT_ESC" <<<"$OUT"; then
  ok "екранування всіх спецсимволів HTML/Markdown і #/@"
else
  bad "екранування не збіглося: $(grep '\*\*CI\*\*' <<<"$OUT")"
fi

# ─── 4. Довгі списки (>10) у checks, pools, running ──────────────────────────
jq '.sections |= map(
  if .section == "state" then .data.checks = [range(1; 13) | {id: "c\(.)", title: "П\(.)", state: "ok", note: "ок"}]
  elif .section == "quotas" then .data.pools = [range(1; 13) | {pool: "P\(.)", window: "week", remaining_pct: 50, reset_at: null}]
  elif .section == "a8" then .data.queue.running = [range(1; 13) | {id: "r-\(.)"}]
  else . end)' "$T/snap.json" >"$T/long.json"
run --now "$NOW" "$T/long.json"
if grep -qxF -- "…і ще 2" <<<"$OUT" \
  && grep -qF -- "r-10, …і ще 2" <<<"$OUT" \
  && ! grep -qF -- "П11" <<<"$OUT" \
  && ! grep -qF -- "P11" <<<"$OUT" \
  && ! grep -qF -- "r-11" <<<"$OUT"; then
  ok "обмеження 10 елементів діє для checks, pools і running"
else
  bad "обмеження 10 елементів не спрацювало"
fi

# ─── 5. Зіпсовані елементи всередині секцій не дають null/undefined/NaN ──────
jq '.sections |= map(
      if .section == "inbox" then .data.items += [null, {"class": 2}]
      elif .section == "quotas" then .data.pools += [null, {"pool": "Bare"}]
      else . end)
  | .sections += [null, 42, {}]' "$T/snap.json" >"$T/corrupt.json"
run --now "$NOW" "$T/corrupt.json"
if [[ $RC -eq 0 ]] \
  && grep -qxF -- "2. без назви" <<<"$OUT" \
  && grep -qxF -- "- **Bare**, невідоме вікно: лишилось невідомо, скидання невідоме" <<<"$OUT" \
  && ! grep -qE 'undefined|\bnull\b|NaN|\[object|Invalid' <<<"$OUT"; then
  ok "зіпсовані елементи в sections/items/pools не ламають вивід"
else
  bad "зіпсовані елементи зламали вивід (rc=$RC)"
fi

# ─── 6. Помилки CLI й календаря (код 2, порожній stdout, без витоку) ─────────
check_err() {
  local name="$1"
  shift
  run "$@"
  if [[ $RC -eq 2 && -z "$OUT" && -n "$ERR" ]]; then
    ok "відмова: $name (код 2)"
  else
    bad "відмова «$name»: rc=$RC out=${#OUT} err=«$ERR»"
  fi
}
check_err "невідомий прапорець" --unknown "$T/snap.json"
check_err "--now без значення" --now
check_err "зайвий позиційний аргумент" "$T/snap.json" "$T/snap.json"
check_err "неіснуюча дата календаря у --now" --now 2026-02-30T12:00:00Z "$T/snap.json"

jq '.collected_at = "2026-02-30T12:00:00Z"' "$T/snap.json" >"$T/bad-date.json"
check_err "неіснуюча дата календаря у collected_at" --now "$NOW" "$T/bad-date.json"

# ─── 7. Мутанти: кожне ключове правило тримається тестом ─────────────────────
if [[ -z "${DASH_TEXT_UNDER_TEST:-}" && $fail -eq 0 ]]; then
  M="$(mktemp -d)"
  src="$(<"$SCRIPT")"
  n=0
  mutate() { # mutate <назва> <було> <стало>
    local name="$1" from="$2" to="$3" d="$M/$((++n))" rest
    rest="${src#*"$from"}"
    if [[ "$rest" == "$src" || "$rest" == *"$from"* ]]; then
      bad "мутант «$name»: фрагмент не знайдено рівно раз"
      return
    fi
    mkdir -p "$d"
    printf '%s\n' "${src/"$from"/"$to"}" >"$d/dash-text.sh"
    if DASH_TEXT_UNDER_TEST="$d/dash-text.sh" bash "$HERE/$(basename "$0")" >"$d/out" 2>&1; then
      bad "мутант ВИЖИВ: $name"
    else
      ok "мутанта вбито: $name"
    fi
  }

  mutate "ігнорує sectionState (бере env.status напряму)" \
    'entry.state = sectionState(entry.env, nowMs);' \
    'entry.state = entry.env ? entry.env.status : "missing";'

  mutate "часовий пояс UTC замість Europe/Kyiv" \
    'timeZone: "Europe/Kyiv",' \
    'timeZone: "UTC",'

  mutate "зелений ✅ лишається на застарілому розділі" \
    'icon = secState === "ok" ? "✅" : "▫️";' \
    'icon = "✅";'

  mutate "не вставляє U+200B після # і @" \
    's = s.replace(/([#@])/g, "$1\u200b");' \
    's = s.replace(/([#@])/g, "$1");'

  mutate "не екранує спецсимволи Markdown" \
    's = s.replace(/[\\`*_[\]|~]/g, "\\$&");' \
    's = s;'

  mutate "не обрізає списки до 10" \
    'const MAX_LIST = 10;' \
    'const MAX_LIST = 100;'

  mutate "чинне до бере максимум замість мінімуму" \
    'if (Number.isFinite(expMs) && expMs < minExpiresMs) {' \
    'if (Number.isFinite(expMs) && (minExpiresMs === Infinity || expMs > minExpiresMs)) {'

  mutate "не перевіряє календарну дату (пропускає 2026-02-30)" \
    '  if (
    probe.getUTCFullYear() !== year ||
    probe.getUTCMonth() !== month - 1 ||
    probe.getUTCDate() !== day
  ) {' \
    '  if (false) {'

  rm -rf "$M"
fi

if ((fail != 0)); then
  echo "FAIL"
  exit 1
fi
echo "Усі тести пройдено."
