# 11. Testing strategy

## 11.1 Test levels

| Level | Tool | What | Runs |
|---|---|---|---|
| Unit | Vitest | Pure rules: price resolution, installments, promotion matching, CPF/CNPJ, stock status, report aggregation helpers, Zod schemas | Every push |
| Integration (API) | Vitest + Supertest + PostgreSQL (CI service / Testcontainers) | Routes with a real database: auth, permissions, catalog, cart, checkout, stock, promotions, reports, webhooks | Every push |
| Database rules | PGlite smoke test (`docs/database/tests/smoke.mjs`) + migration test | CHECK constraints, triggers, views | Every push |
| Component | Vitest + Testing Library | Forms (product form required fields, sign-up PF/PJ), Price component, stock table | Every push |
| End-to-end | Playwright | Main user journeys on staging (fake / sandbox payments) | Merge to `main` + before release |
| Accessibility | axe (Playwright) + Lighthouse CI | Store and admin key pages | Before release |
| Performance | Lighthouse CI, k6 for API reads and checkout | Budgets in NFR-01 | Before release |

Coverage target: ≥ 80% lines on `pricing`, `promotions`, `stock`, `orders`, `payments`, `reports` modules.

## 11.2 Key test cases

### Prices and promotions
| ID | Case | Expected |
|---|---|---|
| T-PR-01 | Visitor / PF views product | PF price |
| T-PR-02 | Approved PJ views product | PJ price, "Preço PJ" tag |
| T-PR-03 | Pending or rejected PJ | PF price |
| T-PR-04 | Promotion PJ-only, PF caller | No discount |
| T-PR-05 | Category promotion with subcategories, product in grandchild category | Discount applied |
| T-PR-06 | Same category, `includeSubcategories = false` | Only direct category products |
| T-PR-07 | Two promotions (10% and R$ 30 off on R$ 200) | R$ 170 (best price), not stacked |
| T-PR-08 | Promotion before start / after end / paused | No discount |
| T-PR-09 | Fixed discount larger than price | Final price R$ 0,01 |
| T-PR-10 | Product added to category after promotion started | Discount applied |
| T-PR-11 | Installments: R$ 143,65, min installment R$ 50 | Max 2× |

### Products
| ID | Case | Expected |
|---|---|---|
| T-PD-01 | Publish with each required field missing (one test per field) | 422 `CANNOT_PUBLISH` listing that field |
| T-PD-02 | Save draft with only a name | 201 |
| T-PD-03 | PJ price higher than PF price | Saved with warning |
| T-PD-04 | Initial stock 10 | One `INITIAL` movement of +10 |

### Stock
| ID | Case | Expected |
|---|---|---|
| T-ST-01 | Sale of 6 with stock 10, threshold 5 | Stock 4, status LOW, staff notification |
| T-ST-02 | 2 parallel checkouts for the last unit | One succeeds, the other gets 409 `OUT_OF_STOCK` |
| T-ST-03 | Order canceled / Pix expired | Stock back, `ORDER_CANCELED` movement |
| T-ST-04 | Adjustment without reason | 422 |
| T-ST-05 | Adjustment to negative | 422 |
| T-ST-06 | Restock from 0 with "Avise-me" requests | Emails sent, requests marked notified |
| T-ST-07 | Variant without own threshold | Uses product threshold |
| T-ST-08 | Sum of movements = stock quantity after a random sequence of operations | Always true (property test) |

### Payments
| ID | Case | Expected |
|---|---|---|
| T-PA-01 | Credit card approved, 3× | Order PAID, paid_at set |
| T-PA-02 | Credit card refused, then Pix | First payment REFUSED, order stays PENDING_PAYMENT, Pix created |
| T-PA-03 | Debit card with 3× installments | 422 |
| T-PA-04 | Pix paid via webhook | Order PAID |
| T-PA-05 | Same webhook twice | Processed once |
| T-PA-06 | Webhook with bad signature | 401, nothing changes |
| T-PA-07 | Pix expired | Payment EXPIRED, order CANCELED, stock released |
| T-PA-08 | Refund partial then full | PARTIALLY_REFUNDED then REFUNDED |

### Permissions
| ID | Case | Expected |
|---|---|---|
| T-AU-01 | Employee calls every admin-only route (reports, staff, settings, banners, pages, coupons, audit) | 403 for each (table-driven test over the route list) |
| T-AU-02 | Customer calls any `/api/admin/*` route | 403 |
| T-AU-03 | Customer reads another customer's order | 404 |
| T-AU-04 | Deactivated staff with valid refresh token | 401 |
| T-AU-05 | Refresh token reused | Family revoked |

### Finance report
| ID | Case | Expected |
|---|---|---|
| T-RP-01 | Fixture of known orders (paid, canceled, refunded, pending) | Totals equal hand-calculated values; canceled/pending excluded |
| T-RP-02 | Order paid at 23:30 BRT on 31/01 | Counted in January (not February UTC) |
| T-RP-03 | Product price changed after sale | Report uses sale price |
| T-RP-04 | City with 3 customers | Shown as "outros" |
| T-RP-05 | Months without sales | Returned with zeros |
| T-RP-06 | PF/PJ filter | Only that type |

## 11.3 End-to-end journeys (Playwright)

1. Visitor searches "cateter" (no accent) → opens product → calculates shipping → adds to cart → signs up PF → pays with Pix (sandbox) → sees order in Central do Cliente.
2. PJ signs up → sees PF prices + pending notice → employee approves → PJ sees PJ prices → buys with credit card in 3×.
3. Employee creates a product: tries to publish incomplete (sees errors) → completes → publishes → product appears in the category.
4. Employee creates a category promotion for PJ → preview → product shows discount only for PJ.
5. Employee records a loss on the stock page → item turns LOW → notification appears.
6. Admin opens the finance report → changes filters → exports Excel. Employee opening `/admin/financeiro` is redirected / sees "sem permissão".

## 11.4 Test data

- Factories (`server/test/factories.ts`) for users (PF, PJ approved/pending, employee, admin), products with variants, promotions, orders.
- Each integration test runs in a transaction rolled back at the end (or a fresh schema per worker).
- The fake payment provider is controlled by card token: `tok_approve`, `tok_refuse`, `tok_3ds`; Pix auto-pays when the test calls `fakeProvider.payPix(id)`.
