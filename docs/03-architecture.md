# 3. Architecture

## 3.1 System context

```mermaid
flowchart TB
  subgraph Users
    C[Customers PF / PJ<br/>browser, mobile]
    S[Staff: employees and admins<br/>browser]
  end

  subgraph Prohospital store
    WEB[Web app<br/>React + Vite SSR]
    API[REST API<br/>Node.js + Express]
    DB[(PostgreSQL 16)]
    JOBS[Scheduled jobs<br/>node-cron in the API process]
  end

  OBJ[(OCI Object Storage<br/>+ Cloudflare CDN)]
  PAY[Payment gateway<br/>credit, debit, Pix<br/>to be chosen]
  SHIP[Melhor Envio / Correios]
  CEP[ViaCEP]
  MAIL[Email provider<br/>SES / Resend / SendGrid]
  CAP[Captcha<br/>Turnstile / reCAPTCHA]
  AN[GA4 / GTM / Meta Pixel]
  SEN[Sentry]

  C --> WEB
  S --> WEB
  WEB -->|HTTPS JSON| API
  API --> DB
  JOBS --> DB
  API --> OBJ
  WEB -->|images via CDN| OBJ
  API --> PAY
  PAY -->|webhooks| API
  WEB -->|card tokenization JS SDK| PAY
  API --> SHIP
  API --> CEP
  API --> MAIL
  JOBS --> MAIL
  WEB --> CAP
  API --> CAP
  WEB --> AN
  WEB --> SEN
  API --> SEN
```

## 3.2 Containers

| Container | Technology | Responsibility |
|---|---|---|
| **Web app** (`client/`) | React 18, Vite, TypeScript, React Router, TanStack Query, Tailwind, React Hook Form + Zod, Recharts | Storefront and admin panel. Public pages rendered on the server (Vite SSR) for SEO; admin panel is a client-side bundle loaded under `/admin`. |
| **API** (`server/`) | Node.js 20, Express, TypeScript, Prisma 7, Zod, pino | Business rules, auth, persistence, integrations, webhooks. Stateless: can run several instances. |
| **Jobs** | node-cron inside the API (one instance holds a PostgreSQL advisory lock) | Promotion status changes, Pix expiry, abandoned carts, stock alert emails, daily low-stock email, scheduled news. |
| **Database** | PostgreSQL 16 (container on the OCI VM, data on a block volume) | All data. Full-text search with `unaccent` and `pg_trgm`. |
| **Object storage** | OCI Object Storage + Cloudflare CDN | Product, news and banner pictures; database backups. |
| **Shared package** (`packages/shared/`) | TypeScript | Zod schemas, enums, price/installment helpers and types used by both client and server. |

## 3.3 Repository structure

```text
site-venda-produtos/
├── client/                     # React app (store + admin)
│   ├── src/
│   │   ├── app/                # router, providers, SSR entry points
│   │   ├── api/                # API client (fetch + auth refresh), query keys
│   │   ├── components/         # design system: Button, Input, Price, ProductCard...
│   │   ├── features/
│   │   │   ├── catalog/        # category, product, search pages
│   │   │   ├── cart/  checkout/  account/  rental/  content/
│   │   │   └── admin/          # overview, products, news, promotions, stock,
│   │   │                       # orders, customers, reports, staff, settings
│   │   ├── hooks/  lib/  styles/
│   │   └── main.tsx
│   └── vite.config.ts
├── server/
│   ├── prisma/
│   │   ├── schema.prisma       # from docs/database/schema.prisma
│   │   ├── migrations/
│   │   └── seed.ts
│   ├── prisma.config.ts
│   └── src/
│       ├── app.ts  server.ts  config.ts
│       ├── middleware/         # auth, requireRole, validate, rateLimit, errorHandler, audit
│       ├── modules/            # one folder per domain module (see 3.4)
│       │   └── <module>/  <module>.routes.ts  .controller.ts  .service.ts  .repository.ts  .schemas.ts
│       ├── integrations/       # payment providers, shipping, cep, email, storage, captcha
│       ├── jobs/               # scheduled tasks
│       └── lib/                # prisma client, logger, money, errors, slug, cpf/cnpj
├── packages/shared/            # zod schemas, enums, types shared by client and server
├── docs/                       # this documentation
├── docker-compose.yml          # postgres + adminer for local dev
└── .github/workflows/ci.yml
```

## 3.4 Backend modules

```mermaid
flowchart LR
  subgraph HTTP
    R[Routes] --> MW[Middleware<br/>auth · requireRole · validate · rateLimit · audit]
    MW --> CT[Controllers]
  end
  CT --> SV[Services<br/>business rules]
  SV --> RP[Repositories<br/>Prisma]
  RP --> DB[(PostgreSQL)]
  SV --> INT[Integrations<br/>payment · shipping · cep · email · storage]
  SV --> EV[Domain events<br/>in-process]
  EV --> NT[Notifications · Audit · Emails]
```

| Module | Main responsibilities | Key services |
|---|---|---|
| `auth` | Sign-up PF/PJ, login, refresh, logout, password reset, staff invites | `AuthService`, `TokenService` |
| `customers` | Profile, addresses, PJ approval | `CustomerService` |
| `staff` | Create / deactivate employees and admins | `StaffService` |
| `catalog` | Categories, brands, products, variants, images, specs, search | `CategoryService`, `ProductService`, `SearchService` |
| `pricing` | Price for a customer type + best promotion; installments | `PriceResolver`, `InstallmentCalculator` |
| `promotions` | Promotions CRUD, preview, status lifecycle | `PromotionService` |
| `stock` | Stock movements, status, alerts | `StockService` |
| `cart` | Cart, coupon, totals | `CartService`, `CouponService` |
| `shipping` | CEP lookup, quotes, free-shipping rule | `ShippingService` |
| `orders` | Checkout, status changes, cancellation | `CheckoutService`, `OrderService` |
| `payments` | Payment creation, webhooks, refunds | `PaymentService`, `PaymentProvider` (interface) |
| `rental` | Rental requests | `RentalService` |
| `content` | Banners, pages, news, newsletter, contact | `NewsService`, `PageService`, ... |
| `reports` | Finance report queries and export | `ReportService` |
| `admin` | Overview, notifications, audit log, settings | `OverviewService`, `NotificationService`, `AuditService`, `SettingsService` |

Class diagrams for these services are in [04-class-diagrams.md](04-class-diagrams.md).

### Dependency rules
- Controllers only parse/validate input and call **one** service method; no Prisma calls in controllers.
- Services hold the business rules and transactions (`prisma.$transaction`).
- Prices are always calculated by `PriceResolver`. Stock is always changed by `StockService`. Nothing else writes those columns.
- Modules talk to each other through services, never through another module's repository.
- Side effects (emails, notifications, audit) are triggered by domain events after the transaction commits.

## 3.5 Request lifecycle

```mermaid
sequenceDiagram
  participant B as Browser
  participant M as Middleware
  participant C as Controller
  participant S as Service
  participant P as Prisma / PostgreSQL
  B->>M: HTTPS request (+ Bearer access token)
  M->>M: requestId, helmet, CORS, rate limit
  M->>M: authenticate (JWT) → req.user {id, role, customerType, pjStatus}
  M->>M: requireRole(...) → 403 if not allowed
  M->>M: validate(zodSchema) → 422 with field errors
  M->>C: typed input
  C->>S: service.method(input, actor)
  S->>P: queries / transaction
  P-->>S: rows
  S-->>C: DTO
  C-->>B: 200 JSON
  Note over M,B: Errors → errorHandler → {error:{code,message,details}} + log with requestId
```

## 3.6 Frontend architecture

- **Routing** (React Router):

| Area | Routes |
|---|---|
| Store | `/`, `/:categoryPath*`, `/produto/:slug`, `/busca`, `/promocoes`, `/comparar`, `/carrinho`, `/checkout/*`, `/pedido/:number/confirmado`, `/locacao/*`, `/noticias`, `/noticias/:slug`, `/pagina/:slug`, `/contato` |
| Account | `/entrar`, `/cadastro` (`?tipo=pj`), `/recuperar-senha`, `/central-do-cliente/*` |
| Admin | `/admin/entrar`, `/admin`, `/admin/produtos/*`, `/admin/noticias/*`, `/admin/promocoes/*`, `/admin/estoque`, `/admin/pedidos/*`, `/admin/clientes/*`, `/admin/locacoes`, `/admin/mensagens`, `/admin/categorias`, `/admin/marcas` · admin only: `/admin/financeiro`, `/admin/equipe`, `/admin/banners`, `/admin/paginas`, `/admin/cupons`, `/admin/configuracoes`, `/admin/auditoria` |

- **Server state:** TanStack Query (cache keys per customer type so PF and PJ prices never mix).
- **Client state:** Zustand for auth session and mini-cart; forms with React Hook Form + shared Zod schemas.
- **Auth:** access token in memory, refresh token in an httpOnly cookie; `useAuth()` exposes the user, role and customer type; `<RequireRole roles={['ADMIN']}>` guards routes.
- **Rendering:** store pages are rendered on the server (Vite SSR with streaming) for SEO and fast first paint; the admin bundle is lazy-loaded and rendered on the client.
- **Design system:** Tailwind tokens (brand red, yellow highlight, neutral greys), accessible components, pt-BR formatters (`formatBRL`, `formatDate`).

## 3.7 Deployment view

Hosting is **Oracle Cloud Infrastructure (OCI), São Paulo**: one VM.Standard.A1.Flex (Ampere ARM, 2 OCPUs, 12 GB RAM) running everything with Docker Compose, inside OCI's Always Free tier.

```mermaid
flowchart LR
  U[Users] --> CDN[Cloudflare<br/>DNS · TLS · CDN]
  GW[Payment gateway] -->|webhook| CDN
  subgraph OCI["OCI São Paulo"]
    subgraph VM["VM A1.Flex · 2 OCPU · 12 GB · Docker Compose"]
      CADDY[Caddy] --> WEBAPP[web: React SSR]
      CADDY --> APIS[api x2: Node.js]
      APIS --> PG[(PostgreSQL 16)]
    end
    PG --- BV[(Block volume 100 GB)]
    APIS --> OBJ[(Object Storage<br/>media + backups)]
  end
  CDN --> CADDY
  CDN -->|images| OBJ
```

Environments: local (`docker compose`), staging and production (both on the OCI VM at launch). Setup, cost, provider comparison and backups are in [10-deployment-operations.md](10-deployment-operations.md).

## 3.8 Architecture decisions

| # | Decision | Why | Alternatives considered |
|---|---|---|---|
| AD-01 | Monorepo with npm workspaces (`client`, `server`, `packages/shared`) | One repo, shared validation schemas and types | Separate repos |
| AD-02 | PostgreSQL + Prisma 7 | Relational data (orders, prices per customer type, category tree), transactions, full-text search; Prisma gives typed queries and migrations | MongoDB, MySQL, TypeORM |
| AD-03 | Money as integer cents | No floating-point errors | `numeric` + decimal library |
| AD-04 | Prices and stock on `ProductVariant`; every product has ≥ 1 variant | One code path for cart, stock, promotions and reports | Prices on product with optional variants |
| AD-05 | Stock ledger (`stock_movements`) + cached quantity on the variant, updated in the same transaction with a row lock | Full history and fast reads; no overselling | Quantity only, or ledger only |
| AD-06 | Order snapshot (names, prices, customer type, address) | Reports and order history stay correct after edits | Join to live product data |
| AD-07 | `PaymentProvider` interface + fake provider | Gateway not chosen yet; checkout can be built and tested now | Hard-code one gateway |
| AD-08 | JWT access token (15 min) + rotating refresh token in httpOnly cookie | Stateless API, safe against XSS token theft, revocable | Server sessions |
| AD-09 | Vite SSR for store pages (**proposed**, to confirm in #25) | SEO for a new store; keeps React + Vite stack | Next.js (different stack), pre-render only |
| AD-10 | Jobs in the API process with an advisory lock | Simple to host; enough for this volume | Separate worker + queue (BullMQ) |
| AD-11 | Host on **OCI São Paulo**, one Ampere A1 VM (2 OCPU / 12 GB) with Docker Compose and self-managed PostgreSQL | ≈ US$ 0–1/month inside Always Free (US$ 34.65 at list price) vs US$ 114–161 on AWS and US$ 123–149 on Azure for the same machine (prices of 17/12/2026, see 10.4) | AWS EC2 (Graviton), Azure VMs (Cobalt), managed PostgreSQL |
