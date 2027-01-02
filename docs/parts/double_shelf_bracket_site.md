# Подвійний полицетримач — постановка, частина 2 (#498)

Новий виріб «Подвійний полицетримач», **частина 2: сайт**. Креслення — частина 1, #492 (PR #495). План спринту 29.12–04.01, частина «Б», затверджено yurii 28.12.2026.

**Простими словами.** У каталозі, на вкладці «Вироби», з'являється «Подвійний полицетримач». Людина задає ширину смуги, відстань між полицями й глибину полиці, вибирає товщину й матеріал. Бачить деталь у 3D і завантажує DXF і PDF.

| Поле     | Значення                                                                                                  |
| -------- | --------------------------------------------------------------------------------------------------------- |
| Починати | після злиття #495 і контрприкладів Neon до цього тексту                                                   |
| Клас     | ризиковий (експорт і валідатори §7): Hydrogen, потім контрприклади Neon                                   |
| Хто пише | Claude, хмарною сесією: потрібен браузер для картинки каталогу й e2e. У чергу A8 не ставити               |
| Взірці   | PR #482 «Полицетримач простий на сайті» (код деталі); `closed-shelf-standard` на `enclosed_shelf` (виріб) |

## Що вирішено

**yurii:**

- це готовий виріб, місце — у «Виробах» (15.10.2026);
- розміри, товщини й матеріали — як у #492; непоєднувані розміри не дозволяти (01.01.2027).

**Архітектор (оборотно):**

1. Шаблон `double_shelf_bracket` не публікуємо, як `enclosed_shelf`. Публічний шлях — виріб `/products/double-shelf-bracket`. В експорт іде slug шаблону.
2. У формі три поля: 25, 300 і 200 за замовчуванням. Радіус, кути й напрями гибів не показуємо і в параметрах не тримаємо: вони сталі.
3. Найменша відстань між полицями залежить від ширини й глибини, тож підсумок під формою називає її завжди, а не лише після помилки: `Найменша відстань між полицями для цих розмірів: 240 мм.` Далі — отвори `4 × Ø5.5 мм`, `4 × Ø3.5 мм` і `Комплект: 2 однакові деталі`. `testId`: `double-shelf-bracket-summary`.
4. Затісну відстань форма не змінює сама: пояснює, ховає 3D і блокує експорт. Текст той самий, що у воркера.
5. Список товщин і матеріалів у студії спільний для всіх деталей. Недозволений вибір пояснюємо й блокуємо, як у простого.

## Обсяг

- **`packages/types`**: схема трьох полів (межі й крок з #492), дефолти, гілка в `ExportRequestSchema`. Залежність між полями — у гейті, не в схемі: union приймає лише прості об'єкти.
- **`packages/cad-engine`**: похідні розміри за формулами #492. Коди `THICKNESS_NOT_ALLOWED` (текст містить `2, 2.5, 3 мм`), `MATERIAL_NOT_ALLOWED`, `SHELF_SPACING_TOO_SMALL` (текст містить найменшу відстань) і розмір поза межами чи кроком для render-gate. Радіус — найменший з матриці.
- **Два кути в одній деталі.** `bendInputFor` несе один кут, тож для цієї деталі `validateExportBends` мусить перевірити і 90°, і 60°, без дублів тієї самої помилки. `sheetDimensionsFor` рахує довжину за чотирма гибами 90° і чотирма 60°. Для інших шаблонів нічого не змінюється.
- **`packages/templates`**, **`workers/cad/flatcraft_cad/templates/registry.py`** і фікстура slug-ів: запис `double_shelf_bracket`. Мапа неопублікованих шаблонів у `registry.spec.ts` — теж.
- **`packages/ui`**: 3D-сцена `composed`. Профіль смуги завтовшки `t` (гиби можна без радіуса), видавлений на ширину смуги, і вісім отворів. Власний тест: точки профілю не виходять за глибину `D` і повну висоту `H + 20 + (D − 2t)·tan 30° + 4b`, верхні площини полиць — на відстані `H`.
- **`packages/db`**: шаблон у `seed.ts` (`isPublished: false`) і опублікований виріб у `seed-products.ts` з тими самими трьома полями й картинкою `/template-previews/double_shelf_bracket.png`. **Міграції немає.**
- **`apps/web`**: студія, мініатюра, картинка скриптом `generate-template-previews.ts` (шлях виробу), e2e за взірцем `product-closed-shelf-standard.spec.ts`: картка у «Виробах» і її немає в «Деталях»; поля й підсумок; затісна відстань, порожнє поле, товщина 4 мм і алюміній блокують експорт; у запиті `template_slug` — `double_shelf_bracket`.
- **`apps/api`**: рядки в `exports.test.ts` — дозволене поєднання 202; затісна відстань, товщина 4 мм і алюміній 422 без виклику воркера.
- Оновити лічильники в наявних тестах каталогу; `docs/06_API_CONTRACT.md` (після #497 його звіряє тест), запис у `docs/13_PROGRESS_LOG.md`.
- **Не чіпати:** снапшоти, код креслень воркера, `bend-machine-esi.yaml`, `baked-spec.ts`, `CLAUDE.md`, залежності. Потрібно змінити щось із цього — STOP і звіт.

**Відоме обмеження.** Назва й опис виробу в базі лише українською, тож на `/en/products/double-shelf-bracket` вони лишаються українськими, як в інших виробів. Поза цією задачею.

## Оракул

Файл нижче покласти без змін як `packages/templates/test/double-shelf-bracket-acceptance.test.ts`, тоді:

```bash
pnpm --filter @flatcraft/types build && pnpm --filter @flatcraft/cad-engine build
pnpm --filter @flatcraft/templates exec vitest run test/double-shelf-bracket-acceptance.test.ts
pnpm test && pnpm typecheck && pnpm lint
uv run --directory workers/cad pytest
```

Плюс e2e у Chromium: увесь набір, разом із новим файлом.

**Перевірено запуском 02.01.2027** на `644550c` разом із #495 (`9e7dc5b`): без запису в реєстрі всі 19 перевірок червоні; на тимчасовому зразку, який у репо не йде, усі 19 зелені. 23 навмисні помилки зразка тест ловить усі: носик, поріг відстані, радіус, товщини, матеріали, лише один із двох кутів, довжина заготовки, межі й крок полів, текст відмови, зайве поле у формі, підсумок. Формулу довжини звірено з кодом воркера з #495 на всіх 2904 дозволених поєднаннях: розбіжність менша за 10⁻¹² мм.

**Чого тест не доводить:** вигляд 3D, картку каталогу й шлях «сайт → воркер → файл». Перше й друге перевіряє e2e та очі. Третє — один справжній експорт після викладення на staging.

<details>
<summary>double-shelf-bracket-acceptance.test.ts</summary>

```ts
/**
 * Приймання «Подвійного полицетримача» на сайті. Пише Архітектор до коду; виконавець не змінює.
 *
 * Заготовку й найменшу відстань тест рахує сам, за формулами креслення, а не кодом сайту.
 */
import {
  bakedSpec,
  sheetDimensionsFor,
  validateExportBends,
  validateExportProfile,
  validateExportSheet,
  type BendMachineSpec,
} from "@flatcraft/cad-engine";
import { ExportRequestSchema, type ExportRequest } from "@flatcraft/types";
import { describe, expect, it } from "vitest";

import { TEMPLATE_REGISTRY } from "../src/registry.js";

const SLUG = "double_shelf_bracket";
const FIELDS = ["strap_width_mm", "shelf_spacing_mm", "shelf_depth_mm"];
const WIDTHS = [20, 25, 30, 35];
const SPACINGS = Array.from({ length: 11 }, (_, i) => 200 + 20 * i);
const DEPTHS = Array.from({ length: 9 }, (_, i) => 150 + 25 * i);
const RADIUS: ReadonlyArray<readonly [t: number, r: number]> = [
  [2, 1],
  [2.5, 2.5],
  [3, 2.5],
];
const K = {
  cold_rolled_steel: 0.4,
  hot_rolled_steel: 0.42,
  stainless_304: 0.45,
  stainless_430: 0.44,
};
const TAN30 = Math.tan(Math.PI / 6);

interface Problem {
  readonly field: string;
  readonly code: string;
  readonly message?: string | undefined;
}

interface Definition {
  readonly labels: { readonly uk: string; readonly en: string };
  readonly schema: { safeParse(value: unknown): { readonly success: boolean } };
  readonly defaults: Readonly<Record<string, unknown>>;
  readonly ui: {
    readonly visibleFields?: readonly string[];
    readonly extraControls?: ReadonlyArray<{
      readonly kind: string;
      readonly testId?: string;
      readonly render?: (params: unknown) => string;
    }>;
  };
  readonly validators: ReadonlyArray<(params: unknown, thicknessMm: number) => readonly Problem[]>;
}

function definition(): Definition {
  const found = (TEMPLATE_REGISTRY as unknown as Record<string, Definition | undefined>)[SLUG];
  if (!found) throw new Error(`${SLUG} немає в TEMPLATE_REGISTRY`);
  return found;
}

const size = (b: unknown, h: unknown, depth: unknown) => ({
  ...definition().defaults,
  strap_width_mm: b,
  shelf_spacing_mm: h,
  shelf_depth_mm: depth,
});

function request(
  b: number,
  h: number,
  depth: number,
  thickness = 2,
  material = "cold_rolled_steel",
): ExportRequest {
  return ExportRequestSchema.parse({
    template_slug: SLUG,
    parameters: size(b, h, depth),
    material_code: material,
    thickness_mm: thickness,
  });
}

function gate(body: ExportRequest, spec: BendMachineSpec = bakedSpec): Problem[] {
  return [
    ...validateExportBends(body, spec),
    ...validateExportProfile(body),
    ...validateExportSheet(body, spec),
  ];
}

const minSpacing = (b: number, depth: number) => Math.ceil((20 + depth * TAN30 + 4 * b) / 20) * 20;

function blankLength(b: number, h: number, depth: number, t: number, r: number, kBase: number) {
  const k = kBase * (r / t < 1 ? 0.85 : 1);
  const s90 = t + r;
  const s60 = (t + r) * TAN30;
  const shelf = depth - 2 * s90 + (20 - s90 - s60) + ((2 * depth - t) * TAN30 - 2 * s60);
  const wall = h - 20 - (depth - 2 * t) * TAN30 - r - s60;
  const allowance = (4 * (Math.PI / 2) + 4 * (Math.PI / 3)) * (r + k * t);
  return 4 * b - r - s60 + 2 * shelf + wall + allowance;
}

function summary(b: number, h: number, depth: number): string {
  const control = definition().ui.extraControls?.find((c) => c.kind === "summary");
  expect(control?.testId).toBe("double-shelf-bracket-summary");
  return control?.render?.(size(b, h, depth)) ?? "";
}

describe("Подвійний полицетримач: приймання сайту", () => {
  it("назва двома мовами, розміри за замовчуванням, у формі три поля", () => {
    const { labels, defaults, ui } = definition();
    expect(labels).toEqual({ uk: "Подвійний полицетримач", en: "Double shelf bracket" });
    expect(defaults).toMatchObject({
      strap_width_mm: 25,
      shelf_spacing_mm: 300,
      shelf_depth_mm: 200,
    });
    expect(ui.visibleFields).toEqual(FIELDS);
  });

  it("межі й крок кожного розміру", () => {
    const ok = (b: unknown, h: unknown, depth: unknown) =>
      [
        definition().schema.safeParse(size(b, h, depth)).success,
        ExportRequestSchema.safeParse({
          template_slug: SLUG,
          parameters: size(b, h, depth),
          material_code: "cold_rolled_steel",
          thickness_mm: 2,
        }).success,
      ].join();
    for (const b of WIDTHS) expect(ok(b, 400, 150), `b ${b}`).toBe("true,true");
    for (const h of SPACINGS) expect(ok(20, h, 150), `h ${h}`).toBe("true,true");
    for (const depth of DEPTHS) expect(ok(20, 400, depth), `d ${depth}`).toBe("true,true");
    const broken = [Number.NaN, Infinity, "25", null, undefined];
    for (const b of [15, 22, 40, ...broken]) expect(ok(b, 400, 150), `b ${b}`).toBe("false,false");
    for (const h of [180, 310, 420, ...broken]) {
      expect(ok(20, h, 150), `h ${h}`).toBe("false,false");
    }
    for (const depth of [125, 160, 375, ...broken]) {
      expect(ok(20, 400, depth), `d ${depth}`).toBe("false,false");
    }
  });

  it("дозволені поєднання проходять, заготовка така сама, як у воркера", () => {
    let allowed = 0;
    for (const b of WIDTHS) {
      for (const depth of DEPTHS) {
        for (const h of SPACINGS.filter((value) => value >= minSpacing(b, depth))) {
          allowed += 1;
          for (const [t, r] of RADIUS) {
            for (const [material, k] of Object.entries(K)) {
              const label = `${b} / ${h} / ${depth} / ${t} / ${material}`;
              const body = request(b, h, depth, t, material);
              expect(gate(body), label).toEqual([]);
              const dims = sheetDimensionsFor(body, bakedSpec);
              const sides = [dims?.widthMm ?? 0, dims?.heightMm ?? 0].sort((x, y) => x - y);
              expect(sides[0], label).toBeCloseTo(b, 6);
              expect(sides[1], label).toBeCloseTo(blankLength(b, h, depth, t, r, k), 6);
            }
          }
        }
      }
    }
    expect(allowed).toBe(242);
  });

  it("контрольний приклад: заготовка 1150.15 × 25 мм", () => {
    const dims = sheetDimensionsFor(request(25, 300, 200), bakedSpec);
    expect(Math.max(dims?.widthMm ?? 0, dims?.heightMm ?? 0)).toBeCloseTo(1150.15, 2);
  });

  it("затісна відстань: одна відмова, у ній найменша дозволена; 3D не малюється", () => {
    let refused = 0;
    for (const b of WIDTHS) {
      for (const depth of DEPTHS) {
        const need = minSpacing(b, depth);
        for (const h of SPACINGS.filter((value) => value < need)) {
          refused += 1;
          for (const [t] of RADIUS) {
            const errors = gate(request(b, h, depth, t));
            expect(errors.map((e) => [e.field, e.code])).toEqual([
              ["shelf_spacing_mm", "SHELF_SPACING_TOO_SMALL"],
            ]);
            expect(errors[0]?.message).toMatch(new RegExp(`(?<!\\d)${need} мм`));
            const gated = definition().validators.flatMap((v) => v(size(b, h, depth), t));
            expect(gated.map((e) => e.field)).toEqual(["shelf_spacing_mm"]);
          }
        }
      }
    }
    expect(refused).toBe(396 - 242);
  });

  it.each([0.5, 1, 1.5, 1.8, 4, 5, 8])("товщина %d мм → одна зрозуміла відмова", (thickness) => {
    const errors = gate(request(25, 300, 200, thickness));
    expect(errors.map((e) => e.field)).toEqual(["thickness_mm"]);
    expect(errors[0]?.message).toContain("2, 2.5, 3 мм");
  });

  it.each(["galvanized_steel", "aluminum_5754", "aluminum_amg3"])("матеріал %s → відмова", (m) => {
    const errors = gate(request(25, 300, 200, 2, m));
    expect(errors.map((e) => [e.field, e.code])).toEqual([
      ["material_code", "MATERIAL_NOT_ALLOWED"],
    ]);
    expect(errors[0]?.message).toMatch(/сталі/);
  });

  it("render-gate: 3D лише для дозволених розмірів, помилка називає саме зіпсоване поле", () => {
    const issues = (params: unknown, thickness = 2) =>
      definition()
        .validators.flatMap((v) => v(params, thickness))
        .map((e) => e.field);
    expect(issues(size(25, 300, 200))).toEqual([]);
    for (const bad of [0, -5, 5000, Number.NaN, Infinity]) {
      expect(issues(size(bad, 300, 200)), `b ${bad}`).toEqual(["strap_width_mm"]);
      expect(issues(size(25, bad, 200)), `h ${bad}`).toEqual(["shelf_spacing_mm"]);
      expect(issues(size(25, 300, bad)), `d ${bad}`).toEqual(["shelf_depth_mm"]);
    }
    expect(issues(size(25, 300, 200), 4)).toEqual(["thickness_mm"]);
  });

  it("обидва кути перевіряються проти матриці верстата", () => {
    for (const angle of [60, 90]) {
      const angles = bakedSpec.global.allowed_angles_deg.filter((a) => a !== angle);
      expect(angles).toHaveLength(bakedSpec.global.allowed_angles_deg.length - 1);
      const spec = { ...bakedSpec, global: { ...bakedSpec.global, allowed_angles_deg: angles } };
      const errors = validateExportBends(request(25, 300, 200), spec);
      expect(errors.map((e) => e.code)).toEqual(["ANGLE_NOT_ALLOWED"]);
      expect(errors[0]?.message).toContain(`${angle}°`);
    }
  });

  it("довжина заготовки перевіряється проти матриці верстата", () => {
    const limited = (max_bend_length_mm: number): BendMachineSpec => ({
      ...bakedSpec,
      capability_matrix: bakedSpec.capability_matrix.map((row) => ({ ...row, max_bend_length_mm })),
    });
    const body = request(25, 300, 200);
    expect(gate(body, limited(1151))).toEqual([]);
    expect(gate(body, limited(1150)).map((e) => e.code)).toEqual(["SHEET_EXCEEDS_MAX_LENGTH"]);
  });

  it("підсумок: найменша відстань, отвори, комплект", () => {
    for (const [b, depth, need] of [
      [25, 200, 240],
      [20, 150, 200],
      [35, 350, 380],
    ] as const) {
      // Підказка потрібна й тоді, коли вибрана відстань ще затісна.
      for (const h of [200, 400]) {
        const text = summary(b, h, depth);
        expect(text).toContain(`Найменша відстань між полицями для цих розмірів: ${need} мм`);
        expect(text).toContain("4 × Ø5.5 мм");
        expect(text).toContain("4 × Ø3.5 мм");
        expect(text).toContain("Комплект: 2 однакові деталі");
      }
    }
    for (const bad of [Number.NaN, Infinity, 5000]) {
      expect(summary(bad, 300, 200)).not.toMatch(/NaN|Infinity|Найменша/);
      expect(summary(25, 300, bad)).not.toMatch(/NaN|Infinity|Найменша/);
    }
  });
});
```

</details>

## Як перевірити очима

1. Каталог, вкладка «Вироби»: картка «Подвійний полицетримач» з 3D-картинкою. На вкладці «Деталі» її немає.
2. На сторінці виробу три поля зі значеннями 25, 300 і 200 та зелений банер.
3. 3D: одна смуга з двома полицями, під кожною похилий підкіс до стіни, спереду носик униз.
4. Під формою: «Найменша відстань між полицями для цих розмірів: 240 мм» і «Комплект: 2 однакові деталі».
5. Глибина 350: у підсумку 340 мм, відмова з тим самим числом, 3D немає, експорт заблоковано. Відстань 340: знову зелено.
6. Товщина 4 мм або алюміній: пояснення, експорт заблоковано.
7. Експорт на значеннях за замовчуванням: PDF з готовою деталлю 200 × 25 × 533.2 мм і масою 0.45 кг.

---

_Generated by [Claude Code](https://claude.ai/code)_
