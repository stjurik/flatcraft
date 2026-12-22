/**
 * Меблева ніжка (C-профіль): радіус за товщиною, розкладка отворів, профіль для
 * 3D-прев'ю. Pure-функції.
 *
 * Розкладка — дзеркало `layout_furniture_leg_holes`
 * (`workers/cad/flatcraft_cad/unfold.py`). Паритет тримає спільна фікстура
 * `workers/cad/tests/fixtures/furniture_leg_holes.json`: її звіряють обидві сторони.
 */
import type { FurnitureLegParameters } from "@flatcraft/types";

import { bakedSpec } from "../generated/baked-spec.js";
import type { BendMachineSpec } from "../spec.js";
import type { ShapeCommand } from "./shape-command.js";

/** §6 специфікації: інші товщини й матеріали у v1 не пропонуються. */
export const FURNITURE_LEG_THICKNESSES_MM: readonly number[] = [2, 3, 4, 5];
export const FURNITURE_LEG_MATERIALS: readonly string[] = ["cold_rolled_steel"];
export const FURNITURE_LEG_HOLE_DIAMETER_MM = 4;

/**
 * Найменший дозволений радіус для товщини; `null` — такої товщини немає в матриці.
 * Сервер передає матрицю з YAML (її ж читає воркер), браузер — запечену.
 */
export function furnitureLegBendRadiusMm(
  thicknessMm: number,
  spec: BendMachineSpec = bakedSpec,
): number | null {
  const row = spec.capability_matrix.find((r) => r.thickness_mm === thicknessMm);
  return row ? Math.min(...row.allowed_inner_radius_mm) : null;
}

export interface FurnitureLegHole {
  /** Від вільного краю пластини A. */
  readonly xMm: number;
  /** Від краю ширини C. */
  readonly yMm: number;
}

export type FurnitureLegHoleLayout =
  | { readonly ok: true; readonly holes: readonly FurnitureLegHole[] }
  | {
      readonly ok: false;
      readonly field: "plate_length_mm" | "hole_rows" | "hole_cols";
      readonly message: string;
    };

type HoleLayoutParameters = Pick<
  FurnitureLegParameters,
  "plate_length_mm" | "width_mm" | "hole_rows" | "hole_cols"
>;

/**
 * Ряд біля вертикалі стоїть за 20 мм від краю A (місце для викрутки), але не
 * ближче, ніж дозволяє гиб (`docs/parts/furniture_leg.md` §4–§5).
 */
export function layoutFurnitureLegHoles(
  parameters: HoleLayoutParameters,
  thicknessMm: number,
  bendRadiusMm: number,
): FurnitureLegHoleLayout {
  const { plate_length_mm: plate, width_mm: width, hole_rows: rows, hole_cols: cols } = parameters;
  // Під час набору сюди доходить і 1.5: без відмови 3D показав би отвори, яких
  // не буде в кресленні (ADR-026).
  if (!isHoleCount(rows)) {
    return { ok: false, field: "hole_rows", message: "Вкажіть цілу кількість рядів отворів." };
  }
  if (!isHoleCount(cols)) {
    return { ok: false, field: "hole_cols", message: "Вкажіть цілу кількість колонок отворів." };
  }
  if (rows === 0 || cols === 0) return { ok: true, holes: [] };

  const d = FURNITURE_LEG_HOLE_DIAMETER_MM;
  const margin = (sideMm: number) => Math.max(sideMm < 50 ? 2 * d : 4 * d, d / 2 + 2 * thicknessMm);
  const pitchMin = d + 2 * thicknessMm;

  const fromBend = Math.max(20, 3 * thicknessMm + 2 * bendRadiusMm + d / 2);
  const anchor = plate - fromBend;
  const marginA = margin(plate);
  const zoneA = anchor - marginA;
  if (zoneA < 0) {
    return {
      ok: false,
      field: "plate_length_mm",
      message: `Збільшіть довжину монтажної пластини до ${fmt(marginA + fromBend)} мм: зараз отвори на ній не вміщуються.`,
    };
  }
  const needA = (rows - 1) * pitchMin;
  if (zoneA < needA) {
    return {
      ok: false,
      field: "hole_rows",
      message: `Зменшіть кількість рядів отворів або подовжіть монтажну пластину до ${fmt(marginA + fromBend + needA)} мм.`,
    };
  }

  const marginC = margin(width);
  const zoneC = width - 2 * marginC;
  const needC = (cols - 1) * pitchMin;
  if (zoneC < needC) {
    return {
      ok: false,
      field: "hole_cols",
      message: `Колонок отворів (${cols}) забагато для ширини ${fmt(width)} мм: зменшіть їх кількість або змініть ширину.`,
    };
  }

  const xs = spread(rows, marginA, zoneA, anchor);
  const ys = spread(cols, marginC, zoneC, width / 2);
  return { ok: true, holes: xs.flatMap((xMm) => ys.map((yMm) => ({ xMm, yMm }))) };
}

function isHoleCount(n: number): boolean {
  return Number.isInteger(n) && n >= 0;
}

/**
 * Центри отворів у координатах 3D-профілю (X — від стінки, Z — уздовж ширини):
 * розкладка рахує від вільного краю пластини, стінка стоїть на X = 0.
 */
export function furnitureLegHoleCenters(
  parameters: Pick<FurnitureLegParameters, "plate_length_mm" | "height_mm">,
  thicknessMm: number,
  holes: readonly FurnitureLegHole[],
): ReadonlyArray<readonly [x: number, y: number, z: number]> {
  const y = parameters.height_mm - thicknessMm / 2;
  return holes.map(({ xMm, yMm }) => [parameters.plate_length_mm - xMm, y, yMm] as const);
}

function spread(count: number, start: number, zone: number, single: number): number[] {
  if (count === 1) return [single];
  return Array.from({ length: count }, (_, i) => start + (zone * i) / (count - 1));
}

function fmt(n: number): string {
  return Number(n.toFixed(2)).toString();
}

export interface FurnitureLegGeometryInputs {
  readonly parameters: Pick<
    FurnitureLegParameters,
    "plate_length_mm" | "height_mm" | "foot_length_mm"
  >;
  readonly thicknessMm: number;
  readonly bendRadiusMm: number;
}

/**
 * Контур профілю у площині XY (extrude по Z = width_mm), CCW:
 *   - стінка H: x ∈ [0, t];  лапка B: y ∈ [0, t];  пластина A: y ∈ [H - t, H].
 * Кидає Error на невалідному профілі — викликати лише після
 * `validateFurnitureLeg` (render-gate, ADR-026).
 */
export function buildFurnitureLegShapeCommands(inputs: FurnitureLegGeometryInputs): ShapeCommand[] {
  const { plate_length_mm: a, height_mm: h, foot_length_mm: b } = inputs.parameters;
  const t = inputs.thicknessMm;
  const r = inputs.bendRadiusMm;
  const ro = r + t;

  if (!(t > 0) || !(r > 0)) throw new Error(`thickness/radius must be > 0, got ${t}/${r}`);
  if (!(a > ro) || !(b > ro) || !(h > 2 * ro)) {
    throw new Error(`furniture_leg A=${a} H=${h} B=${b} too small for t+r=${ro}`);
  }

  const arc = (
    cy: number,
    radius: number,
    startAngleRad: number,
    endAngleRad: number,
    clockwise: boolean,
  ): ShapeCommand => ({
    kind: "absarc",
    cx: ro,
    cy,
    radius,
    startAngleRad,
    endAngleRad,
    clockwise,
  });

  return [
    { kind: "moveTo", x: ro, y: 0 },
    // Лапка B.
    { kind: "lineTo", x: b, y: 0 },
    { kind: "lineTo", x: b, y: t },
    { kind: "lineTo", x: ro, y: t },
    // Внутрішні сторони гибів і стінки.
    arc(ro, r, -Math.PI / 2, -Math.PI, true),
    { kind: "lineTo", x: t, y: h - ro },
    arc(h - ro, r, Math.PI, Math.PI / 2, true),
    // Пластина A.
    { kind: "lineTo", x: a, y: h - t },
    { kind: "lineTo", x: a, y: h },
    { kind: "lineTo", x: ro, y: h },
    // Зовнішні сторони.
    arc(h - ro, ro, Math.PI / 2, Math.PI, false),
    { kind: "lineTo", x: 0, y: ro },
    arc(ro, ro, Math.PI, (3 * Math.PI) / 2, false),
    { kind: "closePath" },
  ];
}
