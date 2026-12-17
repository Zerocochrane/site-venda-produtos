#!/usr/bin/env bash
# =============================================================================
# First-boot setup of the Prohospital VM (Ubuntu 24.04). Run once by cloud-init.
# Safe to re-run by hand:  sudo bash /opt/prohospital/bootstrap.sh
#
#  1. System updates, Docker, fail2ban, automatic security updates
#  2. OS firewall: open 80/443 (OCI's Ubuntu images block them by default)
#  3. Data volume: format once, mount at /srv/data (PostgreSQL + local backups)
#  4. "deploy" user, OCI CLI (backups via instance principal)
#  5. App folder /opt/prohospital: .env with random secrets, Caddy + PostgreSQL
#     started, maintenance page online until the app is deployed
#  6. Nightly database backup timer
# =============================================================================
set -euo pipefail
exec > >(tee -a /var/log/prohospital-bootstrap.log) 2>&1
echo "=== bootstrap started $(date -Is) ==="

APP_DIR=/opt/prohospital
DATA_DIR=/srv/data
# shellcheck source=/dev/null
source "$APP_DIR/infra.env"
export DEBIAN_FRONTEND=noninteractive

# ---------------------------------------------------------------- packages ---
timedatectl set-timezone America/Sao_Paulo || true
apt-get update -y
apt-get -o Dpkg::Options::=--force-confold upgrade -y
apt-get install -y docker.io docker-compose-v2 fail2ban unattended-upgrades \
  iptables-persistent netfilter-persistent python3-venv jq curl ca-certificates openssl

mkdir -p /etc/docker
cat >/etc/docker/daemon.json <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "20m", "max-file": "5" },
  "live-restore": true
}
EOF
systemctl enable docker
systemctl restart docker
systemctl enable --now fail2ban
dpkg-reconfigure -f noninteractive unattended-upgrades || true

# 2 GB swap as a safety net for memory peaks.
if ! grep -q /swapfile <<<"$(swapon --show)"; then
  fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >>/etc/fstab
  sysctl -w vm.swappiness=10 && echo 'vm.swappiness=10' >/etc/sysctl.d/99-swappiness.conf
fi

# ---------------------------------------------------------------- firewall ---
# OCI's Ubuntu images ship iptables rules that REJECT everything except SSH.
# Insert ACCEPT rules before the REJECT line and persist them.
open_port() { # open_port <tcp|udp> <port>
  if ! iptables -C INPUT -p "$1" --dport "$2" -m state --state NEW -j ACCEPT 2>/dev/null; then
    local line
    line="$(iptables -L INPUT --line-numbers -n | awk '/REJECT/ {print $1; exit}')"
    if [[ -n "$line" ]]; then
      iptables -I INPUT "$line" -p "$1" --dport "$2" -m state --state NEW -j ACCEPT
    else
      iptables -A INPUT -p "$1" --dport "$2" -m state --state NEW -j ACCEPT
    fi
  fi
}
open_port tcp 80
open_port tcp 443
open_port udp 443
netfilter-persistent save

# ------------------------------------------------------------- data volume ---
# The block volume is attached right after launch; wait for it (up to 10 min).
if ! mountpoint -q "$DATA_DIR"; then
  want_bytes=$((DATA_VOLUME_GB * 1024 * 1024 * 1024))
  root_disk="$(lsblk -no PKNAME "$(findmnt -no SOURCE /)" | head -n1)"
  dev=""
  for _ in $(seq 1 60); do
    while read -r name size type; do
      [[ "$type" == "disk" && "$size" == "$want_bytes" && "$(basename "$name")" != "$root_disk" ]] || continue
      # Skip disks that are already partitioned.
      [[ "$(lsblk -no NAME "$name" | wc -l)" -eq 1 ]] && { dev="$name"; break; }
    done < <(lsblk -dpnbo NAME,SIZE,TYPE)
    [[ -n "$dev" ]] && break
    echo "Waiting for the ${DATA_VOLUME_GB} GB data volume..."; sleep 10
  done
  if [[ -z "$dev" ]]; then
    echo "ERROR: data volume not found. PostgreSQL will NOT be started on the boot disk."
    echo "Attach the volume and re-run: sudo bash $APP_DIR/bootstrap.sh"
    exit 1
  fi
  if ! blkid "$dev" >/dev/null 2>&1; then
    echo "Formatting $dev (new volume)"
    mkfs.ext4 -L prohospital-data "$dev"
  fi
  mkdir -p "$DATA_DIR"
  uuid="$(blkid -s UUID -o value "$dev")"
  grep -q "$uuid" /etc/fstab || echo "UUID=$uuid $DATA_DIR ext4 defaults,noatime,nofail 0 2" >>/etc/fstab
  mount "$DATA_DIR"
fi
mkdir -p "$DATA_DIR/postgres" "$DATA_DIR/backups"
chmod 700 "$DATA_DIR/backups"

# ------------------------------------------------------------- deploy user ---
if ! id deploy >/dev/null 2>&1; then
  useradd -m -s /bin/bash -G docker deploy
fi
install -d -m 700 -o deploy -g deploy /home/deploy/.ssh
install -m 600 -o deploy -g deploy /home/ubuntu/.ssh/authorized_keys /home/deploy/.ssh/authorized_keys

# SSH: keys only.
cat >/etc/ssh/sshd_config.d/90-prohospital.conf <<'EOF'
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
EOF
systemctl reload ssh || systemctl reload sshd || true

# ----------------------------------------------------------------- OCI CLI ---
# Used by backup.sh with instance-principal auth (no keys on the VM).
if [[ ! -x /opt/oci-cli/bin/oci ]]; then
  python3 -m venv /opt/oci-cli
  /opt/oci-cli/bin/pip install --quiet --upgrade pip oci-cli
  ln -sf /opt/oci-cli/bin/oci /usr/local/bin/oci
fi

# ---------------------------------------------------------------- app dir ---
cd "$APP_DIR"
if [[ ! -f .env ]]; then
  echo "Generating $APP_DIR/.env with random secrets"
  sed -e "s|__DOMAIN__|$DOMAIN|g" -e "s|__ACME_EMAIL__|$ACME_EMAIL|g" -e "s|__REGISTRY__|$REGISTRY|g" \
      -e "s|__REGION__|$REGION|g" -e "s|__OS_NAMESPACE__|$OS_NAMESPACE|g" -e "s|__MEDIA_BUCKET__|$MEDIA_BUCKET|g" \
      -e "s|__POSTGRES_PASSWORD__|$(openssl rand -hex 24)|g" \
      -e "s|__JWT_ACCESS_SECRET__|$(openssl rand -hex 32)|g" \
      -e "s|__REFRESH_TOKEN_PEPPER__|$(openssl rand -hex 32)|g" \
      env.template >.env
  chmod 600 .env
fi
# Optional second hostname that redirects to the main one.
if [[ -n "${REDIRECT_DOMAIN:-}" ]] && ! grep -q "^$REDIRECT_DOMAIN {" Caddyfile; then
  printf '\n%s {\n\tredir https://{$DOMAIN}{uri} permanent\n}\n' "$REDIRECT_DOMAIN" >>Caddyfile
fi
chown -R deploy:deploy "$APP_DIR"

# Validate the Caddyfile with the official image before starting it.
docker run --rm -e DOMAIN="$DOMAIN" -e ACME_EMAIL="$ACME_EMAIL" \
  -v "$APP_DIR/Caddyfile:/etc/caddy/Caddyfile:ro" caddy:2 \
  caddy validate --config /etc/caddy/Caddyfile --adapter caddyfile

# Start the always-on services. The app (web, api1, api2) starts with deploy.sh;
# until then Caddy serves the maintenance page over HTTPS.
sudo -u deploy docker compose -f docker-compose.prod.yml up -d caddy postgres

# ---------------------------------------------------------------- backups ---
systemctl daemon-reload
systemctl enable --now prohospital-backup.timer

echo "=== bootstrap finished $(date -Is) ==="
echo "Site: https://$DOMAIN (maintenance page until the first deploy)"
