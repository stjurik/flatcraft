import { expect, test } from "@playwright/test";

const TEMPLATES: ReadonlyArray<{ slug: string; studioTestId: string; viewportTestId: string }> = [
  { slug: "l_bracket", studioTestId: "l-bracket-studio", viewportTestId: "l-bracket-viewport" },
  { slug: "z_bracket", studioTestId: "z-bracket-studio", viewportTestId: "z-bracket-viewport" },
  {
    slug: "corner_angle",
    studioTestId: "corner-angle-studio",
    viewportTestId: "corner-angle-viewport",
  },
  { slug: "wall_shelf", studioTestId: "wall-shelf-studio", viewportTestId: "wall-shelf-viewport" },
  {
    slug: "perforated_panel",
    studioTestId: "perforated-panel-studio",
    viewportTestId: "perforated-panel-viewport",
  },
];

const MOBILE = { width: 360, height: 640 } as const;

test.describe("Phase 2.14.a — mobile studio (360×640)", () => {
  test.use({ viewport: MOBILE });

  for (const { slug, studioTestId, viewportTestId } of TEMPLATES) {
    test(`${slug}: studio + viewport рендеряться, модель над формою, console-clean`, async ({
      page,
    }) => {
      const errors: string[] = [];
      page.on("console", (msg) => {
        if (msg.type() === "error") errors.push(msg.text());
      });

      await page.goto(`/templates/${slug}`);
      await expect(page.getByTestId(studioTestId)).toBeVisible();
      await expect(page.getByTestId(viewportTestId)).toBeVisible();
      // 3D canvas рендериться нижче (lazy-load → даємо час).
      await page.locator("canvas").first().waitFor({ state: "visible", timeout: 15_000 });

      // Модель стоїть перед першим полем форми, а не після кнопки експорту.
      const viewportBox = await page.getByTestId(viewportTestId).boundingBox();
      const formBox = await page.getByTestId("select-material_code").boundingBox();
      expect(viewportBox!.y + viewportBox!.height).toBeLessThanOrEqual(formBox!.y);

      expect(errors, errors.join("\n")).toEqual([]);
    });
  }

  test("l_bracket: модель лишається на екрані, коли форму прокручено до експорту", async ({
    page,
  }) => {
    await page.goto("/templates/l_bracket");
    await page.getByTestId("export-button").scrollIntoViewIfNeeded();
    await page.evaluate(() => window.scrollBy(0, 200));
    expect(await page.evaluate(() => window.scrollY)).toBeGreaterThan(0);
    const header = await page.getByTestId("site-header").boundingBox();
    const viewport = await page.getByTestId("l-bracket-viewport").boundingBox();
    // Липне під шапкою: не заїжджає під неї і не виїжджає за екран.
    expect(viewport!.y).toBeGreaterThanOrEqual(header!.y + header!.height);
    expect(viewport!.y + viewport!.height).toBeLessThan(MOBILE.height / 2);
  });

  test("wall_shelf: поради замість моделі читаються цілком, а не обрізані вікном", async ({
    page,
  }) => {
    await page.goto("/templates/wall_shelf");
    await page.getByTestId("param-back_height_mm").fill("1");
    const pane = page.getByTestId("wall-shelf-viewport");
    const fallback = pane.getByTestId("invalid-parameters-fallback");
    await expect(fallback).toBeVisible();
    // Кілька довгих порад — найгірший випадок для низького вікна.
    await fallback.locator("ul").evaluate((ul) => {
      const li = ul.querySelector("li")!;
      for (let i = 0; i < 8; i++) ul.append(li.cloneNode(true));
    });
    // Вікно не росте разом із переліком: інакше решта перевірок нічого не доводила б.
    expect(await fallback.evaluate((el) => el.scrollHeight > el.clientHeight)).toBe(true);
    const box = (await pane.boundingBox())!;
    const icon = (await fallback.locator("span").boundingBox())!;
    expect(icon.y).toBeGreaterThanOrEqual(box.y);
    await fallback.evaluate((el) => el.scrollTo(0, el.scrollHeight));
    const last = (await fallback.locator("li").last().boundingBox())!;
    expect(last.y + last.height).toBeLessThanOrEqual(box.y + box.height);
  });

  test("l_bracket: tap-targets material+thickness selects ≥ 44×44px", async ({ page }) => {
    await page.goto("/templates/l_bracket");
    const ids = ["select-material_code", "select-thickness_mm"];
    for (const id of ids) {
      const dim = await page
        .getByTestId(id)
        .evaluate((el: HTMLElement) => ({ w: el.offsetWidth, h: el.offsetHeight }));
      expect(dim.w, `${id} width`).toBeGreaterThanOrEqual(44);
      expect(dim.h, `${id} height`).toBeGreaterThanOrEqual(44);
    }
  });

  test("Export button на mobile ≥44px (інваріант WCAG 2.5.5)", async ({ page }) => {
    await page.goto("/templates/l_bracket");
    const dim = await page
      .getByTestId("export-button")
      .evaluate((el: HTMLElement) => ({ w: el.offsetWidth, h: el.offsetHeight }));
    expect(dim.w).toBeGreaterThanOrEqual(44);
    expect(dim.h).toBeGreaterThanOrEqual(44);
  });
});

test.describe("Phase 2.14.a — desktop studio (1280×800)", () => {
  test.use({ viewport: { width: 1280, height: 800 } });

  test("модель праворуч від форми і цілком на екрані після прокрутки", async ({ page }) => {
    await page.goto("/templates/corner_angle");
    await page.getByTestId("export-button").evaluate((el) => el.scrollIntoView({ block: "end" }));
    const form = await page.getByTestId("corner-angle-editor").boundingBox();
    const viewport = await page.getByTestId("corner-angle-viewport").boundingBox();
    expect(viewport!.x).toBeGreaterThanOrEqual(form!.x + form!.width);
    expect(viewport!.y).toBeGreaterThanOrEqual(0);
    expect(viewport!.y + viewport!.height).toBeLessThanOrEqual(800);
  });
});
