# 10. Deployment and operations

**Hosting: Oracle Cloud Infrastructure (OCI), São Paulo region (`sa-saopaulo-1`).** Chosen in December 2026 after comparing OCI, Azure and AWS (section 10.4). This closes the hosting decision in issue #27.

**Automated setup:** [`infra/oci/setup.sh`](../infra/oci/README.md) creates everything in this section (network, NSG, VM, data volume, reserved IP, buckets, IAM, Bastion, registry, alarms, budget) and the VM's first boot installs Docker, opens the OS firewall, mounts the data volume and brings up HTTPS with a maintenance page. `infra/oci/server/deploy.sh` puts each app version online.

## 10.1 Environments

| Environment | Purpose | Where | Data | Payments |
|---|---|---|---|---|
| local | Development | Developer machine, `docker compose` | Dev seed | Fake provider |
| staging | Review before release, client approval | Same OCI VM, separate Compose project and database, `staging.` subdomain behind basic auth | Dev seed + test content | Gateway sandbox |
| production | Live store | OCI VM | Real | Gateway production |

> Staging shares the production VM at launch to stay inside the free tier. Move it to a second VM (or the second free Ampere VM, see 10.2) if it starts to affect the store.

## 10.2 OCI setup

### Machine

| Item | Choice |
|---|---|
| Region | **Brazil East (São Paulo)**, `sa-saopaulo-1`. Brazil Southeast (Vinhedo) is the alternative. For a Free Tier account the free resources live in the **home region chosen at sign-up, which can't be changed**: pick São Paulo. |
| Shape | **VM.Standard.A1.Flex** (Ampere ARM): **2 OCPUs, 12 GB RAM**. On Ampere, 1 OCPU = 1 physical core. |
| Fallback shape | **VM.Standard.E5.Flex** (AMD): 2 OCPUs (4 vCPUs), 16 GB RAM, if Ampere capacity is unavailable ("Out of capacity" errors are common for Ampere in São Paulo). |
| Operating system | Ubuntu 24.04 LTS (arm64) |
| Boot volume | 50 GB |
| Data volume | 100 GB block volume, **Balanced** performance (10 VPUs/GB), mounted at `/srv/data` (PostgreSQL data + local backup copies) |
| Object Storage | Bucket `prohospital-media` (product, news and banner pictures, served through the CDN) and bucket `prohospital-backups` (database dumps, private, with retention rules) |
| Account type | Start on Free Tier; **switch to Pay As You Go before launch**. It keeps all free amounts, gives easier access to Ampere capacity and avoids Oracle reclaiming "idle" Always Free instances (a policy that applies to Free Tier accounts). |

Everything in the stack runs on ARM64: Node.js 20, PostgreSQL 16, Prisma 7, `sharp`, Caddy.

### What runs on the VM

All services run with **Docker Compose** ([`infra/oci/server/docker-compose.prod.yml`](../infra/oci/server/docker-compose.prod.yml)):

| Container | Image | Memory budget | Notes |
|---|---|---:|---|
| `caddy` | caddy:2 | ~50 MB | HTTPS (automatic Let's Encrypt certificates), reverse proxy, gzip/brotli |
| `web` | app image | ~500 MB | React SSR server for the store pages + static assets |
| `api1`, `api2` | app image | ~500 MB each | Express API, two copies so deploys restart one at a time; only `api1` runs the scheduled jobs (also guarded by a PostgreSQL advisory lock) |
| `postgres` | postgres:16 | ~3–4 GB | Data on the block volume; `shared_buffers=2GB`, `effective_cache_size=6GB` |
| backup (host) | systemd timer | — | Nightly `pg_dump` → Object Storage (10.7) |
| — | — | **~5.5 GB used of 12 GB** | Headroom for traffic peaks (Black Friday) and the OS page cache |

### Network and access

| Item | Setting |
|---|---|
| VCN | `10.0.0.0/16`, one public subnet `10.0.1.0/24`, Internet Gateway |
| Public IP | Reserved public IPv4 (free while attached), DNS `A` record for `www` and `@` |
| Network Security Group | Inbound 443 and 80 (80 only redirects to HTTPS). If Cloudflare proxies the site, allow only Cloudflare's IP ranges. Inbound 22: **closed**; admin access through the **OCI Bastion** service, or from the developer's fixed IP only |
| OS firewall | OCI's Ubuntu images ship with restrictive `iptables` rules: open 80/443 in the OS too (`iptables` / `netfilter-persistent`), otherwise the site is unreachable even with the NSG open |
| SSH | Keys only, no passwords, `fail2ban`, automatic security updates (`unattended-upgrades`) |
| Secrets | OCI Vault (or environment files readable only by the deploy user); never in the repository |
| CDN / DNS | Cloudflare (free plan) in front: TLS, cache for images and static files, DDoS protection |
| Email | Transactional provider (SES / Resend / SendGrid) with SPF, DKIM and DMARC on `prohospital.com.br` |

### Diagram

```mermaid
flowchart LR
  U[Customers and staff] --> CF[Cloudflare<br/>DNS · TLS · CDN cache]
  GW[Payment gateway] -->|webhooks| CF
  CF --> IP[Reserved public IP]
  subgraph OCI["OCI São Paulo · VCN 10.0.0.0/16"]
    subgraph VM["VM.Standard.A1.Flex · 2 OCPU · 12 GB · Ubuntu 24.04"]
      CADDY[Caddy :443] --> WEB[web: React SSR]
      CADDY --> API1[api #1 + jobs]
      CADDY --> API2[api #2]
      WEB --> API1
      API1 --> PG[(PostgreSQL 16)]
      API2 --> PG
      BK[backup cron]
    end
    IP --> CADDY
    PG --- BV[(Block volume 100 GB<br/>Balanced)]
    BK --> OS[(Object Storage<br/>media + backups)]
    API1 --> OS
    BAST[OCI Bastion] -.->|SSH| VM
    MON[OCI Monitoring + Alarms] -.-> VM
  end
  CF -->|images| OS
  API1 --> MAIL[Email provider]
  API1 --> SEN[Sentry]
```

## 10.3 Monthly cost

Prices from Oracle's official price list, checked on **17/12/2026**, 744 hours/month, list prices without taxes. BRL values are Oracle's own BRL prices (they imply about R$ 5,24 per US$).

| Item | Quantity | List price US$ | List price R$ | With Always Free |
|---|---|---:|---:|---:|
| Ampere A1 OCPU ($0.01/OCPU-hour) | 2 OCPUs × 744 h = 1,488 OCPU-h | 14.88 | 77,91 | **free** (1,500 OCPU-h/month free) |
| Ampere A1 memory ($0.0015/GB-hour) | 12 GB × 744 h = 8,928 GB-h | 13.39 | 70,12 | **free** (9,000 GB-h/month free) |
| Block volume storage ($0.0255/GB-month) | 150 GB (50 boot + 100 data) | 3.82 | 20,03 | **free** (200 GB, 2 volumes free) |
| Block volume performance, Balanced ($0.0017/VPU/GB-month × 10) | 150 GB | 2.55 | 13,35 | **free** |
| Object Storage ($0.0255/GB-month) | ~20–50 GB (media + backups) | 0.51–1.28 | 2,67–6,68 | first 20 GB free → **~$0–0.76** |
| Outbound data transfer | < 1 TB | — | — | **free** (10 TB/month) |
| Public IP, VCN, Bastion, Monitoring, Notifications | — | — | — | **free** |
| **Total** | | **≈ $35–36** | **≈ R$ 184–188** | **≈ $0–1 (R$ 0–5)** |

**Fallback (AMD E5.Flex, 2 OCPUs, 16 GB):** $0.03/OCPU-hour + $0.002/GB-hour → **$68.45/month (R$ 358,37)**, disks still free within 200 GB → **≈ $68–75 (R$ 358–392)**.

Not included: taxes (or IOF on a foreign card), the domain, the payment gateway fees, the email provider beyond its free plan, Cloudflare paid plans.

> Re-check with the [OCI Cost Estimator](https://www.oracle.com/cloud/costestimator.html) before creating resources: Oracle changes prices and Free Tier amounts (the Ampere allowance was reduced to 2 OCPUs / 12 GB).

## 10.4 Provider comparison (why OCI)

Same machine in each provider's São Paulo region: Linux, on-demand (no commitment), 744 h, 2 ARM cores, ~150 GB SSD, 1 public IPv4, ~150 GB outbound traffic/month. Prices checked 17/12/2026 from each provider's official price list/API.

| Provider | Machine | RAM | US$/month | R$/month |
|---|---|---:|---:|---:|
| **OCI** | **A1.Flex 2 OCPU (Always Free)** | 12 GB | **≈ 0–1** | **≈ 0–5** |
| OCI | A1.Flex 2 OCPU (list price) | 12 GB | 34.65 | 181 |
| OCI | E5.Flex 2 OCPU (AMD fallback) | 16 GB | 68.45 | 358 |
| Azure (Brazil South) | D2ps_v6 (Cobalt ARM) | 8 GB | 122.98 | 722 |
| Azure (Brazil South) | E2ps_v6 (Cobalt ARM) | 16 GB | 149.02 | 875 |
| AWS (sa-east-1) | t4g.large (Graviton, burstable) | 8 GB | 113.78 | 596 |
| AWS (sa-east-1) | m7g.large (Graviton) | 8 GB | 130.81 | 685 |
| AWS (sa-east-1) | r7g.large (Graviton) | 16 GB | 160.80 | 842 |

R$: OCI and Azure use their official BRL price lists (Azure's imply ≈ R$ 5,87/US$); AWS bills in US$, converted at R$ 5,24.

| Cost item | OCI | Azure | AWS |
|---|---|---|---|
| VM, 2 cores / 8 GB | free (12 GB) or $28 | $83 ($0.112/h) | $80–97 ($0.1072–0.1301/h) |
| SSD ~150 GB | free up to 200 GB | $27 (E6 64 GB + E10 128 GB Standard SSD) | $23 (gp3 $0.152/GB) |
| Public IPv4 | free | $3.72 ($0.005/h) | $3.72 ($0.005/h) |
| Outbound 150 GB | free up to 10 TB | 100 GB free, then $0.181/GB → $9 | 100 GB free, then ~$0.15/GB → $7.50 |
| Free tier | Permanent: covers this whole setup | 12 months of selected services for new customers | Up to $200 in credits for 6 months; the free account then closes or converts |

**Decision:** OCI. It is 4–5× cheaper than Azure or AWS even at list price, the Always Free tier covers the whole launch setup, and 12 GB of RAM fits the plan without compromise. AWS and Azure would drop 30–60% with 1–3 year commitments but still cost more than OCI. Trade-offs accepted: a smaller ecosystem and less documentation than AWS, and Ampere capacity that is sometimes unavailable (mitigated by the AMD fallback and the Pay As You Go account).

## 10.5 CI/CD pipeline

```mermaid
flowchart LR
  PR[Pull request] --> CI[CI: lint · typecheck · unit + integration tests<br/>with PostgreSQL service · build]
  CI -->|merge to main| BUILD[Build arm64 Docker images<br/>push to OCI Container Registry]
  BUILD --> STG[Deploy staging on the VM<br/>prisma migrate deploy]
  STG --> E2E[Playwright E2E on staging]
  E2E -->|manual approval + tag vX.Y.Z| PRD[Deploy production<br/>migrate deploy → rolling restart]
  PRD --> SMOKE[Smoke checks:<br/>health, home, product, checkout sandbox]
```

- Images are built for **linux/arm64** (GitHub Actions `docker/build-push-action` with QEMU, or a native ARM runner) and pushed to **OCI Container Registry** (OCIR).
- Deploy = GitHub Actions connects through OCI Bastion (or a deploy key restricted to one command), runs `docker compose pull && docker compose up -d` for the target environment.

## 10.6 Release steps

1. Merge to `main` → staging deploy runs automatically.
2. Check staging (E2E green, quick manual check of changed screens).
3. Create tag `vX.Y.Z` → production deploy: run `prisma migrate deploy`, then restart `api` replicas one at a time and then `web` (no downtime with two API replicas behind Caddy).
4. Watch Sentry and logs for 30 minutes.
5. **Rollback:** redeploy the previous image tag. Migrations must be backward-compatible (expand → migrate → contract), so the previous version still works with the new schema.

## 10.7 Backups and recovery

PostgreSQL runs on the VM (not a managed database), so backups are our responsibility:

| What | How | Kept |
|---|---|---|
| Database (logical) | Nightly `pg_dump -Fc` (systemd timer, 03:15 BRT, [`backup.sh`](../infra/oci/server/backup.sh)) → bucket `prohospital-backups`; lifecycle rules delete `daily/` after 35 days and `weekly/` (Sundays) after 120 days; last 7 days also kept on the VM | ~35 daily + ~17 weekly |
| Database (point-in-time, optional) | WAL archiving with `wal-g` or `pgBackRest` to Object Storage | 7 days |
| Data volume | Oracle-defined `silver` block volume backup policy (weekly incremental), assigned by `setup.sh`; Always Free includes 5 volume backups | per policy |
| Images | Object Storage versioning on `prohospital-media` | 30 days for deleted files |
| VM configuration | Everything in the repository (Compose files, Caddyfile, setup script) | Git |
| Restore test | Restore the last dump into staging | Monthly |

Targets: **RPO** ≤ 24 h with nightly dumps (≤ 5 min with WAL archiving), **RTO** ≤ 4 h: recreate the VM from the setup script, attach or restore the data volume, start Compose.

**Upgrade path:** when the store needs automatic failover, move the database to **OCI Database with PostgreSQL** (managed) and add a second app VM behind an OCI Flexible Load Balancer (one 10 Mbps instance is Always Free). Expect this to be needed only well after year 1.

## 10.8 Monitoring and alerts

| Signal | Tool | Alert when |
|---|---|---|
| Uptime (home, `/api/health`) | External check (OCI Health Checks or UptimeRobot) | 2 failed checks in a row |
| VM CPU, memory, disk | OCI Monitoring + Alarms → Notifications (email) | CPU > 80% for 10 min, memory > 85%, disk > 80% |
| Application errors | Sentry | New error type, or > 20 errors in 5 min |
| Payment webhooks | API logs + Sentry | Any `payment_events.error` or signature failure |
| Pix / card failures | Daily job | > 30% refused in 1 h |
| Jobs | Heartbeat table + check | A job hasn't run for 3× its interval |
| Backups | `journalctl -u prohospital-backup` + uptime check on the latest object | Dump failed or missing for 24 h |
| Logs | Docker logs shipped to OCI Logging (10 GB/month free) | Searchable for 30 days |

## 10.9 Maintenance routine (from the proposal)

| Task | Frequency |
|---|---|
| OS, Docker image and dependency security updates | Monthly (critical: within 48 h) |
| Check backups and restore test | Monthly |
| Review Sentry issues, slow queries and VM metrics | Weekly |
| Review audit log for unusual staff actions | Monthly |
| Review the OCI bill and Free Tier usage | Monthly |
| Renew domain / certificates | Automatic (Caddy), check yearly |
| Clean old data per retention rules | Automatic jobs, check quarterly |

## 10.10 Go-live checklist

- [ ] OCI account on **Pay As You Go**, home region São Paulo; budget alert set (e.g. US$ 10/month) in OCI Billing
- [ ] VM created (A1.Flex 2 OCPU / 12 GB, or E5.Flex fallback), data volume attached, NSG and OS firewall configured, SSH closed to the internet
- [ ] Production env vars and secrets set; seed admin created and password changed
- [ ] Payment gateway in production mode; webhook URL registered and tested with a real low-value payment (credit, debit, Pix) and its refund
- [ ] Email domain verified (SPF, DKIM, DMARC); test every transactional email
- [ ] Shipping origin CEP and options checked with real quotes
- [ ] Launch catalog complete (#24): no draft products in menus, PF/PJ prices checked, stock and thresholds set
- [ ] Institutional pages and privacy policy published; cookie banner working
- [ ] Finance report checked with test orders (then test orders removed/canceled)
- [ ] Analytics after consent; Google Search Console + sitemap submitted
- [ ] Nightly backup ran and one restore tested
- [ ] Monitoring, alarms and uptime checks on; on-call contact defined
- [ ] DNS cut-over through Cloudflare with low TTL; HTTPS and redirects `http → https`, `prohospital.com.br → www`
