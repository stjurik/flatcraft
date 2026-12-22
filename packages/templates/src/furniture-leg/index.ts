/**
 * Меблева ніжка — TemplateDefinition (ADR-033), специфікація
 * `docs/parts/furniture_leg.md`.
 *
 * Радіус гиба — похідний від товщини, тому поля для нього немає. `bends` і
 * `bend_angle_deg` фіксовані специфікацією, у формі їх не показуємо.
 */
import { validateFurnitureLeg } from "@flatcraft/cad-engine";
import {
  FURNITURE_LEG_DEFAULT_PARAMETERS,
  FurnitureLegParametersSchema,
  type FurnitureLegParameters,
} from "@flatcraft/types";
import type { z } from "zod";

import type { TemplateDefinition } from "../definition.js";

const HIDDEN_FIELDS = new Set(["bends", "bend_angle_deg"]);
const VISIBLE_FIELDS = Object.keys(FurnitureLegParametersSchema.shape).filter(
  (field) => !HIDDEN_FIELDS.has(field),
);

const BENDS_NOTE = "2 гиби по 90°, радіус підбирається за товщиною. Холоднокатана сталь 2–5 мм.";

function legSummary(p: FurnitureLegParameters): string {
  const holes = p.hole_rows * p.hole_cols;
  // Під час набору значення бувають нецілі й від'ємні: про них каже помилка поля.
  const valid = [p.hole_rows, p.hole_cols].every((n) => Number.isInteger(n) && n >= 0);
  if (!valid) return BENDS_NOTE;
  const holesNote = holes > 0 ? `Отворів під шурупи: ${holes}, Ø4 мм` : "Без отворів";
  return `${holesNote}. ${BENDS_NOTE}`;
}

export const furnitureLegDefinition: TemplateDefinition<FurnitureLegParameters> = {
  slug: "furniture_leg",
  process: "sheet_metal",
  labels: { uk: "Меблева ніжка", en: "Furniture leg" },
  // Каст — через `.default()` на `bends`, як у `z-bracket/index.ts`.
  schema: FurnitureLegParametersSchema as unknown as z.ZodType<FurnitureLegParameters>,
  defaults: FURNITURE_LEG_DEFAULT_PARAMETERS,
  ui: {
    scene: { kind: "composed" },
    extraControls: [{ kind: "summary", render: legSummary, testId: "furniture-leg-summary" }],
    visibleFields: VISIBLE_FIELDS,
    thumbSlug: "furniture_leg",
  },
  validators: [validateFurnitureLeg],
  capabilities: ["bends", "profile", "mount_holes"],
};
