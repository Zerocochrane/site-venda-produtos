# 6. API reference

REST + JSON over HTTPS. Base path: **`/api`**. The full, always-current contract is generated with Swagger at **`/api/docs`** from the Zod schemas; this page is the design reference.

## 6.1 Conventions

| Topic | Rule |
|---|---|
| Auth | `Authorization: Bearer <access token>` (15 min). Refresh token in httpOnly, `Secure`, `SameSite=Lax` cookie `rt`, path `/api/auth`. |
| Access column below | **public** = anyone · **customer** = logged-in customer · **staff** = employee or admin · **admin** = admin only |
| Guest cart | Cookie `cart_token` (httpOnly) when not logged in |
| Money | Integer cents: `"finalPriceCents": 18750` |
| Dates | ISO 8601 UTC: `"2026-12-15T13:00:00.000Z"`; date-only fields `"1985-04-10"` |
| IDs | UUID strings; orders also have `number` |
| Pagination | `?page=1&pageSize=24` → `{ "data": [...], "meta": { "page": 1, "pageSize": 24, "total": 135, "totalPages": 6 } }` (max pageSize 100) |
| Sorting / filters | Query params, documented per endpoint |
| Idempotency | `POST /api/checkout` and payment endpoints accept `Idempotency-Key` header |
| Versioning | Breaking changes get a new prefix (`/api/v2`); additive changes don't |
| Rate limits | Login / register / password reset: 5 per minute per IP+email · public reads: 300/min per IP · everything else: 120/min per user |
| Language | Error messages in pt-BR for display; `code` in English for programs |

### Errors

```json
{
  "error": {
    "code": "VALIDATION_ERROR",
    "message": "Alguns campos precisam ser corrigidos.",
    "details": [
      { "field": "variants[0].pricePjCents", "message": "Informe o preço PJ." },
      { "field": "images", "message": "Adicione pelo menos uma foto." }
    ],
    "requestId": "b3f1c2..."
  }
}
```

| HTTP | `code` | When |
|---|---|---|
| 400 | `BAD_REQUEST` | Malformed request |
| 401 | `UNAUTHENTICATED`, `TOKEN_EXPIRED` | Missing / expired token |
| 403 | `FORBIDDEN` | Role not allowed (e.g. employee on `/api/admin/reports`) |
| 404 | `NOT_FOUND` | Unknown resource or not visible to this user |
| 409 | `CONFLICT`, `OUT_OF_STOCK`, `PRICE_CHANGED`, `ALREADY_PAID` | State conflicts |
| 422 | `VALIDATION_ERROR`, `CANNOT_PUBLISH` | Invalid fields / product incomplete |
| 429 | `RATE_LIMITED` | Too many requests |
| 502 | `PROVIDER_ERROR` | Gateway, shipping or CEP service failed |
| 500 | `INTERNAL_ERROR` | Unexpected |

## 6.2 Endpoints

### Auth and account
| Method | Path | Access | Description |
|---|---|---|---|
| POST | `/auth/register` | public | Sign up PF or PJ (captcha token required) |
| POST | `/auth/login` | public | Customer login → access token + refresh cookie |
| POST | `/auth/staff/login` | public | Staff login (same flow, rejects customers) |
| POST | `/auth/refresh` | public (cookie) | Rotate refresh token, new access token |
| POST | `/auth/logout` | customer/staff | Revoke current refresh token |
| POST | `/auth/logout-all` | customer/staff | Revoke all sessions |
| POST | `/auth/forgot-password` | public | Send reset link (always 204) |
| POST | `/auth/reset-password` | public | Set new password with token |
| POST | `/auth/accept-invite` | public | Staff sets first password with invite token |
| GET | `/me` | customer/staff | Current user, role, customer type, PJ status |
| PUT | `/me` | customer | Update profile (not type, CPF or CNPJ) |
| PUT | `/me/password` | customer/staff | Change password |
| GET/POST | `/me/addresses` | customer | List / create address |
| PUT/DELETE | `/me/addresses/:id` | customer | Update / delete address |
| GET | `/me/orders` | customer | Paginated orders |
| GET | `/me/orders/:number` | customer | Order detail with items, payments, shipment, history |
| GET | `/me/data-export` | customer | LGPD: download personal data (JSON) |
| POST | `/me/delete-request` | customer | LGPD: request account deletion |

### Catalog and search
| Method | Path | Access | Description |
|---|---|---|---|
| GET | `/categories` | public | Category tree (menu) |
| GET | `/categories/by-path/*` | public | Category + breadcrumb + children |
| GET | `/brands` | public | Active brands |
| GET | `/products` | public | List. Filters: `category` (path, includes children), `brand`, `minPrice`, `maxPrice`, `onSale`, `featured`, `new`, `rental`, `q`. Sort: `name`, `price_asc`, `price_desc`, `best_sellers`, `featured`, `newest` |
| GET | `/products/:slug` | public | Product detail with variants and a **price quote per variant** for the caller's customer type |
| GET | `/products/:slug/related` | public | Related products |
| GET | `/products/compare?ids=a,b,c` | public | Up to 4 products side by side |
| GET | `/search/suggest?q=` | public | Autocomplete: up to 6 products + 3 categories |
| GET | `/promotions/active` | public | Products on promotion for the caller's customer type |
| POST | `/stock-alerts` | public | "Avise-me quando chegar" `{variantId, email}` |

### Shipping, cart, checkout, payments
| Method | Path | Access | Description |
|---|---|---|---|
| GET | `/cep/:cep` | public | Address from CEP |
| POST | `/shipping/quote` | public | `{items:[{variantId, quantity}], cep}` → options |
| GET | `/cart` | public | Cart with recalculated prices, discounts, totals, notices |
| POST | `/cart/items` | public | Add `{variantId, quantity}` |
| PATCH | `/cart/items/:id` | public | Change quantity |
| DELETE | `/cart/items/:id` | public | Remove |
| POST | `/cart/coupon` · DELETE `/cart/coupon` | public | Apply / remove coupon |
| POST | `/checkout` | customer | Create order from cart (reserves stock) |
| POST | `/orders/:number/payments` | customer | Start a payment: credit card, debit card or Pix |
| GET | `/orders/:number/payments/:id` | customer | Payment status (Pix polling) |
| POST | `/payments/webhook/:provider` | gateway (signed) | Gateway notifications |

### Rental and content
| Method | Path | Access | Description |
|---|---|---|---|
| POST | `/rentals` | public | Rental request |
| GET | `/banners?position=HOME_HERO` | public | Active banners |
| GET | `/pages/:slug` | public | Institutional page |
| GET | `/news` · `/news/:slug` | public | Published news |
| POST | `/newsletter` | public | Subscribe |
| GET | `/newsletter/unsubscribe?token=` | public | Unsubscribe |
| POST | `/contact` | public | Contact message (captcha) |
| GET | `/settings/public` | public | Store info, free-shipping threshold, enabled payment methods, max installments |

### Admin (`/api/admin/...`)
| Method | Path | Access | Description |
|---|---|---|---|
| GET | `/admin/overview` | staff | Today's orders, to ship, low/out stock counts, latest news, new customers |
| GET | `/admin/notifications` · POST `/admin/notifications/:id/read` | staff | Notifications |
| POST | `/admin/uploads` | staff | Upload image (multipart) → `{url, width, height}` |
| GET/POST | `/admin/products` | staff | List (filters: status, category, brand, stock status, q) / create draft |
| GET/PUT | `/admin/products/:id` | staff | Read / update (draft or published) |
| GET | `/admin/products/:id/publish-check` | staff | Missing fields list |
| POST | `/admin/products/:id/publish` | staff | Publish (422 `CANNOT_PUBLISH` with missing fields) |
| POST | `/admin/products/:id/unpublish` · `/archive` | staff | Back to draft / archive |
| GET/POST/PUT | `/admin/categories[/:id]` · `/admin/categories/reorder` | staff | Categories |
| GET/POST/PUT | `/admin/brands[/:id]` | staff | Brands |
| GET/POST | `/admin/news` · GET/PUT/DELETE `/admin/news/:id` | staff | News |
| GET/POST | `/admin/promotions` | staff | List / create |
| GET/PUT/DELETE | `/admin/promotions/:id` | staff | Read / update / delete (drafts only) |
| POST | `/admin/promotions/preview` | staff | Affected products with prices before → after, conflicts |
| POST | `/admin/promotions/:id/pause` · `/resume` · `/end-now` · `/duplicate` | staff | Lifecycle |
| GET | `/admin/stock` | staff | Stock table. Filters: `status` (OK/LOW/OUT), `category`, `q`; sort |
| GET | `/admin/stock/summary` | staff | Counts OK / LOW / OUT |
| GET | `/admin/stock/:variantId/movements` | staff | Movement history |
| POST | `/admin/stock/:variantId/movements` | staff | Restock / adjustment / loss / return |
| PATCH | `/admin/stock/:variantId/threshold` · `/admin/products/:id/threshold` | staff | Change thresholds |
| GET | `/admin/stock/export?format=csv\|xlsx` | staff | Export |
| GET | `/admin/orders` · `/admin/orders/:number` | staff | Orders |
| POST | `/admin/orders/:number/status` | staff | Change status `{to, note, trackingCode?}` |
| POST | `/admin/orders/:number/cancel` | staff | Cancel (releases stock, refunds if paid) |
| POST | `/admin/payments/:id/refund` | admin | Full / partial refund |
| GET | `/admin/customers` · `/admin/customers/:id` | staff | Customers (search, type, PJ status) |
| POST | `/admin/customers/:id/approve-pj` · `/reject-pj` | staff | PJ approval |
| GET/PATCH | `/admin/rentals[/:id]` | staff | Rental requests |
| GET/PATCH | `/admin/contact-messages[/:id]` | staff | Contact messages |
| GET | `/admin/newsletter/export` | staff | Subscribers CSV |
| GET | `/admin/reports/summary` | **admin** | KPIs with previous-period comparison |
| GET | `/admin/reports/monthly` | **admin** | Month-by-month series |
| GET | `/admin/reports/best-sellers?by=units\|revenue&limit=10` | **admin** | Best products and categories |
| GET | `/admin/reports/demographics` | **admin** | PF/PJ, age, gender, state, city, payment methods |
| GET | `/admin/reports/promotions` | **admin** | Revenue and discount per promotion |
| GET | `/admin/reports/export?type=&format=csv\|xlsx` | **admin** | Export |
| GET/POST/PUT | `/admin/banners`, `/admin/pages`, `/admin/coupons` | **admin** | Content admin |
| GET/POST | `/admin/staff` · PATCH `/admin/staff/:id` | **admin** | Invite / change role / deactivate |
| GET/PUT | `/admin/settings` | **admin** | Store settings |
| GET | `/admin/audit-log` | **admin** | Filter by user, entity, action, date |

All report endpoints accept `from`, `to` (ISO dates, default last 12 months), `category`, `customerType` (`PF`/`PJ`).

## 6.3 Examples

### Sign up PJ
`POST /api/auth/register`
```json
{
  "type": "PJ",
  "email": "compras@clinicaexemplo.com.br",
  "password": "********",
  "companyName": "Clínica Exemplo Ltda",
  "cnpj": "12.345.678/0001-95",
  "stateRegistration": "ISENTO",
  "contactName": "Carlos Souza",
  "mobilePhone": "(85) 99999-0000",
  "address": { "cep": "60000-000", "street": "Rua A", "number": "10", "neighborhood": "Centro", "city": "Fortaleza", "state": "CE" },
  "newsletterOptIn": true,
  "captchaToken": "..."
}
```
`201` → `{ "user": { "id": "...", "role": "CUSTOMER", "customerType": "PJ", "pjStatus": "PENDING" }, "accessToken": "..." }`

### Product detail (approved PJ caller)
`GET /api/products/curativo-aquacel-foam-15x15`
```json
{
  "id": "…", "name": "Curativo Aquacel Foam 15 x 15 cm - Convatec", "slug": "curativo-aquacel-foam-15x15",
  "brand": { "name": "Convatec", "slug": "convatec" },
  "breadcrumb": [{ "name": "Curativos", "path": "curativos" }, { "name": "Espumas", "path": "curativos/espumas" }],
  "images": [{ "url": "https://cdn…/aquacel-1.webp", "alt": "Curativo Aquacel Foam" }],
  "specs": [{ "label": "Modelo", "value": "15 x 15 cm" }, { "label": "Marca", "value": "Convatec" }],
  "variantOptionName": null,
  "variants": [{
    "id": "…", "sku": "AQF-1515", "optionValue": null, "inStock": true, "maxQuantity": 10,
    "price": {
      "priceType": "PJ",
      "listPriceCents": 16900, "finalPriceCents": 14365, "discountCents": 2535, "discountPercent": 15,
      "promotion": { "id": "…", "badgeText": "OFERTA", "endsAt": "2026-12-22T03:00:00.000Z" },
      "installments": { "max": 2, "valueCents": 7183, "interestFree": true }
    }
  }]
}
```
Stock quantity is not exposed to the public; `maxQuantity` is capped at the available stock.

### Checkout
`POST /api/checkout` (header `Idempotency-Key: 7f9c…`)
```json
{ "shippingAddressId": "…", "billingAddressId": null, "shippingOptionId": "correios-sedex", "customerNotes": "" }
```
`201` → `{ "order": { "number": 10234, "status": "PENDING_PAYMENT", "totalCents": 35500 } }`
`409 OUT_OF_STOCK` with `details: [{ "variantId": "…", "available": 1 }]` or `409 PRICE_CHANGED` with the new cart.

### Start a payment
`POST /api/orders/10234/payments`
```json
{ "method": "CREDIT_CARD", "cardToken": "tok_…", "installments": 3 }
```
```json
{ "method": "PIX" }
```
Pix response: `{ "paymentId": "…", "status": "PENDING", "pixCopyPaste": "00020126…", "pixQrCodeBase64": "iVBOR…", "pixExpiresAt": "…" }`
Card response: `{ "paymentId": "…", "status": "PAID" }` or `{ "status": "REFUSED", "refusalReason": "Cartão recusado pelo banco" }`.
Debit card may return `{ "status": "PENDING", "authenticationUrl": "…" }` for 3-D Secure.

### Create a promotion by product type
`POST /api/admin/promotions`
```json
{
  "name": "Semana dos curativos PJ",
  "badgeText": "OFERTA",
  "discountType": "PERCENT",
  "discountValue": 15,
  "scope": "CATEGORIES",
  "categoryIds": ["<curativos>"],
  "includeSubcategories": true,
  "target": "PJ",
  "startsAt": "2026-12-16T11:00:00.000Z",
  "endsAt": "2026-12-23T02:59:59.000Z"
}
```
Scope by products uses `"scope": "PRODUCTS", "items": [{ "productId": "…" }, { "productId": "…", "variantId": "…" }]`.

### Stock adjustment
`POST /api/admin/stock/<variantId>/movements`
```json
{ "type": "ADJUSTMENT", "newQuantity": 7, "reason": "Contagem de inventário 15/12" }
```
```json
{ "type": "RESTOCK", "quantity": 20, "reason": "NF 4521 - Fornecedor X" }
```
`201` → `{ "movement": { "type": "ADJUSTMENT", "quantity": -3, "balanceAfter": 7 }, "stockStatus": "OK" }`

### Finance report: month by month
`GET /api/admin/reports/monthly?from=2026-01-01&to=2026-12-31&customerType=PJ`
```json
{
  "data": [
    { "month": "2026-01", "revenueCents": 4523000, "orders": 61, "units": 412, "averageOrderCents": 74147,
      "previousYear": { "revenueCents": 0, "orders": 0, "units": 0 } }
  ]
}
```
An employee calling this endpoint gets `403 FORBIDDEN`.
