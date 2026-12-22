import { describe, expect, it } from "vitest";

import { ExportRequestSchema } from "../domain/export.js";
import {
  FURNITURE_LEG_DEFAULT_PARAMETERS as D,
  FurnitureLegParametersSchema,
} from "./furniture-leg.js";

describe("FurnitureLegParametersSchema", () => {
  it("дефолти валідні", () => {
    expect(FurnitureLegParametersSchema.parse(D)).toEqual(D);
  });

  // Межі — з §3 `docs/parts/furniture_leg.md`; ті самі, що у Pydantic-моделі воркера.
  it.each([
    ["plate_length_mm", 50, 200],
    ["height_mm", 50, 250],
    ["foot_length_mm", 30, 150],
    ["width_mm", 30, 120],
    ["hole_rows", 0, 3],
    ["hole_cols", 0, 3],
  ])("%s: %d…%d включно", (field, min, max) => {
    const ok = (value: number) =>
      FurnitureLegParametersSchema.safeParse({ ...D, [field]: value }).success;
    expect(ok(min)).toBe(true);
    expect(ok(max)).toBe(true);
    expect(ok(min - 1)).toBe(false);
    expect(ok(max + 1)).toBe(false);
    expect(ok(Number.NaN)).toBe(false);
  });

  it("дробова кількість отворів і кут, відмінний від 90°, — помилка", () => {
    expect(FurnitureLegParametersSchema.safeParse({ ...D, hole_rows: 1.5 }).success).toBe(false);
    expect(FurnitureLegParametersSchema.safeParse({ ...D, bend_angle_deg: 60 }).success).toBe(
      false,
    );
  });

  it("гибів рівно два; без поля — обидва down", () => {
    const { bends: _omit, ...withoutBends } = D;
    expect(FurnitureLegParametersSchema.parse(withoutBends).bends).toEqual(D.bends);
    expect(
      FurnitureLegParametersSchema.safeParse({ ...D, bends: [{ direction: "down" }] }).success,
    ).toBe(false);
  });

  it.each([
    ["up", "down"],
    ["down", "up"],
    ["up", "up"],
  ])("напрями %s/%s — відмова: ніжка гнеться лише в один бік", (first, second) => {
    const bends = [{ direction: first }, { direction: second }];
    expect(FurnitureLegParametersSchema.safeParse({ ...D, bends }).success).toBe(false);
  });

  it("ExportRequestSchema приймає furniture_leg", () => {
    const parsed = ExportRequestSchema.parse({
      template_slug: "furniture_leg",
      parameters: D,
      material_code: "cold_rolled_steel",
      thickness_mm: 2,
    });
    expect(parsed.parameters).toEqual(D);
  });
});
