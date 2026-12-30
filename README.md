# RutaHoy v2

RutaHoy es un **servicio de organización y automatización de repartos** para distribuidoras de agua y soda de Argentina, con soporte para reparto general. Ayuda a evitar visitas olvidadas, preparar recorridos y atender excepciones con menos trabajo administrativo. La aplicación multi-tenant en Ruby on Rails 8.1 sostiene ese servicio; la [visión de producto](docs/product-vision.md) reúne las decisiones vigentes.

Las visitas recurrentes y los recorridos se preparan automáticamente antes de la salida. Administración puede modificar la jornada y atender visitas sin asignar, ausencias e incidencias; no necesita publicar recorridos. Los controles de ventas, cobranzas, envases y carga se usan según las necesidades de cada empresa. Los informes por correo y las oportunidades comerciales dependen de su activación y de datos reales suficientes.

## Navegación actual

- **Repartos:** Repartos (Mapa y Tabla), Recurrentes e Incidencias. `/admin/repartos` es la planificación; `/admin/repartos/tabla` concentra seguimiento operativo, resultados y rendición del día.
- **Clientes:** Clientes y, sólo para `water_delivery`, Cobranzas. La ficha de cliente muestra envases por tipo, apertura conocida o desconocida, movimientos y correcciones auditadas.
- **Configuración:** Productos y Repartidores.
- **Analizar:** tablero activo de ventas, cobros, visitas y, para agua, envases registrados y oportunidades de recuperación.

En empresas de agua, Productos permite asociar un tipo de envase existente o crear uno nuevo, compartido entre productos. La PWA calcula entregas por producto y registra los vacíos retirados; los cierres actualizan el libro de envases sin mezclarlo con la cuenta monetaria. Los movimientos que llegan después de un conteo físico anterior o de la misma jornada quedan visibles para conciliación, sin modificar la cantidad contada. Conviene contar después de sincronizar los teléfonos, al terminar la jornada. Clientes permite exportar envases por tipo y estado; `bin/rails containers:audit COMPANY_ID=...` informa diferencias sin corregirlas. Las empresas nuevas comienzan con el catálogo vacío.

Por compatibilidad, `/admin/planificar` abre planificación y `/admin/seguimiento` abre la tabla; `/admin/rendiciones` redirige a la tabla, al reporte con fechas o a la rendición de la ruta indicada. `/admin/historial` redirige a la tabla o, con filtros de período o ruta, al reporte por período `/admin/repartos/reportes`. El reporte existe pero no es un módulo activo del menú; estas direcciones antiguas no son módulos independientes.

## Stack técnico

* **Backend y base de datos:** Ruby on Rails 8.1 + PostgreSQL 16
* **Jobs en segundo plano:** Solid Queue
* **Frontend:** Hotwire (Turbo + Stimulus) + TailwindCSS
* **Mapas y geocodificación:** MapLibre GL JS + PMTiles (Cloudflare R2) + LocationIQ
* **Normalización de importaciones:** normalización determinista local contra el catálogo de localidades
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

Super Admin puede crear empresas de reparto general o de agua. Ambas nacen sin datos ficticios. Ver [configuración y operación de reparto de agua](docs/water-delivery.md) y [demo comercial opcional](docs/demo_comercial.md).

### Recrear contenedor luego de cambios (por ej. en `.env`)

```bash
docker compose up -d --force-recreate web
```

## Variables de entorno y dependencias

Configurá en `.env`:

* `PMTILES_URL`: URL pública al archivo `.pmtiles` en Cloudflare R2
* `LOCATIONIQ_API_KEY`: API key de LocationIQ (Forward Geocoding)

### Archivos adjuntos de las visitas

Los archivos de la PWA del Repartidor se suben directamente al bucket privado de Cloudflare R2 en todos los entornos; Rails solo autoriza la carga y guarda la referencia. Configurá `R2_EVIDENCES_ACCESS_KEY_ID`, `R2_EVIDENCES_SECRET_ACCESS_KEY`, `R2_EVIDENCES_BUCKET` y `R2_EVIDENCES_ENDPOINT` también en desarrollo.

Configurá CORS en el bucket de evidencias para permitir el origen exacto de la aplicación, los métodos `GET`, `HEAD` y `PUT`, y los encabezados `Content-Type`, `Content-MD5`, `Content-Disposition` y `x-amz-*`. La política de producción está en `ops/r2_evidences_cors.json`; en desarrollo, agregá `http://localhost:3000` como origen sólo si usás un bucket separado.
