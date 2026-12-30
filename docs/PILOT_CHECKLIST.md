# Piloto controlado de agua y soda

Este procedimiento no autoriza un despliegue. Registrar fecha, SHA aprobado, distribuidora, administrador responsable, chofer, teléfono/navegador y contacto de soporte. Empezar con una ruta, un chofer, entre 10 y 20 clientes y una jornada; ampliar sólo después de dos jornadas conciliadas. Mantener la planilla habitual como respaldo durante el piloto.

## Condiciones de entrada

- [ ] CI del SHA elegido aprobado, incluyendo Rails, sistema, JavaScript, IndexedDB, RuboCop y Brakeman. Conservar enlace y resultados locales de [validación](PILOT_VALIDATION.md).
- [ ] Completar la [inspección de infraestructura y decisión instalación/actualización](DEPLOYMENT.md#12-habilitación-operativa-del-primer-piloto). Responsable técnico autoriza por separado la instalación o actualización. La observación histórica de [primer_piloto_operativo.md](primer_piloto_operativo.md) no prueba el estado actual; no tratar como nueva una instalación con datos reales en otro servidor o contenedor.
- [ ] Ensayo de restauración aislada aprobado con importes, saldos, horarios y referencias; si ya hay datos reales, repetir con backup real autorizado antes de actualizar.
- [ ] Recuperación de una foto y comprobante desde copia de R2 aprobada; bucket privado y credenciales recuperables fuera del VPS. Dump PostgreSQL y archivos son respaldos distintos.
- [ ] Administrador y soporte disponibles durante toda la primera jornada. Acordar ventana, duración, procedimiento de parada y registro de incidentes. No usar datos ficticios en la empresa real.

## Preparación y salida

| Control | Acción y resultado esperado |
| --- | --- |
| Empresa | Crear empresa de agua vacía, provincia, localidades, depósito, zona horaria y parámetros operativos. Crear administrador y chofer con cuentas distintas; comprobar aislamiento de otra empresa. |
| Productos y precios | Configurar agua de 20/12 L, soda y su envase retornable. Registrar unidad y precio general. No confundir precio actual con precio congelado de visita. |
| Clientes | Cargar sólo clientes autorizados; revisar domicilio, teléfono y frecuencia. Verificar saldo inicial de cuenta y envases contra la distribuidora, con responsable y fecha. Mantener desconocido lo que no pueda comprobarse. |
| Ruta | Verificar que la jornada recurrente se preparó sin ingreso administrativo: repartidor habitual, visitas y orden disponibles en la PWA. Contar visitas contra la planilla; resolver sólo asignaciones o ubicaciones pendientes. Probar un cambio excepcional de repartidor antes de salir. |
| Carga | Empezar en modo informativo con conteo físico; registrar carga inicial y reposición real con origen. No habilitar modo estricto hasta conciliar un día completo sin diferencias inexplicadas. |
| PWA | Instalar en el teléfono real con HTTPS, iniciar sesión como chofer y descargar la jornada y catálogo. Probar reapertura con modo avión, navegación externa y rechazo de cierre de sesión con pendientes. No borrar almacenamiento. |

## Jornada y casos obligatorios

Registrar cada caso en una planilla con hora, cliente, resultado esperado, resultado real, UUID cuando exista, responsable y evidencia sin secretos. Ejecutar primero los casos de riesgo con datos sintéticos en un entorno aislado; las transacciones reales requieren acuerdo del responsable de la distribuidora.

- [ ] Entrega completa: agua y soda, efectivo, transferencia y comprobante; administración ve visita, cuenta, envases y caja correctos. Transferencia queda pendiente hasta su revisión.
- [ ] Envases: abrir un tipo con cero conocido y otro desconocido; vender un pack con envase compartido, retirar más y menos vacíos que entregados, y retirar sin compra. Confirmar después la cantidad real con motivo. Revisar que una sincronización repetida y dos dispositivos no dupliquen movimientos, y que las operaciones pendientes figuren como provisorias.
- [ ] Conteo tardío: guardar una entrega sin conexión a las 10 h, contar cinco envases físicos a las 14 h y sincronizar a las 18 h. La venta y el cobro se aplican una vez; la cantidad contada sigue en cinco y el movimiento queda para conciliación. Repetir con una entrega online posterior al conteo de la misma jornada, corrección de visita anterior, formulario administrativo desactualizado y exportación CSV. Ejecutar `bin/rails containers:audit COMPANY_ID=...` y revisar todos los hallazgos con responsable. En la operación habitual, hacer el conteo **después de sincronizar todos los dispositivos, al finalizar la jornada**.
- [ ] Entrega parcial y reintento: conservar cobro de la primera visita, registrar cantidades pendientes y próxima fecha; segunda visita cobra sólo lo que corresponda. Sin compra y no entregada no generan ventas ficticias.
- [ ] Sin conexión: descargar, cortar red, cerrar dos visitas, guardar cobro y comprobante, cerrar y reabrir PWA sin borrar datos, reconectar. Cada operación se aplica una vez; el archivo llega aunque tarde más que la venta. Repetir sincronización y comparar cantidades e importes.
- [ ] Venta espontánea: cliente sin visita pendiente, agua/soda y envases, ruta correcta. Si existe visita pendiente, abrirla; no crear una duplicada. Una ruta rendida rechaza operaciones nuevas y exige revisión.
- [ ] Pedido futuro: congelar precios del cliente, guardar offline, sincronizar y planificar desde administración. No alterar recurrencia ni insertarlo automáticamente en una ruta publicada.
- [ ] Alta de cliente: domicilio sin coordenadas admitido, localidad válida, pedido/venta dependiente y recurrencia sólo con permiso. Simular duplicado en ensayo; probar vinculación con cliente existente, alta corregida y descarte. Las dependientes se reanudan o quedan archivadas con motivo.
- [ ] Cobranza independiente: efectivo y transferencia desde búsqueda de clientes; no crear visita ni venta. Rechazar exceso sobre deuda conocida y saldo desconocido. Conservar el comprobante ante rechazo.
- [ ] Comprobante y resolución concurrentes: en ensayo, enviar archivo antes y después de corregir el cobro; reenviar mismo archivo/UUID. Un solo pago, una sola evidencia y un único asiento al confirmar transferencia. Si cambia la ruta, resolver explícitamente el archivo desde Repartos y dejar motivo. Un pago confirmado conserva su comprobante; un archivo tardío se puede referenciar tras revisión. Archivar exige motivo y conserva el archivo original.
- [ ] Envases: apertura conocida de sifones, entrega y devolución, saldo final y movimientos por visita. Verificar por separado clientes con apertura desconocida; no inventar el histórico. Comparar también envases físicos en el vehículo.
- [ ] Repaso: «Volver más tarde» con horario, pasar al final de la ruta y luego cerrar. Conservar historial; no crear venta/cobro durante la postergación. Probar offline y consulta de jornada anterior.
- [ ] Carga: reposición y merma con motivos; comprobar disponibilidad tras cada venta y conteo final. Una devolución física no crea por sí sola un crédito comercial.
- [ ] Conflicto de versión: en ensayo, modificar cliente desde administración mientras el chofer está offline. Revisar datos originales y actuales antes de reintentar; un segundo cambio obliga a revisar de nuevo. Una visita ya cerrada usa la corrección existente y conserva pagos confirmados.
- [ ] Pérdida de sesión: reconectar e ingresar con la misma identidad; no migrar cola entre cuentas. Teléfono perdido o datos borrados requieren recuperación de lo ya sincronizado y conciliación manual de lo que sólo estaba local.

### Secuencia obligatoria en Android real

Hacer primero esta secuencia con empresa sintética aislada, Android y Chrome actualizados, sin depuración de escritorio como sustituto. Registrar modelo, versiones, SHA, fechas, horas y capturas sin datos personales. Usar las expectativas contables de abajo y los casos de la lista anterior, sin duplicar su planilla.

**Preparación del escenario (pendiente de autorización para modificar el VPS):** usar sólo la empresa ficticia de agua ya instalada y sus cuentas de administrador y repartidor; las claves están guardadas fuera del repositorio. Al 29/12/2026 tiene agua de 12 y 20 L, soda, tres tipos de envase, clientes semanales y quincenales, y una ruta publicada con 10 clientes ficticios pendientes. Para la fecha efectiva del ensayo, preparar desde Repartos una ruta nueva con esos 10 clientes y sumar un cliente ficticio nuevo con apertura de envases **desconocida**; conservar en otros clientes las aperturas conocidas. Verificar antes de empezar que hay 11 visitas pendientes, un solo chofer asignado, carga suficiente y precios visibles. No reiniciar ni borrar la demo existente; esta preparación aún no equivale a una jornada aprobada.

1. Abrir la URL HTTPS sin advertencias, instalar la PWA desde Chrome y abrirla desde el ícono. Iniciar sesión como chofer; con red, descargar jornadas A y B asignadas a ese chofer. **Esperado:** clientes, precios y visitas visibles; anotar cantidades e importes iniciales en administración.
2. En A, cerrar una entrega online de agua de 20 L y soda con devolución de sifones, cobro en efectivo y transferencia, y comprobante sintético. **Esperado:** visita, venta, movimientos por tipo y efectivo una sola vez; transferencia a revisar y archivo visible en administración.
3. Activar modo avión **y apagar Wi-Fi**. Cerrar otra entrega con agua de 12 L, devolución de bidones y comprobante; registrar un retiro de envases **sin compra** y un cobro independiente. Anotar pendientes y UUID. **Esperado:** todo queda pendiente localmente, sin venta ficticia por el retiro; importes y envases identificados por cliente.
4. Quitar la PWA de aplicaciones recientes y abrirla desde el ícono sin red. Cambiar a B ya descargada y volver a A. **Esperado:** sesión, jornadas, comprobantes, operaciones y UUID persisten; nada de A aparece en B. Si el cambio está bloqueado, registrar el motivo sin borrar la cola.
5. Antes de reconectar, registrar desde administración un conteo físico del cliente con entrega offline pendiente. **Esperado:** la cantidad contada queda identificada; no se presume que el movimiento guardado en el teléfono esté incluido. En operación habitual, sincronizar primero todos los teléfonos y contar al cierre.
6. Recuperar conexión estable, esperar la sincronización y forzarla/reabrir la PWA dos veces. **Esperado:** cada UUID aplica una sola venta, cobro y movimiento; el archivo llega por separado y mantiene su asociación. La cantidad física no cambia por la operación tardía: figura para conciliación en ficha, listado, Analizar, historial y CSV. Revisar también operaciones sin ruta y jornadas anteriores.
7. Resolver un rechazo de ensayo desde Repartos, sincronizar de nuevo y verificar que no se duplica ningún pago o asiento y que el archivo se conserva. Hacer un nuevo conteo con motivo para conciliar; comprobar movimiento auditado y estados actualizados. **Esperado:** pendientes resueltos o con motivo explícito, sin borrar historial.
8. Completar la rendición: contar efectivo y envases, comparar transferencias y saldos con planilla, revisar operaciones/archivos pendientes y jobs. **Esperado:** caja, movimientos y evidencia coinciden; firman administrador y chofer. Toda pérdida, duplicado o diferencia sin explicar bloquea las operaciones reales.

En administración, comprobar por cada caso de la misma planilla: en **Repartos**, una sola visita/venta por UUID y los estados de entregas, repaso, venta espontánea y rendición; en **Cobranzas**, efectivo y transferencia por separado, importe pendiente hasta confirmar la transferencia y un único asiento luego; en **Clientes → Envases**, delta y cantidad por tipo, apertura desconocida sin saldo inventado, retiro sin compra sin venta y movimiento tardío pendiente hasta el nuevo conteo; en **Repartos → evidencias/comprobantes**, archivo descargable y asociado al cliente, visita o cobro correcto, incluso tras reintento. Comparar importes y cantidades con la planilla **antes** de confirmar la rendición; registrar cualquier diferencia con su UUID y motivo.

### Caso contable de referencia (ensayo aislado)

Apertura: deuda $5.000, 0 bidones de 20 L, 5 sifones. Precios: agua $1.200, soda especial $850. Carga inicial: 10 aguas y 10 sodas. Entregar 1 agua y 2 sodas; retirar 1 sifón; cobrar $1.000 efectivo y $500 transferencia.

Resultado: venta $2.900; deuda confirmada $6.900 y proyectada $6.400 mientras la transferencia está pendiente; al confirmarla, deuda $6.400. Envases: 1 bidón y 6 sifones. Disponibilidad de producto: 9 aguas y 8 sodas. Caja de ruta: $1.000; la transferencia no es efectivo. Repetir el UUID no cambia ningún total. Registrar otros casos en clientes separados para no mezclar expectativas.

## Rendición, recuperación y decisión

- [ ] Sin pendientes ocultos: revisar todas las jornadas en Repartos, operaciones rechazadas, comprobantes pendientes, cola del teléfono y jobs. No interpretar «operación conciliada» como «todos sus archivos recibidos».
- [ ] Contar efectivo y carga/envases finales; comparar ventas, cobros, transferencias pendientes/confirmadas, saldos inicial/final y movimientos con planilla y extracto. Explicar cada diferencia y registrar responsable. No confirmar rendición para esconder un descuadre.
- [ ] Exportar visitas/cobros y revisar una cuenta individual; confirmar que una transferencia genera un solo asiento. Conservar originales, motivos y vínculos de correcciones.
- [ ] Ejecutar respaldo fuera del horario activo; recuperar en base nueva aislada y bucket de prueba. Verificar bytes y checksum de fotos/comprobantes. Nunca restaurar sobre producción durante el ensayo.

**Continuar:** todos los casos críticos aprobados; cero diferencias monetarias o de envases sin justificar; cero pagos/ventas duplicados; 100% de operaciones y archivos localizados; tras 5 minutos de conexión estable no quedan pendientes sin causa identificada; cero OOM y cero jobs fallidos sin diagnóstico; respaldo y restauración aprobados. Dos jornadas completas antes de agregar otro chofer.

**Detener inmediatamente:** pérdida de operaciones o archivos, mezcla de empresas, pago asignado a otro cliente, alteración de un confirmado, duplicación contable, saldo o caja inexplicable, indisponibilidad sostenida mayor a 15 minutos, o falta de respaldo recuperable. Volver a planilla, registrar hora y últimas operaciones, preservar el teléfono sin borrar IndexedDB, avisar al responsable y reconciliar antes de reintentar. La reversión de código no revierte migraciones.

## Clasificación de pendientes

- **Bloqueantes:** CI requerido fallido sin resolver; fallo de integridad o recuperación; pruebas de teléfono/HTTPS/R2 sin realizar; infraestructura productiva no verificada; backup real sin ensayar cuando existe una base previa. Impiden iniciar operaciones reales.
- **Importantes:** rechazos válidos por cambios de precio, versión o ruta que requieren revisión humana; evidencias recibidas tras confirmar un pago; carga informativa con diferencias justificadas. Deben tener responsable y resolución antes de ampliar el piloto.
- **Mejoras posteriores:** ergonomía menor, ampliación de dispositivos probados y mediciones de rendimiento con mayor volumen. No habilitan descartar los controles anteriores ni agregan módulos comerciales.
