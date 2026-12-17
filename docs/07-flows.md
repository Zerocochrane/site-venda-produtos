# 7. Flows and state machines

## 7.1 PF / PJ sign-up and PJ approval

```mermaid
sequenceDiagram
  actor C as Customer
  participant W as Web app
  participant API as API (AuthService)
  participant DB as PostgreSQL
  participant M as Email
  actor E as Employee
  C->>W: Fill sign-up form (PF or PJ)
  W->>W: Zod validation (CPF/CNPJ digits, required fields)
  W->>API: POST /auth/register (+ captcha)
  API->>API: verify captcha, validate, hash password (argon2)
  API->>DB: INSERT users + customer_profiles + addresses (one transaction)
  alt type = PJ
    API->>DB: pj_status = PENDING
    API->>DB: INSERT notifications (PJ_PENDING)
  end
  API-->>W: 201 + tokens
  API->>M: Welcome email (PJ: "em análise")
  Note over W: PJ sees PF prices + "aguardando aprovação"
  E->>API: POST /admin/customers/:id/approve-pj
  API->>DB: pj_status = APPROVED, reviewed_by, reviewed_at + audit_logs
  API->>M: "Sua conta PJ foi aprovada"
  Note over C,W: Next token refresh carries priceType = PJ → PJ prices
```

## 7.2 Login and token refresh

```mermaid
sequenceDiagram
  participant W as Web app
  participant API as API
  participant DB as PostgreSQL
  W->>API: POST /auth/login {email, password}
  API->>DB: find user (active), verify hash
  API->>DB: INSERT refresh_tokens (hash, new family)
  API-->>W: accessToken (15 min) + Set-Cookie rt (30 days, httpOnly)
  Note over W: access token kept in memory only
  W->>API: any call with expired token
  API-->>W: 401 TOKEN_EXPIRED
  W->>API: POST /auth/refresh (cookie rt)
  API->>DB: find token by hash, not revoked, not expired
  alt token already rotated (reuse)
    API->>DB: revoke whole family
    API-->>W: 401 → user must log in again
  else valid
    API->>DB: revoke old, INSERT new (same family)
    API-->>W: new accessToken + new cookie
  end
```

## 7.3 Product creation and publishing

```mermaid
sequenceDiagram
  actor E as Employee
  participant F as Product form
  participant API as API (ProductService)
  participant S as StockService
  participant DB as PostgreSQL
  E->>F: Fill fields, upload pictures
  F->>API: POST /admin/uploads (each picture)
  API-->>F: url, width, height
  E->>F: Save as draft
  F->>API: POST /admin/products (status DRAFT, partial data allowed)
  API->>DB: INSERT products, variants, images, specs
  API->>S: recordMovement(INITIAL, stock) per variant
  API->>DB: INSERT audit_logs (product.create)
  E->>F: Publish
  F->>F: productPublishSchema (same Zod as API) → Publish button enabled only when complete
  F->>API: POST /admin/products/:id/publish
  API->>API: validateForPublish(): images ≥ 1, specs ≥ 1, variants with PF and PJ price, description ≥ 50...
  alt missing fields
    API-->>F: 422 CANNOT_PUBLISH + list of fields
  else complete
    API->>DB: status = PUBLISHED, published_at = now() (DB CHECK as last guard)
    API->>DB: audit_logs (product.publish)
    API-->>F: 200
  end
```

## 7.4 Price resolution

```mermaid
flowchart TD
  A[Variant + caller] --> B{Caller is PJ<br/>and pj_status = APPROVED?}
  B -- yes --> C[list price = price_pj_cents]
  B -- no: visitor, PF, PJ pending/rejected --> D[list price = price_pf_cents]
  C --> E[Find ACTIVE promotions now<br/>target = caller type or BOTH]
  D --> E
  E --> F{Promotion matches?<br/>product / variant listed, or<br/>category = product category<br/>or ancestor if includeSubcategories}
  F -- none --> G[final = list]
  F -- one or more --> H[Compute each discounted price<br/>percent or fixed, min R$ 0,01]
  H --> I[Pick the lowest final price<br/>tie: higher priority, then newest]
  I --> J[PriceQuote: list, final, discount, promotion, priceType]
  G --> J
  J --> K[Installments: max N where<br/>final / N ≥ minimum installment]
```

## 7.5 Checkout and stock reservation

```mermaid
sequenceDiagram
  actor C as Customer
  participant W as Web app
  participant API as CheckoutService
  participant P as PriceResolver
  participant SH as ShippingService
  participant S as StockService
  participant DB as PostgreSQL
  C->>W: Confirm order (review step)
  W->>API: POST /checkout (Idempotency-Key)
  API->>DB: BEGIN
  API->>DB: SELECT variants ... FOR UPDATE (ordered by id)
  API->>P: quoteMany(variants, customer type)
  API->>SH: re-quote chosen option, apply free-shipping rule
  API->>API: compare with what the customer saw
  alt price or stock changed
    API->>DB: ROLLBACK
    API-->>W: 409 PRICE_CHANGED / OUT_OF_STOCK (+ updated cart)
  else ok
    API->>DB: INSERT orders (snapshot: customer type, address, totals)
    API->>DB: INSERT order_items (snapshot: names, list/unit prices, promotion)
    API->>S: reserveForOrder → UPDATE stock, INSERT stock_movements (SALE)
    API->>DB: INSERT order_status_history (→ PENDING_PAYMENT), coupon uses + 1
    API->>DB: DELETE cart items
    API->>DB: COMMIT
    API-->>W: 201 order number
    Note over S: after commit: alerts if any item became LOW / OUT
  end
```

## 7.6 Card payment (credit or debit)

```mermaid
sequenceDiagram
  actor C as Customer
  participant W as Web app
  participant G as Gateway JS SDK
  participant API as PaymentService
  participant PR as PaymentProvider
  participant O as OrderService
  C->>W: Card data + installments (credit) / debit
  W->>G: tokenize(card) — card data goes straight to the gateway
  G-->>W: cardToken
  W->>API: POST /orders/:n/payments {method, cardToken, installments}
  API->>API: check order PENDING_PAYMENT, installments allowed, amount = order total
  API->>PR: createCreditCard / createDebitCard (idempotency key)
  alt debit needs 3-D Secure
    PR-->>API: PENDING + authenticationUrl
    API-->>W: show bank authentication
    Note over W,PR: result arrives by webhook (7.7)
  else approved
    PR-->>API: PAID
    API->>O: markPaid(order) → status PAID, paid_at
    API-->>W: PAID → confirmation page, email
  else refused
    PR-->>API: REFUSED + reason
    API-->>W: show reason, customer retries or chooses Pix (order stays PENDING_PAYMENT)
  end
```

## 7.7 Pix payment, webhook and expiry

```mermaid
sequenceDiagram
  actor C as Customer
  participant W as Web app
  participant API as PaymentService
  participant PR as PaymentProvider / Gateway
  participant DB as PostgreSQL
  participant J as Job (every minute)
  W->>API: POST /orders/:n/payments {method: PIX}
  API->>PR: createPix(amount, expires in X min)
  PR-->>API: copy-paste code, QR code, expiresAt
  API->>DB: INSERT payments (PENDING, pix_expires_at)
  API-->>W: QR code + code + countdown
  loop every 5 s while page is open
    W->>API: GET /orders/:n/payments/:id
  end
  C->>PR: Pays in the bank app
  PR->>API: POST /payments/webhook/:provider (signed)
  API->>DB: INSERT payment_events (unique provider_event_id → duplicates ignored)
  API->>API: verify signature, fetch status from provider
  API->>DB: payment PAID, order PAID + paid_at, history
  API-->>PR: 200
  Note over W: next poll shows "Pagamento confirmado"
  J->>DB: payments PIX PENDING with pix_expires_at < now
  J->>PR: getStatus (last check)
  J->>DB: payment EXPIRED → order CANCELED → stock released (ORDER_CANCELED movements)
```

## 7.8 Stock adjustment and alerts

```mermaid
sequenceDiagram
  actor E as Employee
  participant UI as Stock page
  participant S as StockService
  participant DB as PostgreSQL
  participant A as StockAlertService
  E->>UI: "Ajuste" on an item: new quantity 3, reason "Avaria"
  UI->>S: POST /admin/stock/:variantId/movements
  S->>DB: BEGIN + SELECT variant FOR UPDATE
  S->>DB: UPDATE stock_quantity = 3
  S->>DB: INSERT stock_movements (ADJUSTMENT, -2, balance 3, reason, staff)
  S->>DB: INSERT audit_logs + COMMIT
  S->>A: status changed OK → LOW (3 ≤ threshold 5)
  A->>DB: INSERT notifications (LOW_STOCK) for staff
  UI-->>E: row turns yellow, summary cards update
  Note over A: Restock from 0 → notifyWaitingCustomers(): emails "Avise-me" list
  Note over A: 08:00 daily: digest email with LOW and OUT items (if enabled)
```

## 7.9 Finance report request

```mermaid
sequenceDiagram
  actor A as Admin
  participant UI as /admin/financeiro
  participant API as ReportService
  participant DB as PostgreSQL
  A->>UI: Choose "últimos 12 meses", PF + PJ
  par
    UI->>API: GET /admin/reports/summary
    UI->>API: GET /admin/reports/monthly
    UI->>API: GET /admin/reports/best-sellers
    UI->>API: GET /admin/reports/demographics
    UI->>API: GET /admin/reports/promotions
  end
  API->>API: requireRole(ADMIN) — employees get 403
  API->>DB: aggregate queries on v_paid_order_items (paid_at index)
  API->>API: suppress groups with < 5 customers → "outros"
  API->>DB: INSERT audit_logs (report.view)
  API-->>UI: JSON series → KPI cards, monthly chart, tables, charts
```

## 7.10 State machines

### Order

```mermaid
stateDiagram-v2
  [*] --> PENDING_PAYMENT : checkout
  PENDING_PAYMENT --> PAID : payment approved
  PENDING_PAYMENT --> CANCELED : Pix expired / customer or staff cancels
  PAID --> INVOICED : staff issues invoice
  PAID --> CANCELED : staff cancels (refund)
  INVOICED --> SHIPPED : tracking code added
  SHIPPED --> DELIVERED : delivered
  PAID --> REFUNDED : full refund
  INVOICED --> REFUNDED : full refund
  DELIVERED --> REFUNDED : return accepted
  CANCELED --> [*]
  REFUNDED --> [*]
  DELIVERED --> [*]
```

Stock is released on `→ CANCELED` (movement `ORDER_CANCELED`) and on `→ REFUNDED` only if the goods came back (movement `RETURN`, chosen by staff).

### Payment

```mermaid
stateDiagram-v2
  [*] --> PENDING
  PENDING --> AUTHORIZED : card authorized (capture later)
  AUTHORIZED --> PAID : captured
  PENDING --> PAID : approved / Pix received
  PENDING --> REFUSED : card refused
  PENDING --> EXPIRED : Pix not paid in time
  PENDING --> CANCELED : order canceled
  PAID --> PARTIALLY_REFUNDED : partial refund
  PAID --> REFUNDED : full refund
  PARTIALLY_REFUNDED --> REFUNDED : rest refunded
```

### Promotion

```mermaid
stateDiagram-v2
  [*] --> DRAFT : created
  DRAFT --> SCHEDULED : saved with future start
  DRAFT --> ACTIVE : saved with start ≤ now
  SCHEDULED --> ACTIVE : job at startsAt
  ACTIVE --> PAUSED : pause
  PAUSED --> ACTIVE : resume (before endsAt)
  ACTIVE --> ENDED : job at endsAt / end now
  PAUSED --> ENDED : endsAt passed / end now
  SCHEDULED --> DRAFT : edit back to draft
  ENDED --> [*]
```

### Product

```mermaid
stateDiagram-v2
  [*] --> DRAFT
  DRAFT --> PUBLISHED : publish (all required fields)
  PUBLISHED --> DRAFT : unpublish
  PUBLISHED --> ARCHIVED : archive
  DRAFT --> ARCHIVED : archive
  ARCHIVED --> DRAFT : restore
```

### Stock status (per item)

```mermaid
stateDiagram-v2
  OK --> LOW : quantity ≤ threshold
  LOW --> OUT : quantity = 0
  OK --> OUT : quantity = 0
  OUT --> LOW : restock ≤ threshold
  OUT --> OK : restock > threshold
  LOW --> OK : restock > threshold
  note right of LOW : staff notification
  note right of OUT : staff notification + "Avise-me" on the store
```

## 7.11 Scheduled jobs

| Job | Schedule | Does |
|---|---|---|
| `promotions.syncStatuses` | every minute | SCHEDULED → ACTIVE, ACTIVE/PAUSED → ENDED; clears price cache |
| `payments.expirePix` | every minute | Expired Pix → payment EXPIRED, order CANCELED, stock released |
| `orders.cancelUnpaidCards` | every 15 min | Orders PENDING_PAYMENT with no payment for 24 h → CANCELED, stock released |
| `news.publishScheduled` | every 5 min | SCHEDULED news with `published_at ≤ now` → PUBLISHED |
| `stock.notifyRestocked` | every 10 min | Emails "Avise-me" requests for items back in stock |
| `stock.dailyDigest` | 08:00 BRT | Email with LOW / OUT items |
| `carts.cleanup` | daily 03:00 | Delete expired guest carts |
| `tokens.cleanup` | daily 03:30 | Delete expired refresh / reset tokens |

Only one API instance runs jobs (PostgreSQL advisory lock); every job is idempotent.
