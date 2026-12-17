# 9. Development guide

## 9.1 Requirements

- Node.js 20 LTS (`.nvmrc`), npm 10
- Docker + Docker Compose (local PostgreSQL)
- Git; VS Code recommended (ESLint, Prettier, Prisma, Tailwind extensions)

## 9.2 First run

```bash
git clone https://github.com/Zerocochrane/site-venda-produtos.git
cd site-venda-produtos
cp server/.env.example server/.env
cp client/.env.example client/.env
docker compose up -d            # PostgreSQL 16 on :5432, Adminer on :8080
npm install                     # installs all workspaces
npm run db:migrate              # prisma migrate dev
npm run db:seed                 # categories, settings, admin, demo data (dev)
npm run dev                     # client on :5173, API on :3000, Swagger on :3000/api/docs
```

Default dev logins (seed, development only): `admin@local.test` / `employee@local.test` / `pf@local.test` / `pj@local.test`, password `Senha123!`.

## 9.3 Scripts

| Script | Does |
|---|---|
| `npm run dev` | Client + server in watch mode |
| `npm run build` | Build shared, server and client |
| `npm run lint` / `npm run format` | ESLint / Prettier |
| `npm run typecheck` | `tsc --noEmit` in all workspaces |
| `npm test` | Unit + integration tests (Vitest) |
| `npm run test:e2e` | Playwright end-to-end tests |
| `npm run db:migrate` | `prisma migrate dev` |
| `npm run db:seed` | Seed |
| `npm run db:studio` | Prisma Studio |
| `npm run db:reset` | Drop, migrate and seed (dev only) |

## 9.4 Prisma 7 setup

```ts
// server/prisma.config.ts
import 'dotenv/config';
import { defineConfig, env } from 'prisma/config';

export default defineConfig({
  schema: 'prisma/schema.prisma',
  migrations: { path: 'prisma/migrations', seed: 'tsx prisma/seed.ts' },
  datasource: { url: env('DATABASE_URL') },
});
```

```ts
// server/src/lib/prisma.ts
import { PrismaPg } from '@prisma/adapter-pg';
import { PrismaClient } from '../generated/prisma/client';

const adapter = new PrismaPg({ connectionString: process.env.DATABASE_URL! });
export const prisma = new PrismaClient({ adapter });
```

## 9.5 Code conventions

- **TypeScript strict** everywhere; no `any` without a comment.
- **Names:** files `kebab-case.ts`, React components `PascalCase.tsx`, variables `camelCase`, DB `snake_case`. Code and comments in English; texts shown to users in pt-BR (kept in `client/src/i18n/pt-BR.ts`).
- **Money:** always integer cents (`priceCents`). Use `formatBRL(cents)` to display; never use floats for money.
- **Validation:** Zod schemas live in `packages/shared/src/schemas`; the same schema validates the React form and the API.
- **Errors:** throw `AppError(code, message, status, details)`; never return raw Prisma errors.
- **Transactions:** any change to stock, orders or payments happens inside `prisma.$transaction`, through `StockService` / `OrderService`.
- **Dates:** store UTC, display with `America/Sao_Paulo` (`date-fns-tz`).
- **Logs:** `req.log.info({ orderId }, 'order placed')`; never log passwords, tokens, CPF/CNPJ or card data.
- **Tests next to code:** `price-resolver.service.test.ts` beside `price-resolver.service.ts`.

## 9.6 Git workflow

- `main` is protected: changes only via pull request with green CI and one review.
- Branch per issue: `feat/32-stock-api`, `fix/45-pix-expiry`, `docs/...`.
- Commits: [Conventional Commits](https://www.conventionalcommits.org) — `feat(stock): add movement endpoint (#32)`.
- PR description links the issue (`Closes #32`) and lists how it was tested.
- Releases tagged `vX.Y.Z`; `CHANGELOG.md` generated from commits.

## 9.7 Definition of done

- [ ] Code reviewed, CI green (lint, typecheck, tests, build)
- [ ] Tests for new business rules; role tests for new admin routes
- [ ] Swagger updated (from Zod) and docs updated when behavior changes
- [ ] Database change has a migration; `extra.sql` rules kept in sync
- [ ] Accessible (keyboard, labels, contrast) and responsive (360 px to desktop)
- [ ] No secrets or personal data in code or logs
- [ ] Audit log written for staff actions

## 9.8 Adding a feature: checklist

1. Shared: Zod schema + types in `packages/shared`.
2. Server: migration (if needed) → repository → service (rules + transaction) → controller → route with `requireRole` + `validate` → audit/notification events → tests.
3. Client: API hook (TanStack Query) → page/components → form with the shared schema → route guard → tests.
4. Docs: update 02-requirements (rules), 06-api (endpoints) and 05-database (tables) when they change.
