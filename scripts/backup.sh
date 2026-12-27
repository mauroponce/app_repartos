#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

BACKUP_DIR=${BACKUP_DIR:-/srv/rutahoy/shared/backups}
DB_NAME=${DB_NAME:-rutahoy_production}
BACKUP_RETENTION_DAYS=${BACKUP_RETENTION_DAYS:-7}
BACKUP_MIN_FREE_MB=${BACKUP_MIN_FREE_MB:-512}
BACKUP_R2_RETENTION_DAYS=${BACKUP_R2_RETENTION_DAYS:-30}
[[ $BACKUP_RETENTION_DAYS =~ ^[0-9]+$ && $BACKUP_MIN_FREE_MB =~ ^[0-9]+$ ]] || { echo 'Retención/espacio inválidos' >&2; exit 1; }
[[ $BACKUP_R2_RETENTION_DAYS =~ ^[1-9][0-9]*$ ]] || { echo 'Retención R2 inválida' >&2; exit 1; }
mkdir -p "$BACKUP_DIR"
exec 9>"$BACKUP_DIR/.backup.lock"
flock -n 9 || { echo 'Ya hay un backup en curso' >&2; exit 1; }

available_kb=$(df -Pk "$BACKUP_DIR" | awk 'NR==2 {print $4}')
database_kb=$(psql -X -qAt -d "$DB_NAME" -c 'SELECT pg_database_size(current_database()) / 1024')
if (( available_kb < database_kb + BACKUP_MIN_FREE_MB * 1024 )); then
  echo 'Espacio insuficiente para un backup conservador' >&2
  exit 1
fi

backup="$BACKUP_DIR/rutahoy_$(date -u +%Y%m%dT%H%M%SZ).dump"
partial="${backup}.partial"
trap 'rm -f -- "$partial"' EXIT
pg_dump -Fc -Z 6 -d "$DB_NAME" -f "$partial"
[[ -s $partial ]] && pg_restore --list "$partial" >/dev/null
pg_restore --file=/dev/null "$partial"
mv -- "$partial" "$backup"
trap - EXIT
if [[ ${BACKUP_R2_BUCKET:-} ]]; then
  [[ $BACKUP_R2_BUCKET != "${R2_EVIDENCES_BUCKET:-}" ]] || { echo "El backup requiere un bucket distinto al de evidencias; se conservó $backup" >&2; exit 1; }
  for key in BACKUP_R2_ENDPOINT BACKUP_R2_ACCESS_KEY_ID BACKUP_R2_SECRET_ACCESS_KEY; do
    [[ -n ${!key:-} ]] || { echo "Falta $key para backup externo; se conservó $backup" >&2; exit 1; }
  done
  [[ ${BACKUP_R2_BUCKET} =~ ^[a-z0-9][a-z0-9.-]*$ ]] || { echo "Bucket R2 inválido; se conservó $backup" >&2; exit 1; }
  [[ $BACKUP_R2_ENDPOINT =~ ^https://[a-z0-9.-]+\.r2\.cloudflarestorage\.com/?$ ]] || { echo "Endpoint R2 inválido; se conservó $backup" >&2; exit 1; }
  prefix=${BACKUP_R2_PREFIX:-database}
  [[ $prefix =~ ^[a-zA-Z0-9/_-]+$ && $prefix != /* && $prefix != *..* ]] || { echo "Prefijo R2 inválido; se conservó $backup" >&2; exit 1; }
  command -v rclone >/dev/null || { echo "Falta rclone; se conservó $backup" >&2; exit 1; }
  export RCLONE_CONFIG_OFFSITE_TYPE=s3 RCLONE_CONFIG_OFFSITE_PROVIDER=Cloudflare
  export RCLONE_CONFIG_OFFSITE_ACCESS_KEY_ID="$BACKUP_R2_ACCESS_KEY_ID"
  export RCLONE_CONFIG_OFFSITE_SECRET_ACCESS_KEY="$BACKUP_R2_SECRET_ACCESS_KEY"
  export RCLONE_CONFIG_OFFSITE_ENDPOINT="$BACKUP_R2_ENDPOINT"
  remote="offsite:${BACKUP_R2_BUCKET}/${prefix}"
  if ! rclone copyto "$backup" "$remote/$(basename "$backup")" --s3-no-check-bucket --s3-no-head --quiet ||
      ! rclone check "$backup" "$remote" --download --one-way --quiet; then
    echo "Falló transferencia/verificación R2; se conservó $backup" >&2
    exit 1
  fi
  bash "$(dirname "$0")/backup_evidences.sh"
  if ! rclone delete "$remote" --min-age "${BACKUP_R2_RETENTION_DAYS}d" --include 'rutahoy_*.dump' --quiet; then
    echo "Falló retención R2; se conservó $backup" >&2
    exit 1
  fi
fi
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'rutahoy_*.dump' -mtime "+$BACKUP_RETENTION_DAYS" -delete
echo "$backup"
