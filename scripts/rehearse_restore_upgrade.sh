#!/usr/bin/env bash
set -euo pipefail
backup_file=${1:?Uso: scripts/rehearse_restore_upgrade.sh BACKUP.dump rutahoy_test_ensayo_unico}
rehearsal_db=${2:?Indicá un nombre nuevo rutahoy_test_...}
[[ "$rehearsal_db" =~ ^rutahoy_test_[a-z0-9_]+$ ]] || { echo "Nombre de base aislada inválido" >&2; exit 1; }
[[ -f "$backup_file" ]] || { echo "No se encontró el backup" >&2; exit 1; }
if [[ -n "$(docker compose exec -T db psql -U rutahoy -d postgres -Atqc "SELECT 1 FROM pg_database WHERE datname = '$rehearsal_db'")" ]]; then
  echo "La base de ensayo ya existe; elegí otro nombre" >&2; exit 1
fi
umask 077
report_dir=$(mktemp -d tmp/restore-rehearsal.XXXXXX)
docker compose exec -T db createdb -U rutahoy "$rehearsal_db"
docker compose exec -T db pg_restore -U rutahoy -d "$rehearsal_db" --no-owner --no-acl --single-transaction --exit-on-error < "$backup_file"
# DATABASE_URL heredado se neutraliza y se comprueba la conexión efectiva dentro del mismo proceso que migra.
runner=(docker compose exec -T -e RAILS_ENV=test -e RUTAHOY_TEST_DATABASE="$rehearsal_db" -e CONTAINER_REVIEW_BACKFILL="${CONTAINER_REVIEW_BACKFILL:-0}" -e CATALOG_TIMESTAMP_REFRESH="${CATALOG_TIMESTAMP_REFRESH:-0}" web env -u DATABASE_URL bin/rails runner)
"${runner[@]}" 'expected = ENV.fetch("RUTAHOY_TEST_DATABASE"); actual = ActiveRecord::Base.connection.select_value("SELECT current_database()"); abort "Conexión insegura" unless Rails.env.test? && expected.match?(/\Arutahoy_test_[a-z0-9_]+\z/) && actual == expected; if ActiveRecord::Base.connection.data_source_exists?("returnable_container_types"); Rails.application.load_tasks; Rake::Task["containers:preflight"].invoke; else; puts "Preflight de envases omitido: el esquema anterior no tiene returnable_container_types"; end'
if [[ "${CONTAINER_REVIEW_BACKFILL:-0}" == 1 ]]; then
  "${runner[@]}" scripts/verify_container_review_backfill.rb > "$report_dir/container_review_before.json"
fi
"${runner[@]}" scripts/restore_snapshot.rb > "$report_dir/before.json"
"${runner[@]}" 'expected = ENV.fetch("RUTAHOY_TEST_DATABASE"); actual = ActiveRecord::Base.connection.select_value("SELECT current_database()"); abort "Conexión insegura" unless Rails.env.test? && expected.match?(/\Arutahoy_test_[a-z0-9_]+\z/) && actual == expected; puts "Migrando exclusivamente #{actual}"; ActiveRecord::Base.connection_pool.migration_context.migrate'
"${runner[@]}" "load 'scripts/restore_snapshot.rb'" "$report_dir/before.json" > "$report_dir/after.json"
if [[ "${CONTAINER_REVIEW_BACKFILL:-0}" == 1 ]]; then
  "${runner[@]}" scripts/verify_container_review_backfill.rb "$report_dir/container_review_before.json"
fi
if ! diff -u "$report_dir/before.json" "$report_dir/after.json"; then
  echo "Diferencias de datos detectadas: revisar $report_dir antes de cualquier despliegue" >&2; exit 1
fi
echo "Datos, importes, horarios y referencias conservados. Informes: $report_dir. Base: $rehearsal_db"
echo "Si 20261226121200 ya había eliminado horarios, se necesita el backup anterior para recuperarlos."
