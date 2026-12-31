import { SIMPLE_SHELF_BRACKET_DEFAULT_PARAMETERS } from "@flatcraft/types";
import { describe, expect, it } from "vitest";

import { bakedSpec } from "../generated/baked-spec.js";
import { sheetDimensionsFor, validateExportBends, validateExportProfile } from "./export-gate.js";

describe("полицетримач простий: катет поза межами", () => {
  // Зайва цифра в полі: форма перевіряє ще не схвалене Zod-схемою значення.
  it.each([5000, 20, Number.NaN])("%s → лише помилка катета, без порад про ширину", (leg_mm) => {
    const body = {
      template_slug: "simple_shelf_bracket" as const,
      parameters: { ...SIMPLE_SHELF_BRACKET_DEFAULT_PARAMETERS, leg_mm },
      material_code: "cold_rolled_steel" as const,
      thickness_mm: 2,
    };
    expect(validateExportBends(body, bakedSpec)).toEqual([]);
    expect(sheetDimensionsFor(body, bakedSpec)).toBeNull();
    expect(validateExportProfile(body).map((e) => e.code)).toEqual(["LEG_OUT_OF_RANGE"]);
  });
});
