#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

BACKUP_DIR=${BACKUP_DIR:-/srv/rutahoy/shared/backups}
DB_NAME=${DB_NAME:-rutahoy_production}
BACKUP_RETENTION_DAYS=${BACKUP_RETENTION_DAYS:-7}
BACKUP_MIN_FREE_MB=${BACKUP_MIN_FREE_MB:-512}
[[ $BACKUP_RETENTION_DAYS =~ ^[0-9]+$ && $BACKUP_MIN_FREE_MB =~ ^[0-9]+$ ]] || { echo 'Retención/espacio inválidos' >&2; exit 1; }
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
find "$BACKUP_DIR" -maxdepth 1 -type f -name 'rutahoy_*.dump' -mtime "+$BACKUP_RETENTION_DAYS" -delete
echo "$backup"
