# RutaHoy

Las reglas de conversión comercial, contratación, cancelación y MRR se documentan en [proceso comercial](docs/proceso_comercial.md).

SaaS para planificar y controlar repartos de pequeñas distribuidoras argentinas con flota propia. El administrativo prepara hojas en **Planificar rutas** y sigue la jornada en **Centro de operaciones**; el repartidor usa una PWA que puede registrar trabajo sin conexión. Las decisiones de producto están en [producto y alcance](docs/producto_y_alcance.md) y el resto en el [índice de documentación](docs/README.md).

El acceso de empresas comparte un único origen: `/admin` para administración, `/repartidor` para la PWA y `/plataforma` para RutaHoy. La empresa se obtiene del usuario autenticado. Ver [arquitectura multiempresa](docs/arquitectura_multiempresa.md) y [alta de empresas](docs/alta_de_empresas.md).

## Tecnologías

Monolito Rails 8.1, Ruby según [`.ruby-version`](.ruby-version), PostgreSQL 18, ERB/Hotwire (Turbo y Stimulus), Tailwind, Solid Queue, Leaflet/OpenStreetMap y OSRM autohospedado. VROOM es opcional para varias hojas. Docker Compose sirve desarrollo; [Ubuntu nativo](docs/produccion_ubuntu.md) prepara la producción en un VPS. El mapa de teselas, la geocodificación y OSRM son servicios distintos.

## Desarrollo local

Requiere Docker Engine y Docker Compose. Desde la raíz:

```sh
docker compose up --build -d
```

Abrir <http://localhost:3006>. `setup` prepara la base única de desarrollo, incluidas las tablas de Solid Queue, y los estilos; `web`, `worker` y `css` sirven aplicación, jobs y CSS. Solo Rails publica un puerto local. La base y los jobs persisten en un volumen. Los datos de `db:seed` son **exclusivos de desarrollo**; por ejemplo, `admin@repartos.test` / `Repartos-demo-2026` para Distribuidora Sur. No usar esas credenciales en producción.

```sh
docker compose logs -f web worker
docker compose exec web bin/rails db:migrate
docker compose exec web bin/rails console
docker compose down
```

`docker compose down` conserva las bases; `--volumes` las elimina **solo en desarrollo**. Tras cambiar dependencias, reconstruir la imagen y consultar [CI](docs/ci.md). Para preparar el dataset vial AMBA, seguir [OSRM](docs/osrm.md); la planificación manual funciona sin el servicio.

## Pruebas

La comprobación integral aislada ejecuta Rails, JavaScript, Chromium, RuboCop, Brakeman, auditorías de dependencias y pruebas de backups:

```sh
docker compose -f compose.ci.yml up --build --abort-on-container-exit --exit-code-from ci
docker compose -f compose.ci.yml down --volumes --remove-orphans
```

El segundo comando limpia **solo** la infraestructura efímera de CI. Para comprobaciones focalizadas en desarrollo:

```sh
docker compose exec web bin/rails test
docker compose exec web bin/rubocop
docker compose exec web bin/brakeman --no-pager
```

GitHub Actions ejecuta `bin/ci` en push y pull request; no despliega. Ver [comandos, requisitos y diagnóstico](docs/ci.md). Las pruebas automatizadas no acreditan dispositivos físicos Android/iPhone ni un servidor productivo.

## Demo local

```sh
docker compose exec -T web bin/rails demo:pilot
```

La tarea carga una empresa aislada con cinco repartidores, cinco vehículos y datos **sintéticos**. No consulta geocodificadores ni publica los borradores futuros. La [guía de demo](docs/demo_piloto.md) explica cuentas, fechas, preparación opcional de geometrías con OSRM y límites del escenario. El [recorrido de cinco camionetas](docs/guia_cinco_camionetas.md) describe una jornada administrativa.

## Estructura

- `app/controllers`, `app/models`, `app/services`, `app/jobs`: endpoints Rails, datos, reglas de negocio y trabajos Solid Queue.
- `app/views`, `app/javascript/controllers`, `app/javascript/route_map.js`: ERB, Stimulus y el mapa Leaflet compartido entre planificación y Operaciones.
- `app/javascript/offline`, `app/controllers/driver_api`: PWA, cola local y sincronización autenticada.
- `config/routes.rb`, `config/recurring.yml`, `config/routing`: rutas HTTP, trabajos periódicos y perfil de mapa.
- `db`, `test`, `script`, `bin`: esquemas/migraciones, pruebas y herramientas operativas.

El panel principal está en `/admin/operaciones`; `/admin/planificar-rutas` reúne pedidos, borradores y mapa. Guardar, calcular u optimizar **no publica**: cada publicación requiere revisión explícita. La PWA solo recibe datos publicados al sincronizar. Las visitas locales offline no son confirmaciones del servidor. [Planificador](docs/planificador.md), [Operaciones](docs/centro_operaciones.md), [PWA](docs/pwa_offline.md).

## Operación y límites

- OSRM usa por defecto un recorte AMBA y perfil automóvil. No modela tráfico en vivo ni restricciones de camiones. Las distancias y ETA solo aparecen con cálculo vial válido. [OSRM](docs/osrm.md).
- Un cliente importado puede conservar **ubicación pendiente** y planificarse manualmente. El formulario de Clientes exige confirmar coordenadas al guardar una ubicación nueva; las importaciones tienen sus propias reglas. [Importación de clientes](docs/importacion_clientes.md).
- `OSM_TILES_URL` configura teselas OSM independientes de OSRM. El valor de desarrollo es `https://tile.openstreetmap.org/{z}/{x}/{y}.png`; para operación comercial sostenida, preparar una fuente OSM propia, definir la variable en `/etc/rutahoy/rails.env` y comprobar atribución, caché y política de uso. [Teselas](docs/centro_operaciones.md#teselas-openstreetmap).
- GPS es voluntario y solo se comparte con la PWA visible y consentimiento válido. Las copias externas R2 cifradas y la restauración requieren configuración y comprobación reales. [GPS](docs/gps_opcional.md), [producción y backups](docs/produccion_ubuntu.md).

No consta despliegue comercial real ni pruebas en Android/iPhone físicos. Antes de un piloto, completar la [matriz de dispositivos](docs/pruebas_dispositivos_piloto.md), validar domicilios/cobertura OSRM y probar una restauración externa.
