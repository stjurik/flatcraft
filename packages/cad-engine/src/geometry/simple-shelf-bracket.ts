/**
 * Полицетримач простий: похідні розміри й геометрія 3D-прев'ю. Pure-функції.
 * Формули — `docs/parts/simple_shelf_bracket.md` §3–§6, дзеркало
 * `workers/cad/flatcraft_cad/templates/simple_shelf_bracket.py`.
 */
import { bakedSpec } from "../generated/baked-spec.js";
import type { BendMachineSpec } from "../spec.js";
import type { ShapeCommand } from "./shape-command.js";

export const SIMPLE_SHELF_BRACKET_THICKNESSES_MM: readonly number[] = [1, 1.5, 2, 2.5, 3];
export const SIMPLE_SHELF_BRACKET_MATERIALS: readonly string[] = [
  "cold_rolled_steel",
  "hot_rolled_steel",
  "stainless_304",
  "stainless_430",
];

/**
 * Найбільший коефіцієнт «отвір — гиб» серед матеріалів деталі. Сцена не знає
 * матеріалу; у холоднокатаної сталі (2.0) отвір у кресленні може бути до 1.5 мм
 * ближче до гибу, ніж у 3D. Точні координати — у DXF.
 */
const PREVIEW_HOLE_TO_BEND_COEFFICIENT = 2.5;

/**
 * Найменший дозволений радіус; `null` — товщина не для цієї деталі. Сервер
 * передає матрицю з YAML (її ж читає воркер), браузер — запечену.
 */
export function simpleShelfBracketBendRadiusMm(
  thicknessMm: number,
  spec: BendMachineSpec = bakedSpec,
): number | null {
  if (!SIMPLE_SHELF_BRACKET_THICKNESSES_MM.includes(thicknessMm)) return null;
  const row = spec.capability_matrix.find((r) => r.thickness_mm === thicknessMm);
  return row ? Math.min(...row.allowed_inner_radius_mm) : null;
}

/** 44 % катета, вгору до кратного 5. */
export function simpleShelfBracketStrapWidthMm(legMm: number): number {
  return Math.ceil((legMm * 44) / 500) * 5;
}

/** Довжина полички вздовж гибу: смуга йде під 45°. */
export function simpleShelfBracketEdgeMm(legMm: number): number {
  return simpleShelfBracketStrapWidthMm(legMm) * Math.SQRT2;
}

export function simpleShelfBracketFlangeWidthMm(legMm: number, thicknessMm: number): number {
  if (legMm > 200) return 30;
  return thicknessMm >= 2.5 ? 25 : 20;
}

export function simpleShelfBracketHoleDiameterMm(legMm: number): number {
  return legMm > 200 ? 4.5 : 3.5;
}

/**
 * Контур похилої смуги у площині XY (extrude по Z = товщина): стіна — x = 0,
 * дошка — y = 0, деталь у x ≥ 0, y ≤ 0. Кінці доходять до зовнішніх площин
 * поличок, як у моделі воркера.
 */
export function buildSimpleShelfBracketStrapCommands(
  legMm: number,
  thicknessMm: number,
  bendRadiusMm: number,
): ShapeCommand[] {
  const edge = simpleShelfBracketEdgeMm(legMm);
  const setback = thicknessMm + bendRadiusMm;
  const points: ReadonlyArray<readonly [x: number, y: number]> = [
    [0, -legMm],
    [setback, -legMm],
    [legMm, -setback],
    [legMm, 0],
    [legMm - edge, 0],
    [legMm - edge, -setback],
    [setback, edge - legMm],
    [0, edge - legMm],
  ];
  return [
    ...points.map(([x, y], i): ShapeCommand => ({ kind: i === 0 ? "moveTo" : "lineTo", x, y })),
    { kind: "closePath" },
  ];
}

export interface SimpleShelfBracketHole {
  readonly flange: "wall" | "board";
  readonly position: readonly [x: number, y: number, z: number];
}

/** Центри отворів у координатах контуру смуги; Z — від її зовнішньої площини. */
export function simpleShelfBracketHoleCenters(
  legMm: number,
  thicknessMm: number,
  bendRadiusMm: number,
): readonly SimpleShelfBracketHole[] {
  const edge = simpleShelfBracketEdgeMm(legMm);
  const setback = thicknessMm + bendRadiusMm;
  const flat = simpleShelfBracketFlangeWidthMm(legMm, thicknessMm) - setback;
  // Посередині плоскої частини, але не ближче до гибу, ніж дозволяє технологія.
  const fromBend = Math.max(
    flat / 2,
    PREVIEW_HOLE_TO_BEND_COEFFICIENT * thicknessMm +
      bendRadiusMm +
      simpleShelfBracketHoleDiameterMm(legMm) / 2,
  );
  const z = setback + fromBend;
  const alongEdge = [edge / 3, (2 * edge) / 3];
  return [
    ...alongEdge.map(
      (d): SimpleShelfBracketHole => ({
        flange: "wall",
        position: [thicknessMm / 2, d - legMm, z],
      }),
    ),
    ...alongEdge.map(
      (d): SimpleShelfBracketHole => ({
        flange: "board",
        position: [legMm - d, -thicknessMm / 2, z],
      }),
    ),
  ];
}
