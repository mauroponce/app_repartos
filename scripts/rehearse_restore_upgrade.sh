#!/usr/bin/env bash
set -euo pipefail

backup_file=${1:?Uso: scripts/rehearse_restore_upgrade.sh BACKUP.dump rutahoy_test_ensayo_unico}
rehearsal_db=${2:?Indicá un nombre nuevo rutahoy_test_...}
[[ "$rehearsal_db" =~ ^rutahoy_test_[a-z0-9_]+$ ]] || { echo "Nombre de base aislada inválido" >&2; exit 1; }
[[ -f "$backup_file" ]] || { echo "No se encontró el backup" >&2; exit 1; }

if [[ -n "$(docker compose exec -T db psql -U rutahoy -d postgres -Atqc "SELECT 1 FROM pg_database WHERE datname = '$rehearsal_db'")" ]]; then
  echo "La base de ensayo ya existe; elegí otro nombre" >&2
  exit 1
fi

docker compose exec -T db createdb -U rutahoy "$rehearsal_db"
docker compose exec -T db pg_restore -U rutahoy -d "$rehearsal_db" --no-owner --no-acl --exit-on-error < "$backup_file"

tables=(customers stops customer_schedules customer_products products water_account_entries
  customer_container_balances returnable_container_types water_payments route_reconciliations
  route_load_movements deliveries delivery_attempts stop_evidences sync_operation_evidences
  active_storage_blobs active_storage_attachments)
existing_tables=$(docker compose exec -T db psql -U rutahoy -d "$rehearsal_db" -Atqc \
  "SELECT tablename FROM pg_tables WHERE schemaname = 'public'")
postponement_column=$(docker compose exec -T db psql -U rutahoy -d "$rehearsal_db" -Atqc \
  "SELECT count(*) FROM information_schema.columns WHERE table_name = 'stops' AND column_name = 'postponement_time'")
snapshot() {
  local table
  for table in "${tables[@]}"; do
    grep -Fxq "$table" <<< "$existing_tables" || continue
    docker compose exec -T db psql -U rutahoy -d "$rehearsal_db" -Atqc \
      "SELECT '$table', count(*) FROM $table" || exit 1
  done
  if [[ "$postponement_column" == "1" ]]; then
    docker compose exec -T db psql -U rutahoy -d "$rehearsal_db" -Atqc \
      "SELECT 'postponement_time_present', count(*) FROM stops WHERE postponement_time IS NOT NULL"
  fi
}

before=$(mktemp)
after=$(mktemp)
trap 'rm -f "$before" "$after"' EXIT
snapshot > "$before"
version_before=$(docker compose exec -T db psql -U rutahoy -d "$rehearsal_db" -Atqc \
  "SELECT count(*) FROM schema_migrations WHERE version = '20261226121200'")
echo "Migración 20261226121200 aplicada antes del ensayo: $version_before"

docker compose exec -T -e RAILS_ENV=test -e RUTAHOY_TEST_DATABASE="$rehearsal_db" web bin/rails db:migrate
snapshot > "$after"
if ! diff -u "$before" "$after"; then
  echo "Diferencias de conteo detectadas; revisar antes de cualquier despliegue" >&2
  exit 1
fi
docker compose exec -T db psql -U rutahoy -d "$rehearsal_db" -Atqc \
  "SELECT data_type FROM information_schema.columns WHERE table_name = 'stops' AND column_name = 'postponement_time'"
echo "Conteos conservados. La base aislada $rehearsal_db queda disponible para inspección."
if [[ "$version_before" == "1" ]]; then
  echo "La versión anterior pudo borrar horarios; comparar los valores con un backup anterior a esa migración."
fi
