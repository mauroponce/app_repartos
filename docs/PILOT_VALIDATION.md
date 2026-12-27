# Validación para piloto controlado — 26/12/2026

Base revisada: `6a06f3a` (incluye las correcciones posteriores a la auditoría de `8d0b428`), más los cambios locales de esta validación. No se desplegó, no se accedió a producción y no se usó un backup real ni credenciales R2.

## Correcciones

- La recepción de comprobantes y la resolución administrativa bloquean la misma operación original dentro de una transacción; luego bloquean archivo y pago. La decisión y su lectura no quedan separadas por una ventana de concurrencia.
- Reenviar mismo UUID/archivo no crea otra evidencia ni otro pago. Un archivo distinto no reemplaza el comprobante existente. La carga valida empresa, chofer, servicio, tipo y tamaño.
- Los comprobantes de operaciones rechazadas se conservan en la operación original, con el mismo blob. Si hay un pago compatible se enlazan sin tocar importes, estado ni asientos; queda registrada la resolución. Un cambio de ruta exige vinculación explícita con motivo al pago de esa operación y cliente. Los archivos pendientes siguen visibles desde Repartos aunque el cobro ya esté conciliado. Un pago confirmado conserva sus datos: la revisión puede registrar una referencia adicional al archivo sin modificarlo. Archivar exige motivo y conserva los bytes y la auditoría; nunca se borra automáticamente.
- Una visita pendiente con versión desactualizada puede reintentarse desde la revisión existente: se muestran datos actuales y se exige confirmar su comparación. La transacción vuelve a verificar la versión bajo bloqueo; otro cambio obliga a revisar nuevamente. Una visita confirmada enlaza al mecanismo existente de corrección; no se sobrescribe automáticamente.
- El ensayo de restauración comprueba conexión efectiva y migra sólo la base aislada solicitada. Compara datos completos mediante huellas, importes, horarios y referencias, además de conteos. Se agregó escenario sintético reproducible y procedimiento de recuperación/verificación de archivos R2.
- CI incorpora las pruebas JavaScript e IndexedDB. La prueba de navegación espera la llegada al documento del repartidor tras el login. El puente local de ChromeDriver permite subir archivos desde el contenedor sin desactivar esa comprobación.

## Verificaciones y evidencia

Los comandos Rails se ejecutan en el contenedor Ruby 3.4.13/PostgreSQL 16, con `RAILS_ENV=test`, `PARALLEL_WORKERS=1` y nombres exclusivos `rutahoy_test_pilot_*_20261226`. Chrome/ChromeDriver 158 del equipo se conectan a Capybara del contenedor. Las pruebas de sistema se ejecutan por archivo, en procesos separados, para limitar memoria; no se excluyen casos. El servidor HTTP del navegador usa un hilo porque los ejemplos comparten la conexión fijada de fixtures transaccionales. Las carreras de negocio se verifican por separado sin fixtures transaccionales, con varias conexiones PostgreSQL reales. Esto no reemplaza una prueba de carga en el servidor del piloto.

| Verificación | Resultado registrado |
| --- | --- |
| Concurrencia, cobranzas y cierres focalizados | Pasada final: 63 pruebas, 524 aserciones; 0 fallos, errores u omisiones. Incluye conexiones PostgreSQL reales, ambos órdenes de bloqueo, recepción simultánea, reintentos, cambio de ruta, pago confirmado y archivo justificado. |
| Rails completo | Pasada final: **631 pruebas, 5941 aserciones; 0 fallos, errores u omisiones**, 419,59 s. Primera pasada: 630 pruebas, 5928 aserciones, también aprobada; luego se agregó el caso de archivo justificado. |
| Chrome/sistema completo | **105 pruebas, 1259 aserciones en 26 archivos; 0 fallos, errores u omisiones.** Los dos archivos que todavía emitieron mensajes de conexión antes del último ajuste se repitieron después: **31 pruebas, 434 aserciones; 0 fallos, errores, omisiones ni mensajes de error del servidor.** Incluye flujo offline de cobranza/comprobante rechazados, corrección administrativa, sincronización posterior y revisión de versión de visita. |
| JavaScript | `node test/javascript/operational_date_test.mjs`: PASS. Verificación de sintaxis de `app/javascript` ejecutada. |
| IndexedDB real en Chrome | `node test/javascript/run_offline_db_browser_test.mjs`: PASS (aislamiento, operaciones y catálogo). |
| RuboCop | 379 archivos; 0 infracciones. |
| Brakeman | 0 errores y 0 advertencias. |
| Dependencias | `bin/bundler-audit`: sin vulnerabilidades (1626 avisos consultados); `bin/importmap audit`: sin paquetes vulnerables. Los tres bundles de mapas sin versión declarada quedan fuera del análisis de importmap. |
| Restauración sintética | Aprobadas tres restauraciones de 24 tablas: migraciones ya registradas (`tmp/restore-rehearsal.wTMNMK`), migraciones `20261226121200` / `20261226160000` pendientes (`tmp/restore-rehearsal.v9L55f`), y versión antigua simulada con horario ya borrado (`tmp/restore-rehearsal.sEsQzs`). Sin diferencias respecto de cada respaldo. El último caso incluye tres archivos referenciados: visita, pago y operación rechazada. No reconstruye el horario perdido. Rechazo de nombre productivo y base existente verificado. |
| R2 y backup real | No ejecutados: no hay backup real autorizado ni autorización de acceso a R2/producción. Procedimiento en DEPLOYMENT. |

Último [GitHub Actions revisado, CI #117](https://github.com/mauroponce/app_repartos/actions/runs/52029453255): Rails, lint, análisis Ruby y dependencias JavaScript aprobados. Sistema: **103 pruebas, 1202 aserciones, 0 fallos y 1 error**, en `driver_navigation_test.rb:22`: Chrome 159 informó «Node with given id does not belong to the document» durante la aserción posterior al login del caso de medianoche. No se considera CI verde. Ese run corresponde al commit base, no a estos cambios locales; es necesario ejecutar CI del SHA definitivo.

El primer barrido local reprodujo el nodo obsoleto y encontró incompatibilidad de limpieza de almacenamiento de Chrome (`* is not a valid URL`) al probar `reset!`, además de errores de devolución de la conexión de fixtures al cambiar de ejemplo. La configuración final normaliza exclusivamente ese error de nodo como referencia obsoleta, cierra cada navegador, espera solicitudes y comprueba errores del servidor; usa un hilo para los fixtures compartidos. El contador de Capybara termina antes de cerrar el cuerpo Rack: una petición posterior a `/__identify__`, sin ejecutar Rails, asegura que ese cierre terminó antes de liberar los fixtures. No se quitaron pruebas, aserciones ni análisis. Se ejecutaron todos los archivos y se repitieron los dos afectados tras ese último ajuste, también comprobando que no aparecieran errores de servidor en su salida.

Las salidas locales quedan en `/tmp/rutahoy-pilot-rails-final.log`, `/tmp/rutahoy-pilot-system-final.log`, `/tmp/rutahoy-pilot-system-final-results.log`, `/tmp/rutahoy-pilot-browser-barrier.log`, `/tmp/rutahoy-pilot-final-critical.log`, `/tmp/rutahoy-pilot-rubocop.log` y `/tmp/rutahoy-pilot-brakeman.log`. Son evidencia de este entorno, no un resultado de GitHub Actions del cambio final.

## Clasificación y decisión

**Bloqueantes para habilitar datos reales:** CI del SHA definitivo aprobado; recuperación de archivos desde copia R2 comprobada; validación HTTPS/PWA y jornada de ensayo en el teléfono real; infraestructura y responsable operativo confirmados. Para actualizar una instalación con datos: ensayo con backup real autorizado antes de la actualización. No existe evidencia de estos controles externos en este trabajo. Las verificaciones locales solicitadas sí se completaron.

La observación del 21/12 documentó Ubuntu 26.04.1 sin swap y sin servicios instalados; el instalador exige Ubuntu 24.04. Ese impedimento necesita resolución y verificación autorizadas si el servidor sigue en ese estado. No se volvió a conectar ni se reprovisionó el VPS.

**Importantes para operar el piloto:** soporte disponible, planilla paralela, revisión diaria de colas/comprobantes, rendición contra efectivo y transferencias, carga informativa y saldos iniciales verificados. Un dato sólo guardado en un teléfono perdido o borrado no se recupera del backup del servidor; acordar el registro paralelo y detener ante diferencias inexplicadas. Los horarios borrados por una versión antigua de `20261226121200` requieren respaldo anterior.

Una cobranza aplicada y ya confirmada rechaza un comprobante nuevo con 409 y conserva el archivo en la cola local de revisión; no se modifica el pago. Revisar archivos pendientes antes de confirmar transferencias y no borrar datos del teléfono para liberar la sesión. Para operaciones rechazadas ya conciliadas, los archivos tardíos se conservan en el servidor y pueden referenciarse o archivarse con motivo, como se verificó en las pruebas de esta corrección.

**Mejoras posteriores:** ampliar volumen después de dos jornadas conciliadas; ajustar textos o alertas según uso real; medir recursos y duración de sincronización con la conectividad de la distribuidora. Ninguna exige un nuevo módulo ni rediseño.

**Recomendación actual:** no iniciar todavía un piloto con transacciones reales hasta cerrar los bloqueantes. El [checklist](PILOT_CHECKLIST.md) define cómo registrar los controles y los criterios de continuidad/parada. Las pruebas locales y los datos sintéticos no certifican el servidor, el almacenamiento remoto ni los teléfonos de la distribuidora.

Antes de fijar el SHA, hacer una revisión independiente del diff, especialmente bloqueos, conservación de comprobantes y migración. Luego ejecutar CI sobre ese SHA y registrar los controles externos; la validación no autoriza el despliegue.
