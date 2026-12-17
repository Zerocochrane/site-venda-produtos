# OCI environment: setup scripts

Scripts that create everything the Prohospital store needs on **Oracle Cloud Infrastructure (São Paulo)** and put it online, as decided in [docs/10-deployment-operations.md](../../docs/10-deployment-operations.md).

```text
infra/oci/
├── config.env.example     # settings: copy to config.env
├── setup.sh               # creates/updates the whole environment (safe to re-run)
├── destroy.sh             # removes it (keeps data unless asked)
├── tunnel.sh              # SSH tunnel through OCI Bastion
├── lib.sh                 # shared helpers
├── cloud-init/
│   └── bootstrap.sh       # first boot of the VM: Docker, firewall, disk, backups, HTTPS
└── server/                # files installed on the VM in /opt/prohospital
    ├── docker-compose.prod.yml   # caddy, web, api1, api2, postgres
    ├── Caddyfile                 # HTTPS, reverse proxy, maintenance page
    ├── env.template              # → .env with random secrets on first boot
    ├── maintenance/index.html    # shown until the app is deployed
    ├── deploy.sh                 # deploys an app version (migrations + rolling restart)
    ├── backup.sh                 # nightly pg_dump → Object Storage
    └── prohospital-backup.{service,timer}
```

## What `setup.sh` creates

| # | Resource | Name | Details |
|---|---|---|---|
| 1 | Compartment | `prohospital` | Only if `COMPARTMENT_OCID` is empty |
| 2 | VCN | `prohospital-vcn` | `10.0.0.0/16` |
| 3 | Internet gateway | `prohospital-igw` | |
| 4 | Route table | `prohospital-rt-public` | `0.0.0.0/0` → internet gateway |
| 5 | Security list | `prohospital-sl-public` | No open ports (only ICMP for path MTU). Replaces the default list, which opens SSH to the world |
| 6 | Network security group | `prohospital-nsg-web` | 443/TCP, 443/UDP (HTTP/3), 80/TCP from anywhere or Cloudflare only; 22 from `ADMIN_CIDR` and from the Bastion |
| 7 | Public subnet | `prohospital-subnet-public` | `10.0.1.0/24` |
| 8 | Object Storage buckets | `prohospital-media`, `prohospital-backups` | Media: public read by object name, versioned. Backups: private, retention 35 days (daily) / 120 days (weekly) |
| 9 | VM | `prohospital-vm` | **VM.Standard.A1.Flex, 2 OCPUs, 12 GB**, Ubuntu 24.04, 50 GB boot. Falls back to **VM.Standard.E5.Flex** (2 OCPUs, 16 GB, billed) if Ampere has no capacity |
| 10 | Block volume | `prohospital-data` | 100 GB, Balanced, mounted at `/srv/data` (PostgreSQL + local backups), Oracle `silver` backup policy |
| 11 | Reserved public IP | `prohospital-ip` | Stays the same if the VM is rebuilt |
| 12 | Dynamic group + policy | `prohospital-vm`, `prohospital-vm-policy` | The VM reads/writes the two buckets and pulls images **without keys** (instance principal) |
| 13 | Bastion | `prohospitalbastion` | SSH without opening port 22 to the internet |
| 14 | Container Registry | `prohospital/web`, `prohospital/api` | Private repositories at `gru.ocir.io/<namespace>/prohospital` |
| 15 | Alarms + topic | `prohospital-cpu-high`, `prohospital-memory-high` | CPU > 80% / memory > 85% for 10 min → e-mail (if `ALERT_EMAIL` set) |
| 16 | Budget | `prohospital-budget` | Monthly budget, e-mail at 80% (if `BUDGET_AMOUNT` and `ALERT_EMAIL` set) |

On first boot the VM (cloud-init → `bootstrap.sh`):

1. Updates the system; installs Docker, Compose, fail2ban and automatic security updates; adds 2 GB swap.
2. **Opens 80/443 in the OS firewall** (OCI's Ubuntu images block them by default even when the NSG allows them).
3. Waits for the data volume, formats it **only if it is new**, mounts it at `/srv/data`.
4. Creates the `deploy` user (same SSH key), disables password login, installs the OCI CLI.
5. Writes `/opt/prohospital/.env` with **random** database and JWT secrets.
6. Validates the Caddyfile, starts **Caddy + PostgreSQL**. Caddy gets the Let's Encrypt certificate and shows the **maintenance page** until the app is deployed.
7. Enables the nightly backup timer (03:15, Brasília time).

## Before you start

- An OCI account. Use **Pay As You Go** (the Always Free amounts still apply, Ampere capacity is easier to get, and idle Always Free VMs aren't reclaimed). The home region should be **São Paulo**.
- The [OCI CLI](https://docs.oracle.com/iaas/Content/API/SDKDocs/cliinstall.htm) configured with an API key: `oci setup config` (tested with OCI CLI 3.99).
- `jq`, `curl`, `bash` 4+ (on macOS: `brew install bash jq`).
- An SSH key pair (`ssh-keygen -t ed25519`).
- Tenancy administrator rights for the compartment, IAM, and budget steps. Without them, set `CREATE_IAM="false"` and ask an admin to run those parts. The script prints the exact policy statements.

## Run it

```bash
cd infra/oci
cp config.env.example config.env
nano config.env            # at least: DOMAIN, ACME_EMAIL, SSH_PUBLIC_KEY_FILE, ALERT_EMAIL, ADMIN_CIDR (optional)
./setup.sh
```

It takes about 5–10 minutes. Re-running it is safe: existing resources are found by name and kept. Firewall rules, routes and IAM statements are re-applied from `config.env`, so editing `config.env` and running again updates them. The OCIDs are saved in `.state.env` (git-ignored).

> **Domain:** www.prohospital.com.br still points to the old store. Use a temporary name such as `novo.prohospital.com.br` in `DOMAIN` until the launch, then change DNS and `DOMAIN` (see "Go live" below).

## After `setup.sh`

1. **DNS:** create an `A` record `DOMAIN → <public IP>` (the script prints it). With Cloudflare, start as **DNS only**. When the certificate is issued, switch to **Proxied**, SSL mode **Full (strict)**, and optionally set `CLOUDFLARE_ONLY="true"` and run `./setup.sh` again.
2. **Check:** after ~5 minutes open `https://DOMAIN`: you should see the maintenance page. Boot log: `sudo tail -f /var/log/prohospital-bootstrap.log`.
3. **Registry login (once, on the VM as `deploy`):** create an auth token (OCI console → your user → *Auth tokens*), then
   `docker login gru.ocir.io -u '<namespace>/<your OCI username>'` (federated users: `<namespace>/oracleidentitycloudservice/<email>`).
4. **Fill in `/opt/prohospital/.env`:** payment gateway, shipping, e-mail, captcha, Sentry, first admin. The database and JWT secrets are already generated.
5. **Deploy the app** (CI or by hand): build `linux/arm64` images, push them to `gru.ocir.io/<namespace>/prohospital/web:<tag>` and `.../api:<tag>`, then on the VM:
   ```bash
   /opt/prohospital/bin/deploy.sh <tag>
   ```
   It pulls the images, runs `prisma migrate deploy`, and restarts `api1`, `api2` and `web` one at a time, waiting for each to be healthy.

## SSH access

- **With `ADMIN_CIDR` set:** `ssh ubuntu@<public IP>` (or `deploy@`) from that IP only.
- **Without it (default):** port 22 is closed to the internet. Open a tunnel through OCI Bastion:
  ```bash
  ./tunnel.sh              # keep it open
  ssh -p 2222 ubuntu@localhost
  ```

## Day-to-day

| Task | Command (on the VM, in `/opt/prohospital`) |
|---|---|
| Status | `docker compose -f docker-compose.prod.yml --profile app ps` |
| Logs | `docker compose -f docker-compose.prod.yml --profile app logs -f --tail 100 api1` |
| Deploy / roll back | `bin/deploy.sh <tag>` (roll back = deploy the previous tag) |
| Backup now | `sudo systemctl start prohospital-backup` · log: `journalctl -u prohospital-backup` |
| Restore a backup | `oci os object get --auth instance_principal -bn prohospital-backups --name daily/db-<ts>.dump --file db.dump` then `docker compose -f docker-compose.prod.yml exec -T postgres pg_restore --clean --if-exists -U prohospital -d prohospital < db.dump` |
| Change server files | Edit them in the repo, copy to `/opt/prohospital` (e.g. `scp`), then `docker compose -f docker-compose.prod.yml up -d caddy`. cloud-init runs only on the first boot |

## Go live (DNS cut-over)

1. In `/opt/prohospital/.env` set `DOMAIN=www.prohospital.com.br`. In the Caddyfile, add a redirect block for `prohospital.com.br`, or rebuild with `REDIRECT_DOMAIN`.
2. Lower the TTL of the current records a day before. At launch, point `www` and the apex to the reserved IP.
3. `docker compose -f docker-compose.prod.yml up -d caddy` (new certificates are issued automatically).
4. Follow the go-live checklist in [docs §10.10](../../docs/10-deployment-operations.md#1010-go-live-checklist).

## Cost

Inside the Always Free tier (A1 2 OCPU / 12 GB, 150 GB of block storage, 20 GB of Object Storage, 10 TB/month of traffic), the environment costs **about US$ 0–1/month**. With the AMD fallback it is **about US$ 68–75/month**. Details and the comparison with AWS and Azure: [docs §10.3–10.4](../../docs/10-deployment-operations.md#103-monthly-cost).

## Remove everything

```bash
./destroy.sh                     # keeps the data volume, the buckets and the registry
./destroy.sh --delete-data --delete-buckets --delete-registry   # removes everything (asks for confirmation)
```

If you run `setup.sh` again after `destroy.sh` (without `--delete-data`), the new VM reattaches the **existing** data volume and the database is preserved.

## Troubleshooting

| Problem | Fix |
|---|---|
| `Out of host capacity` for A1 | The script falls back to `FALLBACK_SHAPE`. To insist on A1, set `FALLBACK_SHAPE=""` and retry later. Switching to Pay As You Go helps |
| `LimitExceeded` | Your tenancy is already using its A1 or public IP quota (another VM?). Free it or request a limit increase |
| Site doesn't open | Check the DNS record; `sudo iptables -L INPUT -n --line-numbers` should show ACCEPT for 80/443 before REJECT; `docker compose ... logs caddy` |
| Certificate not issued | The DNS must point to the VM and port 80 must be reachable. With Cloudflare, use "DNS only" until the first certificate is issued |
| Data volume not mounted | `lsblk`; then `sudo bash /opt/prohospital/bootstrap.sh` (it never formats a disk that already has a filesystem) |
| Backup upload fails | The IAM policy may be missing (`CREATE_IAM=false` or no admin rights). Local dumps stay in `/srv/data/backups` |
| No CPU/memory metrics for alarms | Check the instance's *Oracle Cloud Agent* tab in the console; enable the *Compute Instance Monitoring* plugin |

## How these scripts were checked

- Every OCI CLI command and flag used was checked against the official OCI CLI (3.99).
- `setup.sh` and `destroy.sh` were dry-run against a simulated OCI CLI. That covered first run, Ampere out of capacity → AMD fallback, second run (no new resources), Cloudflare-only rules (batched in groups of 25), and teardown. All JSON arguments (rules, policies, lifecycle) were validated.
- The cloud-init user data was decoded and compared with the source files (13 KB, under OCI's 32 KB limit).
- `docker-compose.prod.yml` was validated against the Compose Specification schema. All scripts pass ShellCheck.
- The Caddyfile is validated by the official `caddy:2` image at first boot (it couldn't be run in the authoring environment).
- **Not yet run against a real OCI tenancy.** Run it first with a test `PREFIX` (e.g. `prohospitaltest`), check the result, then `./destroy.sh --delete-data --delete-buckets --delete-registry`.
