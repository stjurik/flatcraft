import {
  FURNITURE_LEG_DEFAULT_PARAMETERS as D,
  type ExportRequest,
  type FurnitureLegParameters,
} from "@flatcraft/types";
import { describe, expect, it } from "vitest";

import { bakedSpec } from "../generated/baked-spec.js";
import {
  buildFurnitureLegShapeCommands,
  furnitureLegBendRadiusMm,
} from "../geometry/furniture-leg.js";
import {
  sheetDimensionsFor,
  validateExportBends,
  validateExportHoles,
  validateExportPerforation,
  validateExportProfile,
  validateExportSheet,
} from "./export-gate.js";
import { validateFurnitureLeg } from "./furniture-leg.js";

// Той самий набір викликів, що й у `POST /exports` (apps/api/src/routes/exports.ts).
function gate(over: Partial<FurnitureLegParameters> = {}, t = 2, material = "cold_rolled_steel") {
  const body: ExportRequest = {
    template_slug: "furniture_leg",
    parameters: { ...D, ...over },
    material_code: material,
    thickness_mm: t,
  };
  return [
    ...validateExportProfile(body),
    ...validateExportBends(body, bakedSpec),
    ...validateExportPerforation(body),
    ...validateExportSheet(body, bakedSpec),
    ...validateExportHoles(body, bakedSpec),
  ].map((e) => [e.field, e.code]);
}

describe("серверний гейт furniture_leg", () => {
  it.each([2, 3, 4])("t=%d мм на дефолтах — валідно", (t) => {
    expect(gate({}, t)).toEqual([]);
  });

  it("t=5 мм: на дефолтній ширині 45 мм друга колонка валідна, на 30 мм — ні", () => {
    expect(gate({ plate_length_mm: 100 }, 5)).toEqual([]);
    expect(gate({ plate_length_mm: 100, width_mm: 30 }, 5)).toEqual([
      ["hole_cols", "HOLES_DO_NOT_FIT"],
    ]);
  });

  it.each([1, 2.5, 6, 999])("t=%d мм — рівно одна помилка про товщину", (t) => {
    expect(gate({}, t)).toEqual([["thickness_mm", "THICKNESS_NOT_ALLOWED"]]);
  });

  it.each(["hot_rolled_steel", "galvanized_steel", "stainless_304", "aluminum_5754", "unknown"])(
    "%s — рівно одна помилка про матеріал",
    (material) => {
      expect(gate({}, 2, material)).toEqual([["material_code", "MATERIAL_NOT_ALLOWED"]]);
    },
  );

  it("отвори не вміщуються — помилка на полі, яке треба змінити", () => {
    expect(gate({ plate_length_mm: 50, hole_rows: 3 })).toEqual([
      ["hole_rows", "HOLES_DO_NOT_FIT"],
    ]);
    expect(gate({ plate_length_mm: 50, hole_rows: 0 })).toEqual([]);
    expect(gate({ plate_length_mm: 50, hole_rows: 3, hole_cols: 0 })).toEqual([]);
  });

  it("полиця, коротша за мінімум верстата, — помилка гибу", () => {
    // 5 мм > t + R = 3 мм, тож профіль валідний, а верстат такої полиці не гне.
    expect(gate({ foot_length_mm: 5 }).length).toBeGreaterThan(0);
  });

  it("радіус береться з переданої матриці, а не із запеченої", () => {
    const body: ExportRequest = {
      template_slug: "furniture_leg",
      parameters: { ...D },
      material_code: "cold_rolled_steel",
      thickness_mm: 2,
    };
    const spec = {
      ...bakedSpec,
      capability_matrix: bakedSpec.capability_matrix.map((row) =>
        row.thickness_mm === 2 ? { ...row, allowed_inner_radius_mm: [4] } : row,
      ),
    };
    expect(validateExportBends(body, spec)).toEqual([]);
    expect(sheetDimensionsFor(body, spec)?.heightMm).not.toBe(
      sheetDimensionsFor(body, bakedSpec)?.heightMm,
    );
  });
});

describe("validateFurnitureLeg як render-gate (ADR-026)", () => {
  // Під час набору числа сцена бачить і значення поза Zod-діапазоном.
  it("де гейт мовчить, контур будується", () => {
    const values = [Number.NaN, 0, 3, 6, 9, 10, 18, 19, 50, 200];
    for (const t of [2, 3, 4, 5]) {
      const bendRadiusMm = furnitureLegBendRadiusMm(t) ?? 0;
      for (const plate_length_mm of values) {
        for (const height_mm of values) {
          for (const foot_length_mm of values) {
            const parameters = { ...D, plate_length_mm, height_mm, foot_length_mm };
            const ok = validateFurnitureLeg(parameters, t).length === 0;
            const build = () =>
              buildFurnitureLegShapeCommands({ parameters, thicknessMm: t, bendRadiusMm });
            if (ok) expect(build).not.toThrow();
          }
        }
      }
    }
  });

  it.each([
    ["hole_rows", 1.5],
    ["hole_rows", 0.5],
    ["hole_rows", -1],
    ["hole_cols", 1.5],
    ["hole_cols", Number.NaN],
    ["width_mm", 0],
    ["width_mm", Number.NaN],
  ] as const)("%s = %d — сцена не рендериться", (field, value) => {
    const over = field === "width_mm" ? { width_mm: value, hole_rows: 0 } : { [field]: value };
    expect(validateFurnitureLeg({ ...D, ...over }, 2).map((e) => e.field)).toEqual([field]);
  });

  it("закороткий сегмент — FLANGE_TOO_SHORT на своєму полі", () => {
    expect(validateFurnitureLeg({ ...D, height_mm: 6 }, 2).map((e) => [e.field, e.code])).toEqual([
      ["height_mm", "FLANGE_TOO_SHORT"],
    ]);
  });
});
