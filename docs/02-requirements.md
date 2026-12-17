# 2. Requirements

IDs are referenced from the code, tests and issues: **FR** = functional requirement, **BR** = business rule, **NFR** = non-functional requirement.

## 2.1 Actors and use cases

```mermaid
flowchart LR
  V((Visitor))
  PF((Customer PF))
  PJ((Customer PJ))
  E((Employee))
  A((Admin))
  GW[[Payment gateway]]
  SYS[[Scheduler]]

  subgraph Store
    UC1([Browse catalog and search])
    UC2([Calculate shipping])
    UC3([Sign up PF / PJ])
    UC4([Buy: cart and checkout])
    UC5([Track orders])
    UC6([Request rental])
    UC7([Contact / newsletter / stock alert])
  end

  subgraph Admin panel
    UC10([Create and publish products])
    UC11([Write news])
    UC12([Create promotions])
    UC13([Control stock])
    UC14([Process orders])
    UC15([Approve PJ accounts])
    UC16([View general overview])
    UC20([Finance report])
    UC21([Manage staff])
    UC22([Settings, banners, pages, coupons])
    UC23([Read audit log])
  end

  V --> UC1 & UC2 & UC3 & UC6 & UC7
  PF --> UC1 & UC4 & UC5 & UC6
  PJ --> UC1 & UC4 & UC5 & UC6
  E --> UC10 & UC11 & UC12 & UC13 & UC14 & UC15 & UC16
  A --> UC10 & UC11 & UC12 & UC13 & UC14 & UC15 & UC16
  A --> UC20 & UC21 & UC22 & UC23
  GW --> UC4
  SYS --> UC12 & UC13
```

## 2.2 Functional requirements

### Customers and accounts
| ID | Requirement |
|---|---|
| FR-01 | A visitor can sign up as **PF** (name, CPF, RG optional, birth date, gender, phones, email, password, address) or **PJ** (razão social, CNPJ, inscrição estadual, contact person, phones, email, password, address). |
| FR-02 | CPF and CNPJ check digits are validated; CPF, CNPJ and email are unique. |
| FR-03 | The address is filled automatically from the CEP (ViaCEP); city and state are required. |
| FR-04 | Customers log in with email and password, can reset the password by email and log out of all devices. |
| FR-05 | A PJ account starts as **pending**. Staff approve or reject it (with reason). The customer is notified by email. |
| FR-06 | Customers manage their data and addresses (shipping and billing). |
| FR-07 | Customers see their orders with status timeline, payment info, tracking code, and the Pix code while it hasn't expired. |

### Catalog and search
| ID | Requirement |
|---|---|
| FR-10 | Products are organized in a category tree (up to 3 levels) and by brand. |
| FR-11 | Category pages filter by brand, price range, attributes and "em promoção", sort by name, price, best sellers, featured and newest, and paginate (24 per page). |
| FR-12 | Search is accent-insensitive and has autocomplete (products and categories). |
| FR-13 | The product page shows gallery, video, the price for the current customer type, promotion info, installments, variants, quantity limited by stock, shipping calculator, description, technical specs and related products. |
| FR-14 | Up to 4 products can be compared side by side. |
| FR-15 | Out-of-stock items offer "Avise-me quando chegar" (email when back in stock). |

### Cart, checkout and payments
| ID | Requirement |
|---|---|
| FR-20 | Guests and logged-in customers have a cart; the guest cart merges into the account cart at login. |
| FR-21 | The cart shows items, quantities, promotion discounts, coupon, shipping options and totals, and how much is missing for free shipping. |
| FR-22 | Checkout steps: identification → address → shipping → payment → review. |
| FR-23 | Payment methods: **credit card** (installments), **debit card** (3-D Secure) and **Pix** (QR code + copy-paste, with expiry). |
| FR-24 | A refused card can be retried, or the customer can switch to another method, on the same order. |
| FR-25 | Customers get emails for order received, payment approved, order shipped and order canceled. |

### Rental and content
| ID | Requirement |
|---|---|
| FR-30 | Rental products (e.g. 30 days) can be bought online or requested through a form (product, city, period, contact). |
| FR-31 | Staff manage rental requests (new → contacted → confirmed → completed / canceled). |
| FR-32 | Institutional pages, news, banners, contact form, newsletter sign-up, WhatsApp button and cookie banner. |

### Admin panel
| ID | Requirement |
|---|---|
| FR-40 | Separate login for staff. Menu and screens depend on the role (see BR-01). |
| FR-41 | **Product creation with every field required** to publish (BR-10). Products can be saved as drafts. |
| FR-42 | News editor: title, cover picture, summary, body; publish now or schedule. |
| FR-43 | **Promotions** by individual products/variants or by product type (categories), for PF, PJ or both, with start and end, preview of new prices, pause / resume / end now. |
| FR-44 | **Stock control page** listing every item with quantity, threshold and status, warning when low or out; restock, adjustments and losses with reason; movement history; export. |
| FR-45 | Orders: list, filter, detail, change status, tracking code, refund, packing slip. |
| FR-46 | Customers list and PJ approval queue. |
| FR-47 | General overview: today's orders, orders to ship, low-stock count, latest news, new customers (no revenue). |
| FR-48 | Admin only: **finance report** (FR-50), staff management, banners, pages, coupons, settings, audit log. |
| FR-49 | In-panel notifications: new order, low / out of stock, PJ pending, rental request, contact message. |

### Finance report (admin only)
| ID | Requirement |
|---|---|
| FR-50 | Filters: date range (presets and custom), category, PF/PJ. |
| FR-51 | KPIs with % change vs previous period: revenue, orders, **units sold**, average order value, new customers, refunds. |
| FR-52 | **Month-by-month graph** (revenue / orders / units), split PF vs PJ, with the same months of the previous year. |
| FR-53 | **Best-selling products** by units or revenue, and best categories. |
| FR-54 | **Customer demographics**: PF vs PJ, age ranges, gender, top states and cities, payment methods. |
| FR-55 | Promotions table: revenue and discount given per promotion. |
| FR-56 | Export to CSV and Excel; printable layout. |

## 2.3 Business rules

| ID | Rule |
|---|---|
| BR-01 | Roles: `CUSTOMER`, `EMPLOYEE`, `ADMIN`. Employees can't see revenue, the finance report, staff, settings, banners, pages, coupons or the audit log. Staff accounts are created only by an admin and are deactivated, never deleted. |
| BR-02 | The customer type (PF/PJ) is fixed at sign-up. |
| BR-03 | Visitors and PF customers see the **PF price**. Approved PJ customers see the **PJ price**. Pending or rejected PJ customers see the PF price. |
| BR-04 | The customer type used for prices is the one at checkout time and is saved on the order. |
| BR-10 | To **publish** a product it needs: name, ≥ 1 picture, description (≥ 50 characters), category, brand, model, included items, ≥ 1 technical spec, weight and dimensions, low-stock threshold, and ≥ 1 active variant with SKU, **PF price > 0, PJ price > 0** and stock ≥ 0. Rental products also need the rental period. |
| BR-11 | Every product has at least one variant. A product without options has a single default variant; prices and stock live on variants. |
| BR-12 | A warning (not an error) is shown when the PJ price is higher than the PF price. |
| BR-20 | A promotion has a percent discount (1–90%) or a fixed amount, a scope (products/variants **or** categories, optionally with subcategories), a target (PF, PJ, both) and a period. Products added to a category later are included automatically. |
| BR-21 | Promotions don't stack: when several apply, the customer gets the **lowest price**; ties are broken by priority, then by the newest promotion. |
| BR-22 | The final price is never below R$ 0,01. |
| BR-23 | A coupon applies on top of promotions only if `stackWithPromotions` is on. One coupon per order. |
| BR-24 | Statuses change automatically at start and end time: scheduled → active → ended. |
| BR-30 | Stock status: OK (quantity > threshold), **LOW** (0 < quantity ≤ threshold), **OUT** (quantity = 0). The threshold is set when the product is created; variants inherit it unless they override it. |
| BR-31 | Every stock change is a stock movement (initial, restock, sale, order canceled, adjustment, loss, return) with the staff user and the balance after. Adjustments, losses and returns need a reason. Movements can't be edited or deleted. |
| BR-32 | Stock is reserved (decreased) when the order is placed. If payment fails or expires, or the order is canceled, stock is returned. Stock can never go below 0, and two customers can't buy the last unit. |
| BR-33 | When an item becomes LOW or OUT, staff get a notification (and an optional daily email). When it is restocked, customers who asked are emailed. |
| BR-40 | Credit card: up to N installments (setting, default 12) with a minimum installment value (setting). Debit card: 1 payment. Pix: expires after X minutes (setting, default 30); an expired Pix cancels the order. |
| BR-41 | Free shipping when the order (after discounts) reaches the threshold (setting, default R$ 499,00). |
| BR-42 | Order statuses: `PENDING_PAYMENT → PAID → INVOICED → SHIPPED → DELIVERED`, or `CANCELED` / `REFUNDED` (see 07-flows.md). |
| BR-50 | The finance report counts only orders with status PAID, INVOICED, SHIPPED or DELIVERED, by payment date, in America/Sao_Paulo time, using the prices saved on the order. Refunds are shown separately. |
| BR-51 | Demographics are aggregated only. Any group with fewer than 5 customers is shown as "outros". Every report view is logged. |
| BR-60 | Every staff action that creates, changes or deletes data is written to the audit log with before/after values. |

## 2.4 Non-functional requirements

| ID | Area | Requirement |
|---|---|---|
| NFR-01 | Performance | Public pages: Lighthouse performance ≥ 90 on mobile; LCP < 2.5 s. API p95 < 300 ms for catalog reads. |
| NFR-02 | SEO | Public pages server-side rendered or pre-rendered; sitemap, canonical URLs, JSON-LD (Product, BreadcrumbList, Organization). |
| NFR-03 | Security | OWASP Top 10 covered (see 08-security-lgpd.md); card data never reaches our servers (PCI SAQ-A). |
| NFR-04 | Privacy | LGPD: consent for marketing and cookies, data export and deletion on request, minimum data in reports. |
| NFR-05 | Availability | 99.5% monthly; daily database backups kept 30 days; restore tested. |
| NFR-06 | Accessibility | WCAG 2.1 AA for the store and the admin panel. |
| NFR-07 | Compatibility | Last 2 versions of Chrome, Safari, Firefox, Edge; mobile first (from 360 px). |
| NFR-08 | Maintainability | TypeScript strict, lint and tests in CI, ≥ 80% coverage on price, stock, promotion and report services. |
| NFR-09 | Observability | Structured logs with request ID, error tracking (Sentry), uptime monitoring. |
| NFR-10 | Localization | Interface in pt-BR, R$ formatting, dates in DD/MM/AAAA, time zone America/Sao_Paulo. |
