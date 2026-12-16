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

### Levantar toda la aplicación (PostgreSQL 16 + Rails + Solid Queue + Tailwind)

```bash
docker compose up
```

### Correr tests dentro del contenedor

```bash
docker compose exec web bin/rails test
```

### Consola Rails y carga de catálogo geográfico (`db:seed`)

```bash
docker compose exec web bin/rails console
docker compose exec web bin/rails db:seed
```

### Recrear contenedor luego de cambios (por ej. en `.env`)

```bash
docker compose up -d --force-recreate web
```

## Variables de entorno requeridas

Configurá en `.env`:

* `PMTILES_URL`: URL pública al archivo `.pmtiles` en Cloudflare R2
* `LOCATIONIQ_API_KEY`: API key de LocationIQ (Forward Geocoding)
* `GEMINI_API_KEY`: API key de Google AI Studio para `gemini-3.5-flash-lite`