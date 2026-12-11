# Estabilización final del MVP · 11/12/2026

Esta página conserva el resultado de aquella iteración. La versión Ruby vigente se consulta en `.ruby-version` y en [CI](ci.md).

## Resultado

- La PWA exige inicio antes de registrar visitas o cerrar, distingue eventos locales de confirmados y procesa la cola en orden. Un inicio rechazado bloquea las operaciones posteriores para revisión. El cierre no resuelve automáticamente paradas pendientes.
- El cierre de Operaciones selecciona pedidos compatibles de la fecha elegida y fechas anteriores en un lote de hasta 100, revalida versiones y conserva cantidades entregadas e intentos históricos.
- Planificar rutas actualiza cálculos y propuestas mediante Turbo Stream y sondeo mientras hay trabajos pendientes. Solo sustituye la lista; conserva mapa, viewport, filtros y selección de transferencias. El estado usa ETag que incluye entradas, configuración de empresa y versión OSRM.
- La demo añade un pendiente de ayer y prepara geometrías reales de OSRM para dos hojas publicadas mediante una tarea idempotente. El escenario y las tareas no se ejecutan en producción.
- La imagen Docker y los servicios web, worker y CSS usan Ruby 3.4.13. Las trazas de Playwright quedan fuera de Git y de la imagen.

No se añadieron migraciones en esta iteración. `db:migrate` terminó correctamente sobre la base de desarrollo existente.

## Validación ejecutada

| Comprobación | Resultado |
| --- | --- |
| Rails completo, imagen previa | 596 pruebas, 4386 aserciones, 0 fallos, 0 errores, 7 omisiones de benchmarks optativos |
| Rails focalizado, imagen anterior Ruby 3.4.13 | 35 pruebas, 289 aserciones, 0 fallos, 0 errores |
| Playwright Chromium completo, antes del cambio de imagen | 28 aprobadas, 6 omitidas por escenarios opcionales no activados, 0 fallidas |
| JavaScript | 42 aprobadas, 0 fallidas |
| Rendimiento de Operaciones | 4 casos aprobados: 3/60, 5/100, 10/300 y 15/500 repartidores/paradas; 0,058–0,349 s, 18–19 consultas SQL. Tabla completa en [Centro de Operaciones](centro_operaciones.md). |
| RuboCop, Zeitwerk, Brakeman | 388 archivos sin infracciones; carga correcta; 0 advertencias de seguridad con Brakeman 8.1.1 |
| Dependencias y backups | bundler-audit, npm audit e importmap audit sin vulnerabilidades; ShellCheck sin avisos; 10 pruebas Python de backups aprobadas. Importmap omite Leaflet local sin versión declarada. |
| Base, OSRM y Solid Queue | `db:migrate` sobre base existente; `bin/test-osrm` OK (745 puntos en ruta de prueba); un trabajo nuevo terminó en Solid Queue tras el reinicio. |
| Demo | `demo:pilot` repetido sin modificar datos existentes: 36 clientes, 3 repartidores, 57 pedidos, 3 hojas. `demo:pilot:prepare_routes` devolvió 0 al repetirse; dos recorridos publicados vigentes tienen 118 y 95 puntos OSRM. |

En aquella iteración, la CI remota no se activó y `bin/ci` no se ejecutó como una sola orden local; se ejecutaron sus comprobaciones relevantes por separado. El Rails completo y Playwright completo corrieron con Ruby 3.4.12; la pasada focalizada, el arranque, las capturas, Brakeman y Solid Queue se verificaron después con Ruby 3.4.13. Posteriormente se fijó Ruby 3.4.13 con una versión de `ruby/setup-ruby` que ya ofrece ese binario en CI.

## Preparar y repetir la demo

```sh
docker compose --profile routing up -d osrm
bin/test-osrm
docker compose exec -T web bin/rails demo:pilot
docker compose exec -T web bin/rails demo:pilot:prepare_routes
```

El escenario se repite sin borrar la empresa. Para volver al estado inicial exacto después de operar, usar una base de **desarrollo aislada y nueva**; no hay una tarea de borrado que pueda afectar una empresa compartida. El [guion de dos minutos](demo_piloto.md#guion-de-dos-minutos) utiliza pedidos sin asignar de hoy para que la hoja publicada aparezca en la PWA del chofer el mismo día.

## Límites antes del piloto

La cobertura OSRM local comprobada es AMBA y su perfil vial es automóvil: no modela tráfico en vivo ni restricciones para camiones. Los puntos de demo son sintéticos y no equivalen a domicilios verificados. La PWA no exige GPS; posiciones voluntarias caducadas o no compartidas no representan seguimiento actual. Las teselas públicas OSM no tienen SLA ni capacidad comercial ilimitada: configurar `OSM_TILES_URL` con teselas OSM propias cuando corresponda y comprobar `Referer`, atribución y caché HTTP normal según la [política de OSM](https://operations.osmfoundation.org/policies/tiles/). No se probaron dispositivos físicos Android/iPhone ni conectividad móvil real; queda la [lista de comprobación](pruebas_dispositivos_piloto.md).

## Archivos modificados

**Runtime y seguridad:** `.dockerignore`, `.gitignore`, `.ruby-version`, `Dockerfile`, `Gemfile.lock`, `.github/workflows/ci.yml`.

**PWA:** `app/javascript/controllers/repartidor_controller.js`, `app/javascript/controllers/visit_timing_controller.js`, `app/javascript/offline/store.js`, `app/views/repartidor/index.html.erb`, `app/views/repartidor/_next_visit.html.erb`, `app/views/repartidor/_visit_dialog.html.erb`.

**Planificación y cálculo:** `app/controllers/daily_planning_controller.rb`, `app/javascript/controllers/daily_planning_controller.js`, `app/services/manual_route_calculator.rb`, `app/services/route_optimization/problem.rb`, `app/views/daily_planning/show.html.erb`, `app/views/daily_planning/_runs_list.html.erb`, `config/routes.rb`.

**Operaciones y cierre:** `app/services/operations_closure_rescheduler.rb`, `app/services/operations_snapshot.rb`, `app/views/operations/_board.html.erb`, `app/views/operations/_closure_order.html.erb`.

**Demo:** `app/services/demo_pilot_seeds.rb`, `app/services/demo_pilot_routes.rb`, `lib/tasks/demo.rake`.

**Documentación:** `docs/centro_operaciones.md`, `docs/ci.md`, `docs/demo_piloto.md`, `docs/produccion_kamal.md`, `docs/pruebas_dispositivos_piloto.md`, `docs/pwa_offline.md`, este documento.

**Pruebas:** `test/browser/daily_planning.spec.js`, `test/browser/delivery_proof.spec.js`, `test/browser/driver_route_map.spec.js`, `test/browser/fixtures.rb`, `test/browser/offline.spec.js`, `test/browser/onboarding_completo.spec.js`, `test/browser/operations.spec.js`, `test/controllers/daily_planning_controller_test.rb`, `test/controllers/operations_controller_test.rb`, `test/javascript/offline_test.mjs`, `test/performance/operations_benchmark_test.rb`, `test/services/demo_pilot_seeds_test.rb`, `test/services/operations_closure_rescheduler_test.rb`.
