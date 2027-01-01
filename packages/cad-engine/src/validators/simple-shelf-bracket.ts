/**
 * Гейт полицетримача простого: матеріал, товщина, катет.
 * Дзеркало `workers/cad/flatcraft_cad/validate/simple_shelf_bracket.py` (ті самі
 * коди; межі катета у воркері тримає Pydantic-модель).
 *
 * `validateSimpleShelfBracket` — ще й render-gate 3D-сцени (ADR-026), тому
 * перевіряє катет сам: під час набору сцена отримує й значення поза діапазоном.
 */
import type { SimpleShelfBracketParameters } from "@flatcraft/types";

import {
  SIMPLE_SHELF_BRACKET_MATERIALS,
  SIMPLE_SHELF_BRACKET_THICKNESSES_MM,
} from "../geometry/simple-shelf-bracket.js";

export type SimpleShelfBracketGateCode =
  | "MATERIAL_NOT_ALLOWED"
  | "THICKNESS_NOT_ALLOWED"
  | "LEG_OUT_OF_RANGE";

export interface SimpleShelfBracketGateError {
  readonly field: string;
  readonly code: SimpleShelfBracketGateCode;
  readonly value: number | string;
  readonly message: string;
}

export function validateSimpleShelfBracket(
  parameters: Pick<SimpleShelfBracketParameters, "leg_mm">,
  thicknessMm: number,
): SimpleShelfBracketGateError[] {
  if (!SIMPLE_SHELF_BRACKET_THICKNESSES_MM.includes(thicknessMm)) {
    return [
      {
        field: "thickness_mm",
        code: "THICKNESS_NOT_ALLOWED",
        value: thicknessMm,
        message: `Оберіть товщину полицетримача: ${SIMPLE_SHELF_BRACKET_THICKNESSES_MM.join(", ")} мм.`,
      },
    ];
  }
  const leg = parameters.leg_mm;
  // Заперечення цілого — щоб і NaN з порожнього поля не дійшов до сцени.
  if (!(leg >= 100 && leg <= 300)) {
    return [
      {
        field: "leg_mm",
        code: "LEG_OUT_OF_RANGE",
        value: leg,
        message: "Вкажіть катет від 100 до 300 мм.",
      },
    ];
  }
  return [];
}

export function validateSimpleShelfBracketMaterial(
  materialCode: string,
): SimpleShelfBracketGateError[] {
  if (SIMPLE_SHELF_BRACKET_MATERIALS.includes(materialCode)) return [];
  return [
    {
      field: "material_code",
      code: "MATERIAL_NOT_ALLOWED",
      value: materialCode,
      message:
        "Полицетримач виготовляється лише зі звичайної (холодно- чи гарячекатаної) або нержавійної сталі.",
    },
  ];
}
