/**
 * Seed для products (ADR-027, Phase 3.0).
 *
 * Idempotent: повторний запуск upsert'ить кожен запис (як у seedTemplates).
 *
 * Phase 3.0 PR 2 — лише 1 placeholder продукт `__seed_placeholder__` з
 * isPublished=false. Він НЕ потрапляє у каталог `/products` (фільтрується
 * is_published=true у route), але дає unit-тестам реальну row для query-test'ів.
 *
 * Реальні products додаються:
 *   - PR 6: perforated-panel-decorative (base: perforated_panel, ADR-031)
 *   - PR 8: wall-shelf-custom (base: enclosed_shelf)
 *
 * Інваріант (cross-перевірка з template.parameters_schema) — у seed-валідаторі
 * Phase 3.0 PR 5+ (коли parameters_schema перестане бути порожнім `{}`).
 * Тут лише плейсхолдер для CI/unit.
 */
import { createClient, type DatabaseClient } from "./client.js";
import { products } from "./schema.js";

export interface ProductSeed {
  readonly slug: string;
  readonly name: string;
  readonly description: string | null;
  readonly baseTemplateSlug: string;
  readonly fixedParameters: Readonly<Record<string, unknown>>;
  readonly userEditableFields: readonly string[];
  readonly previewImageUrl: string | null;
  readonly useCases: readonly string[];
  readonly isPublished: boolean;
}

export const SEED_PRODUCTS: ReadonlyArray<ProductSeed> = [
  {
    // Placeholder: не публікується у каталозі. Існує тільки для unit/integration
    // тестів проти реальної БД (insert/query відбувається у seed flow).
    slug: "seed-placeholder",
    name: "[seed placeholder]",
    description: null,
    baseTemplateSlug: "perforated_panel",
    fixedParameters: { thickness_mm: 1.5 },
    userEditableFields: ["width_mm", "height_mm"],
    previewImageUrl: null,
    useCases: [],
    isPublished: false,
  },
  {
    // Phase 3.0 PR 6 (ADR-027 Рішення 6): перший публічний product. Preset
    // над base шаблоном `perforated_panel` (ADR-031, уніфікований). Геометрія +
    // висота ребра редаговані; форма отвору фіксована; material — у студії.
    slug: "perforated-panel-decorative",
    name: "Декоративна перфо-панель",
    description:
      "Стильна декоративна панель з квадратними отворами для інтер'єру, офісу та дому. Налаштуйте розмір, крок отворів, висоту ребра і матеріал — отримайте готові креслення для лазерного різання.",
    // ADR-031: уніфікований шаблон. Форма отвору НЕ фіксована — нею керує toggle
    // (круг/квадрат) у студії; дефолт «квадрат» приходить із base-template default.
    // (Якби hole_shape був у fixedParameters, product-mode merge затирав би toggle.)
    baseTemplateSlug: "perforated_panel",
    fixedParameters: {},
    userEditableFields: [
      "length_mm",
      "width_mm",
      "hole_size_mm",
      "pitch_x_mm",
      "pitch_y_mm",
      "margin_mm",
      "rib_height_mm",
    ],
    previewImageUrl: "/template-previews/perforated_panel.png",
    useCases: ["інтер'єр", "офіс", "дім"],
    isPublished: true,
  },
  {
    // Phase 3.0 PR 8b (issue #2): закрита полиця як Виріб (раніше — Деталь у
    // /templates/enclosed_shelf, PR 7d). User-editable — лише габарити; bends,
    // side_perforation, stiffening_rib фіксовані до дефолтів і не показуються
    // у формі.
    slug: "closed-shelf-standard",
    name: "Закрита полиця стандартна",
    description:
      "Готова до виготовлення настінна полиця з трьома гибами (задня стінка і дві боковини). Налаштуйте ширину, глибину і матеріал — отримайте DXF + PDF для лазерного різання.",
    baseTemplateSlug: "enclosed_shelf",
    fixedParameters: {},
    userEditableFields: ["width_mm", "depth_mm", "bend_radius_mm"],
    previewImageUrl: "/template-previews/enclosed_shelf.png",
    useCases: ["інтер'єр", "офіс", "дім", "ванна"],
    isPublished: true,
  },
];

export async function seedProducts(client: DatabaseClient): Promise<void> {
  const { db } = client;

  for (const p of SEED_PRODUCTS) {
    await db
      .insert(products)
      .values({
        slug: p.slug,
        name: p.name,
        description: p.description,
        baseTemplateSlug: p.baseTemplateSlug,
        fixedParameters: p.fixedParameters,
        userEditableFields: [...p.userEditableFields],
        previewImageUrl: p.previewImageUrl,
        useCases: [...p.useCases],
        isPublished: p.isPublished,
      })
      .onConflictDoUpdate({
        target: products.slug,
        set: {
          name: p.name,
          description: p.description,
          baseTemplateSlug: p.baseTemplateSlug,
          fixedParameters: p.fixedParameters,
          userEditableFields: [...p.userEditableFields],
          previewImageUrl: p.previewImageUrl,
          useCases: [...p.useCases],
          isPublished: p.isPublished,
          updatedAt: new Date(),
        },
      });
  }
}

// CLI entrypoint
export interface RunSeedProductsOptions {
  readonly url?: string;
}

export async function runSeedProducts(options: RunSeedProductsOptions = {}): Promise<void> {
  const client = createClient(options.url);
  try {
    await seedProducts(client);
  } finally {
    await client.close();
  }
}
