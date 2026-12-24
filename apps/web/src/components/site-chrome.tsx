"use client";

import { Footer, Logo } from "@flatcraft/ui";
import Link from "next/link";
import { usePathname } from "next/navigation";

import { dictionaries } from "../i18n/dictionaries";
import { localeFromPathname } from "../i18n/routes";
import { LocaleSwitcher } from "./locale-switcher";
import { DISCORD_URL, SiteLinks } from "./site-links";

/**
 * Header home-link, локалізований (ADR-037). Client — локаль читається з
 * pathname через `usePathname()`, root layout сам лишається Server
 * Component і не знає про поточний маршрут.
 */
export function SiteHeaderHomeLink() {
  const pathname = usePathname();
  const locale = localeFromPathname(pathname);
  const dict = dictionaries[locale];
  const homeHref = locale === "en" ? "/en" : "/";

  return (
    <Link
      href={homeHref}
      aria-label={dict.common.homeAriaLabel}
      className="inline-flex items-center"
    >
      <Logo size="md" />
    </Link>
  );
}

const NAV_LINK_CLASS =
  "text-fg-muted hover:text-fg min-h-tap items-center rounded-sm px-2 text-sm font-medium md:px-3 " +
  "aria-[current=page]:text-primary focus-visible:ring-ring focus-visible:outline-none focus-visible:ring-2";

/**
 * Меню у шапці. На телефоні лишаються «Каталог» і перемикач мови — решта
 * пунктів є у футері, а бургер заради двох посилань — зайвий крок.
 */
export function SiteHeaderNav() {
  const pathname = usePathname();
  const locale = localeFromPathname(pathname);
  const nav = dictionaries[locale].common.nav;
  const prefix = locale === "en" ? "/en" : "";
  const catalogHref = `${prefix}/templates`;
  const aboutHref = `${prefix}/about`;
  // Сторінка виробу (`/products/*`) теж належить каталогу.
  const inCatalog = pathname.startsWith(catalogHref) || pathname.startsWith(`${prefix}/products/`);

  return (
    <nav data-testid="site-nav" aria-label={nav.aria} className="flex items-center gap-1 md:gap-2">
      <Link
        href={catalogHref}
        aria-current={inCatalog ? "page" : undefined}
        className={`inline-flex ${NAV_LINK_CLASS}`}
      >
        {nav.catalog}
      </Link>
      <Link
        href={aboutHref}
        aria-current={pathname === aboutHref ? "page" : undefined}
        className={`hidden sm:inline-flex ${NAV_LINK_CLASS}`}
      >
        {nav.about}
      </Link>
      <a
        href={DISCORD_URL}
        target="_blank"
        rel="noopener noreferrer"
        className={`hidden sm:inline-flex ${NAV_LINK_CLASS}`}
      >
        {nav.discord}
      </a>
      <LocaleSwitcher />
    </nav>
  );
}

/** Footer, локалізований (ADR-037) — tagline/donate-лейбл/SiteLinks за поточним locale. */
export function LocalizedFooter() {
  const pathname = usePathname();
  const locale = localeFromPathname(pathname);
  const dict = dictionaries[locale];

  return (
    <Footer
      tagline={dict.common.footerTagline}
      donateLabel={dict.common.footerDonate}
      linksSlot={<SiteLinks locale={locale} />}
    />
  );
}
