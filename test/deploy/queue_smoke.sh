#!/usr/bin/env bash
set -Eeuo pipefail
[[ "${RUTAHOY_DISPOSABLE_DB:-}" == 1 && "${DATABASE_URL:-}" == *'_prod_smoke_'* && ( "${DATABASE_URL:-}" == *'@db/'* || "${DATABASE_URL:-}" == *'@127.0.0.1/'* ) ]] || { echo 'Solo PostgreSQL descartable de CI' >&2; exit 1; }
export RAILS_ENV=production
export SECRET_KEY_BASE=0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef
export APP_HOST=production-test.invalid
export RAILS_SERVE_STATIC_FILES=1 BIND_ADDRESS=127.0.0.1 PORT=3000
SMOKE_STATE="$(mktemp)"
export SMOKE_STATE
smoke_worker=''
smoke_web=''
cleanup() {
  if [[ -n "$smoke_worker" ]]; then kill -TERM "$smoke_worker" 2>/dev/null || true; wait "$smoke_worker" 2>/dev/null || true; fi
  if [[ -n "$smoke_web" ]]; then kill -TERM "$smoke_web" 2>/dev/null || true; wait "$smoke_web" 2>/dev/null || true; fi
  rm -f "$SMOKE_STATE"
}
trap cleanup EXIT

bin/rails assets:precompile > /tmp/rutahoy-assets-smoke.log 2>&1
bin/rails db:prepare
SMOKE_PHASE=seed bin/rails runner test/deploy/queue_smoke.rb
for restart in 1 2; do
  printf 'Arranque de Solid Queue %s/2\n' "$restart"
  started="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  bin/jobs > /tmp/rutahoy-queue-smoke.log 2>&1 &
  smoke_worker=$!
  ready=false
  for _ in {1..40}; do
    if JOBS_STARTED_AFTER="$started" bin/jobs-healthy >/dev/null 2>&1; then ready=true; break; fi
    if ! kill -0 "$smoke_worker" 2>/dev/null; then break; fi
    sleep 1
  done
  [[ "$ready" == true ]] || { cat /tmp/rutahoy-queue-smoke.log >&2; exit 1; }
  kill -TERM "$smoke_worker"
  wait "$smoke_worker" || true
  smoke_worker=''
done
SMOKE_PHASE=check bin/rails runner test/deploy/queue_smoke.rb
bundle exec puma -C config/puma.rb > /tmp/rutahoy-web-smoke.log 2>&1 &
smoke_web=$!
ready=false
for _ in {1..40}; do
  if curl -fsS --max-time 3 http://127.0.0.1:3000/up >/dev/null 2>&1; then ready=true; break; fi
  if ! kill -0 "$smoke_web" 2>/dev/null; then break; fi
  sleep 1
done
[[ "$ready" == true ]] || { cat /tmp/rutahoy-web-smoke.log >&2; exit 1; }
asset="$(find public/assets -maxdepth 1 -type f -name 'application-*.css' -printf '%f\n' | head -n 1)"
headers=(-H 'Host: production-test.invalid' -H 'X-Forwarded-Proto: https')
curl -fsS --max-time 5 "${headers[@]}" "http://127.0.0.1:3000/assets/$asset" >/dev/null
curl -fsS --max-time 5 "${headers[@]}" http://127.0.0.1:3000/repartidor/manifest.webmanifest >/dev/null
curl -fsS --max-time 5 "${headers[@]}" http://127.0.0.1:3000/repartidor/service-worker.js >/dev/null
echo 'Puma loopback, asset y PWA sobre la base unificada: OK'
