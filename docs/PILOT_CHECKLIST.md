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
| Ruta | Materializar fecha, asignar chofer y vehículo, revisar paradas y cantidades, ordenar, publicar. Contar visitas y productos contra la planilla. Probar cambio de chofer antes de salir. |
| Carga | Empezar en modo informativo con conteo físico; registrar carga inicial y reposición real con origen. No habilitar modo estricto hasta conciliar un día completo sin diferencias inexplicadas. |
| PWA | Instalar en el teléfono real con HTTPS, iniciar sesión como chofer y descargar la jornada y catálogo. Probar reapertura con modo avión, navegación externa y rechazo de cierre de sesión con pendientes. No borrar almacenamiento. |

## Jornada y casos obligatorios

Registrar cada caso en una planilla con hora, cliente, resultado esperado, resultado real, UUID cuando exista, responsable y evidencia sin secretos. Ejecutar primero los casos de riesgo con datos sintéticos en un entorno aislado; las transacciones reales requieren acuerdo del responsable de la distribuidora.

- [ ] Entrega completa: agua y soda, efectivo, transferencia y comprobante; administración ve visita, cuenta, envases y caja correctos. Transferencia queda pendiente hasta su revisión.
- [ ] Envases: abrir un tipo con cero conocido y otro desconocido; vender un pack con envase compartido, retirar más y menos vacíos que entregados, y retirar sin compra. Confirmar después la cantidad real con motivo. Revisar que una sincronización repetida y dos dispositivos no dupliquen movimientos, y que las operaciones pendientes figuren como provisorias.
- [ ] Conteo tardío: guardar una entrega sin conexión a las 10 h, confirmar cinco envases físicos a las 14 h y sincronizar a las 18 h. La venta y el cobro se aplican una vez; la cantidad confirmada sigue en cinco y el movimiento queda para conciliación. Repetir con corrección de visita anterior, formulario administrativo desactualizado y exportación CSV. Ejecutar `bin/rails containers:audit COMPANY_ID=...` y revisar todos los hallazgos con responsable.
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

1. Abrir la URL HTTPS sin advertencias, instalar la PWA desde Chrome y abrirla desde el ícono. Con red, descargar una jornada A y otra B de ensayo asignadas al mismo chofer; verificar que aparecen clientes y precios. Anotar cantidades/importes iniciales en administración.
2. En A, realizar una entrega conectada. Activar modo avión **y apagar Wi-Fi**; registrar otra entrega, cobro efectivo/transferencia, envases y comprobante sintético. Anotar pendientes y UUID disponibles antes de cerrar.
3. Quitar la PWA de aplicaciones recientes y volver a abrir desde el ícono, todavía sin red. Deben conservarse jornada, resultados, comprobante y pendientes. No cerrar sesión, reinstalar ni borrar almacenamiento.
4. Cambiar a B ya descargada y volver a A. Comprobar que las operaciones de A conservan fecha, ruta y cliente; no aparecen como ventas de B ni desaparecen. Si el cambio queda bloqueado, registrar el motivo y resolver los pendientes por el flujo existente; no forzar el cambio borrando la cola.
5. Recuperar conexión estable, esperar sincronización y volver a sincronizar/reabrir dos veces. Desde administración cotejar UUID, visita, venta, cobro, asiento, envases y archivo: una sola aplicación de cada operación y del comprobante; el número de reintentos puede ser mayor. Revisar también operaciones sin ruta y jornadas anteriores. No dar por recibido un archivo sólo porque la venta esté aplicada.
6. Resolver un rechazo del ensayo desde Repartos y repetir sincronización en el teléfono. Verificar desaparición del pendiente o motivo explícito, evidencia conservada y ningún segundo pago/asiento. Aplicar los casos concurrentes de la lista anterior sin alterar pagos confirmados.
7. Completar la rendición con el procedimiento de abajo, comparar saldos y caja con la planilla, revisar jobs/logs y guardar resultado. Firmar administrador y chofer. Cualquier pérdida, duplicado o diferencia sin explicar impide pasar a operaciones reales.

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
