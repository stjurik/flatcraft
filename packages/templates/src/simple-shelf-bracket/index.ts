/**
 * Полицетримач простий — TemplateDefinition (ADR-033), специфікація
 * `docs/parts/simple_shelf_bracket.md`.
 *
 * У формі лише катет: решта розмірів похідні, гиби сталі.
 */
import {
  simpleShelfBracketHoleDiameterMm,
  simpleShelfBracketStrapWidthMm,
} from "@flatcraft/cad-engine/geometry";
import { validateSimpleShelfBracket } from "@flatcraft/cad-engine";
import {
  SIMPLE_SHELF_BRACKET_DEFAULT_PARAMETERS,
  SimpleShelfBracketParametersSchema,
  type SimpleShelfBracketParameters,
} from "@flatcraft/types";
import type { z } from "zod";

import type { TemplateDefinition } from "../definition.js";

// DXF містить одну деталь, а на полицю потрібно дві.
const KIT_NOTE = "Комплект: 2 однакові деталі, замовляйте дві.";

function bracketSummary({ leg_mm: leg }: SimpleShelfBracketParameters): string {
  // Під час набору значення буває порожнім або поза межами: про це каже помилка поля.
  if (!(leg >= 100 && leg <= 300)) return KIT_NOTE;
  const strap = simpleShelfBracketStrapWidthMm(leg);
  const hole = simpleShelfBracketHoleDiameterMm(leg);
  return `Смуга ${strap} мм, отвори 4 × Ø${hole} мм. ${KIT_NOTE}`;
}

export const simpleShelfBracketDefinition: TemplateDefinition<SimpleShelfBracketParameters> = {
  slug: "simple_shelf_bracket",
  process: "sheet_metal",
  labels: { uk: "Полицетримач простий", en: "Simple shelf bracket" },
  // Каст — через `.default()` на `bends`, як у `z-bracket/index.ts`.
  schema: SimpleShelfBracketParametersSchema as unknown as z.ZodType<SimpleShelfBracketParameters>,
  defaults: SIMPLE_SHELF_BRACKET_DEFAULT_PARAMETERS,
  ui: {
    scene: { kind: "composed" },
    extraControls: [
      { kind: "summary", render: bracketSummary, testId: "simple-shelf-bracket-summary" },
    ],
    visibleFields: ["leg_mm"],
    thumbSlug: "simple_shelf_bracket",
  },
  validators: [validateSimpleShelfBracket],
  capabilities: ["bends", "profile", "mount_holes"],
};
