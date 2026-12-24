import { expect, test } from "@playwright/test";

const ROUTES = ["/", "/templates", "/styleguide"] as const;

test.describe("Global layout (Phase 2.11 — Logo header + Footer на всіх сторінках)", () => {
  for (const route of ROUTES) {
    test(`${route}: header з Logo + footer з UkraineStripe і ЗСУ-кнопкою`, async ({ page }) => {
      await page.goto(route);

      // Header: <Logo /> у sticky bar.
      const header = page.getByTestId("site-header");
      await expect(header).toBeVisible();
      const headerLogo = header.getByTestId("logo");
      await expect(headerLogo).toBeVisible();
      await expect(headerLogo).toHaveText("hart.crimea.ua");

      // Footer: глобальний footer у layout — завжди останній у DOM.
      // (На /styleguide є ще один демо-Footer всередині section #footer
      // — звідси .last().)
      const footer = page.getByTestId("footer").last();
      await expect(footer).toBeVisible();
      await expect(footer.getByTestId("ukraine-stripe")).toBeVisible();
      const zsu = footer.getByTestId("zsu-donate");
      await expect(zsu).toBeVisible();
      await expect(zsu).toHaveText("Підтримати ЗСУ");
    });
  }

  test("меню: Каталог, Про проєкт, Discord; поточний розділ позначено", async ({ page }) => {
    await page.goto("/products/closed-shelf-standard");
    const nav = page.getByTestId("site-nav");
    const catalog = nav.getByRole("link", { name: "Каталог" });
    await expect(catalog).toHaveAttribute("aria-current", "page");
    await expect(nav.getByRole("link", { name: /Discord/ })).toHaveAttribute("target", "_blank");
    await nav.getByRole("link", { name: "Про проєкт" }).click();
    await expect(page).toHaveURL(/\/about$/);
    await catalog.click();
    await expect(page).toHaveURL(/\/templates$/);
  });

  test("меню на телефоні 360px: каталог і мова є, шапка не ширша за екран", async ({ page }) => {
    await page.setViewportSize({ width: 360, height: 640 });
    await page.goto("/en/templates");
    const nav = page.getByTestId("site-nav");
    await expect(nav.getByRole("link", { name: "Catalog" })).toBeVisible();
    await expect(nav.getByTestId("locale-switcher")).toBeVisible();
    await expect(nav.getByRole("link", { name: "About" })).toBeHidden();
    const width = await page.evaluate(() => document.documentElement.scrollWidth);
    expect(width).toBeLessThanOrEqual(360);
  });
});
