import { FURNITURE_LEG_DEFAULT_PARAMETERS as D } from "@flatcraft/types";
import { expect, it } from "vitest";

import { furnitureLegDefinition } from "../src/furniture-leg/index.js";

const control = furnitureLegDefinition.ui.extraControls?.[0];

function summary(hole_rows: number, hole_cols: number): string {
  if (control?.kind !== "summary") throw new Error("немає підсумку");
  return control.render({ ...D, hole_rows, hole_cols });
}

it("підсумок називає кількість отворів", () => {
  expect(summary(2, 2)).toContain("Отворів під шурупи: 4");
  expect(summary(0, 2)).toContain("Без отворів");
});

it.each([
  [1.5, 2],
  [-1, -1],
  [2, Number.NaN],
])("%d × %d — про отвори мовчить, бо поле з помилкою", (rows, cols) => {
  expect(summary(rows, cols)).not.toMatch(/отвор/i);
});
