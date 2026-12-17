#!/usr/bin/env bash
# Nightly PostgreSQL backup: pg_dump → /srv/data/backups → OCI Object Storage.
# Run by prohospital-backup.timer. Manual run:  sudo /opt/prohospital/bin/backup.sh
#
# Object names: daily/db-<timestamp>.dump (Sundays: weekly/...). Retention in
# the bucket is enforced by lifecycle rules (daily 35 days, weekly 120 days).
# Restore:  pg_restore --clean --if-exists -d <db> db-<timestamp>.dump
set -euo pipefail

APP_DIR=/opt/prohospital
BACKUP_DIR=/srv/data/backups
KEEP_LOCAL_DAYS=7

# shellcheck source=/dev/null
source "$APP_DIR/infra.env"
set -a
# shellcheck source=/dev/null
source "$APP_DIR/.env"
set +a

ts="$(date -u +%Y%m%dT%H%M%SZ)"
file="$BACKUP_DIR/db-$ts.dump"
prefix="daily"
[[ "$(date +%u)" == "7" ]] && prefix="weekly"

echo "Dumping database to $file"
docker compose -f "$APP_DIR/docker-compose.prod.yml" --project-directory "$APP_DIR" exec -T postgres \
  pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" -Fc >"$file.partial"
mv "$file.partial" "$file"
chmod 600 "$file"
echo "Dump size: $(du -h "$file" | cut -f1)"

if [[ -n "${BACKUP_BUCKET:-}" ]]; then
  echo "Uploading to oci://$BACKUP_BUCKET/$prefix/$(basename "$file")"
  oci os object put --auth instance_principal --region "$REGION" --namespace "$OS_NAMESPACE" \
    --bucket-name "$BACKUP_BUCKET" --name "$prefix/$(basename "$file")" --file "$file" --force >/dev/null
  echo "Upload OK"
fi

find "$BACKUP_DIR" -name 'db-*.dump' -mtime +"$KEEP_LOCAL_DAYS" -delete
echo "Backup finished"
