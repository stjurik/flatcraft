/**
 * Гейт меблевої ніжки: товщина, профіль, розкладка отворів, матеріал.
 * Дзеркало `workers/cad/flatcraft_cad/validate/furniture_leg.py` (ті самі коди).
 *
 * `validateFurnitureLeg` — ще й render-gate 3D-сцени (ADR-026), тому перевіряє
 * профіль сам, не покладаючись на Zod: під час набору числа сцена отримує й
 * значення поза діапазоном.
 */
import type { FurnitureLegParameters } from "@flatcraft/types";

import {
  FURNITURE_LEG_MATERIALS,
  FURNITURE_LEG_THICKNESSES_MM,
  furnitureLegBendRadiusMm,
  layoutFurnitureLegHoles,
} from "../geometry/furniture-leg.js";

export type FurnitureLegGateCode =
  | "MATERIAL_NOT_ALLOWED"
  | "THICKNESS_NOT_ALLOWED"
  | "FLANGE_TOO_SHORT"
  | "HOLES_DO_NOT_FIT";

export interface FurnitureLegGateError {
  readonly field: string;
  readonly code: FurnitureLegGateCode;
  readonly value: number | string;
  readonly message: string;
}

export function validateFurnitureLeg(
  parameters: FurnitureLegParameters,
  thicknessMm: number,
): FurnitureLegGateError[] {
  const radius = FURNITURE_LEG_THICKNESSES_MM.includes(thicknessMm)
    ? furnitureLegBendRadiusMm(thicknessMm)
    : null;
  if (radius === null) {
    return [
      {
        field: "thickness_mm",
        code: "THICKNESS_NOT_ALLOWED",
        value: thicknessMm,
        message: `Оберіть товщину меблевої ніжки: ${FURNITURE_LEG_THICKNESSES_MM.join(", ")} мм.`,
      },
    ];
  }

  const setback = thicknessMm + radius;
  const segments = [
    ["plate_length_mm", setback, "монтажна пластина закоротка"],
    ["height_mm", 2 * setback, "ніжка занизька"],
    ["foot_length_mm", setback, "опорна лапка закоротка"],
    ["width_mm", 0, "ніжка завузька"],
  ] as const;
  // `!(x > min)` — щоб і NaN з порожнього поля не дійшов до сцени.
  const short = segments.filter(([field, min]) => !(parameters[field] > min));
  if (short.length > 0) {
    return short.map(([field, min, what]) => ({
      field,
      code: "FLANGE_TOO_SHORT",
      value: parameters[field],
      message: `Збільшіть розмір: ${what} для гиба, треба більше ${min} мм.`,
    }));
  }

  const layout = layoutFurnitureLegHoles(parameters, thicknessMm, radius);
  if (layout.ok) return [];
  return [
    {
      field: layout.field,
      code: "HOLES_DO_NOT_FIT",
      value: parameters[layout.field],
      message: layout.message,
    },
  ];
}

export function validateFurnitureLegMaterial(materialCode: string): FurnitureLegGateError[] {
  if (FURNITURE_LEG_MATERIALS.includes(materialCode)) return [];
  return [
    {
      field: "material_code",
      code: "MATERIAL_NOT_ALLOWED",
      value: materialCode,
      message: "Меблева ніжка виготовляється лише з холоднокатаної сталі.",
    },
  ];
}
