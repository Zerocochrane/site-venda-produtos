# 8. Security and LGPD

## 8.1 Authentication

| Item | Rule |
|---|---|
| Passwords | argon2id (memory 19 MiB, t=2, p=1) or bcrypt cost 12. Minimum 8 characters, checked against a list of common passwords. |
| Access token | JWT HS256, 15 min, claims `sub`, `role`, `priceType`. Kept in memory in the browser (never localStorage). |
| Refresh token | Random 256-bit, stored as SHA-256 hash, 30 days, rotated on each use; reuse of an old token revokes the whole family. Cookie `httpOnly`, `Secure`, `SameSite=Lax`, path `/api/auth`. |
| Staff accounts | Created by invite (single-use link, 48 h); `mustChangePassword` on first login. Optional TOTP 2FA for admins. Deactivating a user revokes all sessions. |
| Brute force | 5 login attempts per minute per IP + email; progressive delay; captcha after 3 failures. |
| Password reset | Single-use token, 1 h, same response whether the email exists or not. |

## 8.2 Authorization

- Every `/api/admin/*` route declares `requireRole('EMPLOYEE','ADMIN')` or `requireRole('ADMIN')` (see the permission table in 04-class-diagrams.md §4.9).
- Customers only reach their own data: every customer query filters by `userId` from the token, never from the request body or URL.
- The frontend hides what a role can't use, but **the API is the only authority**. Tests cover 403 for each admin-only route (11-testing.md).
- Prices: the customer type comes from the token (`priceType`), never from the request.

## 8.3 OWASP Top 10 checklist

| Risk | Measures |
|---|---|
| A01 Broken access control | Role middleware, ownership filters, 403/404 tests, IDs are UUIDs, order lookups by `number` always scoped to the user |
| A02 Cryptographic failures | HTTPS only (HSTS), TLS to the database, secrets in the host's secret manager, hashed tokens and passwords |
| A03 Injection | Prisma parameterized queries; raw SQL only with tagged templates (`$queryRaw\`...\``); Zod validation on every input; HTML sanitized (DOMPurify / sanitize-html allow-list) |
| A04 Insecure design | Business rules in services + DB constraints; price and stock recalculated server-side at checkout; idempotency keys |
| A05 Security misconfiguration | helmet (CSP, frame-ancestors none, nosniff), CORS limited to the site origin, no stack traces in responses, Swagger disabled in production or behind admin login |
| A06 Vulnerable components | Dependabot / `npm audit` in CI, monthly updates (maintenance plan) |
| A07 Identification and auth failures | See 8.1 |
| A08 Software and data integrity | Lockfile committed, CI from protected `main`, webhook signatures verified, uploads checked by magic number |
| A09 Logging and monitoring | pino structured logs with request ID, audit log of staff actions, Sentry alerts, no personal data or tokens in logs |
| A10 SSRF | Server only calls a fixed list of integration hosts; image URLs are uploaded files, never fetched from user-supplied URLs |

## 8.4 Payments (PCI)

- Card data is entered in fields provided by the gateway's JS SDK and goes **directly** to the gateway; our server receives only a token. This keeps the store in the simplest PCI category (SAQ-A).
- We store only brand, last 4 digits, installments and the gateway transaction ID.
- Webhooks: signature verified, event stored once (`payment_events` unique key), status re-read from the gateway before changing an order.
- Amounts are always computed on the server from the order; the browser never sends a price.

## 8.5 File uploads

- Only staff can upload. Images only (JPEG, PNG, WebP), max 5 MB, type checked by content, re-encoded to WebP with `sharp` (removes EXIF/GPS data), random file names.
- Stored in object storage, served through the CDN; the bucket is not publicly listable.

## 8.6 LGPD (Lei Geral de Proteção de Dados)

| Topic | How the system handles it |
|---|---|
| Legal bases | Contract (orders, delivery), legal obligation (tax records), consent (newsletter, marketing cookies), legitimate interest (fraud prevention, aggregated reports) |
| Data collected | Only what the store needs. Birth date and gender are asked of PF customers to produce **aggregated** demographics; gender has "Prefiro não informar". The privacy policy explains this. |
| Consent | Newsletter and marketing opt-in unchecked by default, timestamp stored (`marketing_consent_at`, `newsletter_subscribers.consent_at`). Cookie banner: analytics/ads scripts load only after consent. |
| Access and portability | `GET /api/me/data-export` returns the customer's data as JSON |
| Deletion | `POST /api/me/delete-request` → staff anonymize the account (name, email, CPF/CNPJ, phones, addresses replaced). Orders are kept anonymized for tax/accounting (5 years). |
| Reports | Aggregated only; groups with fewer than 5 customers become "outros"; no export of individual customer data from the finance report; every report view is audited. |
| Staff access | Employees see customer data only as needed to process orders; the audit log records who viewed/changed what. |
| Retention | Guest carts 30 days, refresh tokens until expiry, contact messages 2 years, audit logs 5 years, backups 30 days. |
| Incidents | Sentry + log alerts; incident response: contain, assess, notify the client within 24 h so they can notify ANPD and customers when required. |
| Data controller / processor | Prohospital is the controller; the developer and hosting/email/payment providers are processors. A DPO / contact email is listed in the privacy policy. |

## 8.7 Secrets and environment variables

Never committed. `.env.example` lists names only. Production values live in OCI Vault (or env files on the OCI VM readable only by the deploy user). The VM accepts no SSH from the internet: admin access goes through OCI Bastion (see 10-deployment-operations.md §10.2).

| Variable | Used for |
|---|---|
| `DATABASE_URL` | PostgreSQL connection (TLS) |
| `JWT_ACCESS_SECRET` | Signing access tokens (≥ 32 random bytes) |
| `REFRESH_TOKEN_PEPPER` | Extra secret mixed into refresh-token hashes |
| `PAYMENT_PROVIDER`, `PAYMENT_API_KEY`, `PAYMENT_PUBLIC_KEY`, `PAYMENT_WEBHOOK_SECRET` | Gateway (to be defined) |
| `SHIPPING_API_TOKEN` | Melhor Envio / Correios |
| `EMAIL_PROVIDER_API_KEY`, `EMAIL_FROM` | Transactional email |
| `STORAGE_BUCKET`, `STORAGE_ACCESS_KEY`, `STORAGE_SECRET_KEY`, `STORAGE_ENDPOINT`, `CDN_BASE_URL` | Images on OCI Object Storage (S3-compatible API, customer secret key) |
| `CAPTCHA_SECRET`, `VITE_CAPTCHA_SITE_KEY` | Captcha |
| `SENTRY_DSN`, `VITE_SENTRY_DSN` | Error tracking |
| `SEED_ADMIN_EMAIL`, `SEED_ADMIN_NAME` | First admin (seed only) |
