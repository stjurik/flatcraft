/* global module, window */
"use strict";

// render.js — чисті функції показу пульту (ADR-042 §10): без DOM, без побічних
// ефектів, щоб той самий код ганявся і в браузері (file://, тож без ES-модулів —
// звідси й подвійний експорт нижче), і під `node --test` без браузера (CI job
// «Guard-скрипти», контейнер оракула на A8 — жодного з них Playwright не має).
//
// ЧЕСНІСТЬ ДАНИХ (ADR-042 §3) — головний інваріант: sectionState ніколи не
// повертає «ok» для розділу, старшого за 3 × interval_s, навіть якщо сам файл
// каже status: "ok" (знімок міг пролежати годину, перш ніж сторінку відкрили).
// sourcesSummary і renderSection рахують стан саме через sectionState, а не
// читають env.status напряму, — так усі три лишаються узгодженими одним
// визначенням, а не трьома, що можуть розійтись.
(function () {
  var STALE_FACTOR = 3;

  function esc(value) {
    return String(value).replace(/[&<>"']/g, function (c) {
      if (c === "&") return "&amp;";
      if (c === "<") return "&lt;";
      if (c === ">") return "&gt;";
      if (c === '"') return "&quot;";
      return "&#39;";
    });
  }

  function toMs(t) {
    if (typeof t === "number") return t;
    var ms = Date.parse(t);
    return isNaN(ms) ? NaN : ms;
  }

  // Та сама межа, що dash-schema.sh stale: вік > 3×interval_s — застаріле;
  // час у майбутньому більш ніж на interval_s — несправний годинник, теж не ok.
  function isStaleByAge(env, now) {
    var nowMs = toMs(now);
    var collMs = toMs(env.collected_at);
    var intervalMs = Number(env.interval_s) * 1000;
    if (!isFinite(nowMs) || !isFinite(collMs) || !isFinite(intervalMs) || intervalMs <= 0) {
      return true;
    }
    var age = nowMs - collMs;
    if (age > STALE_FACTOR * intervalMs) return true;
    if (-age > intervalMs) return true;
    return false;
  }

  // sectionState(env, now) → ok | stale | error | not_measured | missing.
  function sectionState(env, now) {
    if (!env) return "missing";
    if (env.status === "error") return "error";
    if (env.status === "not_measured") return "not_measured";
    if (env.status === "stale") return "stale";
    if (isStaleByAge(env, now)) return "stale";
    return env.status === "ok" ? "ok" : "error";
  }

  // sourcesSummary(envs, now) → {ok, total}. total — усі передані розділи
  // (підключені чи ні), ok — лише ті, чий sectionState саме "ok".
  function sourcesSummary(envs, now) {
    var list = envs || [];
    var ok = 0;
    for (var i = 0; i < list.length; i++) {
      if (sectionState(list[i], now) === "ok") ok++;
    }
    return { ok: ok, total: list.length };
  }

  var STATE_BADGE = {
    ok: { cls: "st-good", glyph: "✓", label: "дані свіжі" },
    stale: { cls: "st-warn", glyph: "◷", label: "застаріли" },
    error: { cls: "st-crit", glyph: "✕", label: "збирач не відповів" },
    not_measured: { cls: "st-none", glyph: "–", label: "не виміряно" },
    missing: { cls: "st-none", glyph: "–", label: "не підключено" },
  };

  function badgeHtml(state) {
    var b = STATE_BADGE[state] || STATE_BADGE.error;
    return '<span class="st ' + b.cls + '"><i>' + b.glyph + "</i>" + esc(b.label) + "</span>";
  }

  function agoText(env, now) {
    if (!env) return "немає даних";
    var nowMs = toMs(now);
    var collMs = toMs(env.collected_at);
    if (!isFinite(nowMs) || !isFinite(collMs)) return "невідомо коли";
    var mins = Math.round((nowMs - collMs) / 60000);
    if (mins <= 0) return "щойно";
    if (mins < 60) return mins + " хв тому";
    var hours = Math.floor(mins / 60);
    if (hours < 48) return hours + " год тому";
    return Math.floor(hours / 24) + " дн тому";
  }

  function rowsHtml(pairs) {
    return (
      '<div class="rows">' +
      pairs
        .map(function (p) {
          return (
            '<div class="row"><div class="k">' +
            esc(p[0]) +
            '</div><div class="v">' +
            p[1] +
            "</div></div>"
          );
        })
        .join("") +
      "</div>"
    );
  }

  // Розділ без власного віджета — «ключ — значення» з позначкою «без віджета»
  // (ADR-042 §1): новий збирач видно на пульті одразу, свій вигляд — пізніше.
  function genericBody(env) {
    var data = (env && env.data) || {};
    var keys = Object.keys(data);
    var tag = '<span class="tag">без віджета</span>';
    if (keys.length === 0) {
      return tag + '<p class="muted">Розділ не має даних для показу.</p>';
    }
    var pairs = keys.map(function (k) {
      var v = data[k];
      var text = v !== null && typeof v === "object" ? JSON.stringify(v) : String(v);
      return [k, '<span class="mono">' + esc(text) + "</span>"];
    });
    return tag + rowsHtml(pairs);
  }

  function missingBody(title) {
    return (
      '<p class="muted">Розділ «' +
      esc(title) +
      "» ще не підключено — збирач з’явиться в наступній хвилі (ADR-042 §10).</p>"
    );
  }

  var STEP_BADGE = {
    good: { cls: "st-good", glyph: "✓" },
    warn: { cls: "st-warn", glyph: "◐" },
    serious: { cls: "st-serious", glyph: "!" },
    none: { cls: "st-none", glyph: "–" },
  };

  // Віджет «Трек T5» (хвиля 1) — крок за кроком, як у макеті v3.
  // state — стан розділу: якщо він не ok, «зелений» крок показується сірим
  // (ADR-042 §3 п.2 — розділ не ok ніколи не зелений, і всередині теж;
  // правка оркестратора за рецензією Gemini 3.8 Flash, #203).
  function widgetT5(env, now, state) {
    var steps = (env.data && env.data.steps) || [];
    var items = steps
      .map(function (s) {
        // Збирач dash-t5.sh (#163, PR #204) друкує {n, title, closed}; макет — {name,
        // state, label}. Приймаємо обидва (правка оркестратора за рецензією Flash #204:
        // без цього назви кроків порожні, а бейджів немає).
        var closed = s.closed === true ? true : s.closed === false ? false : null;
        var stepState = s.state || (closed === true ? "good" : closed === false ? "none" : "");
        var stepLabel =
          s.label || (closed === true ? "закрито" : closed === false ? "відкрито" : "");
        var stepName = s.name || s.title || "";
        var b = STEP_BADGE[stepState] || STEP_BADGE.none;
        if (state !== "ok" && b === STEP_BADGE.good) b = STEP_BADGE.none;
        var badge = stepLabel
          ? ' <span class="st ' + b.cls + '"><i>' + b.glyph + "</i>" + esc(stepLabel) + "</span>"
          : "";
        var note = s.note ? '<div class="cr">' + esc(s.note) + "</div>" : "";
        return (
          "<li" +
          (s.locked ? ' class="locked"' : "") +
          '><span class="no">' +
          esc(String(s.n != null ? s.n : "")) +
          '</span><div><div class="nm">' +
          esc(stepName) +
          badge +
          "</div>" +
          note +
          "</div></li>"
        );
      })
      .join("");
    return '<ol class="steps">' + items + "</ol>";
  }

  // Віджет «Продукт і процес» (хвиля 1) — графік тижнів, стовпчики без SVG
  // (висота — відсоток від максимуму тижня), так само читається на 400 px.
  // Підпис тижня: макет дає week «06.07», збирач dash-trend.sh (#163, PR #204) —
  // week_start ISO; без цього під стовпчиками стояло «undefined» (рецензія Flash #204).
  function weekLabel(w) {
    if (w.week != null) return String(w.week);
    var m = /^(\d{4})-(\d{2})-(\d{2})/.exec(String(w.week_start || ""));
    return m ? m[3] + "." + m[2] : "?";
  }

  function widgetTrend(env) {
    var data = env.data || {};
    var weeks = data.weeks || [];
    var max = 1;
    weeks.forEach(function (w) {
      max = Math.max(max, Number(w.product) || 0, Number(w.process) || 0);
    });
    var cols = weeks
      .map(function (w, i) {
        var prod = Number(w.product) || 0;
        var proc = Number(w.process) || 0;
        var prodH = Math.round((prod / max) * 100);
        var procH = Math.round((proc / max) * 100);
        var label = esc(weekLabel(w)) + ": продукт " + prod + ", процес " + proc;
        // Підписи через один — від ОСТАННЬОГО тижня (вузькі екрани, #249): останній
        // завжди підписаний, далі назад через один. title лишається на всіх колонках.
        var distFromEnd = weeks.length - 1 - i;
        var wkCls = distFromEnd % 2 === 1 ? "wk wk-minor" : "wk";
        return (
          '<div class="col" title="' +
          label +
          '"><div class="bars"><span class="b-prod" style="height:' +
          prodH +
          '%"></span><span class="b-proc" style="height:' +
          procH +
          '%"></span></div><div class="' +
          wkCls +
          '">' +
          esc(weekLabel(w)) +
          "</div></div>"
        );
      })
      .join("");
    var legend =
      '<div class="legend"><span><i style="background:var(--s1)"></i>продукт: apps/, workers/, packages/</span>' +
      '<span><i style="background:var(--s2)"></i>процес: усе інше</span></div>';
    var note = data.note ? '<div class="callout">' + esc(data.note) + "</div>" : "";
    return legend + '<div class="chart-bars">' + cols + "</div>" + note;
  }

  // Віджет «Довідка: ролі й моделі» (#432, збирач dash-roles.sh) — хто за що
  // відповідає. Кожна роль — три рядки (отримує, дає, ніколи) і її моделі.
  var ASSIGNMENT_NOTE = { exam: "на іспиті", planned: "заплановано" };

  function modelName(title, effort) {
    return esc(title) + (effort ? ' <span class="muted">' + esc(effort) + "</span>" : "");
  }

  // Словами, чому числа немає: «ще не рахували» і «підрахунок зламався» — різне.
  function examHtml(exam, examsState, state) {
    if (!exam) {
      if (examsState === "ok") return '<span class="muted">викликів у журналі немає</span>';
      var why = examsState === "error" ? "підрахунок не вдався" : "не виміряно";
      return '<span class="muted">іспит: ' + why + "</span>";
    }
    var verdict = String(exam.verdict);
    var b = STEP_BADGE.none;
    if (/^Рев'юер тримається/.test(verdict)) b = STEP_BADGE.good;
    if (/іде з ролі/.test(verdict)) b = STEP_BADGE.serious;
    if (state !== "ok" && b === STEP_BADGE.good) b = STEP_BADGE.none;
    return (
      '<span class="st st-wrap ' +
      b.cls +
      '"><i>' +
      b.glyph +
      "</i>" +
      esc(verdict) +
      '</span> <span class="muted">викликів ' +
      esc(exam.calls) +
      "; у вікні " +
      esc(exam.in_window) +
      ", з вигадками " +
      esc(exam.fabricated) +
      "</span>"
    );
  }

  function roleModelHtml(m, examsState, state) {
    var note = ASSIGNMENT_NOTE[m.status];
    var decision = m.decision || {};
    return (
      '<li><div class="nm">' +
      modelName(m.title, m.effort) +
      (note ? ' <span class="tag">' + esc(note) + "</span>" : "") +
      "</div>" +
      (m.when ? '<div class="cr">Коли: ' + esc(m.when) + "</div>" : "") +
      '<div class="cr">Пул: ' +
      esc(m.pool) +
      " · рішення " +
      esc(decision.date || "без дати") +
      (decision.ref ? ", " + esc(decision.ref) : "") +
      '</div><div class="cr">' +
      examHtml(m.exam, examsState, state) +
      "</div></li>"
    );
  }

  function roleHtml(role, examsState, state) {
    var models = (role.models || [])
      .map(function (m) {
        return roleModelHtml(m, examsState, state);
      })
      .join("");
    return (
      '<article class="role"><h3>' +
      esc(role.title) +
      '</h3><dl class="role-facts"><dt>Отримує</dt><dd>' +
      esc(role.input) +
      "</dd><dt>Дає</dt><dd>" +
      esc(role.output) +
      "</dd><dt>Ніколи</dt><dd>" +
      esc(role.never) +
      "</dd></dl>" +
      (models
        ? '<ul class="role-models">' + models + "</ul>"
        : '<p class="muted">Моделі не призначено.</p>') +
      "</article>"
    );
  }

  function unassignedHtml(data) {
    if (!data.unassigned) {
      var why = data.agy === "error" ? ": agy не відповів як слід" : ": тут немає agy";
      return '<p class="muted">Перелік моделей agy не виміряно' + why + ".</p>";
    }
    if (data.unassigned.length === 0) {
      return '<p class="muted">Кожна модель, яку знає agy, має роль.</p>';
    }
    return rowsHtml(
      data.unassigned.map(function (u) {
        var levels = (u.levels || []).join(", ");
        return [
          u.model + (levels ? " (" + levels + ")" : ""),
          u.known ? "роль уже не має" : "<b>нова, ролі ще не призначено</b>",
        ];
      }),
    );
  }

  function historyHtml(history) {
    if (!history || history.length === 0) return '<p class="muted">Замін ще не було.</p>';
    return (
      '<ul class="role-models">' +
      history
        .map(function (h) {
          return (
            '<li><div class="nm">' +
            esc(h.date) +
            " · " +
            esc(h.from || "—") +
            " → " +
            esc(h.to || "—") +
            '</div><div class="cr">' +
            esc(h.role) +
            ": " +
            esc(h.why) +
            " (" +
            esc(h.ref) +
            ")</div></li>"
          );
        })
        .join("") +
      "</ul>"
    );
  }

  function widgetRoles(env, now, state) {
    var data = env.data || {};
    if (!Array.isArray(data.roles)) {
      return '<p class="muted">Ролей не показано: ' + esc(data.error || "немає даних") + ".</p>";
    }
    return (
      '<div class="roles">' +
      data.roles
        .map(function (role) {
          return roleHtml(role, data.exams, state);
        })
        .join("") +
      '</div><h3 class="sub">Без ролі</h3>' +
      unassignedHtml(data) +
      '<h3 class="sub">Історія замін</h3>' +
      historyHtml(data.history)
    );
  }

  var WIDGETS = {
    t5: widgetT5,
    trend: widgetTrend,
    roles: widgetRoles,
  };

  // renderSection(env, now, opts?) → HTML-рядок однієї панелі розділу.
  // opts: {key, title, ord, example} — потрібні, коли env відсутній (розділ ще
  // не підключено) або коли викликає сторінка, що знає порядковий номер і режим
  // показу приклада; саме env.section/env.title — дефолт, коли env є.
  function renderSection(env, now, opts) {
    opts = opts || {};
    var key = opts.key || (env && env.section) || "";
    var title = opts.title || (env && env.title) || key;
    var state = sectionState(env, now);
    var source = env && env.source;
    var exampleTag = opts.example ? ' <span class="tag tag-real">приклад</span>' : "";
    var meta =
      (source ? esc(source) + " · " : "") + "зібрано " + esc(agoText(env, now)) + exampleTag;
    var body;
    if (!env) {
      body = missingBody(title);
    } else if (WIDGETS[key]) {
      body = WIDGETS[key](env, now, state);
    } else {
      body = genericBody(env);
    }
    var ordHtml = opts.ord != null ? '<span class="ord">' + esc(String(opts.ord)) + "</span>" : "";
    return (
      '<section class="panel' +
      (state === "error" ? " is-error" : "") +
      '" id="sec-' +
      esc(key) +
      '"><div class="panel-h"><div><h2>' +
      ordHtml +
      esc(title) +
      '</h2><div class="meta">' +
      meta +
      "</div></div>" +
      badgeHtml(state) +
      '</div><div class="panel-b">' +
      body +
      "</div></section>"
    );
  }

  // Вкладки пульта (#431). Порядок — той, у якому їх видно на сторінці.
  var TABS = [
    { key: "state", title: "Стан" },
    { key: "tasks", title: "Задачі" },
    { key: "resources", title: "Ресурси" },
    { key: "help", title: "Довідка" },
  ];

  // Невідома вкладка — завжди «Стан»: і в адресі, і в полі tab розділу.
  function knownTab(key) {
    for (var i = 0; i < TABS.length; i++) {
      if (TABS[i].key === key) return key;
    }
    return TABS[0].key;
  }

  function tabFromHash(hash) {
    return knownTab(String(hash || "").replace(/^#/, ""));
  }

  // Від найгіршого до найкращого. Позначка вкладки — найгірший стан її розділів:
  // схований розділ із помилкою не може ховатися під зеленою вкладкою (ADR-042 §3).
  var WORST_FIRST = ["error", "stale", "not_measured", "missing", "ok"];

  function worstState(states) {
    for (var i = 0; i < WORST_FIRST.length; i++) {
      if (states.indexOf(WORST_FIRST[i]) !== -1) return WORST_FIRST[i];
    }
    return "missing"; // вкладка без розділів зеленою не буває
  }

  // Розділи сторінки разом із їхніми даними: спершу відомі (defs), далі ті, що є
  // лише в знімку, — новий збирач видно одразу, навіть якщо сторінка його не знає.
  function placeSections(defs, snapshot) {
    var envs = Object.create(null);
    ((snapshot && snapshot.sections) || []).forEach(function (env) {
      if (env && env.section) envs[env.section] = env;
    });
    var placed = defs.map(function (def) {
      var env = envs[def.key] || null;
      delete envs[def.key];
      return { key: def.key, title: def.title, ord: def.ord, tab: knownTab(def.tab), env: env };
    });
    Object.keys(envs).forEach(function (key) {
      placed.push({ key: key, title: envs[key].title, tab: TABS[0].key, env: envs[key] });
    });
    return placed;
  }

  function tabHtml(tab, isActive, state) {
    var b = STATE_BADGE[state];
    return (
      '<a role="tab" id="tab-' +
      tab.key +
      '" href="#' +
      tab.key +
      '" aria-controls="panel-' +
      tab.key +
      '" aria-selected="' +
      isActive +
      '">' +
      esc(tab.title) +
      ' <span class="st ' +
      b.cls +
      '" title="' +
      esc(b.label) +
      '"><i aria-hidden="true">' +
      b.glyph +
      '</i><span class="sr-only">' +
      esc(b.label) +
      "</span></span></a>"
    );
  }

  // renderTabs(defs, snapshot, now, opts?) → HTML-рядок: смуга вкладок і чотири панелі.
  // defs: [{key, title, ord?, tab?}]; snapshot: {sections: [...]} або null;
  // opts: {active, example}.
  function renderTabs(defs, snapshot, now, opts) {
    opts = opts || {};
    var active = knownTab(opts.active);
    var placed = placeSections(defs, snapshot);
    var links = "";
    var panels = "";
    TABS.forEach(function (tab) {
      var own = placed.filter(function (p) {
        return p.tab === tab.key;
      });
      var states = own.map(function (p) {
        return sectionState(p.env, now);
      });
      var body = own
        .map(function (p) {
          return renderSection(p.env, now, {
            key: p.key,
            title: p.title,
            ord: p.ord,
            example: opts.example,
          });
        })
        .join("");
      links += tabHtml(tab, tab.key === active, worstState(states));
      panels +=
        '<div class="flow" role="tabpanel" id="panel-' +
        tab.key +
        '" aria-labelledby="tab-' +
        tab.key +
        '"' +
        (tab.key === active ? "" : " hidden") +
        ">" +
        (body || '<p class="muted">Розділів цієї вкладки ще не підключено.</p>') +
        "</div>";
    });
    return (
      '<nav class="tabs" role="tablist" aria-label="Вкладки пульта">' + links + "</nav>" + panels
    );
  }

  // pageNow(snapCollectedAt, example, clockMs) → «зараз» для сторінки, мс.
  // Справжній знімок судиться за годинником того, хто дивиться: знімок міг
  // лежати годину (ADR-042 §3 п.1). Лише ?example бере час самої фікстури, щоб
  // приклад виглядав так, як задумано, у будь-який день. Правка оркестратора за
  // рецензією Gemini 3.8 Flash (#203): раніше «зараз» завжди був часом знімка.
  function pageNow(snapCollectedAt, example, clockMs) {
    if (example) {
      var snapMs = toMs(snapCollectedAt);
      if (isFinite(snapMs)) return snapMs;
    }
    return clockMs;
  }

  var DashRender = {
    TABS: TABS,
    tabFromHash: tabFromHash,
    renderTabs: renderTabs,
    pageNow: pageNow,
    sectionState: sectionState,
    sourcesSummary: sourcesSummary,
    renderSection: renderSection,
    badgeHtml: badgeHtml,
    agoText: agoText,
    esc: esc,
    WIDGETS: WIDGETS,
  };

  if (typeof module !== "undefined" && module.exports) {
    module.exports = DashRender;
  }
  if (typeof window !== "undefined") {
    window.DashRender = DashRender;
  }
})();
