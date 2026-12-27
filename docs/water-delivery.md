# Reparto de agua: configuración y operación

La [visión de producto](product-vision.md) es la referencia principal. Super Admin elige `water_delivery`, formatos habilitados de 20 y/o 12 L, precios, depósito y administrador. Las empresas reales nacen vacías. El escenario opcional West Water tiene **90 clientes, tres vehículos y tres repartidores**; ver [demo](demo_comercial.md). No hay conversión automática desde reparto general.

## Clientes y apertura

Al dar de alta un cliente nuevo o incorporar uno ya existente en la distribuidora, registrar consumo habitual estimado y recurrencia. Para una cartera existente, relevar envases por formato y deuda inicial o saldo a favor cuando se conocen; también pueden quedar desconocidos. Un saldo cero confirmado no equivale a un saldo no confirmado: confirmar posteriormente la apertura con la información real. Lo mismo aplica a envases desconocidos frente a cero confirmado. Importar CSV/XLSX permite revisar antes de confirmar; no presupongas que los datos ausentes son cero confirmado.

## Jornada

- En Clientes se organiza la frecuencia; en Repartos / Mapa se preparan y asignan visitas y repartidor, y se publica la ruta. El vehículo y la revisión del pin son opcionales. El domicilio escrito permite operar sin coordenadas; cuando existen coordenadas válidas se usan para el pin y la navegación. El consumo habitual es una estimación; una cantidad confirmada representa un pedido confirmado.
- La PWA registra las cantidades entregadas y los envases devueltos. En las visitas dinámicas habilitadas también admite productos adicionales con precios y configuración congelados; la activación comercial permanece deshabilitada. Una visita sin compra puede registrar retiro o pago de deuda sin generar venta ni reintento automático.
- Una entrega parcial requiere cantidades pendientes expresamente confirmadas y fecha de reprogramación. También se pueden registrar no entrega y reprogramación. Las visitas y cobros anteriores conservan su historia.
- Se admite efectivo, transferencia o ambos. El efectivo se acredita; la transferencia queda pendiente hasta revisión administrativa. Una transferencia pendiente no reduce la deuda confirmada. Ante posible duplicación de un cobro, se pide confirmación y motivo.
- Clientes / Cobranzas prioriza clientes con deuda; permite búsqueda, filtros y orden, registro de pagos y exportaciones de clientes, movimientos y visitas. Cada cliente tiene una cuenta corriente simplificada con movimientos y apertura; pagos de oficina no integran la caja del repartidor. Con la apertura confirmada, administración puede registrar un ajuste con importe, dirección y motivo; la clave de solicitud evita repetirlo.
- Repartos / Tabla concentra seguimiento, resultados y rendición diaria; la rendición distingue efectivo y transferencias. Incidencias permite gestionar reintentos. La corrección administrativa exige motivo y conserva historial; revisar primero cadenas con reintentos vinculados.
- Ante dos cierres con distintos identificadores, administración revisa el conflicto y puede conciliarlo como duplicado sólo si existe un cierre confirmado, dejando motivo. Ver [sincronización](../.agents/skills/driver-pwa/SKILL.md).
- En Repartos, «Operaciones para revisar» reúne rechazos con o sin ruta y permite buscar fechas anteriores. Administración corrige campos concretos y reintenta, vincula sólo operaciones o clientes compatibles, o descarta con motivo. Los comprobantes de una cobranza rechazada se conservan bajo el UUID original y se adjuntan al pago válido si llega una resolución compatible, tanto antes como después de la revisión. Un alta vinculada o corregida libera pedidos, ventas y recurrencias dependientes; si se descarta, el teléfono archiva esas operaciones con su motivo.
- La recepción del comprobante y la conciliación bloquean la misma operación original. Si cambia la ruta, el archivo sigue visible para vinculación explícita con motivo al pago válido. Un pago confirmado o con otro comprobante conserva sus datos; una revisión puede dejar el archivo como referencia adicional. Archivar exige motivo y conserva el archivo original. Un conflicto de versión de visita pendiente permite comparar y confirmar los datos actuales antes de reintentar; un nuevo cambio impide aplicar esa revisión. Los cierres confirmados usan el mecanismo existente de corrección.

Los pagos conservan fecha de operación, sincronización o carga y revisión. Las exportaciones de movimientos filtran por fecha efectiva y distinguen la fecha del asiento. Un ajuste de cuenta con motivo no es un movimiento de caja ni modifica un pago confirmado.

## Envases por tipo

En la ficha del cliente se muestran los tipos configurados, su saldo o la indicación de apertura desconocida; el historial se puede filtrar por tipo. Administración puede registrar la apertura o ajustar el saldo con motivo, sin generar deuda. El saldo representa envases en poder del cliente: entrega menos devolución explícita; no se permiten saldos negativos. Los bidones de 20 y 12 L conservan la compatibilidad con la PWA y el importador actuales. Los tipos adicionales y factores de conversión se utilizan en cierres dinámicos habilitados. Los detalles de migración, fuentes de verdad y auditoría están en [catálogo de productos](product-catalog.md#envases-retornables-dinámicos).

## Reportes de productos y exportación

El historial agrupa las cantidades efectivamente entregadas de líneas operativas por producto, nombre y unidad congelados en la visita; no utiliza el precio vigente del catálogo. El período del historial corresponde a la fecha programada de las rutas incluidas. Las líneas sin precio se indican como incompletas. Los ajustes de cuenta sin asignación a una línea no se distribuyen entre productos.

La exportación «productos» cubre un máximo de 93 días según la fecha programada de visita y contiene una fila por producto entregado, con precio y subtotal congelados. El archivo de visitas y cobros sigue disponible por separado, por lo que sus totales no se repiten por cada producto. Los textos potencialmente interpretables como fórmulas de planilla se neutralizan. La exportación del historial incluye todas las rutas del período seleccionado, independientemente del filtro de repartidor.

## Correcciones administrativas dinámicas

Desde la revisión de la visita, administración puede modificar cantidades entregadas y devoluciones de envases, revisar una vista previa y confirmar con un motivo. La pantalla conserva el cierre original, las evidencias y el historial de correcciones; los cobros no se modifican. Los importes y envases de la vista previa se validan nuevamente al confirmar.

La revisión también permite corregir una entrega parcial dinámica con un único reintento pendiente, sin ruta o en ruta borrador, sin cierres, ventas, cobros, movimientos de envases ni reintentos posteriores. Se corrigen cantidades entregadas y pendientes, manteniendo el resultado parcial y al menos una cantidad pendiente; se actualiza la misma visita futura con su fecha, precios y envases históricos y se registra el cambio en la incidencia. El cierre original debe ser verificable y ambas visitas deben conservar su versión. Reintentos publicados o realizados, reprogramaciones y cadenas incompatibles siguen bloqueados.

El servicio recibe `stop`, `actor`, `correction_id` UUID, `expected_version`, `reason`, `status`, `quantities` (producto → cantidad) y `returns` (tipo de envase → cantidad). Se deben incluir todos los productos del cierre y las devoluciones previamente registradas. En parciales también recibe `pending_quantities` y `expected_retry_version`. Una repetición idéntica de la solicitud devuelve la misma corrección; reutilizar la clave con otros datos se rechaza.

## Reportes y exportaciones

Reportes presenta visitas atendidas, ventas efectivas por producto, cobros confirmados en ruta y transferencias pendientes según fecha y repartidor. Las correcciones actualizan las cantidades efectivas; los ajustes de cuenta no se suman otra vez a la venta. Una venta con precios históricos faltantes se indica como incompleta. Para exportar desde el reporte se debe filtrar un período explícito de hasta 93 días; el CSV conserva el alcance histórico y el repartidor seleccionado.

El CSV de visitas mantiene una fila por visita y las columnas históricas, con resúmenes de productos previstos, entregados y pendientes. El CSV de productos contiene el detalle por línea. El CSV de envases informa cada cliente y tipo con su saldo conocido o estado desconocido, sin reconstruir entregas y devoluciones a partir de movimientos netos.

## Recorridos habituales y planificación

Al materializar una recurrencia de agua se congelan en la visita su repartidor habitual efectivo (específico del día o, si falta, el general del cliente), el orden habitual y la franja horaria. Los cambios posteriores de la recurrencia se aplican a visitas aún no materializadas. Las visitas históricas sin esta información conservan el dato desconocido; las visitas puntuales usan el repartidor general del cliente cuando está disponible.

El repartidor efectivo del día puede ser un reemplazo configurado por una ausencia o el resultado de una reasignación administrativa. Esa asignación puntual no cambia los hábitos del cliente. El orden habitual determina la secuencia inicial: primero los órdenes informados, luego las visitas sin orden, de forma determinista. El orden operativo puede editarse u optimizarse explícitamente sin cambiar el orden habitual. Las visitas sin coordenadas conservan su posición al optimizar; sus tiempos y distancias son aproximados. La publicación admite domicilios sin coordenadas, conservando el texto original y sin inventar un pin. La asignación de vehículo es opcional, aunque si se elige se valida su disponibilidad y pertenencia a la empresa. Las incorporaciones a un borrador existente se agregan al final, preservando su orden y horarios anteriores.

La planificación automática no añade visitas a rutas publicadas, en curso o finalizadas, ni crea otra ruta para el mismo repartidor cuando ya existe una ruta activa incompatible. Sin repartidor disponible, sin cobertura o ante una ruta protegida, la visita permanece sin asignar para su revisión administrativa. Las reprogramaciones y reintentos puntuales conservan sus productos y precios; no se asignan por cercanía a un repartidor arbitrario.

## Importación de distribuidoras

Super Admin puede cargar y revisar la plantilla XLSX V2 por empresa, corregir errores en el archivo original y confirmar una revisión vigente. La confirmación registra clientes, catálogo, aperturas y recurrencias sin geocodificar, materializar visitas ni publicar rutas. El administrador de agua puede consultar sus importaciones anteriores; las nuevas cargas masivas de clientes se realizan desde Super Admin. Ver [procedimiento y límites](super-admin-importaciones.md).
