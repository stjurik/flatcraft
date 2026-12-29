/**
 * Приймання «Полицетримача простого» на сайті. Пише Архітектор до коду; виконавець не змінює.
 *
 * Заготовку, радіус і поличку тест рахує сам, із таблиць постановки, а не з коду сайту.
 */
import {
  bakedSpec,
  sheetDimensionsFor,
  validateExportBends,
  validateExportProfile,
  validateExportSheet,
} from "@flatcraft/cad-engine";
import { ExportRequestSchema, type ExportRequest } from "@flatcraft/types";
import { describe, expect, it } from "vitest";

import { TEMPLATE_REGISTRY } from "../src/registry.js";

const SLUG = "simple_shelf_bracket";
const RADIUS: ReadonlyArray<readonly [t: number, r: number]> = [
  [1, 1],
  [1.5, 1],
  [2, 1],
  [2.5, 2.5],
  [3, 2.5],
];
const K = {
  cold_rolled_steel: 0.4,
  hot_rolled_steel: 0.42,
  stainless_304: 0.45,
  stainless_430: 0.44,
};
const LEGS = Array.from({ length: 41 }, (_, i) => 100 + 5 * i);

interface Definition {
  readonly labels: { readonly uk: string; readonly en: string };
  readonly schema: { safeParse(value: unknown): { readonly success: boolean } };
  readonly defaults: Readonly<Record<string, unknown>>;
  readonly ui: {
    readonly visibleFields?: readonly string[];
    readonly extraControls?: ReadonlyArray<{
      readonly kind: string;
      readonly testId?: string;
      readonly render?: (params: unknown) => string;
    }>;
  };
  readonly validators: ReadonlyArray<
    (params: unknown, thicknessMm: number) => ReadonlyArray<{ readonly field: string }>
  >;
}

function definition(): Definition {
  const found = (TEMPLATE_REGISTRY as unknown as Record<string, Definition | undefined>)[SLUG];
  if (!found) throw new Error(`${SLUG} немає в TEMPLATE_REGISTRY`);
  return found;
}

function parse(leg: unknown, thickness: number, material: string) {
  return ExportRequestSchema.safeParse({
    template_slug: SLUG,
    parameters: { ...definition().defaults, leg_mm: leg },
    material_code: material,
    thickness_mm: thickness,
  });
}

function request(leg: number, thickness: number, material = "cold_rolled_steel"): ExportRequest {
  const parsed = parse(leg, thickness, material);
  if (!parsed.success) throw parsed.error;
  return parsed.data;
}

function gate(body: ExportRequest) {
  return [
    ...validateExportBends(body, bakedSpec),
    ...validateExportProfile(body),
    ...validateExportSheet(body, bakedSpec),
  ];
}

function summary(leg: number): string {
  const control = definition().ui.extraControls?.find((c) => c.kind === "summary");
  expect(control?.testId).toBe("simple-shelf-bracket-summary");
  return control?.render?.({ ...definition().defaults, leg_mm: leg }) ?? "";
}

describe("Полицетримач простий: приймання сайту", () => {
  it("назва двома мовами, катет 200, у формі лише катет", () => {
    const { labels, defaults, ui } = definition();
    expect(labels).toEqual({ uk: "Полицетримач простий", en: "Simple shelf bracket" });
    expect(defaults["leg_mm"]).toBe(200);
    expect(ui.visibleFields).toEqual(["leg_mm"]);
  });

  it("катет: від 100 до 300, крок 5", () => {
    for (const leg of LEGS) {
      expect(parse(leg, 2, "cold_rolled_steel").success, String(leg)).toBe(true);
    }
    for (const leg of [95, 99, 202, 301, 305, Number.NaN, "200", null]) {
      expect(parse(leg, 2, "cold_rolled_steel").success, String(leg)).toBe(false);
      expect(definition().schema.safeParse({ ...definition().defaults, leg_mm: leg }).success).toBe(
        false,
      );
    }
  });

  it("гиби лише вниз і лише 90°", () => {
    const body = request(200, 2);
    for (const extra of [
      { bends: [{ direction: "up" }, { direction: "down" }] },
      { bend_angle_deg: 45 },
    ]) {
      const parameters = { ...body.parameters, ...extra };
      expect(ExportRequestSchema.safeParse({ ...body, parameters }).success).toBe(false);
    }
  });

  it("усі дозволені поєднання проходять, заготовка така сама, як у воркера", () => {
    for (const [t, r] of RADIUS) {
      for (const [material, k] of Object.entries(K)) {
        for (const leg of LEGS) {
          const label = `${leg} / ${t} / ${material}`;
          const body = request(leg, t, material);
          expect(gate(body), label).toEqual([]);
          const flange = leg > 200 ? 30 : t >= 2.5 ? 25 : 20;
          const allowance = (Math.PI / 2) * (r + k * (r / t < 1 ? 0.85 : 1) * t);
          const blank = leg + flange + allowance - 2 * (t + r);
          const dims = sheetDimensionsFor(body, bakedSpec);
          expect(dims?.widthMm, label).toBeCloseTo(blank, 6);
          expect(dims?.heightMm, label).toBeCloseTo(blank, 6);
        }
      }
    }
  });

  it("контрольний приклад: заготовка 216.64 × 216.64 мм", () => {
    expect(sheetDimensionsFor(request(200, 2), bakedSpec)?.widthMm).toBeCloseTo(216.64, 2);
  });

  it.each([0.5, 0.8, 1.2, 1.8, 4, 5, 8])("товщина %d мм → одна зрозуміла відмова", (thickness) => {
    const errors = gate(request(200, thickness));
    expect(errors.map((e) => e.field)).toEqual(["thickness_mm"]);
    expect(errors[0]?.message).toContain("1, 1.5, 2, 2.5, 3 мм");
  });

  it.each(["galvanized_steel", "aluminum_5754", "aluminum_amg3"])("матеріал %s → відмова", (m) => {
    const errors = gate(request(200, 2, m));
    expect(errors.map((e) => [e.field, e.code])).toEqual([
      ["material_code", "MATERIAL_NOT_ALLOWED"],
    ]);
    expect(errors[0]?.message).toMatch(/сталі/);
  });

  it("render-gate: 3D лише для дозволених катета й товщини", () => {
    const { validators, defaults } = definition();
    const issues = (leg: unknown, thickness: number) =>
      validators.flatMap((v) => v({ ...defaults, leg_mm: leg }, thickness)).map((e) => e.field);
    for (const leg of LEGS) for (const [t] of RADIUS) expect(issues(leg, t)).toEqual([]);
    for (const leg of [0, -5, 20, 99, 301, 5000, Number.NaN]) {
      expect(issues(leg, 2), String(leg)).toEqual(["leg_mm"]);
    }
    expect(issues(200, 4)).toEqual(["thickness_mm"]);
  });

  it("підсумок: ширина смуги, отвори, комплект", () => {
    for (const [leg, strap, hole] of [
      [100, "45", "3.5"],
      [105, "50", "3.5"],
      [200, "90", "3.5"],
      [205, "95", "4.5"],
      [300, "135", "4.5"],
    ] as const) {
      const text = summary(leg);
      expect(text).toContain(`Смуга ${strap} мм`);
      expect(text).toContain(`Ø${hole} мм`);
      expect(text).toContain("Комплект: 2 однакові деталі");
    }
    expect(summary(Number.NaN)).not.toMatch(/NaN/);
  });
});
