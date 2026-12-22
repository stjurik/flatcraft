import { expect, test } from "@playwright/test";

test.describe("/templates/furniture_leg — Меблева ніжка", () => {
  test("картка → студія: заголовок, поля з дефолтами, 3D, підсумок", async ({ page }) => {
    const consoleErrors: string[] = [];
    page.on("console", (msg) => {
      if (msg.type() === "error") consoleErrors.push(msg.text());
    });

    await page.goto("/templates?tab=parts");
    await page
      .locator('[data-testid="template-card"][data-slug="furniture_leg"]')
      .getByTestId("template-card-cta")
      .click();

    await expect(page).toHaveURL("/templates/furniture_leg");
    await expect(page.getByTestId("template-detail-title")).toHaveText("Меблева ніжка");
    await expect(page.getByTestId("param-plate_length_mm")).toHaveValue("70");
    await expect(page.getByTestId("param-height_mm")).toHaveValue("100");
    await expect(page.getByTestId("param-foot_length_mm")).toHaveValue("35");
    await expect(page.getByTestId("param-width_mm")).toHaveValue("45");
    // Радіус і кут фіксовані специфікацією — полів для них немає.
    await expect(page.getByTestId("param-bend_radius_mm")).toHaveCount(0);
    await expect(page.getByTestId("param-bend_angle_deg")).toHaveCount(0);
    await expect(page.getByTestId("furniture-leg-summary")).toContainText("Отворів під шурупи: 4");
    await expect(page.getByTestId("validation-ok")).toBeVisible();

    const canvas = page.getByTestId("furniture-leg-viewport").locator("canvas");
    await expect(canvas).toBeVisible({ timeout: 15_000 });
    expect(consoleErrors, consoleErrors.join("\n")).toEqual([]);
  });

  test("інший матеріал або товщина → пояснення і заблокований експорт", async ({ page }) => {
    await page.goto("/templates/furniture_leg");
    const errors = page.getByTestId("validation-errors");
    const exportButton = page.getByTestId("export-button");
    await expect(exportButton).toBeEnabled();

    await page.getByTestId("select-thickness_mm").selectOption("1");
    await expect(errors).toContainText("Оберіть товщину меблевої ніжки: 2, 3, 4, 5 мм");
    await expect(exportButton).toBeDisabled();

    await page.getByTestId("select-thickness_mm").selectOption("5");
    await expect(page.getByTestId("validation-ok")).toBeVisible();
    await expect(exportButton).toBeEnabled();

    await page.getByTestId("select-material_code").selectOption("aluminum_5754");
    await expect(errors).toContainText("лише з холоднокатаної сталі");
    await expect(exportButton).toBeDisabled();
  });

  test("отвори не вміщуються → пояснення замість 3D і заблокований експорт", async ({ page }) => {
    await page.goto("/templates/furniture_leg");
    await page.getByTestId("param-plate_length_mm").fill("50");
    await page.getByTestId("param-hole_rows").fill("3");
    await expect(page.getByTestId("validation-errors")).toContainText(
      "Зменшіть кількість рядів отворів",
    );
    await expect(page.getByTestId("export-button")).toBeDisabled();
    await expect(page.getByTestId("furniture-leg-viewport").locator("canvas")).toHaveCount(0);
  });
});
