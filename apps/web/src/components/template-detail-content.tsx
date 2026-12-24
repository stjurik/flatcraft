import { TEMPLATE_REGISTRY, type TemplateSlug } from "@flatcraft/templates";
import type { MaterialChoice, TemplateDetail } from "@flatcraft/types";
import Link from "next/link";

import { RegistryTemplateStudio } from "./registry-template-studio";
import { dictionaries } from "../i18n/dictionaries";
import { DEFAULT_LOCALE, type Locale } from "../i18n/locale";

interface TemplateDetailContentProps {
  readonly template: TemplateDetail;
  readonly materials: ReadonlyArray<MaterialChoice>;
  readonly locale?: Locale;
}

/**
 * `/templates/[slug]` (ADR-037 §2/§5) — breadcrumb/header локалізовано,
 * студія (`TemplateStudio`) — СВІДОМО НЕ ЧІПАЄТЬСЯ (AutoForm-лейбли/Zod
 * мігрують на Registry, Run 7). Тому на `/en/templates/[slug]` студія
 * лишається українською — задокументований компроміс Etap A.
 */
export function TemplateDetailContent({
  template,
  materials,
  locale = DEFAULT_LOCALE,
}: TemplateDetailContentProps) {
  const dict = dictionaries[locale].templateDetail;
  const catalogHref = locale === "en" ? "/en/templates" : "/templates";
  const name = locale === "en" ? template.nameEn : template.nameUk;
  const description = locale === "en" ? template.descriptionEn : template.descriptionUk;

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
          data-testid="template-detail-title"
        >
          {name}
        </h1>
        {description ? <p className="text-fg-muted max-w-2xl">{description}</p> : null}
      </header>

      <TemplateStudioSwitch
        slug={template.slug}
        defaults={template.defaultParameters}
        materials={materials}
        unsupported={dict.unsupported}
      />
    </div>
  );
}

function TemplateStudioSwitch({
  slug,
  defaults,
  materials,
  unsupported,
}: {
  readonly slug: string;
  readonly defaults: Record<string, unknown>;
  readonly materials: ReadonlyArray<MaterialChoice>;
  readonly unsupported: (slug: string) => string;
}) {
  // Registry-driven шлях (Run 7 Master Registry Track, Етап 2) — ПЕРШИЙ,
  // перед хардкод-гілками, що по одній зникають з кожною наступною міграцією.
  const registryDef = TEMPLATE_REGISTRY[slug as TemplateSlug] as
    | (typeof TEMPLATE_REGISTRY)[TemplateSlug]
    | undefined;
  if (registryDef) {
    const parsed = registryDef.schema.safeParse(defaults);
    return (
      <RegistryTemplateStudio
        slug={slug as TemplateSlug}
        initialParameters={parsed.success ? parsed.data : registryDef.defaults}
        materials={materials}
      />
    );
  }
  return (
    <p data-testid="template-editor-unsupported" className="text-fg-muted text-sm">
      {unsupported(slug)}
    </p>
  );
}
