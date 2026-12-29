#!/usr/bin/env bash
set -Eeuo pipefail
umask 027

APP_ROOT=/srv/rutahoy
SHARED="$APP_ROOT/shared"
RELEASES="$APP_ROOT/releases"
CURRENT="$APP_ROOT/current"
REPO_URL=git@github.com:mauroponce/app_repartos.git
ENV_FILE=/etc/rutahoy/rutahoy.env
MIN_FREE_MB=${DEPLOY_MIN_FREE_MB:-1500}
requested_commit=${DEPLOY_COMMIT:-}
[[ $(id -un) == rutahoy ]] || { echo 'Ejecutá como usuario rutahoy' >&2; exit 1; }
[[ -r $ENV_FILE && -x /opt/rutahoy/ruby/bin/ruby ]] || { echo 'Falta setup_server.sh o la configuración de entorno' >&2; exit 1; }
[[ $MIN_FREE_MB =~ ^[0-9]+$ ]] || { echo 'DEPLOY_MIN_FREE_MB inválido' >&2; exit 1; }
[[ -z $requested_commit || $requested_commit =~ ^[0-9a-f]{40}$ ]] || { echo 'DEPLOY_COMMIT requiere un SHA completo de 40 caracteres' >&2; exit 1; }
set -a
source "$ENV_FILE"
set +a
export RAILS_ENV=production BUNDLE_PATH="$SHARED/bundle" BUNDLE_WITHOUT=development:test BUNDLE_DEPLOYMENT=true BUNDLE_FROZEN=true
export PATH=/opt/rutahoy/ruby/bin:/usr/local/bin:/usr/bin:/bin
export BOOTSNAP_CACHE_DIR="$SHARED/tmp/bootsnap"
[[ ${ACTIVE_STORAGE_SERVICE:-} == cloudflare_r2 ]] || { echo 'ACTIVE_STORAGE_SERVICE debe ser cloudflare_r2' >&2; exit 1; }
for key in RAILS_MASTER_KEY APP_HOST R2_EVIDENCES_ACCESS_KEY_ID R2_EVIDENCES_SECRET_ACCESS_KEY R2_EVIDENCES_BUCKET R2_EVIDENCES_ENDPOINT PMTILES_URL LOCATIONIQ_API_KEY; do
  value=${!key:-}
  [[ -n $value && $value != *REEMPLAZAR* ]] || { echo "Falta configurar $key" >&2; exit 1; }
done
[[ $APP_HOST == app.rutahoy.com ]] || { echo 'APP_HOST debe ser app.rutahoy.com; la landing usa rutahoy.com' >&2; exit 1; }
[[ ! ${DATABASE_URL:-} && ! ${DB_HOST:-} ]] || { echo 'Producción debe usar PostgreSQL local por socket' >&2; exit 1; }
[[ ${PUMA_BIND_HOST:-127.0.0.1} == 127.0.0.1 ]] || { echo 'Puma debe escuchar sólo en 127.0.0.1' >&2; exit 1; }
[[ ${PORT:-3000} == 3000 ]] || { echo 'Caddy espera Puma en el puerto 3000' >&2; exit 1; }
mkdir -p "$RELEASES" "$SHARED/tmp" "$SHARED/backups" "$SHARED/storage"
[[ -L $CURRENT || -f $SHARED/data_state_verified ]] || { echo 'Primer deploy: verificá si existe producción previa y creá data_state_verified según docs/DEPLOYMENT.md' >&2; exit 1; }
exec 9>"$SHARED/deploy.lock"
flock -n 9 || { echo 'Ya hay un despliegue en curso' >&2; exit 1; }
available_kb=$(df -Pk "$APP_ROOT" | awk 'NR==2 {print $4}')
(( available_kb >= MIN_FREE_MB * 1024 )) || { echo 'Espacio insuficiente para desplegar' >&2; exit 1; }
psql -X -qAt -d rutahoy_production -c 'SELECT 1' >/dev/null

# Nunca activar la configuración de una sola base sobre datos auxiliares sin migrarlos.
legacy=$(psql -X -qAt -d postgres -c "SELECT datname FROM pg_database WHERE datname IN ('rutahoy_production_queue','rutahoy_production_cache','rutahoy_production_cable')")
[[ ! $legacy || -f $SHARED/legacy_consolidated ]] || { echo 'Hay bases auxiliares heredadas. Seguí la migración de docs/DEPLOYMENT.md' >&2; exit 1; }

old_release=$(readlink -f "$CURRENT" 2>/dev/null || true)
stopped=false
migration_started=false
backup=''
on_error() {
  rc=$?
  trap - ERR
  echo "Deploy falló (código $rc). Revisá journalctl y la salida anterior." >&2
  [[ -z $backup ]] || echo "Backup previo conservado: $backup" >&2
  if [[ $stopped == true ]]; then
    if [[ $migration_started == true ]]; then
      sudo -n systemctl stop rutahoy-jobs.service || true
      sudo -n systemctl stop rutahoy-web.service || true
      echo 'Las migraciones comenzaron: el esquema puede haber cambiado. Servicios detenidos; no se vuelve automáticamente al código anterior ni se restaura la base.' >&2
      echo "Revisá el esquema y la compatibilidad. Si el código nuevo es viable, corregí el fallo y reiniciá esa release; si no, seguí docs/DEPLOYMENT.md con el backup previo $backup en una base aislada antes de recuperar." >&2
    elif [[ -n $old_release ]]; then
      sudo -n systemctl stop rutahoy-jobs.service || true
      sudo -n systemctl stop rutahoy-web.service || true
      ln -sfn "$old_release" "$CURRENT.next"
      mv -Tf "$CURRENT.next" "$CURRENT"
      sudo -n systemctl start rutahoy-web.service || true
      sudo -n systemctl start rutahoy-jobs.service || true
    else
      sudo -n systemctl stop rutahoy-jobs.service || true
      sudo -n systemctl stop rutahoy-web.service || true
      if [[ -L $CURRENT && $(readlink -f "$CURRENT") == "${release:-}" ]]; then unlink "$CURRENT"; fi
      echo 'Primer deploy: no hay versión anterior para reiniciar.' >&2
    fi
  fi
  exit "$rc"
}
trap on_error ERR

release="$RELEASES/$(date -u +%Y%m%dT%H%M%SZ)-$$"
echo 'Obteniendo código...'
git clone --quiet --depth 1 --branch main --single-branch "$REPO_URL" "$release"
if [[ -n $requested_commit ]]; then
  if [[ $(git -C "$release" rev-parse HEAD) != "$requested_commit" ]]; then
    if ! git -C "$release" fetch --quiet --depth 1 origin "$requested_commit"; then
      git -C "$release" fetch --quiet --unshallow origin main
    fi
    git -C "$release" cat-file -e "$requested_commit^{commit}" || { echo 'El SHA no está disponible en el repositorio' >&2; exit 1; }
    git -C "$release" checkout --quiet --detach "$requested_commit"
  fi
  [[ $(git -C "$release" rev-parse HEAD) == "$requested_commit" ]] || { echo 'El SHA solicitado no coincide con la release' >&2; exit 1; }
fi
touch "$release/.rutahoy-managed-release"
commit=$(git -C "$release" rev-parse HEAD)
echo "Commit: $commit"
[[ $(cat "$release/.ruby-version") == "$(cat /opt/rutahoy/ruby/VERSION)" ]] || { echo 'El commit requiere otra versión de Ruby' >&2; exit 1; }

# En 1 GB, detener Rails antes de instalar gemas o compilar CSS evita picos de memoria.
stopped=true
sudo -n systemctl stop rutahoy-jobs.service
sudo -n systemctl stop rutahoy-web.service
cd "$release"
bundle check >/dev/null || bundle install --jobs=1 --retry=2 --quiet

asset_paths=(app/assets app/javascript app/views app/helpers vendor/javascript config/importmap.rb config/initializers/assets.rb Gemfile.lock)
new_assets=$(git ls-tree -r HEAD -- "${asset_paths[@]}" | sha256sum | cut -d' ' -f1)
old_assets=''
if [[ -n $old_release && -d $old_release/public/assets ]]; then
  old_assets=$(git -C "$old_release" ls-tree -r HEAD -- "${asset_paths[@]}" | sha256sum | cut -d' ' -f1)
fi
if [[ $new_assets == "$old_assets" ]]; then
  mkdir -p "$release/public/assets"
  cp -a "$old_release/public/assets/." "$release/public/assets/"
  if [[ -d $old_release/app/assets/builds ]]; then cp -a "$old_release/app/assets/builds/." "$release/app/assets/builds/"; fi
else
  bin/rails assets:precompile >/dev/null
fi

has_container_types=$(psql -X -qAt -d rutahoy_production -c "SELECT to_regclass('public.returnable_container_types') IS NOT NULL")
if [[ $has_container_types == t ]]; then
  bin/rails containers:preflight
fi
backup=$(bash "$release/scripts/backup.sh")
echo "Backup previo: $backup"
migration_started=true
bin/rails db:migrate >/dev/null
if [[ -z $old_release ]]; then
  bin/rails runner 'Localities::Catalog.load! if Locality.count.zero?'
fi
ln -sfn "$release" "$CURRENT.next"
mv -Tf "$CURRENT.next" "$CURRENT"
sudo -n systemctl start rutahoy-web.service
healthy=false
for _ in {1..30}; do
  if curl --silent --fail --max-time 2 http://127.0.0.1:3000/up >/dev/null; then healthy=true; break; fi
  sleep 2
done
[[ $healthy == true ]] || { echo 'Falló el health check local' >&2; false; }
sudo -n systemctl start rutahoy-jobs.service
systemctl is-active --quiet rutahoy-jobs.service
sudo -n systemctl enable --now rutahoy-backup.timer
stopped=false
printf '%s %s %s\n' "$(date -u +%FT%TZ)" "$commit" "$backup" >>"$SHARED/deployments.log" || echo 'No se pudo escribir deployments.log' >&2
mapfile -t managed_releases < <(find "$RELEASES" -mindepth 2 -maxdepth 2 -name .rutahoy-managed-release -printf '%h\n' | sort -r)
for ((i=3; i<${#managed_releases[@]}; i++)); do
  candidate=${managed_releases[i]}
  if [[ $candidate != "$release" && $candidate != "$old_release" && $candidate == "$RELEASES/"* ]]; then
    rm -rf -- "$candidate" || echo "No se pudo limpiar $candidate" >&2
  fi
done
echo "Deploy correcto: $commit"
