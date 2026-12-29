import { expect, test } from "@playwright/test";

test.describe("/templates/simple_shelf_bracket — Полицетримач простий", () => {
  test("картка → студія: одне поле, 3D, підсумок", async ({ page }) => {
    const consoleErrors: string[] = [];
    page.on("console", (msg) => {
      if (msg.type() === "error") consoleErrors.push(msg.text());
    });

    await page.goto("/templates?tab=parts");
    await page
      .locator('[data-testid="template-card"][data-slug="simple_shelf_bracket"]')
      .getByTestId("template-card-cta")
      .click();

    await expect(page).toHaveURL("/templates/simple_shelf_bracket");
    await expect(page.getByTestId("template-detail-title")).toHaveText("Полицетримач простий");
    await expect(page.getByTestId("param-leg_mm")).toHaveValue("200");
    await expect(page.locator('[data-testid^="param-"]')).toHaveCount(1);
    const summary = page.getByTestId("simple-shelf-bracket-summary");
    await expect(summary).toContainText("Смуга 90 мм, отвори 4 × Ø3.5 мм");
    await expect(summary).toContainText("Комплект: 2 однакові деталі");
    await expect(page.getByTestId("validation-ok")).toBeVisible();

    const canvas = page.getByTestId("simple-shelf-bracket-viewport").locator("canvas");
    await expect(canvas).toBeVisible({ timeout: 15_000 });
    expect(consoleErrors, consoleErrors.join("\n")).toEqual([]);
  });

  test("зміна катета перераховує підсумок", async ({ page }) => {
    await page.goto("/templates/simple_shelf_bracket");
    await page.getByTestId("param-leg_mm").fill("300");
    await expect(page.getByTestId("simple-shelf-bracket-summary")).toContainText(
      "Смуга 135 мм, отвори 4 × Ø4.5 мм",
    );
    await expect(page.getByTestId("export-button")).toBeEnabled();
  });

  test("катет поза межами → без 3D, експорт заблоковано", async ({ page }) => {
    await page.goto("/templates/simple_shelf_bracket");
    const viewport = page.getByTestId("simple-shelf-bracket-viewport");
    await expect(viewport.locator("canvas")).toBeVisible({ timeout: 15_000 });
    for (const value of ["20", "305", "5000", ""]) {
      await page.getByTestId("param-leg_mm").fill(value);
      await expect(page.getByTestId("export-button")).toBeDisabled();
      await expect(viewport.locator("canvas")).toHaveCount(0);
      await expect(page.getByTestId("simple-shelf-bracket-summary")).not.toContainText("NaN");
      // Поля «ширина» тут немає, тож і поради про неї бути не може.
      await expect(page.getByTestId("validation-errors")).not.toContainText("ширину");
    }
  });

  test("інша товщина або матеріал → пояснення, експорт заблоковано", async ({ page }) => {
    await page.goto("/templates/simple_shelf_bracket");
    const errors = page.getByTestId("validation-errors");
    const exportButton = page.getByTestId("export-button");
    await expect(exportButton).toBeEnabled();

    await page.getByTestId("select-thickness_mm").selectOption("4");
    await expect(errors).toContainText("Оберіть товщину полицетримача: 1, 1.5, 2, 2.5, 3 мм");
    await expect(exportButton).toBeDisabled();

    await page.getByTestId("select-thickness_mm").selectOption("3");
    await expect(page.getByTestId("validation-ok")).toBeVisible();

    await page.getByTestId("select-material_code").selectOption("aluminum_5754");
    await expect(errors).toContainText("нержавійної сталі");
    await expect(exportButton).toBeDisabled();
  });
});
