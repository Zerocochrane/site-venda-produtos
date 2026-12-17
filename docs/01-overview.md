# 1. Project overview

## 1.1 Summary

**Prohospital online store** is an e-commerce site for **Prohospital Comércio Holanda Ltda** (Fortaleza-CE) to **sell and rent medical and hospital products** to individuals (PF) and companies (PJ). It is built **from scratch** and owned by the client: no platform fees, no data imported from the current store.

The store at https://www.prohospital.com.br (Tray platform) is the visual and functional reference only.

| Item | Value |
|---|---|
| Client | Prohospital Comércio Holanda Ltda, CNPJ 09.485.574/0001-71 |
| Developer | Paulo Neto |
| Repository | https://github.com/Zerocochrane/site-venda-produtos |
| Store language | Portuguese (pt-BR) |
| Currency / time zone | BRL (R$) / America/Sao_Paulo |
| Work plan | GitHub issues #1–#33 |

## 1.2 Goals

1. Sell online to **PF and PJ customers, each with its own price** for every product.
2. Give the staff a complete **admin panel**: products, news, promotions, stock, orders and customers.
3. Give admins a **finance report**: revenue, units sold, best sellers, customer demographics, month-by-month graph.
4. Keep **stock accurate**: automatic stock updates on sale, no overselling, low-stock warnings.
5. Accept **credit card, debit card and Pix**.
6. Be fast, secure, LGPD-compliant and well indexed by Google.

## 1.3 Scope

**In scope**
- Storefront: home, catalog, search, product page, cart, checkout, customer area, rental (locação), news, institutional pages, contact, newsletter.
- PF and PJ sign-up with PJ approval.
- Admin panel for employees and admins: products, news, promotions, stock control, orders, customers, rental requests, contact messages, categories, brands, banners, pages, coupons, settings, staff, audit log.
- Finance report (admin only).
- Integrations: CEP lookup, shipping quotes, payment gateway (to be chosen), transactional email, captcha, analytics.

**Out of scope (for this version)**
- Marketplace / multiple sellers, B2B quotes, ERP or invoicing (NF-e) integration, mobile apps, multiple currencies or languages, loyalty program, product reviews.
- Hosting, domain, gateway fees and third-party service costs (paid by the client, per the proposal).

## 1.4 Stakeholders and users

| Who | Role in the system | Main needs |
|---|---|---|
| Visitor | Not logged in | Browse, see PF prices, search, sign up |
| Customer PF | `CUSTOMER` + profile `PF` | Buy and rent at PF price, track orders |
| Customer PJ | `CUSTOMER` + profile `PJ` | Buy at PJ price after approval |
| Employee | `EMPLOYEE` | Create products and news, run promotions, control stock, process orders |
| Admin | `ADMIN` | Everything, plus finance report, staff and settings |
| Developer | — | Build, deploy and maintain the system |

## 1.5 Timeline (from the proposal)

| Stage | Duration | Delivers |
|---|---|---|
| 1. Back-end | 1 week | Database, API, sign-up, catalog, cart, orders, payments, stock, admin rules |
| Design meetings | A few days | Screen designs approved before implementation |
| 2. Front-end | 1 week | Store and admin screens, integration with the API, publication |

```mermaid
gantt
  title Development schedule
  dateFormat YYYY-MM-DD
  axisFormat %d/%m
  section Back-end
  Setup, CI, database schema (#1-#3)        :b1, 2026-12-16, 1d
  API skeleton, auth, catalog (#4-#6)       :b2, after b1, 2d
  Cart, checkout, payments, stock (#7-#10, #32) :b3, after b2, 2d
  Admin API, promotions, reports (#13, #28, #30) :b4, after b3, 2d
  section Design
  Design meetings and approval              :d1, after b4, 3d
  section Front-end
  Setup, layout, store pages (#14-#22)      :f1, after d1, 4d
  Admin panel, stock, promotions, report (#23, #29, #31, #33) :f2, after f1, 2d
  Tests, launch content, deploy (#24-#27)   :f3, after f2, 1d
```

> Dates are indicative: the schedule starts when the proposal is approved.

## 1.6 Glossary

| Term | Meaning |
|---|---|
| **PF** (Pessoa Física) | Individual customer, identified by CPF |
| **PJ** (Pessoa Jurídica) | Company customer, identified by CNPJ |
| **CPF / CNPJ** | Brazilian tax IDs for people / companies (11 / 14 digits) |
| **Inscrição estadual (IE)** | State tax registration of a company ("ISENTO" when exempt) |
| **Razão social** | Company's legal name |
| **CEP** | Brazilian postal code (8 digits) |
| **UF** | State abbreviation (CE, SP...) |
| **Pix** | Brazilian instant payment (QR code or copy-paste code) |
| **Locação** | Equipment rental (CPAP, wheelchairs, hospital beds...) |
| **Ficha técnica** | Technical specification table on the product page |
| **Variant** | Sellable version of a product (e.g. size "Nr 12"); has its own SKU, prices and stock |
| **SKU** | Stock-keeping unit: unique code of a variant |
| **Promotion** | A sale: discount on chosen products or categories, for PF, PJ or both, for a period |
| **Low-stock threshold** | Quantity at or below which an item is flagged as low stock |
| **LGPD** | Lei Geral de Proteção de Dados, Brazil's data protection law |
| **Staff** | Employees and admins |
