import { readFileSync } from "node:fs";
import { fileURLToPath } from "node:url";

import { FURNITURE_LEG_DEFAULT_PARAMETERS as D, type ExportRequest } from "@flatcraft/types";
import { describe, expect, it } from "vitest";

import { bakedSpec } from "../generated/baked-spec.js";
import { sheetDimensionsFor } from "../validators/export-gate.js";
import {
  buildFurnitureLegShapeCommands,
  furnitureLegBendRadiusMm,
  furnitureLegHoleCenters,
  layoutFurnitureLegHoles,
} from "./furniture-leg.js";

interface Case {
  readonly plate_length_mm: number;
  readonly width_mm: number;
  readonly thickness_mm: number;
  readonly hole_rows: number;
  readonly hole_cols: number;
  readonly bend_radius_mm: number;
  readonly holes?: ReadonlyArray<readonly [number, number]>;
  readonly length_mm?: number;
  readonly error_field?: string;
}

// Рахує Python-воркер (`workers/cad/tests/test_furniture_leg_parity.py`).
const cases = JSON.parse(
  readFileSync(
    fileURLToPath(
      new URL("../../../../workers/cad/tests/fixtures/furniture_leg_holes.json", import.meta.url),
    ),
    "utf-8",
  ),
) as Case[];

const name = (c: Case) =>
  `A=${c.plate_length_mm} C=${c.width_mm} t=${c.thickness_mm} ${c.hole_rows}×${c.hole_cols}`;

describe("меблева ніжка: паритет із CAD-воркером", () => {
  it("радіус за товщиною", () => {
    for (const c of cases) expect(furnitureLegBendRadiusMm(c.thickness_mm)).toBe(c.bend_radius_mm);
  });

  it("отвори на тих самих координатах, відмова на тому самому полі", () => {
    for (const c of cases) {
      const layout = layoutFurnitureLegHoles(c, c.thickness_mm, c.bend_radius_mm);
      if (!layout.ok) {
        expect(layout.field, name(c)).toBe(c.error_field);
        continue;
      }
      expect(c.error_field, name(c)).toBeUndefined();
      expect(layout.holes.length, name(c)).toBe(c.holes?.length);
      layout.holes.forEach((hole, i) => {
        expect(hole.xMm, name(c)).toBeCloseTo(c.holes?.[i]?.[0] ?? Number.NaN, 5);
        expect(hole.yMm, name(c)).toBeCloseTo(c.holes?.[i]?.[1] ?? Number.NaN, 5);
      });
    }
  });

  it("пластина, на яку не стає й один ряд, — відмова на plate_length_mm", () => {
    // У фікстурі випадку немає: у діапазоні A ≥ 50 мм він недосяжний.
    const layout = layoutFurnitureLegHoles({ ...D, plate_length_mm: 27 }, 2, 1);
    expect(layout).toMatchObject({ ok: false, field: "plate_length_mm" });
    expect(layoutFurnitureLegHoles({ ...D, plate_length_mm: 28, hole_rows: 1 }, 2, 1).ok).toBe(
      true,
    );
  });

  it("габарит розгортки", () => {
    for (const c of cases.filter((x) => x.length_mm !== undefined)) {
      const dims = sheetDimensionsFor(
        {
          template_slug: "furniture_leg",
          parameters: { ...D, plate_length_mm: c.plate_length_mm, width_mm: c.width_mm },
          material_code: "cold_rolled_steel",
          thickness_mm: c.thickness_mm,
        } satisfies ExportRequest,
        bakedSpec,
      );
      expect(dims?.heightMm, name(c)).toBeCloseTo(c.length_mm ?? Number.NaN, 5);
      expect(dims?.widthMm, name(c)).toBe(c.width_mm);
    }
  });
});

describe("отвори у 3D", () => {
  it("один ряд стоїть за 20 мм від стінки, посередині товщини пластини", () => {
    const parameters = { ...D, hole_rows: 1, hole_cols: 1 };
    const layout = layoutFurnitureLegHoles(parameters, 2, 1);
    expect(layout.ok).toBe(true);
    const centers = furnitureLegHoleCenters(parameters, 2, layout.ok ? layout.holes : []);
    expect(centers).toEqual([[20, D.height_mm - 1, D.width_mm / 2]]);
  });
});

it("довжина розгортки росте з кожним із трьох розмірів", () => {
  const length = (over: Partial<typeof D>) =>
    sheetDimensionsFor(
      {
        template_slug: "furniture_leg",
        parameters: { ...D, ...over },
        material_code: "cold_rolled_steel",
        thickness_mm: 2,
      } satisfies ExportRequest,
      bakedSpec,
    )?.heightMm ?? Number.NaN;
  for (const field of ["plate_length_mm", "height_mm", "foot_length_mm"] as const) {
    expect(length({ [field]: D[field] + 10 }) - length({}), field).toBeCloseTo(10, 6);
  }
});

describe("buildFurnitureLegShapeCommands", () => {
  const build = (over: Partial<typeof D> = {}, thicknessMm = 2, bendRadiusMm = 1) =>
    buildFurnitureLegShapeCommands({ parameters: { ...D, ...over }, thicknessMm, bendRadiusMm });

  it("кінець кожної дуги і початок наступного відрізка збігаються, габарит = A × H", () => {
    let pen = { x: Number.NaN, y: Number.NaN };
    const points: Array<{ x: number; y: number }> = [];
    for (const cmd of build()) {
      if (cmd.kind === "closePath") continue;
      if (cmd.kind === "absarc") {
        const at = (a: number) => ({
          x: cmd.cx + cmd.radius * Math.cos(a),
          y: cmd.cy + cmd.radius * Math.sin(a),
        });
        // Дуга мусить починатися там, де зупинився контур, — інакше three.js
        // мовчки домалює зайвий відрізок.
        expect(at(cmd.startAngleRad).x).toBeCloseTo(pen.x, 6);
        expect(at(cmd.startAngleRad).y).toBeCloseTo(pen.y, 6);
        // Гиб — чверть кола: з хибним `clockwise` three.js намалює 270°.
        const sweep = cmd.endAngleRad - cmd.startAngleRad;
        expect(Math.abs(sweep)).toBeCloseTo(Math.PI / 2, 6);
        expect(cmd.clockwise).toBe(sweep < 0);
        pen = at(cmd.endAngleRad);
      } else {
        // Прямі — лише горизонтальні або вертикальні.
        if (cmd.kind === "lineTo") {
          expect(Math.min(Math.abs(cmd.x - pen.x), Math.abs(cmd.y - pen.y))).toBeLessThan(1e-6);
        }
        pen = { x: cmd.x, y: cmd.y };
      }
      points.push(pen);
    }
    const first = points[0];
    expect(pen.x).toBeCloseTo(first?.x ?? Number.NaN, 6);
    expect(pen.y).toBeCloseTo(first?.y ?? Number.NaN, 6);
    const xs = points.map((p) => p.x);
    const ys = points.map((p) => p.y);
    expect([Math.min(...xs), Math.max(...xs)].map((v) => Number(v.toFixed(6)))).toEqual([0, 70]);
    expect([Math.min(...ys), Math.max(...ys)].map((v) => Number(v.toFixed(6)))).toEqual([0, 100]);
  });

  it("кидає на профілі, закороткому для гиба", () => {
    expect(() => build({ plate_length_mm: 3 })).toThrow();
    expect(() => build({ foot_length_mm: 3 })).toThrow();
    expect(() => build({ height_mm: 6 })).toThrow();
    expect(() => build({ height_mm: Number.NaN })).toThrow();
    expect(() => build({}, 2, 0)).toThrow();
  });
});
