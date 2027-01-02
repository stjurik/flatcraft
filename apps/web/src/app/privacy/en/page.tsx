/**
 * /privacy/en — Privacy Policy (EN, draft).
 *
 * Straight translation of `/privacy` (UA). See PLAN.md WP3 for the choice
 * of a separate route over an i18n framework (avoiding a new dependency
 * pre soft-launch).
 */
import Link from "next/link";

import { localeAlternates } from "../../../i18n/hreflang";

export const metadata = {
  title: "Privacy Policy · hart.crimea.ua",
  description:
    "How the platform handles data: no tracking cookies, no sign-up, server in Poland (EU).",
  alternates: localeAlternates("en", "/privacy", "/privacy/en"),
};

interface Section {
  readonly id: string;
  readonly title: string;
  readonly body: string;
  readonly items?: ReadonlyArray<string>;
}

const SECTIONS: ReadonlyArray<Section> = [
  {
    id: "controller",
    title: "1. Who is responsible for the data",
    body:
      "The site is run by a private individual in Ukraine, the founder of the project. There is no " +
      "legal entity. For any question about your data, write to feedback@hart.crimea.ua.",
  },
  {
    id: "pii",
    title: "2. What data we receive",
    body:
      "There is no sign-up, so we do not ask for your name, email or phone number. We only receive " +
      "the following:",
    items: [
      "IP address. Our server and Cloudflare see it when you open the site. We need it to limit the " +
        "number of requests, and it ends up in the server's technical logs.",
      "Exports and size errors. We record the model, sizes, material, time and result. Instead of " +
        "the IP address we store a code that changes every day, so we cannot link what you did on " +
        "different days.",
      "Feedback about a part. If you fill in the form behind the QR code on a drawing, we store " +
        "your answer and text. Please do not include personal data there.",
      "Visit statistics. We record the page, the address you came from, browser, device type, " +
        "screen size, language and approximate location (country, region, city).",
      "Email. If you write to us, we receive your address and the text of your message.",
    ],
  },
  {
    id: "purposes",
    title: "3. Why, and on what legal basis",
    body:
      "We process the sizes to make the drawing you asked for. We process logs, statistics, export " +
      "records and feedback on the basis of legitimate interest: to protect the site from abuse, " +
      "find errors and improve the drawings. We show no ads, sell no data and make no automated " +
      "decisions with legal effect on you.",
  },
  {
    id: "cookies",
    title: "4. No tracking cookies",
    body:
      "The site sets one cookie, hart_locale. It remembers the language (Ukrainian or English) " +
      "and lasts 1 year. Statistics are counted by Umami on our own server, without cookies. To " +
      "tell one visitor from another, Umami makes a code from the IP address and browser details. " +
      "The code changes every month, and Umami does not store the IP address itself.",
  },
  {
    id: "sentry",
    title: "5. Error reports",
    body:
      "When something breaks, the site may send a technical report to Sentry (Functional Software, " +
      "Inc., USA). Before sending, we remove email, cookies and access keys. The report keeps the " +
      "error description, the page address and technical request headers, which may include an IP " +
      "address.",
  },
  {
    id: "location",
    title: "6. Where data is stored and who receives it",
    body: "These companies process data for us:",
    items: [
      "Mirohost, a Ukrainian hosting provider. The site, database and statistics run on one rented " +
        "server in Poland (EU).",
      "Cloudflare, Inc., USA. All requests to the site pass through its network. Its R2 storage " +
        "holds the drawing files and backups.",
      "Sentry, only for the error reports described above.",
    ],
  },
  {
    id: "backups",
    title: "7. Backups",
    body:
      "Every day at 03:00 Kyiv time we copy the database and the visit statistics. We encrypt the " +
      "copies on our own server and only then send them to Cloudflare R2. They cannot be read " +
      "without our key.",
  },
  {
    id: "retention",
    title: "8. How long we keep data",
    body: "The periods differ by type of data:",
    items: [
      "The download link for a drawing works for 1 hour. The file itself is deleted 90 days after " +
        "it was created.",
      "Backups are deleted after 30 days.",
      "Technical logs have a size limit: new entries push out old ones. There is no fixed period in " +
        "days.",
      "We keep export records, feedback and statistics for as long as they are needed to improve " +
        "the drawings. There is no automatic deletion for them yet.",
      "We keep emails for as long as we need them to answer you and sort out the issue. We will delete " +
        "them sooner if you ask.",
    ],
  },
  {
    id: "rights",
    title: "9. Your rights",
    body:
      "You can ask what data we hold about you, get a copy, have it corrected or deleted, restrict " +
      "its processing or object to it. Write to feedback@hart.crimea.ua and we will reply within 30 " +
      "days. We do not know which record belongs to whom, so include the link from the QR code on " +
      "your drawing: it lets us find the export and the feedback. You can complain to the Ukrainian " +
      "Parliament Commissioner for Human Rights or, in the EU, to your national data protection " +
      "authority.",
  },
  {
    id: "donations",
    title: "10. Donations and external links",
    body:
      "The platform does not accept money. The “Support Ukraine” links lead to Monobank and " +
      "UNITED24, and the community link leads to Discord. Their own privacy rules apply there. We " +
      "receive no data about your payment.",
  },
  {
    id: "changes",
    title: "11. Changes",
    body:
      "If we start collecting anything new, we will first update this page and the date at the " +
      "bottom.",
  },
];

export default function PrivacyPageEn() {
  return (
    <div className="bg-bg mx-auto flex w-full max-w-3xl flex-col gap-8 px-4 py-10 md:py-16">
      <div
        data-testid="privacy-draft-banner"
        className="border-warning bg-warning-surface rounded-lg border-2 p-4"
      >
        <p className="text-warning-foreground text-sm font-semibold">
          Draft. Not legal advice; the final version follows a lawyer review (Roadmap 5.4).
        </p>
      </div>

      <header data-testid="privacy-hero" className="flex flex-col gap-3">
        <h1 className="text-fg text-3xl font-bold md:text-4xl">Privacy Policy</h1>
        <p className="text-fg-muted">
          How this platform handles your data — written from the actual state of the code, not from
          an abstract template. Українська:{" "}
          <Link href="/privacy" className="underline">
            /privacy
          </Link>
          .
        </p>
      </header>

      <div className="flex flex-col gap-6">
        {SECTIONS.map((section) => (
          <section
            key={section.id}
            id={section.id}
            data-testid={`privacy-section-${section.id}`}
            className="flex flex-col gap-2"
          >
            <h2 className="text-fg text-xl font-semibold">{section.title}</h2>
            <p className="text-fg-muted leading-relaxed">{section.body}</p>
            {section.items ? (
              <ul className="text-fg-muted list-disc space-y-1 pl-5 leading-relaxed">
                {section.items.map((item) => (
                  <li key={item}>{item}</li>
                ))}
              </ul>
            ) : null}
          </section>
        ))}
      </div>

      <footer className="border-border border-t pt-6">
        <p className="text-fg-subtle text-sm">
          Last updated: 2027-01-01. Questions —{" "}
          <a
            href="mailto:feedback@hart.crimea.ua"
            className="underline"
            data-testid="privacy-contact-email"
          >
            feedback@hart.crimea.ua
          </a>
          .
        </p>
      </footer>
    </div>
  );
}
