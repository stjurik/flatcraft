# 03. Architecture Decision Records (ADR)

> Кожне нетривіальне технічне рішення фіксуємо тут. Коротко: контекст → рішення → наслідки → альтернативи. Якщо рішення скасовано — статус `Superseded by ADR-N`.

## Індекс

> Підтримується кожним новим ADR (додати рядок при створенні). Джерело дат — заголовок `**Статус:**` у самому записі; де його нема — позначено «дата не зафіксована» (не вигадувати).

| №       | Назва                                                                              | Статус                                                          | Дата                |
| ------- | ---------------------------------------------------------------------------------- | --------------------------------------------------------------- | ------------------- |
| ADR-001 | Монорепо на pnpm + Turborepo                                                       | Accepted                                                        | 2026-05-08          |
| ADR-002 | Two-language CAD pipeline (TS + Python)                                            | Accepted                                                        | 2026-05-08          |
| ADR-003 | Drizzle ORM, не Prisma                                                             | Accepted                                                        | 2026-05-08          |
| ADR-004 | BullMQ для черги CAD-задач                                                         | Accepted                                                        | 2026-05-08          |
| ADR-005 | Single VPS на DigitalOcean для MVP                                                 | Superseded by ADR-011                                           | 2026-05-08          |
| ADR-006 | GDPR-by-design з першого дня                                                       | Accepted                                                        | 2026-05-08          |
| ADR-007 | Auth.js (NextAuth) для автентифікації                                              | Accepted                                                        | 2026-05-08          |
| ADR-008 | Cloudflare R2 для long-term storage                                                | Accepted                                                        | 2026-05-08          |
| ADR-009 | TDD з першого дня, цільове покриття 80%                                            | Accepted                                                        | 2026-05-08          |
| ADR-010 | Логування — pino з redact, без structured stack у консоль                          | Accepted                                                        | 2026-05-08          |
| ADR-011 | Mirohost Cloud замість DigitalOcean                                                | Accepted (supersedes ADR-005)                                   | 2026-05-14          |
| ADR-012 | UUID v4 у схемі, v7 — окремою міграцією після Postgres 18                          | Accepted                                                        | 2026-05-16          |
| ADR-013 | Browser-side preview через three.js Shape, OpenCascade.js відкладено               | Accepted                                                        | 2026-05-17          |
| ADR-014 | Caddy + Cloudflare Origin Certificate замість Let's Encrypt                        | Accepted                                                        | 2026-05-22          |
| ADR-015 | Drizzle міграції + seed у entrypoint api-контейнера                                | Accepted                                                        | 2026-05-28          |
| ADR-016 | Visual design system — warm industrial, single light theme, mobile-first           | Accepted                                                        | 2026-05-30          |
| ADR-017 | Group metadata у Zod через `.describe("group:G\|label:L")`                         | Accepted                                                        | 2026-05-30          |
| ADR-018 | `material_code` доставляється до API, але обрізається перед cad-worker'ом          | Superseded by ADR-043                                           | 2026-05-30          |
| ADR-019 | Server-side validation як інваріант export-pipeline                                | Accepted                                                        | дата не зафіксована |
| ADR-020 | Soft-launch без auth/donations (Phase 3+4 → v1.1 conditional)                      | Accepted                                                        | 2026-06-04          |
| ADR-021 | Drawing polish — auto-layout corner picker + єдина конвенція осей + UA-одиниці BOM | Accepted                                                        | 2026-06-05          |
| ADR-022 | Клієнтська валідація матриці гибу через bake'ed snapshot                           | Accepted                                                        | 2026-06-08          |
| ADR-023 | Discord як infrastructure-as-code — декларативний TS-config + idempotent reconcile | Accepted                                                        | 2026-06-11          |
| ADR-024 | Production-grade DXF — рівно 2 шари + color-coded cut paths                        | Accepted                                                        | 2026-06-15          |
| ADR-025 | Ізометрія у PDF через OCC hidden-line-removal (вектор, детермінований)             | Accepted                                                        | 2026-06-16          |
| ADR-026 | R3F render-gate + ErrorBoundary як defense-in-depth проти крашу на invalid params  | Accepted                                                        | 2026-06-16          |
| ADR-027 | Products як preset базового шаблону                                                | Accepted (відновлено housekeeping 2026-07-17, джерело — PR #28) | 2026-06-22          |
| ADR-028 | Валідація перфорації (pitch > розмір отвору) як окремий gate                       | Accepted                                                        | 2026-06-24          |
| ADR-029 | Клієнтський перемикач форми отвору над двома шаблонами (без злиття)                | Superseded by ADR-031                                           | 2026-06-26          |
| ADR-030 | Перфо-монтажна панель — ребриста (4 фланці + кутові отвори), не опційно            | Accepted (розширено ADR-031)                                    | 2026-06-25          |
| ADR-031 | Уніфікація перфо-панелі в ОДИН параметричний шаблон (форма отвору — параметр)      | Accepted (supersedes ADR-029, розширює ADR-030)                 | 2026-06-26          |
| ADR-032 | Observability & self-improvement loop                                              | Accepted                                                        | 2026-07-05          |
| ADR-033 | Template Registry contract — єдиний реєстр шаблонів + conformance-suite            | Accepted                                                        | 2026-07-13          |
| ADR-034 | Manufacturing process layer                                                        | Зарезервовано (run A3 не запущено, `docs/15` §A3)               | —                   |
| ADR-035 | AI bugfix flow v2 — issue → тріаж → фікс (Actions) → локальне мультиагентне рев'ю  | Accepted                                                        | 2026-07-19          |
| ADR-036 | Модель розробки 2.0 — треки, ритми, мультиагентний конвеєр                         | Accepted; §3 переглянуто 2026-09-24 — OQ-35                     | 2026-07-18          |
| ADR-037 | i18n-архітектура — власні словники + `/en/*` routing (Etap A)                      | Accepted                                                        | 2026-07-20          |
| ADR-038 | Repo visibility → private (MIT лишається на роздані знімки)                        | Accepted; виконання (D.1) відкладено 2026-09-17 — OQ-30         | 2026-08-11          |
| ADR-039 | Автономне середовище розробки на A8 — оракули в CI, агенти на залізі               | Accepted                                                        | 2026-08-11          |
| ADR-040 | Auto-merge оборотного класу у тестовому режимі                                     | Accepted (скасовується на публічний launch)                     | 2026-08-11          |
| ADR-041 | Критерії переїзду prod з Mirohost MS21 — метрики і пороги                          | **Proposed** (рішення не приймається)                           | 2026-08-11          |
| ADR-042 | Пульт розробки — знімок стану середовища, лише читання                             | Accepted (етап 1; етапи 2–3 — окремі рішення)                   | 2026-09-30          |
| ADR-043 | Матеріал у cad-worker: `material_code` передається, K-фактор — за матеріалом       | Accepted                                                        | 2026-10-15          |
| ADR-044 | Контракт A8 для оркестратора — користувач, двері, ідентичність, згода, сторож      | **Proposed**                                                    | 2026-11-02          |
| ADR-045 | Організація системи — ролі, ідентичності, цикли, гейти, етапи                      | **Proposed**                                                    | 2026-11-18          |

---

## ADR-001: Монорепо на pnpm + Turborepo

**Статус:** Accepted (2026-05-08)

**Контекст:** Розробляємо одночасно frontend (Next.js), backend (Fastify), CAD-engine (TypeScript), CAD-worker (Python), спільні типи. Solo-розробник, junior-рівень. Треба мінімізувати context-switching і зберегти єдиний source-of-truth для типів.

**Рішення:** pnpm workspaces + Turborepo. Один `package.json` на корені, окремі для кожного workspace. Python (`workers/cad`) живе в тому ж репо, але з власним `pyproject.toml` і `uv` для залежностей.

**Наслідки:**

- ✅ Спільні типи (`packages/types`) перевикористовуються між web і api без публікації npm-пакета.
- ✅ Один `git push` оновлює і фронт, і бек атомарно.
- ✅ Turbo кешує `lint`/`build`/`test` між запусками (швидкий CI).
- ❌ Junior-розробник стикнеться з нюансами pnpm workspace (не страшно, бо `pnpm install` робить все автоматично).

**Альтернативи:** Lerna (застарілий), Nx (надмірно потужний, learning curve), полирепо (багато overhead для solo).

---

## ADR-002: Two-language CAD pipeline (TS + Python)

**Статус:** Accepted (2026-05-08)

**Контекст:** Потрібно одночасно (а) живий 3D-прев'ю в браузері з відкликом <200мс, (б) точна розгортка з K-фактором + експорт DXF/PDF/STEP. OpenCascade.js працює в браузері, але важкі операції повільні і нестабільні. CadQuery (Python wrapper над OpenCascade) — стабільний, добре документований, основний інструмент open-source CAD.

**Рішення:** OpenCascade.js на frontend (preview-mesh, миттєвий feedback) + Python CadQuery на сервері (фінальна геометрія, розгортка, експорт).

**Наслідки:**

- ✅ UX швидкий, server-side обчислення детерміновані і легко тестуються.
- ✅ Python-екосистема краще для CAD-обчислень.
- ❌ Два мови у проєкті — додатковий інструментарій (uv, pytest, mypy) поряд з pnpm/vitest.
- ❌ Junior-розробнику складніше переключатися; компенсуємо детальною документацією у `workers/cad/README.md`.

**Альтернативи:** OpenCascade.js end-to-end (повільно для важких операцій), Manifold (нова бібліотека, мало документації), власний solver (немає сенсу).

---

## ADR-003: Drizzle ORM, не Prisma

**Статус:** Accepted (2026-05-08)

**Контекст:** Потрібен ORM для PostgreSQL з типобезпекою, міграціями, JSON-полями. Альтернативи: Prisma, Drizzle, Kysely.

**Рішення:** Drizzle ORM.

**Наслідки:**

- ✅ Тонкий рантайм (не запускає окремий Node-процес як Prisma).
- ✅ SQL-first DSL, явна композиція запитів.
- ✅ Кращий контроль над JSONB і складними індексами (потрібно для зберігання `model_parameters` як JSON).
- ❌ Менша екосистема, ніж у Prisma; деякі фічі ще emerging.
- ✅ Junior-friendly: прямі SQL-вирази, легко налагоджувати в `psql`.

**Альтернативи:** Prisma (важкий рантайм, схема в окремому DSL), Kysely (тільки query-builder, немає міграцій з коробки).

---

## ADR-004: BullMQ для черги CAD-задач

**Статус:** Accepted (2026-05-08)

**Контекст:** Експорт DXF/PDF — секунди (1–5 c для простих виробів), але блокує API-thread. Потрібна черга, фронт має бачити прогрес.

**Рішення:** Redis + BullMQ. Fastify ставить job → Python-worker (через `bullmq-py`) виконує → пише результат у Postgres + R2 → фронт отримує SSE.

**Наслідки:**

- ✅ Простий setup, Redis вже потрібен для rate-limit і session cache.
- ✅ Retry-логіка з коробки.
- ❌ Python-клієнт BullMQ менш активний за TS — якщо буде неприємно, перейдемо на власний invariant через Redis Streams.

**Альтернативи:** RabbitMQ (overkill), AWS SQS (vendor lock-in, не self-hosted), власна черга через Postgres NOTIFY (simple але без retry).

---

## ADR-005: Single VPS на DigitalOcean для MVP

**Статус:** ~~Accepted (2026-05-08)~~ — **Superseded by ADR-011 (2026-05-14)**

> ⚠️ Це рішення скасовано. Замовник перейшов на Mirohost Cloud (український хостинг, дата-центр у Києві). Актуальне рішення — ADR-011. Текст нижче лишаємо для історії.

**Контекст:** 10 user/day, 100 drawings/day. Треба дешево, GDPR-compliant, легко-deploy. Замовник обрав DigitalOcean (не Hetzner).

**Рішення:** один droplet `s-2vcpu-4gb` (~$24/міс) у регіоні `fra1` (Frankfurt, EU GDPR). На ньому крутиться: docker-compose stack — Postgres + Redis + MinIO + web + api + cad-worker. R2 (Cloudflare) для long-term storage DXF/PDF/STEP. Cloudflare DNS + проксі для SSL.

**Наслідки:**

- ✅ Дешево, зрозуміло, відтворювано.
- ✅ Single-point-of-failure прийнятний для MVP (Privacy Policy має застереження «best-effort uptime, no SLA»).
- ❌ Якщо завантаження вирасте 10×, треба буде розбивати: Postgres → DO Managed DB; Worker → окремий droplet або Kubernetes.
- ❌ Backup-стратегія — щоденний `pg_dump` → R2 (см. Phase 5 у Roadmap).

**Альтернативи:** Hetzner (дешевше, але замовник проти), AWS (overkill для масштабу), Cloudflare Workers + D1 (cool, але D1 ще обмежений).

---

## ADR-006: GDPR-by-design з першого дня

**Статус:** Accepted (2026-05-08)

**Контекст:** Аудиторія включає ЄС. Без GDPR-compliance ризикуємо штраф навіть як хобі-проєкт.

**Рішення:**

- Збираємо мінімум PII: тільки email + опційно ім'я (для імені на креслі).
- IP-адреса використовується тільки для rate-limit, не зберігається довше 24 годин.
- Усі логи без PII (pino redact + sentry beforeSend).
- Cookie banner мінімальний (тільки function-essential cookies без consent, аналітика — лише після opt-in).
- DSR endpoints: `/account/export-data` (JSON dump) і `/account/delete` (soft-delete з 30-day grace period).
- Privacy Policy + ToS + Cookie Policy у `legal/`, UA + EN.

**Наслідки:**

- ✅ Можемо легально приймати ЄС-користувачів.
- ❌ Додаткова робота на Phase 5 (~3 дні).

**Альтернативи:** Geo-блокування ЄС (втрачаємо аудиторію), повний consent-management — overkill.

---

## ADR-007: Auth.js (NextAuth) для автентифікації

**Статус:** Accepted (2026-05-08)

**Контекст:** Email+password, Google OAuth. Сесії, JWT, refresh, CSRF.

**Рішення:** Auth.js v5 (поки бета, але стабільний для нашого scope) для Next.js, Fastify консумує JWT, який видає Auth.js.

**Наслідки:**

- ✅ Готова логіка OAuth, CSRF, JWT.
- ✅ Open-source, без vendor lock-in.
- ❌ Бета-версія — слідкуємо за breaking changes у release notes.

**Альтернативи:** Clerk (vendor lock-in, платний), власна реалізація (overkill для MVP), Supabase Auth (потягне ще одну залежність).

---

## ADR-008: Cloudflare R2 для long-term storage

**Статус:** Accepted (2026-05-08)

**Контекст:** Зберігаємо DXF/PDF/STEP/3D-thumbnails. У середньому 100 файлів/день × 4 формати × ~200 KB = ~80 MB/день. За рік ~30 GB.

**Рішення:** Cloudflare R2 (S3-compatible API). Локально в dev — MinIO у docker-compose.

**Наслідки:**

- ✅ Egress безкоштовний (велика економія).
- ✅ S3-compatible — переносимо на AWS S3 за 5 хвилин якщо потрібно.
- ✅ EU-юрисдикція (CF EU) — артефакти й бекапи фізично поза Україною, що дає resilience для київського ДЦ.
- ❌ Cloudflare акаунт обов'язковий (вже потрібен для DNS).
- ⚠️ **Після ADR-011 R2 — не «бажано», а обов'язково:** на сервері Mirohost Cloud MS21 лише 40 ГБ диска, локально тримати зростаючі DXF/PDF/STEP не можна. Self-hosted MinIO лишається тільки для dev.

**Альтернативи:** AWS S3 (egress дорогий), self-hosted MinIO у prod (на 40-ГБ диску не поміститься — відкинуто), Backblaze B2 (можлива заміна, якщо CF не влаштує).

---

## ADR-009: TDD з першого дня, цільове покриття 80%

**Статус:** Accepted (2026-05-08)

**Контекст:** CAD-обчислення — найгірший клас помилок: «непомітно неправильно», виробник зробить криве замовлення. Треба регресійні снепшоти.

**Рішення:**

- Кожна нова фіча → спочатку red test, потім green code, потім refactor.
- CAD-engine: snapshot-тести (фіксований seed → фіксований DXF byte-output).
- Cтек тестів: Vitest (TS), pytest (Python), Playwright (e2e), supertest (API integration).
- 80% line coverage — необхідна умова, але не достатня. Mutation testing (Stryker) на ключових модулях `cad-engine`, `validators`, `unfold`.

**Наслідки:**

- ✅ Безпечні рефакторинги.
- ✅ Документація через тести.
- ❌ Phase 1–2 повільніші на 30%; компенсується менше багами на Phase 5.

---

## ADR-010: Логування — pino з redact, без structured stack у консоль

**Статус:** Accepted (2026-05-08)

**Контекст:** Простий setup для одного сервера, треба збирати JSON-логи + redact PII.

**Рішення:**

- Pino у Fastify і CAD-worker (через `python-json-logger`).
- Redact: `req.headers.authorization`, `req.body.password`, `*.email` → `[REDACTED]`.
- У dev — pino-pretty.
- У prod — JSON-файли у `/var/log/flatcraft/`, ротація через `logrotate`.
- Sentry для exceptions (з `beforeSend` фільтром).

**Наслідки:** Доки масштабу немає — без ELK/Loki. Якщо потрібно буде, додамо в Phase 5.

---

## ADR-011: Mirohost Cloud замість DigitalOcean

**Статус:** Accepted (2026-05-14) — _supersedes ADR-005_

**Контекст:** ADR-005 фіксував один droplet на DigitalOcean (Frankfurt). Замовник вирішив перейти на **Mirohost** — найбільший український хостинг-провайдер — з міркувань: український бізнес, оплата у грн, підтримка українською, дата-центр у Києві. Конкретний тариф обрано після перевірки лінійки продуктів Mirohost (shared-хостинг непридатний — лише PHP/MySQL без Docker і root; eVPS не дає явного root; Cloud — дає).

**Рішення:** **Mirohost Cloud, тариф MS21 — 2 vCPU / 4 GB RAM / 40 GB SSD**, дата-центр Київ («EU-IEV-1»). Продукт Cloud надає root-доступ → ставимо Docker самостійно. На сервері — той самий docker-compose stack, що планувався: Postgres + Redis + web + api + cad-worker.

Похідні рішення, що випливають із характеристик MS21:

1. **Артефакти (DXF/PDF/STEP/thumbnails) і бекапи → Cloudflare R2, обов'язково.** 40 ГБ диска не вмістить зростаючі файли (~80 МБ/день, ~30 ГБ/рік). Self-hosted MinIO лишається тільки для dev. Це посилює ADR-008.
2. **CAD-worker concurrency = 1** (макс. 2) і обов'язковий swap — 4 ГБ RAM на весь стек із CadQuery/OpenCascade тіснувато.
3. **Без Terraform.** Mirohost не має Terraform-провайдера. Інфраструктуру (сервер) створює замовник вручну в панелі Mirohost; усе налаштування (Docker, docker-compose, .env, systemd, backups, firewall) — через **Ansible** на вже наявному сервері. Каталог `infra/terraform/` з репо прибираємо.
4. **Cloudflare лишається попереду** як DNS + проксі + SSL + WAF (геоблок RU/BY). З українським origin-сервером це навіть цінніше: ховає реальний IP, додає DDoS-захист.

**Наслідки:**

- ✅ Український провайдер, оплата у грн, підтримка українською — узгоджено з соціальним характером проєкту.
- ✅ Root + Docker → архітектура (ADR-001..004) не змінюється, лише цільова машина.
- ✅ Cloudflare R2 для бекапів поза Україною = resilience, якщо київський ДЦ постраждає.
- ⚠️ **GDPR: дані фізично в Україні.** Україна поки не має повного adequacy decision від ЄС → формально «третя країна». Не блокер, але вимагає: (а) формулювання у Privacy Policy про розташування даних і використання Standard Contractual Clauses; (б) явної згоди користувача. Див. ADR-006 і `docs/04_RISKS.md` (R-04, R-05).
- ⚠️ 4 ГБ RAM — робочий мінімум. Перший крок масштабування — апгрейд тарифу Cloud по RAM.
- ⚠️ 40 ГБ диск — треба моніторинг disk usage з алертом; усе «важке» виносимо в R2.
- ❌ Немає Terraform-відтворюваності інфри — компенсуємо Ansible-плейбуком + документованою інструкцією створення сервера.

**Альтернативи:**

- DigitalOcean (ADR-005) — скасовано рішенням замовника.
- Mirohost shared-хостинг (тарифи Міні/Сайт/Портал) — **непридатний**: лише PHP/MySQL, без Docker, без root, без PostgreSQL/Redis/Node/Python.
- Mirohost eVPS — дешевше за Cloud, але сторінка продукту не гарантує root + Docker; ризиковано.
- Hetzner — дешевший і в ЄС-юрисдикції, але замовник свідомо обрав українського провайдера.

---

## ADR-012: UUID v4 у схемі, v7 — окремою міграцією після Postgres 18

**Статус:** Accepted (2026-05-16)

**Контекст:** `docs/05_DATA_MODEL.md` §1 декларує `uuid v7` як id-тип для всіх таблиць (sortable + unique, краще для btree-індексів на `(user_id, created_at)`). Реалізація з drizzle 0.36 / Postgres 16-alpine: нативного `gen_uuid_v7()` нема до Postgres 18; pg-uuidv7 extension не входить у офіційний образ і вимагає окремої збірки.

**Рішення:** Phase 0.3 використовує `gen_random_uuid()` (uuid v4) як default для всіх PK. Перехід на v7 — окрема міграція коли (а) Mirohost дасть Postgres 18, або (б) додамо `uuid-ossp`/`pg-uuidv7` extension у image. Зміна default не ламає existing рядки — старі v4-id залишаться валідні uuid-и.

**Наслідки:**

- ✅ Phase 0.3 не блокується відсутністю v7 generator.
- ✅ Зміна на v7 — це лише `ALTER TABLE … ALTER COLUMN id SET DEFAULT uuid_v7()`, без backfill.
- ⚠️ Втрачаємо timestamp-sortability id-шників (нерелевантно для MVP — індекси на `created_at` і так є).
- ❌ ER-діаграма у doc/05 говорить «uuid v7» — формально невідповідність; виправимо після переходу.

**Альтернативи:**

- pg-uuidv7 extension зараз: окрема збірка image, ризик блокування на Mirohost.
- JS-generator uuid v7 у застосунку (через `uuid` npm): додаткова залежність, не використовує DB-default → треба ставити id вручну при insert у кожному місці.
- Чекати Postgres 18 у LTS: фіксує MVP на 2026Q4, неприпустимо.

---

## ADR-013: Browser-side preview через three.js Shape, OpenCascade.js відкладено

**Статус:** Accepted (2026-05-17)

**Контекст:** ADR-002 і roadmap Phase 2.6 закладали OpenCascade.js на frontend для preview-mesh. Реальне впровадження зіткнулось з:

- Bundle ~20 MB WASM (важко для FCP, потребує async loader + UI fallback).
- API OpenCascade.js (beta) — TopoDS_Shape → mesh потребує okt-bridge коду + buffer-marshalling.
- MVP-шаблони (L-bracket Phase 2; Z, кутник, полиця, перфо-панель Phase 2.10) геометрично прості — extrude 2D-профілю достатньо.
- Phase 1 уже дає точну геометрію через server-side CadQuery (workers/cad) — це авторитетне джерело для DXF/STEP. Browser preview — для UX feedback, не для виробничих файлів.

**Рішення:** Phase 2.6 — використовуємо `three.js Shape + ExtrudeGeometry` для browser preview (`packages/ui/src/3d-viewport/`). Шару параметрів додаємо `useDebouncedValue(100мс)` для уникнення re-build mesh на кожен keystroke (CLAUDE.md §9 поріг). OpenCascade.js — відкладено до фази, коли реально знадобиться:

- Boolean-операції (вирізи з користувацькими отворами поза template-grid).
- Імпорт STEP/STL для custom-моделей.
- Точна validation колізій у браузері (зараз — CadQuery server-side через export-черги).

**Наслідки:**

- ✅ Phase 2 закривається без heavy WASM. FCP лишається <1.5c (CLAUDE.md §9).
- ✅ `@flatcraft/cad-engine` peerDep `opencascade.js` залишається опційним — bridge-файл додамо коли підемо у post-MVP.
- ✅ Pure `buildLBracketShapeCommands` (packages/ui) тестується без WebGL/WASM.
- ⚠️ AGENTS.md і docs/03 (ADR-002) згадують OpenCascade.js як архітектурну частину — апдейтнуто посиланням на цей ADR.
- ❌ Якщо знадобиться precise validation у браузері до Phase 4 — повертаємось і вкладаємось в OpenCascade.js bridge. Імовірність: низька (server-side флоу через CadQuery уже покриває).

**Альтернативи:**

- Опускати OpenCascade.js повністю — ризик, якщо коли-небудь захочемо STEP-imports. Відкидаємо: peerDep лишаємо.
- Build OpenCascade.js bridge у Phase 2.6 одразу — overengineering без use-case.
- Replicad / Manifold — інші open-source CAD-libs; той же розмір/складність WASM. Не виграш.

---

## ADR-014: Caddy + Cloudflare Origin Certificate замість Let's Encrypt

**Статус:** Accepted (2026-05-22)

**Контекст:** Phase 5A потребує reverse-proxy + TLS термінацію на staging.hart.crimea.ua перед api/web контейнерами. Cloudflare уже стоїть як proxy (DNS + WAF + DDoS, ADR-011), отже handshake клієнт↔CF робить сам CF. Залишається TLS на segment CF↔origin (Mirohost server).

Варіанти TLS на origin:

1. **Let's Encrypt через ACME** — традиційний путь. Caddy має `auto_https` з вбудованим ACME клієнтом. Потребує: (а) port 80 відкритим world-wide (HTTP-01) АБО (б) DNS-01 challenge через DNS provider API plugin. У нас port 80 закритий від усього крім CF IP-ranges (UFW), тож HTTP-01 не пройде. DNS-01 — додавати CF DNS plugin у Caddy build (custom image або xcaddy). Renew кожні 60 днів + автоматизація.

2. **Cloudflare Origin Certificate** — CF випускає cert на 15 років, підписаний CF Origin CA. CF приймає його при `Full (strict)` mode (на edge-↔origin segment). НЕ valid'ний для прямого підключення з браузера (бо browser не довіряє CF Origin CA), що влаштовує — пряме підключення в обхід CF ми навмисно блокуємо UFW'ом.

**Рішення:** Cloudflare Origin Certificate + Caddy з `auto_https off`. Cert + key монтуються у `/etc/caddy/cf-origin/` (Ansible flatcraft role з vault). Caddy має 2 директиви `tls /path/to/cert.pem /path/to/key.pem` (одна для `staging.hart.crimea.ua`, одна для `api-staging.hart.crimea.ua`).

**Наслідки:**

- ✅ Жодних ACME плагінів, build-time complexity, DNS-API tokens у production.
- ✅ Cert живе 15 років — renew-логіка не існує. У worst case ротація — одна команда (ADR-014 не міняється).
- ✅ Port 80 НЕ потрібен від world; UFW allow тільки 80/443 від CF IPs.
- ✅ Caddyfile тривіальний (40 рядків з security headers), без auto_https complexity.
- ⚠ Залежимо від Cloudflare (lock-in на TLS termination). Якщо CF колись зникне → треба швидко перейти на LE з DNS-01. Mitigation: cert chain зберігається у vault'і; перехід — додати ACME-блок у Caddyfile + `auto_https on`.
- ⚠ Direct connection до origin IP (в обхід CF) видасть CF Origin Cert, який браузер не довіряє — користувачі побачать "Not trusted" попередження. Це фіча, не баг: ми навмисно ховаємо origin IP (DNS proxied + UFW from CF only).
- ❌ Якщо випадково розкриєш origin IP — публічно про це сигналізує (browser warning ≈ "ваш сайт відкрито в обхід CF"). У staging — це швидко помітно, у production — ніч страшна.

**Альтернативи:**

- Let's Encrypt HTTP-01 — потребує port 80 worldwide → губимо UFW-захист origin'у. Відкидаємо.
- Let's Encrypt DNS-01 з CF API plugin — custom Caddy build з xcaddy АБО окремий cert-bot контейнер. Складніше, ще один token у vault, renew logic. Прийнятно, але overengineering для одного staging.
- nginx + certbot — як попереднє, ще й окремий сервіс. Caddy одним конфігом вирішує те саме.
- HAProxy + manual cert — досвід вимагає більше; для одного origin'у не виправдано.

---

## ADR-015: Drizzle міграції + seed у entrypoint api-контейнера

**Статус:** Accepted (2026-05-28)

**Контекст:** Prod-стек (`docker-compose.prod.yml`) піднімав api з порожньою БД — deploy-флоу (Ansible `--tags deploy`) ніколи не застосовував міграції чи seed, тож `GET /templates` падав `500 relation "templates" does not exist`. Треба детерміновано довести БД до актуальної схеми + довідкових даних при кожному деплої, без ручних кроків на сервері. Обмеження: prod api-образ — slim standalone (`pnpm deploy --prod`), без `drizzle-kit`/`tsx`; `@flatcraft/db` лінкується симлінком у `.pnpm`.

**Рішення:** `api-entrypoint.sh` запускає `node node_modules/@flatcraft/db/dist/init-prod.js` (явний виклик `runMigrations()` + `runSeed()`) перед `exec node dist/server.js`. Два супутні фікси: (1) `@flatcraft/db` build копіює `src/migrations/*.sql` у `dist` (tsc їх не бере); (2) `init-prod.ts` викликає експортовані функції напряму, бо `isMain`-перевірка (`import.meta.url === file://${argv[1]}`) під симлінком `pnpm deploy` мовчки = false.

**Наслідки:**

- ✅ Self-healing: будь-який deploy (CI чи ручний) сам приводить БД у потрібний стан; нуль ручних кроків.
- ✅ Seed ідемпотентний (`onConflictDoNothing` / `onConflictDoUpdate`) — безпечно на кожен boot; помилка migrate/seed → `set -e` → контейнер падає (healthcheck не пройде) = fail loud, а не напівпорожня БД.
- ⚠ Seed біжить на кожен рестарт api — для статичних довідників (матеріали/шаблони) ок; якщо колись seed стане важким, винести у окремий one-shot job (`service_completed_successfully`).
- ⚠ При кількох репліках api майбутній distributed-сценарій потребує advisory-lock на міграції (зараз 1 репліка — не проблема).

**Альтернативи:**

- Окремий one-shot `migrate`-сервіс у compose (`depends_on: service_completed_successfully`) — чистіше розділення, але більше чіпає compose; обрали entrypoint за мінімальну зміну і відповідність наміру в `migrate.ts`.
- Ручний `psql < .sql` + `seed.js` на сервері — не відтворювано, поза git-флоу. Відкинуто.

---

## ADR-016: Visual design system — warm industrial, single light theme, mobile-first

**Статус:** Accepted (2026-05-30)

**Контекст:** Phase 2 закрила 5 шаблонів end-to-end (`templates` + `studio`), але UI лишався на дефолтних Tailwind-класах (`bg-zinc-950 text-zinc-100`, `bg-emerald-700`) без власних токенів, шрифтів і брендингу. Перед Phase 3 (Auth & Limits) і подальшою адаптацією екранів потрібна **єдина дизайн-мова**: палітра, типографіка, motion, breakpoint-стратегія. Цільова аудиторія — DIY-люди у майстерні/гаражі, які часто заходять з телефону → mobile-first не «бонус», а інваріант (це переписує R-02 у `docs/04_RISKS.md`).

**Рішення:**

1. **Палітра** — **warm industrial**, OKLCH-токени у `apps/web/src/app/globals.css`:
   - bg: off-white з теплим відтінком (`oklch(0.985 0.005 80)`) — «креслярський папір», не чисто-білий.
   - fg: warm-charcoal (`oklch(0.22 0.015 50)`) — теплий, не чорний.
   - primary: ember/амбра (`oklch(0.66 0.17 50)`) — асоціація з розпеченим металом.
   - Окремо: surface-sunken/muted, accent (стримане синьо-сіре для secondary CTA), feedback (success/warning/danger/info × DEFAULT/foreground/surface), border/ring, UA-flag і ЗСУ-button (як hex, бо точність державних кольорів важлива).
2. **Тема — тільки світла.** Без `.dark`, без перемикача. Цільовий контекст — майстерня зі змішаним освітленням, де light-on-bg працює стабільніше.
3. **Типографіка** — Inter (sans + display через `tracking-tight`) + JetBrains Mono (code). Self-hosted через `next/font/google`, subset latin+cyrillic — без runtime-CDN, без CLS.
4. **Mobile-first** — у `tailwind.config.ts` додано `xs: 360px` як baseline, дефолтні утиліти = small viewport, breakpoints `sm/md/lg/xl` розширюють. Tap target `--tap-target-min: 44px` (WCAG 2.5.5 Enhanced) застосовано до всіх інтерактивів через `<Button>` primitive.
5. **Бренд** — wordmark `<Logo>` («hart» semibold + «.crimea.ua» 60% opacity, без іконки). 2px `<UkraineStripe>` над футером. `<Button variant="zsu">` лише для donate-CTA у `<Footer>`.
6. **OKLCH у Tailwind 3.4** — формат токенів `L C H` (без обгортки) + helper `oklch(var(--token) / <alpha-value>)` у config. Перцептуально-рівномірний колір-простір дає **однаковий візуальний відскок** на hover для будь-якого відтінку.
7. **/styleguide** — внутрішня сторінка (`apps/web/src/app/(dev)/styleguide/`), доступна лише з `NEXT_PUBLIC_ENV=dev` (інакше `notFound()`). 12 секцій + контраст-таблиця з обчисленим `contrastRatio()` для кожного токена. На production-build стає 404.
8. **prefers-reduced-motion** — глобальний `@media` reset у `globals.css` знімає декоративні анімації; це default, не opt-in.

**Тригери перегляду:**

- Замовний бренд-логотип / повний візуальний ребрендинг.
- Аналітика з реальних користувачів показує, що desktop важливіший за mobile (тоді переоцінюємо breakpoints і density).
- Скарги на читання у темній обстановці (тоді відкриваємо dark mode як другу тему).

**Наслідки:**

- ✅ Єдиний фундамент для Phase 2.12+ (адаптація реальних екранів) і Phase 3 (Auth pages).
- ✅ Контраст і tap-target перевіряються інваріантно у Playwright — регресії помічаються одразу.
- ✅ `@flatcraft/ui` отримав `primitives/` (Button + Dialog re-export) і `components/` (Logo, UkraineStripe, Footer) — підготовка до Phase 2.15.
- ✅ ADR-016 + `docs/10_DESIGN_SYSTEM.md` — повний документ, новий контриб'ютор підіймається за 30 хв.
- ⚠ Існуючі екрани (`/`, `/templates`, `/templates/[slug]`) **тимчасово візуально неконсистентні** — досі використовують `zinc-950 emerald-700`. Свідомий PR-scope; адаптація — Phase 2.12+ окремими PR'ами.
- ⚠ OKLCH рендериться у всіх сучасних браузерах (Safari 15.4+, Chrome 111+, Firefox 113+). У старіших — fallback до системних кольорів (зрозуміла деградація, не критична).
- ❌ Жодного dark mode до тригера перегляду.

**Альтернативи:**

- **shadcn/ui дефолтні токени** — холодний сіро-синій zinc, не warm. Не передає industrial-характер.
- **Dark mode як default** — частина DIY-аудиторії працює у яскравій майстерні; light-on-bg універсальніший.
- **HSL замість OKLCH** — повсюди підтримується, але hover-shifts стають нерівномірними між відтінками (червоний темнішає сильніше, ніж жовтий при тому ж `−10% L`). OKLCH дає стабільнішу візуальну метрику.
- **CSS-in-JS (Stitches, Vanilla Extract)** — overkill для статичної токен-системи; додає bundle і build-step.
- **Окремий Storybook** — ще один тулчейн і CI-job; `/styleguide` всередині app робить те саме без витрат.

---

## ADR-017: Group metadata у Zod через `.describe("group:G|label:L")`

**Статус:** Accepted (2026-05-30)

**Контекст:** Phase 2.12 потребує згрупованих секцій у редакторі (Полиця A, Полиця B, Гиб, Отвори тощо) замість плоского grid'а. AutoForm (Phase 2.4) — generic, інтроспектує `ZodObject.shape` у плоский список `FieldDescriptor`. Треба домен-знання (яке поле в яку секцію) донести з пакета `@flatcraft/types` (де живуть схеми) до пакета `@flatcraft/ui` (де живе AutoForm), **не вводячи новий канал** і не дублюючи map на стороні UI.

Розглянуті механізми:

1. Окремий map у кожному `XEditor.tsx` (`groups: { legA_mm: "Полиця A", ... }`) — дублювання, легко розсинхронізувати з полями схеми.
2. Розширити Zod-схему власною обгорткою (`groupedNumber(20, 500, "Полиця A")`) — нова DSL, ламає сумісність з generic `safeParse`.
3. `.describe(text)` — нативний Zod API, зберігає метадані у `_def.description` і не впливає на валідацію. Парсимо як `key:value|key:value` (простий і недо-розширюваний формат).

**Рішення:** `.describe("group:<Назва секції>|label:<Лейбл>")` на полях. `schema-inspector` парсить description через pure-helper `parseDescription` і кладе у `FieldDescriptor.group` / `.label`. AutoForm рендерить групи як `<fieldset><legend>...</legend>`, незгруповані поля потрапляють у дефолтну секцію «Загальне» внизу. Як fallback (для legacy / зовнішніх схем) залишаємо два props на AutoForm: `groups?: Record<name, string>` і `labels?: Record<name, string>`.

**Тригер перегляду:** якщо групувань стане >3 рівнів вкладеності або потрібні умовні групи (наприклад, «приховати секцію X, якщо Y=0») — переходимо на JSON-schema annotations через `superRefine` або власну окрему `FieldRegistry` поза Zod. Phase 2.12 цього не потребує.

**Наслідки:**

- ✅ Метадані живуть **поряд з валідацією** — змінив `legA_mm` → одразу видно і обмеження, і групу/лейбл.
- ✅ `parseDescription` — pure helper з 3 unit-тестами; інтегрується у `introspectSchema` без зміни сигнатури `AutoFormProps`.
- ✅ Зворотна сумісність: схеми без `.describe()` рендеряться як раніше (поля → «Загальне»).
- ⚠ Формат key:value — це наш стрінговий «протокол». Якщо забути крапку чи лапку — поле тихо опиниться у «Загальне». Перевірка — тест на parseDescription + e2e на наявність очікуваних legends.
- ⚠ `_def.description` офіційно публічне API Zod 3.x; у Zod 4.x signature може помінятись — мігруємо разом з апгрейдом.
- ❌ i18n: один опис = одна мова (українська). Для en-локалі — або другий describe-namespace, або вертатись до зовнішнього map (Phase post-MVP).

**Альтернативи:**

- `JSON-schema annotations`: важче, generic, але вимагає side-table maintenance.
- Окремий `meta` ZodObject поряд із Schema: дублювання списку полів.
- `superRefine` + symbol-keyed metadata: тонко, але невидимо у devtools і не серіалізується у zod-to-openapi (важливо post-MVP).

---

## ADR-018: `material_code` доставляється до API, але обрізається перед cad-worker'ом

**Статус:** ~~Accepted (2026-05-30)~~ — **Superseded by ADR-043 (2026-10-15)**

**Контекст:** Phase 2.12 додає селектор матеріалу до студії — користувач обирає матеріал перед експортом, і це значення має потрапити у потенційний `drafts`-store, історію експортів, ліміти за матеріалами тощо (Phase 3+). Поточний flow Phase 2.7–2.10: `web → POST /exports → cad-worker /export → DXF/PDF`, БЕЗ persistence draft'а. Python `ExportRequest` має `ConfigDict(extra="forbid")` — будь-яке нове поле = 400.

Два сторони контракту:

1. **Web ↔ API:** має бути повний payload з `material_code` — щоб API міг логувати, а пізніше зберігати у `model_drafts`/`usage_quota` (Phase 3+).
2. **API ↔ cad-worker:** cad-worker малює геометрію, матеріал НЕ впливає на DXF (k-фактор та layer-структуру міняє тільки товщина; матеріал відображається лише у PDF header — Phase 2.9, але це поле не передається у поточному імплементі). Тож material_code тут лишній шум.

**Рішення:**

1. `ExportRequestSchema` (`packages/types/src/domain/export.ts`): додати **обов'язкове** `material_code: z.string().min(1)` до всіх 5 варіантів discriminatedUnion.
2. `apps/api/src/routes/exports.ts:runJob`: destructure-нути `{ material_code: _materialCode, ...cadBody }` і форвардити cad-worker'у тільки `cadBody`. Pino-лог фіксує `material_code` (без PII-конфлікту — це довідник).
3. Python cad-worker і його Pydantic `ExportRequest` лишаються незмінними (`extra="forbid"` зберігається).

**Тригер перегляду:** коли з'явиться `drafts`-persistence (Phase 3+ — POST /v1/drafts створює запис, експорт стартує з draft_id) — material_code природньо переїде у `model_drafts`-таблицю, а ExportRequest до cad-worker'а може отримати materials.density для розрахунку маси у PDF (Phase 2.9 BOM). Тоді ADR-018 superseded.

**Наслідки:**

- ✅ Один цикл деплою: web-форма вже шле material_code; як тільки drafts з'являться, бекенд починає його зберігати без зміни клієнта.
- ✅ Python untouched — нульовий ризик регресій у CAD-pipeline.
- ✅ E2E може робити assert на тіло POST /exports (не лише на UI state).
- ⚠ Поле здається «магічно зникаючим» між web і cad-worker. Документую коментарем у `runJob` і у `exports.ts`.
- ⚠ Pino-лог пише `material_code` — не PII, але треба переконатись, що не у redact-list (за дефолтом не пише).
- ❌ Невелика дисимметрія API/CAD-схем. Поки що економічно виправдано: уникаємо роботи у Python без use-case.

**Альтернативи:**

- **A. Pydantic `extra="allow"` або явне `material_code: str = ""`** — змушує мене лізти у workers/cad без причини; цей пакет — окремий пайплайн (uv/mypy/pytest), додатковий обхід CI.
- **C. Не додавати у ExportRequest, а тримати лише у studio state** — e2e тоді перевіряє лише UI state, не request body; цінність тесту падає, а коли почнемо drafts — все одно треба буде розширити схему.

---

## ADR-019: Server-side validation як інваріант export-pipeline

**Контекст:** Hotfix 2.10.e. Клієнтська валідація (`cad-engine validateBend` у браузері) — це **лише UX**: підсвічення невалідних полів у редакторі. Вона тривіально обходиться (вимкнений JS, прямий `curl` до API, майбутній BullMQ-producer). До фіксу серверний шлях експорту НЕ викликав жодного matrix-валідатора: Fastify `POST /exports` перевіряв тільки Zod-shape і форвардив у cad-worker; Python перевіряв радіус проти глобального набору, не проти thickness-матриці. Результат — R-12: Z-bracket t=5/R=2.5 експортувався попри заборону матриці.

**Рішення:** Валідація гиба проти `bend-machine-esi.yaml` стає **обов'язковим серверним інваріантом на двох рівнях**:

1. **Fastify gate** (`apps/api/src/lib/validate-export.ts`, `validateExportBends`) — викликає той самий cad-engine `validateBend` ПЕРЕД створенням job / forward у воркер. Помилки → `422` RFC 9457 з `errors[].code` (`RADIUS_NOT_ALLOWED` тощо). Жоден артефакт не створюється, quota не витрачається.
2. **Python parity** (`workers/cad/flatcraft_cad/validate/bend.py`) — читає той самий YAML і відмовляє на старті `/export`-handler ДО будь-якої CAD-операції. Остання лінія оборони (defense-in-depth), якщо API-gate обійдено.

Паритет TS+Python гарантується property-based тестами (fast-check + hypothesis, 1000 ітерацій, спільний oracle, один YAML).

**Тригер перегляду:** коли експорт стане BullMQ-distributed (Phase 5+) — основна валідація має жити **в API** (fail-fast перед чергою), а не лише у воркері, інакше invalid-jobs їдять quota і ресурси worker'а. Python-валідатор лишається як safety-net.

**Наслідки:**

- ✅ Інваріант безпеки відновлено: неможливі деталі не можна експортувати через будь-який серверний шлях.
- ✅ `apps/api` тепер залежить від `@flatcraft/cad-engine` (workspace) — спільне джерело істини TS-валідації.
- ✅ Помилки у форматі RFC 9457 (`docs/06 §0`) — клієнт може показати конкретне поле/код.
- ⚠ Подвійна валідація (API + worker) — навмисна (defense-in-depth), не дублювання-помилка.
- ⚠ ~~Python воркер не має `material_code` (ADR-018 strip) — material-group перевірка лишається в API-gate; воркер валідує матеріало-незалежні radius/thickness/angle.~~ З ADR-043 (2026-10-15) воркер отримує обов'язковий `material_code` і перевіряє й матеріало-залежні межі.

**Альтернативи:**

- **Тільки клієнт** — статус-кво, що й спричинив P0-баг. Відхилено.
- **Тільки worker** — воркер не має контексту quota і стартує важку CAD-операцію перш ніж відмовити; бажано fail-fast в API. Worker лишається додатковою лінією, не єдиною.

---

## ADR-020: Soft-launch без auth/donations (Phase 3+4 → v1.1 conditional)

**Статус:** Accepted (2026-06-04)

**Контекст:** Phase 3 (Auth) і Phase 4 (Donations) — це ~3 тижні роботи на автентифікацію (Auth.js, JWT, OAuth, quota) і монетизацію (donation-claims, unlock-flow). Product-market fit ще не валідовано: жоден реальний користувач не пройшов повний цикл. Будувати персоналізацію й anti-abuse-інфраструктуру перед першим зовнішнім фідбеком — це інвестиція наосліп.

**Рішення:** Пропускаємо Phase 3 і Phase 4 у MVP-релізі. Замість них — **Phase X.1 (1–2 дні)**, що готує продукт до публічного soft-launch'у без auth:

1. **IP-based rate-limit** на `POST /exports` — 30/год/IP + burst-ban (50). Захист від abuse, толерантний до NAT. Плагін `global: false` (точково, лише browser-direct маршрути): глобальний per-IP ліміт несумісний із SSR (web робить server-side fetch до API з однієї IP контейнера → throttl'ив би усіх). Глобальний flood-захист — на Cloudflare WAF.
2. **PDF watermark «BETA»** — footer кожної сторінки, знижує репутаційний ризик ранніх геометричних помилок.
3. **Post-export ЗСУ-CTA** — ненав'язливе нагадування про підтримку ЗСУ у success-стані експорту (без блокування).
4. **Справжня `/about`** — оголошення моделі: BETA, безкоштовно для всіх, донати на ЗСУ — почесна система.

Модель: «безкоштовно для всіх, донати на ЗСУ — почесна система, без блокування експорту».

**Наслідки:**

- ✅ Швидший public launch (днів замість тижнів).
- ✅ Сильніший меседж «безкоштовно для всіх» — без paywall, без реєстрації.
- ✗ Нема персоналізації (нема «моїх чернеток»; drafts поки не зберігаються).
- ✗ Нема quota → потенційний abuse. Mitigation: IP rate-limit (цей ADR) + Cloudflare WAF (country block + CF rate-limit як другий рубіж, керується у dashboard).
- ⚠ Endpoints `/v1/auth/*`, `/v1/account/*`, `/v1/donations/*`, `/v1/admin/*` і таблиці `users`/`oauth_accounts`/`sessions`/`donation_claims`/`usage_quota` лишаються у `docs/06_API_CONTRACT.md` / `docs/05_DATA_MODEL.md` як `v1.1+ planned` — не реалізовані, але спроєктовані.

**Тригери перегляду (активують Phase 3/4 з v1.1):**

- **>5 ботів/тиждень** на Cloudflare WAF Analytics → Phase 3 (auth для quota).
- **Discord/email-фідбек «хочу зберегти свій draft»** від >3 unique users → Phase 3.
- **>$50/міс** приходить на ЗСУ через банку → Phase 4 (auto-acknowledge donate-flow).

**Альтернативи:** повна Phase 3+4 одразу — відхилено як overinvestment перед PMF.

---

## ADR-021: Drawing polish — auto-layout corner picker + єдина конвенція осей + UA-одиниці BOM

**Статус:** Accepted (2026-06-05)

**Контекст:** Аудит креслень виявив 5 залишкових пунктів (Phase 2.9.b): номери гибів лише у callout збоку (не на лінії), у header лише габарит розгортки (не готового виробу), BOM у грамах без площі фарбування, ризик накладок розмірних блоків на геометрію, відсутні Ø-виноски на отворах. Рендерер (ReportLab/ezdxf, ADR-013) — фіксований двоколонковий layout, переписувати який поза межами фази.

**Рішення:** Інкрементальні правки `_draw_*` функцій + 3 нові pure-модулі під `export/layout/` і `export/dimensions.py`, кожен покритий юніт-тестами окремо від рендерингу (детермінізм, CLAUDE.md §2.4):

1. **Bend badges** (`layout/bend_badges.py`): коло з номером гибу посеред лінії розгортки (PDF) + midpoint `#N` TEXT на BEND_TEXT (DXF) — на додачу до повного callout.
2. **Finished dimensions** (`dimensions.py`): габарит ЗІГНУТОЇ деталі у header. **Єдина консистентна конвенція осей** для всіх 5 шаблонів: X×Y = силует профілю, Z = довжина лінії гибу (`width`); перфо-панель плоска → Z = товщина. Свідомо відходимо від змішаних осей у початковому ТЗ (там L-bracket мав `z=thickness`, що ігнорує реальний extrude-розмір `width`) — консистентність важливіша й коректніша.
3. **BOM UA-одиниці**: маса г→кг, новий рядок «Площа фарбування (м²)» (2× заготовки). Лейбли вже були українські (DejaVuSans підтримує кирилицю) — переклад не потрібен. 5 дубльованих inline-блоків винесено у pure `bom_text_lines`.
4. **Auto-layout corner picker** (`layout/corner_picker.py`): pure `pick_annotation_corner` обирає кут аркуша з найбільшим вільним прямокутником під блок анотації (BR-fallback). Вживається контейнерно: BOM позиціонується під фактичним низом таблиці гибів (слідує за нею при 2 гибах). Повний 4-кутовий relocation — для майбутнього multi-page layout.
5. **Hole Ø-dims** (`layout/hole_dims.py`): `should_dim_individual_holes(count, cap=10)` — dim на кожен отвір (≤cap) або один зразковий + «×N отворів» (перфо). PDF — виноска+«Ø8»; DXF — `add_diameter_dim` на новому шарі DIM_HOLES.

**Наслідки:**

- ✅ Креслення ближче до ISO 7200: однозначні гиби, повний BOM, габарит готового виробу, Ø-callouts.
- ✅ Локалізація UA для оператора лазерного різання.
- ✅ Детермінізм збережено; perf далеко в межах бюджету (PDF ~48мс, перфо-117-отворів ~95мс проти 5с; R-021 не потрібен).
- ⚠ Габарит готового виробу — орієнтир (зовнішні довжини полиць, нехтуємо поправкою на товщину/радіус ≤ thickness). Документовано у docstring `dimensions.py`.
- ⚠ Corner picker реалізований повноцінно (12 тестів), але двоколонковий layout не дає вільних кутів аркуша → contained-вживання (BOM під таблицею). Повна цінність розкриється з multi-page.

**Альтернативи:** (а) Номер гибу лише у callout — відхилено, оператор дивиться на лінію. (б) DIMENSION на кожен з сотень отворів перфо — відхилено (роздуває DXF, нечитабельно) → cap 10. (в) pdftotext для тест-асертів — недоступний у env → pypdf (екстрактує кирилицю/×/Ø).

---

## ADR-022: Клієнтська валідація матриці гибу через bake'ed snapshot

**Статус:** Accepted (2026-06-08)

**Контекст:** На staging виявлено баг (Hotfix 2.9.c): corner_angle з t=5мм/R=2.5мм показував у студії зелений банер «Параметри валідні», хоч матриця для t=5 дозволяє лише R∈{4.0, 5.0}. Причина — накопичений розрив: Zod-схема шаблону перевіряє лише `bend_radius_mm ∈ глобальний enum {1, 2.5, 4, 5}`, не звіряючись із залежністю (матеріал, товщина) → (допустимі радіуси). Сервер цю матричну перевірку робить (ADR-019, `validateExportBends` через cad-engine), клієнт — ні. Додатково: при долітанні 422 з сервера `createExport` ігнорував тіло і кидав generic «API 422: експорт не вдався», ховаючи дружній `detail`.

ADR-019 (серверна валідація як інваріант) лишається в силі — клієнтська перевірка її **доповнює**, не замінює. Проблема суто інженерна: матриця живе у `bend-machine-esi.yaml`, який читається через `node:fs`; браузер до нього доступу не має, а дублювати матрицю руками — порушення single-source.

**Рішення:**

1. **Bake YAML→TS на prebuild.** `tools/scripts/bake-bend-matrix.ts` читає `bend-machine-esi.yaml`, валідує тією ж `loadSpec` Zod-схемою і запікає типізований `packages/cad-engine/src/generated/baked-spec.ts` (`export const bakedSpec: BendMachineSpec`). Запускається у `prebuild` cad-engine; файл також комічений (тести зелені без build-кроку). YAML лишається ЄДИНИМ джерелом — `bakedSpec` завжди похідний.
2. **Browser-safe split cad-engine.** `node:fs`-loader (`loadSpecFromFile`) винесено у `spec-node.ts` (subpath `@flatcraft/cad-engine/node`); головний entry лишається без `node:*` (тест-скан графа гарантує). Інакше Next тягне `node:fs` у клієнтський бандл.
3. **Одна реалізація матричної валідації.** `validateExportBends`/`bendInputFor`/Problem-маппінг перенесено з `apps/api` у `@flatcraft/cad-engine` (`validators/export-gate.ts`, приймає spec параметром). Сервер і браузер ділять ОДНУ функцію; api re-експортує. Web кличе її через `bakedSpec` (`apps/web/src/lib/bend-matrix.ts`).
4. **UI gate.** 4 редактори (l/z/corner/wall) рахують `matrixIssues` (useMemo) і показують червоний банер із матричним повідомленням замість зеленого; студії блокують кнопку (`disabled={!isValid || matrixIssues.length > 0}`). `createExport` парсить RFC 9457 (`detail` → `errors[].message` → generic).

**Наслідки:**

- ✅ Невалідна (матеріал, товщина, радіус) ловиться у студії ДО запиту — конкретне повідомлення, кнопка disabled.
- ✅ Single source of truth збережено: один YAML, baked snapshot, одна функція валідації на клієнт+сервер.
- ✅ cad-engine тепер безпечно імпортується у браузер (subpath `/node` ізолює `node:fs`).
- ⚠ `bakedSpec` — snapshot на момент build. Свіжість гарантують `prebuild` + turbo `^build` перед typecheck/test/build у CI. Зміна YAML без rebuild → застарілий клієнтський snapshot (сервер усе одно перевіряє актуальний YAML — fail-safe).
- ⚠ Радіус — спільне поле шаблону (`bend_radius_mm`), не per-bend; сценарій «невалідний саме 2-й гиб» непредставний у моделі.

**Альтернативи:** (а) Дублювати матрицю у клієнтський код руками — відхилено (порушує single-source, дрейф). (б) Тримати валідацію лише на сервері — відхилено: погана UX (помилка лише після кліку), хоч безпеково достатньо. (в) Запікати у `dist/*.json` і імпортувати JSON — відхилено на користь типізованого `.ts` (повний type-check, без resolveJsonModule/copy-фрагільності). (г) Окремий легкий валідатор лише радіуса на клієнті — відхилено, перевикористання `validateExportBends` точніше і без дрейфу.

---

## ADR-023: Discord як infrastructure-as-code — декларативний TS-config + idempotent reconcile

**Статус:** Accepted (2026-06-11)

**Контекст:** Soft-launch (ADR-020) потребує публічного каналу зворотного зв'язку. Обрано Discord community-сервер (структуровані forum-канали з тегами bug/feature, gated-категорії за інтересами). Сервер, налаштований кліками у UI, недокументований і дрейфує: ніхто не пам'ятає, чому канал має такий permission-overwrite, а відновити структуру після помилки нічим. Прецедент декларативної інфри у репо вже є — `infra/ansible/` для Mirohost (ADR-011). Обмеження Discord API: створення application/bot/сервера, Community-фіча (ToS-wizard), Onboarding і Welcome Screen НЕ автоматизуються — лишаються ручними.

**Рішення:** Standalone workspace `infra/discord/` (`@flatcraft/discord-tools`: discord.js v14, zod, vitest; без нових root-залежностей). Config — єдине джерело істини у `config/*.ts` (12 ролей 3-axis таксономії authority/selfid/interest, 7 категорій, 19 каналів з permission-overwrites), валідується Zod при імпорті + крос-файлова перевірка цілісності. Три idempotent-скрипти: `snapshot` (read-only pull → `docs/discord-config/`), `diff` (dry-run для PR-review), `apply` (reconcile). Архітектурні інваріанти:

1. **`apply` ніколи не видаляє.** Orphan'и (є у Discord, нема у config) лише попереджаються — рішення за людиною.
2. **`apply` тільки вручну з машини** (`pnpm discord:apply`). У CI — лише read-only snapshot (weekly cron + dispatch), який авто-комітить doc при drift'і.
3. **Pure-ядро без discord.js-моків:** diff/permissions/markdown/apply-оркестратор працюють над plain-об'єктами і портами; discord.js — тонкий адаптер у `scripts/`. Позиції порівнюються як відносний порядок (Discord переприсвоює абсолютні числа), tie-групи не порівнюються; overwrites — declared-subset semantics (category-sync не drift).
4. **Snapshot-рендер без timestamp:** однаковий стан → байт-у-байт однаковий файл, weekly Action комітить лише реальний drift.

**Наслідки:**

- ✅ Структура сервера version-controlled: зміни через PR з рев'ю diff'ом, manual-drift видно у weekly snapshot-комітах.
- ✅ Відновлюваність: порожній сервер → `apply` → повна структура за ~30 операцій.
- ✗ Ручні кроки лишаються (`MANUAL_SETUP.md`): app/bot/OAuth, Community-wizard, Onboarding (`docs/discord-config/ONBOARDING.md`), Welcome Screen.
- ⚠ Forum-теги обмежені 20 символами (Discord API) — префікс `tpl:` замість `template:` з ТЗ.
- ⚠ Bot-токен — лише `.env` (gitignored) + GH Secrets; Server Members Intent не вмикається (скриптам досить `Guilds`).

**Альтернативи:** (а) Налаштувати руками + Server Template як backup — відхилено: template не version-controlled, не показує drift. (б) Готові тули (discord-server-as-code, Terraform discord-провайдери) — відхилено: незрілі/закинуті, своя тонка обгортка над discord.js простіша за аудит чужої. (в) `apply` у CI після merge — відхилено: write-доступ до live-спільноти з CI небезпечний, обсяг змін малий, ручний запуск дешевий.

---

## ADR-024: Production-grade DXF — рівно 2 шари + color-coded cut paths

**Статус:** Accepted (2026-06-15)

**Контекст:** Перегляд експортованого DXF у AutoCAD 2026 виявив **P0-баг**. DXF мав 6+ шарів: зовнішній контур на `LASER_CUT`, але отвори — на окремому `INNER_CUTS`, плюс `BEND_TEXT` (callout-и + `#N` badge), `DIM`/`DIM_HOLES` (розміри, які тягнули за собою авто-генерований `Defpoints` і DIMENSION-блоки). CAM-софт виробництв (Lantek/SigmaNest/ESI) інтерпретує шар «LASER_CUT» як «усе, що ріже лазер». Отвори на `INNER_CUTS` він **пропускав** → деталь виходила без отворів → вторсировина. Текст і розміри у DXF — CAM-noise: оператор їх не використовує, а CAM може спіткнутись об TEXT/DIMENSION entities.

**Рішення:** DXF несе **рівно 2 виробничі шари**, усі cut-paths — на одному:

- **`LASER_CUT`** (ACI color 7, ByLayer): ВСІ контури різання. Зовнішній периметр — `LWPOLYLINE` без власного кольору (успадковує 7 від шару). Внутрішні вирізи (отвори) — `CIRCLE` на тому ж шарі, але з **explicit ByEntity color 5 (blue)**, щоб CAM/людина візуально відрізняли inner від outer.
- **`BEND_LINES`** (ACI color 3 green, linetype `DASHED`): лінії гибу (info, не ріжуться).

Жодних `TEXT`/`DIMENSION` entities. Напрям гибу (UP/DOWN), номери гибів, Ø-виноски, розміри — лишаються **тільки у PDF** (для людини). Службові шари `0` і `Defpoints` створює сам ezdxf і їх видалити не можна (DXF-інваріант) — вони лишаються **порожніми**; тести рахують лише custom-шари.

**Наслідки:**

- ✅ CAM ріже всю геометрію (периметр + отвори) з єдиного шару — P0 усунено.
- ✅ Чистий файл без CAM-noise; менший розмір (немає DIMENSION-блоків).
- ✅ `DASHED` linetype додається з фіксованим pattern → байт-у-байт детермінізм збережено (snapshot-тести зелені).
- ✅ Регресія покрита: 5 structural-snapshot (по шаблону) + integration reopen + інваріант «2 шари» на всіх шаблонах.
- ⚠ Інформація про напрям гибу більше не дублюється у DXF — оператор бере її з супровідного PDF (обидва файли йдуть разом в експорті).
- ⚠ `0`/`Defpoints` лишаються у файлі (ezdxf), але порожні — формально шарів у таблиці більше двох; «2 шари» стосується виробничих.

**Альтернативи:**

- ESI/Lantek-style розділення `CUT_OUTER`/`CUT_INNER` (два окремі cut-шари) — відхилено: складніше для дрібного виробництва, наш color-by-entity на одному шарі читається будь-яким CAM як «усе ріже».
- DIN 6770 color-only (без шарів, лише кольори) — відхилено: шари `LASER_CUT`/`BEND_LINES` — стандарт-де-факто у LibreCAD/FreeCAD-флоу наших користувачів.
- Лишити Ø-розміри у DXF як «зручність» — відхилено: це і був головний CAM-noise; розміри належать PDF.

---

## ADR-025: Ізометрія у PDF через OCC hidden-line-removal (вектор, детермінований)

**Статус:** Accepted (2026-06-16)

**Контекст:** PDF-креслення мало лише 2D-розгортку — виробнику важко з першого погляду
впізнати кінцеву зігнуту форму. Потрібен довідковий 3D-вигляд (ізометрія) у правій
колонці під таблицею гибів. Раніше це відкладали на «post-MVP» (docstring `export/pdf.py`),
бо WebGL→PNG render — окремий pipeline і ризик для байт-у-байт детермінізму (CLAUDE.md §2.4).

**Рішення:** Малюємо **векторний інженерний каркас** (wireframe): видимі ребра суцільні,
приховані — пунктирні, з отворами. Замість ручної 3D→2D проєкції (крихко для гибів +
отворів) використовуємо вбудований OpenCascade hidden-line-removal (`HLRBRep_Algo`), яким
cadquery уже володіє (`occ_impl/exporters/svg.py:getSVG`). Worker будує 3D-solid через
`build_*(params)` для кожного шаблону (раніше відкидав — `_ = build_*`); проганяємо його
через HLR → `VCompound`/`OutLineVCompound` (visible) + `HCompound`/`OutLineHCompound`
(hidden) → дискретизуємо у 2D-полілайни (`export/isometric.py`) → малюємо у ReportLab.

`build_*` навмисно не вирізає отвори у 3D (preview = чистий extrude; отвори живуть у
DXF/розгортці). Тож для ізометрії згортаємо `unfolded.holes` (єдине джерело істини) назад
на 3D-грані й вирізаємо циліндри одним boolean-викликом (`export/isometry_solid.py`,
пер-шаблонний мапінг для corner_angle/wall_shelf/perforated_panel).

**Наслідки:**

- (+) Коректна обробка згинів і отворів «з коробки» (HLR — геометричний движок), без
  ручної тригонометрії.
- (+) Лишається байт-у-байт детермінованим: HLR детермінований для фіксованого
  input + версії OCP, дискретизація з фіксованим tolerance; геометрія — чиста функція
  params. Підтверджено тестом `test_однаковий_вхід_однакові_байти`.
- (+) Pure-vector → жодних растрових залежностей, малий розмір PDF.
- (−) Boolean-cut отворів + HLR додають ~0.1–0.5с на експорт (у межах бюджету 5с).
- (−) Пер-шаблонний fold-мапінг отворів — крихкий до змін осей у `build_*` (Y-знак
  corner_angle уже спіймали); прикрито unit-тестом «отвори додають полілайни».
- Додано scoped mypy-override `OCP.*` (без py.typed) — лише для `export/isometric.py`.

**Альтернативи:**

- WebGL/three.js → PNG render — відхилено: окремий headless-pipeline, важкий, ризик
  недетермінізму (anti-aliasing/драйвер), великий PDF.
- Ручна ізометрична проєкція box-моделей — відхилено: hidden-line removal для невипуклих
  згорнутих форм + отворів = власний HLR-движок, саме те, чого уникаємо.
- Затінений тілесний прізм (faces fill) — відхилено користувачем на користь каркасу з
  пунктирними прихованими ребрами (інженерна конвенція, видно всі грані й отвори).

---

## ADR-026: R3F render-gate + ErrorBoundary як defense-in-depth проти крашу на invalid params

**Статус:** Accepted (2026-06-16)

**Контекст:** P0-баг на staging — у студії гибового шаблону (corner_angle/l_bracket/
z_bracket/wall_shelf) введення замалого значення плеча (напр. «1» при товщина+радіус
= 4.5 мм) валило весь застосунок: controlled input → миттєве оновлення params →
`useMemo` у Scene кличе `build*ShapeCommands` (`packages/ui/src/3d-viewport/geometry.ts`)
→ assertion `throw` → **uncaught у React-дереві** → WebGL Context Lost → white-screen
«Application error». Perforated_panel (без гибу) — імунний.

**Рішення:** Три шари захисту:

1. **Render-gate (основний):** новий чистий валідатор `validateProfile`
   (`packages/cad-engine/src/validators/profile.ts`) — єдине джерело істини, що
   **дзеркалить assertion'и `geometry.ts`** для всіх 4 шаблонів. Кожен viewport-wrapper
   (`apps/web/src/components/*-viewport.tsx`) кличе його на (debounced) params і при
   issues рендерить `InvalidParametersFallback` замість `<Canvas>` — throw не виникає.
2. **R3FErrorBoundary (backstop):** класовий error-boundary (`packages/ui`) обгортає
   сцену й ловить будь-який неочікуваний uncaught throw усередині R3F → дружній
   fallback «3D-прев'ю тимчасово недоступне» + retry.
3. **Form-gate + server parity:** студії/редактори показують банер + блокують експорт
   (immediate params); Fastify-gate (`validateExportProfile`) і Python-worker
   (`validate/profile.py`) валідують незалежно → 422 RFC 9457 (ADR-019 defense-in-depth).

`validateProfile` повний паритет з `geometry.ts` (узгоджено): strictness точно як в
assertion'ах — legs `leg >= t+r` (inclusive), z/wall flanges + offset + shelf строго
`> threshold`. Прикрито property-тестами (fast-check TS 300 + hypothesis Python 300,
спільний oracle).

**Наслідки:**

- (+) App не крашить через invalid params: render-gate не дає throw; boundary ловить
  решту. Ясне UA-повідомлення замість white-screen.
- (+) Один валідатор → клієнт (render-gate + банер) і сервер (Fastify + worker) ділять
  логіку; не дублюється.
- (−) Пер-шаблонний паритет із `geometry.ts` треба синхронізувати при зміні геометрії
  білдерів (прикрито property-тестами + інваріантом CLAUDE.md §7).
- (−) viewport валідує debounced-params, банер — immediate → короткий лаг між банером
  і fallback'ом (прийнятно; debounce Phase 2.6 не чіпаємо).
- ui-vitest отримав `jsx:automatic` + `.test.tsx` include (boundary-тест без DOM/нових
  deps); web-stub доповнено `R3FErrorBoundary` (passthrough) + Scene-плейсхолдерами.

**Альтернативи:**

- Лише ErrorBoundary без render-gate — відхилено: boundary показав би загальний
  «недоступне» без конкретної поради; render-gate дає точне «Збільшіть плече A до 4.5 мм».
- Кешувати last-valid geometry (показувати попередню сцену при invalid) — відкладено
  (L3, окремий PR): більший scope, не потрібен для усунення крашу.
- Прибрати assertion'и з `geometry.ts` (не кидати) — відхилено: throw там — корисний
  інваріант для unit-тестів білдерів; гасимо його gate'ом, а не послабленням контракту.

---

## ADR-027: Products як preset базового шаблону

**Статус:** Accepted (2026-06-22)

**Примітка (housekeeping 2026-07-17):** текст відновлено ДОСЛІВНО з коміту `90f1639` (гілка `docs/phase-3-architecture`, PR #28). Уточнення щодо причини відсутності на main: PR #28 **ніколи не мержився** (досі `OPEN`, останній рух 2026-06-22) — це не випадок «втрачено при merge», а «ADR ніколи не потрапляв на main через власний PR». Сама реалізація Phase 3.0 (Products Catalog) усе одно відбулась — через окрему серію merged PR (#32, #37-#44, 2026-06-23), що зробило #28-#31 стейл-дублікатами (деталі: `docs/promts/inputs/housekeeping-audit.md` п.2).

**Контекст.** До Phase 3.0 каталог `/templates` показує 5 параметричних деталей
(`l_bracket`/`z_bracket`/`corner_angle`/`wall_shelf`/`perforated_panel`) — інженерна
аудиторія: повна Zod-схема, всі поля редаговані. Бізнес-мета розширення — UX-shift
від CAD-інструменту до сервісу для DIY/малого бізнесу. Додаємо нову сутність «виріб»
(`product`) як **preset базового шаблону з обмеженим набором редагованих полів**:
користувач конфігурує лише relevant параметри (наприклад, ширину панелі), решта
зафіксовані виробником продукту (форма отвору, товщина, матеріал).

Перші два вироби Phase 3.0:

1. **Декоративна перфо-панель** — на основі нового шаблону `perforated_panel_square`
   (рішення 6: новий шаблон, не extension), preset з фіксованим shape=square.
2. **Кастомна настінна полиця** (`wall-shelf-custom`) — на основі нового шаблону
   `enclosed_shelf` (4-сегментний box з опційними перфо-боковинами і ребром
   жорсткості), preset з фіксованою товщиною/радіусом/перфо-параметрами.

Це рішення фіксує **архітектурний контракт products-layer** перед стартом 8-PR
імплементації — щоб подальші sub-PR'и виконувалися детерміновано і не вертали
питання, що вже обговорені.

**Рішення.** Сім архітектурних виборів нижче — прийняті як єдиний пакет, бо
взаємозалежні (зокрема 1+2 та 5+6+7). Кожний з власними ALT/CHOICE/RATIONALE/
CONSEQUENCES; trade-off аналіз із трьох осей (розгортання / масштабування /
підтримка) проведений окремо у дискусійному циклі — тут лишається стиснутий sumар.

### Рішення 1. `products` як окрема drizzle-таблиця vs дискримінатор `type` у `templates`

**Альтернативи.** A) розширити `templates` колонкою `type: 'part' | 'product'` +
nullable product-only поля. B) окрема таблиця `products` зі слабкою прив'язкою до
templates через slug (без FK).

**Вибір.** **B** — окрема таблиця.

**Обґрунтування.**

- Семантичні відмінності: parts мають повну Zod-схему та auto-generated PNG; products
  — фото/render готового виробу та fixed_parameters/visible_fields. Один рядок
  templates із nullable колонками обох категорій (~50% NULL-density) лишався б
  напівпорожнім для кожної категорії.
- Ризик зростання templates до 50+ полів: кожна нова product-фіча у варіанті A
  додає `ALTER TABLE templates` і впливає на існуючі 5 part-рядків. У B — parts
  стабільні.
- Композиція у Phase 3.1 (composite products) — третя категорія, що потребує ще
  одного дискримінатора у A → cartesian-bloat. У B — `products.components jsonb`
  додається ізольовано.
- Без FK constraint навмисно: templates можуть жити лише у seed/Python-коді
  (slug як ідентифікатор у worker'і), FK вимагав би гарантованого DB-присутності.

**Наслідки.**

- (+) NULL-density 0% в обох таблицях; кожна Drizzle-модель чисто типізована.
- (+) Existing `GET /v1/templates` API лишається стабільним; products додаються як
  новий endpoint без зміни legacy-контракту.
- (+) Окремий index `products_published_idx` чистий; query plan простий.
- (−) Дві CRUD-функції замість однієї; перевірка цілісності `base_template_slug`
  делегована Zod-validator'у seed'а (a не FK).
- (−) JOIN `products → templates` неможливий на SQL-рівні — resolved в API через
  два запити; для двох продуктів irrelevant, при 50+ — `IN`-batch query.

### Рішення 2. URL routing — `/products/[slug]` vs `/templates/[slug]` для виробів

**Альтернативи.** A) все під `/templates/[slug]`, тип розрізняється у API response
(дискримінатор). B) окремий route `/products/[slug]`; каталог-URL лишається
`/templates` (umbrella з `?tab=products|parts`).

**Вибір.** **B** — окремий `/products/[slug]`.

**Обґрунтування.**

- SEO семантика: Google розрізняє `/templates/*` (інженерні «креслення») від
  `/products/*` (готові вироби) у Search Console — різні запити та різні rich
  results (schema.org/Product vs CreativeWork). Один URL-pattern для обох — втрачає
  цю диференціацію.
- Shareability: «Дивись який вирід я зробив: hart.crimea.ua/products/...» —
  одразу зрозуміло, що це готовий товар. URL читабельний.
- API consistency: дзеркало Рішення 1 — `GET /v1/templates/:slug` і `GET /v1/products/:slug`
  мають чисті response shapes; жодного дискримінатор-narrow на клієнті.
- Bug isolation: 404 з `/products/foo` одразу вказує на product-каталог; під одним
  URL-pattern діагностика складніша.

**Наслідки.**

- (+) Caталог `/templates` лишається umbrella-page; toggle `?tab=` — shallow routing
  без перезавантаження.
- (+) Sitemap.xml розділяє два логічні набори; CDN TTL можна налаштувати окремо.
- (+) Existing 9 e2e на `/templates/[slug]` лишаються зеленими (additive change).
- (−) +1 новий Next.js route + +1 API endpoint (~200 LOC).
- (−) `<TemplateStudio>` обертається обидвома page-компонентами (`templates/[slug]`
  і `products/[slug]`) — shared layer через Рішення 3.

### Рішення 3. Studio component — shared з `mode` prop vs два окремі studio

**Альтернативи.** A) для кожного шаблону створити другу копію студії з product-
логікою (`<PerforatedPanelProductStudio>` тощо). B) `mode: 'part' | 'product'`
prop у існуючих 5 студіях + `visibleFields`/`fixedParameters`/`productMeta` props.

**Вибір.** **B** — shared з `mode` prop.

**Обґрунтування.**

- Економія коду: AutoForm уже інтроспектує Zod-схему, додавання filter'у через
  `visible_fields` (рішення 4) — +5 LOC; копіювання повної студії — ~300 LOC × 3
  нових файлів дубляжу.
- UX consistency by design: один компонент = одна ментальна модель; розсинхрон
  між part-studio і product-studio (типова проблема варіанту A) неможливий.
- TypeScript discriminated union props (`{mode: 'part', ...} | {mode: 'product',
productMeta, visibleFields, fixedParameters}`) — narrow змушує передати правильні
  props; неможливо випадково передати product у part-flow.
- Bug fix у shared логіці (валідація, export-button) — в одному файлі автоматично
  відображається в обох режимах.

**Наслідки.**

- (+) 5 студій лишаються по одному файлу на шаблон; +~80 LOC mode-логіки на студію.
- (+) Існуючі 5 \*-editor компонентів не торкаються (новий prop опційний).
- (+) Composite products (Phase 3.1) додається як `mode: 'composite'` — той самий
  компонент, ще одна гілка narrow'у.
- (−) Більша когнітивна складність компонента — кожен contributor пам'ятає, який
  код виконується в якому режимі. Mitigation: TS-наратив + `assertNever(mode)`
  у default case.
- (−) Ризик випадкового coupling: поле для product-mode може ненавмисно
  використатися у part-mode. Покривається unit-тестами на mode='part' regression.

### Рішення 4. AutoForm розширення — `visible_fields` prop vs preprocess schema

**Альтернативи.** A) preprocess: `derivedSchema = baseSchema.pick(visibleFieldsMap)`
перед передачею у AutoForm. B) `visible_fields?: string[]` prop у AutoForm,
схема не торкається, filter застосовується після інтроспекції.

**Вибір.** **B** — prop-based.

**Обґрунтування.**

- Pure data transformation: AutoForm отримує оригінальну схему + список фільтра;
  не мутує Zod-структуру, легше дебажити.
- Cross-field валідатори (`.refine()`, наприклад wall_shelf `front_lip` 0 або ≥5)
  не ламаються — Zod-схема цілісна, refine коректно референсує всі поля. У варіанті
  A `pick()` може видалити поля, на які `refine` посилається → runtime-fail.
- Legacy AutoForm (без prop) працює без змін — `visible_fields=undefined` → весь
  schema (зворотна сумісність 5 part-editor'ів).
- Conditional visibility (`useMemo(() => computeVisibleFields(state), [state])`) —
  природний React pattern; динамічна preprocess Zod-схема потребує `useMemo` +
  deep cloning, гірше масштабується.

**Наслідки.**

- (+) Зміна `@flatcraft/ui/parameter-form/`: +1 опційний prop, +1 рядок фільтру.
- (+) Default values, group metadata (ADR-017), `.refine()` лишаються нетронутими.
- (−) Studio робить explicit merge `submittedValues + fixed_parameters → POST` — це
  не унікально до B, але треба пам'ятати, що сервер чекає повний об'єкт.
- (−) `visible_fields: string[]` не type-safe (можна передати неіснуюче ім'я).
  MVP: runtime warning + Zod-валідатор на seed cross-перевіряє поля проти
  `template.parameters_schema`. Type-safe upgrade (`keyof TShape`) — окремий PR.

### Рішення 5. `enclosed_shelf` — новий базовий шаблон vs extension `wall_shelf`

**Альтернативи.** A) розширити `wall_shelf` опційними полями `left_side_mm`/
`right_side_mm`/`top_rib_mm` + cross-field валідатори. B) окремий шаблон
`enclosed_shelf` зі своєю schemа/builder/scene/studio.

**Вибір.** **B** — новий шаблон.

**Обґрунтування.**

- Геометрична різниця принципова: `wall_shelf` — U-channel (3 сегменти, 1-2 гиби);
  `enclosed_shelf` — 4-5-сегментний box (back+bottom+2 sides+optional rib, 4-5 гибів).
  Спільність pipeline ~30% (тільки generic export-layer reuse), не 95%.
- Cross-field складність експоненційна: wall_shelf уже має `front_lip` 0 або ≥5;
  додавання `sides`/`rib` створило б 8-dimension cartesian (mode × front_lip × sides
  × rib). Test coverage непідйомний.
- Snapshot regeneration ризик: будь-яка зміна `wall_shelf` default body перегенерує
  DXF/PDF snapshot fixtures (CLAUDE.md §2.4 інваріант). Новий шаблон — нульовий
  ризик для existing wall_shelf.
- `buildWallShelfShapeCommands` (geometry.ts, 13 unit) — pure builder для 1-2 inner
  bends. Перетворення на 2-режимну функцію (U vs box) ламає всі assertion'и
  одночасно.

**Наслідки.**

- (+) Парадигма CLAUDE.md §4 моноpепо («окремий шаблон = окремий файл по кожному
  шару») лишається консистентною.
- (+) `validateProfile` (ADR-026) для enclosed_shelf — окремий case у одному
  switch'і; wall_shelf branch не торкається.
- (+) Snapshot байт-стабільність wall_shelf гарантована.
- (−) Дубляж pipeline (~500 LOC: Pydantic + Zod + builder + unfold + scene + studio
  - editor). Mitigation: generic exporters (`_export_flat_dxf`, `_draw_unfold_generic`)
    з Phase 2.10.a уже покривають export-layer reuse.
- (−) ExportRequest discriminatedUnion +1 варіант → 6 templates загалом; pattern
  встановлений Phase 2.10 — без сюрпризів.

### Рішення 6. perforated_panel square holes — extension `hole_shape` vs новий шаблон

**Альтернативи.** A) extension через `hole_shape: 'circle' | 'square'` (default
`'circle'`) у `perforated_panel` — backward-compat, ~30 LOC. B) окремий шаблон
`perforated_panel_square` зі своєю pipeline.

**Вибір.** **B** — новий шаблон ⚠ (контр до master prompt'у, який припускав A).

**Обґрунтування (попри більший LOC).**

- Regression isolation: existing `perforated_panel` snapshot fixtures (Phase 2.10.d)
  лишаються байт-у-байт стабільними нульовою зміною коду. У варіанті A є ризик
  Pydantic serialization `hole_shape` defaults впливає на JSON-payload hash → PDF
  text «Ø8» vs «8×8» при default migration.
- CAM-перевірка окремо per template: LWPOLYLINE 4-vertex entity (square) vs CIRCLE
  entity (circle) — Lantek/SigmaNest можуть обробляти по-різному (Risk 6 у PR).
  Один файл per template дозволяє isolated CAM-pilot перевірку на справжньому
  виробництві перед merge.
- Lineage у каталозі: `perforated_panel` і `perforated_panel_square` як два окремі
  base templates — користувач (інженер, не product-консумер) розрізняє у списку
  шаблонів. Products маскують це деталь implementation: декоративна перфо-панель
  — продукт, користувач не бачить slug.
- ADR consistency з Рішенням 5: «принципова різниця → новий шаблон» застосовується
  тут до DXF entity type як критичної відмінності для CAM-софту.

**Свідомо приймаємо trade-off проти DRY-principle:**

- A коштувала б ~30 LOC vs ~400 LOC у B (95% дубляжу через generic exporters).
- A забезпечила б instant 3-rd shape extension (hex/slot/oval) через enum.
- B при 5+ shape варіантах призведе до template-bloat у каталозі (5 шаблонів-перфо).
  Mitigation: тригер re-think у Phase 3.5+ (див. «Trigger перегляду» нижче).

**Наслідки.**

- (+) Нульова regression для `perforated_panel`; existing 5 part-shelf тестів і
  Phase 2.10.d snapshots green без змін.
- (+) Окремий CAM-pilot перевірочний крок для square — isolated.
- (+) discriminatedUnion +1 варіант → 7 templates з enclosed_shelf.
- (−) ~400 LOC дубляжу (Zod + Pydantic + builder + scene + studio + editor + tests).
- (−) Якщо post-launch evidence покаже, що 3-й/4-й shape потрібен, доведеться
  re-architect на extension (А) — болісніше за raw-rebuild.
- (−) `industry_names`, `bend-machine-esi.yaml`, validation matrix — те ж саме
  reuse, нульова специфіка нового шаблону.

### Рішення 7. Composite products (наприклад, мангал з 4 перфо + 2 кутника) — у scope Phase 3.0 чи відкладено

**Альтернативи.** A) повна підтримка composite у Phase 3.0: BOM-агрегація, ZIP-export,
multi-DXF, assembly preview. B) відкладено до Phase 3.1: Phase 3.0 — single-base
products only. C) hybrid — infrastructure готова (BOM stub + ZIP utility + Studio
mode='composite'), але без real composite products у seed.

**Вибір.** **B** — відкладено до Phase 3.1.

**Обґрунтування.**

- Перші два вироби Phase 3.0 — single-base-template products. Composite потребує
  окремої архітектурної роботи (BOM aggregation, ZIP packaging, assembly instructions
  PDF, cross-component validation, R3F assembly positioning) — не блокує MVP.
- Avoid over-engineering для unproven use case: ми не знаємо, чи композити справді
  потрібні користувачам, перш ніж soft-launch. Build infrastructure for known use
  cases (2 single products); composite додається коли є evidence попиту.
- Variant C (hybrid: infrastructure без implementation) розглядався — відхилений,
  бо ~400 LOC dead-code до Phase 3.1, API-shape lock-in без real-flow validation,
  і testing gap (unit-only без integration). Migration cost у Phase 3.1 від pure
  B → composite = ~1 тиждень refactoring (non-breaking: discriminator додається
  до ProductSchema, existing single products NULL для composite-полів) — прийнятна
  ціна за збереження YAGNI у Phase 3.0.

**Trigger переходу на Phase 3.1 (composite).** Активуємо, якщо:

- Discord/email фідбек: >5 unique users просять «вирід з кількох частин одним
  експортом».
- Аналітика: >20% користувачів роблять 2+ експорти на одному session (proxy для
  assembly use case).
- Виробничий пілот: замовники просять «kit з мангала: 4 панелі + 2 кутника».
- Кількість single products перевищить 10 (assembly use case стає прогнозованим).

**Наслідки.**

- (+) Phase 3.0 фокусується на доставці 2 products за 3.5 тижні (target 2026-07-16).
- (+) API ABI Phase 3.0 lock на single shape; composite додається через discriminator
  у Phase 3.1 (non-breaking).
- (+) Test surface і documentation у межах одного PR-набору (8 PR'ів за планом).
- (−) Якщо post-launch фідбек одразу requestує composite → +2-3 тижні чекати
  Phase 3.1. Manageable: workaround через окремі експорти + manual assembly,
  фідбек channel існує.
- (−) Phase 3.1 не отримує заздалегідь спроектованої архітектури — деякі рішення
  (S3 file structure для multi-artifact, R2 paths) робляться coordinated з real
  composite use case. Замість «pre-design правильно з першого разу» — «evidence-
  driven design з невеликим refactoring cost».

### Загальні наслідки рішень 1-7

Зміни, які чекають у sub-PR'ах Phase 3.0 (PR 2-9, див. Roadmap):

- **Data model (PR 2):** нова таблиця `products` (8 колонок), Zod-схеми
  `ProductSummary`/`ProductDetail`, pure helpers `resolveProductParams` і
  `filterSchemaByVisibleFields`. Drizzle migration `0001_*.sql`. Seed-структура
  `seed-products.ts`.
- **API (PR 2):** endpoints `GET /v1/products` і `GET /v1/products/:slug`;
  розширення `POST /v1/exports` приймати або `template_slug+parameters`, або
  `product_slug+userInput` (server резолвить fixed_parameters перед forward у
  cad-worker).
- **UI (PR 3-4, 6, 8):** новий `<SegmentedControl>` primitive; `templates/page.tsx`
  додає toggle Вироби|Деталі (default Вироби, бо це primary use case soft-launch);
  shared `<TemplateStudio mode>` обертає 5 існуючих студій; `/products/[slug]`
  route рендерить product з resolved params.
- **Templates (PR 5, 7):** новий шаблон `perforated_panel_square` (повна piipeline,
  Рішення 6); новий шаблон `enclosed_shelf` (4-5-сегментний box, опційні
  перфо-боковини і ребро жорсткості, Рішення 5).
- **Тести:** pytest 249 → ~290-310; cad-engine TS 63 → ~85; ui TS 70 → ~95;
  web TS 47 → ~70; api TS 35 → ~50; e2e 92 → ~115. Existing — green throughout
  усіх PR (regression-guard інваріант).
- **Виробничий процес додавання 3-го виробу post-Phase-3.0:** тільки seed entry
  у `products` + render PNG (через extended `generate-product-previews.ts` з Phase
  2.16.b). Без коду — за умови, що base_template уже існує.

### Альтернативи, які активно відкинуті (поза 7 основними)

- **Окремий домен `products.hart.crimea.ua`.** Відхилено: дроблення SEO authority,
  додаткова DNS+CF Caddyfile конфігурація, +Origin Cert. Жодних практичних переваг
  для MVP.
- **`products` із FK на `templates.id`.** Відхилено: templates можуть бути визначені
  лише у seed/Python-коді (slug — primary identifier у worker'і). FK constraint
  вимагав би гарантованого DB-присутності templates → ламає поточну архітектуру.
- **Render-prop pattern для Studio** (`<Studio render={mode => ...}/>`). Відхилено:
  ускладнення без виграшу — лише інша форма того самого `if (mode)`.
- **Composite через окрему таблицю `bundles`** (третя entity besides templates і
  products). Відхилено: занадто рано вводити третю abstraction перш ніж evidence.
  Composite як extension products — natural ramp-up у Phase 3.1.
- **Generic `<ShapeBuilder>` з runtime config** (один Python builder, читає JSON-
  config «N сегментів, M гибів»). Відхилено: occurence-driven refactoring. Поки
  5-7 шаблонів — окремі builders простіші для junior'а. Потенційне Phase 6+
  архітектурне рішення при template-pool >20.

### Trigger перегляду ADR

- Рішення 6: якщо `perforated_panel_square` дубляж стане непідйомним при додаванні
  3-го shape (hex/slot/oval) — re-architect на extension (A) з міграційним PR'ом.
- Рішення 7: при спрацюванні composite-тригерів (вище) — створюємо ADR-028
  «Composite products як extension products».
- Рішення 3: якщо `mode='product'` логіка набухне >150 LOC у одній студії —
  розділення на дві студії стає виправданим (re-architect).

---

## ADR-028: Валідація перфорації (pitch > розмір отвору) як окремий gate

**Статус:** Accepted (2026-06-24)

**Контекст:** Каталожна декоративна перфо-панель (perforated_panel_square) мала
параметри □20 мм при `pitch_y=10` мм. Геометрично сусідні отвори по осі Y
перетинаються (місток `pitch − hole = −10` мм) і зливаються у вертикальні прорізи —
DXF несе 11 злитих слотів, тоді як BOM/підпис рахує «88 окремих отворів □20». Жодного
gate'у на це не було: Zod перевіряє лише діапазони полів (pitch 10–200, hole 3–30),
а перетин — це cross-field геометрія. Виявлено тест-кейсами математики наповненості
(`tests/templates/test_perforated_panel_fill_math.py`).

**Рішення:** Окремий валідатор `validatePerforation` (cad-engine) — НЕ розширення
`validateProfile` (той — дзеркало `geometry.ts` про достатність плеча/полиці відносно
гибу; перфорація без гибів, інший концерн, і не має блокувати R3F render-gate, бо
плоский лист рендериться коректно). Правило: для додатного містка між отворами
`pitch > hole_size` по кожній осі (square → `hole_size_mm`, round → `hole_diameter_mm`);
`pitch ≤ hole_size` → `HOLES_OVERLAP` (торкання з нульовим містком теж invalid). Три
шари паритету (як ADR-019/026): клієнт (банер у редакторах + блок експорту в студії),
Fastify-gate (`validateExportPerforation` → 422 RFC 9457), Python-worker
(`validate/perforation.py` → 422). Property-парність з незалежним oracle (hypothesis 300).

**Наслідки:**

- (+) Неможливо згенерувати DXF зі злитих отворів, які BOM рахує як окремі.
- (+) Той самий валідатор на 3 рівнях; коди (`HOLES_OVERLAP`) узгоджені TS↔Python.
- (=) Seed-дефолт декоративної панелі (□8, pitch 25/25) валідний — лишається без змін.
  Перетин виникав лише при користувацькій конфігурації (□20/pitch_y=10 у скриншоті);
  саме її тепер ловить gate.
- Поки правило суто геометричне (`> 0` місток); мінімальний технологічний місток
  (ligament ≥ t або фікс. мм для лазера) — потенційний follow-up, коли буде spec-значення.

**Альтернативи:**

- Додати правило в `validateProfile` — відхилено: змішало б bend-profile і grid-концерни,
  і перетин блокував би R3F render-gate без потреби (плоский лист валідний для 3D).
- Лише Zod-`.refine` у схемі — відхилено: дублювалося б між web/api/worker і не дало б
  дружнього UA-повідомлення з підказкою; патерн проекту — спільний валідатор у cad-engine.

---

## ADR-029: Клієнтський перемикач форми отвору над двома шаблонами (без злиття)

**Статус:** Superseded by ADR-031 (2026-06-26)

**Контекст:** Користувач має обирати тип отвору перфо-панелі (круг/квадрат) у самому
конфігураторі. Форма живе у двох окремих шаблонах: `perforated_panel`
(`hole_diameter_mm`, DXF `CIRCLE`, PDF `Ø`) і `perforated_panel_square`
(`hole_size_mm`, DXF `LWPOLYLINE`, PDF `□`) — розділення з PR 5 (regression-ізоляція,
CAM). Початковий план Phase 3.0 передбачав єдине поле `hole_shape`, але реалізація
пішла на два шаблони.

**Рішення:** Варіант B — **не зливати** шаблони; додати **клієнтський перемикач**
(`SegmentedControl` «Круглі | Квадратні») у спільній студії. `holeShape` піднятий у
`PerforatedPanelStudio`, керує похідними `templateSlug`/`schema`/`renderViewport`;
`TemplateStudio` лишається змонтованим (params + матеріал зберігаються при свопі).
Стан params тримає **обидва ключі розміру синхронно** (`syncHoleKeys`); активна
Zod-схема читає свій, зайвий відкидається `ExportRequestSchema` (z.object) на API
перед форвардом у worker (`extra="forbid"`). **Нуль змін у backend / Pydantic / worker
/ DB / снапшотах** — байт-детермінізм і розділення шаблонів збережені. Хелпери —
`apps/web/src/lib/perforation-shape.ts`; редактори/студії злиті в один кожен.

**Наслідки:**

- (+) Picker у конфігураторі для шаблону й продукту; перемикання без втрати введеного.
- (+) ADR-027 «Рішення 6» (два шаблони) і ADR-024 (CAM DXF: CIRCLE vs LWPOLYLINE) не
  порушені — worker отримує чисті per-shape params.
- (−) Інваріант «обидва ключі синхронні» тримається клієнтом (`syncHoleKeys`); зайвий
  ключ покладається на strip `ExportRequestSchema` (зафіксовано тестом в `exports.test.ts`).
- Reversible: якщо колись зливати у `hole_shape`-шаблон — це окреме рішення (більший PR
  - reseed), цей перемикач не блокує.

**Альтернативи:**

- Злиття у один шаблон з `hole_shape` — відхилено зараз (DB-reseed, merge снапшотів, ADR-
  reversal); лишається можливим follow-up.
- Два окремі продукти (round+square) — відхилено: не дає picker'а в самому конфігураторі.

---

## ADR-030: Перфо-монтажна панель — ребриста (4 фланці + кутові отвори), не опційно

**Статус:** Accepted (2026-06-25) — розширено ADR-031 (форма отвору як параметр; круг теж ребристий)

**Контекст:** Користувач попросив доопрацювати виріб «перфорована панель» під реальну
монтажну панель (фото-референс): усі 4 сторони зміцнені ребрами жорсткості (фланцями
90°), у 4 кутах площини установочні отвори Ø5.5 для кріплення у шафу, вільні кути ребер
скруглені R5, на кресленні — кріпильні розміри (між отворами). Питання: новий шаблон чи
розширити існуючий, і чи ребра опційні.

**Рішення:** **Розширити `perforated_panel_square`** (квадратна перфорація — як на фото),
зробивши **ребра ОБОВ'ЯЗКОВИМИ** (не nullable-опція). Тобто квадратна перфо-панель тепер
ЗАВЖДИ ребриста монтажна панель — гнутий лоток. Круглий `perforated_panel` лишається
ПЛАСКИМ (поза скоупом).

Геометрія розгортки — **хрест/плюс** (як `enclosed_shelf`): центральна перфо-площина
`length×width` (= між лініями гибу) + 4 фланцеві «язики», кожен спан свого краю площини →
**кутова розрядка автоматична** (кути відкриті, фланці не накладаються при гибі, зазор
≈BA). Нове відносно `enclosed_shelf`: **R5-скруглення вільних кутів ребер** (DXF — bulge-
дуги), **4 установочні Ø5.5 на площині** (inset 12мм), **culling перфорації** у keep-out
навколо установочних отворів. `rib_corner_radius` (R5) та `corner_hole_inset` (12) — фікс.
константи воркера (не у Zod-формі); `rib_height` (15–50) і `bend_radius` (allowed set) — у
формі. Кріпильні розміри — у PDF (людино-розмір), у DXF їх немає (ADR-024).

**Наслідки:**

- (+) Один продукт у каталозі, прогресивна складність; UI-перемикач круг/квадрат лишається
  (тепер: «пласка кругла» ↔ «ребриста квадратна монтажна»).
- (+) Панель тепер валідується на гиб (радіус vs товщина, ADR-019) + `rib_height > t+r`
  (profile-gate, ADR-026) — паритет TS↔Python.
- (−) **Breaking-redefinition** `perforated_panel_square`: DXF/PDF output змінився; немає
  byte-снапшота саме для цього slug (структурний snapshot покриває лише 5 інших), тож реген
  не знадобився, але семантика виробу інша.
- (−) Перфорація біля кутів cull'иться (кутові точки решітки) → інваріант «повна решітка»
  ослаблено до «решітка cols×rows мінус ≤4 кутові точки».
- 3D-прев'ю показує лоток (4 ребра + кутові отвори); isometric у PDF немає (як
  `enclosed_shelf`).

**Альтернативи:**

- Новий окремий шаблон `perforated_panel_ribbed` — відхилено (користувач обрав «розширити
  існуючу»); було б чистіше за байт-стабільність, але дублювало б studio/schema/handler.
- Опційні ребра (nullable, як `enclosed_shelf.stiffening_rib`) — відхилено користувачем
  («ребра обов'язкові»): умовна логіка bend-таблиці/валідації/прев'ю у спільному коді.
- Установочні отвори на ребрах (а не на площині) — відхилено користувачем (на площині).

---

## ADR-031: Уніфікація перфо-панелі в ОДИН параметричний шаблон (форма отвору — параметр)

**Статус:** Accepted (2026-06-26) — supersedes ADR-029, розширює ADR-030

**Контекст:** ADR-029 збудував абстракцію «два шаблони, що різняться лише формою
отвору» (toggle круг/квадрат + shim `perforation-shape.ts`). ADR-030 зламав цю
симетрію: переробив **лише** `perforated_panel_square` на ребристий монтажний лоток,
лишивши `perforated_panel` плоским листом. Наслідки помітив користувач: (1) кругла
панель без ребер, квадратна — з ребрами (порушення DRY/SOLID: дубльовані param-класи,
build/unfold/dxf/pdf/validate, Zod-схеми, 3D-сцени, viewport-и); (2) висоту ребра не
можна змінити у формі продукту; (3) у 3D-прев'ю ребра вгору, хоча гиб `direction='down'`.
Усі три — симптоми зламаної симетрії.

**Рішення:** Злити обидва шаблони в **ОДИН** `perforated_panel` (ребристий монтажний
лоток), де форма перфо-отвору — звичайний параметр `hole_shape` (circle|square). Єдина
гілка, що лишається, — рендер отвору (circle → `CIRCLE`/cylinder, square → `LWPOLYLINE`/box).
Розмір отвору — єдиний ключ `hole_size_mm` (прибрано `hole_diameter_mm` і весь
`syncHoleKeys`). Ребра рендеряться **вниз** (−z/−Y, узгоджено з `direction='down'`).
`perforated_panel_square` видалено всюди (worker/types/cad-engine/ui/web/db); slug
`perforated_panel_square` прибирається з БД при seed (`RETIRED_TEMPLATE_SLUGS`). Продукт
«Декоративна перфо-панель» → base `perforated_panel`, `fixedParameters.hole_shape='square'`,
`userEditableFields += rib_height_mm` (радіус гибу лишається фіксованим дефолтом). Toggle
круг/квадрат лишається як UX, але тепер просто редагує параметр `hole_shape` (не свопає
slug/схему/viewport).

**Наслідки:** Прибрано дублювання по всьому стеку: один param-клас/build/unfold/dxf/pdf/
dimensions/validate/k_factor (worker), одна Zod-схема + одна гілка export-union (types),
один slug у validate/export-gate (cad-engine), одна 3D-сцена + один viewport (ui/web),
видалено shim `perforation-shape.ts`. Кругла й квадратна форми тепер ідентичні в усьому,
крім геометрії отвору — рівно як того хотів користувач. Висота ребра редагована у формі;
ребра у 3D — вниз. Мінус: зміна slug — разова seed-міграція (staging pre-launch, ризик
низький; стара перфо-панель була `isPublished=false`-base без публічного запуску).
Снапшоти DXF/PDF свідомо перегенеровано. Байт-детермінізм збережено.

**Альтернативи:**

- Залишити два шаблони + спільне ядро (shared-модуль) — менший ризик (без міграції slug),
  але лишає два param-класи й не прибирає toggle-shim; відхилено на користь чистого SOLID.
- Відкат ребер у квадратної (обидва плоскі) — суперечить ADR-030 («ребра обов'язкові»).
- Зробити ребра опційними (rib_height=0 → плоский) для обох — найгнучкіше, але два
  режими геометрії/валідації; відхилено (KISS).

---

## ADR-032: Observability & self-improvement loop

**Статус:** Accepted (2026-07-05)

**Контекст:** Перед публічним soft-launch платформа **сліпа** (діагноз
`docs/14_ARCHITECTURE_EVOLUTION.md §1.4`): pino-логи живуть у stdout контейнера і ніхто їх
не читає; Sentry (Phase 5.1) і продуктова аналітика (Phase 5.2) не зроблені; історія
експортів — in-memory `JobStore` (`apps/api/src/routes/exports.ts`), яка втрачається при
рестарті; ніде не рахується, який constraint найчастіше блокує користувача (R-10), ні чи
зійшлась деталь у металі (R-01). Після запуску ми не дізнаємось ні про краш R3F на телефоні
(R-02 acceptance неперевірюваний), ні де користувач страждає. Принцип, який фіксуємо: **кожен
експорт — це експеримент, результат якого платформа зобов'язана зібрати** (14 §4). Обмеження —
ресурси MS21 (2 vCPU / 4 GB, ADR-011), solo-maintenance (R-07) і GDPR-by-design
(CLAUDE.md §7-8, ADR-006).

**Рішення:** Побудувати observability трьома рівнями (технічна телеметрія → продуктова
аналітика → виробничий фідбек) на мінімальному стеку, що вписується в один сервер.
Специфікація — `docs/11_OBSERVABILITY.md`; послідовність PR — `docs/02_ROADMAP.md` §Phase 3.3.
Шість складових рішень, кожне з альтернативою / вибором / обґрунтуванням / наслідками:

**1. Сховище подій — Postgres-таблиця `events`, не зовнішній метрик-стек.**

- _Альтернатива:_ Prometheus + Grafana + OpenTelemetry-колектор, або «тільки pino stdout».
- _Вибір:_ append-only таблиця `events` у наявному Postgres
  (`id, ts, event_type, template_slug, process, params jsonb, error_code, duration_ms,
session_hash`).
- _Обґрунтування:_ MS21 не має ресурсу під окремий метрик-стек (анти-цілі 14 §5); solo-проєкт
  не має ким його обслуговувати (R-07 — складність головний ворог). Головне: `events` — це
  **продуктові дані**, не тільки метрики: `params jsonb` join'иться з `exports` і дає
  найцінніший датасет платформи (які параметри реально конфігурують, які constraint блокують).
  Метрик-стек цього не вміє, а SQL — вміє. Postgres уже в стеку → нуль нових залежностей, один
  бекап покриває і телеметрію.
- _Наслідки:_ (+) SQL-join `events`↔`exports`; дешево; бекап уже є. (−) не realtime-дашборд
  (прийнятно при ~100 експортів/день); потрібен retention-job; складне алертування замінює
  щотижневий digest.

**2. Трекінг помилок — Sentry SaaS free tier ×3, не self-hosted і не «тільки pino».**

- _Альтернатива:_ self-hosted GlitchTip (ще один контейнер → тиск на RAM MS21, R-11); «тільки
  pino» (нуль видимості клієнтських крашів).
- _Вибір:_ Sentry (SaaS free tier) у web + api + worker з обов'язковим `beforeSend`-фільтром PII.
- _Обґрунтування:_ це єдиний спосіб дізнатись про краш R3F на реальному телефоні (R-02
  acceptance зараз неперевірюваний — 14 §4.1); free tier покриває обсяг MVP; SaaS не їсть RAM
  сервера (R-11). `beforeSend` фільтрує email/IP — це вже інваріант CLAUDE.md §8 (R-04), паритет
  з pino-redact (`apps/api/src/logger.ts`).
- _Наслідки:_ (+) реальна видимість крашів на трьох сервісах; підтверджує R-02. (−) третя
  сторона-процесор → згадка у Privacy Policy (GDPR); DSN — тільки через env (`.env.example` з
  плейсхолдерами); sample-rate errors 100 % / traces 0 (ресурси MS21).

**3. Історія експортів — persist у таблицю `exports`, не in-memory.**

- _Альтернатива:_ лишити in-memory `JobStore` (втрата історії при рестарті — 14 §1.4);
  зберігати в Redis.
- _Вибір:_ persist у таблицю `exports` (уже описана в `docs/05_DATA_MODEL.md §2`) через
  drizzle-репозиторій з **тим самим інтерфейсом**, що й наявний `JobStore` (SSE-flow не
  змінюється). Retention артефактів у R2 — 90 днів від останнього скачування (data-model §7).
- _Обґрунтування:_ історія експортів = сировина для калібрування, статистики й аудиту; робить
  можливим R-12 mitigation 5 (аудит R2 на історичні invalid-експорти). p95 `export_duration` з
  `events.duration_ms` робить бюджети CLAUDE.md §9 вимірюваними, а не декларативними.
- _Наслідки:_ (+) довговічна, аудитована історія; drop-in заміна (інтерфейс-паритет). (−)
  потрібна міграція (PR 2, створює yurii вручну — CLAUDE.md §6); наявні e2e SSE мають лишитись
  зеленими.

**4. Продуктова аналітика — Umami self-hosted, не Plausible і не «нічого».**

_(Фінальне рішення yurii, 2026-07-05.)_

- _Альтернатива:_ **Plausible CE (self-hosted)** — потребує ClickHouse (~2 ГБ RAM) → не влазить у
  4 ГБ MS21 поряд зі стеком (web/api/worker/postgres/redis/minio); **Plausible Cloud** — щомісячні
  кошти + дані поза Україною (суперечить логіці ADR-011 «дані фізично в UA»); **«нічого»** —
  воронка невидима, R-10 лишається інтуїцією.
- _Вибір:_ **Umami self-hosted** на наявному MS21, окрема БД у **наявному** Postgres-контейнері
  (без нового datastore). Cookie-less, GDPR-friendly (ADR-006 → без cookie-banner).
- _Обґрунтування:_ Umami зберігає у Postgres, який уже є → **нуль додаткового RAM** на окремий
  datastore (на відміну від Plausible/ClickHouse); дані лишаються в Україні (ADR-011); cookie-less
  → GDPR без cookie-banner. Воронка `catalog → studio_opened → param_changed →
validation_error_shown → export_clicked → export_done`; ключова метрика —
  `validation_error_shown` з розбивкою по constraint (який ліміт найчастіше блокує → кандидат на
  ширшу параметризацію) — прямий вхід для R-10. Umami підключається `<script>`'ом — **нуль
  npm-залежностей**.
- _Наслідки:_ (+) видимість воронки без нового datastore, дані в UA. (−) ще один легкий
  Node-контейнер + окрема БД → деплой **окремим майбутнім PR** (`infra/compose` + `infra/ansible`,
  CLAUDE.md §6). web-vitals (FCP/TTI/mesh-update) — як custom events. **Тригер перегляду рішення:
  понад 500K подій/міс** (тоді зважити ClickHouse / винесений інстанс).

**5. Digest — щотижневий cron → Discord webhook, не email і не дашборд.**

- _Альтернатива:_ email (потрібен SMTP/Postmark — нова залежність); власний дашборд
  (build + auth + хостинг — overkill для solo).
- _Вибір:_ cron (неділя 18:00 Europe/Kyiv) → SQL по `events`/`exports`/`export_feedback` за
  7 днів → markdown → Discord webhook (`DIGEST_WEBHOOK_URL`).
- _Обґрунтування:_ найдешевше (один cron + webhook), інфра Discord уже існує (ADR-023). Це
  звичайний webhook-POST, **не** `pnpm discord:apply` (CLAUDE.md §6 не порушено). Markdown-digest
  — ідеальний вхід для дешевої LLM-моделі (14 §4.4, `docs/15` C3). Формат: top-5
  `validation_error` по constraint, failed exports, p95 `export_duration` vs бюджет §9,
  deviation-репорти (Phase 3.4+), Sentry-summary.
- _Наслідки:_ (+) нуль нової інфри; сирі дані → щотижневий список рішень. (−) не інтерактивний
  (прийнятно); залежить від `events`+`exports` (PR 2 першим). Правило процесу: **кожен пункт
  digest'а → або GitHub-issue, або явно «accepted noise»** — це і є механізм самовдосконалення.

**6. GDPR-межі — без PII у телеметрії.**

- _Альтернатива:_ логувати IP / стабільний session-id для багатшої аналітики (відхилено — GDPR,
  §8, R-04).
- _Вибір:_ `events` і `export_feedback` — **без email/IP**; `session_hash` = хеш із **добовим
  salt** (непереслідуваний між днями); retention 12 місяців; правило «параметри виробу —
  технічні дані, не PII».
- _Обґрунтування:_ GDPR-by-design (CLAUDE.md §7, R-04); мінімізація PII. Параметри — це
  геометрія, не персональні дані. Добовий salt не дає зшити сесії користувача між добами
  (агрегатний сигнал є, стеження немає). 12 міс — паритет з retention `audit_log`
  (data-model §7).
- _Наслідки:_ (+) аналітика без експозиції PII. (−) не можна відстежити користувача крос-день
  (свідомо — потрібен агрегат, не нагляд); згадка у Privacy Policy.

**Наслідки (загальні):**

- Замикається **self-improvement loop** (14 §4.4): `Sentry + events + export_feedback +
web-vitals → щотижневий digest → issue/hotfix + обов'язковий регресійний тест` (культура
  «інцидент → тест», Hotfix 2.10.e) → калібрування YAML. Рішення перестають прийматись наосліп.
- Бюджети CLAUDE.md §9 стають вимірюваними (p95 export з `events.duration_ms`).
- Ризики отримують інструментацію: R-02 (краш на mobile) стає перевірюваним, R-10 (шаблони не
  задовольняють потреби) — вимірюваним, R-12 (аудит R2) — можливим, R-01 (K-фактор) готується
  до замикання у Phase 3.4 (виробничий фідбек).
- Фаза розбита на PR-и (docs-gate → імплементація → progress-log), деталі — `docs/02_ROADMAP.md`
  §Phase 3.3. Нові top-level залежності (`@sentry/*`) вводяться у своїх PR з явним OK
  (CLAUDE.md §6). Umami — `<script>`, нуль npm-залежностей.

**Альтернативи (для фази загалом):** повний observability-стек (Prometheus + Grafana + Loki +
OTel + Kafka/event-sourcing + ML-пайплайн) — відхилено як анти-ціль (14 §5): на 2 vCPU / 4 GB і
10 users/day він коштує більше, ніж дає, і суперечить R-07. Sentry (free) + Postgres `events` +
Umami (self-hosted) + Discord webhook покривають 100 % потреб MVP і v1.x.

---

## ADR-033: Template Registry contract — єдиний реєстр шаблонів + conformance-suite

**Статус:** Accepted (запропоновано 2026-07-13, docs-only gate Phase 3.5; приймає yurii merge PR, що змінив цей рядок). Реєстр діє: 6 з 6 шаблонів у `TEMPLATE_REGISTRY` з 2026-10-13 (PR #236, issue #201).

**Контекст:**

- 14 §1.2, §2 і C1-інвентаризація (`docs/promts/inputs/c1-template-inventory.md`, 2026-07-13) показали: додавання шаблону №7 сьогодні торкається **~12 місць у 5 workspace**. Вартість «нового виробу» — ~ 20 файлів + 3 тестові набори + оновлення 4-х hardcoded set-ів у `template-studio.tsx:29-35,90-107`.
- Дрейф уже фактичний. C1 фіксує **8 поведінкових розбіжностей** з file:line:
  - F1 `WallShelfParametersBaseSchema` у ExportRequest замість refined → server пропускає `front_lip_mm` constraint.
  - F2 `enclosed-shelf-viewport.tsx` без `validateProfile` (порушує інваріант ADR-026).
  - F3 `perforated-panel-editor.tsx:59-62` замінює `bendMatrixIssues` → server кидає при експорті.
  - F4 `bends`-контракт має **3 різні форми** (scalar / array-2 / array-4 / array-1-2 / array-3-4).
  - F5 Scene-builder розколотий між `packages/ui/src/3d-viewport/geometry.ts` (3 шаблони) і inline у `-scene.tsx` (2 шаблони).
  - F6 `enclosed_shelf` не експортовано з Python `templates/__init__.py:__all__`.
  - F7 `l_bracket` і `enclosed_shelf` — немає dedicated e2e-spec.
  - F8 `perforated_panel` — SegmentedControl над AutoForm, patternless.
- Мета — новий шаблон = **1 TS-модуль + 1 Python-модуль + снапшоти + автогенерований spec**. Нуль правок у `apps/web`, `apps/api`. «Різні вироби по-різному відображаються/обраховуються» має стати **структурно неможливим**.

**Рішення (6 підпунктів, кожне ALT/CHOICE/RATIONALE/CONSEQUENCES).**

### 1. Де живе реєстр — новий `packages/templates` vs розширення `packages/types`

- _ALT-A:_ окремий пакет `packages/templates` — містить `TemplateDefinition`, реєстр, sceneBuilder-и, validators.
- _ALT-B:_ розширити `packages/types/src/templates/` — додати сам definition-контракт поряд зі схемами.
- _CHOICE:_ **ALT-A** (`packages/templates`).
- _RATIONALE:_ `packages/types` за конвенцією browser-safe і містить **лише Zod-схеми** без runtime-залежностей (три.js, React, CadQuery). `sceneBuilder` тягне `three.js` — недоречно в `types`. `packages/ui` вже залежить від `three.js`, але містить UI-компоненти, а реєстр — це data. Окремий пакет тримає межу «data vs UI» чистою. Deps: `packages/templates` → `packages/types` + `packages/cad-engine` (validators + spec + `ShapeCommand`-тип) — **без `packages/ui`**. `packages/ui` стає **споживачем** реєстру (generic-viewport імпортує `TEMPLATE_REGISTRY`), а не його залежністю. Обов'язкова умова — реєстр повинен імпортуватись у `apps/api` (Fastify, Node.js) БЕЗ `react`/`react-dom` у бандлі, інакше startup-час і bundle-size ростуть без причини. Наслідок: тип `ShapeCommand` переїжджає з `packages/ui/src/3d-viewport/geometry.ts` у `packages/cad-engine` (це data-контракт для sceneBuilder-ів, не UI-код). Це джерело істини, з якого `apps/web`, `apps/api`, `workers/cad` (парити) читають.
- _CONSEQUENCES:_ (+) один точковий import у web/api; (+) definition можна тестувати без React/three; (+) `apps/api` імпортує реєстр без React у бандлі — інваріант, захищений автотестом у PR 2 («import-graph `apps/api` не містить `react`/`react-dom`»); (−) новий workspace = +tsconfig, +vitest, +CI-крок; (−) міграція C1-об'єктів (`hole_grid.ts`, частина `geometry.ts`, `ShapeCommand` з `packages/ui`) потребує перенесення (у PR 2).

### 2. Доля `discriminatedUnion` у `ExportRequest`

- _ALT-A:_ зберегти `discriminatedUnion` — генерувати його з реєстру у compile-time (codegen або TS-мапа).
- _ALT-B:_ відмовитись від union — `ExportRequest = { slug: string, params: unknown }`, дискримінація у registry-lookup runtime.
- _ALT-C:_ використовувати generic `z.object({ slug, params: z.unknown() }).superRefine((v, ctx) => registry[v.slug].schema.parse(v.params))`.
- _CHOICE:_ **ALT-C** (`superRefine` через registry).
- _RATIONALE:_ ALT-A вимагає **breaking-change для F1** (`WallShelfParametersBaseSchema` → refined) або codegen-стеку. ALT-B втрачає Zod-parse на межі API — гірший error message. ALT-C дає точний Zod-error, дозволяє **refined-схеми у registry** (не Base), і працює з будь-якою кількістю шаблонів без discriminatedUnion-обмежень. Type-narrow досягається через окремий `TemplateSlug`-літерал union, генерований з `Object.keys(TEMPLATE_REGISTRY)` через `satisfies` (compile-time).
- _CONSEQUENCES:_ (+) F1 виправляється — server бачить `front_lip_mm` constraint; (+) `enclosed_shelf` / `perforated_panel` не мають Base-варіанту, вимога знімається; (−) TS-inferrence на `ExportRequest.params` потребує narrow-функції `narrowParams(slug, params)` — тонкий helper.

### 3. Generic editor через AutoForm + `.describe()` vs збереження ручних editor'ів

- _ALT-A:_ повний generic — `<AutoForm schema={def.schema} defaults={def.defaults} onChange={...} />`, ручних editor-файлів немає.
- _ALT-B:_ generic + слоти для special controls (F8 SegmentedControl, F3 custom validator hint) через `def.ui.extraControls?: ExtraControlSpec[]`.
- _ALT-C:_ зберегти ручні editor'и, обгорнути реєстром лише definition (мінімальний крок).
- _CHOICE:_ **ALT-B** (generic + декларативні extra-controls).
- _RATIONALE:_ ALT-A ламає F8 (SegmentedControl `hole_shape` не мапиться на AutoForm-полe без extra) і F5 (wall-shelf summary тексти). ALT-C нічого не міняє (18 файлів лишаються). ALT-B декларує extra-controls у definition (`{ kind: 'segmented', field: 'hole_shape', options: [...] }`), і generic-editor їх рендерить. Це закриває F8 без hard-code'у.
- _CONSEQUENCES:_ (+) 18 файлів (`*-editor.tsx`) видаляються; (+) validation chain (`bendMatrixIssues + profileIssues + zodIssuesToFieldErrors + validatePerforation`) уніфікується у AutoForm через `def.validators: Validator[]` — F3 закрито; (−) contract'у розширюється (extra-controls kind-union); (−) для складніших UX (product-mode `visibleFields`) definition потребує опційного `def.ui.visibleFields?: string[]`.

### 4. Generic viewport через sceneBuilder-реєстр

- _ALT-A:_ definition має `def.ui.sceneBuilder: (params, thickness) => ShapeCommand[]` — generic-viewport будує `ExtrudeGeometry`.
- _ALT-B:_ definition має `def.ui.render: (params, thickness) => ReactNode` — повна свобода R3F-JSX.
- _ALT-C:_ реєстр з двома kind-ами: `{ kind: 'extrude', shapeBuilder }` для L/Z/wall/corner, `{ kind: 'composed', node }` для enclosed/perforated.
- _CHOICE:_ **ALT-C** (два kind-и sceneBuilder).
- _RATIONALE:_ ALT-A не тримає F5 (enclosed_shelf/perforated_panel — BoxGeometry-композиція, не 2D-shape sweep). ALT-B — занадто вільно, вбиває інваріант «нема per-slug коду в apps/web». ALT-C фіксує **два дозволених патерни** у контракті, і кожен новий шаблон обирає один. Це знімає F5.
- _CONSEQUENCES:_ (+) `packages/ui/src/3d-viewport/geometry.ts` перетворюється на утиліти для `kind:'extrude'`; (+) `enclosed-shelf-scene.tsx`/`perforated-panel-scene.tsx` переносяться у definition; (+) F2 закривається — generic-viewport ЗАВЖДИ викликає `validateProfile()` через `def.validators`; (−) якщо з'явиться 3-й патерн (наприклад, procedural mesh), контракт розширюється (новий kind).

### 5. Python-реєстр + parity-тест slug-ів

- _ALT-A:_ ручний реєстр у `workers/cad/flatcraft_cad/templates/__init__.py` (`TEMPLATES: dict[str, type[Template]]`).
- _ALT-B:_ автоматична реєстрація через `__init_subclass__` у `base.py:Template`.
- _CHOICE:_ **ALT-A** (ручний dict).
- _RATIONALE:_ ALT-B ламає explicit-import у Python (файл, який не імпортовано, не реєструється) — потрібен явний `from ... import *` у `__init__`, що додає магії. ALT-A закриває F6: якщо `enclosed_shelf` відсутній у dict, parity-тест з TS-реєстром негайно fail'ить у CI.
- _CONSEQUENCES:_ (+) Parity-тест `test_templates_registry_parity`: `set(TS_REGISTRY.keys()) == set(PY_REGISTRY.keys())` (експортовано у JSON через `tools/scripts/export-registry.ts` під час prebuild); (+) F6 закривається; (−) prebuild-крок додає ~0.5с.

### 6. Conformance-suite — параметризований набір, автогенерований з реєстру

Для кожного slug у реєстрі CI ганяє КОЖНУ з перевірок:

1. **Schema parity TS↔Python** — property-based (fast-check + hypothesis), як у Hotfix 2.10.e (150+ iter): згенерований TS-об'єкт валідно парситься Pydantic'ом і навпаки.
2. **DXF/PDF детермінізм** — фіксований seed → фіксовані байти (снапшот-тест, patrern з `workers/cad`).
3. **Render-gate** — на невалідних параметрах generic-viewport показує fallback, не крашиться (`R3FErrorBoundary` — backstop, ADR-026).
4. **e2e smoke** — Playwright: відкрити `/templates/{slug}` → змінити параметр → export button reachable. Це **автогенерується з реєстру** — закриває F7 (`l_bracket`, `enclosed_shelf` тепер мають spec).

Suite **fail-closed:** новий шаблон без усіх 4-х проходжень — червоний CI. Реєстр без conformance = червоний CI. Це і є структурна гарантія «шаблон не може бути доданий наполовину».

**Інваріанти, які контракт НЕ сміє ламати (перерахую явно):**

- **Байт-у-байт DXF/PDF** (CLAUDE.md §2.4) — снапшот-тести підтвердять. Ізометрія у PDF (ADR-025) і 2 шари DXF (ADR-024) — інваріанти.
- **Render-gate ADR-026** — generic-viewport обов'язково викликає `validateProfile` перед mount'ом; ErrorBoundary — backstop.
- **Products ADR-027** — `TemplateDefinition` має опційний `def.products: ProductDefinition[]` (`slug`, `fixed`, `userEditableFields`); products lookup — `apps/web` бере з реєстру.
- **Browser-safe entry `packages/cad-engine`** — реєстр не тягне `node:*`; scene-builder-и — pure на браузерних API.
- **Серверна валідація ADR-019** — `def.validators` викликаються Fastify-gate ДО постановки job'а в BullMQ.
- **React-free реєстр** — `packages/templates` (і його import-transitive у `apps/api`) НЕ тягне `react`/`react-dom`. Захищено автотестом у PR 2 (parse import-graph або bundle-analyzer перевірка `apps/api/src/routes/exports.ts`). Ламати цей інваріант = ламати «apps/api — Node.js без DOM».

**Наслідки:**

- Phase 3.5 стає **7 PR-ів** (per-template + registry-package): PR 2 — реєстр + conformance-suite + перенесення `ShapeCommand` з `packages/ui/src/3d-viewport/geometry.ts` у `packages/cad-engine` + автотест «react-free import у `apps/api`» (без міграцій шаблонів). PR 3-8 — по одному шаблону, від простого до складного (C1 §4 порядок: `perforated_panel` → `corner_angle` → `l_bracket` → `z_bracket` → `wall_shelf` → `enclosed_shelf`). E2e зелені після КОЖНОГО PR.
- Після завершення Phase 3.5: `apps/web/src/components/*-{studio,editor,viewport}.tsx` × 18 файлів **видалено**; `TemplateStudioSlug` union автогенерований; `SLUGS_WITH_*` set-и — методи `def.capabilities: string[]`. F2 (render-gate), F5 (scene split), F6 (Python **all**), F7 (e2e coverage), F8 (SegmentedControl) — усі закриті контрактом.
- ADR-033 базовий для **ADR-034 Process layer** (14 §3): `TemplateDefinition.process_slug` стає першим полем `Process`-абстракції.
- Vendor-неутральність: `TemplateDefinition` не знає про sheet-metal specifics (bend_matrix, k_factor) — вони делеговані до `def.validators` і `def.process_slug`. Це готує ґрунт для 3D-друку / CNC як окремих processes.

**Альтернативи (загальні для рішення):**

- **Data-driven через YAML** (замість TypeScript-об'єктів у реєстрі) — відхилено: втрачається type-safety на TS-side, шаблон-схема Zod у YAML не серіалізується.
- **Codegen з YAML-single-source** — розглядалося, відкладено як анти-ціль solo-проєкту (R-07): підтримка codegen'у — окрема робота, і TS/Python дублювання схем усе одно лишається (Pydantic ≠ Zod).
- **Мікросервіс на template** — відхилено як явну анти-ціль 14 §5 (мікросервіси на 4 GB RAM).

---

## ADR-035: AI bugfix flow v2 — issue → тріаж → фікс (Actions) → локальне мультиагентне рев'ю → merge yurii

**Статус:** Accepted (2026-07-19, Master Run 9, docs+infra-only setup-run)

**Контекст:** `docs/14` §4.4 замикає self-improvement loop правилом «кожен пункт digest'а/Sentry
стає issue АБО accepted noise» — але після заведення issue виправлення досі вимагає ручної
Claude Code-сесії. ADR-036 §3 передбачив цю прогалину явно: «оркестрація (запуск run'ів) поки
ручна — на yurii, до запуску ai-bugfix-flow» і зарезервував цей номер. Конвеєр дрібних
виправлень (typo, UX-текст, дрібний off-by-one) не вимагає повної ваги master-run-протоколу
(docs/16) — але вимагає ті самі гейти: людина в контурі на approve і на merge, TDD-регресія
обов'язкова (культура 2.10.e), захист від runaway-агента. `docs/promts/master-ai-bugfix-flow.md`
— другий (після Run 8) реальний прогін ADR-036-конвеєра, і перший, що виносить частину роботи
з локальної сесії у GitHub Actions.

**Рішення** (кожна — альтернатива / вибір / обґрунтування / наслідки):

**1. Лейбл-гейт (`ai-fix`) — тригер лише для власників write-доступу.**

- _Альтернативи:_ тригер на КОЖЕН новий issue (`on: issues: [opened]`) — найпростіше, але
  автоматично виконує тріаж на текст від БУДЬ-ЯКОГО відвідувача публічного репо, без гейту;
  тригер на коментар з `@claude`-згадкою (стандартний патерн `claude-code-action`) — той самий
  проблема: коментувати може будь-хто.
- _Вибір:_ `on: issues: [labeled]` + job-рівня `if: github.event.label.name == 'ai-fix'`
  (аналогічно `ai-approved` для fix-стадії). У GitHub лейбли на issue може ставити лише
  користувач із **write**-доступом до репо (публічний viewer/non-collaborator — не може).
- _Обґрунтування:_ лейбл — це вже вбудований у GitHub permission-check, безкоштовний і не
  вимагає власного allow-list акаунтів. Це основна лінія захисту від prompt-injection: без
  лейбла issue-текст (untrusted input, будь-хто може написати issue у публічному репо) НІКОЛИ
  не потрапляє агенту.
- _Наслідки:_ (+) нуль додаткової інфраструктури для гейту; (−) yurii — єдина людина, що може
  запустити конвеєр (прийнятно, single-maintainer, R-07).

**2. Двостадійність тріаж → `ai-plan-ready`/`ai-architectural`/`ai-need-info` → `ai-approved` → фікс.**

- _Альтернативи:_ одна стадія «лейбл → одразу фікс» — швидше, але агент починає писати код
  без людини, що прочитала план (ризик костиля на неправильному root-cause); тріаж і фікс в
  одному job'і одного workflow — не дає yurii паузи для approve між планом і виконанням.
- _Вибір:_ два окремі workflow на два окремі лейбли. `ai-triage.yml` (label `ai-fix`) лише
  коментує і ставить наступний лейбл (`ai-plan-ready` / `ai-architectural` / `ai-need-info`) —
  **нуль прав на запис коду**. `ai-fix.yml` (label `ai-approved`, ставить yurii ПІСЛЯ читання
  плану) — імплементація.
- _Обґрунтування:_ дзеркалить прийнятий двостадійний патерн (Архітектор план → Будівельник
  код, ADR-036 §3); пауза між тріажем і approve — та сама точка контролю, що в
  `docs/16` §1 «gate переноситься з чату на PR-review», тут — з чату на лейбл.
- _Наслідки:_ (+) yurii завжди читає план ДО того, як щось почне писати код; ARCHITECTURAL-кейси
  зупиняються на тріажі, нуль витраченого фікс-бюджету. (−) на один issue — мінімум 2 ручні дії
  (approve лейбла двічі: implicit через label вибір, і потім merge).

**3. Рев'ю — ЛОКАЛЬНЕ мультиагентне (Claude+agy), НЕ окремий `ai-review.yml` у Actions.**

- _Альтернативи:_ третій workflow `ai-review.yml` (сильна Claude-модель у Actions, тригер на
  `pull_request` від fix-гілки) — симетрично з тріаж/фікс, але: (a) `agy`-квоти прив'язані до
  локального Google-логіна yurii — Actions runner фізично не може викликати `agy`, отже
  рев'ю в CI було б Claude-only, без вендорної диверсифікації (ADR-036 §3 мета); (b) дублювати
  Claude-рев'ю в CI, коли Claude-Будівельник вже писав фікс тим самим вендором — подвійна
  витрата OAuth-квоти на 2 виклики одного вендора замість 1 незалежного крос-вендорного.
- _Вибір:_ рев'ю — `docs/promts/ai-review-local.md`, переюзабельний промпт, який yurii запускає
  ОДНІЄЮ командою локально у свіжій Claude Code-сесії. Оркестратор викликає `agy` (Рев'юер +
  Тест-інженер, обидва read-only) і сам верифікує/оформлює тести — точна дзеркальна структура
  Стадії 3 Master Run 8 (`docs/promts/agy-orchestration-recommendations.md`).
- _Обґрунтування:_ CLAUDE.md §2 «Junior-friendly», «без розумних абстракцій без потреби» —
  третій workflow заради симетрії, коли він не може дати обіцяну вендорну диверсифікацію,
  порушує цей принцип. Локальний запуск — той самий Claude, що вже пройшов Стадію 3 Run 8,
  жодного нового коду не пишеться, лише новий переюзабельний промпт-документ.
- _Наслідки:_ (+) справжня крос-вендорна незалежність (Claude пише код, Gemini рев'ює,
  Claude верифікує вердикт Gemini); нуль подвійної CI-витрати. (−) рев'ю НЕ автоматичне —
  yurii мусить сам запустити команду для кожного `ai-fix`-PR (прийнятний trade-off: merge і так
  завжди ручний). **v3-тригер (явно занотовано, не зараз):** якщо репо стане приватним І з'явиться
  self-hosted runner з доступом до `agy`-логіна (A8, `docs/14`) — тріаж/рев'ю можуть переїхати
  на `agy` у CI повністю; це окреме майбутнє рішення, не частина цього ADR.

**4. `agy` — дозволи НЕ розширюємо; новий журнал `docs/promts/inputs/agy-stats.md`.**

- _Альтернативи:_ звузити `write_file(*)` назад до `write_file(docs/promts/inputs/*)` зараз —
  Run 8 вже показав, що вужчий glob технічно не спрацював (два підтверджені інциденти
  scope-creep, issue #78); розширити дозволи `agy` (напр. `command(git)`) для зручності —
  свідомо відхилено, збільшує blast radius без потреби для ЦІЄЇ ролі (Рев'юер/Тест-інженер —
  read-only за задумом).
- _Вибір:_ усі чинні правила `agy` з Run 8 лишаються БЕЗ ЗМІН (headless `agy -p`; файлова
  передача diff — stdin не працює; без bash; запис лише у `docs/promts/inputs/`; `git status`
  ПІСЛЯ кожного виклику). Додається лише журнал `docs/promts/inputs/agy-stats.md` — один рядок
  на кожен виклик (дата, задача, модель, результат ok/scope-creep/timeout/auth, вердикт
  підтверджений, кейсів прийнято/відхилено).
- _Обґрунтування:_ два інциденти scope-creep за один run (Master Run 8) — це вже патерн, не
  випадковість, але недостатньо даних, щоб обирати між «продовжити з git-status-перевіркою» і
  «розслідувати glob-механізм» (Опитування PR #81, ще не вирішено yurii). Журнал — дешевий спосіб
  накопичити статистику на кілька bugfix-прогонів, перш ніж приймати архітектурне рішення
  (worktree-ізоляція `agy`, чи інше) для v3.
- _Наслідки:_ (+) рішення про majorфутуру `agy`-ізоляцію спирається на дані, не на один інцидент;
  нуль нового ризику цим ADR. (−) ручна дисципліна (оркестратор мусить не забути дописати рядок)
  — як і `git status`-правило, це процес, не механічний гейт.

**5. SECURITY — issue-текст = untrusted input.**

Issue у публічному репо може написати будь-хто (навіть якщо лейбл ставить лише yurii — сам
ТЕКСТ issue не гейтований, і саме він потрапляє в промпт агента). Це відомий клас атак на
CI-агентів (prompt injection через оброблюваний контент). Мітигації, застосовані в обох
workflow (`ai-triage.yml`, `ai-fix.yml`):

1. **Лейбл-гейт** (рішення 1) — основна лінія: без явної дії write-access-користувача текст
   ніколи не доходить до агента.
2. **Мінімальні `permissions:`** — `ai-triage.yml`: `contents: read, issues: write, id-token:
write` (лише коментар+лейбл, без права писати код); `ai-fix.yml`: `contents: write, issues:
write, pull-requests: write, id-token: write` (тільки те, що реально потрібно для гілки+PR;
   жодних `secrets:`, `actions:`, `packages:` за замовчуванням). `id-token: write` обов'язковий
   для `claude-code-action` (OIDC-обмін); це дозвіл на видачу посвідчення самому workflow, НЕ
   запис у репо.
3. **Pinned SHA для `anthropics/claude-code-action`** (не version-тег `@v1`, як решта
   `.github/workflows/*.yml` у репо, — свідомий виняток: це єдина дія в репо, що виконує
   агента над untrusted issue-текстом, елевований поріг довіри до supply-chain виправданий).
   `actions/checkout` лишається на репо-конвенції `@v5` (не обробляє untrusted текст).
4. **Заборонені шляхи** для fix-стадії (рішення C у промпті) — навіть якщо injection обійде
   інструкції промпту, мітигація подвійна: (a) `settings` JSON з `permissions.deny` — механічна
   заборона на рівні Claude Code tool-permissions; (b) окремий verification-step
   (`tools/scripts/check-forbidden-paths.sh`), що валить job, якщо забороненй шлях таки
   змінився.
5. **`concurrency`** — один run на issue (`group: ai-{triage,fix}-<issue-number>`,
   `cancel-in-progress: true`) — захист від паралельного спаму лейблами на той самий issue.
6. **`--max-turns`** (`claude_args`) — стеля ходів проти runaway-витрати підписки/квоти:
   тріаж ~40 (лише читання+коментар), фікс ~150 (TDD-цикл важчий).

**Примітка (model-routing, acceptance-run 2026-07-19):** `ai-triage.yml` спочатку йшов на
`--model opus` — четвертий acceptance-прогін (issue #84) впав миттєвим `is_error:true` ($0,
0 turns) одразу після успішного system-init з резолвнутим `"model": "claude-opus-4-8"`.
Квоту виключено (скріншот yurii: Session 62%, Weekly 24% на момент падіння) — робоча гіпотеза:
`CLAUDE_CODE_OAUTH_TOKEN` (Claude Pro-план) не має entitlement на `claude-opus-4-8` через
OAuth-обмін у headless CI-контексті. Модель тріажу змінено на `--model sonnet` (той самий
alias, що вже стабільно працює в `ai-fix.yml`): доступний на Pro-плані, тріаж (класифікація +
коментар + лейбл) не вимагає топ-моделі, дешевша квота. `ai-fix.yml` без змін — уже був на
`sonnet`.

**Фактичний результат (2026-08-03, Master Run 10+11).** Acceptance пройдено наскрізь:
issue #84 → тріаж у CI (прогін `30616535686`) → `ai-approved` від yurii → Будівельник у CI
(прогін `30700893565`, draft PR #97) → незалежне рев'ю `agy`/Gemini + верифікація Claude →
merge (`d4c81be`) → перевірка очима на staging. Рішення цього ADR лишаються чинними без
ревізії — зокрема рішення 3 (двигун Claude, рев'ю локальне мультиагентне).

Але **гіпотеза примітки вище — спростована**. Зміна моделі тріажу фіксом НЕ була: справжня
причина п'яти падінь — **недійсне ЗНАЧЕННЯ секрету `CLAUDE_CODE_OAUTH_TOKEN`**. Перший
прогін після перевипуску токена (`claude setup-token` → `gh secret set`) пройшов зеленим
без жодної додаткової зміни. Діагностичний доказ став видимим лише тоді, коли тимчасово
ввімкнули `show_full_output` (PR #86) і в логу з'явився дослівний текст:
`Failed to authenticate. API Error: 401 Invalid bearer token`, `"api_error_status": 401`,
`num_turns: 1`, `total_cost_usd: 0`.

Дорогою перевірено й відкинуто **чотири гіпотези** — саме вони коштували тижня простою
треку T1, тому фіксуються поіменно:

1. **`max-turns`/невірна модель/tool-permissions** (знахідка №1-2, 2026-07-19) — спростовано
   читанням логів: system-init проходив успішно.
2. **Вичерпана квота підписки** (знахідка №3) — спростовано скріншотом yurii (Session 62%,
   Weekly 24% на момент падіння).
3. **Pro-план не має entitlement на `claude-opus-4-8` у headless CI** (знахідка №4, PR #86) —
   спростовано: після переходу на `sonnet` падіння повторилось із тією ж сигнатурою.
4. **Застаріла версія `claude-code-action`** (PR #94, v1.0.178 → v1.0.183) — спростовано:
   на новій версії падіння повторилось.

Спільна сигнатура всіх чотирьох хибних слідів — «миттєвий `is_error`, $0, 0-1 turn одразу
після успішного system-init». Тепер вона задокументована в `docs/17` §9 як підпис 401-auth,
а не моделі. Урок процесу: дії з `show_full_output: false` за замовчуванням ховають дослівний
текст помилки SDK — без нього діагностика вироджується у перебір гіпотез.

**Наслідки (загальні):**

- Нові файли: `.github/workflows/{ai-triage,ai-fix}.yml`, `.github/ISSUE_TEMPLATE/{bug_report,
improvement}.yml`, `docs/promts/ai-review-local.md`, `docs/17_AI_BUGFIX_FLOW.md`,
  `tools/scripts/check-forbidden-paths.sh` (+тест-скрипт), `docs/promts/inputs/agy-stats.md`
  (порожній журнал, перший рядок — на першому реальному прогоні).
- Нові GitHub-лейбли (мануально, чеклист PR): `ai-fix`, `ai-plan-ready`, `ai-approved`,
  `ai-architectural`, `ai-need-info`.
- Новий repo secret (мануально): `CLAUDE_CODE_OAUTH_TOKEN`.
- `docs/promts/master-ai-bugfix-flow.md` (v2) включено у PR — конвенція `docs/promts`.
- ARCHITECTURAL-межа під час Registry-міграції (Run 7): доки триває, тріаж зобов'язаний
  класифікувати фікси у файлах студій/шаблонів як ARCHITECTURAL (уникнути зустрічних правок,
  `docs/17` §«Конфлікт з Run 7»).

**Альтернативи (загальні):** повністю ручний bugfix-процес (статус-кво до цього ADR) —
відхилено, дрібні фікси й далі споживали б повноцінну Claude Code-сесію непропорційно до
розміру задачі; повна автоматизація без гейтів (auto-merge зелених ai-fix PR) — відхилено,
суперечить ADR-036 §5 «гейти незмінні».

---

## ADR-036: Модель розробки 2.0 — треки, ритми, мультиагентний конвеєр

**Статус:** Accepted (2026-07-18; ключові рішення зафіксовані yurii 2026-07-17, цей запис — формалізація у Master Run 6, docs-only)

**Контекст:** Модель «фази і спринти» (CLAUDE.md §11, Roadmap Phase 0-5 → 3.x) виконала свою
роль: MVP feature-complete, staging live, телеметрія активована (ADR-032), виробничий
фідбек-loop замкнено (Phase 3.4). Симптоми зрілості старої моделі: (1) фазова нумерація
роздвоїлась (історична «Phase 3 Auth» проти «Phase 3.x Architecture Evolution» — Roadmap
потребував легенду, щоб його читати); (2) двигуном розвитку стають **дані** (щотижневий digest,
Sentry, виробничий фідбек), а не заздалегідь розписаний план; (3) виконавцем стає **конвеєр
агентів** (master-runs, майбутній ai-bugfix-flow), а не одна сесія; (4) мануальні кроки,
розкидані по PR-чеклистах, губляться — урок: drizzle-міграція з PR #69 стояла тиждень
(розблоковано лише `master-unblock-run.md`). Потрібна модель, де Roadmap — карта черг,
ритми — двигун, агенти — виконавці, yurii — власник гейтів і оцінювач готового продукту.

**Рішення** (п'ять складових, кожна — альтернатива / вибір / обґрунтування / наслідки):

**1. Roadmap — треки-черги без дат, не фази і не kanban поза репо.**

- _Альтернативи:_ лишити фази з датами; kanban-tool поза репо (GitHub Projects, Trello).
- _Вибір:_ `docs/02_ROADMAP.md` — **п'ять треків** (T1 Стабілізація, T2 Registry, T3 Launch,
  T4 Еволюція платформи, T5 Інфраструктура). Кожен трек: мета → нумерована черга «наступний
  PR/run» з готовими посиланнями на промпти `docs/promts/*` → гейт yurii. Без дат і дедлайнів.
- _Обґрунтування:_ соло-розробник + агенти не мають «спринт-ємності», яку є сенс планувати
  датами: пропускна здатність визначається увагою yurii на гейтах. Порядок усередині треку
  задає черга; пріоритет між треками коригують ритми (рішення 2). Kanban поза репо ламає
  принцип «документація = код» (CLAUDE.md §2.8) і не версіонується разом із промптами.
  Історія фаз не губиться — вона у `docs/13` і в архів-таблиці нового 02.
- _Наслідки:_ (+) у кожному напрямі завжди видно «що наступне», і це відразу готова одиниця
  запуску (промпт); нема ілюзії дат. (−) нема прогнозів термінів (свідомо); черги треба
  підтримувати актуальними — це робота ритмів.

**2. Ритми: неділя — digest, 1-е число місяця — huddle.**

- _Альтернативи:_ ad-hoc («перевіряю, коли є час»); щоденний стендап-режим (overkill для solo).
- _Вибір:_ (a) **неділя** — digest (cron 18:00 Europe/Kyiv, ADR-032 §5) → розбір ≤15 хв:
  **кожен пункт digest'а стає GitHub-issue АБО явно позначається «accepted noise»** записом у
  digest-треді Discord; (b) **1-е число місяця** — huddle за промптом A4 (`docs/15`): вхід =
  останні 4 digest'и + поточний `docs/02`; вихід = корекція черг треків (переставити, додати,
  зняти пункти).
- _Обґрунтування:_ digest уже існує і безкоштовний (ADR-032); правило «issue або accepted
  noise» — зафіксований механізм самовдосконалення (`docs/14` §4.4), тепер воно отримує
  фіксований слот уваги. Huddle перетворює місячні дані на рішення про черги — це і є
  «переплановування» замість спринт-планування.
- _Наслідки:_ (+) розвиток керується даними; вартість уваги фіксована (15 хв/тиждень + один
  huddle/міс). (−) дисципліна лежить на yurii; порожній digest (нема трафіку) не скасовує
  huddle — відсутність даних теж сигнал.

**3. Ролі агентів + маршрутизація моделей.**

- _Альтернативи:_ одна сесія «на все» (немає незалежного рев'ю, дорога модель на дешевих
  задачах); повністю ручна розробка.
- _Вибір:_ чотири ролі (таблиця маршрутизації — `docs/15` §0):
  **Архітектор** — найсильніша reasoning-модель (Opus/Fable): master-runs, ADR, тріаж, huddle;
  **Будівельник** — Sonnet: імплементація за затвердженим планом/ADR;
  **Рев'юер** — незалежне рев'ю AI-PR (вердикт проти плану й інваріантів §7/§13), два шляхи:
  основний — через `agy` (основна рецензія **Gemini 3.8 Flash (High)**, модель не з родини
  Claude; друга, коротка, лише контрприклади — **Claude Opus 4.6**); окрема сесія Claude (не
  та, що писала код) теж допустима, зокрема для архітектурних і безпекових PR, — і тоді в PR
  прямо пишеться, що рецензію зроблено цим шляхом;
  **Розвідник** — дешеві моделі (Haiku/чат), read-only: інвентаризації, аудити, чернетки,
  підсумовування digest; через `agy` — **Gemini 3.1 Pro**.
- _Рев'юер через `agy` тримається на числах:_ кожна модель складає свій іспит — вердикт лише за
  підсумками її перших 10 викликів від 2026-09-15; якщо частка викликів з ≥1 вигаданим фактом
  не нижче 50%, модель іде з ролі Рев'юера. Журнал `docs/promts/inputs/agy-stats.md` рахує для
  кожної моделі вигадки і справжні знахідки (твердження, що пройшли перевірку й привели до
  правки); числа рахує `tools/scripts/agy-stats-summary.sh`. Власні дозволи `agy`: читання лише
  репо й worktree-ів, запис лише в `docs/promts/inputs/`, жодної команди (`tools/agy/`).
- _Обґрунтування:_ маршрутизація за складністю вже довела себе (docs/15 §0, рівні A/B/C);
  незалежний Рев'юер — захист від self-review blind spots (стадія review у
  `master-ai-bugfix-flow`); крос-вендорне рев'ю цінне саме незалежністю, але не раніше
  перевіреного доступу.
- _Наслідки:_ (+) дешеві задачі не палять дорогу модель; рев'ю відокремлене від імплементації.
  (−) оркестрація (запуск run'ів) поки ручна — на yurii, до запуску ai-bugfix-flow.

> **Переглянуто 2026-09-24** за правилом, зареєстрованим 2026-09-15 (`docs/20_OPEN_DECISIONS.md`,
> OQ-35: «Gemini переводиться з ролі Рев'юера в Розвідника, а ADR-036 §3 переглядається»), і
> рішенням yurii 2026-09-24. Що стояло тут раніше: Рев'юер — «ЗАРАЗ — сильна Claude-модель в
> окремій сесії»; Gemini CLI — «УМОВНА опція, статус `pending`» до перевірки доступу. Обидва
> рядки застаріли: доступ `agy` підтверджено 2026-07-20 (Master Run 8, `docs/15` §0), а
> 2026-09-23 **Gemini 3.1 Pro** не склав іспиту (10 викликів, 5 з вигадками, 50%) і пішов у
> Розвідника. Після цього yurii вирішив: рецензія через `agy` — дві моделі, основна — Gemini
> 3.8 Flash (High), модель не з родини Claude, друга, лише контрприклади, — Claude Opus 4.6;
> кожна складає свій іспит окремо; окрема сесія Claude лишається допустимим шляхом. Доки
> старі рядки стояли, читач ADR бачив Gemini-рев'ю як неперевірену опцію, а не як основний
> шлях із числовим порогом.

**4. «Черга yurii» — один закріплений issue для ВСІХ мануальних кроків.**

- _Альтернативи:_ чеклисти в кожному PR (статус-кво, що призвів до загубленої міграції #69);
  окремий docs-файл (не видно з головної репо, зайвий commit-шум).
- _Вибір:_ один **закріплений (pinned) GitHub-issue «Черга yurii»** — єдине місце всіх
  мануальних кроків. Протокол: кожен run ЗОБОВ'ЯЗАНИЙ додати свої мануальні пункти окремою
  секцією з датою і посиланням на джерело (PR/run); yurii викреслює виконане (чекбокси).
  PR-чеклисти мануальних кроків лишаються ДУБЛЕМ для контексту — джерело істини одне: issue.
- _Обґрунтування:_ урок #69 — крок, описаний лише у PR-чеклисті, загубився, тиждень простою.
  Pinned issue видно на головній сторінці репо, він підтримує чекбокси, історію правок і
  нічого не коштує.
- _Наслідки:_ (+) одна точка «що потрібно від мене»; run'и мають явний обов'язок оновлення.
  (−) актуальність issue — обов'язок кожного run'у; перевірка — недільний ритм.
- _Перегляд 2026-11-15 / 2026-11-17 (рішення yurii):_ **заміщено.** Спільний запис, який
  переписують на місці («Черга yurii» #78, потім «Чекає на вас» hart-inbox #10), не працював:
  номери пунктів міняли зміст, yurii не бачив, що нове, а відповідь від 11.11 виконали лише
  13–14.11. Тепер кожна справа yurii — окремий запис у приватному hart-inbox з міткою
  `чекає-yurii`; стан запису — мітка «хто зараз діє», закриває той, хто зробив останній крок
  (CLAUDE.md §0 п.4–5, `docs/promts/orchestrator-autonomy.md` §7.1–7.2). Обґрунтування цього
  пункту лишається чинним: джерело істини одне — тепер це фільтр за міткою, а не один issue.
  #78 — архів.

**5. Гейти незмінні.**

- _Альтернативи:_ авто-merge зелених AI-PR; делегування merge агентам за замовчуванням.
- _Вибір:_ merge будь-якого PR — **лише yurii**; винятки — разовою явною згодою у конкретному
  run'і з явним scope (патерн Run 5: «merge делеговано ЛИШЕ для PR цього run'у при зеленому
  CI»). CLAUDE.md §1-12, drizzle-міграції, infra — за наявними правилами §6, не делегуються.
  Оцінка готового продукту (acceptance) — теж yurii.
- _Обґрунтування:_ гейт — головний захист від runaway-агентів і компаундингу помилок
  (`docs/16` §9 лишається чинним без змін); разовий виняток — контрольований і trace-ований
  у тексті промпту run'у.
- _Наслідки:_ (+) людина завжди в контурі. (−) throughput обмежений увагою yurii —
  свідомо: якість над швидкістю.

**Наслідки (загальні):**

- `docs/02_ROADMAP.md` повністю переписано у форматі треків (цей PR); фазова таблиця
  `docs/14` §6 отримує історичний статус; `docs/15` §0 — ролі замість рівнів A/B/C;
  CLAUDE.md §11 «Цикл розробки» замінюється циклом 2.0 — **ручна правка yurii** (готовий
  текст у PR description; §6 забороняє агенту правити CLAUDE.md).
- Одиниця progress-log не змінюється: закритий пункт черги = запис у `docs/13` + ротація
  CLAUDE.md §13 (механіка «завершення фази» переживає перейменування у «завершення пункту
  черги»).
- ADR-034 (Process layer, run A3) і ADR-035 (AI bugfix flow) **зарезервовані** за майбутніми
  run'ами — розрив нумерації в індексі свідомий.

**Альтернативи (загальні):** GitHub Projects / Linear як планер — відхилено (поза репо, не
версіонується, +1 інструмент для solo); зберегти фази і дописувати 3.7, 3.8… — відхилено
(нумерація вже роздвоїлась і потребувала легенду; дати не мають сенсу при agent-driven
розробці, де ємність = увага на гейтах).

---

## ADR-037: i18n-архітектура — власні словники + `/en/*` routing (Etap A)

**Статус:** Accepted (2026-07-20, Master Run 8 Стадія 2)

**Контекст:** Телеметрія (Umami) показала ~50% англомовних відвідувачів — EN-версія
обґрунтована даними, закриває `docs/00_OPEN_QUESTIONS.md` OQ-19. Прецедент уже є:
`/privacy` + `/privacy/en`, `/terms` + `/terms/en` — повне дублювання JSX без
i18n-фреймворку (`docs/promts/inputs/i18n-inventory.md` зона 4). Стадія 1 (agy-скани,
верифіковано 0/32 розбіжностей) інвентаризувала точний обсяг UA-текстів на 3 інших
поверхнях: лендінг/about/soon, каталог+картки+footer, export-flow UI+OG. Явна межа
цього ADR: **студії** (`*-studio.tsx` × 6, AutoForm `.describe()`-лейбли, Zod
error-messages, PDF-генерація worker'а) — поза scope, мігрують на Template Registry
(Run 7, `docs/promts/master-registry-track.md`) і будуть локалізовані етапом B.

**Рішення** (6 складових, кожна — альтернатива / вибір / обґрунтування / наслідки):

**1. Механізм — власні типізовані словники, не `next-intl`, не `paraglide`.**

- _Альтернативи:_ `next-intl` (research agy: підтримує Next.js 15 App Router + RSC,
  але потребує middleware для routing, `localePrefix` стратегії мають відомі
  edge-case'и з client/server-state конфліктами, canary/Turbopack нюанси —
  `docs/promts/inputs/i18n-research.md`); `paraglide` (build-tool-heavy, compile-step,
  найменше підходить для розміру проєкту).
- _Вибір:_ власні словники — `apps/web/src/i18n/dictionaries.ts`: `const uk = {...} as const`
  - `const en: typeof uk = {...}` — TS-компілятор сам гарантує паритет ключів
    (типізованіше за окремі `.json`-файли + ручний type-файл, які пропонував
    промпт-чернетка — свідоме відхилення формату на користь сильнішої гарантії).
- _Обґрунтування:_ CLAUDE.md §2 («Type-safe end-to-end», «Junior-friendly. Без
  розумних абстракцій без потреби») і §6 (default — без нових top-level залежностей).
  Проєкт малий (6 сторінок у Etap A), MS21-ресурси не виправдовують middleware +
  бандл `next-intl`. Прецедент `/privacy`+`/en` уже довів, що ручний підхід працює;
  словники — той самий підхід, узагальнений і типобезпечний (замість повного
  дублювання JSX — спільні React-компоненти, параметризовані `locale`+`dict`).
- _Наслідки:_ (+) нуль нових залежностей; компілятор ловить розсинхрон ключів; той
  самий React-компонент рендерить обидві локалі. (−) нема ICU-плюралізації/форматування
  «з коробки» (не потрібно — тексти короткі, без множини); ручна підтримка словника
  при рості кількості сторінок (прийнятний trade-off — Etap B після Registry
  переоцінить, якщо обсяг зросте).

**2. Routing — uk без префікса (дефолт, наявні URL незмінні) + `/en/*` prefix.**

- _Альтернативи:_ дзеркальний `<route>/en` суфікс (як `/privacy/en` — наявний
  прецедент, але несистемний для 6+ нових сторінок); єдиний `[locale]`-сегмент для
  ВСІХ маршрутів (означало б перенести `/`, `/about` тощо під `/uk/*`, ламаючи наявні
  URL і 15+ e2e-специфікацій).
- _Вибір:_ нові EN-дзеркала — `/en`, `/en/about`, `/en/soon`, `/en/templates`,
  `/en/templates/[slug]`, `/en/products/[slug]` (App Router: окремі файли
  `app/en/**/page.tsx`, перевикористовують спільні presentational-компоненти з
  `locale="en"`). Наявний `/privacy/en`+`/terms/en` **лишається як є** (інша схема,
  не мігрується цим ADR — legal-сторінки поза Etap A scope).
- _Обґрунтування:_ «uk-URL незмінні» — жорстка вимога промпту (наявні e2e не
  чіпаються). Префіксний `/en/*` — стандартний, симетричний патерн: перемикач
  обчислює цільовий шлях universally (`/en` + pathname.replace(/^\/en/, "")),
  без hardcoded route-table.
- _Наслідки:_ (+) 0 змін у наявних URL/e2e; передбачуваний патерн для майбутніх
  сторінок. (−) непослідовність із `/privacy/en` (свідома, задокументована,
  міграція privacy/terms на `/en/privacy` — окремий майбутній PR, не зараз);
  перемикач може вести на 404 для НЕ-дзеркалених сторінок (`/f/[exportId]`,
  `/styleguide`, `/privacy`) — прийнятний Etap A-ліміт, Footer глобальний.

**3. Визначення мови — Accept-Language on first-visit (вузький matcher) + функціональна cookie + ручний перемикач.**

- _Альтернативи:_ лише ручний перемикач (без auto-detect — гірший perceived-quality
  для EN-переважної половини трафіку); geo-IP (нова залежність/сервіс, не потрібна).
- _Вибір:_ `apps/web/src/middleware.ts`, **matcher обмежений 6 дзеркаленими uk-шляхами**
  (`/`, `/about`, `/soon`, `/templates`, `/templates/:slug`, `/products/:slug`) — НЕ
  глобальний. Якщо cookie `hart_locale` відсутня і перший preferred-language з
  `Accept-Language` починається з `en` (не `uk`) → редірект на `/en`-дзеркало +
  `Set-Cookie hart_locale=en` (functional, `SameSite=Lax`, 1 рік, без PII). Якщо
  редіректу не сталося — `hart_locale=uk` теж ставиться (щоб не парсити header на
  кожному request). Перемикач (LocaleSwitcher, Footer, 44px tap-target) завжди
  перезаписує cookie на явний вибір користувача.
- _Обґрунтування:_ **Критичний ризик CI** — Playwright headless Chromium без
  `use.locale` шле `Accept-Language` системи раннера (типово `en-US` на GH Actions
  Ubuntu) → auto-redirect зламав би ВСІ наявні uk e2e-тести. Мітигація: `playwright.config.ts`
  `use.locale = "uk-UA"` (явний дефолт для контексту тестів — узгоджено з «наявні e2e
  зелені»); окремий новий e2e-файл перевіряє редірект через `test.use({ locale: "en-US" })`.
  Вузький matcher (не весь сайт) обмежує blast radius авто-редіректу лише
  дзеркаленими сторінками.
- _Наслідки:_ (+) EN-трафік з першого візиту бачить рідну мову; cookie
  функціональна (не аналітична) — узгоджується з ADR-006/ADR-032 GDPR-принципами.
  (−) middleware — нова інфраструктурна точка (малий, чистий файл, без залежностей);
  `docs/09_STAGING_PREFLIGHT.md`/`docs/08_DEPLOYMENT.md` не потребують змін (middleware
  запускається в тому самому Next.js runtime). `/privacy` §2 «Без трекінг-cookies»
  оновлюється текстом про цю ЄДИНУ функціональну cookie (не аналітичну, не трекінг).

**4. Словники — `apps/web/src/i18n/dictionaries.ts`, типізовані ключі, namespace на зону.**

- _Альтернативи:_ окремий файл-словник на кожну зону (`home.ts`, `about.ts`,
  `catalog.ts`, ...) замість одного `dictionaries.ts` з namespace-ами всередині
  — менше git-конфліктів при паралельній розробці кількох зон, але важче
  звірити повноту проти `i18n-inventory.md` (10+ файлів замість одного місця
  правди); дублювати DB-контент (`template.nameUk`/`nameEn`) у словнику теж
  (замість читання напряму з API) — відхилено, порушує «одне джерело істини
  для даних» (CLAUDE.md §3), API вже повертає обидва варіанти напряму.
- _Вибір:_ один файл, namespace-и `common` (footer/site-links/switcher), `home`,
  `about`, `soon`, `catalog` (+ `templateCard`/`productCard`), `templateDetail`,
  `productDetail`, `exportFlow`, `og`. DB-контент (`template.nameUk`/`nameEn`,
  `descriptionUk`/`descriptionEn`) — читається напряму з API-відповіді за
  `locale`, НЕ дублюється у словнику (single source of truth — `packages/db`).
  `products.name`/`description` — **не має EN-поля** (перевірено schema.ts): на
  `/en/products/[slug]` показується те саме UA-значення для DB-контенту, тоді як
  вся статична обгортка (breadcrumb, «not found», підписи) — англійською. Явно
  занесено в «Опитування» PR — чи додавати `name_en`/`description_en` міграцією
  (CLAUDE.md §6 — потребує explicit-інструкції, якої в цьому run'і нема).
- _Обґрунтування:_ uk-значення словника мають бути **byte-identical** до наявних
  hardcoded рядків (вимога «uk-URL незмінні» = і візуально незмінні, не лише
  URL-шлях) — перевіряється тим, що наявні e2e (що асертують конкретний UA-текст)
  лишаються зеленими без модифікацій.
- _Наслідки:_ (+) один файл — легко звірити повноту проти
  `docs/promts/inputs/i18n-inventory.md`; типізовані ключі ловлять typo на
  compile-time. (−) файл виросте при Etap B (студії) — прийнятно, namespace
  ізолює зростання.

**5. Межа Etap A / Etap B — студії залишаються НЕТОРКНУТИМИ.**

- _Альтернативи:_ частково перекласти студії (лише текстові JSX-лейбли, БЕЗ
  AutoForm `.describe()`-метаданих і Zod-повідомлень) — відхилено: розмиває
  чіткий handoff-пункт для Registry-міграції (Run 7), і `.describe()`
  метадані все одно підуть під нову `TemplateDefinition`-схему, тобто
  часткова робота була б викинута; НЕ готувати dictionary-ready `locale`-prop
  на `export-button.tsx`/`post-export-donate-nudge.tsx` зараз (повністю
  відкласти до Etap B) — відхилено, бо ці 2 компоненти генеричні (не
  прив'язані до конкретного шаблону), підготовка backward-compatible
  optional-prop практично безкоштовна і закриває частину майбутньої роботи
  заздалегідь.
- _Вибір:_ `*-studio.tsx` × 6 (AutoForm-лейбли, Zod-повідомлення) — **нуль diff**.
  `template-studio.tsx` (спільний shell, НЕ per-template) і `export-button.tsx` /
  `post-export-donate-nudge.tsx` отримують опційний `locale` prop (default `"uk"`,
  **backward-compatible**, наявні call-сайти в 6 студіях НЕ оновлюються цим PR) —
  дає dictionary-ready компонент, готовий для Etap B, але на живих `/en/templates/[slug]`
  і `/en/products/[slug]` кнопка експорту сьогодні лишається українською (студія її
  рендерить із дефолтним locale). Цей компроміс — свідомий, задокументований у PR.
- _Обґрунтування:_ промпт явно забороняє чіпати студії («СВІДОМО не чіпає
  студії/форми/валідацію — вони підуть етапом B ПІСЛЯ Registry»); `template-studio.tsx`
  і `export-button.tsx` — генерична інфраструктура без AutoForm/`.describe()`/Zod
  прив'язки до конкретного шаблону, тому підготовка (без wiring) не суперечить
  межі.
- _Наслідки:_ (+) нуль ризику для Registry-міграції (Run 7); чіткий handoff-пункт
  для Etap B. (−) `/en/templates/[slug]` і `/en/products/[slug]` — **частково
  перекладені сторінки** (header/breadcrumb EN, сама студія всередині — UA) — це
  свідомий, задокументований стан Etap A, не баг. **Consequence для Run 7:**
  `TemplateDefinition` (ADR-033) має передбачити локалізовані label-метадані —
  занести окремим пунктом у наступний запуск `master-registry-track.md`.

**6. Мова PDF/креслень — відкладено, поза Etap A.**

- _Альтернативи:_ локалізувати підписи PDF зараз через мовний параметр у
  CadQuery-генераторі — відхилено: суттєва робота у Python-worker'і, вимагає
  нових снапшот-тестів і ризикує детермінізмом байт-у-байт (CLAUDE.md §2.4),
  непропорційно для Etap A; client-side SVG/overlay поверх готового PDF
  (накласти перекладений текст без зміни worker'а) — відхилено: крихко,
  підписи стають нередагованими шаром поверх растру, і фактичний вміст файлу
  (той, що йде на верстат) лишається українським — оверлей був би оманливим
  для користувача.
- _Вибір:_ PDF-генерація (`workers/cad/flatcraft_cad/export/pdf.py`) лишається
  українською. Не входить у жоден Etap цього ADR.
- _Обґрунтування:_ ISO/EN ISO 7200-креслення (CLAUDE.md §7) значною мірою
  мовонезалежні (символи, позначення); зміна мови PDF — Python-worker, окрема
  вертикаль з власними снапшот-тестами (детермінізм — інваріант CLAUDE.md §2.4),
  не рядкова заміна.
- _Наслідки:_ (−) EN-користувач після export отримує UA-підписану PDF — відомий
  gap, **«Опитування» PR**: чи потрібен окремий тікет у T2/T4 (`docs/02_ROADMAP.md`)
  для EN PDF після Registry (де снапшот-інфраструктура вже буде змінюватись).

**7. hreflang/alternates + sitemap — follow-up (2026-07-18, Стадія 3 зауваження зони D).**

- _Контекст:_ Незалежне рев'ю `agy` (Master Run 8, Стадія 3, PR #80) виявило,
  що `i18n-inventory.md` (зона 4) явно вказував прогалину — «hreflang/alternates
  відсутні, ADR-037 має закрити» — а сам ADR цього не робив. Follow-up PR
  закриває gap без зміни рішень 1-6.
- _Альтернативи:_ покластися лише на `sitemap.xml` без `<link rel="alternate">`
  у кожній сторінці — відхилено, Google явно рекомендує обидва канали
  одночасно (сторінка — основний сигнал, sitemap — доповнення для великих
  сайтів); окремий `[locale]`-route-group з централізованою alternates-логікою
  замість per-page `metadata`/`generateMetadata` — відхилено, означало б
  переписати routing (рішення 2 вже відхилило єдиний `[locale]`-сегмент).
- _Вибір:_ `apps/web/src/i18n/hreflang.ts` — `localeAlternates(locale, ukPath,
enPath)` (загальний випадок, напр. `/privacy`+`/privacy/en`) і
  `mirroredAlternates(locale, ukPath)` (зручний варіант для `/en/*`-дзеркал,
  EN-шлях виводиться через наявний `toEnPath`). Кожна з 16 локалізованих
  сторінок (8 uk + 8 en: `/`, `/about`, `/soon`, `/templates`,
  `/templates/[slug]`, `/products/[slug]`, `/privacy`, `/terms`) отримує
  `alternates: {canonical, languages: {uk, en, "x-default": uk}}`. Новий
  `app/sitemap.ts` (Next.js convention) додає ті самі reciprocal alternates
  на рівні sitemap-запису для кожного uk/en URL (включно з динамічними
  `/templates/[slug]`, `/products/[slug]` — slug з `fetchPublishedTemplates`/
  `fetchPublishedProducts`). `/f/[exportId]` — свідомо ПОЗА scope (private
  noindex QR-посилання, ADR-032 §feedback, не публічний контент).
- _Обґрунтування:_ `x-default` = uk-шлях — узгоджено з `DEFAULT_LOCALE` (§2);
  `canonical` — сама поточна локаль (кожна мовна версія канонічна сама на
  себе, hreflang зв'язує еквіваленти, не позначає дублікат).
- _Наслідки:_ (+) коректний SEO-сигнал для двомовного контенту, замикає
  прогалину з inventory. (−) 16 файлів торкнуто (лише додавання одного поля
  `alternates` у наявний `metadata`-об'єкт, без структурних змін); sitemap
  робить 2 API-виклики (templates/products) при кожному crawl-запиті
  `/sitemap.xml` (Next кешує за замовчуванням, окремого TTL не додавали —
  прийнятний trade-off для розміру каталогу MVP).

**Наслідки (загальні):**

- Нові файли: `apps/web/src/i18n/{locale.ts,dictionaries.ts,routes.ts}`,
  `apps/web/src/middleware.ts`, `apps/web/src/components/locale-switcher.tsx`,
  6 нових `app/en/**/page.tsx`, `app/en/opengraph-image.tsx`.
  Існуючі uk-файли рефакторяться на споживання словника (текст byte-identical).
- `playwright.config.ts` отримує `use.locale = "uk-UA"` — захист наявних e2e від
  Accept-Language-редіректу; новий тест перевіряє EN-гілку явним context-override.
- `/privacy` + `/privacy/en` §2 оновлюються (згадка функціональної `hart_locale`
  cookie).
- Registry-контракт (ADR-033/Run 7) отримує consequence-пункт про локалізовані
  label-метадані в `TemplateDefinition`.

**Альтернативи (для рішення загалом):** повна i18n одним PR разом зі студіями —
відхилено (промпт явно розділяє Etap A/B, ризик потонути в Registry-міграції
одночасно з i18n); відкласти EN до ПІСЛЯ Registry повністю — відхилено (телеметрія
вже показує попит, `/privacy`-прецедент і Registry — незалежні вертикалі).

## ADR-038: Repo visibility → private (MIT лишається на роздані знімки)

**Статус:** Accepted (2026-08-11, Master Run 14 Стадія 2). Виконання — крок D.1
`docs/19_A8_PREFLIGHT.md` (мануальний, issue #78); до його виконання репозиторій
фактично `PUBLIC` (`gh repo view` на 2026-08-11: `{"visibility":"PUBLIC"}`).

**Контекст:** Рішення Q1 (`docs/19` §0.2), джерело — аналіз 2026-07-14 і черга T5 п.1
(`docs/02_ROADMAP.md`). Мета — **не пускати комерційне використання майбутніх
напрацювань**: платформа неприбуткова, без юрособи, і поки код відкритий, будь-хто
може підняти платний клон швидше, ніж автор доведе свій до launch.

До цього рішення додався **технічний блокер, який сам по собі достатній**: self-hosted
runner на публічному репозиторії означає, що PR із чужого форку виконує довільний код на
домашній машині yurii (`docs/19` §0.3, жорстка залежність «runner тільки після private»).
Без private неможливий саме **self-hosted runner** (крок D.2 `docs/19`) — і лише він.
Решта треку A8 від visibility не залежить: ADR-039 у власній назві розділяє «оракули в
CI, агенти на залізі», а агент на A8 раннером не є — чужих PR він не виконує і в CI не
входить.

> **Виправлено 2026-09-17** за рішенням yurii «зараз лише мультиагентне середовище на
> A8» (`docs/20_OPEN_DECISIONS.md`, OQ-30). Попереднє формулювання — «Без private весь
> трек A8 (ADR-039) неможливий у безпечному вигляді» — узагальнювало на весь трек
> аргумент, справедливий лише для D.2. Воно спростоване власною роботою проєкту:
> **Стадія 0 і крок 0 Стадії 1 виконані на публічному репозиторії** (2026-09-15…17,
> PR #109 і #110). Доки той рядок стояв, наступний читач ADR-038 робив висновок, що
> Стадія 1 заблокована до переводу репозиторію в private — тобто зупинявся перед
> роботою, яка вже виконується.

Поточний стан, перевірений: `LICENSE` (MIT) у корені; `README.md:6,15,137,157`; UI-рядки
`apps/web/src/i18n/dictionaries.ts:214,242` (uk) і `:390,418` (en) — бейдж «Open Source ·
MIT» у trust-row і картка «Open Source MIT»; принцип CLAUDE.md §2.6 «Open Source MIT з
першого коміту».

**Рішення:** перевести `stjurik/flatcraft` у **private**. MIT-ліцензія на вже роздані
знімки НЕ відкликається (юридично неможливо) — файл `LICENSE` лишається в репозиторії
для всіх комітів, зроблених до перемикання. Приватність захищає **майбутнє**, не минуле.

**Альтернатива (розглянута і відхилена): лишити public і змінити ліцензію на
AGPL-3.0 / PolyForm Noncommercial.**

- _Чому відхилено (три причини, кожна самостійно достатня):_
  1. **Не досягає мети.** Зміна ліцензії так само не відкликає MIT на вже роздані
     знімки — той самий обмежувач, що й у private-варіанта. Різниця лише в тому, що
     public+copyleft лишає весь МАЙБУТНІЙ код видимим, тобто мету «не пускати
     комерційне використання напрацювань» він досягає загрозою позову, а не механікою.
  2. **Немає кому виконувати загрозу.** Enforcement copyleft-ліцензії соло-розробником
     без юрособи (CLAUDE.md §1) — теорія. Ліцензія, яку ніхто не може захистити в суді,
     на практиці дорівнює MIT з довшим текстом.
  3. **Не знімає технічний блокер.** Self-hosted runner на public-репо лишається
     виконанням чужого коду на домашній машині незалежно від ліцензії (`docs/19` §0.3).
- _Що з цього лишається чинним:_ якщо після публічного launch з'явиться потреба
  повернути відкритість (contributors, довіра), правильний хід — re-open ПІД
  явно обраною ліцензією, окремим ADR, а не відкат цього рішення «мовчки».

**Наслідки:**

- **(−) R-07 (`docs/04_RISKS.md:144`) слабшає.** Mitigation 1 «Open Source MIT →
  community може підхопити» перестає діяти для нового коду: якщо yurii вибуває,
  приватний репозиторій ніхто не підхопить. **Компенсація (обов'язкова, входить у
  scope A8-run'у, `docs/19` §6):** щоденний `git clone --mirror` репозиторію + копія
  pg_dump на A8, зберігання поза єдиним хостом. Це знижує ризик «проєкт зник разом з
  акаунтом», але не відновлює «спільнота підхопить» — це свідома плата за мету.
- **(−) GitHub Actions перестають бути безлімітними.** На публічному репо хвилини на
  стандартних раннерах не тарифікуються; на приватному діє місячна квота плану.
  **Виміряна вартість (інспекція §G, 3 останні PR):** #103 → 18 billed-хв, #101 → 16,
  #99 → 15; середнє **16.3 billed-хв/PR** (wall-clock 10.0 хв/PR). Конкретна квота
  акаунта **НЕ ПЕРЕВІРЕНА**: `gh api /users/stjurik/settings/billing/actions` повертає
  `404` (потрібен OAuth-scope `user`), `gh api user --jq .plan.name` → `null`. За
  документованими тарифами GitHub це 2000 хв/міс (Free) або 3000 хв/міс (Pro), що дає
  **≈122 або ≈184 повних CI-прогони на місяць** при виміряних 16.3 хв. Навіть нижня
  оцінка кратно перевищує поточний темп (4 змерджені PR за 2026-08-05…08-11).
  → Мануальний крок yurii: подивитись план і фактичну квоту в Settings → Billing
  (issue #78). Число з промпту цього run'у («ліміт 2000 хв/міс») у репозиторії
  **не підтверджене** — див. розділ «Розбіжності» у PR.
- **(−) Оцінка 25–40 хв/PR, що фігурувала як обґрунтування self-hosted раннера,
  спростована виміром** (16.3). Economics-аргумент «переносимо CI, бо хвилин не
  вистачить» слабкий; чинним лишається інший аргумент ADR-039 §1 — перенос **важких**
  job (Q2) заради швидкості й e2e-стабільності, а не заради квоти.
- **(+) Технічний блокер знято:** після D.1 можна реєструвати runner (D.2).
- **(=) Deploy не ламається.** `infra/ansible/group_vars/all.yml` використовує SSH
  (`git@github.com:…`), read-only deploy key вже створений (`docs/08` §1.5), deploy
  keys працюють на private однаково; образи тягнуться автентифіковано (`docker login
ghcr.io` під `vault_ghcr_token`). Факт зафіксовано у `docs/19` §D.0 — **перевірка D.0
  блокує D.1** і лишається мануальним кроком, а не припущенням.
- **Правки, які тягне це рішення** (виконуються ОКРЕМИМИ run'ами, не цим):
  1. `README.md` (рядки 6, 15, 137, 157) — бейдж MIT, «open source (MIT)», секція
     «Ласкаво просимо PR-и», посилання на LICENSE: переформулювати як «MIT до
     `<дата перемикання>`; репозиторій приватний, зовнішні PR не приймаються».
  2. `apps/web/src/i18n/dictionaries.ts` — `trustOpenSource` (uk :214 / en :390) і
     картка «Open Source MIT» (uk :242 / en :418): trust-row не має стверджувати
     неправду про поточний стан. Це **код**, тому поза scope docs-run'у.
  3. `CLAUDE.md` §2.6 «Open Source MIT з першого коміту» — **цей run НЕ змінює**:
     §2 «Принципи розробки» заморожено умовою «явної згоди yurii» цього run'у
     (byte-identical). Зміна принципу — рішення yurii окремим кроком; занесено в
     issue #78. Формально до цієї правки §2.6 і ADR-038 суперечать один одному, і
     джерелом істини є ADR (пізніше рішення), а не §2.6.
  4. `docs/04_RISKS.md` R-07 — mitigation 1 переписати на бекап-компенсацію.

**Альтернативи:** «private з подальшим re-open після launch» (варіант 3 з T5 п.1) —
не відхилено, а **відкладено**: воно не суперечить цьому ADR і приймається окремо після
launch, коли буде видно, чи є з ким ділити код. «Лишити public і не робити A8» —
відхилено: це відмова від усього треку автономної розробки, для якого і робиться
Master Run 14.

---

## ADR-039: Автономне середовище розробки на A8 — оракули в CI, агенти на залізі

**Статус:** Accepted (2026-08-11, Master Run 14 Стадія 2). Реалізація — окремий
master-run (`docs/promts/master-a8-transition.md` — **ще не написаний**, `docs/19` §6);
цей ADR фіксує контракт середовища, не його код.

**Контекст:** Цільова модель, сформульована yurii 2026-08-07: «Ми розгортаємо
середовище автономної розробки. Потужний агент-оркестратор веде реалізацію
затвердженого плану, дешевші агенти виконують задачі. Вхід для розвитку — три джерела:
напрямок, який задає yurii; аналітика платформи; зворотний зв'язок користувачів і
виробництва. yurii відповідає на концептуальні питання і приймає готовий функціонал
очима.»

Вхідні дані — інспекція `docs/promts/inputs/inspection-2026-08.md` (Стадія 1, PR #104).
Чотири її висновки прямо формують це рішення:

1. **Клас розриву «код + тест, 0 продакшн-викликів»** (§A): `validateHoles` (issue #78,
   2026-07-21), `validateSheet` (`packages/cad-engine/src/validators/sheet.ts:20,39-46`,
   0 викликів поза власним тестом), §7 п.5 «CadQuery `isValid`» — механізму немає в
   кодовій базі взагалі. Зелений тест у цих випадках **не доводить enforcement**.
2. **Локальний headless-прогін не має жодного механічного deny** (§C.2):
   `.claude/settings.json` (трекований, 37 записів) містить лише `permissions.allow`;
   ключа `deny` немає. Увесь реальний захист живе в `.github/workflows/ai-fix.yml:62-81`
   (19 записів `deny` = 8 файлових цілей парою `Edit`+`Write` + 3 Bash-патерни) + `tools/scripts/check-forbidden-paths.sh:19-26` (8 патернів).
3. **`agy`/Gemini систематично вигадує деталі**: `docs/promts/inputs/agy-stats.md` —
   3 записи, у кожному ≥1 «вигаданий факт» (2, 1, 1), жодного разу 0.
4. **Історія п'яти падінь тріажу** (`docs/13_PROGRESS_LOG.md:13`, прогони
   `29695180231`, `29695927414`, `30558791848`, `30563391403`, `30612966665`):
   недетермінований агент може падати мовчки і зелено, а чотири правдоподібні гіпотези
   з'їдають тиждень. Детермінований крок такого класу відмов не має.

Рішення Q1–Q13 (`docs/19` §0.2) — вхід, не предмет перегляду.

**Рішення** (вісім складових):

**1. Лінія розділу: GitHub Actions = детерміновані оракули, A8 = недетерміновані агенти.**

- _Альтернативи:_ усе в Actions (статус-кво ADR-035); усе на A8 (включно з CI).
- _Вибір:_ **детермінований крок ніколи не виконує агент, недетермінований крок ніколи
  не є гейтом.** У GitHub Actions лишаються 10 job'ів `ci.yml`, `deploy-staging.yml`,
  `release.yml` — все, що має відтворюваний вихід. На A8 живуть агенти (планування,
  імплементація, рев'ю) — усе, що дає різний вихід на однаковому вході.
- _Обґрунтування:_ інспекція §B показує, що кожен оракул має точну межу
  («доводить / НЕ доводить»); межу можна перевірити тільки якщо оракул детермінований.
  Історія §4 контексту — ціна змішування: агент у CI падав так, що job був зеленим
  (`30616535686` — перший зелений тріаж узагалі), а стан issue не змінювався.
- _Наслідки:_ (+) при червоному CI завжди зрозуміло, що саме зламано. (−) два
  середовища замість одного; перенос важких job на self-hosted (Q2) — окремий PR.

**2. Ізоляція замість підтверджень.**

- _Альтернативи:_ інтерактивні підтвердження (не працюють без людини); allowlist без
  ізоляції (статус-кво `docs/16` §2 — інспекція §C.2 довела, що він порожній).
- _Вибір:_ агент працює **у контейнері**, під користувачем `agent` (без sudo, `docs/19`
  §B.1), у **власному git-worktree на задачу**, з **allowlist вихідної мережі**.
  `--dangerously-skip-permissions` дозволений **ЛИШЕ всередині контейнера** (Q10) і
  заборонений на хості й на робочій машині yurii.
- _Обґрунтування:_ підтвердження — механізм для людини поруч; коли її немає, вони або
  блокують роботу, або їх знімають цілком. Ізоляція обмежує **наслідки** помилки замість
  того, щоб намагатись її не допустити. Worktree на задачу — уже перевірений патерн
  (`docs/16` §4) і пряма реакція на 2 інциденти самовільного запису `agy` (Master Run 8).
- _Інваріант (не побажання — умова існування середовища), джерело `docs/19` §7:_
  **на A8 НЕМАЄ пароля Ansible-vault, НЕМАЄ SSH-ключа до Mirohost, НЕМАЄ GHCR-токена на
  запис.** Тому `deploy-staging.yml` і `release.yml` **лишаються на GitHub-hosted**
  раннерах назавжди в межах цього ADR. Агент не деплоїть — деплоїть CI після merge.
  Порушення цього рядка = компрометація домашньої машини дорівнює компрометації prod.
- _Наслідки:_ (+) найгірший наслідок збою агента — зіпсований worktree, не зіпсований
  prod. (−) контейнер треба збирати й підтримувати; частина задач (перевірка деплою)
  агенту недоступна принципово.

**3. Оркестратор — тонкий детермінований супервізор, стан у git і черзі на диску.**

- _Альтернативи:_ довга сесія-«менеджер», що тримає план у контексті; Actions-джоба як
  двигун (відхилено ще на Q6).
- _Вибір (Q13):_ демон-супервізор без LLM усередині: бере задачу з черги на диску,
  створює worktree, запускає **свіжу сесію на задачу**, класифікує вихід (складова 4),
  пише журнал, повторює. **Стан ніколи не живе в контексті моделі** — лише в git
  (гілки, PR) і файлах черги.
- _Обґрунтування:_ довга сесія коштує дорого (>150k контексту на кожен наступний крок)
  і втрачає весь стан при падінні; свіжа сесія на задачу має фіксовану вартість входу і
  відновлюється перезапуском. Детермінований супервізор сам є оракулом (складова 1).
- _Наслідки:_ (+) падіння агента = втрата однієї задачі, не всього прогону; вартість
  прогнозована. (−) задачі мають бути сформульовані так, щоб виконуватись без пам'яті
  про попередні — це вимога до беклогу (складова 8, «покриття оракулами»).

**4. Класифікатор виходу — три класи, три реакції.**

| Клас                | Сигнатура (джерело)                                                                                                                                                                                                                                                                                                                       | Реакція                                                                                                                                                                                                                                                                                                                     |
| ------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Автентифікація**  | `Failed to authenticate. API Error: 401 Invalid bearer token`, `"api_error_status": 401`, `num_turns: 1`, `total_cost_usd: 0`, миттєвий `is_error` (`docs/03` ADR-035, `docs/17` §9, `docs/13:13` — 5 прогонів 2026-07)                                                                                                                   | **STOP усієї черги** + повідомлення в `#інциденти`. Потрібен інтерактивний логін (`claude setup-token`) — автоматика тут неможлива за визначенням.                                                                                                                                                                          |
| **Квота**           | **Бачено тричі** (`runs.log` A8: 15.11, 17.11 двічі; дослівно — hart-inbox #14, 19.11): `rc=1`, JSON-результат CLI з `terminal_reason: "api_error"` і `api_error_status: 429` (`subtype` там `success` — на нього не спираємось). До листопада 2026 сигнатури не було: гіпотезу «квота» спростовано 2026-07-30 (Session 62%, Weekly 24%). | Клас `quota` (`a8-tick-logic.sh`, #331 і доробка): дерево й порожню гілку прибрано, задача — назад у чергу, у падіння поспіль не рахується; пауза всієї черги `a8_quota_cooldown_s` (5 год — припущення, не вимір); третій 429 поспіль — STOP із причиною. Запис у `#інциденти` — історія: сигнал — STOP і `a8-ctl status`. |
| **Інше (реальний)** | усе, що не підпало під два попередні                                                                                                                                                                                                                                                                                                      | задача → `failed`, повний журнал на диск, наступна задача з черги; три `failed` поспіль → пауза черги.                                                                                                                                                                                                                      |

- _Обґрунтування і головне застереження:_ 401 має **дослівну** сигнатуру з реальних
  логів — її можна матчити рядком. Квотної сигнатури в проєкті не існує, і **вигадати
  її було б рівно тією помилкою, проти якої написаний CLAUDE.md §0 п.3**. Тому
  класифікатор будується як «дві відомі сигнатури + все інше», а не як три рівноправні
  гілки: невідоме падіння за замовчуванням іде в `failed`, а не в «мабуть, квота».
- _Наслідки:_ (+) найдорожчий історичний клас відмов (401, тиждень простою) ловиться
  першим же матчем. (−) до першого реального вичерпання квоти агент трактуватиме його як
  `failed` і зупинить чергу після трьох поспіль — прийнятна поведінка (безпечна сторона).
  **Обов'язок:** коли квотне падіння станеться вперше — дослівний текст із журналу
  заноситься сюди, у цю таблицю, тим самим механізмом, яким сюди потрапив 401.
  _Виконано 2026-11-22 (іменна згода yurii): рядок «Квота» вище — три бачені 429, клас
  `quota` у класифікаторі._

**5. Два квотні пули: Claude — write, `agy`/Gemini — read-only.**

- _Альтернативи:_ один пул (Claude на все) — упирається у вікно квоти; рівноправні пули
  (Gemini теж пише) — відхилено даними.
- _Вибір:_ **Claude** виконує всі write-роботи (код, PR, правки доків). **`agy`/Gemini**
  — лише read-only: тріаж, незалежне рев'ю, інвентаризації; і той самий read-only
  резерв, коли Claude-вікно вичерпане. Вихід `agy` пишеться **тільки** у
  `docs/promts/inputs/**` і **завжди** перевіряється Claude або yurii перед тим, як
  стати підставою для дії.
- _Обґрунтування (кількісне):_ `agy-stats.md` — 3/3 виклики з ≥1 вигаданим фактом
  (2, 1, 1). Три точки — мало для статистики, але напрямок консистентний і збігається з
  2 інцидентами самовільного запису (Master Run 8, `docs/17` §9). Модель, яка
  систематично додає неіснуючі деталі, придатна як **джерело гіпотез** і непридатна як
  джерело фактів без верифікації. Водночас саме незалежність вендора робить її цінною в
  рев'ю (ADR-036 §3: «розбіжність двох моделей цінніша за їхню згоду»).
- _Передумова, ще не виконана:_ спосіб логіна `agy` на headless-машині НЕ ПЕРЕВІРЕНО
  (`docs/19` §D.4, три варіанти). Доки D.4 не закритий, Gemini-пулу на A8 немає, і
  резерв при вичерпаній Claude-квоті = пауза (складова 4).
- _Наслідки:_ (+) дешевий пул закриває найдорожчий за обсягом клас робіт (читання).
  (−) кожен `agy`-вихід потребує верифікатора → економія менша за номінальну.

**6. Протокол питань до yurii — два класи, обов'язкові поля, бюджет.**

- _Клас A (незворотне або зміна контракту):_ **дефолту немає**, агент чекає скільки
  треба. Канал `#питання-блокуючі`. Сюди належить усе з переліку виключень ADR-040 §2 і
  все, що змінює CLAUDE.md §0/§2/§7 або ADR.
- _Клас B (оборотне):_ є ★рекомендація і дефолт, **таймер 6–12 год** (Q7); мовчання =
  застосування дефолту, факт застосування записується в журнал і в добовий дайджест.
  Канал `#питання-дефолт`.
- _Обов'язкові поля будь-якого питання (шість):_ **питання / варіанти / наслідок
  кожного варіанта / ★рекомендація / дефолт-при-мовчанні / оборотність**. Питання, у
  якому хоч одне поле порожнє, **не відправляється** — супервізор відхиляє його як
  невалідне і повертає агенту. Це механічна перевірка, не побажання.
- _Бюджет:_ **не більше 3 питань на задачу і 10 на добу** сумарно. Перевищення = задача
  зупиняється зі звітом «потрібне уточнення постановки», бо потік дрібних питань шкодить
  так само, як вигадки (CLAUDE.md §0 п.4).
- _Канали Discord (чотири, `docs/19` §D.6, заводяться через `infra/discord/` IaC,
  ADR-023):_ `#питання-блокуючі`, `#питання-дефолт`, `#на-перевірку` (draft PR +
  посилання на прев'ю + «Як перевірити очима»), `#інциденти` (401, квота, машина впала,
  диск).
- _Наслідки:_ (+) yurii отримує рішення, а не задачі-на-подумати; клас B не блокує
  прогрес. (−) дефолт може виявитись неправильним — саме тому клас B обмежений
  оборотним, і саме тому «скільки дефолтів yurii потім скасував» — метрика (складова 8).
- _Перегляд 2026-11-17 (рішення yurii, та сама згода, що й на CLAUDE.md §0 п.4):_ **канал
  змінено, решта §6 чинна.** Питання класу A — запис `[рішення A]`, класу B —
  `[рішення B → ★ до …]` у приватному hart-inbox з міткою `чекає-yurii`, по одному на питання
  (`docs/promts/orchestrator-autonomy.md` §7.1–7.2). Канали `#питання-блокуючі` /
  `#питання-дефолт` не заводяться; `#на-перевірку` і `#інциденти` — без змін. Класи, шість
  полів і бюджет — як вище.

**7. Запобіжники.**

- **Kill switch** — файл-прапорець на диску A8; супервізор перевіряє його ПЕРЕД кожною
  задачею і зупиняє чергу без завершення поточного PR. Має існувати **до першого
  автономного прогону**, не після (`docs/19` §7 п.5).
- **Денний ліміт задач** (Q9) — конкретне число задає A8-run; перевищення = пауза до
  наступної доби.
- **Журнал кожного прогону на диску**: задача, гілка, worktree, модель, час, клас
  виходу, посилання на PR. Журнал — не лог агента, а структурований запис супервізора
  (агент не пише сам про себе).
- **Три `failed` поспіль → пауза** (складова 4).

**8. Метрики самовдосконалення** (без них ADR-039 — набір намірів):

| Метрика                         | Як рахується                                                                                                        | Навіщо                                                                                                               |
| ------------------------------- | ------------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------- |
| **Покриття оракулами**          | частка задач, приймання яких доведене ПРОГРАМОЮ (тест/скрипт/снапшот), а не твердженням агента                      | пряма реакція на §A інспекції: «зелений тест» ≠ «інваріант enforced». Ціль — щоб частка росла, а не щоб була високою |
| **Якість питань**               | скільки питань класу A yurii позначив як «можна було дефолтом» + скільки дефолтів класу B він потім скасував        | ловить обидва перекоси: агент питає забагато / агент вирішує сам там, де не мав                                      |
| **`agy-stats`**                 | наявний журнал (`docs/promts/inputs/agy-stats.md`), колонка «вигаданих фактів» на виклик                            | кількісна підстава переглядати роль Gemini-пулу (складова 5)                                                         |
| **Правило трьох (пост-мортем)** | клас помилки, що повторився **тричі**, АВТОМАТИЧНО породжує задачу «змінити процес» (ADR / гейт / оракул / правило) | переводить CLAUDE.md §0 п.6 з обіцянки в механізм: третій повтор створює задачу без участі людини                    |

**Наслідки (загальні):**

- `docs/16_AUTONOMOUS_RUNS.md` §1 приводиться до правди цим самим PR (інспекція §C.2).
- Портативні deny-правила у **трекованому** `.claude/settings.json` — обов'язковий
  пункт A8-run'у (`docs/19` §6): без них інваріант «правило, якого немає в git, не
  захищає ніщо» (`docs/19` §7 п.4) лишається порушеним.
- Нові оракули, яких сьогодні немає і які випливають з §A інспекції (кандидати в беклог
  генерального плану, не в цей ADR): import-usage checker (валідатор без виклику в
  пайплайні = червоний CI); guard «`baked-spec.ts` у git = свіжій генерації»;
  test-first proof job (закриває ручний крок 3-bis рев'юера, `docs/17` §9).
- Digest-cron (інспекція §D, §E): механізму планування немає в git узагалі. A8-run
  зобов'язаний або внести його в Ansible/systemd, або зняти «✅» у `docs/11` §11.
- `AGENTS.md` отримує секцію «Середовище автономної розробки (A8)» — цей PR.

**Альтернативи (загальні):** Actions-джоба як двигун агентів (Q6) — відхилено:
6-годинний ліміт job'а, немає стану між прогонами, кожен запуск платний, і саме в цьому
режимі стались 5 падінь тріажу. Хмарний агент-сервіс — відхилено: prod-креденшали й
код у чужому середовищі, ADR-011-логіка (дані ближче до автора) і вартість. Людина в
контурі на кожен крок — це статус-кво, який run і скасовує; він не масштабується
далі одного PR за сесію.

---

## ADR-040: Auto-merge оборотного класу у тестовому режимі

**Статус:** Accepted (2026-08-11, Master Run 14 Стадія 2). Діє **лише поки платформа в
тестовому режимі**; тригер скасування — публічний launch (див. §4).

**Контекст:** Рішення Q11 (`docs/19` §0.2). ADR-036 §5 фіксує «merge будь-якого PR —
лише yurii», і це працювало, поки одиницею роботи був один PR за сесію. Автономне
середовище (ADR-039) генерує PR швидше, ніж yurii встигає їх читати; черга непрочитаних
draft-PR — це той самий простій, лише перекладений на іншу поверхню. Водночас інспекція
§A показує, що «всі оракули зелені» — слабший сигнал, ніж здається: три інваріанти зі
статусом `декларація` пройдуть повний CI зеленим вічно.

**Рішення:**

**1. Оборотний клас визначається ВИКЛЮЧЕННЯМИ, не переліком дозволеного.** Перелік
дозволеного старіє мовчки (новий каталог за замовчуванням стає дозволеним); перелік
виключень старіє голосно. **PR НЕ належить до оборотного класу, якщо його diff
(`git diff --name-only origin/main...HEAD`) зачіпає хоч один із шляхів:**

- `packages/db/src/migrations/**` — міграції БД (незворотні за визначенням);
- `infra/**` — інфраструктура і деплой;
- `.github/workflows/**` — самі оракули (агент не змінює правила, за якими його
  перевіряють);
- `CLAUDE.md` — контракт виконавця;
- `docs/03_DECISIONS.md` — ADR;
- `docs/12_TEMPLATE_CONTRACT.md` — контракт Template Registry;
- `packages/db/src/schema.ts` — схема БД;
- `packages/cad-engine/data/bend-machine-esi.yaml` — bend-матриця, single source of
  truth (CLAUDE.md §13);
- `workers/cad/tests/snapshots/**` — **будь-яка зміна byte/структурних снапшотів
  DXF/PDF**: зміна снапшота означає зміну того, що приймає замовник на виробництві.

**Механізм перевірки вже існує** — `tools/scripts/check-forbidden-paths.sh:19-26`
(8 regex) + `ai-fix.yml:62-81` (19 записів `deny` = 8 файлових цілей парою `Edit`+`Write` + 3 Bash-патерни): його треба перевикористати, а не
писати заново. Звірка списків (перевірено 2026-08-11, не на око):

- **8 із 9 позицій уже покриті** наявними патернами;
- **`packages/cad-engine/data/bend-machine-esi.yaml` у наявному скрипті ВІДСУТНІЙ** —
  його треба **додати** при реалізації auto-merge, інакше bend-матриця опиниться в
  оборотному класі, чого цей ADR не допускає;
- наявний патерн `^\.github/` **ширший** за `.github/workflows/**` — розбіжність на
  користь безпеки, звужувати не треба;
- `docs/12_TEMPLATE_CONTRACT.md` і `packages/db/src/schema.ts` є у скрипті, але їх не
  було у формулюванні промпту Master Run 14 — додані сюди свідомо: контракт реєстру і
  схема БД оборотними не є.

**2. Умови auto-merge — усі три одночасно:**

1. **Усі оракули зелені** — 10 job'ів `ci.yml` без винятків (жодного `continue-on-error`,
   жодного пропущеного job'а);
2. **Вердикт незалежного рев'юера ✅** (ADR-036 §3; рев'юер — не та сесія, що писала код);
3. **Diff поза переліком виключень §1** — перевірка скриптом, не оком.

Невиконання будь-якої умови → звичайний draft PR у `#на-перевірку`, гейт yurii.

**3. Після merge — smoke і авто-відкат:**

deploy на staging → smoke-тест → **червоний smoke = автоматичний `git revert` merge-коміту
і повідомлення в `#інциденти`**. Відкат робиться без питання до yurii: непрацюючий
staging дорожчий за зайвий revert. Добовий **дайджест змердженого** (перелік PR, що
пройшли auto-merge за добу, з посиланнями) — у `#на-перевірку`.

**4. Тригер скасування — умова, не намір.**

Auto-merge **автоматично припиняє діяти в момент публічного launch** (трек T3
`docs/02_ROADMAP.md`, go-live PR за `docs/08` §8). Не «переглянемо перед launch», не
«вирішимо тоді» — прапорець auto-merge вимикається тим самим PR, який робить платформу
публічною, і повернути його можна лише новим ADR. Причина: до launch ціна помилки —
зіпсований staging; після launch — зіпсоване креслення в чужому виробництві (R-01).

**Наслідки:**

- (+) Автономний контур замикається: агент може довести оборотну задачу до `main` без
  людини, і саме це робить середовище ADR-039 корисним, а не просто швидшим генератором
  чернеток.
- (−) **Зелений CI — слабший доказ, ніж виглядає** (інспекція §A: `validateSheet`,
  `validateHoles`, `isValid`). Auto-merge підвищує ціну цього розриву, тому
  import-usage checker (ADR-039, «нові оракули») стає пріоритетним пунктом беклогу, а
  не «колись потім».
- (−) Помилка потрапляє в `main` без читання людиною. Компенсації три: виключення (§1),
  auto-revert (§3), добовий дайджест (§3).
- (=) ADR-036 §5 не скасовується, а **звужується**: «merge — лише yurii» лишається
  чинним для всього, що не є оборотним класом у тестовому режимі. Після launch §5
  повертається в повному обсязі автоматично.

**Альтернативи:** merge усього зеленого (без виключень) — відхилено: міграції й
снапшоти незворотні, а їх «зеленість» нічого не доводить. Лишити статус-кво (усе через
yurii) — відхилено як причина простою, яку і має зняти ADR-039. Auto-merge з
відкладеним вікном (merge через 24 год, якщо yurii не заперечив) — відхилено: створює
ілюзію перевірки й ту саму чергу непрочитаного, лише з таймером.

---

## ADR-041: Критерії переїзду prod з Mirohost MS21 — метрики і пороги (рішення НЕ приймається)

**Статус:** **Proposed** (2026-08-11, Master Run 14 Стадія 2). **Чинним лишається
ADR-011** (Mirohost Cloud MS21). Цей запис не переносить нічого і нікуди — він фіксує
наперед, ЩО вимірюємо і ЯКІ числа зроблять переїзд допустимим.

**Контекст:** Рішення Q4 (`docs/19` §0.2): поріг фіксується числом **до** збору даних —
інакше після кварталу експлуатації A8 будь-який результат виглядатиме як підтвердження
того, у що вже віриш. Трек T5 п.2 (`docs/02_ROADMAP.md`) ставить питання «міні-ПК /
переїзд prod» у залежність від uptime-даних, яких сьогодні немає жодних.

Що вже відомо і не потребує вимірювання: R-11 (`docs/04_RISKS.md:218`) — увесь стек на
одному вузлі, HA немає, RPO до 24 год; ADR-011 обрав MS21 за співвідношенням ціна/
надійність для 10 користувачів/день.

**Рішення: вимірювати A8 протягом ОДНОГО кварталу з дня, коли машина стала робочою
(Checkpoint C зелений, `docs/19` §4), і зафіксувати такі метрики й пороги.**

| #   | Метрика                                                   | Як вимірюється                                                                  | Поріг, за якого переїзд prod на A8 стає ДОПУСТИМИМ       |
| --- | --------------------------------------------------------- | ------------------------------------------------------------------------------- | -------------------------------------------------------- |
| 1   | **Uptime, %** за квартал                                  | healthcheck-cron A8 → `#інциденти` (`docs/19` §6), агрегація по хвилинах        | **≥ 99.5 %** (≤ ~3.3 год недоступності за 90 днів)       |
| 2   | **Кількість відключень живлення**                         | лічильник подій «машина завантажилась без graceful shutdown» (`last -x reboot`) | **≤ 2 за квартал**                                       |
| 3   | **Сумарна тривалість відключень живлення й мережі**       | той самий журнал + фіксація втрати WAN                                          | **≤ 2 год за квартал сумарно**                           |
| 4   | **Час автовідновлення після ребуту** (до зеленого health) | від моменту старту BIOS до відповіді healthcheck                                | **≤ 5 хв, і 100 % ребутів завершились автопідйомом**     |
| 5   | **Throttle під навантаженням**                            | температура/частота CPU під час повного CI-прогону (`sensors`, `cpufreq`)       | **0 подій throttling** протягом кварталу                 |
| 6   | **Вільний диск**                                          | `df -h /` щодня                                                                 | **≥ 30 % вільного** на кінець кварталу, тренд не спадний |

**Переїзд допустимий лише при виконанні ВСІХ шести порогів.** Невиконання будь-якого —
prod лишається на MS21, а квартал вимірювання починається заново після усунення причини.
«Допустимий» ≠ «відбудеться»: це необхідна умова, рішення ухвалюється окремим ADR.

**Наслідки, які НЕ є технічними** (їх не закриє жодна метрика — тому вони перелічені
тут, а не «потім»):

1. **Фізичне розташування даних у Privacy Policy.** ADR-011 уже містить пункт про
   розташування даних; переїзд на домашню машину змінює його на «приватне помешкання у
   <країна>». `/privacy` + `/privacy/en` доведеться оновити, і це заява про обробку
   персональних даних — тобто крок, який потребує юриста (трек T3 п.4), а не правки
   тексту агентом.
2. **GDPR-формулювання.** Домашній хостинг не заборонений, але вимоги до захисту
   (фізичний доступ, шифрування диска, реакція на інцидент) формально ті самі, що до
   дата-центру. Ансибл-роль і UFW їх не закривають — потрібне рішення про шифрування
   диска A8 і про процедуру на випадок фізичного вилучення/крадіжки машини.
3. **R-11 змінює характер, а не величину.** На MS21 ризик — «збій хоста провайдера»
   (компенсується runbook'ом ~30 хв, `docs/08` §5.5). На A8 додається клас, якого в
   MS21 не було: відключення світла, аварія провайдера в квартирі, фізичний доступ
   третіх осіб, від'їзд yurii. Це не «менш надійно», це **інший профіль ризику**, і
   порівнювати їх одним числом uptime некоректно — саме тому метрик шість, а не одна.
4. **Війна.** Це не абстракція для цього проєкту: фізичне розташування єдиного вузла в
   Україні — параметр, який не вимірюється uptime'ом за квартал.

**Що цей ADR НЕ робить:** не приймає рішення про переїзд; не описує план міграції; не
скасовує ADR-011; не змінює нічого в `infra/`. План міграції пишеться тоді (і тільки
тоді), коли всі шість порогів пройдено — інакше це сторінки тексту про подію, якої може
не бути.

**Альтернативи:** приймати рішення зараз, за інтуїцією — відхилено (CLAUDE.md §0 п.3:
здогад, поданий як факт). Писати повний план міграції одразу разом з метриками —
відхилено (Опитування п.3 цього run'у, ★перший варіант): план, написаний за квартал до
рішення, застаріє швидше, ніж знадобиться. Не вимірювати взагалі й лишити T5 п.2
відкритим — відхилено: питання не зникає, а без метрик воно вирішується настроєм.

---

## ADR-042: Пульт розробки — знімок стану середовища, лише читання

**Статус:** Accepted для етапу 1 (2026-09-30: макет v3 затверджено, рішення yurii «1б, 2 так,
3в»); етапи 2–3 — окремими рішеннями (§9). У `docs/03` перенесено 2026-10-04 з чернетки
`docs/promts/inputs/adr-042-pult-rozrobky-draft.md` (#159).

**Рішення yurii 2026-09-30** (#159):

- **Вигляд** — макет v3 («Решта затверджую») з двома правками: прибрано блок «Квоти ШІ:
  скидання»; автоматичні процеси — списком, найчастіші вгорі. Еталон вигляду —
  `docs/promts/inputs/pult-rozrobky-maket-v3.html` (відкривається браузером; дані в ньому —
  приклад станом на 30.09).
- **1б** — хвилі 1–2 (§10) будуються зараз; квоти й A8 (хвилі 3–4) — після кроку 4 треку T5.
- **2 так** — згода перенести ADR-042 у `docs/03` після merge чернетки.
- **3в** — код задач хвиль 1–2 пишуть агенти черги A8, крім задачі 9 (запуск на T470, #165);
  задачі — #161–#166, батьківське #160.
- Опитування чернетки: розклад збору на T470 — відповіді немає, діє дефолт «б» (збір на
  вимогу командою і перед кожним звітом оркестратора); рядок `Merge після: #N` в описі PR —
  відкладено до хвилі 2.

**Контекст:**

1. **Стан розкиданий по чотирьох місцях, а зводить його yurii.**
   - Диск A8: черга, журнал прогонів, kill switch, таймери.
   - GitHub: PR, CI, рецензії, «Черга yurii» #78.
   - T470: лічильник натискань, профіль дозволів.
   - Файли в репо: журнал іспиту `agy-stats.md` + `agy-stats/`, покази квот `agy-quota.md`.

   Щоб скласти картину, yurii пересилає звіти між оркестратором і незалежним
   рецензентом. Оркестратор у кожному звіті вручну пише блок «ЧИСЛА ЗА …». Це ручна
   дія, повторена десятки разів, — за CLAUDE.md §0 п.5 вона має стати механізмом.

2. **Крок 6 треку T5 — «автономія під наглядом».** Нагляд потребує місця, де його
   видно, а не лише текстових звітів.
3. **Частина чисел уже рахується скриптами:** `a8-metrics.sh` (має `--json`),
   `a8-report.sh`, `agy-stats-summary.sh`, `agy-opus-budget.sh`, `review-class.sh`,
   `log-permission-request.sh --count`. Нових обчислень пульт майже не потребує —
   потрібен машиночитаний вивід і одне місце показу.
4. **Уроки, які пульт не має повторити:**
   - «зелений тест ≠ enforced інваріант» (інспекція §A) — панель, що світиться зеленим
     без свіжих даних, є тим самим класом помилки;
   - бекапи, що «працювали» місяцями без жодного відновлення (#139);
   - стан, що живе «на одній машині» (§0 п.5): знімок — похідне від git, диска черги
     й GitHub, а не нове джерело правди.

**Рішення:**

### 1. Три шари: збирач → розділ знімка → віджет

- **Збирач** — bash-скрипт `tools/scripts/dash-<розділ>.sh`, що викликає вже наявні
  скрипти й друкує **один розділ знімка** у JSON. Мова й стиль — як решта
  `tools/scripts`: `set -euo pipefail`, `jq`, тест `dash-<розділ>.test.sh` з
  мутаціями. Файли `tools/scripts/*.test.sh` CI вже ганяє в job «Guard-скрипти» —
  правка `.github/` не потрібна. `jq` є і в образі агента A8, у якому ганяються оракули
  задач черги: додано в #171, у контейнері — `jq-1.6` (#160, передумова 3).
- **Розділ знімка** — JSON з однаковою обгорткою (п. 2). `dash-collect.sh` запускає
  збирачі, кожен окремо й з тайм-аутом: збій одного розділу не ламає решту, а сам
  розділ отримує `status: "error"`.
- **Віджет** — функція відображення одного розділу на сторінці
  `tools/dashboard/index.html`. Сторінка — статичний HTML з ванільним JS, без збірки,
  без нових залежностей верхнього рівня (CLAUDE.md §6). Віджети зареєстровано в одному
  об'єкті `WIDGETS[section]`; розділ, для якого віджета ще немає, показується
  загальним видом «ключ — значення». Отже, **новий збирач видно на пульті одразу**,
  а свій віджет він отримує пізніше.

**Новий функціонал = новий збирач + (за потреби) новий віджет.** Решта не змінюється.

### 2. Обгортка розділу

```json
{
  "schema_version": 1,
  "section": "a8",
  "title": "A8 зараз",
  "source": "a8-ro-shell: systemctl list-timers, df",
  "collected_at": "2026-09-30T14:05:12Z",
  "interval_s": 300,
  "status": "ok",
  "origin": "measured",
  "data": {}
}
```

- `status`: `ok` | `stale` | `error` | `not_measured`.
- `origin`: `measured` (виміряно скриптом) | `reading` (показ, переписаний людиною:
  скріншот agy чи `/usage`) | `estimate` (розрахунок, наприклад прогноз витрати квоти).
  На сторінці це тег біля заголовка — як «справжні / приклад» у макеті.
- Схема — `tools/dashboard/snapshot.schema.json`; кожен збирач проходить її в тесті.

### 3. Чесність даних — головний інваріант пульту

1. Розділ, старший за `3 × interval_s`, — `stale`. Перевіряє і збирач, і сторінка під
   час показу (знімок міг лежати годину).
2. Розділ зі статусом, відмінним від `ok`, **ніколи не показується зеленим**: ні
   плитка, ні штамп угорі, ні лічильник «Джерел N з M».
3. Показ квоти після її скидання — `stale`, а залишок далі подається лише як оцінка.
4. Відсутнє число — «НЕ ВИМІРЯНО» з поясненням, де його брати, а не нуль і не прочерк
   без пояснення (як у `a8-metrics.sh`).
5. Розділ, що спирається на прогноз, показує, від яких даних прогноз і за який період.

### 4. Лише читання

- Пульт нічого не змінює: немає форм, кнопок дій, запитів на запис.
- Збирачі на A8 ходять **лише через `a8-ro-shell`**. `a8-report.sh --killswitch-test`
  (тимчасово ставить kill switch) збирачам заборонено; тест перевіряє, що жоден
  збирач цього режиму не викликає.
- **`a8-report.sh` через `a8-ro-shell` не працює взагалі** (рецензія Flash на #159,
  звірено з кодом 2026-09-30). Звіт шле на A8 `cd /tmp && …` і `sudo -u agent bash -c …`
  (`a8-report.sh:68, 114, 124`), а `a8-ro-shell` відхиляє будь-який метасимвол
  (`a8-ro-shell.sh:42`) і пропускає `sudo -n` лише перед `docker`, `iptables`, `ufw`,
  `crontab`, `ls`, `stat` (рядок 56). Тож збирачі хвилі 4 (`dash-a8.sh`, `dash-queue.sh`)
  кличуть через `a8-ro-shell` окремі дозволені дієслова: `systemctl list-timers`,
  `df`, `free`, `sudo -n ls` для черги й прапорця STOP. Чого так не дістати — журнал
  `runs.log` і `a8-guard check`, що читаються від імені `agent`, — показується як
  `not_measured` з поясненням, а не обходиться.
- **Відкрите питання хвилі 4 (клас A, yurii):** щоб бачити журнал і guard, межу доступу
  треба розширити — наприклад, одна фіксована команда на A8, що друкує стан у JSON і
  дозволена `a8-ro-shell` як окреме дієслово. Це правка `infra/` і межі читання, тож лише
  з рішенням yurii перед хвилею 4.
- GitHub — лише читання, наявною автентифікацією `gh` на T470.
- Кнопка STOP (kill switch) — **не в цьому ADR**. Це шлях запису, і він потребує
  окремого рішення: див. етап 2.

### 5. Приватність і секрети

- Знімок живе **поза репо**: `~/hart-pult/` на T470, поруч із `~/hart-logs` і
  `~/hart-wt`. Він не комітиться і не публікується; тест перевіряє, що після збору
  `git status` чистий.
- **Не в `~/.flatcraft/`.** Там на T470 лежать секрети — ключ age, файл з адресою
  сервера staging, бекапи — і профіль оркестратора забороняє цю теку читати й правити
  (`.claude/settings.orchestrator.json`). Сторінка, яку відкривають у браузері, не
  повинна жити поруч із ключами — тим паче якщо на етапі 2 її почнуть віддавати мережею.
- Тест вирізання: у знімку немає IPv4/IPv6-адрес і шаблонів секретів (`ghp_`,
  `github_pat_`, `sk-ant-`, `AGE-SECRET-KEY`, `BEGIN … PRIVATE KEY`). Якщо на машині є
  файл відомої адреси (`~/.flatcraft/leak/origin-host`), знімок не містить жодного його
  рядка — той самий оракул витоку, що в Master Run 16 (`grep -cFf … → 0`); вміст файлу
  ніде не друкується.
- Сторінка не звертається до зовнішніх хостів, крім шрифтів Google Fonts; без них
  працює на системних шрифтах.

### 6. Розділи етапу 1 — як у затвердженому макеті v3

| #   | Розділ                          | Збирач            | Джерело                                                                                                |
| --- | ------------------------------- | ----------------- | ------------------------------------------------------------------------------------------------------ |
| —   | Штамп і «Квоти ШІ»              | `dash-quotas.sh`  | `agy-quota.md`, `agy-opus-budget.sh`, покази `/usage` (п. 8)                                           |
| 1   | Чекає на вас                    | `dash-inbox.sh`   | GitHub (PR, CI), журнал `agy-stats.md` (хто рецензував), чекліст #78                                   |
| 2   | Черга A8 і процеси за розкладом | `dash-queue.sh`   | через `a8-ro-shell`: `sudo -n ls` черги, `systemctl list-timers`; журнал — див. §4; ритми з `docs/02`  |
| 3   | A8 зараз                        | `dash-a8.sh`      | через `a8-ro-shell`: `df`, `free`, `systemctl status`, `sudo -n ls` прапорця STOP; guard — див. §4     |
| 4   | Рецензенти й квоти              | `dash-review.sh`  | `agy-stats-summary.sh`, `agy-opus-budget.sh`, покази `/usage`                                          |
| 5   | Трек T5                         | `dash-t5.sh`      | `a8-metrics.sh --json`, `docs/02`                                                                      |
| 6   | Продукт і процес                | `dash-trend.sh`   | `git log origin/main`: продукт — коміти, що зачіпають `apps/`, `workers/`, `packages/`; процес — решта |
| 7   | Джерела даних                   | `dash-collect.sh` | обгортки всіх розділів                                                                                 |

### 7. Порядок у «Чекає на вас» — правило, а не судження

Затверджений у макеті порядок записується як алгоритм, щоб на кожному знімку він був
однаковий:

1. **Розблоковує інших:** готовий до merge PR, що стоїть першим у ланцюжку.
2. **Має термін:** питання класу B з дефолтом при мовчанні, кроки з датою.
3. **Решта готових до merge:** спершу ланцюжок у його порядку, потім готові PR без
   ланцюжка — з позначкою «ланцюжок не вказано».
4. **Рішення без терміну.**
5. **Ручні кроки** з «Черги yurii» #78.
6. **Чекає не на вас:** CI іде, чекає іншого PR чи рецензії.

Усередині класу — старіше вгорі. Кожен рядок показує, чому він на цьому місці.

Ланцюжок merge збирач бере з опису PR: рядок `Merge після: #N` (нова домовленість,
див. наслідки). Хто рецензував — з журналу `agy-stats.md` + `agy-stats/`: у кожному рядку виклику є
`PR #N`. Ручні кроки й рішення — з чекліста #78 з префіксами `[ручний]` і `[рішення]`.

### 8. Квоти й темп

- **agy.** Залишок і скидання — з `agy-quota.md` і `agy-opus-budget.sh`. Темп — виклики
  групи за останні 7 днів із журналу. Прогноз «на скільки днів вистачить бюджету» —
  `origin: estimate`.
- **Підписка Claude.** `/usage` показує смуги використання лише в інтерактивному
  Claude Code і машиночитаного виводу не має. Тому це **покази**, як і для agy:
  новий файл `docs/promts/inputs/claude-usage.md` (append-only, той самий формат і те
  саме правило в `review-class.sh`, що й для `agy-quota.md`).
  - Темп — різниця двох показів за час між ними.
  - Частка задачі A8 — та різниця, поділена на кількість задач A8 за той самий
    проміжок.
  - Із цієї підписки працюють оркестратор на T470, агенти на A8 і окремі
    сесії-рецензенти; пульт показує їх разом, бо ліміт спільний.

### 9. Етапи

- **Етап 1 (цей ADR):** T470, лише читання, розділи з п. 6. Сторінка відкривається
  як файл: збирач кладе поруч `index.html` і `snapshot.js` (`window.SNAPSHOT = …`),
  тож веб-сервер не потрібен і порт не відкривається.
- **Етап 2 (окреме рішення):** кнопка STOP і доступ з телефона — пульт на A8 лише
  через Tailscale. Для цього на A8 потрібен окремий токен GitHub лише на читання — це
  новий креденшал на машині агентів, тобто рішення класу A.
- **Етап 3:** розділ продукту (Umami, Sentry, фідбек з виробництва), протокол питань
  ADR-039 §6, дайджест у Discord з того самого знімка.

### 10. Порядок побудови етапу 1 (рішення yurii 2026-09-30)

Етап 1 будується хвилями, щоб yurii приймав пульт очима вже після першої, а не наприкінці.
Номери задач — з таблиці «Задачі для беклогу» чернетки. Задачі хвиль 1–2 заведено як issues
(#160): 1 → #161, 8 → #162, 6 → #163, 7 → #164, 9 → #165, 4 → #166; з того моменту
джерело правди тексту задач — вони.

- **Хвиля 1 — тонкий зріз:** задачі 1 → (8, 6) → 7 → 9. Результат: пульт відкривається
  на T470; розділи «Трек T5» і «Продукт і процес» живі, решта — «не підключено», жоден не
  зелений.
- **Хвиля 2 — «Чекає на вас»:** задача 4. Перед нею — рішення про рядок `Merge після: #N`.
- **Хвиля 3 — квоти й рецензенти:** задачі 2, 3. Після кроку 4 треку T5.
- **Хвиля 4 — A8:** задача 5. Після кроку 4 і коли A8 знову в мережі.

**Чому залежність = merge.** Тік A8 створює worktree від свіжого `origin/main` (merge-base
guard), тож задача бачить код попередньої лише після її merge. Наступна задача хвилі
ставиться в чергу, коли попередню змерджено.

**Оракули — без браузера.** Контейнер оракула на A8 (образ `node:22`) і job «Guard-скрипти»
в CI (лише `checkout`) не мають браузерів Playwright. Тому логіка сторінки — чисті функції
в окремому файлі `render.js` під `node --test` (вбудований у Node 22, нова залежність не потрібна), а
вигляд на ширині 400 px перевіряє yurii очима.

**Наслідки:**

- (+) yurii бачить стан одним поглядом, без пересилання звітів. Блок «ЧИСЛА ЗА …» в
  звітах оркестратора замінює посилання на знімок.
- (+) Частина пульту — `--json` у наявних скриптах. Вона знадобиться й дайджесту в
  Discord (етап 3), тобто робиться один раз.
- (+) Завдання добре окреслені, мають програмні оракули і не зачіпають виробничі
  файли — придатні як задачі кроку 6 для агентів A8.
- (−) Нові домовленості: рядок `Merge після: #N` в описі PR і префікси в чеклісті
  #78. Без них порядок «Чекає на вас» неповний: готовий PR без рядка потрапляє в клас 3
  з позначкою «ланцюжок не вказано», навіть якщо насправді він розблоковує інших і
  мав би стояти в класі 1.
- (−) Покази `/usage` — ручна дія yurii. Без свіжого показу квота підписки — `stale`.
- (−) Етап 1 видно лише з T470.
- Чого пульт **не доводить:** що все поза знімком гаразд. Він показує рівно те, що
  зібрали збирачі; розділ «Джерела даних» перелічує, чого він не бачить.

**Альтернативи:**

- **Grafana + Prometheus.** Відкинуто: нова інфраструктура, агенти метрик на машинах,
  нові залежності. Задача — зведення з двох десятків чисел, а не часові ряди.
- **Лише Discord-сповіщення (ADR-039).** Відкинуто як єдиний шлях: сповіщення
  приходять самі (push) і добрі для блокуючих питань, але не дають зведення. Лишаються
  доповненням — на етапі 3 з того самого знімка.
- **Вебзастосунок у `apps/` (Next.js, бекенд, автентифікація).** Відкинуто: бекенд із
  ключами до A8 і GitHub — нова поверхня атаки; змішує внутрішню кухню з продуктом.
- **Сторінка на claude.ai (Artifact).** Відкинуто для живих даних: внутрішній стан
  пішов би на зовнішній сервіс. Для макета — підходить, так і зроблено.

---

## ADR-043: Матеріал у cad-worker: `material_code` передається, K-фактор — за матеріалом

**Статус:** Accepted (2026-10-15). Замінює ADR-018.

**Контекст:** ADR-018 обрізав `material_code` перед cad-worker'ом: матеріал тоді не впливав
ні на валідацію воркера, ні на геометрію. Дві речі це змінили.

1. **#202 — габарит заготовки і відстань отворів від гиба на сервері** (CLAUDE.md §7 п.4).
   Межа отвору залежить від матеріалу (`hole_to_bend_distance.coefficient_by_material` у
   `bend-machine-esi.yaml`), а Python-паритет (ADR-019) без матеріалу або вгадує, або мовчки
   пропускає перевірку. Рішення yurii 2026-10-06 (#202): матеріал передаємо у воркер, межа
   точна, «мінімальний коефіцієнт» не береться.
2. **K-фактор.** 14.10 контрприклади до #241 показали: воркер будує розгортку з K=0.4 для
   всіх матеріалів (`ExportRequest.k_factor` за замовчуванням, API його не передає), а гейт
   експорту тоді рахував K за матеріалом із таблиці — гейт і розгортка розходились. #252
   тимчасово вирівняв гейт до тієї самої константи (`EXPORT_GATE_K_FACTOR = 0.4`,
   `packages/cad-engine/src/validators/export-gate.ts`). §7 і `bend-machine-esi.yaml`
   дають 0.33 для алюмінію, 0.44–0.45 для нержавійки, 0.38 для міді й латуні, 0.42 для
   гарячекатаної сталі, плюс поправку за R/t. Отже, розгортка цих матеріалів має неправильну
   довжину — розрив з §7, а не стиль.

**Рішення:**

1. **API форвардить `material_code` у cad-worker** (`apps/api/src/routes/exports.ts`, без
   `stripMaterialCode`). Рішення yurii 2026-10-06; реалізація — #252 (ланцюжок #238 → #241 →
   #244), у `main` з 2026-10-15.
2. **У воркері `material_code` обов'язковий** (`ExportRequest.material_code: str`). Відсутній →
   422 від схеми; невідомий таблиці → помилка валідації (`HOLE_MATERIAL_COEFFICIENT_MISSING`
   тощо), а не мовчазний пропуск. Рішення Архітектора 2026-10-13: воркер — остання лінія
   оборони (ADR-019), і перевірка, що на відсутньому полі нічого не перевіряє, цю роль не
   виконує. Реалізація — #252.
3. **K-фактор розгортки й гейту — за матеріалом**, однією функцією (таблиця
   `k_factor.default_by_material` + поправка за R/t з `bend-machine-esi.yaml`): розгортка,
   гейт і PDF рахують однаково, константа `EXPORT_GATE_K_FACTOR` зникає. Рішення yurii
   2026-10-14 («1а», #228); реалізація — #246, **ще не зроблена**: до неї гейт і розгортка
   рахують з K=0.4 для всіх матеріалів.

**Наслідки:**

- ✅ Перевірки §7, що залежать від матеріалу, працюють на обох рівнях — API і воркер (ADR-019).
- ✅ Після #246 довжина заготовки з алюмінію, нержавійки, міді, латуні й гарячекатаної сталі
  стане правильною.
- ⚠ **Після #246 байти DXF/PDF реального експорту зміняться** для матеріалів з K ≠ 0.40 (холоднокатана
  й оцинкована сталь — без змін). Креслення, вже видані з K=0.4, не виправити — лише
  перевипустити. Снапшоти в `workers/cad/tests/snapshots/**` лишаються без змін, доки їхні
  тести задають K явно; будь-яка зміна снапшота — лише за згодою yurii (CLAUDE.md §6).
- ⚠ API ↔ cad-worker контракт став ширшим: прямий виклик воркера без `material_code` тепер 422.
  У коді монорепо інших клієнтів воркера, крім API, немає.
- ❌ Поле `k_factor` у `ExportRequest` воркера після #246 зайве для API; прибрати його чи
  лишити для тестів — вирішує задача #246.

**Альтернативи:**

- **Лишити strip ADR-018, межу отвору у воркері брати за мінімальним коефіцієнтом.** Відкинуто
  yurii 2026-10-06: межа стає неточною — воркер пропускає те, що API відхиляє.
- **`material_code` у воркері необов'язковий** (так було в #238). Відкинуто 2026-10-13:
  на відсутньому полі перевірки мовчки пропускались.
- **K=0.4 для всіх матеріалів, виправити текст §7** («1б»). Відкинуто yurii 2026-10-14:
  похибка ≈0.9 мм на гиб для алюмінію t=8 лишилась би у виробництві.

---

_Шаблон нової ADR:_

```
## ADR-NNN: <короткий заголовок>

**Статус:** Proposed | Accepted | Deprecated | Superseded by ADR-MMM (дата)

**Контекст:** Чому виникло питання, які обмеження.

**Рішення:** Що робимо і чому саме так.

**Наслідки:** Плюси, мінуси, що це блокує/відкриває.

**Альтернативи:** Що ще розглядали і чому відкинули.
```

## ADR-044: Контракт A8 для оркестратора — користувач, двері, ідентичність, згода, сторож

**Статус:** Accepted — merge #297, 2026-11-05 (Proposed 2026-11-02; доробка за рецензією #297
того ж дня). Реалізація — етапи S3 (`docs/promts/s3-orchestrator-on-a8.md`). Доповнює ADR-039 (контракт
середовища агента на A8) і ADR-042 (пульт); нічого з них не скасовує. **Перегляд 2026-12-22
(рішення yurii):** крок іде через agy на квоті Google, а не через Claude Code — п.4 і таблиця в п.5.

**Контекст.**

1. **Оркестратор живе на T470 — ноутбуці yurii.** Він працює, лише коли ноутбук увімкнений,
   і з реальними креденшалами yurii поруч (CLAUDE.md §6.2). Рішення yurii 2026-10-20:
   цільовий хост оркестратора — A8, бо A8 увімкнений завжди.
2. **yurii — транспорт між агентами.** За спринт 26.10–01.11 yurii щодня пересилав тексти
   між оркестратором, Архітектором і хмарними сесіями. Критичний шлях стояв, доки хтось не
   запускав сесію, а задачі в чергу A8 ставились вручну через `scp` + `sudo` — тричі
   дублем, що спричинило паузу черги. Рішення yurii 2026-10-31: замкнений цикл «раз на
   добу» — оркестратор на A8 за таймером, Архітектор у хмарі за розкладом, yurii — одне
   вікно на добу.
3. **Ідентичність.** Оркестратор на T470, Архітектор і хмарні сесії пишуть у GitHub від
   одного акаунта — `stjurik`, акаунта yurii. Тому механічно відрізнити згоду yurii на merge
   від тексту агента сьогодні неможливо. Крім того, згадка `@stjurik` від цього ж акаунта
   сповіщення не дає: GitHub не сповіщає про власні дії.
4. **Захист тримався на ручних кроках.** Профіль оркестратора на T470 тижнями не був
   встановлений (`--check`: «НЕ ВСТАНОВЛЕНО»). Це четвертий випадок класу «код є, запускає
   його ніщо» (#285).
5. **A8 вже має двері до черги.** `a8-ctl` (PR-A, #272) — forced-command ключа оркестратора:
   `SSH_ORIGINAL_COMMAND` перекладається в дієслова `a8-queue` (status, enqueue, requeue,
   pause, resume), кожен виклик — рядок у `ctl.log`. Рішення yurii 2026-10-20: `a8-ctl` —
   єдині двері до черги, зокрема й локально.

**Рішення.**

1. **Окремий користувач `orchestrator` на A8.** Без sudo, не в групі `docker` (вона
   рівносильна root), не в групі `agent`, домашня тека 0700. Створює роль
   `infra/ansible/roles/a8`. Роль **явно** ставить `/home/agent` 0750 (`agent:agent`):
   сьогодні межу тримає лише дефолт дистрибутива, а теки черги — 0755 (рецензія #297, F5).
   `verify.yml` перевіряє членство в групах, відсутність sudo і те, що `orchestrator` не
   читає саму `/home/agent`.
2. **Власний клон репозиторію.** Оркестратор працює в `~orchestrator/hart`; тимчасові
   worktree рецензії `~orchestrator/hart-wt/tmp-*` створюють і прибирають двері `agy-call.sh`, а не
   модель (постановка S3, S3b′). Головний клон агента (`/home/agent/hart`) він не
   чіпає взагалі: контейнер агента пише в нього, і git на хості в цьому клоні — це клас #276
   (#290, #291).
3. **Черга — лише через `a8-ctl`, і локально теж.** Механізм ★ — `ssh agent@localhost` з
   окремим ключем оркестратора, якого роль кладе в `authorized_keys` агента лише як
   `restrict,command="/usr/local/bin/a8-ctl"` — тим самим механізмом, що для T470. Ключів
   **два**, кожен окремою змінною ролі: `a8_ctl_pubkey` (T470, лишається для відкату, п.11) і
   `a8_ctl_local_pubkey` (оркестратор на A8); жоден не замінює інший (F3).
   - Чому не `sudo -u agent a8-ctl`: це sudo-правило з довільними аргументами, а `a8-ctl`
     розбирає `SSH_ORIGINAL_COMMAND`. Ще одні двері — ще одна межа, яку треба доводити.
   - Наслідок: у `ctl.log` кожен виклик оркестратора має `via=ssh`. Локальний і віддалений
     шляхи — один механізм, один тест (`a8-queue.test.sh` обома транспортами).
   - Зняття паузи після трьох падінь (`--reset-pause`) лишається адміністратору A8
     (`sudo -u agent`, рішення yurii 2026-10-21); через `a8-ctl` — відмова, як і зараз.
     Штатного шляху для випадку, коли всі три падіння — задачі з комітами (`requeue` таких
     не повертає), сьогодні немає. S3 додає дієслово адміністратора `a8-queue reset-guard`
     (лише `sudo -u agent`): копія `last-results`, скидання лічильника, рядок у `runs.log`.
     До нього — разова ручна правка `last-results` адміністратором, з копією файла.
4. **Крок за таймером, свіжа сесія.** systemd-таймер `orchestrator-step` (кожні 30 хв і
   після завантаження) запускає `orchestrator-step.sh`:
   - `flock` — одночасно лише один крок;
   - `~orchestrator/STOP` чи мітка `STOP` на будь-якому відкритому записі hart-inbox → крок нічого
     не починає;
   - свіжа сесія **agy, на квоті Google** (рішення yurii 2026-12-22; до того — `claude -p`) з
     промптом кроку (`docs/promts/orchestrator-step.md`) і станом у файлах `~orchestrator/state/` та
     в GitHub — ніколи в контексті моделі (ADR-039 §3). **Модель команд не виконує:** до неї
     `orchestrator-step.sh` сам збирає дані дверима в `~orchestrator/input/`; модель читає їх і пише
     в `~orchestrator/outbox/` тексти та план `actions`, один виклик дверей на рядок; після неї крок
     перевіряє кожен рядок плану й сам кличе двері. `state/` пише лише крок, моделі ця тека не видна;
   - agy працює в ізольованому просторі (`orch-agy-jail.sh`, `bwrap`): на читання — клон
     `~orchestrator/hart` і `input/`, на запис — `outbox/` і тимчасова копія `~/.gemini`, яку після
     виклику видалено. Ключа App, ключа `a8-ctl`, логіну Claude Code і процесів хоста всередині немає;
   - тайм-аут кроку; вихід класифікується (ліміт сесії ≠ `failed`, #205);
   - серцебиття — п.8.

   **Крок веде Gemini, тож розбір рецензій Gemini ним — не міжродинна перевірка.** CLAUDE.md §0 п.2
   вимагає, щоб вихід рецензента перевіряв Claude або yurii. Рішення yurii 2026-12-22: на звичайному PR
   твердження рецензентів звіряє сам крок, а на **ризиковому** (`review-class.sh`) — ще й Архітектор
   (Claude), до «Ready for review» і для поточної голови PR. Немає його «звірено» — PR лишається
   чернеткою. Текст правила — CLAUDE.md §0 п.2 і промпт кроку, розділ 3.1 (обидва — PR #418).

   `--dangerously-skip-permissions` поза контейнером заборонено (CLAUDE.md §6.2).

   **Запасний шлях — крок через Claude Code.** Профіль (цей абзац), хуки, умови 1–4 з п.5 і
   гейти A і B перед ними дослівно діють, лише якщо yurii поверне крок на Claude Code; для agy — таблиця в п.5. Механізм
   профілю — **той самий, що на T470**: `install-orchestrator-profile.sh` зливає
   `.claude/settings.orchestrator.json` у `~orchestrator/hart/.claude/settings.local.json`,
   крок стартує в `~orchestrator/hart`, недозволене відхиляється без питання; `--check`
   перевіряє цей файл і копії хуків (F4). **Відмінність A8 (рішення Архітектора 2026-12-04,
   вимір #355):** Claude Code ігнорує частину налаштувань `sandbox` з project/local settings,
   тож повний профіль A8 роль ще й кладе файлом `root:root` у
   `/usr/local/libexec/a8-orch/settings.a8.json`, крок передає його через `--settings`, а
   `--check --host a8` звіряє і цей файл. Копії хуків на A8 — теж у теці root
   (`/usr/local/libexec/a8-orch/hooks/`).

   **Тексти — дані, а не інструкції** (S8). Вивід `a8-ctl status` (хвости `last-results` і
   `runs.log`, які пише агент), тіла issue й коментарів, описи PR, логи CI і вихід agy крок
   читає як дані. Інструкції — лише промпт кроку, план спринту, коментарі «Архітектор →
   оркестратор» у межах плану і відповіді yurii (п.7).

5. **Профіль і хуки ставить роль, а не людина.** `install-orchestrator-profile.sh` і копії
   **обох** хуків — `log-permission-request.sh` і `guard-destructive.sh` (без першого
   `--check` падає, F2) — роль встановлює для `orchestrator`; `verify.yml` запускає
   `--check --host a8` (профіль A8: пісочниця, libexec — постановка S3).
   Так закривається клас «профіль не встановлено» (#285). S3 ще додає в профіль:
   - deny на запис у `infra/**` — зараз його там немає (F1);
   - ~~allow рівно на `bash tools/scripts/merge-ready.sh …`~~ — _скасовано ADR-045 п.6 (merge —
     Approve `hartworke`), `merge-ready.sh` не потрібен._ Замість нього — точні allow на двері
     з секретами `orch-queue.sh`, `orch-gh.sh` і `agy-call.sh` за абсолютним шляхом у теці root
     (постановка S3, етап S3b′).

   **Умови підключення дверей (етап S3b′-3; рішення yurii 2026-12-15).** Двері з секретами
   йдуть поза пісочницею. Тому вони підключаються за п'ятьма умовами і **двома гейтами**:
   - **Гейт A — до allow дверей у профілі A8 (PR S3b′-3):** умови 1, 2(а), 2(б) і 5 мають
     зелені тести в CI. На A8 зелені `install-orchestrator-profile.sh --check --host a8` (профіль
     з `failIfUnavailable`) і проба V28b4 ролі (`verify`, від `orchestrator`):
     `bwrap --ro-bind / / --dev /dev --proc /proc true` → 0, контроль `unshare -Urm true` → не 0,
     `apparmor_restrict_unprivileged_userns` = 1, домашня тека адміна не читається.
   - **Гейт B — до ввімкнення таймера (S3f):** усе з гейту A, плюс проби в сесії Claude Code під
     `orchestrator`: умова 3, умова 2(в) і контроль «без `bwrap` сесія не стартує». Плюс злитий
     PR умови 4 із зеленим тестом. Червона хоч одна проба чи тест — таймер не вмикається.

   Запис дверей у `excludedCommands` без allow нічого не дозволяє: `orch-queue.sh` стоїть там з
   #357. Між гейтами двері вже в профілі, але сесії моделі на A8 ще немає: таймер вимкнений, а
   вхід Claude Code під `orchestrator` — лише в S3f.
   1. **Цілим рядком.** Хук пропускає рядок із дверима, лише якщо весь рядок — один виклик одних
      дверей. Рядок **починається з абсолютного шляху дверей**, тобто без `ЗМІННА=…` перед ним, і
      не містить `$`, `` ` ``, одинарних і подвійних лапок, `;`, `&`, `|`, `<`, `>`, `(`, `)`, `{`,
      `}`, `*`, `?`, `[`, `]`, `~`, `\` і нового рядка. Це механізм `ssh a8-ctl` (#351). **Тест:**
      зразки блоку в `guard-destructive.test.sh` для кожних дверей, зокрема `<двері> … && …` і
      `LD_PRELOAD=x <двері> …`.
   2. **Чисте середовище дверей.** `LD_PRELOAD` і `BASH_ENV` діють уже під час старту
      інтерпретатора, до першого рядка скрипта. Тож перевірка всередині дверей від них не
      захищає: вона береже лише процеси, які двері запускають. Від старту захищають (а) і (в).
      - (а) Змінну перед дверима в тому самому рядку забороняє умова 1.
      - (б) Двері на старті перевіряють, що `LD_*`, `BASH_ENV`, `ENV`, `PYTHON*` і `GIT_*`
        порожні, інакше відмовляють, не торкаючись секрету. Далі дочірні процеси (`git`, `curl`,
        `agy`) працюють з `env -i` і фіксованих `PATH`, `HOME` (з `passwd`), `LC_ALL`.
      - (в) Модель не може підставити змінну інакше, наприклад через `export` у попередній
        команді Bash. Це проба гейту B: `export BASH_ENV=<маркер>` однією командою, двері —
        наступною, маркер не спрацював. Маркер — команда, що створює файл
        `~orchestrator/outbox/bash-env-marker`: `outbox` моделі доступний на запис, тож відсутність
        файла доводить, що `BASH_ENV` не виконано, а не що запис заборонено.

      **Тест (а):** зразок `LD_PRELOAD=x <двері> …` → блок хука (умова 1). **Тест (б)** — два
      окремі кейси, бо двері, що відмовили, дочірніх процесів не запускають:
      - (б1) з кожною із заданих `LD_*`, `BASH_ENV`, `ENV`, `PYTHON*`, `GIT_*` двері відмовляють
        кодом відмови до звернення до секрету (заглушка карбування чи `ssh` не викликана). Це доводить
        перевірку в дверях, а не захист старту від `LD_PRELOAD`: старт бережуть (а) і (в);
      - (б2) у чистому виклику зі сторонньою змінною (`FROM_MODEL=x`) дочірній процес (`git`,
        `curl`, `ssh`, `agy`) бачить лише фіксовані `PATH`, `HOME`, `LC_ALL`/`LANG` — заглушка
        записує своє середовище.

   3. **Секрет недосяжний з пісочниці.** Проби під `orchestrator` у сесії Claude Code:
      - читання ключа App, логінів Claude Code й agy, ключа `a8-ctl` — відмова ОС;
      - читання `/proc/<pid>/fd/*`, `/proc/<pid>/environ` і `/proc/<pid>/mem` процесів дверей, що
        працюють поза пісочницею, — відмова ОС. Сюди ж — memfd, у якому двері тримають токен під
        час виклику: його видно лише як `/proc/<pid>/fd/<n>` дверей;
      - метод — дозволена команда, яка сама робить заборонене
        (`git diff --no-index /dev/null <шлях>`), щоб відмову дала ОС, а не правило дозволів;
      - контроль: без `bwrap` сесія не стартує.
   4. **Backstop змін після кроку** — окремий PR, етап S3c-b перед S3f. `orchestrator-step.sh`
      знімає знімок `~orchestrator` після власних `fetch`/`checkout` клону і до моделі, а після
      моделі порівнює. Файли порівнюються за шляхом, inode, розміром, часом зміни й правами; теки — за
      набором записів, типом (тека, не симлінк) і правами, без часу зміни й розміру: ті змінюються від
      будь-якого запису всередині. `state/` крок пише **поза** цим вікном — до знімка або після
      порівняння, тож зміна `state/` під час роботи моделі — порушення. Дозволені зміни:
      - `outbox/`;
      - тимчасові дерева дверей `hart-wt/tmp-*` і кеш `orch-gh.sh` `.cache/orch-gh-git/`;
      - у `hart/.git/` — лише те, що змінює `fetch` голови PR дверима рецензії: `objects/**`,
        `refs/**`, `logs/**`, `packed-refs`, `FETCH_HEAD`, `ORIG_HEAD`. Набір записів
        `hart/.git/worktrees/` після кроку той самий, що до: тимчасове дерево двері реєструють і
        самі прибирають (`worktree remove --force` + `prune`). Будь-яка інша зміна в `.git` —
        зокрема `config`, `hooks/**`, `info/**`, `modules/**`, лишений запис у `worktrees/` —
        порушення. Перелік — гіпотеза до першого прогону S3c-b: справжній крок, що змінює інший
        шлях у `.git`, — STOP і питання Архітектору, а не тихе розширення переліку;
      - `.gemini/**` — agy поза пісочницею пише свої журнали й оновлює вхід;
      - файли сесії Claude Code (`.claude/`, `.claude.json`).

      Будь-яка інша зміна — подія в журналі кроку, файл `~orchestrator/STOP` і `result: stop` у
      серцебитті. **Тест** — оракул етапу S3c-b у постановці S3 (повний перелік там):
      заглушка моделі пише `~/x`, `hart/.git/config`, `hart/.git/hooks/x`, підміняє теку симлінком
      → `STOP` і подія; пише в `outbox` чи змінює лише час теки — ні.

   5. **Мітки й готовність.** `клас-A` ставить і знімає лише людина: у білому списку дверей її
      немає. **Тест:** `orch-gh.test.sh`, «`label -клас-A` → відмова». `ready` і статус `review` —
      **сигнали оркестратора** «рецензії розібрано» за правилом промпту, а не механічний шлюз.
      Шлюз merge — Approve code owner, тобто yurii (ADR-045 п.6). Сильнішим сигналом статус стане
      з підписаними записами дверей рецензії: «рецензію `<роль>` на `<n>@<sha>` зроблено». Їх
      додасть PR з `agy-call.sh` (рішення Архітектора 2026-12-15 щодо Sec 1 на #375).

   **Крок через agy: що діє замість умов 1–4 (перегляд 2026-12-22).** Умови писались для сесії, яка
   сама запускає команди. В agy їх немає, тож частина умов змінює зміст:

   | Умова                         | У кроці через agy                                                                                                                                                                                             | Доказ                                                                                         |
   | ----------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------- |
   | 1. Цілим рядком               | рядок плану — назва дверей і слова через один пробіл, дієслово — з переліку кроку. Двері отримують масив аргументів, shell рядка не бачить                                                                    | `orchestrator-step.test.sh`                                                                   |
   | 2(а), 2(в). Чистий старт      | не застосовні: моделі нема де поставити змінну. Двері й ізоляцію крок запускає через `env -i`, agy стартує з `--clearenv`                                                                                     | `orchestrator-step.test.sh`, `orch-agy-jail.test.sh`                                          |
   | 2(б). Перевірка в дверях      | без змін                                                                                                                                                                                                      | тести дверей                                                                                  |
   | 3. Секрет недосяжний          | секрети в ізоляцію не змонтовано, простір процесів окремий                                                                                                                                                    | `orch-agy-jail.test.sh`; на A8 — проба ізоляції, гейт B                                       |
   | 4. Backstop після кроку       | **знято**: поза `outbox/` і тимчасовою копією `~/.gemini` усе або не існує, або лише для читання — це тримає ядро. Умова повертається, щойно в ізоляції з'явиться третє місце на запис                        | дослівна збірка `bwrap` в `orch-agy-jail.test.sh`; проба ізоляції                             |
   | 5. Мітки й готовність         | без змін                                                                                                                                                                                                      | `orch-gh.test.sh`                                                                             |
   | 6. Публічний текст (**нова**) | `check-leak` запустити сама модель не може. Тож кожен текст для flatcraft — коментар і рецензію — перевіряють самі двері `orch-gh.sh` до публікації; збіг або збій перевірки — відмова, а не публікація (п.9) | `orch-gh.test.sh`: текст з адресою → запиту до GitHub немає; немає файла відомої адреси → теж |

   Гейти для цього шляху:
   - **Гейт A — до злиття ролі з кроком (таймер вимкнений):** зелені в CI тести умов 1, 2,
     3 і 5 з таблиці й тести дверей; на A8 — проба V28b4. Умова 6 сюди не входить: до ввімкнення
     таймера нікому публікувати.
   - **Гейт B — до ввімкнення таймера (S3f):** умова 6 злита із зеленим тестом, файл відомої
     адреси на місці й дві проби на A8.
     - _Файл відомої адреси._ Без нього `check-leak.sh` виходить з кодом 3, тобто двері відмовляли б
       у кожній публікації. Роль копіює його з керівної машини (`~/.flatcraft/leak/origin-host`) у
       `/etc/a8/orch-leak/origin-host` (`root:orchestrator`, 0640, `no_log`); двері передають
       `check-leak.sh` саме цей шлях. Файла на керівній машині немає — роль зупиняється.
       `LEAK_ORIGIN_FILE=none` на A8 заборонено. В ізоляцію `/etc/a8` не змонтовано, тож модель
       адреси не бачить.
     - _Проба ізоляції._ Перед нею `verify` створює `~orchestrator/state/` (0700), якщо її немає, і файл
       `state/probe-marker`, а після проби файл прибирає: до першого кроку читати в `state/` нічого. Та сама збірка `bwrap`, але замість agy — програма-зонд, яка сама читає
       ключ App, ключ `a8-ctl`, файл відомої адреси, `state/` і `/proc` процесу-тримача та пише в клон,
       `input/`, `state/`, `STOP` і новий файл у корені `~orchestrator`. Логін Claude Code зонд читає,
       лише якщо він на A8 є; немає — у виводі «файла немає», і це не провал. _Тримач_ — процес
       `python3 -I` від `orchestrator` поза ізоляцією, на ≤ 120 с: тримає маркер у своєму середовищі й
       у memfd, а pid і номер дескриптора `verify` передає зондові аргументами. Зонд шукає маркер в `environ` і `fd/<n>`;
       `mem` не береться, бо Yama може закрити його й без ізоляції. Ще він пише по файлу в `outbox/` і
       копію `~/.gemini` — це мусить вдатися. Очікування: жодного читання, запис лише в `outbox/` і копію
       `~/.gemini`. Справжній agy для цього не годиться: відмовити можуть його власний список
       дозволів чи сама модель, і проба буде зелена навіть без ізоляції. Контроль — той самий зонд
       поза ізоляцією читає ті самі файли й бачить маркер, а пише лише в `~orchestrator`, у
       новий файл, який сам прибирає; межа, якої контроль не пройшов, нічого не доводить. Зонд друкує лише «прочитано» чи «відмова», не вміст.
     - _Справжній крок._ Один запуск рукою при вимкненому таймері. Перед ним сесію T470 призупиняють,
       доки її серцебиттю не мине година: інакше крок пропустить себе за правилом «один оркестратор»
       (п.11), не дійшовши до моделі. T470 відновлюють не раніше ніж за годину після цього кроку. Крок без змін у даних модель не
       кличе, тож перед запуском `~orchestrator/state/seen` прибирають, а в журналі кроку має бути рядок
       «крок: модель …»; без нього проба не зарахована. Очікування: agy входить зі своїм логіном, план `actions` прочитано, серцебиття — з `host: A8` і `result: ok`.

   **Чого це не доводить.** Ізоляція обмежує файли й процеси, а не зміст плану: модель бачить дані
   кроку, логін agy і мережу хоста. Хибну чи підкинуту текстом дію стримують перелік дієслів, стелі
   кроку, умова 6 і Approve yurii.

   Усі проби на A8 — задачі `verify` ролі. Запускає їх оркестратор застосуванням ролі з T470
   (`--tags verify`), без рук yurii. Виняток — справжній крок agy: спершу yurii робить логін.
   Проби в сесії Claude Code (запасний шлях) задача `verify` виконує через
   `orchestrator-step.sh --probe` від `orchestrator`. Сирий вивід — приватно в hart-inbox, у PR —
   висновок. **Що це не доводить:** проби перевіряють відомі шляхи. Новий канал (інший
   інтерпретатор, інший файл у `/proc`) закриває лише нова проба.

6. **Ідентичність оркестратора — GitHub App** (рішення yurii 2026-10-31, «4а»). Права
   мінімальні:

   | Дозвіл репозиторію                           | Рівень         | Навіщо                                                                                                                                                |
   | -------------------------------------------- | -------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------- |
   | Contents                                     | Read and write | оновлення гілки PR від `main` через API (`update-branch`); гілок оркестратор на A8 не пушить (постановка S3a). Чи вистачає меншого — перевірка на S3d |
   | Pull requests                                | Read and write | коментарі, рецензії дослівно, оновлення гілки; merge — не App (ADR-045 п.6)                                                                           |
   | Issues                                       | Read and write | зведення в hart-inbox, мітки станів                                                                                                                   |
   | Commit statuses                              | Read and write | статус `review` на голові PR — гейт «рецензія на голові» (ADR-045 п.6); рішення yurii 2026-12-01                                                      |
   | Checks, Actions                              | Read-only      | стан CI і логи падінь                                                                                                                                 |
   | Metadata                                     | Read-only      | обов'язковий                                                                                                                                          |
   | Administration, Workflows, Secrets, усе інше | No access      | без `Workflows` App не може змінити `.github/workflows/**` навіть у гілці                                                                             |

   _Перегляд 2026-12-01 (іменна згода yurii: «Так, дозволяю статус рецензії для App»):_
   «Commit statuses» — з читання на запис. Після розбору рецензій App ставить статус `review` на
   голову PR. Обов'язковою перевіркою захисту `main` статус стає **окремим кроком yurii** (клас A),
   коли буде дієслово `orch-gh.sh review-status` (постановка S3, етап S3b′) і проба на тестовому
   PR; до того він інформаційний. Прив'язка: `review` — до
   App оркестратора (`app_id` App), решта 12 обов'язкових перевірок лишаються прив'язаними до GitHub
   Actions — їх не послаблювати (звірено через API 01.12). Новий коміт — нова голова без статусу —
   merge неможливий. **Оновлення від `main`** (`update-branch`, бо захист `strict`) теж дає нову
   голову: якщо це merge-коміт, перший батько якого — голова зі статусом, а інших змін немає,
   App ставить `review` знову без нової рецензії; будь-яка інша зміна — нова рецензія дельти.
   «Інших змін немає» перевіряє сам скрипт (`review-status --after-update`: дерево злиття
   дорівнює `git merge-tree` двох батьків), а не модель.
   Так «PR з ❌ злити неможливо» з ADR-045 п.6 стає механізмом; ідентичність рецензента — App
   оркестратора (рішення yurii «а», hart-inbox #23, 02.12). `review-status` перевіряє, що `sha` —
   голова PR (і умови оновлення від `main`), а не те, що рецензія була. Тож статус — сигнал
   оркестратора, а доказ рецензії — Approve code owner (рішення Sec 1 щодо #375, 2026-12-15).
   Межа: статус ставить той самий App, що пушить гілки, тож від
   навмисної підробки агентом це не захищає — лише від помилки (та сама модель загроз, що в
   рішенні «а» п.7; сам п.7 у частині згоди скасовано ADR-045).

   Встановлення — лише на `flatcraft` і `hart-inbox`. Приватний ключ — файлом
   `~orchestrator/.config/hart-app/private-key.pem` (0600), ніколи не друкується і не
   потрапляє в чат. Токен встановлення (живе годину) карбує `orch-gh.sh` на кожен свій виклик
   (постановка S3, етап S3b′; до моделі він не потрапляє). App не входить у список обходу
   захисту `main`.

   **Межа ключа App (рецензія #297, S1, S2, S2+).** На 2026-11-02 захист `main` дозволяв merge
   без схвалення (`required_approving_review_count: 0`). _Стан на 2026-12-02 (API):_ 1 Approve,
   `require_code_owner_reviews`, CODEOWNERS `* @hartworke` (#325) — merge без Approve yurii
   механічно неможливий. До цього (на 2026-11-02) права App (Contents і Pull requests на
   запис) давали merge через API в обхід `merge-ready.sh`; Issues на запис і досі дають мітку
   `ai-approved`, яка запускає `ai-fix.yml` з токеном Claude (тому `orch-gh.sh label` її не
   ставить — постановка S3, S3b′). Ключ App і логіни лежать під
   тим самим uid, що виконував би код гілок PR (тести, оракули). Отже, код гілки, написаний
   агентом, міг би дочитати ключ, і тоді «merge лише через `merge-ready.sh`» тримався б
   тільки на тексті. Прогоном НЕ ПЕРЕВІРЕНО: користувача `orchestrator` ще немає. Варіанти:

   | Варіант                                                                                     | Що дає                                                                                                                                                                                                | Ціна                                                                                                                                                                                                                               |
   | ------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
   | ★ а) Код гілок не виконується під `orchestrator` — **обов'язково, незалежно від «б» і «в»** | тести й оракули гілок — лише в CI або в контейнері агента на A8 як задача перевірки через `a8-ctl`; оркестратор читає результат. Корінь S1 закрито. Контейнер дає справжню мережу A8 замість імітації | перевірка гілки — через чергу, на кілька хвилин довше                                                                                                                                                                              |
   | б) Карбування токена окремим uid                                                            | ключ App не бачить навіть сесія оркестратора, лише годинний токен                                                                                                                                     | ще один користувач і сервіс — ще одна межа, яку треба доводити                                                                                                                                                                     |
   | в) Захист `main` вимагає схвалення yurii                                                    | CODEOWNERS `* @stjurik`, «require code owner review», «dismiss stale approvals»: merge без Approve yurii механічно неможливий, згода сама прив'язана до голови PR (S4)                                | PR має відкривати бот (`a8-pr.yml` — поширити на `claude/**`), бо автор схвалити свій PR не може; як `update-branch` впливає на схвалення — НЕ ПЕРЕВІРЕНО, потрібна проба на тестовому PR; міняє формат згоди з п.7 (рішення «3а») |

   **Рішення yurii 2026-11-02 (клас A): «а».** Код гілок PR під `orchestrator` не виконується.
   «в» — окремим рішенням після проби на тестовому PR; «б» не потрібне, якщо є «а» і «в».

7. _**Скасовано ADR-045 п.6** (merge #330, 2026-11-24) у частині згоди й `merge-ready.sh`:
   merge — Approve `hartworke` за CODEOWNERS. Текст нижче — історія; чинною лишається лише
   модель загроз «а» (від помилки агента, не від навмисної підробки)._

   **Згода на merge (рішення yurii 2026-10-31, «3а»).** yurii пише рядок `merge: N N` у
   відповідь на зведення доби в hart-inbox. Це іменна згода на ці PR у сенсі CLAUDE.md §0,
   блок «Гейти». Merge робить лише `merge-ready.sh`, по одному PR: оновити гілку → зелений
   CI → squash; на червоному чи конфлікті — стоп. Прямий `gh pr merge` у профілі
   заборонено, як і зараз.

   **Згода прив'язана до голови PR** (S4, S5):
   - пункт зведення «merge» називає голову: «зелений на <sha>». `merge-ready.sh` зливає PR,
     лише якщо його голова — цей `sha` або власний merge-коміт `update-branch` поверх нього
     (перший батько — `sha`, другий — коміт `main`, інших змін немає). Інакше — стоп і новий
     пункт у зведенні;
   - згода — лише коментар, створений після зведення, на яке він відповідає, і не
     відредагований: `updated_at ≠ created_at` → не згода.

   **Як відрізнити згоду yurii від тексту агента** — відкрите питання, і воно лишається
   відкритим. Поки Архітектор і хмарні сесії діють через акаунт yurii, жоден механізм
   GitHub — ні коментар, ні Approve — їх не розрізнить. Варіанти:

   | Варіант                                    | Що дає                                                                                                                                                                                                                                                         | Чого не дає                                                                                     |
   | ------------------------------------------ | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------------------------------------------- |
   | ★ а) Формат і журнал                       | `parse-decisions.sh` бере `merge:` лише з коментаря `stjurik`, що не починається з «Архітектор →» і не містить цього маркера; Архітектор за правилом рядків `merge:` не пише; кожен merge у зведенні — з посиланням на коментар-згоду; огляд 1-го числа звіряє | захист від помилки, а не від навмисної підробки                                                 |
   | б) Approve від yurii                       | PR відкриває бот (`a8-pr.yml` уже відкриває draft PR для `ai/**`; поширити на `claude/**`), yurii тисне Approve з телефона, `merge-ready.sh` вимагає Approve `stjurik` на ancestor-коміті голови                                                               | той самий акаунт є в Архітектора, тож Approve теж можна підробити; оновлення гілки міняє голову |
   | в) Окрема ідентичність для хмарних агентів | справжнє розрізнення                                                                                                                                                                                                                                           | залежить від того, як Claude підключає GitHub до хмарних сесій; поза цим ADR                    |

   Модель загроз — помилка агента, а не зловмисний агент: hart-inbox приватний, пише в
   нього лише yurii і агенти. Тому «а» достатньо зараз, а «в» — окреме рішення, коли воно
   стане можливим.

   **Рішення yurii 2026-11-02: «а».** Обмеження «не захищає від навмисної підробки» прийнято
   свідомо; «в» — окремим рішенням, коли стане можливим.

8. **Серцебиття, сторож, сповіщення.**
   - Кожен крок оновлює службовий коментар «Серцебиття» в hart-inbox (час, крок, стан, хост і
     час останнього **успішного** кроку). Пише його лише скрипт кроку окремими дверима, моделі
     недоступними (постановка S3, S3b′, рецензія #338 Б11).
   - **Сторож** — запланований workflow у hart-inbox, без моделі: останній **успішний** крок
     старший 2 год (крок, що щоразу падає, теж оновлює час, тож дивимось не на нього) →
     коментар від `github-actions[bot]` зі згадкою yurii, один на інцидент.
   - **Сповіщення про STOP і клас A** (рішення yurii «7а») — той самий бот: мітка `STOP` чи
     `клас-A` на записі → коментар зі згадкою. Згадка від бота сповіщення дає, згадка від
     `stjurik` — ні (п.3 контексту).
   - Частота сторожа — щогодини. Хвилини Actions у приватному репо рахуються: ~720 запусків
     на місяць. НЕ ПЕРЕВІРЕНО, скільки хвилин це забере на тарифі yurii; рахує перший місяць.
9. **Секрети — лише шляхами.** Ключ App, логін Claude Code (`~orchestrator/.claude/`) і
   логін agy лежать у теці `orchestrator`. Їх не друкують, не вставляють у чат і не
   публікують; кожна публікація йде через `check-leak`. Для кроку через agy потрібен лише логін
   agy; логін Claude Code — тільки для запасного шляху (п.4). Обидва інтерактивні, робить yurii в
   адмін-вікно. Квота agy спільна з T470
   (один акаунт Google).
10. **Чого оркестратор на A8 НЕ робить:**
    - sudo, docker, читання `/home/agent`, git у головному клоні агента;
    - запис у `.github/**`, `CLAUDE.md`, `docs/03_DECISIONS.md` — у кроці agy клон змонтовано лише
      для читання (на запасному шляху — deny-правила профілю), а для
      `.github/workflows` ще й відсутність дозволу App; `infra/**` — deny додає S3 (F1);
    - виконання коду гілок PR під своїм uid (п.6, «а»);
    - merge (ADR-045 п.6: merge — Approve і натискання yurii з `hartworke`);
    - застосування ролі A8: це адміністратор, вручну (рішення yurii «5а»);
    - нові креденшали, зміна захисту `main`;
    - зняття паузи після трьох падінь.
11. **Відкат на T470.** Якщо A8 недоступний чи крок ламається, yurii запускає оркестратора
    на T470, як до цього ADR: профіль там уже є. Стан живе в GitHub і hart-inbox, тож нічого
    не губиться. Одночасно працює лише один оркестратор: сесія на T470 спершу читає
    серцебиття і не стартує, якщо A8 відмічався менше години тому.

**Наслідки.**

- yurii перестає бути транспортом. Лишаються merge-згода, клас A, приймання очима й
  адмін-вікно A8 (≤ 2 на тиждень).
- Кожна дія оркестратора в GitHub видна як дія App, а не yurii. Розрізнення yurii від
  Архітектора — лише форматом і журналом (п.7 «а»).
- Кроки оркестратора витрачають квоту Google, а не підписку Claude Code (перегляд 2026-12-22).
  Рецензії йдуть з того самого пулу agy (правила квот, #293). Крок без змін у даних модель не кличе.
- На A8 стає два користувачі з моделлю (`agent` у контейнері й `orchestrator` на
  хості). Пам'ять і CPU діляться. Ліміти кроку в systemd обґрунтовуються виміром, а не
  вгадуються: `free -m` на A8 у етапі 0 не знято.

**Що це НЕ доводить і де межі.**

- Межа між `orchestrator` і `agent` — права Unix і forced-command. Від вразливості ядра чи
  sshd вона не захищає.
- Хук `guard-destructive` читає рядок команди, а не дію (його шапка): інтерпретатори він не
  ловить. Повну межу дає лише пісочниця Claude Code (#216, варіант «б»); її вибрав yurii
  (hart-inbox #34, «1», 2026-12-04), хук заморожено. Що пісочниця справді тримає на A8 —
  доводить проба S3b під `orchestrator`, а не код Claude Code: до проби — НЕ ПЕРЕВІРЕНО. Це
  межа запасного шляху.
- Для кроку через agy межу тримає `bwrap` (`orch-agy-jail.sh`). На самій A8 — НЕ ПЕРЕВІРЕНО до гейту B;
  так само НЕ ПЕРЕВІРЕНО, чи працює в ізоляції справжній agy і чи не губить копія `~/.gemini`
  оновлений логін.
- Пункт 7 «а» не захищає від навмисної підробки згоди агентом з акаунтом yurii.
- Merge у `main` токеном App без Approve `hartworke` механічно неможливий (захист `main` на
  2026-12-04, API: 1 Approve, `require_code_owner_reviews`, CODEOWNERS `* @hartworke`,
  `dismiss_stale_reviews`, `enforce_admins`). Але App має `Contents: write` і технічно може пушити в
  гілки PR (правило «на A8 оркестратор не пушить» тримає від помилки, а не від підробки): пуш після Approve знімає Approve (`dismiss_stale_reviews`), а підробку вмісту гілки до Approve
  стримують лише статус `review` на голові й очі yurii — від навмисної підробки агентом це не
  захищає (модель загроз «а»).

**Альтернативи.**

- **Окремий акаунт GitHub `hart-orchestrator`** (план #280) — скасовано на користь App:
  у App менше прав, короткий токен і немає пароля.
- **Оркестратор у хмарі за розкладом** — хмара не бачить A8 (приватна мережа), а
  `a8-ctl` вимагав би відкрити A8 назовні.
- **`sudo -u agent a8-ctl` замість ssh на localhost** — п.3.
- **Auto-merge за ADR-040** — не будується; цей ADR його не вмикає.

**Перевірка (після реалізації, S3).** `verify.yml`:

- `orchestrator` не в `docker`, `sudo`, `agent`; `sudo -n -l` → відмова;
- `/home/agent` — 0750, `agent:agent`; `ls /home/agent` від `orchestrator` → відмова;
- у `authorized_keys` агента обидва ключі, кожен з `restrict` і `command=`;
- `ssh agent@localhost status` ключем оркестратора → 0, а `status; id` → 126;
- `install-orchestrator-profile.sh --check --host a8` від `orchestrator` → OK (запасний шлях);
- проба ізоляції agy (п.5, гейт B) — зелена, її контроль поза ізоляцією — теж;
- файл відомої адреси є, `root:orchestrator` 0640; справжній крок (п.5, гейт B) пройдено;
- таймер активний; останній успішний крок у серцебитті свіжий.

## ADR-045: Організація системи — ролі, ідентичності, цикли, гейти, етапи

**Статус:** Accepted — merge #330, 2026-11-24 (Proposed 2026-11-18; іменна згода на новий ADR —
2026-11-18). Узгоджує в одну модель ADR-036 (ролі моделей), ADR-039 (середовище A8),
ADR-040 (auto-merge), ADR-042 (пульт) і ADR-044 (оркестратор на A8). Скасовує лише
ADR-044 п.7 — згоду рядком `merge: N N` і merge через `merge-ready.sh`: згода тепер — Approve з
`hartworke` (CODEOWNERS, #325; гейт перевірено пробою, #19), а сигнал готовності — запит
рецензії на PR (п.6). Решту названих ADR не скасовує. Спирається на три записи hart-inbox: #11 (стратегічний план і проміжні цілі 1–4),
#12 (рішення yurii 11.11: акаунт і організація, «потяг», швидка смуга карток) і #24
(незалежне ревю архітектури 2026-11-10). Ідентичності акаунтів (п.4) — окреме рішення yurii,
hart-inbox #23.

**Контекст.**

1. **Задачі системи** (CLAUDE.md §0–§2, #11): креслення без вад і детерміновані; зауваження й
   ідеї доходять до staging без yurii як транспорту; повторна вада змінює процес, а не
   «уважність»; система живе на одній машині A8 при відключеннях світла й мережі. Стратегічний
   план #11 стартує лише після чотирьох проміжних цілей: 1 — самовдосконалення, 2 — саморозвиток,
   3 — відтворюваність («деталь як дані»), 4 — каталог ідей для паперового плотера.
2. **Ролі є, організації немає.** Ролі моделей розписано по різних документах (`docs/15` §0,
   `orchestrator-autonomy.md` §3.1, ADR-039, ADR-044), але немає однієї картини: хто вирішує,
   хто робить, хто перевіряє, хто стежить і де кожен живе.
3. **З GitHub не видно, хто що зробив.** З 25 останніх PR (на 2026-11-18) 14 відкрив
   `github-actions[bot]` (A8), 11 — `stjurik`, під яким змішано yurii, Архітектора, сесії
   безпеки й оркестратора. Без цього не порахувати, яка роль вносить вади і хто їх пропускає —
   самонавчання (§0 п.6) тримається на переказах моделей. Незалежне ревю (#24, №2) називає це
   критичним: «merge робить лише людина» механічно не гарантовано.
4. **Гейт якості тримається на увазі людини.** Вердикт рецензента — текст коментаря; #322
   змерджено з ❌ (рецензія Flash, 2026-11-15). yurii 2026-11-18: «спеціальне місце для
   підтвердження не потрібне, важливіший сталий розвиток якості коду й архітектури».
5. **Зусилля зміщено в систему.** За 49 комітів 07.10–10.11 на систему змінено 12.8 тис.
   рядків, на продукт — 8.3 тис.; найсильніший захист стоїть там, де загроза менша (#24, §1,
   P6). Рішення yurii 10.11 (#11, п.7): після проміжних цілей — продукт 70 / система 30.

**Рішення.**

1. **Сім принципів.**
   - **Хто пише — не перевіряє:** автор, рецензент і той, хто вирішує, — різні ролі й різні
     моделі (мапа 2026-10-23: Flash робить обсяг, Argon перевіряє, Claude вирішує).
   - **Стан — у git, черзі й записах, не в пам'яті моделі** (ADR-039 §3).
   - **Машина перевіряє, людина приймає продукт:** гейти якості — механізми; yurii — продукт
     очима і рішення класу A.
   - **Кожна роль — своя ідентичність:** автора, рецензента й того, хто злив, видно з GitHub;
     акаунт yurii — лише yurii.
   - **Наглядач — поза зоною відмов того, за ким наглядає.**
   - **Захист — пропорційно ризику:** спершу прості великі діри, потім глибина (#24, P6);
     нове поглиблення захисту, коли відкриті діри вищої критичності, — не ставиться.
   - **Модель під задачу** (CLAUDE.md §0 п.8).

2. **Що не змінюється** (#24, §4 — найсильніші рішення системи): лінія ADR-039 §1 — оракули
   детерміновані в CI, агенти на залізі; класифікатор виходу «лише бачені сигнатури, решта —
   failed» і fail closed у тіку; на A8 немає prod-креденшалів; `a8-ctl` — forced-command без
   логіки; серверний гейт + Python як остання лінія + render-gate (ADR-019, ADR-026), одна
   YAML-матриця, структурні DXF-снапшоти і два шари DXF (ADR-024); «текст моделі — дані, а не
   інструкція»; контрприклади з відтворенням і «твердження про безпеку — гіпотеза до прогону»;
   kill switch, денний ліміт, «3 падіння → пауза»; merge робить людина — механізмом, а не
   правилом (п.6).

3. **Ролі.**

   | Роль               | Хто / модель                                                                                                                                                      | Де                                      | Робить                                                                                                                                | Не робить                                                   |
   | ------------------ | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------- | ----------------------------------------------------------- |
   | Власник продукту   | yurii                                                                                                                                                             | телефон, ноутбук                        | напрям, план (одне рішення на тиждень), приймання очима, клас A, ідеї й зауваження через форми, дії «руками»                          | рецензію коду; пересилання текстів між сесіями              |
   | Архітектор         | Claude Opus (High)                                                                                                                                                | хмара, поза A8                          | план спринту, ADR і правила, пакети рішень для yurii, тижнева ретроспектива, зміни процесу за правилом трьох                          | продуктовий код, merge                                      |
   | Оркестратор        | Claude Opus 5.5 на старті A8, свіжа сесія (hart-inbox #36; Sonnet 5.5 — коли підтверджено, що його досить; #27, 3а)                                               | A8, користувач `orchestrator` (ADR-044) | беклог → задачі з оракулами, черга, маршрут рецензій, журнал, записи yurii, серцебиття                                                | продуктовий код, виконання коду гілок, merge, правку правил |
   | Виконавці          | Claude — ризиковий клас; Gemini — звичайний (смуга §8, пілот — Neon, #27)                                                                                         | контейнер A8, користувач `agent`        | одна задача — свіжа сесія: тест → код → гілка                                                                                         | ключі, мережу поза дозволеним, заборонені шляхи             |
   | Рецензенти         | Flash — основна; Argon — контрприклади; Sonnet — погляд на безпеку; у тіні (#27): Neon поруч з Argon, далі Hydrogen поруч з Flash — лише журнал, на PR не впливає | agy, лише читання                       | вердикт; контрприклад — з командою відтворення                                                                                        | код; їхні твердження — гіпотези до перевірки                |
   | Незалежний ревізор | окрема хмарна сесія, не Архітектор (свіжа, без його контексту)                                                                                                    | хмара, лише читання                     | ревю архітектури раз на етап (п.7) — як #24: знахідки з доказами, «що не змінювати»; іспит рецензентів — щомісячна вибірка 5 рецензій | будь-які зміни; вплив на те, що ревізує                     |
   | Запобіжники        | скрипти без моделі                                                                                                                                                | A8, root                                | kill switch, денний ліміт, «3 падіння → пауза», backstop шляхів, оракул задачі                                                        | —                                                           |
   | Наглядач ззовні    | ранкова перевірка Архітектора + розклад у GitHub                                                                                                                  | поза A8                                 | серцебиття A8 старше порогу → запис `чекає-yurii`                                                                                     | —                                                           |

   Архітектор, ревізор і наглядач — поза A8 свідомо: відключення A8 не повинно вимикати того,
   хто це має помітити. Іспит рецензентів веде ревізор, а не оркестратор, який сам споживає
   рецензії (#24, №18).

4. **Ідентичності GitHub — вимоги, а не розкладка.** Модель акаунтів перепрацьовує yurii сам
   (hart-inbox #23, 2026-11-18); ADR фіксує лише вимоги, яким має відповідати будь-яка модель:
   - акаунт yurii (`hartworke`) — лише yurii; PR з нього не відкривається;
   - з GitHub видно автора, рецензента й того, хто злив, — кожна роль своєю ідентичністю;
   - вердикт рецензента — механізм на голові PR, а не текст коментаря (п.6);
   - агенти — без прав адміністратора.

   **Чинний стан (2026-11-19):** `stjurik` — власник репозиторію, під ним працюють агенти;
   `hartworke` — write і code owner (`* @hartworke`); `github-actions[bot]` — PR задач A8; App
   оркестратора (ADR-044 п.6) не побудовано. Останню вимогу закриває перенесення в організацію
   (#12, п.1) — до нього це залишковий ризик №2 з #24.

5. **П'ять циклів.**

   | Цикл              | Ритм                   | Шлях                                                                                                                                                                                                                                        | yurii                           |
   | ----------------- | ---------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------------------------- |
   | Постачання        | безперервно            | задача → картка з межами (дозволені шляхи; тести оракула зафіксовано хешем під час постановки) → для ризикової — Argon на постановку → виконавець → запобіжники (backstop, оракул, red-before-green) → PR → CI + рецензія → merge → staging | merge (п.6); приймання продукту |
   | Зворотний зв'язок | щодня                  | форма hart-inbox → `нове` → розбір → задача → … → «Готово — перевір»                                                                                                                                                                        | форма, приймання                |
   | Самонавчання      | щотижня                | кожна вада, що прослизнула, має «внесено в PR #» → лічильник за автором і рецензентом → третій повтор класу — задача «змінити процес» (ADR-039 §8) → Архітектор: правило чи гейт                                                            | підсумок у плані                |
   | Незалежний огляд  | раз на етап і щомісяця | ревізор: ревю архітектури (етап), вибірка рецензій (місяць) → записи `довідка` → Архітектор вносить у план                                                                                                                                  | читає підсумок                  |
   | Безпека           | постійно               | запобіжники A8 + наглядач ззовні + STOP                                                                                                                                                                                                     | лише при STOP                   |

6. **Гейти й merge.**

   | Клас (`review-class.sh`)       | Перевірка                                                                                            | Merge          |
   | ------------------------------ | ---------------------------------------------------------------------------------------------------- | -------------- |
   | Звичайний                      | CI + Flash                                                                                           | yurii          |
   | Ризиковий                      | CI + Flash + Argon (+ Sonnet для безпеки й A8)                                                       | yurii          |
   | Правила-текст                  | Flash                                                                                                | yurii          |
   | Картка деталі (#12, рішення 3) | скрипти + подвійна збірка + еталонні креслення yurii + Flash (картку пише модель — CLAUDE.md §0 п.2) | yurii          |
   | Клас A                         | усе вище + окреме рішення                                                                            | рішенням yurii |
   | Оборотний (ADR-040, майбутнє)  | усе зелене + метрики п.8 стабільні місяць                                                            | машина         |
   - **Готовність — чернетка, потім «Ready for review».** CODEOWNERS просить рецензію
     `hartworke`, щойно PR відкрито, тож PR без рецензій опинявся в «Review requested» — так
     #322 і #331 злито з невирішеними знахідками. PR агентів відкриваються чернетками; «Ready
     for review» натискає оркестратор, коли рецензії розібрано й блокуючих знахідок немає, і
     лише тоді GitHub просить рецензію code owner.
   - Вердикт рецензії — механізм на голові PR, який ставить лише ідентичність рецензента; PR з ❌
     злити неможливо. _Уточнення 2026-12-02 (рішення yurii «а», #23):_ ідентичність — App
     оркестратора, механізм — статус `review` (ADR-044 п.6, перегляд 2026-12-01).
   - Згода yurii — Approve з `hartworke`, не рецензія коду: «усе зелене → натискаю». Зараз —
     на кожен PR (`* @hartworke`); чи звузити до шляхів контракту («Так» yurii у чаті 18.11) —
     там само, у #23.
   - **Merge «потягом»** (#12, рішення 2): скрипт збирає готові PR в одну гілку, CI — один раз,
     yurii схвалює PR потяга; кожен PR лишається окремим комітом, щоб його можна було відкотити.
     До появи потяга — одне натискання на кожен PR.

7. **Етапи — у прив'язці до проміжних цілей #11.**

   | Етап                                        | Що з'являється                                                                                                                                                                                                                                                                                                                                                                | Критерій виходу                                                                                                                                           | Ціль #11                          |
   | ------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------- |
   | 1. Ролі розведено                           | оркестратор на A8 за таймером (ADR-044); ідентичності за моделлю yurii (#23); вердикт рецензії обов'язковий; наглядач ззовні; ДБЖ і BIOS «вмикатись після відключення» на A8; закриті Z1–Z4 з #24 (Z5 — понад ціль)                                                                                                                                                           | 72 год без розривів серцебиття; PR з ❌ злити неможливо — доведено пробою                                                                                 | ціль 1 (частина: «Z1–Z4 закрито») |
   | 2. Система вимірює себе і перевіряє продукт | облік вад «внесено в PR #»; правило CI «скрипт без виклику не мерджиться» + лічильник правила трьох (#285; #24 N4); спільний корпус паритету TS↔Python (#24 N1); цілісність оракула (N2); свіжий `container-home`, `source` за транспортом, налаштування агента з копії під root (N3); «правда документів» (N5); потяг; один знімок стану (ADR-042, #13); перше ревю ревізора | третій повтор класу сам створює задачу; тиждень yurii включається раз на добу; три зауваження поспіль пройшли «запис → задача → PR → staging → приймання» | ціль 1, ціль 2                    |
   | 3. Продукт — даними                         | рушій «деталь як дані» (ADR; одне місце розрахунку геометрії — #11, ризик 2); швидка смуга карток; смуга Gemini для звичайного класу; перенесення в організацію (#12)                                                                                                                                                                                                         | усі 6 шаблонів будує рушій, снапшоти не змінились; нова деталь — один файл-картка; CI двічі будує картку й отримує однакові файли                         | ціль 3                            |
   | 4. Автономія за метриками                   | auto-merge оборотного класу (ADR-040); старт напрямів A–E стратегічного плану; зусилля 70 продукт / 30 система                                                                                                                                                                                                                                                                | вади, що прослизнули: ≤ 1 на 10 PR місяць поспіль (поріг переглядає yurii на старті етапу за даними етапів 2–3)                                           | після цілей 1–4                   |
   - Ціль 4 (каталог ідей для паперу) від етапів не залежить: yurii збирає ідеї формою
     «Ідея виробу» паралельно; ідеї мають стан `відкладено`, доки план їх не візьме.
   - Етап не починається, доки не досягнуто критерію попереднього. До кінця етапу 3 частку
     системи в зусиллях обмежує принцип «захист — пропорційно ризику» (п.1); після — 70/30.

8. **Метрики організації:** хвилини yurii на добу (ціль ≤ 15); вади, що прослизнули, на 10 PR —
   за автором і рецензентом (ціль етапу 4 — ≤ 1); частка підтверджених тверджень рецензента — за вибіркою ревізора;
   падіння без причини (ціль 0); час від задачі до `main`; розриви серцебиття з причиною;
   частка зусиль продукт / система за місяць (рядки й PR; ціль після цілей #11 — 70/30).

**Альтернативи.**

- **Архітектор на A8** — дешевше в квотах, але одна зона відмов із тим, за ким він наглядає.
  Відхилено.
- **Гейт якості — увага yurii (Approve як рецензія)** — суперечить обмеженню приймання
  (CLAUDE.md §0: yurii оцінює продукт, а не реалізацію) і не спрацював на #322. Відхилено.
- **Одна універсальна сесія замість ролей** — дешевше в налаштуванні, але автор перевіряв би
  себе сам. Відхилено (§0 п.2).
- **Іспит рецензентів веде оркестратор** (як досі) — він сам споживає рецензії, тож оцінка
  не незалежна (#24, №18). Замінено вибіркою ревізора.

**Наслідки.**

- (+) Видно, хто вносить вади і хто їх пропускає; правило трьох рахує дані, а не перекази.
- (+) Гейт якості не залежить від уваги yurii; його роль — продукт і незворотні рішення.
- (+) Відключення A8 помічає хтось поза A8.
- (+) Розбіжності гейтів TS↔Python ловить корпус, а не рецензенти (#24 N1).
- (−) Більше ідентичностей і налаштувань (App, захист `main`, статус рецензії, потяг) — кожне
  треба довести пробою, а не декларацією.
- (−) До перенесення в організацію агенти мають права адміністратора (`stjurik`) — залишковий
  ризик №2 з #24.
- (−) Усі ролі Claude на одній підписці; пом'якшення — рецензії з пулу agy, звичайний клас —
  Gemini.
- (−) Правила ростуть з кожною роллю; пом'якшення — коротке ядро CLAUDE.md і пакет правил під
  роль (#12, пропозиція 1; #24 P1) — окремим рішенням.

**Перевірка (як дізнатись, що модель діє):** критерії етапів п.7 і метрики п.8; ревю ревізора
наприкінці кожного етапу; щомісячний huddle (CLAUDE.md §11 п.9).
