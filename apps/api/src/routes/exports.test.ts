/**
 * Юніт-тести async exports endpoint'у.
 *
 * 202 + jobId → background fetch → store update'и → GET /:id повертає
 * final state. SSE-streaming тестується окремо в integration (e2e),
 * бо app.inject() не тримає persistent connection.
 */
import {
  FURNITURE_LEG_DEFAULT_PARAMETERS,
  SIMPLE_SHELF_BRACKET_DEFAULT_PARAMETERS,
  type EventPayload,
} from "@flatcraft/types";
import type { FastifyInstance } from "fastify";
import { afterEach, beforeEach, describe, expect, it, vi } from "vitest";

import { JobStore } from "../lib/job-store.js";
import {
  NOOP_TELEMETRY,
  type ExportCompletion,
  type ExportInsert,
  type Telemetry,
} from "../lib/telemetry.js";
import { createServer } from "../server.js";

/** Recording-телеметрія: збирає емітовані події/persist-виклики для asserts. */
function recordingTelemetry() {
  const events: EventPayload[] = [];
  const inserts: ExportInsert[] = [];
  const completions: Array<{ id: string; patch: ExportCompletion }> = [];
  const telemetry: Telemetry = {
    async writeEvent(payload) {
      events.push(payload);
    },
    async insertExport(row) {
      inserts.push(row);
    },
    async completeExport(id, patch) {
      completions.push({ id, patch });
    },
  };
  return { telemetry, events, inserts, completions };
}

const DUMMY_DB_URL = "postgresql://dummy:dummy@127.0.0.1:1/dummy";

/**
 * Підмінне джерело густини (issue #261) — `dbUrl` вище фіктивний, реальна
 * таблиця `materials` недосяжна. Покриває всі material_code, що вживаються
 * в цьому файлі (включно з zBracketT8R5Geometry e1/e2 — stainless_304).
 */
const STUB_DENSITIES: Record<string, number> = {
  cold_rolled_steel: 7850,
  stainless_304: 7900,
};
async function stubMaterialDensity(code: string): Promise<number | null> {
  return STUB_DENSITIES[code] ?? null;
}

const VALID_REQUEST = {
  template_slug: "l_bracket" as const,
  parameters: {
    legA_mm: 60,
    legB_mm: 60,
    bend_radius_mm: 2.5,
    bend_angle_deg: 90,
    width_mm: 100,
    holes: [],
  },
  material_code: "cold_rolled_steel",
  thickness_mm: 2,
};

const UPSTREAM_OK_BODY = {
  artifacts: {
    dxf: {
      url: "https://flatcraft.s3.amazonaws.com/key.dxf?Signature=abc&Expires=123",
      bytes: 16384,
      expires_at: "2026-05-17T00:00:00.000Z",
      s3_key: "exports/2026/05/17/abc_l_bracket.dxf",
    },
    pdf: {
      url: "https://flatcraft.s3.amazonaws.com/key.pdf?Signature=abc&Expires=123",
      bytes: 8192,
      expires_at: "2026-05-17T00:00:00.000Z",
      s3_key: "exports/2026/05/17/abc_l_bracket.pdf",
    },
  },
};

async function flushAsync(): Promise<void> {
  // Дозволити mock-fetch + store.update resolved promises виконатись.
  for (let i = 0; i < 5; i++) await new Promise((r) => setImmediate(r));
}

describe("POST /exports — async flow", () => {
  let app: FastifyInstance;
  let store: JobStore;
  // eslint-disable-next-line @typescript-eslint/no-explicit-any
  let fetchSpy: any;

  beforeEach(async () => {
    store = new JobStore({ retentionMs: 60_000 });
    app = await createServer({
      logger: false,
      dbUrl: DUMMY_DB_URL,
      jobStore: store,
      telemetry: NOOP_TELEMETRY,
      materialDensity: stubMaterialDensity,
    });
    fetchSpy = vi.spyOn(globalThis, "fetch");
  });

  afterEach(async () => {
    fetchSpy.mockRestore();
    await app.close();
  });

  it("202 + jobId з відразу", async () => {
    fetchSpy.mockResolvedValue(
      new Response(JSON.stringify(UPSTREAM_OK_BODY), {
        status: 200,
        headers: { "content-type": "application/json" },
      }),
    );

    const res = await app.inject({
      method: "POST",
      url: "/exports",
      payload: VALID_REQUEST,
    });
    expect(res.statusCode).toBe(202);
    const body = res.json<{ id: string; status: string }>();
    expect(body.id).toMatch(/^[0-9a-f]{8}-/);
    expect(["queued", "running"]).toContain(body.status);
  });

  it("background flow: GET /:id після обробки → done з result", async () => {
    fetchSpy.mockResolvedValue(
      new Response(JSON.stringify(UPSTREAM_OK_BODY), {
        status: 200,
        headers: { "content-type": "application/json" },
      }),
    );
    const create = await app.inject({
      method: "POST",
      url: "/exports",
      payload: VALID_REQUEST,
    });
    const { id } = create.json<{ id: string }>();

    await flushAsync();

    const status = await app.inject({ method: "GET", url: `/exports/${id}` });
    expect(status.statusCode).toBe(200);
    const data = status.json<{
      status: string;
      progress: number;
      result?: typeof UPSTREAM_OK_BODY;
    }>();
    expect(data.status).toBe("done");
    expect(data.progress).toBe(100);
    expect(data.result).toEqual(UPSTREAM_OK_BODY);
  });

  it("background flow: cad-worker 5xx → failed з detail", async () => {
    fetchSpy.mockResolvedValue(new Response("trace", { status: 500 }));
    const create = await app.inject({
      method: "POST",
      url: "/exports",
      payload: VALID_REQUEST,
    });
    const { id } = create.json<{ id: string }>();
    await flushAsync();

    const status = await app.inject({ method: "GET", url: `/exports/${id}` });
    expect(status.statusCode).toBe(200);
    const data = status.json<{ status: string; error?: string }>();
    expect(data.status).toBe("failed");
    expect(data.error).toContain("500");
  });

  it("400 на невалідне body — job не створюється", async () => {
    const before = (store as unknown as { jobs: Map<string, unknown> }).jobs.size;
    const res = await app.inject({
      method: "POST",
      url: "/exports",
      payload: { ...VALID_REQUEST, parameters: { ...VALID_REQUEST.parameters, legA_mm: 10 } },
    });
    expect(res.statusCode).toBe(400);
    expect(fetchSpy).not.toHaveBeenCalled();
    expect((store as unknown as { jobs: Map<string, unknown> }).jobs.size).toBe(before);
  });

  it("202: enclosed_shelf з дефолтними (усі 'up') bends приймається", async () => {
    fetchSpy.mockResolvedValue(
      new Response(JSON.stringify(UPSTREAM_OK_BODY), {
        status: 200,
        headers: { "content-type": "application/json" },
      }),
    );
    const res = await app.inject({
      method: "POST",
      url: "/exports",
      payload: {
        template_slug: "enclosed_shelf",
        parameters: {
          width_mm: 600,
          depth_mm: 200,
          bend_radius_mm: 2.5,
          bend_angle_deg: 90,
          bends: [
            { direction: "up" },
            { direction: "up" },
            { direction: "up" },
            { direction: "up" },
          ],
          side_perforation: null,
          stiffening_rib: null,
        },
        material_code: "cold_rolled_steel",
        thickness_mm: 2,
      },
    });
    expect(res.statusCode).toBe(202);
  });

  it.each([
    [2, "cold_rolled_steel", 202, null],
    [2.5, "cold_rolled_steel", 422, "THICKNESS_NOT_ALLOWED"],
    [2, "aluminum_5754", 422, "MATERIAL_NOT_ALLOWED"],
  ] as const)(
    "furniture_leg t=%d мм, %s → %d",
    async (thickness_mm, material_code, status, code) => {
      fetchSpy.mockResolvedValue(
        new Response(JSON.stringify(UPSTREAM_OK_BODY), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: {
          template_slug: "furniture_leg",
          parameters: FURNITURE_LEG_DEFAULT_PARAMETERS,
          material_code,
          thickness_mm,
        },
      });
      expect(res.statusCode).toBe(status);
      if (code !== null) {
        expect(res.body).toContain(code);
        expect(fetchSpy).not.toHaveBeenCalled();
      }
    },
  );

  it.each([
    [2, "cold_rolled_steel", 202, null],
    [4, "cold_rolled_steel", 422, "THICKNESS_NOT_ALLOWED"],
    [3, "stainless_304", 202, null],
    [2, "aluminum_5754", 422, "MATERIAL_NOT_ALLOWED"],
  ] as const)(
    "simple_shelf_bracket t=%d мм, %s → %d",
    async (thickness_mm, material_code, status, code) => {
      fetchSpy.mockResolvedValue(
        new Response(JSON.stringify(UPSTREAM_OK_BODY), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: {
          template_slug: "simple_shelf_bracket",
          parameters: SIMPLE_SHELF_BRACKET_DEFAULT_PARAMETERS,
          material_code,
          thickness_mm,
        },
      });
      expect(res.statusCode).toBe(status);
      if (code !== null) {
        expect(res.body).toContain(code);
        expect(fetchSpy).not.toHaveBeenCalled();
      }
    },
  );

  it("issue #237 п.1: enclosed_shelf з bends[1].direction='down' → 4xx, job не створюється", async () => {
    const before = (store as unknown as { jobs: Map<string, unknown> }).jobs.size;
    const res = await app.inject({
      method: "POST",
      url: "/exports",
      payload: {
        template_slug: "enclosed_shelf",
        parameters: {
          width_mm: 600,
          depth_mm: 200,
          bend_radius_mm: 2.5,
          bend_angle_deg: 90,
          bends: [
            { direction: "up" },
            { direction: "down" },
            { direction: "up" },
            { direction: "up" },
          ],
          side_perforation: null,
          stiffening_rib: null,
        },
        material_code: "cold_rolled_steel",
        thickness_mm: 2,
      },
    });
    expect(res.statusCode).toBeGreaterThanOrEqual(400);
    expect(res.statusCode).toBeLessThan(500);
    expect(fetchSpy).not.toHaveBeenCalled();
    expect((store as unknown as { jobs: Map<string, unknown> }).jobs.size).toBe(before);
  });

  it("Hotfix 2.10.e: z_bracket t=5/R=2.5 → 422 RADIUS_NOT_ALLOWED, артефакт не створюється", async () => {
    const before = (store as unknown as { jobs: Map<string, unknown> }).jobs.size;
    const res = await app.inject({
      method: "POST",
      url: "/exports",
      payload: {
        template_slug: "z_bracket",
        parameters: {
          top_flange_mm: 60,
          bottom_flange_mm: 60,
          offset_mm: 40,
          bend_radius_mm: 2.5,
          bend_angle_deg: 90,
          width_mm: 100,
          holes: [],
        },
        material_code: "cold_rolled_steel",
        thickness_mm: 5,
      },
    });
    expect(res.statusCode).toBe(422);
    const problem = res.json<{
      status: number;
      errors: { field: string; code: string; allowed?: number[]; value?: number }[];
    }>();
    expect(problem.status).toBe(422);
    expect(problem.errors.some((e) => e.code === "RADIUS_NOT_ALLOWED")).toBe(true);
    // Жодного forward до cad-worker → жодного артефакта у R2.
    expect(fetchSpy).not.toHaveBeenCalled();
    expect((store as unknown as { jobs: Map<string, unknown> }).jobs.size).toBe(before);
  });

  it("422 radius: дружнє повідомлення підказує збільшити радіус", async () => {
    const res = await app.inject({
      method: "POST",
      url: "/exports",
      payload: {
        template_slug: "z_bracket",
        parameters: {
          top_flange_mm: 60,
          bottom_flange_mm: 60,
          offset_mm: 40,
          bend_radius_mm: 2.5,
          bend_angle_deg: 90,
          width_mm: 100,
          holes: [],
        },
        material_code: "cold_rolled_steel",
        thickness_mm: 5,
      },
    });
    expect(res.statusCode).toBe(422);
    const problem = res.json<{
      detail: string;
      errors: { code: string; message?: string }[];
    }>();
    // detail (RFC 9457 human-readable) і message поля — україномовна підказка
    // «збільшіть радіус» (для t=5 дозволено {4,5}, а 2.5 < min).
    expect(problem.detail).toMatch(/збільш/i);
    const rad = problem.errors.find((e) => e.code === "RADIUS_NOT_ALLOWED");
    expect(rad?.message).toBeTruthy();
    expect(rad?.message).toMatch(/збільш/i);
    expect(rad?.message).toMatch(/радіус/i);
  });

  it("t=7 (не підтримується) → рівно одна помилка THICKNESS_NOT_SUPPORTED, не дублюється гейтом заготовки", async () => {
    const res = await app.inject({
      method: "POST",
      url: "/exports",
      payload: { ...VALID_REQUEST, thickness_mm: 7 },
    });
    expect(res.statusCode).toBe(422);
    const problem = res.json<{ errors: { code: string }[] }>();
    expect(problem.errors.filter((e) => e.code === "THICKNESS_NOT_SUPPORTED")).toHaveLength(1);
    expect(fetchSpy).not.toHaveBeenCalled();
  });

  it("perforated_panel (square holes): pitch_y <= сторона → 422 HOLES_OVERLAP, артефакт не створюється", async () => {
    const before = (store as unknown as { jobs: Map<string, unknown> }).jobs.size;
    const res = await app.inject({
      method: "POST",
      url: "/exports",
      payload: {
        template_slug: "perforated_panel",
        parameters: {
          length_mm: 300,
          width_mm: 100,
          hole_shape: "square",
          hole_size_mm: 20,
          pitch_x_mm: 27,
          pitch_y_mm: 10,
          margin_mm: 15,
          // ADR-030/031: ребриста монтажна панель — обов'язкові поля гибу.
          rib_height_mm: 30,
          bend_radius_mm: 2.5,
          bend_angle_deg: 90,
        },
        material_code: "cold_rolled_steel",
        thickness_mm: 2,
      },
    });
    expect(res.statusCode).toBe(422);
    const problem = res.json<{
      detail: string;
      errors: { field: string; code: string }[];
    }>();
    const overlap = problem.errors.find((e) => e.code === "HOLES_OVERLAP");
    expect(overlap?.field).toBe("pitch_y_mm");
    // pitch_x=27 > 20 → лише вісь Y; X не позначається.
    expect(problem.errors.some((e) => e.field === "pitch_x_mm")).toBe(false);
    expect(problem.detail).toMatch(/перетин/i);
    // Жодного forward до cad-worker → жодного артефакта у R2.
    expect(fetchSpy).not.toHaveBeenCalled();
    expect((store as unknown as { jobs: Map<string, unknown> }).jobs.size).toBe(before);
  });

  describe("sheet + holes gate (CLAUDE.md §7 п.4, docs/07 §3, рішення yurii 2026-10-11)", () => {
    const ENCLOSED_SHELF_BASE = {
      template_slug: "enclosed_shelf" as const,
      material_code: "cold_rolled_steel",
      thickness_mm: 2,
      parameters: {
        width_mm: 600,
        depth_mm: 200,
        bend_radius_mm: 2.5 as const,
        bend_angle_deg: 90 as const,
        bends: [
          { direction: "up" as const },
          { direction: "up" as const },
          { direction: "up" as const },
          { direction: "up" as const },
        ],
        side_perforation: null,
        stiffening_rib: null,
      },
    };

    function lBracketWithHole(distanceFromBendMm: number, diameterMm: number) {
      return {
        template_slug: "l_bracket" as const,
        parameters: {
          legA_mm: 60,
          legB_mm: 60,
          bend_radius_mm: 2.5 as const,
          bend_angle_deg: 90 as const,
          width_mm: 100,
          holes: [
            {
              leg: "A" as const,
              distance_from_edge_mm: 20,
              distance_from_bend_mm: distanceFromBendMm,
              diameter_mm: diameterMm,
            },
          ],
        },
        material_code: "cold_rolled_steel",
        thickness_mm: 2,
      };
    }

    function zBracketWithHole(distanceFromBendMm: number, diameterMm = 6) {
      return {
        template_slug: "z_bracket" as const,
        parameters: {
          top_flange_mm: 60,
          bottom_flange_mm: 60,
          offset_mm: 40,
          bend_radius_mm: 2.5 as const,
          bend_angle_deg: 90 as const,
          width_mm: 100,
          holes: [
            {
              segment: "T" as const,
              distance_from_edge_mm: 20,
              distance_from_bend_mm: distanceFromBendMm,
              diameter_mm: diameterMm,
            },
          ],
        },
        material_code: "cold_rolled_steel",
        thickness_mm: 2,
      };
    }

    it("a) enclosed_shelf t=8 R=5 900×300 (3 гиби) → 422 SHEET_EXCEEDS_MAX_LENGTH, job не створюється", async () => {
      const before = (store as unknown as { jobs: Map<string, unknown> }).jobs.size;
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: {
          ...ENCLOSED_SHELF_BASE,
          thickness_mm: 8,
          parameters: {
            ...ENCLOSED_SHELF_BASE.parameters,
            width_mm: 900,
            depth_mm: 300,
            bend_radius_mm: 5,
          },
        },
      });
      expect(res.statusCode).toBe(422);
      const problem = res.json<{ errors: { code: string }[] }>();
      expect(problem.errors.some((e) => e.code === "SHEET_EXCEEDS_MAX_LENGTH")).toBe(true);
      expect(fetchSpy).not.toHaveBeenCalled();
      expect((store as unknown as { jobs: Map<string, unknown> }).jobs.size).toBe(before);
    });

    it("b1) l_bracket D=9.4 Ø6 (t=2 R=2.5, край 6.4<6.5) → 422 HOLE_TOO_CLOSE_TO_BEND", async () => {
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: lBracketWithHole(9.4, 6),
      });
      expect(res.statusCode).toBe(422);
      const problem = res.json<{ errors: { code: string; field: string }[] }>();
      expect(problem.errors.some((e) => e.code === "HOLE_TOO_CLOSE_TO_BEND")).toBe(true);
      expect(fetchSpy).not.toHaveBeenCalled();
    });

    it("b2) l_bracket D=6.5 Ø6 (головний регресійний кейс — «від центру» пройшло б) → 422", async () => {
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: lBracketWithHole(6.5, 6),
      });
      expect(res.statusCode).toBe(422);
      const problem = res.json<{ errors: { code: string }[] }>();
      expect(problem.errors.some((e) => e.code === "HOLE_TOO_CLOSE_TO_BEND")).toBe(true);
    });

    it("b3) l_bracket D=9.5 Ø8 (діаметр впливає на край: 5.5<6.5) → 422", async () => {
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: lBracketWithHole(9.5, 8),
      });
      expect(res.statusCode).toBe(422);
      const problem = res.json<{ errors: { code: string }[] }>();
      expect(problem.errors.some((e) => e.code === "HOLE_TOO_CLOSE_TO_BEND")).toBe(true);
    });

    it("b4) z_bracket (segment T) D=6.5 Ø6, той самий t/R → 422", async () => {
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: zBracketWithHole(6.5),
      });
      expect(res.statusCode).toBe(422);
      const problem = res.json<{ errors: { code: string }[] }>();
      expect(problem.errors.some((e) => e.code === "HOLE_TOO_CLOSE_TO_BEND")).toBe(true);
    });

    it("c1) l_bracket D=9.5 Ø6 — рівно межа (6.5) → 202, job створюється", async () => {
      fetchSpy.mockResolvedValue(
        new Response(JSON.stringify(UPSTREAM_OK_BODY), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: lBracketWithHole(9.5, 6),
      });
      expect(res.statusCode).toBe(202);
    });

    it("c2) l_bracket D=30 Ø6 — далеко від межі → 202", async () => {
      fetchSpy.mockResolvedValue(
        new Response(JSON.stringify(UPSTREAM_OK_BODY), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: lBracketWithHole(30, 6),
      });
      expect(res.statusCode).toBe(202);
    });

    it("c3) z_bracket D=12 Ø6 — далеко від межі → 202", async () => {
      fetchSpy.mockResolvedValue(
        new Response(JSON.stringify(UPSTREAM_OK_BODY), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: zBracketWithHole(12),
      });
      expect(res.statusCode).toBe(202);
    });

    it("c4) enclosed_shelf t=2 на дефолтах — далеко від межі → 202", async () => {
      fetchSpy.mockResolvedValue(
        new Response(JSON.stringify(UPSTREAM_OK_BODY), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: ENCLOSED_SHELF_BASE,
      });
      expect(res.statusCode).toBe(202);
    });

    it("d1) l_bracket D=9.7 Ø6.4 — край 6.499999999999999 (IEEE-754), допуск 1e-9 → 202", async () => {
      fetchSpy.mockResolvedValue(
        new Response(JSON.stringify(UPSTREAM_OK_BODY), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: lBracketWithHole(9.7, 6.4),
      });
      expect(res.statusCode).toBe(202);
    });

    it("d2) l_bracket D=9.69 Ø6.4 — дійсно ближче за межу, допуск не маскує → 422", async () => {
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: lBracketWithHole(9.69, 6.4),
      });
      expect(res.statusCode).toBe(422);
      const problem = res.json<{ errors: { code: string }[] }>();
      expect(problem.errors.some((e) => e.code === "HOLE_TOO_CLOSE_TO_BEND")).toBe(true);
    });

    function zBracketT8R5Geometry(material_code: string) {
      return {
        template_slug: "z_bracket",
        parameters: {
          top_flange_mm: 400,
          bottom_flange_mm: 400,
          offset_mm: 214,
          bend_radius_mm: 5,
          bend_angle_deg: 90,
          width_mm: 100,
          holes: [],
        },
        material_code,
        thickness_mm: 8,
      };
    }

    // ADR-043/#246 (рішення yurii 2026-10-14 «1а»): гейт рахує K за
    // матеріалом (compute_k_factor/computeKFactor), не фіксований 0.4 —
    // ratio=R/t=0.625 → multiplier 0.85. stainless_304 (K=0.3825) дає
    // заготовку 1000.32мм (> 1000) → 422; cold_rolled_steel (K=0.34) дає
    // 999.25мм (< 1000) → проходить гейт.
    it("e1) z_bracket stainless_304 t=8 R=5 top=bottom=400 offset=214 width=100 → 422 SHEET_EXCEEDS_MAX_LENGTH (справжня заготовка 1000.32мм > 1000)", async () => {
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: zBracketT8R5Geometry("stainless_304"),
      });
      expect(res.statusCode).toBe(422);
      const problem = res.json<{ errors: { code: string }[] }>();
      expect(problem.errors.some((e) => e.code === "SHEET_EXCEEDS_MAX_LENGTH")).toBe(true);
    });

    it("e2) та сама геометрія, cold_rolled_steel (K менший) → 202, проходить гейт (999.25мм < 1000)", async () => {
      fetchSpy.mockResolvedValue(
        new Response(JSON.stringify(UPSTREAM_OK_BODY), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );
      const res = await app.inject({
        method: "POST",
        url: "/exports",
        payload: zBracketT8R5Geometry("cold_rolled_steel"),
      });
      expect(res.statusCode).toBe(202);
    });
  });

  it("GET /exports/:id для неіснуючого → 404", async () => {
    const res = await app.inject({
      method: "GET",
      url: "/exports/00000000-0000-0000-0000-000000000000",
    });
    expect(res.statusCode).toBe(404);
    expect(res.json<{ error: string }>().error).toBe("job_not_found");
  });

  it("рішення yurii 2026-10-06: material_code форвардиться у cad-worker (потрібен для hole-to-bend parity)", async () => {
    fetchSpy.mockResolvedValue(
      new Response(JSON.stringify(UPSTREAM_OK_BODY), {
        status: 200,
        headers: { "content-type": "application/json" },
      }),
    );
    const create = await app.inject({
      method: "POST",
      url: "/exports",
      payload: VALID_REQUEST,
    });
    expect(create.statusCode).toBe(202);
    await flushAsync();

    expect(fetchSpy).toHaveBeenCalledTimes(1);
    const [, init] = fetchSpy.mock.calls[0];
    const forwarded = JSON.parse(init.body as string) as Record<string, unknown>;
    expect(forwarded.template_slug).toBe("l_bracket");
    expect(forwarded.thickness_mm).toBe(2);
    expect(forwarded.parameters).toBeDefined();
    expect(forwarded.material_code).toBe("cold_rolled_steel");
  });

  it("issue #70: export_id (== job.id) форвардиться у cad-worker для QR-permalink", async () => {
    fetchSpy.mockResolvedValue(
      new Response(JSON.stringify(UPSTREAM_OK_BODY), {
        status: 200,
        headers: { "content-type": "application/json" },
      }),
    );
    const create = await app.inject({
      method: "POST",
      url: "/exports",
      payload: VALID_REQUEST,
    });
    expect(create.statusCode).toBe(202);
    const jobId = create.json<{ id: string }>().id;
    await flushAsync();

    expect(fetchSpy).toHaveBeenCalledTimes(1);
    const [, init] = fetchSpy.mock.calls[0];
    const forwarded = JSON.parse(init.body as string) as Record<string, unknown>;
    expect(forwarded.export_id).toBe(jobId);
  });

  it("perforated_panel: невідомий ключ обрізається, hole_shape+hole_size форвардяться", async () => {
    // ADR-031: уніфікований шаблон — один ключ hole_size_mm + hole_shape.
    // ExportRequestSchema (z.object) відкидає невідомі ключі (legacy
    // hole_diameter_mm) перед форвардом у cad-worker (Pydantic extra=forbid).
    fetchSpy.mockResolvedValue(
      new Response(JSON.stringify(UPSTREAM_OK_BODY), {
        status: 200,
        headers: { "content-type": "application/json" },
      }),
    );
    const create = await app.inject({
      method: "POST",
      url: "/exports",
      payload: {
        template_slug: "perforated_panel",
        parameters: {
          length_mm: 200,
          width_mm: 150,
          hole_shape: "square",
          hole_size_mm: 8,
          hole_diameter_mm: 8, // невідомий legacy-ключ → відкидається
          pitch_x_mm: 20,
          pitch_y_mm: 20,
          margin_mm: 15,
          rib_height_mm: 30,
          bend_radius_mm: 2.5,
          bend_angle_deg: 90,
        },
        material_code: "cold_rolled_steel",
        thickness_mm: 2,
      },
    });
    expect(create.statusCode).toBe(202);
    await flushAsync();

    expect(fetchSpy).toHaveBeenCalledTimes(1);
    const [, init] = fetchSpy.mock.calls[0];
    const forwarded = JSON.parse(init.body as string) as { parameters: Record<string, unknown> };
    expect(forwarded.parameters).toHaveProperty("hole_size_mm", 8);
    expect(forwarded.parameters).toHaveProperty("hole_shape", "square");
    expect(forwarded.parameters).not.toHaveProperty("hole_diameter_mm");
  });

  it("400 коли material_code відсутній — нова обов'язковість (Phase 2.12)", async () => {
    const { material_code: _omit, ...payloadWithoutMaterial } = VALID_REQUEST;
    const res = await app.inject({
      method: "POST",
      url: "/exports",
      payload: payloadWithoutMaterial,
    });
    expect(res.statusCode).toBe(400);
    expect(fetchSpy).not.toHaveBeenCalled();
  });

  it("Phase X.1 A: 30 експортів з одного IP проходять, 31й → 429 RFC 9457", async () => {
    fetchSpy.mockResolvedValue(
      new Response(JSON.stringify(UPSTREAM_OK_BODY), {
        status: 200,
        headers: { "content-type": "application/json" },
      }),
    );

    // 30 валідних експортів з однієї IP (inject → 127.0.0.1) → усі 202.
    for (let i = 0; i < 30; i++) {
      const ok = await app.inject({ method: "POST", url: "/exports", payload: VALID_REQUEST });
      expect(ok.statusCode).toBe(202);
    }

    // 31й — перевищення ліміту.
    const limited = await app.inject({ method: "POST", url: "/exports", payload: VALID_REQUEST });
    expect(limited.statusCode).toBe(429);
    const problem = limited.json<{
      type: string;
      title: string;
      status: number;
      detail: string;
      instance: string;
    }>();
    expect(problem.status).toBe(429);
    expect(problem.title).toBe("Rate limit exceeded");
    expect(problem.type).toMatch(/rate-limit/);
    expect(problem.instance).toBe("/exports");
    expect(problem.detail).toMatch(/30 експортів на годину/);
    // Заголовок retry-after присутній (стандарт rate-limit).
    expect(limited.headers["retry-after"]).toBeDefined();
  });

  it("Phase X.1 A: інші маршрути НЕ throttl'яться (global:false — SSR-safe)", async () => {
    // Регресія на CI-баг: глобальний per-IP ліміт throttl'ив SSR-fetch
    // (/templates, /materials з одного web-контейнера). 120 GET на не-export
    // маршрут з однієї IP → жодного 429.
    for (let i = 0; i < 120; i++) {
      const res = await app.inject({
        method: "GET",
        url: "/exports/00000000-0000-0000-0000-000000000000",
      });
      expect(res.statusCode).toBe(404);
    }
  });

  it("GET /exports/:id/events: для done job шле data-event і одразу закриває", async () => {
    fetchSpy.mockResolvedValue(
      new Response(JSON.stringify(UPSTREAM_OK_BODY), {
        status: 200,
        headers: { "content-type": "application/json" },
      }),
    );
    const create = await app.inject({
      method: "POST",
      url: "/exports",
      payload: VALID_REQUEST,
    });
    const { id } = create.json<{ id: string }>();
    await flushAsync();

    const sse = await app.inject({ method: "GET", url: `/exports/${id}/events` });
    expect(sse.statusCode).toBe(200);
    expect(sse.headers["content-type"]).toMatch(/text\/event-stream/);
    expect(sse.body).toContain("data: ");
    expect(sse.body).toContain('"status":"done"');
    expect(sse.body).toContain('"progress":100');
  });

  describe("телеметрія (ADR-032)", () => {
    it("успішний експорт → повна послідовність подій + persist без PII", async () => {
      const rec = recordingTelemetry();
      const app2 = await createServer({
        logger: false,
        dbUrl: DUMMY_DB_URL,
        jobStore: new JobStore({ retentionMs: 60_000 }),
        telemetry: rec.telemetry,
        materialDensity: stubMaterialDensity,
      });
      fetchSpy.mockResolvedValue(
        new Response(JSON.stringify(UPSTREAM_OK_BODY), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );

      const create = await app2.inject({ method: "POST", url: "/exports", payload: VALID_REQUEST });
      expect(create.statusCode).toBe(202);
      await flushAsync();

      // Порядок: requested → cad_started → cad_completed → completed.
      expect(rec.events.map((e) => e.event_type)).toEqual([
        "export_requested",
        "cad_started",
        "cad_completed",
        "export_completed",
      ]);
      // Повний знімок експорту: без матеріалу й товщини відгук із цеху не можна
      // пов'язати з кресленням, а export_id з'єднує подію з рядком exports.
      expect(rec.events[0]).toMatchObject({
        params: {
          ...VALID_REQUEST.parameters,
          export_id: create.json<{ id: string }>().id,
          material_code: VALID_REQUEST.material_code,
          thickness_mm: VALID_REQUEST.thickness_mm,
        },
      });
      // persist: один insert (queued) + одне completion (done).
      expect(rec.inserts).toHaveLength(1);
      expect(rec.inserts[0]).toMatchObject({ templateSlug: "l_bracket", formats: ["dxf", "pdf"] });
      expect(rec.completions.at(-1)?.patch.status).toBe("done");
      expect(rec.completions.at(-1)?.patch.r2Keys).toMatchObject({
        dxf: expect.stringContaining(".dxf"),
        pdf: expect.stringContaining(".pdf"),
      });
      // No-PII інваріант: жоден payload не несе email/IP.
      const serialized = JSON.stringify(rec.events);
      expect(serialized).not.toMatch(/email|"ip"|password/i);

      await app2.close();
    });

    it("422 валідації → лише validation_rejected з error_code, job не створюється", async () => {
      const rec = recordingTelemetry();
      const app2 = await createServer({
        logger: false,
        dbUrl: DUMMY_DB_URL,
        jobStore: new JobStore({ retentionMs: 60_000 }),
        telemetry: rec.telemetry,
        materialDensity: stubMaterialDensity,
      });

      const res = await app2.inject({
        method: "POST",
        url: "/exports",
        payload: {
          template_slug: "z_bracket",
          parameters: {
            top_flange_mm: 60,
            bottom_flange_mm: 60,
            offset_mm: 40,
            bend_radius_mm: 2.5,
            bend_angle_deg: 90,
            width_mm: 100,
            holes: [],
          },
          material_code: "cold_rolled_steel",
          thickness_mm: 5,
        },
      });
      expect(res.statusCode).toBe(422);
      expect(rec.events.map((e) => e.event_type)).toEqual(["validation_rejected"]);
      expect(rec.events[0]).toMatchObject({
        error_code: "RADIUS_NOT_ALLOWED",
        // Радіус недопустимий саме для цієї пари матеріал/товщина.
        params: { material_code: "cold_rolled_steel", thickness_mm: 5 },
      });
      expect(rec.inserts).toHaveLength(0);
      expect(fetchSpy).not.toHaveBeenCalled();

      await app2.close();
    });

    it("cad-worker 5xx → export_failed з error_code і completeExport(failed)", async () => {
      const rec = recordingTelemetry();
      const app2 = await createServer({
        logger: false,
        dbUrl: DUMMY_DB_URL,
        jobStore: new JobStore({ retentionMs: 60_000 }),
        telemetry: rec.telemetry,
        materialDensity: stubMaterialDensity,
      });
      fetchSpy.mockResolvedValue(new Response("trace", { status: 500 }));

      const create = await app2.inject({ method: "POST", url: "/exports", payload: VALID_REQUEST });
      expect(create.statusCode).toBe(202);
      await flushAsync();

      const types = rec.events.map((e) => e.event_type);
      expect(types).toEqual(["export_requested", "cad_started", "export_failed"]);
      const failed = rec.events.find((e) => e.event_type === "export_failed");
      expect(failed).toMatchObject({ error_code: "CAD_WORKER_500" });
      expect(rec.completions.at(-1)?.patch.status).toBe("failed");

      await app2.close();
    });

    it("cad-worker мовчить → job failed за таймаутом, а не «running» назавжди", async () => {
      const rec = recordingTelemetry();
      const app2 = await createServer({
        logger: false,
        dbUrl: DUMMY_DB_URL,
        jobStore: new JobStore({ retentionMs: 60_000 }),
        telemetry: rec.telemetry,
        materialDensity: stubMaterialDensity,
        cadTimeoutMs: 20,
      });
      // Як справжній fetch: відповіді немає, доки не спрацює signal.
      fetchSpy.mockImplementation(
        (_url: unknown, init?: RequestInit) =>
          new Promise((_resolve, reject) => {
            init?.signal?.addEventListener("abort", () => reject(init.signal?.reason));
          }),
      );

      const create = await app2.inject({ method: "POST", url: "/exports", payload: VALID_REQUEST });
      expect(create.statusCode).toBe(202);
      const { id } = create.json<{ id: string }>();
      await vi.waitFor(async () => {
        const job = await app2.inject({ method: "GET", url: `/exports/${id}` });
        expect(job.json()).toMatchObject({ status: "failed" });
        // Без технічного тексту: сайт показує власне повідомлення мовою сторінки.
        expect(job.json()).not.toHaveProperty("error");
      });

      expect(rec.events.at(-1)).toMatchObject({
        event_type: "export_failed",
        error_code: "CAD_TIMEOUT",
      });
      expect(rec.completions.at(-1)?.patch.status).toBe("failed");

      await app2.close();
    });

    /** Вузько типований доступ до полів `validation_rejected` (discriminated union). */
    function rejectedErrorCodeOf(payload: EventPayload): string {
      if (payload.event_type !== "validation_rejected") {
        throw new Error(`очікувався validation_rejected, отримано ${payload.event_type}`);
      }
      return payload.error_code;
    }
    function rejectedAttemptIdOf(payload: EventPayload): unknown {
      if (payload.event_type !== "validation_rejected") {
        throw new Error(`очікувався validation_rejected, отримано ${payload.event_type}`);
      }
      return payload.params["attempt_id"];
    }

    // Issue #215: perforated_panel з радіусом поза allowed-set (t=2 → дозволено
    // {1, 2.5, 4}, тут 5) ТА двома перетинами сітки отворів (pitch_x і pitch_y
    // обидва <= hole_size) — 3 порушення, 2 УНІКАЛЬНІ коди.
    const MULTI_VIOLATION_REQUEST = {
      template_slug: "perforated_panel" as const,
      parameters: {
        length_mm: 300,
        width_mm: 100,
        hole_shape: "square" as const,
        hole_size_mm: 20,
        pitch_x_mm: 10,
        pitch_y_mm: 10,
        margin_mm: 15,
        rib_height_mm: 30,
        bend_radius_mm: 5 as const,
        bend_angle_deg: 90 as const,
      },
      material_code: "cold_rolled_steel",
      thickness_mm: 2,
    };

    it("validation_rejected: одна подія на кожен унікальний код", async () => {
      const rec = recordingTelemetry();
      const app2 = await createServer({
        logger: false,
        dbUrl: DUMMY_DB_URL,
        jobStore: new JobStore({ retentionMs: 60_000 }),
        telemetry: rec.telemetry,
        materialDensity: stubMaterialDensity,
      });

      const res = await app2.inject({
        method: "POST",
        url: "/exports",
        payload: MULTI_VIOLATION_REQUEST,
      });
      expect(res.statusCode).toBe(422);
      const problem = res.json<{ errors: { code: string }[] }>();
      // Вхідні дані дають 3 порушення: HOLES_OVERLAP двічі (pitch_x + pitch_y)
      // і RADIUS_NOT_ALLOWED раз — 422-тіло (buildProblem) НЕ дедуплікується.
      expect(problem.errors.filter((e) => e.code === "HOLES_OVERLAP")).toHaveLength(2);
      expect(problem.errors.filter((e) => e.code === "RADIUS_NOT_ALLOWED")).toHaveLength(1);

      // Телеметрія дедуплікує за кодом: 2 унікальні коди → 2 події, а не 3.
      const rejected = rec.events.filter((e) => e.event_type === "validation_rejected");
      expect(rejected).toHaveLength(2);
      expect(rejected.map(rejectedErrorCodeOf).sort()).toEqual(
        ["HOLES_OVERLAP", "RADIUS_NOT_ALLOWED"].sort(),
      );

      await app2.close();
    });

    it("validation_rejected: спільний attempt_id однієї спроби", async () => {
      const rec = recordingTelemetry();
      const app2 = await createServer({
        logger: false,
        dbUrl: DUMMY_DB_URL,
        jobStore: new JobStore({ retentionMs: 60_000 }),
        telemetry: rec.telemetry,
        materialDensity: stubMaterialDensity,
      });

      await app2.inject({ method: "POST", url: "/exports", payload: MULTI_VIOLATION_REQUEST });
      const firstAttempt = rec.events
        .filter((e) => e.event_type === "validation_rejected")
        .map(rejectedAttemptIdOf);
      // Одна спроба з 2 унікальними кодами → 2 події, спільний attempt_id.
      expect(firstAttempt).toHaveLength(2);
      expect(new Set(firstAttempt).size).toBe(1);
      expect(typeof firstAttempt[0]).toBe("string");

      rec.events.length = 0; // наступна спроба — чистий зріз подій.
      await app2.inject({ method: "POST", url: "/exports", payload: MULTI_VIOLATION_REQUEST });
      const secondAttempt = rec.events
        .filter((e) => e.event_type === "validation_rejected")
        .map(rejectedAttemptIdOf);
      expect(new Set(secondAttempt).size).toBe(1);

      // Два запити — два різні attempt_id.
      expect(secondAttempt[0]).not.toBe(firstAttempt[0]);

      await app2.close();
    });

    it("validation_rejected: attempt_id не похідний від IP", async () => {
      const rec = recordingTelemetry();
      const app2 = await createServer({
        logger: false,
        dbUrl: DUMMY_DB_URL,
        jobStore: new JobStore({ retentionMs: 60_000 }),
        telemetry: rec.telemetry,
        materialDensity: stubMaterialDensity,
      });
      // Одне порушення — достатньо для одної події на запит.
      const payload = {
        template_slug: "z_bracket" as const,
        parameters: {
          top_flange_mm: 60,
          bottom_flange_mm: 60,
          offset_mm: 40,
          bend_radius_mm: 2.5 as const,
          bend_angle_deg: 90 as const,
          width_mm: 100,
          holes: [],
        },
        material_code: "cold_rolled_steel",
        thickness_mm: 5,
      };

      // Обидва запити йдуть з того самого (інжектованого) IP — session_hash
      // має лишитись однаковим, а attempt_id — попри це — різним щоразу.
      await app2.inject({ method: "POST", url: "/exports", payload });
      const [first] = rec.events.filter((e) => e.event_type === "validation_rejected");
      rec.events.length = 0;
      await app2.inject({ method: "POST", url: "/exports", payload });
      const [second] = rec.events.filter((e) => e.event_type === "validation_rejected");

      if (!first || !second) throw new Error("очікувались обидві validation_rejected події");
      const attempt1 = rejectedAttemptIdOf(first);
      const attempt2 = rejectedAttemptIdOf(second);
      expect(attempt1).not.toBe(attempt2);

      // session_hash (похідний від IP + добового salt) лишається тим самим —
      // attempt_id змінюється незалежно від нього, тож він не похідний від IP.
      expect(first.session_hash).toBe(second.session_hash);
      expect(attempt1).not.toBe(first.session_hash);

      // UUID-формат (crypto.randomUUID()), а не щось похідне від "127.0.0.1".
      expect(String(attempt1)).toMatch(
        /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i,
      );
      expect(String(attempt1)).not.toContain("127.0.0.1");

      await app2.close();
    });
  });

  describe("issue #261: густина матеріалу з бази (MATERIAL_NOT_FOUND)", () => {
    const ALUMINUM_REQUEST = { ...VALID_REQUEST, material_code: "aluminum_5754" };

    it("aluminum_5754 → тіло запиту у воркер має density_kg_m3 з джерела", async () => {
      fetchSpy.mockResolvedValue(
        new Response(JSON.stringify(UPSTREAM_OK_BODY), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );
      const app3 = await createServer({
        logger: false,
        dbUrl: DUMMY_DB_URL,
        jobStore: new JobStore({ retentionMs: 60_000 }),
        telemetry: NOOP_TELEMETRY,
        materialDensity: async (code) => (code === "aluminum_5754" ? 2660 : null),
      });
      const create = await app3.inject({
        method: "POST",
        url: "/exports",
        payload: ALUMINUM_REQUEST,
      });
      expect(create.statusCode).toBe(202);
      await flushAsync();

      expect(fetchSpy).toHaveBeenCalledTimes(1);
      const [, init] = fetchSpy.mock.calls[0];
      const forwarded = JSON.parse(init.body as string) as Record<string, unknown>;
      expect(forwarded.density_kg_m3).toBe(2660);
      expect(forwarded.material_code).toBe("aluminum_5754");

      await app3.close();
    });

    it("поле density_kg_m3 у тілі від клієнта у воркер не потрапляє — лише база", async () => {
      fetchSpy.mockResolvedValue(
        new Response(JSON.stringify(UPSTREAM_OK_BODY), {
          status: 200,
          headers: { "content-type": "application/json" },
        }),
      );
      const app3 = await createServer({
        logger: false,
        dbUrl: DUMMY_DB_URL,
        jobStore: new JobStore({ retentionMs: 60_000 }),
        telemetry: NOOP_TELEMETRY,
        materialDensity: async (code) => (code === "aluminum_5754" ? 2660 : null),
      });
      const create = await app3.inject({
        method: "POST",
        url: "/exports",
        // Клієнт намагається підмінити густину — джерело (база) має перемогти.
        payload: { ...ALUMINUM_REQUEST, density_kg_m3: 1 },
      });
      expect(create.statusCode).toBe(202);
      await flushAsync();

      expect(fetchSpy).toHaveBeenCalledTimes(1);
      const [, init] = fetchSpy.mock.calls[0];
      const forwarded = JSON.parse(init.body as string) as Record<string, unknown>;
      expect(forwarded.density_kg_m3).toBe(2660);

      await app3.close();
    });

    // flatcraft #344 («б», рішення yurii 2026-12-04): мідь і латунь поза MVP — гиб їх не пускає
    // (немає в групах матриці), до density-гейта і воркера запит не доходить.
    it.each(["copper", "brass"])(
      "%s → 422 MATERIAL_NOT_ALLOWED, fetch не викликано",
      async (code) => {
        const app3 = await createServer({
          logger: false,
          dbUrl: DUMMY_DB_URL,
          jobStore: new JobStore({ retentionMs: 60_000 }),
          telemetry: NOOP_TELEMETRY,
          materialDensity: async () => 8900,
        });
        const res = await app3.inject({
          method: "POST",
          url: "/exports",
          payload: { ...VALID_REQUEST, material_code: code },
        });
        expect(res.statusCode).toBe(422);
        const problem = res.json<{ errors: { field: string; code: string }[] }>();
        expect(
          problem.errors.some(
            (e) => e.code === "MATERIAL_NOT_ALLOWED" && e.field === "material_code",
          ),
        ).toBe(true);
        expect(fetchSpy).not.toHaveBeenCalled();

        await app3.close();
      },
    );

    it("невідомий матеріал → 422 MATERIAL_NOT_FOUND на material_code, fetch не викликано", async () => {
      const app3 = await createServer({
        logger: false,
        dbUrl: DUMMY_DB_URL,
        jobStore: new JobStore({ retentionMs: 60_000 }),
        telemetry: NOOP_TELEMETRY,
        materialDensity: async () => null,
      });
      // material_code проходить матричну валідацію гиба (cold_rolled_steel —
      // відомий bend-machine spec'у), тож 422 тут — саме з density-гейта, а
      // не з MATERIAL_NOT_ALLOWED раніше у ланцюжку.
      const res = await app3.inject({
        method: "POST",
        url: "/exports",
        payload: VALID_REQUEST,
      });
      expect(res.statusCode).toBe(422);
      const problem = res.json<{ errors: { field: string; code: string }[] }>();
      expect(
        problem.errors.some((e) => e.code === "MATERIAL_NOT_FOUND" && e.field === "material_code"),
      ).toBe(true);
      expect(fetchSpy).not.toHaveBeenCalled();

      await app3.close();
    });

    it("неактивний матеріал (density lookup повертає null) → 422 MATERIAL_NOT_FOUND, job не створюється, insertExport не кликано", async () => {
      const rec = recordingTelemetry();
      const store3 = new JobStore({ retentionMs: 60_000 });
      const app3 = await createServer({
        logger: false,
        dbUrl: DUMMY_DB_URL,
        jobStore: store3,
        telemetry: rec.telemetry,
        materialDensity: async () => null,
      });
      const before = (store3 as unknown as { jobs: Map<string, unknown> }).jobs.size;

      const res = await app3.inject({
        method: "POST",
        url: "/exports",
        payload: VALID_REQUEST,
      });
      expect(res.statusCode).toBe(422);
      expect(fetchSpy).not.toHaveBeenCalled();
      expect(rec.inserts).toHaveLength(0);
      expect(rec.events.some((e) => e.event_type === "export_requested")).toBe(false);
      expect(rec.events).toHaveLength(1);
      expect(rec.events[0]).toMatchObject({
        event_type: "validation_rejected",
        error_code: "MATERIAL_NOT_FOUND",
        params: {
          material_code: VALID_REQUEST.material_code,
          thickness_mm: VALID_REQUEST.thickness_mm,
        },
      });
      expect((store3 as unknown as { jobs: Map<string, unknown> }).jobs.size).toBe(before);

      await app3.close();
    });
  });
});
