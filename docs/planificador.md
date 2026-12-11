# Planificador de una hoja

## Flujo auditado antes del rediseño

La pantalla `delivery_runs/new` usaba `_wizard` y `route_planner_controller.js` para configurar una hoja, seleccionar pedidos, ordenar grupos por `planning_key` y elegir entre guardado manual o confirmación automática. `DeliveryRunsController#create` llamaba a `DeliveryRunPlanner`, que guardaba la hoja, creaba visitas y vinculaba cada `DeliveryOrder` pendiente de la misma fecha y empresa. El orden enviado por `ordered_order_ids[]` determinaba el orden de visitas. La opción `confirm_and_optimize` solicitaba `RoutePublication.request!`; `PrepareRoutePublicationJob` generaba una `RouteOptimizationProposal` con `auto_publish`, y `OptimizeDeliveryRunJob` calculaba con OSRM, aplicaba el orden y pasaba la hoja a `assigned`. Esa acción podía publicar sin una vista previa posterior. La PWA solo incluye hojas `assigned` o en ejecución que no tengan una publicación `pending` o `failed`.

La optimización individual ya estaba en `RouteOptimization::Problem`, `Solver`, `RouteOptimizationProposal` y los servicios OSRM. La optimización de varios repartidores usaba VROOM y su token de propuesta. El editor de hojas existentes, las visitas ejecutadas, las reprogramaciones y las rutas de la PWA son flujos separados que se conservan.

## Flujo actual

- `new` y `plan` muestran entregas disponibles, mapa y visitas en una sola pantalla. `available` recarga por fecha en un Turbo Frame. La selección se agrupa con el `planning_key` existente: cliente, dirección y ventana. La búsqueda y los filtros solo afectan lo visible.
- `Guardar borrador` persiste una hoja `draft` aunque no tenga repartidor. El nombre vacío se genera con zona, repartidor y fecha. La hora de salida elegida se guarda en `planning_departure`.
- Guardar cambios de una hoja asignada la devuelve a borrador y cancela una publicación automática previa. La PWA deja de ofrecer esa hoja hasta una nueva confirmación explícita.
- `Optimizar ruta` guarda el borrador y solicita una propuesta individual OSRM sin `auto_publish`. Si faltan ubicaciones verificadas, cobertura o servicio OSRM, la transacción se revierte y el usuario puede guardar manualmente. Una propuesta lista sigue fuera de la PWA.
- Al volver al planificador, una propuesta OSRM vigente puede mostrar kilómetros, duración, finalización y geometría del **orden actual**. Un cambio en la hoja, la empresa o el mapa invalida esa vista; los datos no se presentan como estimación actual hasta recalcular.
- `Revisar y publicar` guarda el borrador y abre su detalle. La revisión muestra horarios límite, finalización calculada cuando hay una propuesta vigente y uno de tres estados: **Viable estimada**, **Riesgo por ventana/jornada** o **No evaluable**. La jornada máxima es opcional y se configura por empresa; no se inventa para datos históricos.
- `Publicar ruta propuesta` comprueba vigencia, identidad del mapa, huella de entradas y permisos; aplica el orden y asigna la hoja en una transacción. `Publicar con orden manual` permite publicar sin OSRM, con una huella de revisión para rechazar cambios concurrentes. Ambos requieren repartidor activo y pedidos pendientes de la misma fecha y empresa.
- La opción avanzada de varios repartidores conserva el asistente VROOM en una URL separada y solo se ofrece cuando el servicio está disponible. El editor existente conserva su acción explícita `Confirmar y optimizar`, que publica al finalizar el cálculo; su confirmación explica ese efecto.

## Límites de los cálculos

OSRM utiliza perfil automóvil. No se calculan restricciones de camión, tráfico en vivo ni cortes recientes. Un recorrido abierto empieza en el primer cliente y omite el traslado hasta allí. Los horarios y distancias solo se presentan como estimaciones cuando hay un cálculo vial válido; la planificación manual y los clientes sin ubicación siguen disponibles sin kilómetros ficticios. Una jornada máxima sin configurar produce **No evaluable** aunque OSRM haya calculado tiempos. La disponibilidad del repartidor se valida por rol, empresa y estado activo; no existe un calendario de turnos modelado.
