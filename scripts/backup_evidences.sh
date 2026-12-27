#!/usr/bin/env bash
set -Eeuo pipefail
umask 077

for key in R2_EVIDENCES_BUCKET R2_EVIDENCES_ENDPOINT R2_EVIDENCES_ACCESS_KEY_ID R2_EVIDENCES_SECRET_ACCESS_KEY BACKUP_R2_BUCKET BACKUP_R2_ENDPOINT BACKUP_R2_ACCESS_KEY_ID BACKUP_R2_SECRET_ACCESS_KEY; do
  [[ -n ${!key:-} ]] || { echo "Falta $key para respaldar evidencias" >&2; exit 1; }
done
[[ $R2_EVIDENCES_BUCKET != "$BACKUP_R2_BUCKET" ]] || { echo 'Las evidencias y su backup requieren buckets distintos' >&2; exit 1; }
for bucket in "$R2_EVIDENCES_BUCKET" "$BACKUP_R2_BUCKET"; do
  [[ $bucket =~ ^[a-z0-9][a-z0-9.-]*$ ]] || { echo 'Nombre de bucket inválido' >&2; exit 1; }
done
for endpoint in "$R2_EVIDENCES_ENDPOINT" "$BACKUP_R2_ENDPOINT"; do
  [[ $endpoint =~ ^https://[a-z0-9.-]+\.r2\.cloudflarestorage\.com/?$ ]] || { echo 'Endpoint R2 inválido' >&2; exit 1; }
done
prefix=${BACKUP_R2_EVIDENCES_PREFIX:-evidences}
database_prefix=${BACKUP_R2_PREFIX:-database}
for path in "$prefix" "$database_prefix"; do
  [[ $path =~ ^[a-zA-Z0-9/_-]+$ && $path != /* && $path != *..* ]] || { echo 'Prefijo R2 inválido' >&2; exit 1; }
done
[[ $prefix != "$database_prefix" && $prefix != "$database_prefix/"* && $database_prefix != "$prefix/"* ]] || {
  echo 'Los prefijos de dumps y evidencias deben estar separados' >&2; exit 1;
}
command -v rclone >/dev/null || { echo 'Falta rclone para respaldar evidencias' >&2; exit 1; }

export RCLONE_CONFIG_EVIDENCES_TYPE=s3 RCLONE_CONFIG_EVIDENCES_PROVIDER=Cloudflare
export RCLONE_CONFIG_EVIDENCES_ACCESS_KEY_ID="$R2_EVIDENCES_ACCESS_KEY_ID"
export RCLONE_CONFIG_EVIDENCES_SECRET_ACCESS_KEY="$R2_EVIDENCES_SECRET_ACCESS_KEY"
export RCLONE_CONFIG_EVIDENCES_ENDPOINT="$R2_EVIDENCES_ENDPOINT"
export RCLONE_CONFIG_OFFSITE_TYPE=s3 RCLONE_CONFIG_OFFSITE_PROVIDER=Cloudflare
export RCLONE_CONFIG_OFFSITE_ACCESS_KEY_ID="$BACKUP_R2_ACCESS_KEY_ID"
export RCLONE_CONFIG_OFFSITE_SECRET_ACCESS_KEY="$BACKUP_R2_SECRET_ACCESS_KEY"
export RCLONE_CONFIG_OFFSITE_ENDPOINT="$BACKUP_R2_ENDPOINT"

source="evidences:${R2_EVIDENCES_BUCKET}"
destination="offsite:${BACKUP_R2_BUCKET}/${prefix}"
# Claves de Active Storage son inmutables: copiar sólo objetos nuevos y fallar si alguno cambió.
rclone copy "$source" "$destination" --immutable --checksum --transfers 1 --checkers 2 --buffer-size 4M --s3-no-check-bucket --s3-no-head --quiet
# Un objeto eliminado del origen permanece en el backup; no usar sync.
rclone check "$source" "$destination" --one-way --checksum --checkers 2 --quiet
