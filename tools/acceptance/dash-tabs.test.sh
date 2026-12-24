#!/usr/bin/env bash
# dash-tabs.test.sh — тест приймання вкладок пульта (П-2 спринту 22.12, смуга Gemini).
#
# ЩО ДОВОДИТЬ. Сторінка пульта ділить розділи на чотири вкладки: Стан, Задачі, Ресурси,
# Довідка. Кожен розділ видно рівно в одній вкладці; розділ, якого сторінка не знає, не
# губиться. Позначка вкладки — найгірший стан її розділів, тож застаріле, помилка чи «не
# підключено» ніколи не ховаються під зеленим (ADR-042 §3). index.html справді малює
# сторінку через renderTabs і перемикає вкладки за адресою (#tasks).
#
# ЧОГО НЕ ДОВОДИТЬ. Вигляду: браузера в контейнері оракула немає. Відсутність
# горизонтальної прокрутки на телефоні й читабельність перевіряє yurii очима.
#
# Правити цей файл виконавцю задачі заборонено (orchestrator-autonomy.md §8 п.1).
#
# Запуск: bash tools/acceptance/dash-tabs.test.sh  (вихід 0 — прийнято)
# DASH_DASHBOARD_UNDER_TEST — інша тека сторінки (для мутантів зразка).
set -uo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DIR="${DASH_DASHBOARD_UNDER_TEST:-$ROOT/tools/dashboard}"
command -v node >/dev/null || {
  echo "✗ немає node"
  exit 2
}
[[ -r "$DIR/render.js" && -r "$DIR/index.html" ]] || {
  echo "✗ немає $DIR/render.js чи index.html"
  exit 2
}
T="$(mktemp -d)" || exit 2
[[ -n "$T" && -d "$T" ]] || exit 2
trap 'rm -rf "$T"' EXIT

cat >"$T/check.cjs" <<'JS'
"use strict";
const fs = require("node:fs");
const path = require("node:path");
const vm = require("node:vm");
const dir = path.resolve(process.argv[2]);
let failed = false;
function check(name, fn) {
  let why;
  try {
    why = fn();
  } catch (e) {
    why = "виняток: " + e.message;
  }
  if (why) {
    failed = true;
    console.log("✗ " + name + " — " + why);
  } else console.log("✓ " + name);
}
const eq = (got, want) =>
  JSON.stringify(got) === JSON.stringify(want)
    ? ""
    : "очікував " + JSON.stringify(want) + ", маю " + JSON.stringify(got);

const R = require(path.join(dir, "render.js"));
if (typeof R.renderTabs !== "function" || typeof R.tabFromHash !== "function" || !Array.isArray(R.TABS)) {
  console.log("✗ render.js не експортує TABS, tabFromHash і renderTabs — вкладок ще немає");
  process.exit(1);
}
const KEYS = ["state", "tasks", "resources", "help"];

// ─── розбір HTML: лише те, що обіцяє контракт (роль, id, hidden, aria-*) ────
const attr = (tag, name) => {
  const m = tag.match(new RegExp("\\s" + name + '="([^"]*)"'));
  return m ? m[1] : null;
};
const has = (tag, name) => new RegExp("\\s" + name + "(?=[\\s=>])").test(tag);
// Панель тягнеться від свого тега до наступної панелі або кінця.
function panels(html) {
  const re = /<[a-z]+\b[^>]*\srole="tabpanel"[^>]*>/g;
  const found = [...html.matchAll(re)];
  return found.map((m, i) => ({
    id: attr(m[0], "id"),
    hidden: has(m[0], "hidden"),
    labelledby: attr(m[0], "aria-labelledby"),
    body: html.slice(m.index + m[0].length, i + 1 < found.length ? found[i + 1].index : html.length),
  }));
}
function tabs(html) {
  const re = /<(a|button)\b([^>]*\srole="tab"[^>]*)>([\s\S]*?)<\/\1>/g;
  return [...html.matchAll(re)].map((m) => {
    const tag = "<" + m[1] + m[2] + ">";
    return {
      id: attr(tag, "id"),
      href: attr(tag, "href"),
      selected: attr(tag, "aria-selected"),
      controls: attr(tag, "aria-controls"),
      inner: m[3],
      text: m[3].replace(/<[^>]*>/g, " ").replace(/\s+/g, " ").trim(),
    };
  });
}
const sectionsIn = (body) => [...body.matchAll(/\sid="sec-([^"]*)"/g)].map((m) => m[1]);
const placed = (html) => Object.fromEntries(panels(html).map((p) => [p.id, sectionsIn(p.body)]));
const stateClass = (inner) => (inner.match(/\bst-(good|warn|serious|crit|none|info)\b/) || [])[1];

const NOW = Date.parse("2026-12-22T12:00:00Z");
const env = (section, over) => ({
  schema_version: 1,
  section,
  title: "Т-" + section,
  source: "фікстура",
  collected_at: "2026-12-22T11:59:00Z",
  interval_s: 3600,
  status: "ok",
  origin: "measured",
  data: { n: 1 },
  ...over,
});
const snap = (...sections) => ({ collected_at: "2026-12-22T11:59:00Z", sections });
const DEFS = [
  { key: "alpha", title: "Альфа", tab: "state" },
  { key: "beta", title: "Бета", tab: "tasks" },
  { key: "gamma", title: "Гама", tab: "tasks" },
  { key: "delta", title: "Дельта", tab: "resources" },
];
const ALL = snap(env("alpha"), env("beta"), env("gamma"), env("delta"));
const draw = (defs, s, opts) => R.renderTabs(defs, s, NOW, { active: "state", ...opts });
const mark = (html, key) => stateClass(tabs(html).find((t) => t.id === "tab-" + key).inner);

// ─── 1. Вкладки: склад, порядок, доступність ────────────────────────────────
check("TABS: Стан, Задачі, Ресурси, Довідка — у цьому порядку", () =>
  eq(R.TABS.map((t) => [t.key, t.title]), [["state", "Стан"], ["tasks", "Задачі"], ["resources", "Ресурси"], ["help", "Довідка"]]));
check("чотири вкладки й чотири панелі, пов'язані між собою", () => {
  const html = draw(DEFS, ALL);
  return (
    (/role="tablist"/.test(html) ? "" : "немає role=tablist") ||
    eq(tabs(html).map((t) => [t.id, t.href, t.controls]), KEYS.map((k) => ["tab-" + k, "#" + k, "panel-" + k])) ||
    eq(panels(html).map((p) => [p.id, p.labelledby]), KEYS.map((k) => ["panel-" + k, "tab-" + k])) ||
    (tabs(html).every((t, i) => t.text.includes(R.TABS[i].title)) ? "" : "на вкладці немає її назви")
  );
});
for (const key of KEYS)
  check("active: " + key + " — видно лише її панель, лише її вкладка обрана", () => {
    const html = draw(DEFS, ALL, { active: key });
    return (
      eq(panels(html).filter((p) => !p.hidden).map((p) => p.id), ["panel-" + key]) ||
      eq(tabs(html).map((t) => t.selected), KEYS.map((k) => String(k === key)))
    );
  });
check("невідома чи відсутня active — відкрито «Стан»", () =>
  eq(panels(draw(DEFS, ALL, { active: "немає" })).filter((p) => !p.hidden).map((p) => p.id), ["panel-state"]) ||
  eq(panels(R.renderTabs(DEFS, ALL, NOW)).filter((p) => !p.hidden).map((p) => p.id), ["panel-state"]));

// ─── 2. Розділи: кожен рівно раз, жоден не губиться ─────────────────────────
check("розділ — у своїй вкладці, порядок як у переліку", () =>
  eq(placed(draw(DEFS, ALL)), { "panel-state": ["alpha"], "panel-tasks": ["beta", "gamma"], "panel-resources": ["delta"], "panel-help": [] }));
check("розділ без поля tab чи з невідомим tab — у «Стан»", () =>
  eq(placed(draw([{ key: "alpha", title: "А" }, { key: "beta", title: "Б", tab: "xx" }], snap(env("alpha"), env("beta"))))["panel-state"], ["alpha", "beta"]));
check("розділ знімка, якого немає в переліку, — у «Стан», після відомих, один раз", () => {
  const html = draw(DEFS, snap(env("omega"), ...ALL.sections));
  return (
    eq(placed(html)["panel-state"], ["alpha", "omega"]) ||
    (panels(html)[0].body.includes("Т-omega") ? "" : "немає заголовка невідомого розділу")
  );
});
check("розділ із переліку, якого немає в знімку, — «не підключено» у своїй вкладці", () => {
  const p = panels(draw(DEFS, snap(env("alpha"))))[1];
  return eq(sectionsIn(p.body), ["beta", "gamma"]) || (p.body.includes("не підключено") ? "" : "немає «не підключено»");
});
check("порожня вкладка каже, що ще не підключено", () =>
  /не підключено/.test(panels(draw(DEFS, ALL))[3].body) ? "" : "панель «Довідка» без пояснення");
check("знімка немає (null) — вкладки й розділи на місці, жодного зеленого", () => {
  const html = draw(DEFS, null);
  return (
    eq(placed(html), { "panel-state": ["alpha"], "panel-tasks": ["beta", "gamma"], "panel-resources": ["delta"], "panel-help": [] }) ||
    (/\bst-good\b/.test(html) ? "є зелена позначка" : "")
  );
});
check("номер розділу (ord) видно", () =>
  /class="ord">7</.test(draw([{ key: "alpha", title: "А", tab: "state", ord: 7 }], snap(env("alpha")))) ? "" : "немає номера 7");
check("назва розділу екранується", () => {
  const html = draw([{ key: "alpha", title: "<img src=x>", tab: "state" }], snap(env("alpha"), env("zz", { title: "<b>я</b>" })));
  return html.includes("<img src=x>") || html.includes("<b>я</b>") ? "сирий HTML у сторінці" : "";
});

// ─── 3. Позначка вкладки — найгірший стан її розділів ───────────────────────
const two = (over) => draw(DEFS, snap(env("alpha"), env("beta"), env("gamma", over), env("delta")));
check("усі розділи вкладки свіжі — зелена", () => eq([mark(draw(DEFS, ALL), "tasks"), mark(draw(DEFS, ALL), "state")], ["good", "good"]));
check("один розділ error — вкладка червона, сусідні не змінились", () =>
  eq([mark(two({ status: "error" }), "tasks"), mark(two({ status: "error" }), "state")], ["crit", "good"]));
check("один розділ stale — жовта", () => eq(mark(two({ status: "stale" }), "tasks"), "warn"));
check("розділ каже ok, але старший за 3 інтервали — жовта", () =>
  eq(mark(two({ collected_at: "2026-12-22T08:59:59Z" }), "tasks"), "warn"));
check("один розділ not_measured — не зелена", () => eq(mark(two({ status: "not_measured" }), "tasks"), "none"));
check("один розділ не підключено — не зелена", () => eq(mark(draw(DEFS, snap(env("alpha"), env("beta"), env("delta"))), "tasks"), "none"));
check("error переважає stale і not_measured", () => {
  const defs = ["a", "b", "c"].map((key) => ({ key, title: key, tab: "help" }));
  const html = draw(defs, snap(env("a", { status: "not_measured" }), env("b", { status: "error" }), env("c", { status: "stale" })));
  return eq(mark(html, "help"), "crit");
});
check("stale переважає not_measured", () => {
  const defs = ["a", "b"].map((key) => ({ key, title: key, tab: "help" }));
  return eq(mark(draw(defs, snap(env("a", { status: "stale" }), env("b", { status: "not_measured" }))), "help"), "warn");
});
check("невідомий розділ з помилкою фарбує «Стан»", () =>
  eq(mark(draw(DEFS, snap(...ALL.sections, env("omega", { status: "error" }))), "state"), "crit"));
check("порожня вкладка — не зелена", () => eq(mark(draw(DEFS, ALL), "help"), "none"));

// ─── 4. Адреса → вкладка ────────────────────────────────────────────────────
check("tabFromHash: #tasks → tasks; порожнє, невідоме й імена Object — state", () =>
  eq(["#tasks", "#help", "#resources", "#state", "", "#", "#xx", "#constructor", undefined].map((h) => R.tabFromHash(h)),
    ["tasks", "help", "resources", "state", "state", "state", "state", "state", "state"]));

// ─── 5. index.html справді користується цим ─────────────────────────────────
const html = fs.readFileSync(path.join(dir, "index.html"), "utf8");
const inline = [...html.matchAll(/<script>([\s\S]*?)<\/script>/g)].map((m) => m[1]).join("\n");
// Сторінка в node: заглушка DOM, справжні render.js і вбудований скрипт index.html.
function page(hash, snapshot, search) {
  const els = {};
  const listeners = {};
  const el = () => ({
    hidden: false, textContent: "", innerHTML: "", style: {}, dataset: {},
    classList: { add() {}, remove() {}, toggle() {} },
    setAttribute() {}, removeAttribute() {}, getAttribute: () => null, addEventListener() {}, focus() {},
    querySelector: () => null, querySelectorAll: () => [], appendChild() {},
  });
  const on = (type, fn) => (listeners[type] = listeners[type] || []).push(fn);
  const document = {
    getElementById: (id) => {
      if (!new RegExp('\\sid="' + id + '"').test(html)) return null;
      return (els[id] = els[id] || el());
    },
    createElement: el, documentElement: el(), body: el(), addEventListener: on,
    querySelector: () => null, querySelectorAll: () => [],
    head: { appendChild(s) { if (!snapshot) s.onerror(); else { win.SNAPSHOT = snapshot; s.onload(); } } },
  };
  const win = {
    document, location: { hash, search: search || "" }, addEventListener: on,
    localStorage: { getItem: () => null, setItem() {}, removeItem() {} },
  };
  win.window = win;
  Object.assign(win, { console, Date, JSON, RegExp, Math, isFinite, setTimeout: () => 0, setInterval: () => 0 });
  const ctx = vm.createContext(win);
  vm.runInContext(fs.readFileSync(path.join(dir, "render.js"), "utf8"), ctx);
  vm.runInContext(inline, ctx);
  const out = () => Object.values(els).map((e) => e.innerHTML).join("\n");
  return { out, go(h) { win.location.hash = h; (listeners.hashchange || []).forEach((f) => f({})); } };
}
const visible = (out) => panels(out).filter((p) => !p.hidden).map((p) => p.id);
const fresh = (s) => env(s, { collected_at: new Date().toISOString().slice(0, 19) + "Z" });
const real = () => ({ collected_at: fresh("t5").collected_at, sections: ["t5", "trend", "новий"].map(fresh) });

check("index.html: розділи розкладено по вкладках, невідомий — у «Стан»", () => {
  const got = placed(page("", real()).out());
  const want = { "panel-state": ["a8", "sources", "новий"], "panel-tasks": ["inbox", "queue", "t5", "trend"], "panel-resources": ["quotas", "review"] };
  for (const [p, keys] of Object.entries(want)) {
    const miss = keys.filter((k) => !(got[p] || []).includes(k));
    if (miss.length) return p + ": немає " + miss.join(", ") + "; маю " + JSON.stringify(got);
  }
  const all = Object.values(got).flat();
  return all.length === new Set(all).size ? "" : "розділ показано двічі: " + all.join(", ");
});
check("index.html: #resources відкриває «Ресурси», зміна адреси перемикає вкладку", () => {
  const p = page("#resources", real());
  const first = visible(p.out());
  p.go("#tasks");
  return eq([first, visible(p.out())], [["panel-resources"], ["panel-tasks"]]);
});
check("index.html: без знімка вкладки є, зеленого немає, перемикання працює", () => {
  const p = page("", null);
  const before = visible(p.out());
  p.go("#help");
  return eq([before, visible(p.out())], [["panel-state"], ["panel-help"]]) || (/\bst-good\b/.test(p.out()) ? "є зелена позначка" : "");
});
check("index.html: режим ?example лишився (тег «приклад» на розділах)", () => {
  const p = page("", { collected_at: "2026-09-30T14:05:00Z", sections: [env("a8", { collected_at: "2026-09-30T14:05:00Z" })] }, "?example");
  return (/приклад/.test(p.out()) ? "" : "немає тега «приклад»") || (/\bst-good\b/.test(p.out()) ? "" : "час прикладу судиться за годинником, а не за фікстурою");
});

console.log(failed ? "НЕ прийнято." : "Прийнято.");
process.exit(failed ? 1 : 0);
JS

node "$T/check.cjs" "$DIR"
rc=$?
# Код node поза 0 і 1 (сигнал, збій запуску) — збій середовища, а не «не прийнято».
((rc == 0 || rc == 1)) || exit 2
exit "$rc"
