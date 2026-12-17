# Prohospital online store: documentation

Technical documentation of the e-commerce for **Prohospital Comércio Holanda Ltda**: React + Node.js + PostgreSQL. The diagrams are written in [Mermaid](https://mermaid.js.org) and render on GitHub.

| # | Document | Contents |
|---|---|---|
| 1 | [Project overview](01-overview.md) | Goals, scope, users, timeline, glossary |
| 2 | [Requirements](02-requirements.md) | Use cases, functional requirements, business rules, non-functional requirements |
| 3 | [Architecture](03-architecture.md) | System context, containers, repository structure, modules, frontend routes, architecture decisions |
| 4 | [Class diagrams](04-class-diagrams.md) | Domain model by area, backend services, auth and permissions, frontend components |
| 5 | [Database](05-database.md) | ER diagrams, data dictionary (all tables and columns), constraints, views, key queries, settings, migrations |
| 6 | [API reference](06-api.md) | Conventions, errors, every endpoint with access level, request/response examples |
| 7 | [Flows and state machines](07-flows.md) | Sequence diagrams (sign-up, login, publishing, prices, checkout, payments, stock, reports), state machines, scheduled jobs |
| 8 | [Security and LGPD](08-security-lgpd.md) | Authentication, authorization, OWASP checklist, PCI, uploads, LGPD, secrets |
| 9 | [Development guide](09-development.md) | Setup, scripts, Prisma 7, conventions, Git workflow, definition of done |
| 10 | [Deployment and operations](10-deployment-operations.md) | OCI hosting setup, monthly cost, OCI vs Azure vs AWS comparison, CI/CD, releases, backups, monitoring, maintenance, go-live checklist |
| 11 | [Testing strategy](11-testing.md) | Test levels, key test cases, E2E journeys |
| 12 | [Guia do painel (pt-BR)](12-admin-guide.md) | User guide for employees and admins |

## Database schema files

| File | |
|---|---|
| [database/schema.prisma](database/schema.prisma) | Prisma schema: 36 tables, 21 enums (source of truth) |
| [database/schema.sql](database/schema.sql) | Generated PostgreSQL DDL |
| [database/extra.sql](database/extra.sql) | CHECK constraints, search, triggers, views |
| [database/tests/smoke.mjs](database/tests/smoke.mjs) | Rules test on an in-memory PostgreSQL (35 checks) |

## Open decisions

| Decision | Where |
|---|---|
| Payment gateway and payment details (installments, fees, Pix discount) | #10 |
| SSR vs pre-rendering (Vite SSR proposed) | #25, AD-09 |
| Cost price field (profit in the finance report) | #28 |
| Admin approval of promotions before they go live | #30 |
| Separate low-stock threshold for every variant (now inherited) | #32 |

## Decisions taken

| Decision | Where |
|---|---|
| Hosting: OCI São Paulo, VM.Standard.A1.Flex (2 OCPU / 12 GB), Always Free tier | 10-deployment-operations.md, AD-11, #27 |

## Keeping the docs current

Update the documentation in the same pull request as the code that changes behavior: rules in `02`, endpoints in `06`, tables in `05` and `database/`. Section 5.3–5.4 (ER diagrams and data dictionary) are generated from `schema.prisma`.
