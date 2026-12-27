# Primer piloto: despliegue y ensayo operativo

Esta guía complementa [DEPLOYMENT.md](DEPLOYMENT.md) y [demo_comercial.md](demo_comercial.md). No autoriza instalar, desplegar, migrar ni cargar datos en producción. Usar sólo el SHA aprobado y datos ficticios hasta terminar el ensayo.

Para la jornada de agua y soda usar el [checklist actualizado](PILOT_CHECKLIST.md), con criterios de parada, comprobantes concurrentes y conciliación contable. El [informe de validación](PILOT_VALIDATION.md) distingue pruebas locales de verificaciones reales pendientes; los estados históricos de esta guía no certifican el estado actual del servidor.

## Estado observado por SSH (21/12/2026)

- Alias `rutahoy_production` accesible. VPS: Ubuntu **26.04.1 LTS**, x86_64, 1 CPU, 927 MiB de RAM, **sin swap**; disco de 19 GB con 17 GB libres.
- Git 2.53.0, OpenSSH 10.2p1 y systemd 259. Ruby, PostgreSQL, Caddy y rclone no están instalados. No existen `/srv/rutahoy`, la base productiva, las unidades `rutahoy-*` ni respaldos; por lo tanto no hay migraciones aplicadas ni un esquema productivo que comparar. La cantidad de migraciones corresponde a esa observación histórica; antes de instalar, revisar las migraciones del SHA aprobado.
- `app.rutahoy.com` resuelve al VPS, pero el puerto 443 no responde. `/up` todavía no está disponible.
- **Bloqueante:** `scripts/setup_server.sh` exige Ubuntu **24.04**. Elegir una imagen 24.04 para seguir el procedimiento probado, o validar y adaptar por separado el instalador para 26.04. No ejecutar el instalador actual en este VPS.

## Procedimiento SSH propuesto

1. **Antes de cambiar el servidor:** acordar ventana, SHA exacto, responsable y plan de recuperación. Comprobar CI verde para ese SHA, `git status --short` limpio y `git ls-remote origin refs/heads/main`. Confirmar si existe algún dato anterior fuera de este VPS. Conservar dos sesiones SSH abiertas durante la instalación. Para la ruta documentada, provisionar Ubuntu 24.04 LTS x86_64 con al menos 20 GB; la sustitución del sistema actual requiere autorización específica.
2. **Preparar accesos y secretos:** mantener el repositorio SSH (`git@github.com:mauroponce/app_repartos.git`) y la deploy key de sólo lectura. Preparar `RAILS_MASTER_KEY`, LocationIQ, URL PMTiles, bucket privado de evidencias con CORS apropiado y bucket R2 privado distinto para dumps con credenciales limitadas. Guardar secretos fuera de Git. Verificar DNS, puertos 80/443 y huella SSH de GitHub según [DEPLOYMENT.md §1–2](DEPLOYMENT.md).
3. **Instalación inicial, sólo tras autorización:** desde la computadora, copiar `.ruby-version`, `scripts` y `ops` por `scp` al directorio bootstrap indicado en [DEPLOYMENT.md §2](DEPLOYMENT.md). Ejecutar `setup_server.sh` por la sesión SSH. Comprobar Ruby 3.4.13, PostgreSQL 16, Caddy, swap de 2 GB, espacio libre, unidades systemd y lectura de la base vacía. Configurar `/etc/rutahoy/rutahoy.env` con permisos `root:rutahoy 0640`; no imprimir su contenido en terminales compartidas.
4. **Preflight de datos:** verificar explícitamente que `rutahoy_production` no tenga tablas si es una instalación nueva. Si aparecen datos o bases antiguas, detener el proceso y seguir [DEPLOYMENT.md §5](DEPLOYMENT.md). Revisar el estado del backup externo y conservar una copia verificable antes de migrar. Anotar el SHA y los conteos iniciales.
5. **Primer deploy, sólo tras aprobación del SHA:** crear la marca `data_state_verified` únicamente después del preflight. Como usuario `rutahoy`, ejecutar `DEPLOY_COMMIT=<SHA_APROBADO> bash /srv/rutahoy/bootstrap/scripts/deploy.sh`. El script hace backup previo y migraciones; comprobar el SHA de `/srv/rutahoy/current`, servicios, esquema y `/up`. No ejecutar `db:seed`. Crear el superadmin con la contraseña oculta siguiendo [DEPLOYMENT.md §3](DEPLOYMENT.md).
6. **Si falla:** antes de comenzar migraciones, el script intenta volver al código previo. Desde que comienza `db:migrate`, deja web/jobs detenidos; no asumir compatibilidad con el código anterior ni restaurar sobre la base con datos. Conservar el dump y diagnosticar el esquema. Una restauración se ensaya primero en **otra base vacía** según [DEPLOYMENT.md §6](DEPLOYMENT.md). El rollback manual exige verificar compatibilidad del esquema.
7. **Cierre:** ejecutar el checklist siguiente. Registrar SHA, hora, resultados, errores y ubicación del backup externo. Recién entonces habilitar el ensayo ficticio y, luego de aprobarlo, el primer piloto con datos reales.

## Checklist posterior al despliegue

Todos los controles siguientes siguen pendientes hasta registrar evidencia de ejecución en el entorno y dispositivo correspondientes.

Marcar cada punto con hora, operador, resultado y evidencia mínima (captura sin datos personales, ID ficticio o salida resumida). Un HTTP 200 en `/up` no reemplaza las comprobaciones siguientes.

| Control | Prueba y criterio de aceptación |
| --- | --- |
| HTTPS | `curl -I https://app.rutahoy.com/up` da 200 con certificado válido; login y cookies funcionan por HTTPS. |
| PostgreSQL, Solid Queue y Solid Cable | `psql ... SELECT 1` devuelve 1. Encolar `OperationalCheckJob` y ver ejecución en journal y `finished_at`. En dos sesiones, un cierre ficticio actualiza Repartos / Tabla sin recarga; `wss://app.rutahoy.com/cable` conecta. |
| Mapas y optimización | Repartos / Mapa carga teselas PMTiles sin errores; pines visibles y Tabla accesible. Optimizar una ruta ficticia produce orden/estimaciones y permite ajuste manual; revisar ventanas horarias. |
| Importaciones CSV y XLSX | Subir planillas ficticias de clientes y entregas en ambos formatos, revisar filas inválidas/duplicadas, confirmar y comparar conteos; el job finaliza. Mantener los archivos originales de prueba. |
| Evidencias R2 | Subir foto ficticia desde celular, abrirla como admin y comprobar que se recupera el mismo contenido; verificar bucket privado. |
| Resultados | Exportar entregas vigentes y visitas/cobros del día. Verificar un remito manual, dos remitos en una parada sin repetir cobro y una reprogramación con cobros en dos fechas. |
| Aislamiento | En una base aislada de ensayo, con dos empresas ficticias y usuarios separados, cada admin ve sólo sus clientes, rutas, importaciones y CSV; acceso cruzado directo debe rechazarse. No crear una segunda empresa en la base de la demo comercial sólo para esta prueba. |
| PWA intermitente | Con la hoja ya abierta en un celular, cerrar una parada sin señal; la operación queda pendiente. Reconectar, esperar confirmación y verificar un solo cierre/cobro. Probar reintento y cambio de cuenta con cola pendiente. |
| Agua y cobranzas | Probar cliente nuevo y existente, apertura de envases y cuenta conocida/desconocida, venta, retiro, parcial y sin compra. Comparar cuenta individual y Cobranzas; probar efectivo y transferencia combinados, confirmación y caja de ruta. |
| Conciliación y recuperación | Reenviar el mismo UUID y verificar aplicación única; provocar segundo cierre con otro UUID, revisar y conciliar duplicado con motivo cuando corresponda. Verificar sesión, operación y evidencia pendiente o rechazada por separado; documentar rechazos no recuperables. |
| Backup y restauración | Disparar backup, comprobar dump local y objeto en bucket R2 privado separado; verificar copia por descarga. Restaurar ese dump **en una base de ensayo vacía**, comparar conteos y probar lectura de evidencia. Revisar timer, retención y errores en journal. |
| Recursos | Medir RAM, swap, disco y journal tras importar y optimizar; sin OOM, swap sostenido ni acumulación de jobs. |

## Ensayo completo de una jornada ficticia

Usar una computadora con perfiles de navegador separados (admin y chofer) y un celular real con la PWA del chofer instalada. Registrar modelo de celular, navegador, red, hora, IDs de operaciones y capturas sin secretos. La empresa demo de [demo_comercial.md](demo_comercial.md) sólo se prepara **después** de aprobar el despliegue y cuando no haya empresas reales; `demo:prepare` se niega si las hay. No reiniciarla cuando existan clientes reales.

1. **Preparación, 20–30 min:** crear/confirmar la demo, seleccionar 5–8 paradas pendientes de la ruta borrador y anotar conteos iniciales. Preparar un XLSX de clientes ficticios (nuevo, repetido y fila a revisar) y un CSV de entregas ficticias (dos remitos para una visita); cargar el remito manual desde «Parada puntual». Tomar un dump inicial. Iniciar sesión admin en computadora y chofer en celular; cargar la hoja de ruta antes de cortar señal.
2. **Mañana, 20–30 min:** importar ambos archivos, revisar y confirmar sólo filas correctas. En Repartos / Mapa, asignar chofer/vehículo, optimizar, mover una parada a mano y publicar. Verificar mapa, tiempos y ruta en el celular. Abrir navegación externa para una parada ficticia.
3. **Reparto, 30–45 min:** cerrar una parada entregada con cobro y evidencia ficticia; otra como no entregada con motivo; otra con cobro parcial y reprogramación al día siguiente. Desconectar el celular antes de cerrar una cuarta parada, reconectar y confirmar que el cierre se aplica una vez. En el otro navegador comprobar Repartos / Tabla y estado del job/cola.
4. **Cierre, 20–30 min:** exportar entregas y visitas/cobros de la jornada; conciliar número de visitas, remitos y suma cobrada contra los cierres observados. Confirmar que el remito manual aparece y que una parada con varios remitos tiene un solo movimiento de cobro. Verificar que el cobro parcial figure hoy y el saldo pendiente en la visita de mañana, sin atribución ficticia por remito. Revisar incidencias, jobs fallidos y recursos.
5. **Recuperación, 30–60 min:** ejecutar backup y comprobar copia externa. Descargarla y restaurarla en una base aislada; comparar conteos de empresas, clientes, entregas, visitas y operaciones con el registro previo. Confirmar recuperación de la evidencia ficticia desde R2. No restaurar sobre `rutahoy_production`.

**Salida del ensayo:** aprobar piloto sólo si cada control pasa o tiene una excepción documentada y aceptada. Conservar un registro breve de fecha, SHA, dispositivos, resultados, fallos y decisión. Para datos reales, usar una planilla anonimizada de muestra y acordar responsable del soporte durante la primera jornada.

## Decisiones y tiempo estimado

- **Sistema operativo:** reprovisionar el VPS con Ubuntu 24.04 (recomendado) o encargar validación específica de 26.04; el instalador actual no admite este último.
- **Datos existentes:** confirmar que no hay producción anterior fuera del VPS. Si existe, detener la ruta de instalación vacía y planificar migración de datos.
- **Secretos y R2:** designar quién configura credenciales de APIs, bucket de evidencias y bucket privado de backups, y quién conserva copia externa de claves y dumps.
- **Ensayo y piloto:** acordar ventana de mantenimiento, SHA aprobado, responsable de recuperación, celular/navegador a probar y momento en que se dejará de usar la demo en la base que recibirá clientes reales.

Con Ubuntu 24.04 y secretos listos, reservar **6–10 horas de trabajo** repartidas en uno o dos días: instalación y primer deploy 2–4 h, controles 2–3 h, jornada ficticia 1,5–2,5 h y restauración aislada 0,5–1 h. Reprovisionar el VPS, resolver DNS/credenciales o investigar fallos agrega tiempo; no es una garantía de calendario.
