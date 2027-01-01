import { readFileSync } from "node:fs";

import type { FastifyInstance } from "fastify";
import { afterAll, beforeAll, describe, expect, it } from "vitest";

import { createServer } from "./server.js";

/**
 * Звірка `docs/06_API_CONTRACT.md` із маршрутами Fastify (issue #140).
 *
 * ЧОМУ. Документ місяцями описував шляхи з префіксом `/v1`, якого в API немає,
 * і перевірка після переїзду staging отримала 404 на справному API.
 *
 * Маршрут вважається «лише спроєктованим», якщо `🚧` стоїть у його заголовку
 * або в цитаті одразу під заголовком розділу `## …`.
 */
const CONTRACT_URL = new URL("../../../docs/06_API_CONTRACT.md", import.meta.url);
const ROUTE_HEADING = /^#{3,4} (GET|POST|PUT|PATCH|DELETE) (\/\S*)(.*)$/;

interface DocumentedRoutes {
  readonly live: readonly string[];
  readonly planned: readonly string[];
}

function parseContract(markdown: string): DocumentedRoutes {
  const live: string[] = [];
  const planned: string[] = [];
  let sectionPlanned = false;
  let beforeFirstRoute = false;
  for (const line of markdown.split("\n")) {
    if (line.startsWith("## ")) {
      sectionPlanned = false;
      beforeFirstRoute = true;
    } else if (beforeFirstRoute && line.startsWith("> 🚧")) {
      sectionPlanned = true;
    } else if (line.startsWith("### ")) {
      beforeFirstRoute = false;
    }
    const match = ROUTE_HEADING.exec(line);
    if (!match) continue;
    const [, method = "", path = "", rest = ""] = match;
    // `{exportId}` у документі ↔ `:exportId` у Fastify; назва параметра не важлива.
    const route = `${method} ${path.replace(/\{[^}]+\}/g, ":param")}`;
    (sectionPlanned || rest.includes("🚧") ? planned : live).push(route);
  }
  return { live, planned };
}

/** Дерево `printRoutes` → плаский список; HEAD Fastify додає сам, OPTIONS — CORS. */
function registeredRoutes(app: FastifyInstance): string[] {
  const routes: string[] = [];
  const parents: string[] = [];
  for (const line of app.printRoutes({ commonPrefix: false }).split("\n")) {
    const match = /^([│ ]*)[├└]── (\S*)(?: \(([^)]+)\))?/.exec(line);
    if (!match) continue;
    const [, indent = "", segment = "", methods = ""] = match;
    const depth = indent.length / 4;
    parents.length = depth;
    const path = (parents[depth - 1] ?? "") + segment;
    parents.push(path);
    for (const method of methods.split(", ").filter(Boolean)) {
      if (method === "HEAD" || method === "OPTIONS") continue;
      routes.push(`${method} ${path.replace(/:[^/]+/g, ":param")}`);
    }
  }
  return routes;
}

describe("docs/06_API_CONTRACT.md ↔ маршрути Fastify (#140)", () => {
  let app: FastifyInstance;
  let documented: DocumentedRoutes;
  let registered: string[];

  beforeAll(async () => {
    app = await createServer({
      logger: false,
      dbUrl: "postgres://unused:unused@127.0.0.1:1/unused",
    });
    await app.ready();
    documented = parseContract(readFileSync(CONTRACT_URL, "utf8"));
    registered = registeredRoutes(app);
  });

  afterAll(async () => {
    await app.close();
  });

  it("обидва списки непорожні — розбір не зламано", () => {
    expect(registered).toContain("GET /exports/:param/events");
    expect(documented.live).toContain("GET /exports/:param/events");
    expect(documented.planned).toContain("GET /drafts");
  });

  it("кожен описаний як наявний маршрут існує в API", () => {
    expect(documented.live.filter((route) => !registered.includes(route))).toEqual([]);
  });

  it("кожен маршрут API описано", () => {
    expect(registered.filter((route) => !documented.live.includes(route))).toEqual([]);
  });

  it("позначені 🚧 маршрути справді відсутні", () => {
    expect(documented.planned.filter((route) => registered.includes(route))).toEqual([]);
  });
});
