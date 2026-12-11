# Incidencias y seguimientos operativos

RutaHoy conserva los resultados de visitas, pedidos y cantidades por separado. Una visita completada puede contener un pedido parcial. Los pedidos pendientes sin confirmación pueden estar todavía en la cola offline del repartidor; el Centro de Operaciones no los marca como fallidos por inferencia.

## Decisiones y auditoría

El repartidor informa una incidencia desde su PWA, con descripción y fotografía opcional. La administración la consulta desde Operaciones y registra una decisión: pedir información, reintentar, reprogramar, devolver, asignar seguimiento, resolver o descartar. `WorkflowActions` valida permisos, empresa, versión e idempotencia; `WorkflowEvent` conserva autoría y cambios. Un aviso interno se muestra al destinatario cuando su dispositivo sincroniza.

Las tareas se conservan para instrucciones derivadas de incidencias y para seguimientos de entregas pendientes. Solo las tareas operativas asignadas o relacionadas con su hoja son visibles para el repartidor. Una tarea administrativa no se muestra en la PWA. Completar una tarea no confirma mercadería entregada ni modifica el resultado de una visita.

La reprogramación de una visita ejecutada crea un pedido nuevo con los faltantes conocidos y mantiene el intento original. Una entrega pendiente sin ejecución se mueve mediante `OperationsDispatch`, que registra la asignación. Los conflictos offline requieren resolución humana.

## Cierre

`/admin/operaciones` concentra resultados completos, parciales, fallidos, visitas sin mercadería, pendientes de confirmación y conflictos. La selección en el mapa conserva fecha y zoom. Los pedidos se contabilizan por separado de las paradas y las cantidades de distintas unidades no se suman entre sí.

El MVP no incluye reportes comerciales, oportunidades automáticas, comunicaciones a clientes, costos ni stock. El plan de carga de cada hoja es un resumen de cantidades solicitadas para preparar físicamente el vehículo; no registra existencias.
