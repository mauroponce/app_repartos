# Administrador de RutaHoy

La navegación habitual tiene cinco entradas: **Centro de operaciones**, **Planificar rutas**, **Clientes**, **Productos** y **Flota**. **Configuración** queda en el grupo de cuenta. `/admin` abre Operaciones. Las URL anteriores siguen disponibles para conservar los enlaces existentes y los flujos de edición, importación y auditoría.

## Preparar una jornada

En `/admin/planificar-rutas` se elige una fecha, se filtran las entregas sin hoja y se agregan a un borrador. `DeliveryRunPlanner` agrupa pedidos compatibles por cliente, dirección y ventana; el mapa Leaflet muestra puntos verificados y únicamente recorridos OSRM vigentes. La selección, el orden y la publicación se validan en el servidor. Una hoja puede guardarse sin repartidor ni vehículo; la PWA solo recibe hojas publicadas. La optimización individual usa OSRM y deja una propuesta para revisión humana. VROOM continúa como opción separada para varias hojas.

La tarjeta de cada hoja permite elegir repartidor, vehículo y salida, ordenar visitas, calcular el recorrido actual, optimizar, revisar y publicar. El vehículo es informativo: no hay cálculo de capacidad ni restricciones viales de camión. Si el mismo vehículo aparece en más de una hoja de la fecha, se muestra una advertencia para revisión manual. El **Plan de carga** de cada hoja suma cantidades solicitadas por producto o descripción manual y unidad; no descuenta existencias ni constituye un movimiento de stock. Se puede imprimir o exportar a CSV desde la hoja.

## Operar y cerrar

En `/admin/operaciones`, la tarjeta y el mapa comparten la selección de ruta y parada. El panel contextual expone los cambios de repartidor, vehículo, transferencia o reprogramación que correspondan al estado. Las escrituras usan los servicios existentes de asignación y despacho, revisión de versiones y auditoría. Las novedades proceden de cambios confirmados en el servidor; una posición GPS voluntaria no confirma visitas. La PWA recibe cambios de hojas publicadas en su siguiente sincronización, sin prometer entrega inmediata al dispositivo.

El cierre separa resultados confirmados, pendientes sin resultado y conflictos de sincronización. Una parada sin resultado puede estar pendiente de sincronización; no se marca como fallida por inferencia. La geometría y las ETA se omiten cuando faltan coordenadas válidas, cobertura o cálculo OSRM vigente.

## Datos e importación

Clientes permite buscar por nombre, código, dirección, localidad y contacto. Sus horarios habituales proponen valores en nuevas entregas y visitas, pero se pueden cambiar en cada pedido. Flota agrupa repartidores y vehículos; un vehículo inactivo no se propone para asignaciones nuevas. La importación principal admite un CSV simple de entregas sin repartidor y también el formato avanzado anterior con recurrencias y asignaciones. Ambos pasan por la misma revisión de grupos antes de guardar.

Configuración reúne empresa, depósito y criterios de planificación en una pantalla. El depósito se busca con Photon y se confirma o ajusta en Leaflet; las coordenadas se envían al guardar, sin exigir que el usuario las escriba. La URL anterior de configuración de rutas redirige a esta pantalla.

## Persistencia y límites

Las migraciones nuevas crean `vehicles`, `delivery_run_vehicle_changes`, la asignación y versión de vehículo en `delivery_runs`, y los horarios habituales de `customers`. Otra migración retira las tablas y columnas de oportunidades comerciales, comunicaciones a clientes, costos, stock y valorización. Conserva los eventos de incidencias, tareas operativas y avisos al repartidor. La migración elimina los datos de esos módulos; está pensada para este MVP sin producción y no tiene reversión automática. La versión de vehículo es independiente de la versión de asignación del repartidor para no invalidar comprobantes offline por un cambio meramente informativo. Los cálculos de ruta conservan su huella y se invalidan al cambiar paradas o condiciones que les afectan. La cobertura OSRM configurada es AMBA, con perfil automóvil; GPS es optativo y las teselas OSM requieren conexión. Ver [Centro de operaciones](centro_operaciones.md) y [Planificador](planificador.md).

La pantalla de tareas permanece como soporte de las decisiones de incidencias y de los seguimientos de entregas pendientes que llegan a la PWA. Los enlaces anteriores a `/admin/repartos/new` redirigen a `/admin/planificar-rutas`, conservando la fecha y los pedidos disponibles seleccionados. La edición de una hoja existente sigue en su ruta propia. No se ha validado el producto en teléfonos físicos Android o iPhone.
