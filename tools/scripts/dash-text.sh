#!/usr/bin/env bash
# dash-text.sh — текстовий вигляд пульта розробки для телефона (Markdown у stdout, #460).
#
# ЧЕСНІСТЬ ДАНИХ (ADR-042 §3). Стан кожного розділу рахує sectionState з
# tools/dashboard/render.js — другого визначення «застаріло» тут немає. Розділ, що не ok,
# ніколи не має зеленого ✅ ані в заголовку, ані в рядках checks.
#
# БЕЗПЕКА. Лише читання: ні мережі, ні запису файлів. Чужий текст зі знімка очищується
# від переносів, розмітки Markdown/HTML і згадок #/@ (U+200B), довгі рядки обрізаються,
# посилання дозволені лише на https://github.com/stjurik/…. У stderr при відмові — лише
# причина, без вмісту файла.
#
# Використання: dash-text.sh [--now T] <snapshot.json>
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
RENDER_JS="${DASH_RENDER_JS:-$HERE/../dashboard/render.js}"
NOW_ARG=""
SNAPSHOT=""
END_OPTS=0

while (($#)); do
  if ((END_OPTS == 0)); then
    case "$1" in
      --now)
        if (($# < 2)); then
          echo "відмова: --now потребує значення" >&2
          exit 2
        fi
        NOW_ARG="$2"
        shift 2
        continue
        ;;
      --)
        END_OPTS=1
        shift
        continue
        ;;
      -*)
        echo "відмова: невідомий прапорець" >&2
        exit 2
        ;;
    esac
  fi
  if [[ -n "$SNAPSHOT" ]]; then
    echo "використання: dash-text.sh [--now T] <snapshot.json>" >&2
    exit 2
  fi
  SNAPSHOT="$1"
  shift
done

if [[ -z "$SNAPSHOT" ]]; then
  echo "використання: dash-text.sh [--now T] <snapshot.json>" >&2
  exit 2
fi

if [[ ! -r "$RENDER_JS" ]]; then
  echo "відмова: не знайдено tools/dashboard/render.js" >&2
  exit 2
fi

exec node - "$RENDER_JS" "$NOW_ARG" "$SNAPSHOT" <<'NODE'
"use strict";

const fs = require("node:fs");

const [, , renderJsPath, nowArg, snapshotPath] = process.argv;

function fail(msg) {
  process.stderr.write(msg + "\n");
  process.exit(2);
}

let DashRender;
try {
  DashRender = require(renderJsPath);
} catch {
  fail("відмова: не вдалося завантажити render.js");
}

if (typeof DashRender.sectionState !== "function") {
  fail("відмова: render.js не експортує sectionState");
}
const { sectionState } = DashRender;

const ISO_RE =
  /^(\d{4})-(\d{2})-(\d{2})T(\d{2}):(\d{2}):(\d{2})(?:\.(\d+))?(Z|([+-])(\d{2}):(\d{2}))$/;

function parseIsoMs(str) {
  if (typeof str !== "string") return NaN;
  const m = ISO_RE.exec(str);
  if (!m) return NaN;
  const year = Number(m[1]);
  const month = Number(m[2]);
  const day = Number(m[3]);
  const hour = Number(m[4]);
  const min = Number(m[5]);
  const sec = Number(m[6]);
  if (month < 1 || month > 12 || day < 1 || day > 31 || hour > 23 || min > 59 || sec > 59) {
    return NaN;
  }
  const probe = new Date(Date.UTC(year, month - 1, day, hour, min, sec));
  if (
    probe.getUTCFullYear() !== year ||
    probe.getUTCMonth() !== month - 1 ||
    probe.getUTCDate() !== day
  ) {
    return NaN;
  }
  if (m[8] !== "Z") {
    const offH = Number(m[10]);
    const offM = Number(m[11]);
    if (offH > 23 || offM > 59) return NaN;
  }
  const ms = Date.parse(str);
  return Number.isFinite(ms) ? ms : NaN;
}

const nowMs = nowArg === "" ? Date.now() : parseIsoMs(nowArg);
if (!Number.isFinite(nowMs)) {
  fail("відмова: --now має бути часом ISO-8601");
}

let raw;
try {
  raw = fs.readFileSync(snapshotPath, "utf8");
} catch {
  fail("відмова: файл знімка не читається");
}

let snap;
try {
  snap = JSON.parse(raw);
} catch {
  fail("відмова: файл знімка не є коректним JSON");
}

if (!snap || typeof snap !== "object" || Array.isArray(snap)) {
  fail("відмова: знімок має бути JSON-об'єктом");
}

if (!Array.isArray(snap.sections)) {
  fail("відмова: поле sections має бути масивом");
}

const snapCollectedMs = parseIsoMs(snap.collected_at);
if (!Number.isFinite(snapCollectedMs)) {
  fail("відмова: поле collected_at не за формою");
}

const KYIV_FMT = new Intl.DateTimeFormat("en-GB", {
  timeZone: "Europe/Kyiv",
  day: "2-digit",
  month: "2-digit",
  hour: "2-digit",
  minute: "2-digit",
  hourCycle: "h23",
});

function fmtKyiv(ms) {
  const parts = {};
  for (const p of KYIV_FMT.formatToParts(new Date(ms))) {
    parts[p.type] = p.value;
  }
  return `${parts.day}.${parts.month} о ${parts.hour}:${parts.minute}`;
}

const MAX_TEXT = 300;
const MAX_LIST = 10;
const SAFE_URL_RE = /^https:\/\/github\.com\/stjurik\/[A-Za-z0-9._/#-]+$/;

function sanitize(value) {
  let s = String(value).replace(/\s+/g, " ").trim();
  const chars = Array.from(s);
  if (chars.length > MAX_TEXT) {
    s = chars.slice(0, MAX_TEXT).join("") + "…";
  }
  s = s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
  s = s.replace(/[\\`*_[\]|~]/g, "\\$&");
  s = s.replace(/([#@])/g, "$1\u200b");
  return s;
}

function nonEmptyString(v) {
  return typeof v === "string" && v.trim() !== "";
}

function isPlainObject(v) {
  return Boolean(v) && typeof v === "object" && !Array.isArray(v);
}

const FIXED_SECTIONS = [
  { key: "inbox", title: "Чекає на вас" },
  { key: "state", title: "Стан: чи працює система" },
  { key: "a8", title: "A8 зараз" },
  { key: "quotas", title: "Квоти ШІ" },
];
const FIXED_KEYS = new Set(FIXED_SECTIONS.map((s) => s.key));

const STATE_LABEL = {
  ok: "✅ дані свіжі",
  stale: "🕒 застаріли",
  error: "❌ збирач не відповів",
  not_measured: "▫️ не виміряно",
  missing: "▫️ не підключено",
};

const byKey = new Map();
const extraKeys = [];
for (const env of snap.sections) {
  if (!isPlainObject(env) || !nonEmptyString(env.section)) continue;
  const k = env.section;
  if (!FIXED_KEYS.has(k) && !byKey.has(k)) {
    extraKeys.push(k);
  }
  byKey.set(k, env);
}

const ordered = FIXED_SECTIONS.map((def) => ({
  key: def.key,
  defaultTitle: def.title,
  env: byKey.get(def.key) || null,
}));
for (const k of extraKeys) {
  ordered.push({ key: k, defaultTitle: k, env: byKey.get(k) });
}

let minExpiresMs = Infinity;
for (const entry of ordered) {
  entry.state = sectionState(entry.env, nowMs);
  if (entry.state === "ok" && entry.env) {
    const collMs = Date.parse(entry.env.collected_at);
    const intervalMs = Number(entry.env.interval_s) * 1000;
    const expMs = collMs + 3 * intervalMs;
    if (Number.isFinite(expMs) && expMs < minExpiresMs) {
      minExpiresMs = expMs;
    }
  }
}

function renderChecks(checks, secState, lines) {
  const valid = checks.filter(isPlainObject);
  const shown = valid.slice(0, MAX_LIST);
  for (const c of shown) {
    let icon;
    let word;
    if (c.state === "ok") {
      icon = secState === "ok" ? "✅" : "▫️";
      word = "працює";
    } else if (c.state === "warn") {
      icon = "⚠️";
      word = "увага";
    } else if (c.state === "down") {
      icon = "❌";
      word = "не працює";
    } else {
      icon = "▫️";
      word = "не виміряно";
    }
    const title = nonEmptyString(c.title)
      ? sanitize(c.title)
      : nonEmptyString(c.id)
        ? sanitize(c.id)
        : "без назви";
    const note = nonEmptyString(c.note) ? ": " + sanitize(c.note) : "";
    lines.push(`- ${icon} **${title}** — ${word}${note}`);
  }
  if (valid.length > MAX_LIST) {
    lines.push(`…і ще ${valid.length - MAX_LIST}`);
  }
}

function renderInbox(data, secState, lines) {
  if (!data || !Array.isArray(data.items)) {
    lines.push("Чи чекає щось на вас — невідомо.");
    return;
  }
  const mine = [];
  let otherCount = 0;
  for (const item of data.items) {
    if (!isPlainObject(item)) continue;
    if (typeof item.class === "number" && item.class >= 1 && item.class <= 5) {
      mine.push(item);
    } else if (item.class === 6) {
      otherCount++;
    }
  }
  if (mine.length === 0) {
    if (secState === "ok") {
      lines.push("На вас нічого не чекає.");
    } else {
      lines.push("Чи чекає щось на вас — невідомо.");
    }
  } else {
    const shown = mine.slice(0, MAX_LIST);
    shown.forEach((item, i) => {
      const title = nonEmptyString(item.title) ? sanitize(item.title) : "без назви";
      const label =
        typeof item.url === "string" && SAFE_URL_RE.test(item.url)
          ? `[${title}](${item.url})`
          : title;
      const why = nonEmptyString(item.why) ? ` — ${sanitize(item.why)}` : "";
      lines.push(`${i + 1}. ${label}${why}`);
    });
    if (mine.length > MAX_LIST) {
      lines.push(`…і ще ${mine.length - MAX_LIST}`);
    }
  }
  if (otherCount > 0) {
    lines.push(`Чекає не на вас: ${otherCount}`);
  }
}

function formatQueueList(arr) {
  if (!Array.isArray(arr)) return "невідомо";
  if (arr.length === 0) return "нічого";
  const shown = arr.slice(0, MAX_LIST).map((task) => {
    if (!isPlainObject(task)) return "без назви";
    const id = nonEmptyString(task.id) ? sanitize(task.id) : "без назви";
    return task.urgent === true ? `${id} (терміново)` : id;
  });
  if (arr.length > MAX_LIST) {
    shown.push(`…і ще ${arr.length - MAX_LIST}`);
  }
  return shown.join(", ");
}

function renderA8Queue(data, lines) {
  const q = data && isPlainObject(data.queue) ? data.queue : null;
  lines.push(`- Виконується: ${q ? formatQueueList(q.running) : "невідомо"}`);
  lines.push(`- Чекають: ${q ? formatQueueList(q.waiting) : "невідомо"}`);
  const failed = q && typeof q.failed === "number" && Number.isFinite(q.failed) ? String(q.failed) : "невідомо";
  lines.push(`- Упало: ${failed}`);
}

const PACE_TEXT = {
  under: "витрата відстає, частина згорить",
  on: "витрата рівна",
  over: "скінчиться раніше скидання",
};

function renderQuotas(data, lines) {
  if (!data || !Array.isArray(data.pools)) return;
  const valid = data.pools.filter(isPlainObject);
  const shown = valid.slice(0, MAX_LIST);
  for (const p of shown) {
    const pool = nonEmptyString(p.pool) ? sanitize(p.pool) : "без назви";
    let win;
    if (p.window === "week") {
      win = "тиждень";
    } else if (p.window === "5h") {
      win = "5 годин";
    } else if (nonEmptyString(p.window)) {
      win = sanitize(p.window);
    } else {
      win = "невідоме вікно";
    }
    const rem =
      typeof p.remaining_pct === "number" && Number.isFinite(p.remaining_pct)
        ? `лишилось ${p.remaining_pct}%`
        : "лишилось невідомо";
    const resetMs = parseIsoMs(p.reset_at);
    const reset = Number.isFinite(resetMs) ? `скидання ${fmtKyiv(resetMs)}` : "скидання невідоме";
    const pace = typeof p.pace === "string" && PACE_TEXT[p.pace] ? ` — ${PACE_TEXT[p.pace]}` : "";
    lines.push(`- **${pool}**, ${win}: ${rem}, ${reset}${pace}`);
  }
  if (valid.length > MAX_LIST) {
    lines.push(`…і ще ${valid.length - MAX_LIST}`);
  }
}

const out = ["# Пульт розробки", ""];
if (Number.isFinite(minExpiresMs)) {
  out.push(
    `Зібрано ${fmtKyiv(snapCollectedMs)}, чинне до ${fmtKyiv(minExpiresMs)} (Київ). Пізніше все нижче застаріле.`,
  );
} else {
  out.push(`Зібрано ${fmtKyiv(snapCollectedMs)} (Київ). Чинних даних немає.`);
}

for (const entry of ordered) {
  const title =
    entry.env && nonEmptyString(entry.env.title)
      ? sanitize(entry.env.title)
      : sanitize(entry.defaultTitle);
  const stateLabel = STATE_LABEL[entry.state] || STATE_LABEL.error;
  out.push("");
  out.push(`## ${title} — ${stateLabel}`);
  if (!entry.env) continue;

  const data = isPlainObject(entry.env.data) ? entry.env.data : null;
  const body = [];

  if (data && nonEmptyString(data.error)) {
    body.push(`Причина: ${sanitize(data.error)}`);
  }

  const hasChecks = Boolean(data && Array.isArray(data.checks));
  if (hasChecks) {
    renderChecks(data.checks, entry.state, body);
  }

  if (entry.key === "inbox") {
    renderInbox(data, entry.state, body);
  } else if (entry.key === "a8") {
    renderA8Queue(data, body);
  } else if (entry.key === "quotas") {
    renderQuotas(data, body);
  } else if (entry.key !== "state" && !hasChecks) {
    body.push("Подробиці — на сторінці пульта.");
  }

  if (body.length > 0) {
    out.push("");
    out.push(...body);
  }
}

process.stdout.write(out.join("\n") + "\n");
NODE
