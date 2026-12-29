import { describe, expect, it } from "vitest";

import { ExportRequestSchema } from "../domain/export.js";
import {
  SIMPLE_SHELF_BRACKET_DEFAULT_PARAMETERS as D,
  SimpleShelfBracketParametersSchema,
} from "./simple-shelf-bracket.js";

const ok = (over: Record<string, unknown>) =>
  SimpleShelfBracketParametersSchema.safeParse({ ...D, ...over }).success;

describe("SimpleShelfBracketParametersSchema", () => {
  it("дефолти валідні", () => {
    expect(SimpleShelfBracketParametersSchema.parse(D)).toEqual(D);
  });

  it("катет 100…300 включно, крок 5", () => {
    expect([100, 105, 300].map((leg_mm) => ok({ leg_mm }))).toEqual([true, true, true]);
    expect([95, 102, 305, Number.NaN].map((leg_mm) => ok({ leg_mm }))).toEqual(
      Array(4).fill(false),
    );
  });

  it("обидва гиби вниз, 90°, рівно два", () => {
    expect(ok({ bends: [{ direction: "up" }, { direction: "down" }] })).toBe(false);
    expect(ok({ bends: [{ direction: "down" }] })).toBe(false);
    expect(ok({ bend_angle_deg: 45 })).toBe(false);
  });

  it("входить у ExportRequestSchema", () => {
    const body = { template_slug: "simple_shelf_bracket", parameters: D, thickness_mm: 2 };
    expect(
      ExportRequestSchema.safeParse({ ...body, material_code: "cold_rolled_steel" }).success,
    ).toBe(true);
  });
});
