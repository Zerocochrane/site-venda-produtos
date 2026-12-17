#!/usr/bin/env bash
# Deploy a version of the app on the VM.
#   /opt/prohospital/bin/deploy.sh <image-tag>     e.g. v1.0.0 or a git sha
#
# 1. pulls  <REGISTRY>/web:<tag> and <REGISTRY>/api:<tag>
# 2. runs   database migrations (prisma migrate deploy) with the new api image
# 3. restarts api1, then api2, then web, waiting for each to be healthy, so the
#    site stays up (Caddy retries on the other API copy meanwhile)
#
# Requirements: run as "deploy" (or root); `docker login <registry host>` done
# once; the api image contains the Prisma CLI and schema.
set -euo pipefail

TAG="${1:-}"
[[ "$TAG" =~ ^[A-Za-z0-9._-]{1,128}$ ]] || { echo "Usage: $0 <image-tag>" >&2; exit 1; }

APP_DIR=/opt/prohospital
cd "$APP_DIR"
compose() { docker compose -f docker-compose.prod.yml --profile app "$@"; }

previous="$(awk -F= '$1=="APP_TAG"{print $2}' .env)"
sed -i "s/^APP_TAG=.*/APP_TAG=$TAG/" .env
echo "Deploying $TAG (previous: ${previous:-none})"

rollback() {
  echo "Deploy failed: restoring APP_TAG=$previous in .env." >&2
  echo "Services already restarted keep running $TAG; re-run: $0 $previous" >&2
  sed -i "s/^APP_TAG=.*/APP_TAG=$previous/" .env
}
trap rollback ERR

compose pull web api1 api2
compose up -d postgres

echo "Running database migrations"
compose run --rm --no-deps api1 npx prisma migrate deploy

wait_healthy() {
  local svc="$1" cid status
  cid="$(compose ps -q "$svc")"
  for _ in $(seq 1 60); do
    status="$(docker inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$cid" 2>/dev/null || echo starting)"
    [[ "$status" == "healthy" ]] && { echo "  $svc healthy"; return 0; }
    sleep 3
  done
  echo "  $svc did not become healthy" >&2
  compose logs --tail 80 "$svc" >&2
  return 1
}

for svc in api1 api2 web; do
  echo "Restarting $svc"
  compose up -d --no-deps "$svc"
  wait_healthy "$svc"
done

trap - ERR
docker image prune -f >/dev/null
echo "Deployed $TAG"
