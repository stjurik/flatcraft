/**
 * Меблева ніжка — C-профіль (`docs/parts/furniture_leg.md`).
 *
 *   A ───────────┐   A — монтажна пластина з отворами (кріпиться до дна меблів)
 *                │
 *                H   H — висота ніжки
 *                │
 *   B ─────┘ ────┘   B — опорна лапка
 *
 * A / H / B — зовнішні габарити. Радіуса гиба в параметрах немає: він завжди
 * найменший дозволений для товщини (§2 специфікації), його рахують
 * `@flatcraft/cad-engine` і CAD-воркер. Контракт збігається з Pydantic-моделлю
 * `workers/cad/flatcraft_cad/templates/furniture_leg.py`.
 */
import { z } from "zod";

/**
 * Напрям гибу — лише `down` (§2 специфікації). Окремий від спільного `BendSpecSchema`:
 * різні напрями означали б Z-профіль, а ніжка — C-профіль.
 */
const FurnitureLegBendSpecSchema = z.object({ direction: z.literal("down") });

export const FurnitureLegParametersSchema = z.object({
  plate_length_mm: z
    .number()
    .min(50)
    .max(200)
    .describe("group:Розміри|label:Довжина монтажної пластини (мм)"),
  height_mm: z.number().min(50).max(250).describe("group:Розміри|label:Висота ніжки (мм)"),
  foot_length_mm: z
    .number()
    .min(30)
    .max(150)
    .describe("group:Розміри|label:Довжина опорної лапки (мм)"),
  width_mm: z.number().min(30).max(120).describe("group:Розміри|label:Ширина (мм)"),
  hole_rows: z
    .number()
    .int()
    .min(0)
    .max(3)
    .describe("group:Отвори Ø4 мм|label:Рядів уздовж пластини"),
  hole_cols: z
    .number()
    .int()
    .min(0)
    .max(3)
    .describe("group:Отвори Ø4 мм|label:Колонок уздовж ширини"),
  bend_angle_deg: z.literal(90).describe("group:Гиб|label:Кут гиба (°)"),
  /** [пластина→стінка, стінка→лапка]; обидва гиби в один бік. */
  bends: z
    .array(FurnitureLegBendSpecSchema)
    .length(2)
    .default([{ direction: "down" }, { direction: "down" }])
    .describe("group:Гиб|label:Напрями згину"),
});

export type FurnitureLegParameters = z.infer<typeof FurnitureLegParametersSchema>;

export const FURNITURE_LEG_DEFAULT_PARAMETERS: FurnitureLegParameters = {
  plate_length_mm: 70,
  height_mm: 100,
  foot_length_mm: 35,
  width_mm: 45,
  hole_rows: 2,
  hole_cols: 2,
  bend_angle_deg: 90,
  bends: [{ direction: "down" }, { direction: "down" }],
};
