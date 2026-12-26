/* global require, __dirname, process */
"use strict";

// render.test.js — render.js (ADR-042 §10) без браузера: ті самі функції мають
// однаково поводитись під node --test (CI job «Guard-скрипти», контейнер
// оракула на A8) і в браузері. DASH_RENDER_UNDER_TEST дозволяє dash-page.test.sh
// прогнати цей же файл тестів проти мутанта render.js (мутаційні сценарії там).
const { test } = require("node:test");
const assert = require("node:assert/strict");
const path = require("node:path");

const RENDER_PATH = process.env.DASH_RENDER_UNDER_TEST || path.join(__dirname, "render.js");
const DashRender = require(RENDER_PATH);

const NOW = "2026-09-30T14:00:00Z";

function envelope(overrides) {
  return Object.assign(
    {
      schema_version: 1,
      section: "x",
      title: "Х",
      source: "тест",
      collected_at: "2026-09-30T13:55:00Z",
      interval_s: 300,
      status: "ok",
      origin: "measured",
      data: {},
    },
    overrides,
  );
}

// ─── sectionState ───────────────────────────────────────────────────────────

test("sectionState: свіжий ok — ok", () => {
  assert.equal(DashRender.sectionState(envelope({}), NOW), "ok");
});

test("sectionState: рівно на межі 3×interval_s — ще ok", () => {
  const env = envelope({ collected_at: "2026-09-30T13:45:00Z", interval_s: 300 });
  assert.equal(DashRender.sectionState(env, NOW), "ok");
});

test("sectionState: status ok, але вік старший за 3×interval_s — stale, не ok", () => {
  const env = envelope({ collected_at: "2026-09-30T13:44:59Z", interval_s: 300, status: "ok" });
  assert.equal(DashRender.sectionState(env, NOW), "stale");
});

test("sectionState: явний status stale лишається stale", () => {
  assert.equal(DashRender.sectionState(envelope({ status: "stale" }), NOW), "stale");
});

test("sectionState: status error лишається error навіть зі свіжим collected_at", () => {
  assert.equal(DashRender.sectionState(envelope({ status: "error" }), NOW), "error");
});

test("sectionState: status not_measured лишається not_measured", () => {
  assert.equal(DashRender.sectionState(envelope({ status: "not_measured" }), NOW), "not_measured");
});

test("sectionState: немає env — missing", () => {
  assert.equal(DashRender.sectionState(null, NOW), "missing");
  assert.equal(DashRender.sectionState(undefined, NOW), "missing");
});

test("sectionState: годинник у майбутньому більш ніж на interval_s — не ok", () => {
  const env = envelope({ collected_at: "2026-09-30T14:05:01Z", interval_s: 300 });
  assert.notEqual(DashRender.sectionState(env, NOW), "ok");
});

// ─── sourcesSummary ─────────────────────────────────────────────────────────

test("sourcesSummary: рахує лише ok", () => {
  const envs = [
    envelope({ status: "ok" }),
    envelope({ collected_at: "2026-09-30T13:44:59Z", interval_s: 300, status: "ok" }), // stale
    envelope({ status: "error" }),
    envelope({ status: "not_measured" }),
    null, // missing
  ];
  assert.deepEqual(DashRender.sourcesSummary(envs, NOW), { ok: 1, total: 5 });
});

test("sourcesSummary: порожній перелік — {ok:0, total:0}", () => {
  assert.deepEqual(DashRender.sourcesSummary([], NOW), { ok: 0, total: 0 });
});

test("sourcesSummary: усі ok — ok === total", () => {
  const envs = [envelope({}), envelope({ section: "y" })];
  assert.deepEqual(DashRender.sourcesSummary(envs, NOW), { ok: 2, total: 2 });
});

// ─── renderSection: стани ніколи не зелені, крім ok ─────────────────────────

for (const [status, expectState] of [
  ["stale", "stale"],
  ["error", "error"],
  ["not_measured", "not_measured"],
]) {
  test(`renderSection: status ${status} — не st-good у бейджі`, () => {
    const html = DashRender.renderSection(envelope({ status }), NOW, { ord: 1 });
    assert.ok(!html.includes("st-good"), html);
    assert.ok(html.includes(DashRender.badgeHtml(expectState)), html);
  });
}

test("renderSection: env відсутній (missing) — не st-good, загальний вигляд «не підключено»", () => {
  const html = DashRender.renderSection(null, NOW, { key: "quotas", title: "Квоти ШІ", ord: 0 });
  assert.ok(!html.includes("st-good"));
  assert.ok(html.includes("не підключено"));
  assert.ok(html.includes("Квоти ШІ"));
});

test("renderSection: старий collected_at зі status ok у файлі — усе одно stale, не st-good", () => {
  const env = envelope({ collected_at: "2026-09-30T10:00:00Z", interval_s: 300, status: "ok" });
  const html = DashRender.renderSection(env, NOW, { ord: 5 });
  assert.ok(!html.includes("st-good"));
  assert.ok(html.includes("застаріли"));
});

test("renderSection: невідомий розділ без віджета — загальний вигляд «ключ — значення»", () => {
  const env = envelope({ section: "невідомий-розділ", data: { foo: "bar", n: 3 } });
  const html = DashRender.renderSection(env, NOW, {});
  assert.ok(html.includes("без віджета"));
  assert.ok(html.includes("foo"));
  assert.ok(html.includes("bar"));
});

test("renderSection: текст із <script> у data виводиться як текст, не як розмітка", () => {
  const env = envelope({
    section: "невідомий-розділ",
    title: "<img src=x onerror=alert(1)>",
    data: { payload: "<script>alert(1)</script>" },
  });
  const html = DashRender.renderSection(env, NOW, {});
  assert.ok(!html.includes("<script>"));
  assert.ok(!html.includes("<img"));
  assert.ok(html.includes("&lt;script&gt;"));
  assert.ok(html.includes("&lt;img"));
});

test("renderSection: t5-віджет рендерить кроки без HTML-ін'єкції з назви кроку", () => {
  const env = envelope({
    section: "t5",
    title: "Трек T5",
    data: {
      steps: [
        { n: 1, name: "<b>Хвости</b>", state: "good", label: "закрито" },
        {
          n: 6,
          name: "Автономія під наглядом",
          state: "none",
          label: "лише рішенням",
          locked: true,
        },
      ],
    },
  });
  const html = DashRender.renderSection(env, NOW, { ord: 5 });
  assert.ok(html.includes('<ol class="steps">'));
  assert.ok(!html.includes("<b>Хвости</b>"));
  assert.ok(html.includes("&lt;b&gt;Хвости&lt;/b&gt;"));
  assert.ok(html.includes("locked"));
});

test("renderSection: trend-віджет рендерить стовпчики тижнів і легенду", () => {
  const env = envelope({
    section: "trend",
    title: "Продукт і процес",
    data: {
      weeks: [
        { week: "06.07", product: 6, process: 7 },
        { week: "28.09", product: 0, process: 7 },
      ],
      note: "Останній продуктовий коміт — приклад.",
    },
  });
  const html = DashRender.renderSection(env, NOW, { ord: 6 });
  assert.ok(html.includes("chart-bars"));
  assert.ok(html.includes("продукт: apps/"));
  assert.ok(html.includes("06.07"));
  assert.ok(html.includes("Останній продуктовий коміт"));
});

test("renderSection: приклад — тег «приклад» у шапці розділу", () => {
  const html = DashRender.renderSection(envelope({}), NOW, { ord: 1, example: true });
  assert.ok(html.includes("приклад"));
});

// ─── Правки оркестратора за рецензією Gemini 3.8 Flash (#203), не агента A8 ───

test("pageNow: справжній знімок — годинник глядача, не час знімка (знімок міг лежати)", () => {
  const clock = Date.parse("2026-09-30T16:00:00Z");
  assert.equal(DashRender.pageNow("2026-09-30T14:00:00Z", false, clock), clock);
});

test("pageNow: ?example — час фікстури; кривий час — годинник", () => {
  const clock = Date.parse("2026-10-06T09:00:00Z");
  assert.equal(DashRender.pageNow("2026-09-30T14:00:00Z", true, clock), Date.parse(NOW));
  assert.equal(DashRender.pageNow("не час", true, clock), clock);
});

test("знімок, що пролежав 2 год: розділ з interval 300 — stale на сторінці", () => {
  const env = envelope({ collected_at: "2026-09-30T14:00:00Z", interval_s: 300 });
  const now = DashRender.pageNow("2026-09-30T14:00:00Z", false, Date.parse("2026-09-30T16:00:00Z"));
  assert.equal(DashRender.sectionState(env, now), "stale");
  assert.equal(DashRender.sourcesSummary([env], now).ok, 0);
});

test("t5-віджет: розділ не ok — жодного st-good і в кроках", () => {
  for (const status of ["stale", "error", "not_measured"]) {
    const env = envelope({
      section: "t5",
      status,
      data: { steps: [{ n: 1, name: "Хвости", state: "good", label: "закрито" }] },
    });
    const html = DashRender.renderSection(env, NOW, { ord: 5 });
    assert.ok(!html.includes("st-good"), status + ": " + html);
    assert.ok(html.includes("закрито"));
  }
});

test("t5-віджет: розділ ok — закритий крок зелений", () => {
  const env = envelope({
    section: "t5",
    data: { steps: [{ n: 1, name: "Хвости", state: "good", label: "закрито" }] },
  });
  const html = DashRender.renderSection(env, NOW, { ord: 5 });
  assert.ok(html.includes('<span class="st st-good"><i>✓</i>закрито</span>'), html);
});

test("sectionState: невідомий status («green») зі свіжим часом — не ok", () => {
  assert.notEqual(DashRender.sectionState(envelope({ status: "green" }), NOW), "ok");
});

test("trend-віджет: висота стовпчика — частка від максимуму тижня", () => {
  const env = envelope({
    section: "trend",
    data: { weeks: [{ week: "w1", product: 5, process: 10 }] },
  });
  const html = DashRender.renderSection(env, NOW, {});
  assert.ok(html.includes('class="b-prod" style="height:50%"'), html);
  assert.ok(html.includes('class="b-proc" style="height:100%"'), html);
});

// Контракт зі збирачами (#163, PR #204): поля, які справді друкують dash-t5.sh і
// dash-trend.sh. Правка оркестратора за рецензією Gemini 3.8 Flash (#204).
test("t5-віджет: формат dash-t5.sh {n, title, closed} — назви й бейджі є", () => {
  const env = envelope({
    section: "t5",
    data: {
      steps: [
        { n: 1, title: "Хвости", closed: true },
        { n: 2, title: "Сервер A8", closed: false },
      ],
      first_open: 2,
    },
  });
  const html = DashRender.renderSection(env, NOW, { ord: 5 });
  assert.ok(html.includes("Хвости") && html.includes("Сервер A8"), html);
  assert.ok(html.includes('<span class="st st-good"><i>✓</i>закрито</span>'), html);
  assert.ok(html.includes('<span class="st st-none"><i>–</i>відкрито</span>'), html);
});

test("trend-віджет: формат dash-trend.sh {week_start, product, process} — підпис дд.мм, не undefined", () => {
  const env = envelope({
    section: "trend",
    data: { weeks: [{ week_start: "2026-09-28T00:00:00Z", product: 1, process: 22 }] },
  });
  const html = DashRender.renderSection(env, NOW, {});
  assert.ok(!html.includes("undefined"), html);
  assert.ok(html.includes('<div class="wk">28.09</div>'), html);
});

// ─── trend-віджет: wk-minor на вузькому екрані (#249) ────────────────────────
// Колонка — flex: 1 0 18px, підпис .wk — 10.5px nowrap (≈28px на «20.07»):
// на ширині телефона підписи зливаються. wk-minor позначає підписи, сховані
// медіа-запитом (max-width: 640px) — через один, рахуючи від ОСТАННЬОГО
// тижня, щоб саме найсвіжіший тиждень завжди лишався підписаним.

function weeksFixture(n) {
  return Array.from({ length: n }, (_, i) => ({
    week_start: `2026-07-${String(6 + i).padStart(2, "0")}T00:00:00Z`,
    product: i,
    process: 1,
  }));
}

function wkClasses(html) {
  return [...html.matchAll(/<div class="(wk[^"]*)">/g)].map((m) => m[1]);
}

test("trend-віджет: 13 тижнів — wk-minor через один від кінця, останній без позначки", () => {
  const env = envelope({ section: "trend", data: { weeks: weeksFixture(13) } });
  const html = DashRender.renderSection(env, NOW, {});
  const cls = wkClasses(html);
  assert.equal(cls.length, 13, html);
  const minor = cls.map((c) => /\bwk-minor\b/.test(c));
  assert.equal(minor[12], false, "останній тиждень мусить бути підписаний");
  for (let i = 0; i < 13; i++) {
    assert.equal(
      minor[i],
      (12 - i) % 2 === 1,
      "позначка не через один від кінця: " + JSON.stringify(minor),
    );
  }
  assert.equal((html.match(/title="/g) || []).length, 13, "title мусить лишитись на всіх тижнях");
});

test("trend-віджет: 1 тиждень — без позначки (сам собі останній)", () => {
  const env = envelope({ section: "trend", data: { weeks: weeksFixture(1) } });
  const html = DashRender.renderSection(env, NOW, {});
  const cls = wkClasses(html);
  assert.deepEqual(cls, ["wk"]);
});

test("trend-віджет: 12 тижнів (парна кількість) — перший має позначку", () => {
  const env = envelope({ section: "trend", data: { weeks: weeksFixture(12) } });
  const html = DashRender.renderSection(env, NOW, {});
  const cls = wkClasses(html);
  assert.equal(cls.length, 12, html);
  assert.ok(
    /\bwk-minor\b/.test(cls[0]),
    "перший тиждень мусить мати wk-minor: " + JSON.stringify(cls),
  );
  assert.ok(!/\bwk-minor\b/.test(cls[11]), "останній тиждень без позначки: " + JSON.stringify(cls));
});

// ─── Вкладки (#431) ──────────────────────────────────────────────────────────

const TAB_DEFS = [
  { key: "a", title: "А", tab: "state" },
  { key: "b", title: "Б", tab: "tasks" },
  { key: "c", title: "В", tab: "tasks", ord: 4 },
];

// Панель — від свого тега до наступної панелі.
function panelOf(html, key) {
  const from = html.indexOf('id="panel-' + key + '"');
  assert.ok(from >= 0, "немає панелі " + key);
  const next = html.indexOf('role="tabpanel"', from);
  return html.slice(from, next < 0 ? html.length : next);
}

function tabOf(html, key) {
  const m = new RegExp('<a role="tab" id="tab-' + key + '".*?</a>').exec(html);
  assert.ok(m, "немає вкладки " + key);
  return m[0];
}

function tabsFor(sections, opts) {
  return DashRender.renderTabs(TAB_DEFS, { sections }, NOW, opts);
}

test("tabFromHash: відомий ключ — вкладка, решта — «Стан»", () => {
  assert.equal(DashRender.tabFromHash("#resources"), "resources");
  for (const h of ["", "#", "#xx", "#toString", undefined]) {
    assert.equal(DashRender.tabFromHash(h), "state");
  }
});

test("renderTabs: відкрита одна панель, розділи — у своїх вкладках", () => {
  const html = tabsFor([envelope({ section: "a" })], { active: "tasks" });
  assert.equal((html.match(/ hidden>/g) || []).length, 3, html);
  assert.ok(!/^[^>]* hidden/.test(panelOf(html, "tasks")), html);
  assert.ok(tabOf(html, "tasks").includes('aria-selected="true"'));
  assert.ok(tabOf(html, "state").includes('aria-selected="false"'));
  assert.ok(panelOf(html, "state").includes('id="sec-a"'));
  assert.equal(html.split('id="sec-a"').length, 2, "відомий розділ показано не один раз");
  assert.ok(panelOf(html, "tasks").includes('id="sec-b"'));
  assert.ok(panelOf(html, "tasks").includes('<span class="ord">4</span>'));
  assert.ok(panelOf(html, "help").includes("не підключено"));
});

test("renderTabs: розділ, якого сторінка не знає, — у «Стан» і лише раз", () => {
  const html = tabsFor([envelope({ section: "новий", title: "<b>Новий</b>" })]);
  assert.ok(panelOf(html, "state").includes('id="sec-новий"'));
  assert.equal(html.split('id="sec-новий"').length, 2);
  assert.ok(!html.includes("<b>Новий"));
});

test("renderTabs: позначка вкладки — найгірший стан, а не перший чи останній", () => {
  const b = (over) => envelope({ section: "b", ...over });
  const c = (over) => envelope({ section: "c", ...over });
  const mark = (...sections) => /st-(\w+)/.exec(tabOf(tabsFor(sections), "tasks"))[1];
  assert.equal(mark(b(), c()), "good");
  assert.equal(mark(b({ status: "error" }), c({ status: "stale" })), "crit");
  assert.equal(mark(b({ status: "stale" }), c({ status: "error" })), "crit");
  assert.equal(mark(b({ status: "not_measured" }), c({ status: "stale" })), "warn");
  assert.equal(mark(b(), c({ status: "not_measured" })), "none");
  assert.equal(mark(b()), "none");
  assert.equal(mark(b(), c({ collected_at: "2026-09-30T10:00:00Z" })), "warn");
});

test("renderTabs: порожня вкладка й сторінка без знімка — жодного зеленого", () => {
  assert.ok(tabOf(tabsFor([]), "help").includes("st-none"));
  const html = DashRender.renderTabs(TAB_DEFS, null, NOW);
  assert.ok(!html.includes("st-good"), html);
  assert.ok(html.includes('id="sec-c"'));
});

test("renderTabs: режим прикладу доходить до розділів", () => {
  assert.ok(tabsFor([envelope({ section: "a" })], { example: true }).includes("приклад"));
});

test("renderTabs: невідома active і розділ без tab — «Стан»", () => {
  const defs = [
    { key: "a", title: "А" },
    { key: "b", title: "Б", tab: "xx" },
  ];
  const html = DashRender.renderTabs(defs, null, NOW, { active: "xx" });
  assert.ok(tabOf(html, "state").includes('aria-selected="true"'), html);
  assert.ok(!/^[^>]* hidden/.test(panelOf(html, "state")), html);
  assert.ok(panelOf(html, "state").includes('id="sec-a"'), html);
  assert.ok(panelOf(html, "state").includes('id="sec-b"'), html);
});

// ─── «Довідка: ролі й моделі» (#432) ─────────────────────────────────────────

function rolesEnv(overrides, dataOverrides) {
  const model = (over) => ({
    title: "Модель А",
    effort: "high",
    pool: "Пул",
    order: 1,
    status: "active",
    when: null,
    decision: { date: "2026-12-02", ref: "запис #31" },
    exam: { calls: 55, in_window: 10, fabricated: 3, verdict: "Рев'юер тримається" },
    ...over,
  });
  const data = {
    roles: [
      {
        id: "r",
        title: "Рецензент",
        input: "diff",
        output: "вердикт",
        never: "правки",
        models: [model({}), model({ title: "Модель Б", status: "exam", exam: null })],
      },
    ],
    unassigned: [
      { model: "gemini-new", levels: ["high", "low"], known: false },
      { model: "gemini-old", levels: [], known: true },
    ],
    history: [{ date: "2026-12-02", role: "Рецензент", from: "В", to: null, why: "x", ref: "y" }],
    exams: "ok",
    agy: "ok",
    ...dataOverrides,
  };
  return envelope({ section: "roles", title: "Довідка", data, ...overrides });
}
const rolesHtml = (...args) => DashRender.renderSection(rolesEnv(...args), NOW, {});

test("roles-віджет: складений іспит зелений лише в розділі ok", () => {
  assert.ok(rolesHtml().includes('st-wrap st-good"'), rolesHtml());
  for (const status of ["stale", "error", "not_measured"]) {
    const html = rolesHtml({ status });
    assert.ok(!html.includes("st-good"), status + ": " + html);
    assert.ok(html.includes("тримається"));
  }
});

test("roles-віджет: незавершений і нескладений іспит не зелені", () => {
  for (const [verdict, cls] of [
    ["рано судити (2/10)", "st-none"],
    ["→ іде з ролі Рев'юера (частка не нижче 50%)", "st-serious"],
  ]) {
    const env = rolesEnv();
    env.data.roles[0].models[0].exam.verdict = verdict;
    const html = DashRender.renderSection(env, NOW, {});
    assert.ok(html.includes("st-wrap " + cls), html);
  }
});

test("roles-віджет: немає іспиту — сказано чому", () => {
  const noExam = (exams) => rolesHtml({}, { exams });
  assert.ok(noExam("ok").includes("викликів у журналі немає"));
  assert.ok(noExam("not_measured").includes("іспит: не виміряно"));
  assert.ok(noExam("error").includes("іспит: підрахунок не вдався"));
});

test("roles-віджет: «Без ролі» — нова, колишня, порожньо і не виміряно", () => {
  const html = rolesHtml();
  assert.ok(html.includes("gemini-new (high, low)"), html);
  assert.match(html, /gemini-new[^]*ролі ще не призначено[^]*gemini-old[^]*роль уже не має/);
  assert.ok(rolesHtml({}, { unassigned: [] }).includes("має роль"));
  assert.ok(rolesHtml({}, { unassigned: null, agy: "error" }).includes("agy не відповів"));
  assert.ok(rolesHtml({}, { unassigned: null, agy: "not_measured" }).includes("тут немає agy"));
});

test("roles-віджет: порожні поля — без null і undefined; позначка іспиту є", () => {
  const html = rolesHtml();
  assert.ok(!/undefined|\bnull\b/.test(html), html);
  assert.ok(html.includes("на іспиті"));
  assert.ok(html.includes("В → —"));
  assert.ok(!html.includes("Коли:"));
});

test("roles-віджет: без data.roles показує причину збирача, екрановано", () => {
  const html = DashRender.renderSection(
    envelope({ section: "roles", status: "error", data: { error: "<i>реєстр" } }),
    NOW,
    {},
  );
  assert.ok(html.includes("&lt;i&gt;реєстр"), html);
});

test("roles-віджет: усе з даних екрановано", () => {
  const env = rolesEnv();
  const poison = (v) => {
    if (typeof v === "string") return "<u>" + v;
    if (Array.isArray(v)) return v.map(poison);
    if (v && typeof v === "object") {
      return Object.fromEntries(Object.entries(v).map(([k, x]) => [k, poison(x)]));
    }
    return v;
  };
  env.data.roles[0].models[0].when = "умова";
  env.data = poison(env.data);
  assert.ok(!DashRender.renderSection(env, NOW, {}).includes("<u>"));
});
