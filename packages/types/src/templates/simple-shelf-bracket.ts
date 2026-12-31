/**
 * Полицетримач простий — діагональний кронштейн (`docs/parts/simple_shelf_bracket.md`).
 *
 *   ┌──────── дошка    Похила смуга стоїть ребром до стіни, на кінцях — дві
 *   │     ╱╱           полички з отворами: одна на стіну, друга під дошку.
 *   │  ╱╱              Катет L — від стіни до краю деталі й від дошки до низу.
 *   │╱
 *
 * Користувач задає лише катет. Ширину смуги, поличок, діаметр отворів і радіус
 * гибу рахують `@flatcraft/cad-engine` і CAD-воркер. Контракт збігається з
 * Pydantic-моделлю `workers/cad/flatcraft_cad/templates/simple_shelf_bracket.py`.
 */
import { z } from "zod";

/** Напрям гибу — лише `down`: обидві полички дивляться в один бік. */
const SimpleShelfBracketBendSpecSchema = z.object({ direction: z.literal("down") });

export const SimpleShelfBracketParametersSchema = z.object({
  leg_mm: z.number().min(100).max(300).multipleOf(5).describe("group:Розміри|label:Катет (мм)"),
  bend_angle_deg: z.literal(90).describe("group:Гиб|label:Кут гиба (°)"),
  /** [стіна, дошка]. */
  bends: z
    .array(SimpleShelfBracketBendSpecSchema)
    .length(2)
    .default([{ direction: "down" }, { direction: "down" }])
    .describe("group:Гиб|label:Напрями згину"),
});

export type SimpleShelfBracketParameters = z.infer<typeof SimpleShelfBracketParametersSchema>;

export const SIMPLE_SHELF_BRACKET_DEFAULT_PARAMETERS: SimpleShelfBracketParameters = {
  leg_mm: 200,
  bend_angle_deg: 90,
  bends: [{ direction: "down" }, { direction: "down" }],
};
