# Centro de operaciones

`/admin/operaciones` muestra el centro de trabajo de la distribuidora. `/admin` conserva el acceso anterior a Clientes para no cambiar el destino del inicio de sesión ni los flujos existentes. La pantalla conserva los accesos a Clientes, Pedidos, Repartidores, Incidencias, Tareas, Reportes y Programaciones. El HTML de `docs/mockups/` se usa solo como referencia de navegación; no aporta coordenadas, rutas ni cálculos.

## Flujo existente que se extendió

- `OperationsSnapshot` ya reunía hojas, pedidos, visitas, GPS consentido, alertas de ventana y auditorías por pedido. `OperationsEtaJob` calculaba solo tres próximas visitas con OSRM cuando había GPS reciente y buena precisión. Los cambios se comunicaban por Turbo Streams y una consulta de respaldo cada 15 segundos.
- `OperationsDispatch` mueve un pedido pendiente bajo bloqueo de empresa y revisión del pedido; conserva visitas y mercadería ejecutadas, registra `DeliveryDispatchChange` e invalida cálculos. Los conflictos offline se conservan para revisión en Sincronizaciones.
- `DeliveryRunPlanner`, `RouteOptimizationProposal` y `RoutePublication` mantienen la planificación, cálculo y publicación de una hoja. VROOM sigue siendo opcional y solo se usa en multivehículo. La PWA muestra únicamente hojas publicadas y recibe una asignación nueva al sincronizar.

## Mapa y datos

`OperationsMapData` sirve JSON por `/admin/operaciones/mapa?date=AAAA-MM-DD`, siempre acotado a `Current.company` y protegido por `ManagementController`. Incluye IDs, estados, timestamps, órdenes, paradas verificadas, geometría y últimas posiciones consentidas. Los nombres se insertan en el DOM con `textContent`; no se interpolan como HTML en tooltips. El mapa de Operaciones y el planificador comparten `app/javascript/route_map.js` para crear una única instancia Leaflet por vista, teselas, validación de GeoJSON y marcadores seguros. La actualización de Operaciones modifica capas y preserva el viewport; no crea un mapa nuevo cada 15 segundos.

La geometría visible procede de una propuesta OSRM aplicada y se omite cuando la hoja cambió después de aplicarla. Marcadores sin geometría se presentan como puntos, nunca unidos por segmentos rectos. Las direcciones no verificadas permanecen en listas. El depósito solo aparece cuando tiene ambas coordenadas configuradas. Una ubicación GPS caducada muestra hora y precisión, y desaparece al revocar consentimiento. GPS no confirma una visita.

La barra de filtros acota tarjetas y marcadores por repartidor, estado, localidad y riesgo. «Ver pendientes» y «Revisar cierre» abren la lista correspondiente también en móvil. El filtro de localidad usa la ciudad registrada en cada parada; una hoja puede aparecer en varias localidades.

La ETA con GPS intenta calcular la cola completa de hasta 100 paradas por un trabajo de Solid Queue, con firma de entradas y límite de frecuencia de 30 segundos. Si una parada no tiene geocodificación vigente, el cálculo termina allí y no presenta fin de ruta. Sin GPS reciente, una propuesta OSRM aplicada y todavía vigente puede mostrar horarios **planificados** para la ruta y las paradas; no se presentan como ETA actual. La clasificación de riesgo usa ventanas vencidas, ETA de OSRM y, cuando se configuró, `routing_workday_minutes`. El detalle de ruta explica el límite, el horario calculado cuando existe, la cantidad de paradas pendientes y la fuente de datos. Sin datos suficientes se indica explícitamente. No se usan tráfico en vivo ni restricciones para vehículos pesados; OSRM está preparado con perfil automóvil y cobertura geográfica AMBA, según [OSRM](osrm.md).

El cambio de repartidor usa `OperationsDriverAssignment`, versión de asignación, bloqueo y `DeliveryRunDriverChange` inmutable. La transferencia por pedido sigue usando `OperationsDispatch`. Ninguna acción afirma que un equipo sin conexión haya recibido los cambios. El cierre muestra paradas y pedidos por separado; pendiente significa sin confirmación sincronizada, no prueba de que el cliente no haya sido visitado.

## Teselas OpenStreetMap

`OSM_TILES_URL` es independiente de `OSRM_URL` y del código Leaflet. En desarrollo, `https://tile.openstreetmap.org/{z}/{x}/{y}.png` usa el servidor público OSM. Para un despliegue comercial sostenido, desplegar un servidor de teselas propio a partir de datos OSM y configurar, por ejemplo, `OSM_TILES_URL=https://tiles.reparto360.example/{z}/{x}/{y}.png` antes de iniciar web/worker. Probar disponibilidad, escalado y licencia del estilo/teselas antes del piloto; el servidor público OSM no ofrece SLA ni capacidad ilimitada. Leaflet conserva atribución visible «© OpenStreetMap contributors» y la caché HTTP normal del navegador. No hay precarga, descarga masiva, tiles offline ni proxy que suprima el Referer. La URL debe ser HTTPS y la política de referrer del despliegue debe permitir el origen en las solicitudes de teselas. Ver [Tile Usage Policy](https://operations.osmfoundation.org/policies/tiles/).

La PWA ya no abre Google Maps desde sus acciones de visita: «Ver en OSM» abre únicamente un punto verificado en OpenStreetMap. Para visitas sin punto verificado muestra la dirección. Este enlace es una vista del punto y **no** ofrece navegación giro a giro. La PWA offline conserva pedidos/visitas; las teselas públicas no se almacenan para uso offline.

## Validación pendiente antes del piloto

Chromium comprueba interfaz responsive y flujo básico. Siguen siendo necesarias pruebas físicas en Android y iPhone, validación de carga con flotas reales, operación de teselas autohospedadas y verificación de cobertura OSRM con direcciones de cada distribuidora. Una última posición GPS se comparte solo con consentimiento y mientras la PWA visible puede enviarla; el bloqueo del teléfono puede interrumpirla.

## Archivos del rediseño

- Operaciones: `app/controllers/operations_controller.rb`, `app/services/operations_snapshot.rb`, `app/services/operations_eta.rb`, `app/services/operations_map_data.rb`, `app/javascript/controllers/operations_controller.js`, `app/views/operations/{show,_board,_stats}.html.erb`.
- Planificación, cálculo y publicación: `app/controllers/{delivery_runs,route_optimization_proposals,route_publications}_controller.rb`, `app/models/{company,delivery_run,route_optimization_proposal,route_publication}.rb`, `app/services/route_optimization/{problem,readiness}.rb`, `app/services/route_geometry_fingerprint.rb`, `app/javascript/controllers/{route_workspace,route_preview}_controller.js`, `app/views/delivery_runs/{new,show,_planner,_planner_orders,_publication,multi}.html.erb`, `app/views/route_optimization_proposals/show.html.erb`.
- Mapa compartido y PWA: `app/javascript/route_map.js`, `app/helpers/repartidor_helper.rb`, `app/javascript/controllers/repartidor_controller.js`, `app/views/repartidor/{_next_visit,_visit_dialog}.html.erb`.
- Reasignación y configuración: `app/services/operations_driver_assignment.rb`, `app/models/delivery_run_driver_change.rb`, `config/{routes,importmap}.rb`, `db/schema.rb`, `db/migrate/20261210010000_add_routing_workday_minutes_to_companies.rb`, `db/migrate/20261210011000_add_planning_departure_to_delivery_runs.rb`, `db/migrate/20261210012000_create_delivery_run_driver_changes.rb`.
- Estilos y documentación: `app/assets/stylesheets/application.css`, `README.md`, `docs/{centro_operaciones,planificador}.md`.
- Pruebas del rediseño: `test/browser/{operations,operations_map,route_workspace,single_route_optimization}.spec.js`, `test/browser/{fixtures,route_workspace_fixtures}.rb`, `test/controllers/{operations,route_workspace,route_publications}_controller_test.rb`, `test/services/{operations_snapshot,operations_eta,operations_map_data,operations_driver_assignment}_test.rb`, `test/services/route_optimization/{proposals,publication}_test.rb`.
