import { expect, test } from "@playwright/test";

const VIEWPORTS = [
  { name: "mobile-360", width: 360, height: 640 },
  { name: "tablet-768", width: 768, height: 1024 },
  { name: "desktop-1280", width: 1280, height: 800 },
] as const;

test.describe("Каталог-toggle Усе | Вироби | Деталі (Phase 3.0 PR 3, ADR-027)", () => {
  test("default /templates показує і вироби, і деталі", async ({ page }) => {
    await page.goto("/templates");
    await expect(page.getByTestId("catalog-toggle")).toBeVisible();
    const productsBtn = page.getByTestId("catalog-toggle-item-products");
    const partsBtn = page.getByTestId("catalog-toggle-item-parts");
    await expect(page.getByTestId("catalog-toggle-item-all")).toHaveAttribute(
      "aria-pressed",
      "true",
    );
    await expect(productsBtn).toHaveAttribute("aria-pressed", "false");
    await expect(partsBtn).toHaveAttribute("aria-pressed", "false");
    await expect(page.getByTestId("products-grid")).toBeVisible();
    await expect(page.getByTestId("templates-grid")).toBeVisible();
  });

  test("URL ?tab=parts активує partsBtn", async ({ page }) => {
    await page.goto("/templates?tab=parts");
    await expect(page.getByTestId("catalog-toggle-item-parts")).toHaveAttribute(
      "aria-pressed",
      "true",
    );
    await expect(page.getByTestId("catalog-toggle-item-products")).toHaveAttribute(
      "aria-pressed",
      "false",
    );
    // Grid шаблонів видимий.
    await expect(page.getByTestId("templates-grid")).toBeVisible();
  });

  test("клік на Деталі — URL стає ?tab=parts, активний parts, grid templates видимий", async ({
    page,
  }) => {
    await page.goto("/templates");
    await page.getByTestId("catalog-toggle-item-parts").click();
    await expect(page).toHaveURL(/\?tab=parts$/);
    await expect(page.getByTestId("catalog-toggle-item-parts")).toHaveAttribute(
      "aria-pressed",
      "true",
    );
    await expect(page.getByTestId("templates-grid")).toBeVisible();
  });

  test("клік на Вироби — лише вироби; клік на Усе — URL чистий", async ({ page }) => {
    await page.goto("/templates?tab=parts");
    await page.getByTestId("catalog-toggle-item-products").click();
    await expect(page).toHaveURL(/\?tab=products$/);
    await expect(page.getByTestId("templates-grid")).toHaveCount(0);
    await expect(page.getByTestId("catalog-toggle-item-products")).toHaveAttribute(
      "aria-pressed",
      "true",
    );
    await page.getByTestId("catalog-toggle-item-all").click();
    await expect(page).toHaveURL(/\/templates$/);
    await expect(page.getByTestId("templates-grid")).toBeVisible();
  });

  test("картка виробу має зображення і не показує технічних назв", async ({ page }) => {
    await page.goto("/templates");
    for (const [slug, image] of [
      ["closed-shelf-standard", "enclosed_shelf"],
      ["perforated-panel-decorative", "perforated_panel"],
    ] as const) {
      const card = page.locator(`[data-testid="product-card"][data-slug="${slug}"]`);
      const img = card.locator("img");
      await expect(img).toHaveAttribute("src", `/template-previews/${image}.png`);
      await expect
        .poll(() => img.evaluate((el: HTMLImageElement) => el.naturalWidth))
        .toBeGreaterThan(0);
      await expect(card).not.toContainText(slug);
      await expect(card).not.toContainText(image);
    }
  });

  test("кліки на parts-картку ведуть на /templates/:slug (existing flow)", async ({ page }) => {
    await page.goto("/templates?tab=parts");
    await page
      .locator('[data-testid="template-card"][data-slug="l_bracket"]')
      .getByTestId("template-card-cta")
      .click();
    await expect(page).toHaveURL(/\/templates\/l_bracket$/);
  });

  test("products grid містить обидва published продукти (PR 6 + PR 8b)", async ({ page }) => {
    await page.goto("/templates");
    // PR 6: perforated-panel-decorative; PR 8b: closed-shelf-standard.
    await expect(page.getByTestId("products-empty")).not.toBeVisible();
    await expect(
      page.locator('[data-testid="product-card"][data-slug="perforated-panel-decorative"]'),
    ).toBeVisible();
    await expect(
      page.locator('[data-testid="product-card"][data-slug="closed-shelf-standard"]'),
    ).toBeVisible();
  });

  test("tap-targets усіх tab-items ≥ 44×44px (WCAG 2.5.5)", async ({ page }) => {
    await page.goto("/templates");
    const items = page.locator('[data-testid^="catalog-toggle-item-"]');
    const dims = await items.evaluateAll((els) =>
      els.map((el) => ({
        w: (el as HTMLElement).offsetWidth,
        h: (el as HTMLElement).offsetHeight,
      })),
    );
    expect(dims.length).toBe(3);
    for (const { w, h } of dims) {
      expect(w).toBeGreaterThanOrEqual(44);
      expect(h).toBeGreaterThanOrEqual(44);
    }
  });

  for (const { name, width, height } of VIEWPORTS) {
    test(`console-clean на ${name}`, async ({ page }) => {
      const errors: string[] = [];
      page.on("console", (msg) => {
        if (msg.type() === "error") errors.push(msg.text());
      });
      await page.setViewportSize({ width, height });
      await page.goto("/templates");
      await expect(page.getByTestId("catalog-toggle")).toBeVisible();
      expect(errors, errors.join("\n")).toEqual([]);
    });
  }
});
