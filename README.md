# RutaHoy v2

SaaS multi-tenant en **Ruby on Rails 8.1** para la planificación y ejecución diaria de repartos locales (alimentos, bebidas, panificados, insumos).

## Stack técnico

* **Backend y base de datos:** Ruby on Rails 8.1 + PostgreSQL 16
* **Jobs en segundo plano:** Solid Queue
* **Frontend:** Hotwire (Turbo + Stimulus) + TailwindCSS
* **Mapas y geocodificación:** MapLibre GL JS + PMTiles (Cloudflare R2) + LocationIQ
* **Normalización de importaciones:** Gemini 3.5 Flash-Lite
* **PWA para repartidores:** Modo offline-first con sincronización idempotente

## Comandos principales (Docker)

Producción en VPS: [docs/DEPLOYMENT.md](docs/DEPLOYMENT.md).

### Levantar toda la aplicación (PostgreSQL 16 + Rails + Solid Queue + Tailwind)

```bash
docker compose up
```

### Correr tests dentro del contenedor

```bash
docker compose exec -e RAILS_ENV=test -e RUTAHOY_TEST_DATABASE=rutahoy_test_mi_sesion_nueva web bin/rails db:create
docker compose exec -e RAILS_ENV=test -e RUTAHOY_TEST_DATABASE=rutahoy_test_mi_sesion_nueva web bin/rails db:schema:load
docker compose exec -e RAILS_ENV=test -e RUTAHOY_TEST_DATABASE=rutahoy_test_mi_sesion_nueva web bin/rails test
```

Elegí un nombre **nuevo** `rutahoy_test_<identificador>` y comprobá que no exista antes de correr `test`, `db:create`, `db:migrate` o `db:schema:load`: esos comandos pueden preparar o reinicializar la base de test. Por ejemplo, `docker compose exec db psql -U rutahoy -d postgres -Atc "SELECT datname FROM pg_database WHERE datname = 'rutahoy_test_mi_sesion_nueva'"` no debe devolver filas. La configuración rechaza `rutahoy_test` y cualquier nombre de desarrollo o producción; `RUTAHOY_TEST_DATABASE` prevalece sobre un `DATABASE_URL` heredado de `.env`. Si se usa sólo `DATABASE_URL`, su nombre también debe cumplir el patrón aislado. Cada test crea sus propias localidades; `test/services/localities/catalog_test.rb` carga un catálogo mínimo propio. Para cargar el catálogo completo en un entorno de demo, ejecutá `bin/rails localities:load` allí.

### Consola Rails y carga de catálogo geográfico

```bash
docker compose exec web bin/rails console
docker compose exec web bin/rails localities:load
```

`db:seed` carga el catálogo y crea el superadministrador inicial sólo en development. No crea empresas de ejemplo.

El perfil `water_delivery` está en implementación y su alta permanece oculta por defecto. Ver [configuración y operación de reparto de agua](docs/water-delivery.md) antes de habilitar `WATER_DELIVERY_PROFILE_ENABLED=1` en un entorno de validación.

### Recrear contenedor luego de cambios (por ej. en `.env`)

```bash
docker compose up -d --force-recreate web
```

## Variables de entorno requeridas

Configurá en `.env`:

* `PMTILES_URL`: URL pública al archivo `.pmtiles` en Cloudflare R2
* `LOCATIONIQ_API_KEY`: API key de LocationIQ (Forward Geocoding)
* `GEMINI_API_KEY`: API key de Google AI Studio para `gemini-3.5-flash-lite`

### Archivos adjuntos de las visitas

Los archivos de la PWA del Repartidor se suben directamente al bucket privado de Cloudflare R2 en todos los entornos; Rails solo autoriza la carga y guarda la referencia. Configurá `R2_ACCESS_KEY_ID`, `R2_SECRET_ACCESS_KEY`, `R2_BUCKET` y `R2_ENDPOINT` también en desarrollo.

Configurá CORS en el bucket de evidencias para permitir el origen exacto de la aplicación, el método `PUT` y los encabezados `Content-Type`, `Content-MD5`, `Content-Disposition` y `x-amz-*`. En desarrollo, agregá `http://localhost:3000` como origen.
