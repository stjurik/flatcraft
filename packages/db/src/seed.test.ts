/**
 * Перевіряє форму seed-даних. Інтеграційний тест (вставка у реальну Postgres)
 * — окремо, після `docker compose up`.
 */
import { readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

import { describe, expect, it } from "vitest";

import {
  SEED_MATERIALS,
  SEED_TEMPLATES,
  STANDARD_THICKNESSES_MM,
  STAINLESS_EXCLUDED_THICKNESS_MM,
} from "./seed.js";

// CLAUDE.md §7 і довідник матеріалів — одне й те саме (flatcraft #344, оракул 1): раніше §7
// називав мідь і латунь, а вибрати їх було неможливо. Ключове слово з рядка «Матеріали» §7 —
// для кожного коду сіду; міді й латуні в переліку MVP немає (рішення yurii 2026-12-04, «б»).
const CLAUDE_MD = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../../../CLAUDE.md");
const SECTION7_KEYWORD: Record<string, string> = {
  cold_rolled_steel: "холоднокатана",
  hot_rolled_steel: "гарячекатана",
  galvanized_steel: "оцинкована",
  stainless_304: "304",
  stainless_430: "430",
  aluminum_amg3: "АМг3",
  aluminum_5754: "5754",
};

describe("CLAUDE.md §7 ↔ SEED_MATERIALS", () => {
  const row = readFileSync(CLAUDE_MD, "utf8")
    .split("\n")
    .find((l) => l.startsWith("| Матеріали"));

  it("рядок «Матеріали» є", () => {
    expect(row).toBeDefined();
  });

  it("кожен матеріал сіду названо в §7", () => {
    for (const m of SEED_MATERIALS) {
      const keyword = SECTION7_KEYWORD[m.code];
      expect(keyword, `немає ключового слова для ${m.code}`).toBeDefined();
      expect(row).toContain(keyword);
    }
  });

  it("міді й латуні немає ні в переліку MVP §7, ні в сіді", () => {
    const mvpList = (row ?? "").split("(")[0] ?? "";
    expect(mvpList).not.toMatch(/мідь|латун/i);
    const codes = SEED_MATERIALS.map((m) => m.code);
    expect(codes).not.toContain("copper");
    expect(codes).not.toContain("brass");
  });
});

describe("SEED_MATERIALS", () => {
  it("містить 7 матеріалів", () => {
    expect(SEED_MATERIALS).toHaveLength(7);
  });

  it("кожен матеріал має унікальний code", () => {
    const codes = SEED_MATERIALS.map((m) => m.code);
    expect(new Set(codes).size).toBe(SEED_MATERIALS.length);
  });

  it("містить очікувані коди матеріалів з doc/05 §4", () => {
    const codes = SEED_MATERIALS.map((m) => m.code).sort();
    expect(codes).toEqual([
      "aluminum_5754",
      "aluminum_amg3",
      "cold_rolled_steel",
      "galvanized_steel",
      "hot_rolled_steel",
      "stainless_304",
      "stainless_430",
    ]);
  });

  it("density_kg_m3 — додатне число для всіх", () => {
    for (const m of SEED_MATERIALS) {
      expect(Number(m.densityKgM3)).toBeGreaterThan(0);
    }
  });

  it("кожен матеріал має category з очікуваного набору", () => {
    const allowed = new Set(["steel", "stainless", "aluminum", "non_ferrous"]);
    for (const m of SEED_MATERIALS) {
      expect(allowed.has(m.category)).toBe(true);
    }
  });
});

describe("STANDARD_THICKNESSES_MM", () => {
  it("містить 10 стандартних товщин 1.0..10.0", () => {
    expect(STANDARD_THICKNESSES_MM).toEqual([1.0, 1.5, 2.0, 2.5, 3.0, 4.0, 5.0, 6.0, 8.0, 10.0]);
  });

  it("STAINLESS_EXCLUDED_THICKNESS_MM = 10.0 (нержавійка не йде у 10мм)", () => {
    expect(STAINLESS_EXCLUDED_THICKNESS_MM).toBe(10.0);
  });
});

describe("SEED_TEMPLATES", () => {
  it("містить 8 шаблонів (7 published part + 1 unpublished base для products)", () => {
    expect(SEED_TEMPLATES).toHaveLength(8);
  });

  it("Phase 2.10 шаблони опубліковано у каталозі (Phase 3.0 PR 8b: enclosed_shelf → Виріб)", () => {
    const published = SEED_TEMPLATES.filter((t) => t.isPublished)
      .map((t) => t.slug)
      .sort();
    expect(published).toEqual([
      "corner_angle",
      "furniture_leg",
      "l_bracket",
      "perforated_panel",
      "simple_shelf_bracket",
      "wall_shelf",
      "z_bracket",
    ]);
  });

  it("slug-и унікальні і відповідають Phase 2.10 + 3.0", () => {
    const slugs = SEED_TEMPLATES.map((t) => t.slug).sort();
    expect(slugs).toEqual([
      "corner_angle",
      "enclosed_shelf",
      "furniture_leg",
      "l_bracket",
      "perforated_panel",
      "simple_shelf_bracket",
      "wall_shelf",
      "z_bracket",
    ]);
  });

  it("кожен шаблон has name_uk і name_en", () => {
    for (const t of SEED_TEMPLATES) {
      expect(t.nameUk.length).toBeGreaterThan(0);
      expect(t.nameEn.length).toBeGreaterThan(0);
    }
  });

  it("L-bracket defaultParameters містить очікувані поля", () => {
    const lBracket = SEED_TEMPLATES.find((t) => t.slug === "l_bracket");
    expect(lBracket?.defaultParameters).toMatchObject({
      legA_mm: expect.any(Number),
      legB_mm: expect.any(Number),
      bend_radius_mm: expect.any(Number),
      bend_angle_deg: 90,
      width_mm: expect.any(Number),
    });
  });

  it("Z-bracket defaultParameters містить очікувані поля", () => {
    const zBracket = SEED_TEMPLATES.find((t) => t.slug === "z_bracket");
    expect(zBracket?.defaultParameters).toMatchObject({
      top_flange_mm: expect.any(Number),
      bottom_flange_mm: expect.any(Number),
      offset_mm: expect.any(Number),
      bend_radius_mm: expect.any(Number),
      bend_angle_deg: 90,
      width_mm: expect.any(Number),
    });
  });

  it("corner_angle defaultParameters містить hole-grid поля", () => {
    const corner = SEED_TEMPLATES.find((t) => t.slug === "corner_angle");
    expect(corner?.defaultParameters).toMatchObject({
      legA_mm: expect.any(Number),
      legB_mm: expect.any(Number),
      bend_radius_mm: expect.any(Number),
      bend_angle_deg: 90,
      width_mm: expect.any(Number),
      hole_diameter_mm: expect.any(Number),
      hole_rows: expect.any(Number),
      hole_cols: expect.any(Number),
      hole_margin_mm: expect.any(Number),
    });
  });

  it("corner_angle descriptionUk — без «grid», дослівно за yurii (issue #265)", () => {
    const corner = SEED_TEMPLATES.find((t) => t.slug === "corner_angle");
    expect(corner?.descriptionUk).toBe(
      "Підсилювальний кутник з отворами для меблів та конструкцій.",
    );
  });

  it("wall_shelf defaultParameters містить U-channel і mount-hole поля", () => {
    const shelf = SEED_TEMPLATES.find((t) => t.slug === "wall_shelf");
    expect(shelf?.defaultParameters).toMatchObject({
      back_height_mm: expect.any(Number),
      shelf_depth_mm: expect.any(Number),
      front_lip_mm: expect.any(Number),
      bend_radius_mm: expect.any(Number),
      bend_angle_deg: 90,
      width_mm: expect.any(Number),
      mount_hole_diameter_mm: expect.any(Number),
      mount_hole_rows: expect.any(Number),
      mount_hole_cols: expect.any(Number),
      mount_hole_margin_mm: expect.any(Number),
    });
  });

  it("perforated_panel defaultParameters містить pitch-grid + rib + hole_shape поля", () => {
    const panel = SEED_TEMPLATES.find((t) => t.slug === "perforated_panel");
    expect(panel?.defaultParameters).toMatchObject({
      length_mm: expect.any(Number),
      width_mm: expect.any(Number),
      hole_shape: expect.any(String),
      hole_size_mm: expect.any(Number),
      pitch_x_mm: expect.any(Number),
      pitch_y_mm: expect.any(Number),
      margin_mm: expect.any(Number),
      rib_height_mm: expect.any(Number),
    });
  });

  it("enclosed_shelf defaultParameters містить cross-shelf поля", () => {
    const es = SEED_TEMPLATES.find((t) => t.slug === "enclosed_shelf");
    expect(es?.defaultParameters).toMatchObject({
      width_mm: expect.any(Number),
      depth_mm: expect.any(Number),
      bend_radius_mm: expect.any(Number),
      bend_angle_deg: 90,
      side_perforation: null,
      stiffening_rib: null,
    });
  });

  it("unpublished — лише base-шаблони для products (enclosed_shelf)", () => {
    const unpublished = SEED_TEMPLATES.filter((t) => !t.isPublished)
      .map((t) => t.slug)
      .sort();
    expect(unpublished).toEqual(["enclosed_shelf"]);
  });
});
