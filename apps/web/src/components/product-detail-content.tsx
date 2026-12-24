import { TEMPLATE_REGISTRY, type TemplateSlug } from "@flatcraft/templates";
import type { MaterialChoice, ProductDetail } from "@flatcraft/types";
import Link from "next/link";

import { RegistryTemplateStudio } from "./registry-template-studio";
import { dictionaries } from "../i18n/dictionaries";
import { DEFAULT_LOCALE, type Locale } from "../i18n/locale";

interface ProductDetailContentProps {
  readonly product: ProductDetail;
  readonly materials: ReadonlyArray<MaterialChoice>;
  readonly locale?: Locale;
}

/**
 * `/products/[slug]` (ADR-037 §2/§5) — breadcrumb/header локалізовано,
 * студія СВІДОМО НЕ ЧІПАЄТЬСЯ (як templateDetail). `product.name`/
 * `.description` не має `_en`-поля у схемі — лишається UA-контентом на
 * обох локалях (задокументовано ADR-037 §4).
 */
export function ProductDetailContent({
  product,
  materials,
  locale = DEFAULT_LOCALE,
}: ProductDetailContentProps) {
  const dict = dictionaries[locale].productDetail;
  const catalogHref = locale === "en" ? "/en/templates" : "/templates";

  return (
    <div className="mx-auto flex w-full max-w-7xl flex-col gap-6 px-4 py-6 md:px-6 md:py-8">
      <header className="flex flex-col gap-2">
        <Link
          href={catalogHref}
          className="text-fg-muted hover:text-fg min-h-tap inline-flex items-center self-start text-sm"
        >
          {dict.back}
        </Link>
        <h1
          className="font-display text-fg text-3xl font-semibold tracking-tight md:text-4xl"
          data-testid="product-detail-title"
        >
          {product.name}
        </h1>
        {product.description ? (
          <p className="text-fg-muted max-w-2xl">{product.description}</p>
        ) : null}
      </header>

      <ProductStudioSwitch
        product={product}
        materials={materials}
        unsupportedBase={dict.unsupportedBase}
      />
    </div>
  );
}

function ProductStudioSwitch({
  product,
  materials,
  unsupportedBase,
}: {
  readonly product: ProductDetail;
  readonly materials: ReadonlyArray<MaterialChoice>;
  readonly unsupportedBase: (baseSlug: string) => string;
}) {
  // Resolved initial = base defaults ← merge fixedParameters (для product-mode
  // TemplateStudio додатково ре-мерджить fixed на кожному onChange — захист
  // від випадкового override). Тут — стартова форма для першого render'у.
  const baseDefaults = product.baseTemplate.defaultParameters;

  // Registry-driven шлях (Run 7 Master Registry Track, Етап 2). Product-мета
  // (name/description/fixedParameters/userEditableFields) — з ЖИВИХ даних БД
  // (product), не зі статичного `def.products` (той — лише декларативне
  // дзеркало parameter-shape для conformance/документації, docs/12 §1).
  const registryDef = TEMPLATE_REGISTRY[product.baseTemplateSlug as TemplateSlug] as
    | (typeof TEMPLATE_REGISTRY)[TemplateSlug]
    | undefined;
  if (registryDef) {
    const merged = { ...baseDefaults, ...product.fixedParameters };
    const parsed = registryDef.schema.safeParse(merged);
    return (
      <RegistryTemplateStudio
        slug={product.baseTemplateSlug as TemplateSlug}
        initialParameters={parsed.success ? parsed.data : registryDef.defaults}
        materials={materials}
        product={{
          name: product.name,
          description: product.description,
          fixedParameters: product.fixedParameters,
          userEditableFields: product.userEditableFields,
        }}
      />
    );
  }

  return (
    <p data-testid="product-base-unsupported" className="text-fg-muted text-sm">
      {unsupportedBase(product.baseTemplateSlug)}
    </p>
  );
}
