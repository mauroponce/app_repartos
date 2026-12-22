# Reparto de agua: configuración y operación

El perfil está disponible en el alta de Super Admin. Las empresas reales comienzan vacías; el escenario ficticio se crea sólo mediante una ejecución de `demo:prepare PROFILE=water`, con credenciales demo en variables de entorno. Esa tarea crea la empresa West Water de demostración, sus usuarios, 20 clientes recurrentes y las visitas del día, y conserva las restricciones de seguridad de producción de `lib/tasks/demo.rake`.

## Alta y configuración

Super Admin elige «Reparto de agua», uno o ambos formatos de bidón (20/12 L), precio de cada formato habilitado, depósito y administrador inicial. No se crean clientes de ejemplo. El administrador puede cambiar precios y formatos en Configuración; las visitas ya preparadas conservan su precio. El tipo de empresa no se cambia desde edición.

## Operación diaria

- Crear clientes manualmente o importar CSV/XLSX. La vista previa no cambia clientes, envases ni cuentas hasta confirmar. Indicar consumo habitual, envases iniciales y deuda o saldo a favor inicial cuando se conocen.
- Programar visitas recurrentes o puntuales y asignarlas a una ruta. La cantidad habitual es estimada; marcar confirmada sólo cuando el cliente la pidió. Publicar la ruta después de revisar ubicación y repartidor.
- En la PWA, cerrar con entrega real, sin compra, no entregada o parcial con bidones pendientes expresos. Los vacíos retirados actualizan envases; sólo los llenos entregados generan venta. El cierre y sus pagos se sincronizan con `operation_id` para evitar duplicados.
- Registrar en oficina pagos anticipados o de deuda. El efectivo acredita de inmediato; una transferencia queda pendiente hasta confirmación administrativa. La PWA muestra saldo confirmado, transferencias pendientes y saldo proyectado; si un nuevo cobro puede duplicar una transferencia declarada, pide confirmación y motivo sin acreditarla. Un crédito sobrante queda a favor del cliente.
- Revisar incidencias y programar un reintento con cantidades pendientes; la visita nueva no hereda el cobro anterior. La rendición de ruta considera efectivo recibido por el repartidor y muestra transferencias por separado. Exportar cartera, movimientos y visitas en CSV desde Cuentas corrientes.
- Para corregir bidones entregados o retirados, usar la corrección de visita con motivo. Si existe un reintento vinculado, conciliar la cadena antes de corregir. Un ajuste de cuenta con motivo cambia sólo el saldo monetario; no registra entrada o salida de caja ni modifica un pago confirmado.
- Los pagos muestran fecha de operación, sincronización o carga y revisión administrativa. La exportación de movimientos filtra por fecha efectiva y separa además la fecha del asiento contable. Los registros históricos no se recalculan.

## Conversión de una empresa existente

No hay conversión automática. Antes de diseñar una migración individual: hacer dry-run de remitos/visitas y `DeliveryAttempt`, cobros y rendiciones, envases y operaciones PWA pendientes; definir fecha de corte y tratamiento de cada remito abierto; contrastar saldos monetarios iniciales con la empresa; resguardar una copia de la base y obtener aprobación operativa. La migración debe ser una tarea separada con sus propias pruebas y reversión.

## Verificación antes de habilitar el alta

Usar una base `rutahoy_test_<identificador>` nueva según el README. Probar ambos perfiles, la vista móvil con conexión interrumpida y restaurada, pagos combinados, transferencias, importación con revisión, reintentos y correcciones. Comparar caja de ruta con pagos `source=driver` y verificar que los anticipos de oficina no figuren en esa caja.
