# 06. API Contract

> REST + JSON, шляхи без префікса версії (`/templates`, а не `/v1/templates`, #140). Усі body — Zod-валідовані. OpenAPI 3.1 генеруємо з Zod через `@asteasolutions/zod-to-openapi`. Артефакт: `apps/api/openapi.json` (генерується у CI).
> Усі ендпоінти — у kebab-case, ресурси — множина (`/exports`, `/templates`).
> Помилки — шаблон [RFC 9457 Problem Details](https://datatracker.ietf.org/doc/html/rfc9457).

---

## 0. Загальне

### Базовий URL

- dev: `http://localhost:4000`
- staging: `https://api-staging.hart.crimea.ua`
- prod: ще немає, домен визначить go-live (`docs/08` §8)

### Аутентифікація

- Access token — JWT у заголовку `Authorization: Bearer <token>`. Час життя: 15 хв.
- Refresh token — HttpOnly Secure SameSite=Lax cookie `flatcraft_rt`. Час життя: 30 дн.
- CSRF — для cookie-залежних ендпоінтів (`/auth/refresh`, `/auth/logout`) вимагається double-submit `X-Csrf-Token` header == cookie value.

### Помилки (RFC 9457)

```json
{
  "type": "https://flatcraft.io/errors/validation",
  "title": "Validation failed",
  "status": 422,
  "detail": "Field 'thickness_mm' must be one of [1, 1.5, 2, ...]",
  "instance": "/exports",
  "errors": [{ "field": "thickness_mm", "code": "INVALID_ENUM", "value": 7 }]
}
```

**Коди валідації гиба (`POST /exports`, серверний gate — ADR-019).** Серверна валідація проти `bend-machine-esi.yaml` обов'язкова (клієнтська — лише UX). Невалідний гиб → `422` з RFC 9457, **жоден артефакт не створюється**:

Кожен запис `errors[]` має `message` — дружню україномовну підказку (для радіуса: «Збільшіть / Зменшіть радіус гибки…»); `detail` дублює `message` першої помилки.

| `code`                    | Поле             | Додаткові поля                                                   | Коли                                                   |
| ------------------------- | ---------------- | ---------------------------------------------------------------- | ------------------------------------------------------ |
| `RADIUS_NOT_ALLOWED`      | `bend_radius_mm` | `message`, `allowed: number[]`, `value`, `thickness`, `material` | R недопустимий для (товщина) за матрицею               |
| `THICKNESS_NOT_SUPPORTED` | `thickness_mm`   | `message`, `value`                                               | Товщини немає у матриці                                |
| `MATERIAL_NOT_ALLOWED`    | `material_code`  | `message`, `value`                                               | Матеріал не в групі для цієї товщини (напр. нерж 10мм) |
| `ANGLE_NOT_ALLOWED`       | `bend_angle_deg` | `message`, `value`                                               | Кут не з `allowed_angles_deg`                          |

Приклад для Z-bracket t=5 / R=2.5 (для t=5 матриця дозволяє лише {4.0, 5.0}):

```json
{
  "type": "https://flatcraft.io/errors/validation",
  "title": "Validation failed",
  "status": 422,
  "detail": "Збільшіть радіус гибки: для товщини 5 мм мінімальний радіус 4 мм (дозволено: 4, 5 мм).",
  "instance": "/exports",
  "errors": [
    {
      "field": "bend_radius_mm",
      "code": "RADIUS_NOT_ALLOWED",
      "value": 2.5,
      "message": "Збільшіть радіус гибки: для товщини 5 мм мінімальний радіус 4 мм (дозволено: 4, 5 мм).",
      "allowed": [4.0, 5.0],
      "thickness": 5.0,
      "material": "cold_rolled_steel"
    }
  ]
}
```

**Код `MATERIAL_NOT_FOUND` (`POST /exports`, issue #261).** Перед форвардом у cad-worker api резолвить густину матеріалу (`material_code`) з таблиці `materials` (`code` = `material_code`, `is_active = true`) — одне джерело істини для маси деталі у PDF (замість фіксованого 7850 для будь-якого матеріалу). Матеріалу немає в таблиці чи він неактивний → `422`, жоден артефакт не створюється, cad-worker не викликається. Порядок перевірок: густина резолвиться лише **після** геометричних гейтів, тож код, якого немає в `bend-machine-esi.yaml`, відсікає ще `validateExportBends` з `MATERIAL_NOT_ALLOWED`, і до `MATERIAL_NOT_FOUND` він не доходить. `MATERIAL_NOT_FOUND` означає, що матеріал дозволено матрицею верстата, але в каталозі `materials` його немає або він неактивний.

| `code`               | Поле            | Додаткові поля     | Коли                                                                                             |
| -------------------- | --------------- | ------------------ | ------------------------------------------------------------------------------------------------ |
| `MATERIAL_NOT_FOUND` | `material_code` | `message`, `value` | Матеріал дозволено `bend-machine-esi.yaml`, але він відсутній у `materials` чи `is_active=false` |

**Коди меблевої ніжки (`furniture_leg`, `POST /exports`, issue #256).** Радіуса гиба в параметрах немає: його беруть з `bend-machine-esi.yaml` за товщиною. Ті самі коди дає CAD-воркер.

| `code`                  | Поле                                          | Коли                                                         |
| ----------------------- | --------------------------------------------- | ------------------------------------------------------------ |
| `MATERIAL_NOT_ALLOWED`  | `material_code`                               | Будь-який матеріал, крім `cold_rolled_steel`                 |
| `THICKNESS_NOT_ALLOWED` | `thickness_mm`                                | Товщина поза 2 / 3 / 4 / 5 мм                                |
| `HOLES_DO_NOT_FIT`      | `plate_length_mm` / `hole_rows` / `hole_cols` | Отвори не вміщуються на монтажній пластині; поле — що міняти |

**Коди полицетримача простого (`simple_shelf_bracket`, `POST /exports`, issue #477).** Єдиний розмір у параметрах — `leg_mm` (100–300, крок 5; інше відхиляє Zod-схема). Радіус гиба, ширину смуги, поличок і діаметр отворів сервер рахує сам.

| `code`                  | Поле            | Коли                                                                    |
| ----------------------- | --------------- | ----------------------------------------------------------------------- |
| `MATERIAL_NOT_ALLOWED`  | `material_code` | Матеріал не холодно- чи гарячекатана сталь і не нержавійка AISI 304/430 |
| `THICKNESS_NOT_ALLOWED` | `thickness_mm`  | Товщина поза 1 / 1.5 / 2 / 2.5 / 3 мм                                   |

**Код валідації перфорації (`POST /exports`, серверний gate — ADR-019/026).** Для `perforated_panel` (єдиний перфо-шаблон, ADR-031; форма отвору — параметр `hole_shape`) крок отворів має перевищувати розмір отвору `hole_size_mm` по кожній осі, інакше сусідні отвори торкаються/зливаються у суцільний проріз (заготовка не відповідає BOM «N окремих отворів»). Перевірка — `validatePerforation` (cad-engine), дзеркалена у Fastify-gate і Python-воркері; клієнт показує банер + блокує експорт (UX, не замінює сервер).

| `code`          | Поле                        | Додаткові поля     | Коли                                                                   |
| --------------- | --------------------------- | ------------------ | ---------------------------------------------------------------------- |
| `HOLES_OVERLAP` | `pitch_x_mm` / `pitch_y_mm` | `message`, `value` | Крок ≤ розміру отвору (сторона квадрата / діаметр) — отвори зливаються |

Приклад для perforated_panel (hole_shape=square, □20 мм, pitch_y=10 < 20 → лише вісь Y):

```json
{
  "type": "https://flatcraft.io/errors/validation",
  "title": "Validation failed",
  "status": 422,
  "detail": "Збільшіть «Крок Y»: крок 10 мм має бути більший за сторону отвору 20 мм — інакше сусідні отвори перетинаються.",
  "instance": "/exports",
  "errors": [
    {
      "field": "pitch_y_mm",
      "code": "HOLES_OVERLAP",
      "value": 10,
      "message": "Збільшіть «Крок Y»: крок 10 мм має бути більший за сторону отвору 20 мм — інакше сусідні отвори перетинаються."
    }
  ]
}
```

### Rate limit

- Глобальний flood-захист — на рівні **Cloudflare WAF** (edge), а НЕ у Fastify. Fastify-плагін реєструється `global: false` навмисно: web (SSR) робить server-side fetch до API з однієї IP контейнера, тож глобальний per-IP ліміт throttl'ив би усі SSR-запити під спільним ключем. Точковий ліміт — лише на browser-direct маршрутах.
- `/exports` POST: **30/год/IP** + burst-ban (>50 у вікні → тимчасовий 403). Soft-launch без auth, тож ключ — IP, не user (ADR-020, Phase X.1). Перевищення → `429` RFC 9457 (`type: .../errors/rate-limit`) з україномовним `detail`. У prod req.ip = реальна клієнтська IP (trustProxy + X-Forwarded-For від Caddy/CF).
- `/auth/login`, `/auth/register`: 10/год/IP. _(🚧 v1.1+ — auth ще не реалізовано, див. ADR-020.)_

Заголовки відповіді: `RateLimit-Limit`, `RateLimit-Remaining`, `RateLimit-Reset`, `Retry-After` (при 429).

> Реалізовано: `apps/api/src/plugins/rate-limit.ts`. Маршрути нижче без `🚧`-позначки — наявні у MVP; з `🚧 v1.1+` — лише спроєктовані (ADR-020). Позначка стоїть у заголовку маршруту або на початку розділу; звіряє `apps/api/src/contract.test.ts` (#140).

---

## 1. Auth

> 🚧 **v1.1+ planned — не реалізовано у MVP.** Soft-launch без auth (ADR-020). Endpoints нижче спроєктовані, але не існують у поточному API; активуються при тригерах ADR-020.

### POST /auth/register

```yaml
request:
  email: string (lower, valid email)
  password: string (min 12, must contain letter+digit)
  display_name: string (optional)
  locale: 'uk' | 'en'  (default 'uk')
response 201:
  user_id: uuid
  email: string
  email_verification_required: true
errors:
  409 EMAIL_TAKEN
  422 VALIDATION
```

### POST /auth/login

```yaml
request: { email, password }
response 200:
  access_token: string # JWT
  user: { id, email, display_name, role, locale, units }
  set-cookie: flatcraft_rt=... # HttpOnly
errors: 401 INVALID_CREDENTIALS
  423 ACCOUNT_LOCKED # після 5 невдалих спроб — 15 хв пауза
```

### POST /auth/refresh

- Cookie `flatcraft_rt` + `X-Csrf-Token`.
- Видає новий access_token, ротує refresh.

### POST /auth/logout

- Інвалідовує refresh у БД, очищає cookie.

### GET /auth/oauth/google/start

- 302 → Google.

### GET /auth/oauth/google/callback

- 302 → web з access token у короткоживучому одноразовому query (одразу обмінюємо на cookie).

### POST /auth/email/verify

- Body: `{ token }`. Token приходить листом.

---

## 2. Account

> 🚧 **v1.1+ planned — не реалізовано у MVP.** Потребує auth (ADR-020). Без облікових записів немає `/account/*`, quota чи GDPR-self-service.

### GET /account/me

- Профіль.

### PATCH /account/me

- `display_name`, `locale`, `units`.

### GET /account/quota

```json
{
  "period_start": "2026-05-01",
  "free_used": 3,
  "free_limit": 10,
  "bonus_until": "2026-06-08T12:00:00Z"
}
```

### POST /account/export-data (GDPR)

- Створює job → email з лінком на JSON-дамп.

### POST /account/delete (GDPR soft-delete з 30-day grace)

- Body: `{ confirm_email: string }`.

### GET /account/sessions

- Список активних refresh-сесій з User-Agent.

### DELETE /account/sessions/{session_id}

---

## 3. Templates / Materials

### GET /templates

- Опубліковані шаблони (`TemplateSummarySchema`). Параметрів запиту немає.

```json
{
  "items": [
    {
      "id": "uuid",
      "slug": "l_bracket",
      "nameUk": "…",
      "nameEn": "…",
      "descriptionUk": "… | null",
      "descriptionEn": "… | null",
      "version": 1,
      "previewImageUrl": "/template-previews/l_bracket.png",
      "isPublished": true,
      "createdAt": "ISO 8601",
      "updatedAt": "ISO 8601"
    }
  ]
}
```

### GET /templates/{slug}

- Те саме плюс опис параметрів і значення за замовчуванням (`TemplateDetailSchema`).
- `404 { "error": "template_not_found" }`.

### GET /products

- Готові вироби на базі шаблонів (`ProductSummarySchema`): `slug`, `name`, `description`,
  `baseTemplateSlug`, `previewImageUrl`, `useCases`, `isPublished`.

### GET /products/{slug}

- Виріб разом із базовим шаблоном (`ProductDetailSchema`).
- `404 { "error": "product_not_found" }`, `422 { "error": "unsupported_base_template" }`.

### GET /materials

```json
{
  "items": [
    {
      "code": "cold_rolled_steel",
      "name_uk": "…",
      "name_en": "…",
      "category": "steel | stainless | aluminum | non_ferrous",
      "thicknesses_mm": [1, 1.5, 2]
    }
  ]
}
```

---

## 4. Drafts (стан проєкту користувача)

> 🚧 **v1.1+ planned — не реалізовано у MVP.** Потребує auth (ADR-020). Параметри виробу живуть у браузері.

### GET /drafts

- Список чернеток поточного користувача (paginated).

### POST /drafts

```yaml
request:
  template_slug: string
  name: string (optional, default 'Untitled')
  parameters: object  # перевіряється проти template.parameters_schema
  material_code: string
  thickness_mm: number
  surface_finish: 'raw' | 'painted' | null
  paint_ral: string | null
response 201:
  id, name, validation_status, validation_errors, created_at
```

### GET /drafts/{id}

### PATCH /drafts/{id}

- Часткове оновлення. Тригерить ре-валідацію.

### POST /drafts/{id}/validate

- Повертає `{ status: 'valid' | 'invalid', errors: [...] }`.

### DELETE /drafts/{id}

---

## 5. Exports (генерація DXF/PDF/STEP)

### POST /exports

```yaml
request:
  template_slug: string       # визначає схему parameters
  parameters: object
  material_code: string
  thickness_mm: number
response 202:
  id: uuid
  status: 'queued'   # далі GET /exports/{id} або /exports/{id}/events
errors:
  400  # тіло не відповідає схемі
  422  # недопустима геометрія, гиб чи матеріал
  429  # понад 30 запитів на годину з однієї адреси (ADR-020)
  403  # тимчасовий бан після 50 запитів понад ліміт (ADR-020)
```

### GET /exports/{id}

Стан завдання (`ExportJobEventSchema`). Завдання живуть у пам'яті процесу: після перезапуску API — `404`.

```json
{
  "id": "uuid",
  "status": "queued | running | done | failed",
  "progress": 100,
  "result": {
    "artifacts": {
      "dxf": { "url": "https://…", "bytes": 12345, "expires_at": "ISO 8601", "s3_key": "…" },
      "pdf": { "url": "https://…", "bytes": 12345, "expires_at": "ISO 8601", "s3_key": "…" }
    }
  }
}
```

- `result` є лише при `done`, `error` (рядок) — лише при `failed`.
- `404 { "error": "job_not_found" }`.

### GET /exports/{id}/events (SSE)

- Безіменні події `data: {…}` з тим самим об'єктом, що й `GET /exports/{id}`: поточний стан одразу, далі кожна зміна. Після `done` чи `failed` потік закривається.

### GET /exports 🚧

- 🚧 v1.1+ planned: історія користувача, потребує auth (ADR-020).

### Observability (Phase 3.3, ADR-032) — preview

**Фаза 3.3 НЕ додає нових публічних endpoints.** Телеметрія пишеться server-side:

- `POST /exports`, `GET /exports/{id}`, `GET /exports/{id}/events` —
  контракт **незмінний**; додається лише persistence (in-memory `JobStore` → таблиця `exports`,
  той самий respond-shape). Клієнт нічого не помічає.
- Події `events` (`export_requested` / `validation_rejected` / `export_completed` /
  `export_failed`) емітить api у своїх хендлерах — це не роут, а серверний запис (`docs/11 §6`).
- **Внутрішній контракт (cad-таймінг):** worker **не має доступу до Postgres** — усі події,
  включно з `cad_started` / `cad_completed` (з `duration_ms`), пише **api**, вимірюючи worker
  round-trip синхронного `/export` (Phase 3.3 PR 2, рішення D3; worker без змін). Payload —
  `packages/types/src/events/` (Zod, `docs/11 §5`), спільне джерело істини для api й майбутнього
  worker-репортингу (як внутрішній BullMQ job payload, §11).
- `web_vital` — тонкий beacon web→api (custom event), не публічний ресурс.

Read-API для `events` у MVP немає: дані споживають digest-cron і майбутня адмінка (ad-hoc SQL).

### Manufacturing feedback (Phase 3.4, ADR-032 §feedback / R-01 mitigation 4)

Замикає self-improvement loop: користувач сканує QR у PDF → відкриває мобільну форму → залишає фідбек про якість деталі → digest агрегує deviation-репорти → калібрування K-фактора.

#### POST /feedback/{exportId}

Приймає фідбек з форми `/f/{exportId}` (web). Без auth. Rate-limit — 20/год/IP.

**Params:**

- `exportId` — UUID з `exports.id`.

**Body (JSON):**

```json
{
  "outcome": "made" | "deviations" | "failed",
  "deviation_description": "полиця +0.3 мм",   // ≤ 500 chars, optional
  "comment": "…",                              // ≤ 1000 chars, required if outcome="failed"
  "locale": "uk" | "en"                        // default "uk"
}
```

**Відповіді:**

- `200 { "status": "received" }` — записано у `export_feedback` + подія `feedback_submitted` у `events`.
- `400` — Zod-валідація (наприклад, `comment` порожній при `outcome=failed`).
- `404 { "error": "export_not_found" }` — невідомий `exportId` (щоб не підказувати, які UUID валідні).
- `429` — перевищено 20/год/IP.

**Приватність:** без PII у `events` — параметри події лише агрегатні (`outcome`, `has_deviation_description: bool`, `has_comment: bool`, `locale`). Сам вміст коментаря + опис відхилення живе тільки у `export_feedback` таблиці (retention 12 міс) — доступ адміну через SQL, не через API.

#### QR-permalink у PDF → export_id (issue #70)

`POST /exports` (внутрішній wire-контракт api→cad-worker, не публічний): api генерує `export_id` (== `job.id` == майбутній `exports.id`) ДО форварду тіла у cad-worker і додає його як поле `export_id: uuid` (Zod `ExportRequestSchema`, optional — web-клієнт його не надсилає, лише api при форварді). cad-worker (`ExportRequest` Pydantic, `export_id: UUID | None`) використовує його для QR у PDF: `{BASE_URL}/f/{export_id}` замість fallback `flatcraft://<slug>/<article>` (не працює на телефонах). Без `export_id` або без env `BASE_URL` — fallback лишається (зворотна сумісність). `BASE_URL` — те саме значення, що `APP_BASE_URL` у api (`infra/compose/docker-compose.prod.yml`), окрема env-змінна для cad-worker-контейнера. DXF — без змін (ADR-024: жодного QR/TEXT у DXF, лише PDF).

#### Густина матеріалу → маса у PDF (issue #261)

`POST /exports` (той самий внутрішній wire-контракт api→cad-worker): api додає поле `density_kg_m3: number` (кг/м³, джерело — таблиця `materials`, див. `MATERIAL_NOT_FOUND` вище) до тіла, яке форвардиться у cad-worker, — клієнтське тіло (`ExportRequestSchema`) цього поля не має й не може його підмінити. cad-worker (`ExportRequest` Pydantic) приймає `density_kg_m3` **обов'язковим** полем (`> 0`, `≤ 25000`; без нього — 422 від схеми, мовчазного дефолту 7850 немає) і передає його у кожен з шести `export_*_pdf` — маса в PDF = об'єм розгортки × `density_kg_m3`.

---

## 6. Donations

> 🚧 **v1.1+ planned — не реалізовано у MVP.** У soft-launch донати на ЗСУ — почесна система: прямі лінки (Monobank банка, UNITED24) у post-export CTA і на `/about`, без `donation_claims`/unlock-flow. Активується при тригері ADR-020 (>$50/міс). `/uploads` (proof) також лишається v1.1+.

### GET /donations/channels

- Перелік активних каналів і їхніх параметрів (банка-лінк, USDT-адреса, UNITED24-лінк).

### POST /donations/claim

```yaml
request:
  channel: 'monobank_banka' | 'united24' | 'usdt'
  amount_uah: number  # юзер вказує суму
  proof_file_id: uuid  # попередньо завантажено через /uploads
response 201:
  claim_id, status: 'pending'
```

### POST /uploads (multipart, для proof)

- Тільки для авторизованих, max 5 MB, тільки `image/*` і `application/pdf`.

---

## 7. Admin

> 🚧 **v1.1+ planned — не реалізовано у MVP.** Потребує auth + ролі (ADR-020).

Усі під префіксом `/admin/...`, потребують `role = admin`.

### GET /admin/users (search, paginate)

### GET /admin/donations/claims (фільтр `status=pending`)

### POST /admin/donations/claims/{id}/approve

### POST /admin/donations/claims/{id}/reject

### GET /admin/exports (моніторинг)

### POST /admin/templates (CRUD)

---

## 8. Webhooks

### POST /webhooks/monobank-acquiring 🚧 (v1.1)

- Підтвердження донату через офіційний шлюз.
- Аутентифікація: HMAC-SHA256 у заголовку `X-Sign`.

---

## 9. Health & Ops

### GET /health

- Liveness: `200 { "status": "ok", "uptime": 123.4, "version": "…" }`, поки процес живий. Базу й Redis не перевіряє.

### GET /readyz 🚧

- 🚧 не реалізовано: 200, якщо база доступна.

### GET /metrics 🚧 (Prometheus exposition format, тільки з internal IP)

> **Примітка (ADR-032):** продуктова телеметрія Phase 3.3 йде в Postgres-таблицю `events`, **не**
> в Prometheus-стек (анти-ціль 14 §5). `/metrics` лишається щонайбільше мінімальним ops-liveness
> (без Grafana/колектора); за непотреби може лишитись нереалізованим.

---

## 10. Версіонування

- Версії в шляху немає (#140). Контракт стабілізуємо після Phase 5. Зміни — тільки додавання полів.
- Зломні зміни — нова версія з паралельним мейнтенансом старої 6 міс.

---

## 11. Що ще потрібно описати (поза цим документом)

- WebSocket/SSE protocol (рамки повідомлень).
- Формат внутрішнього BullMQ-job payload (`packages/types/src/jobs.ts`).
- OpenAPI schema файл — генерується автоматично у CI з Zod.
