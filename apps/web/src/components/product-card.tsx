import type { ProductSummary } from "@flatcraft/types";
import { Button } from "@flatcraft/ui";
import Link from "next/link";

import { dictionaries } from "../i18n/dictionaries";
import { DEFAULT_LOCALE, type Locale } from "../i18n/locale";
import { TemplateThumb } from "./template-thumb";

interface ProductCardProps {
  readonly product: ProductSummary;
  /**
   * Map slug → name_uk для опису «На основі: <шаблон>». Резолвиться у консумері
   * (templates/page.tsx уже fetch'ить templates listing — використовуємо ту ж
   * мапу замість додаткового JOIN у API).
   */
  readonly baseTemplateNameBySlug: ReadonlyMap<string, string>;
  readonly locale?: Locale;
}

/**
 * Картка продукту для каталогу `/templates?tab=products` (Phase 3.0 PR 3, ADR-027).
 *
 * Аналог `<TemplateCard>` за структурою (article + thumb + title-link + CTA),
 * але дзеркалить product-аспекти: «На основі: <base_template>» замість slug'у,
 * `previewImageUrl` дає seed; якщо його немає — контур базового шаблону.
 *
 * `locale` (ADR-037 §4) перекладає ЛИШЕ статичну обгортку — `product.name`/
 * `.description` немає `_en`-поля у схемі (на відміну від templates), тому
 * DB-контент лишається UA на обох локалях (задокументовано, «Опитування» PR).
 */
export function ProductCard({
  product,
  baseTemplateNameBySlug,
  locale = DEFAULT_LOCALE,
}: ProductCardProps) {
  const dict = dictionaries[locale].productCard;
  const href = locale === "en" ? `/en/products/${product.slug}` : `/products/${product.slug}`;
  // Базовий шаблон може бути неопублікованим (enclosed_shelf) — тоді рядок
  // «На основі» не показуємо: технічний slug людині нічого не каже.
  const baseTemplateName = baseTemplateNameBySlug.get(product.baseTemplateSlug);

  return (
    <article
      data-testid="product-card"
      data-slug={product.slug}
      className="bg-bg-elevated border-border hover:border-border-strong duration-base group flex flex-col overflow-hidden rounded-lg border shadow-md transition-shadow ease-out hover:shadow-lg"
    >
      <Link
        href={href}
        prefetch
        aria-label={dict.configureAria(product.name)}
        data-testid="product-card-thumb-link"
        className="focus-visible:ring-primary focus-visible:outline-none focus-visible:ring-2"
      >
        <div className="bg-surface-sunken border-border text-fg-subtle group-hover:text-primary duration-base flex aspect-[4/3] items-center justify-center border-b transition-colors ease-out">
          {product.previewImageUrl ? (
            <img
              src={product.previewImageUrl}
              alt={product.name}
              className="h-full w-full object-cover"
            />
          ) : (
            <TemplateThumb slug={product.baseTemplateSlug} />
          )}
        </div>
      </Link>

      <div className="flex flex-1 flex-col gap-3 p-5">
        <h3 className="font-display text-fg text-xl font-semibold">
          <Link
            href={href}
            prefetch
            data-testid="product-card-title-link"
            className="hover:text-primary duration-fast transition-colors ease-out"
          >
            {product.name}
          </Link>
        </h3>

        {product.description ? (
          <p className="text-fg-muted text-sm">{product.description}</p>
        ) : null}

        {baseTemplateName ? (
          <p className="text-fg-subtle text-xs" data-testid="product-card-base-template">
            {dict.basedOnLabel} <span className="text-fg-muted">{baseTemplateName}</span>
          </p>
        ) : null}

        <Button asChild variant="default" size="md" className="mt-auto self-start">
          <Link href={href} prefetch data-testid="product-card-cta">
            {dict.cta}
          </Link>
        </Button>
      </div>
    </article>
  );
}
