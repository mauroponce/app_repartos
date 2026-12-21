#!/usr/bin/env bash
set -Eeuo pipefail
APP_ROOT=/srv/rutahoy
[[ $(id -un) == rutahoy ]] || { echo 'Ejecutá como rutahoy' >&2; exit 1; }
[[ ${1:-} =~ ^[0-9a-f]{7,40}$ ]] || { echo 'Uso: bash scripts/rollback.sh COMMIT' >&2; exit 1; }
[[ ${ROLLBACK_SCHEMA_COMPATIBLE:-} == 1 ]] || { echo 'Verificá compatibilidad del código anterior con el esquema actual y ejecutá con ROLLBACK_SCHEMA_COMPATIBLE=1. No se revierte la base.' >&2; exit 1; }
exec 9>"$APP_ROOT/shared/deploy.lock"
flock -n 9 || { echo 'Hay otro deploy en curso' >&2; exit 1; }
old=$(readlink -f "$APP_ROOT/current")
target=''
for candidate in "$APP_ROOT"/releases/*; do
  [[ -d $candidate/.git ]] || continue
  sha=$(git -C "$candidate" rev-parse HEAD)
  if [[ $sha == "$1"* ]]; then target=$candidate; break; fi
done
[[ -n $target && $target != "$old" ]] || { echo 'Commit no encontrado entre releases anteriores' >&2; exit 1; }
sudo -n systemctl stop rutahoy-jobs.service
sudo -n systemctl stop rutahoy-web.service
ln -sfn "$target" "$APP_ROOT/current.next"
mv -Tf "$APP_ROOT/current.next" "$APP_ROOT/current"
if sudo -n systemctl start rutahoy-web.service && curl --retry 10 --retry-delay 2 --retry-connrefused --fail --silent http://127.0.0.1:3000/up >/dev/null && sudo -n systemctl start rutahoy-jobs.service; then
  echo "Rollback de código correcto: $(git -C "$target" rev-parse HEAD)"
else
  ln -sfn "$old" "$APP_ROOT/current.next"
  mv -Tf "$APP_ROOT/current.next" "$APP_ROOT/current"
  sudo -n systemctl start rutahoy-web.service || true
  sudo -n systemctl start rutahoy-jobs.service || true
  echo 'Falló rollback; se restauró el enlace previo. Revisá los logs.' >&2
  exit 1
fi
