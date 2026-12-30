# Primer piloto: despliegue y ensayo operativo

Esta guía complementa [DEPLOYMENT.md](DEPLOYMENT.md) y [demo_comercial.md](demo_comercial.md). El primer despliegue quedó autorizado y ejecutado el 27/12/2026. Usar sólo datos ficticios hasta terminar el ensayo; todavía no hay clientes reales.

Para la jornada de agua y soda usar el [checklist actualizado](PILOT_CHECKLIST.md), con criterios de parada, comprobantes concurrentes y conciliación contable. El [informe de validación](PILOT_VALIDATION.md) distingue pruebas locales de verificaciones reales pendientes; los estados históricos de esta guía no certifican el estado actual del servidor.

## Primer despliegue en Hetzner (27/12/2026)

- **Release:** `d12825f08d8b37f2bdb0a7d6dd7b6a2740376ece` en `/srv/rutahoy/current`, con los cinco jobs de [CI #134](https://github.com/mauroponce/app_repartos/actions/runs/52185431666) aprobados. El responsable había autorizado `f7e90f0` o un commit posterior con CI completo; `d12825f` corrige sólo la lectura de la versión de Ruby en el instalador. Se ejecutó `scripts/deploy.sh` con `DEPLOY_COMMIT` fijo. El script instaló gemas, compiló assets, migró a 63 tablas y cargó únicamente 4037 localidades oficiales. No se ejecutó `db:seed` ni se migraron datos anteriores.
- **Preflight:** Ubuntu 26.04 x86_64, 927 MiB de RAM, 2 GiB de swap, 13 GiB libres, base con **0 tablas públicas**, sin release previa ni bases auxiliares. `rutahoy.env` tenía todas las variables obligatorias, modo `root:rutahoy 0640`, sin token administrativo de Cloudflare. PostgreSQL escuchaba sólo en localhost. UFW permite únicamente 22/80/443; desde fuera 5432 y 3000 no aceptaron conexiones. El responsable confirmó que **no hay Cloud Firewall asignado en Hetzner**. SSH usa clave, sin contraseña. HTTPS y PMTiles respondían correctamente; LocationIQ devolvió 200 con `LOCATIONIQ_RPS=1`. Las credenciales R2 de evidencias y backup pasaron PUT/GET/integridad y las escrituras cruzadas fueron denegadas. Se generó y verificó el dump previo `rutahoy_20261227T230335Z.dump`, local y externo.
- **Servicios:** PostgreSQL, Caddy, Puma, Solid Queue y `rutahoy-backup.timer` están activos; el timer quedó habilitado. `https://app.rutahoy.com/up` responde 200 con TLS válido, Puma escucha sólo en `127.0.0.1:3000`, no hay migraciones pendientes, jobs fallidos ni unidades fallidas. Los errores de arranque transitorios de las 23:15–23:16 UTC cesaron antes de activar la release; desde las 23:17 UTC no se observaron errores de esas unidades.
- **Acceso seguro:** superadmin con el correo acordado por el responsable; ingresar en `https://app.rutahoy.com/ingresar`. Su clave está sólo en `SUPER_ADMIN_PASSWORD` del `.env` local ignorado por Git (modo 600); no se guardó en el VPS fuera del hash de Rails. El login por HTTPS llegó a `/super-admin/empresas` y las cookies son Secure. La empresa **RutaHoy Ensayo Operativo** es ficticia y está aislada, con `admin@ensayo.rutahoy.invalid` y `driver@ensayo.rutahoy.invalid`; sus claves únicas están sólo en `PILOT_ADMIN_PASSWORD` y `PILOT_DRIVER_PASSWORD` del mismo `.env`. Ambos iniciaron sesión en sus respectivas vistas. No hay clientes reales ni cuentas de correo activas para esos usuarios de ensayo.
- **Mapas y PWA:** el alta de la empresa geocodificó su depósito; la clave LocationIQ se verificó también desde el VPS. Chrome autenticado mostró un canvas MapLibre y leyó la cabecera `PMTiles` por HTTPS con Range **206** desde `tiles.rutahoy.com`. El repartidor llegó a `/repartidor/hoy`; manifiesto, service worker e iconos respondieron 200. Chrome registró el service worker y no reportó errores de instalabilidad. El responsable confirmó que instaló la PWA en Chrome de Android y que, al abrirla desde su ícono, llegó a `/repartidor/hoy`. Un WebSocket autenticado a `/cable` obtuvo **101 Switching Protocols**.
- **Evidencias y jobs:** Active Storage subió y descargó sin diferencias una imagen PNG sintética a `rutahoy-evidences`; `ActiveStorage::AnalyzeJob` se encoló en Solid Queue y terminó con `analyzed=true`. El backup manual posterior `rutahoy_20261227T232309Z.dump` terminó correctamente y copió esa evidencia a `rutahoy-backups/evidences/`. Se descargó desde el backup a un archivo aislado y coincidió byte a byte con el origen. El objeto sintético se conserva con el dump de ensayo para mantener consistente esa recuperación. Además, el endpoint de carga directa autenticado del repartidor emitió una URL firmada: R2 aceptó el PUT con CORS del origen HTTPS, y la descarga coincidió con el tamaño y checksum; ese segundo blob sintético se eliminó tras la prueba.
- **Restauración y recursos:** el último dump se descargó desde R2, coincidió con el local y se restauró en PostgreSQL 18 en una base temporal que luego se eliminó. Los conteos coincidieron: 1 empresa, 3 usuarios, 1 blob y 4037 localidades. Tras las pruebas: 386 MiB de RAM disponible, 40 MiB de swap usado, 5,2 GiB de disco usado y 13 GiB libres; muestra de CPU: 98 % inactiva, sin entrada/salida de swap.
- **Incidencias:** los dos primeros intentos de deploy se detuvieron **antes de migrar** por permisos `0640` en `/opt/rutahoy/ruby/VERSION` y en una especificación de Bundler. Se corrigieron los permisos del árbol Ruby en el VPS; `setup_server.sh` ahora los fija al instalarlo. El primer intento de recuperación de evidencia llegó a comparar los bytes, pero falló al invocar la utilidad opcional `file` (ausente); la comprobación con Python pasó. El primer intento de restauración aislada necesitó cambiar el dueño del dump temporal a `rutahoy`; la repetición terminó correctamente. No se aumentaron recursos ni se contrató ningún servicio.

**Pendiente antes de incorporar clientes reales:** completar una jornada ficticia en el teléfono con cierres offline y evidencia asociada a una parada, probar importaciones/ruteo/exportaciones y observar RAM/colas bajo esa carga. Confirmar en el panel de LocationIQ la cuota efectiva del plan gratuito; la clave pública no permite consultarla por API. La credencial administrativa R2 antigua sigue fuera de RutaHoy y no se revocó porque otros proyectos la utilizan.

## Preparación de instalación limpia (27/12/2026; registro histórico)

El responsable confirmó que no hay clientes operando, datos productivos para migrar ni despliegue previo en el VPS definitivo. El 27/12 autorizó la instalación inicial de infraestructura en el VPS actual Ubuntu 26.04, conservando 1 GB de RAM, pero no el despliegue de la aplicación. Corresponde **instalación nueva**, sin restauración de datos históricos ni consolidación de bases antiguas. Si aparece contenido inesperado durante la instalación, detenerse y revisarlo antes de crear marcadores o continuar.

### Estado de infraestructura al 27/12/2026

- VPS `ubuntu-1gb-hel1-1` (`95.216.211.50`): Ubuntu 26.04.1 LTS x86_64, 1 vCPU, 927 MiB de RAM, swap activo de 2 GB y 13 GiB libres de 19 GiB. Se confirmó vacío antes de instalar.
- `setup_server.sh` se adaptó para 24.04 (PostgreSQL 16, `libvips`) y 26.04 (PostgreSQL 18, `libvips42t64`). En contenedores aislados se comprobaron paquetes de ambas versiones y, en 26.04 con límite de 1 GB, Ruby 3.4.13 compiló con OpenSSL 3.5.5 y cargó las gemas `pg` y `ruby-vips`. `bash -n` y `git diff --check` pasaron. La revisión instalada del script es `044a4b3efc02057a59cfd2e9d53de441a3cfe01d` en la rama `infra/ubuntu-26-04`.
- El primer intento de setup se detuvo al recargar Caddy porque el archivo creado con `umask 027` quedó `root:root 0640`. Se corrigió a `root:caddy 0640`, se probó lectura y validación como usuario `caddy` en el contenedor, y el segundo intento terminó correctamente. No quedan unidades fallidas.
- Instalados Ruby 3.4.13, PostgreSQL 18.7, libvips 8.18, Caddy 2.6.2, rclone 1.60.1 y systemd 259. PostgreSQL y Caddy están activos; la base `rutahoy_production` responde por socket y tiene **0 tablas públicas**. PostgreSQL escucha sólo en localhost y usa `shared_buffers=64MB`.
- En contenedores locales aislados, Rails 8.1 creó una base PostgreSQL 18.7, aplicó todas las migraciones y abrió el esquema de 63 tablas. Esta prueba no modificó la base del VPS.
- UFW activo con 22/80/443; SSH por clave comprobado después de deshabilitar contraseña e interacción por teclado. La huella Ed25519 de GitHub coincide con la oficial y `known_hosts` está instalado para `rutahoy`. `app.rutahoy.com` responde por HTTPS con certificado válido y 502 esperado al no haber Puma.
- `/etc/rutahoy/rutahoy.env` es `root:rutahoy 0640`; `RAILS_MASTER_KEY` se transfirió desde `config/master.key` por SSH sin mostrar el valor. Web y jobs están habilitados pero inactivos; el timer de backup quedó deshabilitado e inactivo hasta el primer deploy porque `/srv/rutahoy/current` no existe. No hubo deploy, migraciones, seeds ni clientes ficticios.
- Los cambios de infraestructura se integraron en `main` sin reescribir historial. La deploy key de sólo lectura autentica contra el repositorio. `/srv/rutahoy/bootstrap` se clonó inicialmente en `5e3cc161d48343de09c6d8376f7139cf97cc9571` y se actualizó después por fast-forward desde `main`, sin iniciar la aplicación. El CI #122 del commit inicial aprobó sus cinco jobs. Comprobar el CI del SHA final antes del primer deploy.

### Inspección previa a la instalación por SSH y DNS (histórica)

| Control | Resultado del 27/12 y comparación con los scripts |
| --- | --- |
| Destino | Alias `rutahoy_production`, `root@95.216.211.50:22`; acceso por clave disponible. SSH efectivo: `PermitRootLogin prohibit-password`, claves habilitadas, `PasswordAuthentication yes` global; revisar este último según DEPLOYMENT §2 después de comprobar dos sesiones por clave. |
| SO | Ubuntu **26.04.1 LTS**, amd64. **Bloqueante:** `setup_server.sh` admite sólo Ubuntu **24.04 LTS x86_64**. Recomendada reprovisión con esa imagen, sujeta a autorización; no adaptar el instalador para otro SO en esta preparación. |
| CPU y memoria | 1 vCPU AMD EPYC-Genoa, **927 MiB RAM**, 717 MiB disponibles al observar, **sin swap**. Falta margen para Rails/PostgreSQL/jobs; setup crea swap de 2 GB. |
| Disco | Partición ext4 de **19 GiB**, aproximadamente **16 GiB libres**: supera los 6 GB exigidos antes de instalar y los 1,5 GB antes de deploy; controlar crecimiento y backups. |
| Servicios y datos | Git y servicios básicos de Ubuntu/SSH; UFW instalado. Sin Ruby, PostgreSQL, Caddy, rclone, Docker, aplicaciones ni bases detectadas en paquetes, procesos, unidades y ubicaciones revisadas. `/srv` y `/opt` vacíos; ausentes `/srv/rutahoy`, `/etc/rutahoy`, `/var/lib/postgresql`, `/var/lib/mysql` y `/var/lib/docker`. Sin servicios fallidos ni eventos OOM en la consulta. |
| Red y firewall | Sólo **22/TCP** escucha públicamente, en IPv4/IPv6. Resolución DNS y chrony escuchan localmente. UFW **inactivo**, políticas iptables ACCEPT y sin reglas nft informadas. Firewall de Hetzner **no verificable desde esta inspección SSH**: revisar en consola antes de instalar. |
| DNS/HTTPS | `app.rutahoy.com A = 95.216.211.50`, sin AAAA ni CNAME observados. Autoritativos `dns1/2.registrar-servers.com`; dominio raíz apunta a GitHub Pages y se conserva. 443 no responde y aún no hay Caddy/certificado. No hace falta cambiar DNS si se conserva la IP; si cambia, autorizar el cambio de `app` por separado. |

En esa inspección previa no se ejecutaron setup, APT, cambios de firewall, escrituras de configuración, reinicios, migraciones ni despliegue. La lectura por SSH genera los registros normales de acceso. No se accedió al panel de Hetzner ni a credenciales de servicios externos.

### Capacidad inicial

El responsable eligió conservar 1 vCPU y 1 GB de RAM. El setup añadió 2 GB de swap y mantuvo Puma sin workers adicionales, Solid Queue con un thread y PostgreSQL con `shared_buffers=64MB`. Antes del piloto real, medir memoria, swap, disco y colas durante importación, ruteo y una jornada completa; la instalación sola no demuestra capacidad bajo carga.

### Accesos y configuraciones pendientes antes del deploy (histórico)

| Servicio | Qué preparar |
| --- | --- |
| GitHub | La deploy key se agregó al repositorio con permiso **sólo lectura** y `git ls-remote` respondió desde el VPS como `rutahoy`. La huella SSH oficial de GitHub y `known_hosts` ya se verificaron. `/srv/rutahoy/bootstrap` sigue `main` por fast-forward; comprobar su SHA con `git -C /srv/rutahoy/bootstrap rev-parse HEAD`. No existe `/srv/rutahoy/current`. |
| Rails | `RAILS_MASTER_KEY` ya se transfirió al VPS desde `config/master.key` por SSH; falta verificar credenciales de Rails durante el primer deploy y crear el superadmin después de autorizarlo. No agregar `DATABASE_URL` ni `DB_HOST`: PostgreSQL local usa socket y usuario `rutahoy`. |
| R2/evidencias | `rutahoy-evidences` existe, estaba vacío, tiene `r2.dev` deshabilitado y ningún dominio conectado. Se aplicó [CORS](../ops/r2_evidences_cors.json) con origen exacto `https://app.rutahoy.com`, GET/HEAD/PUT y encabezados de Active Storage. Se creó por API una credencial S3 con política exacta `Bucket Item Write` para evidencias; pasó PUT/GET/integridad/DELETE y el PUT en backups fue denegado. Sus variables se transfirieron al VPS por SSH. Desde el VPS se repitió PUT/GET/integridad/DELETE con un objeto sintético. La clave S3 preexistente de `.env` **también pudo escribir en evidencias**: la API confirmó que es un token administrativo de R2 para toda la cuenta, con permisos adicionales de lectura SQL y escritura Data Catalog. Aparece además en los `.env` locales de cuatro proyectos adicionales; no se revocó por el riesgo para esos proyectos. Se retiró de la configuración local de RutaHoy y nunca se transfirió al VPS. |
| Mapas y LocationIQ | `amba.pmtiles` existe (53 431 353 bytes, `application/vnd.pmtiles`). El 403 inicial fue el error 1010 de Cloudflare para el User-Agent automatizado. El dominio definitivo `tiles.rutahoy.com` está activo con TLS válido: HEAD 200, Range 206, CORS preflight 204 y caché HIT. Chrome, desde una ruta HTTPS temporal de `app.rutahoy.com`, leyó la cabecera PMTiles y `Content-Range`; la ruta se eliminó y Caddy volvió a su configuración original. `PMTILES_URL` local y del VPS apunta al dominio nuevo; allí respondió 206. `r2.dev` se deshabilitó tras las pruebas. La clave `pk.` de LocationIQ respondió HTTP 200 localmente y desde el VPS; se transfirió con `LOCATIONIQ_RPS=1`, bajo `root:rutahoy 0640`. Se usará sólo el plan gratuito. La Balance API exige una clave `sk.` con permiso `balance:read`, por lo que la cuota efectiva de la cuenta no se puede consultar con la clave `pk.` existente. |
| SMTP | **Optativo para instalar/pilotear sin informes por email.** Si se habilita: proveedor, `SMTP_ADDRESS`, `SMTP_PORT`, `SMTP_USERNAME`, `SMTP_PASSWORD`, `REPORT_EMAIL_FROM` y verificación de remitente/entrega. Mantener envíos desactivados hasta comprobarlo. |
| DNS/HTTPS | `rutahoy.com` ya está delegado a Cloudflare Free. Apex devuelve HTTPS 200; `www` redirige con HTTPS válido; `app` conserva DNS only y devuelve 502 con TLS válido, esperado sin Puma. UFW permite SSH y 80/443. El firewall de la consola Hetzner sigue pendiente de revisión manual. |
| Backups | Se creó `rutahoy-backups`, distinto de evidencias y mapas, con `r2.dev` deshabilitado, sin dominios ni CORS. Su credencial S3 limitada al bucket pasó PUT/GET/integridad/DELETE y el PUT en evidencias fue denegado. El backup manual subió el dump a `database/`; la descarga coincidió byte a byte y se restauró en PostgreSQL 18 aislado (0 tablas por ser instalación vacía). Se añadió copia incremental de evidencias a `evidences/` sin borrar respaldos al desaparecer del origen; un archivo sintético pasó copia repetida, conservación y restauración íntegra. Retención de dumps: 7 días local y 30 en R2; evidencias sin borrado automático. El timer sigue deshabilitado hasta el primer deploy y será diario a las 03:30 UTC (00:30–00:50 de Argentina con demora). |

El 27/12 se ejecutó manualmente `scripts/backup.sh` sobre la base vacía del VPS: el dump pasó `pg_restore --list` y se restauró sin errores en una base PostgreSQL 18 local aislada, que se eliminó al terminar. La prueba posterior descargó el dump desde R2 y repitió la restauración aislada con 0 tablas públicas, igual que el origen. El rclone 1.60.1 del VPS registró HTTP 501 en el primer intento de dos backups, aunque el reintento funcionó; se probó `--s3-no-head` en una copia temporal del script y terminó sin 501, manteniendo `rclone check --download`. El nuevo script integrado de dump y evidencias se ejecutó manualmente sin errores sobre la base vacía. La recuperación con datos y adjuntos reales sigue pendiente del primer deploy. El timer quedó deshabilitado e inactivo; el primer deploy lo habilitará después de crear `/srv/rutahoy/current`.

Usar `/etc/rutahoy/rutahoy.env`, `root:rutahoy 0640`, con el formato de `ops/production.env.example`. No pegar claves en chat, comandos con argumentos sensibles ni Git. Para el piloto el backup externo es requisito, aunque el script permita omitir esas variables.

El token temporal `RutaHoy Setup Temporal` fue revocado desde Cloudflare por el responsable; `/user/tokens/verify` devolvió acceso denegado y se retiró `CLOUDFLARE_API_TOKEN` del `.env` local. Wrangler OAuth ya se revocó con `logout` y la conexión MCP amplia se quitó sin autorizarla.

### DNS y mapas (27/12/2026; activos)

Se creó por API la zona `rutahoy.com` en **Cloudflare Free**, ID `920459f05e66b65766b11905ef5876e1`. El responsable delegó el dominio desde Namecheap a `art.ns.cloudflare.com` y `shaz.ns.cloudflare.com`; la zona está **active**. El escaneo de Cloudflare encontró 12 registros; el responsable abrió todos los Host Records de Namecheap y confirmó que sólo hay seis. Se contrastaron con el autoritativo y se cargaron en Cloudflare como **DNS only**:

| Tipo | Nombre | Valor |
| --- | --- | --- |
| A | `@` | `185.199.108.153`, `185.199.109.153`, `185.199.110.153`, `185.199.111.153` (GitHub Pages) |
| A | `app` | `95.216.211.50` (VPS) |
| CNAME | `www` | `rutahoy.github.io` |

La captura de Namecheap mostró DNSSEC **desactivado** y no se observó DS público. Mail Settings tenía Email Forwarding: MX `eforward1/2/3.registrar-servers.com` (prioridad 10), `eforward4.registrar-servers.com` (15), `eforward5.registrar-servers.com` (20) y TXT `v=spf1 include:spf.efwd.registrar-servers.com ~all`. El responsable confirmó que **no existe ninguna dirección `@rutahoy.com` activa**, por lo que no se copiaron esos MX/SPF ni se configuró Email Routing. Al habilitar correo en el futuro, habrá que configurar proveedor, MX y SPF correspondientes antes de usarlo. No se vieron otras redirecciones o registros en Host Records. La configuración original de Namecheap queda disponible para recuperación. La Cache Rule sólo cubre `tiles.rutahoy.com/amba.pmtiles`, con elegibilidad de caché y TTL de borde de 24 horas; las solicitudes repetidas devolvieron `CF-Cache-Status: HIT`.

Los seis registros responden desde ambos nameservers de Cloudflare y la delegación pública ya los anuncia. `rutahoy.com` devolvió HTTPS 200; `www.rutahoy.com` redirige con TLS válido; `app.rutahoy.com` devolvió 502 con TLS válido, esperado antes de desplegar Puma. `tiles.rutahoy.com` quedó conectado sólo a `rutahoy-tiles`: el certificado y la validación de propiedad están activos, `Range: bytes=0-15` devuelve **206**, 16 bytes, `Content-Range: bytes 0-15/53431353`, CORS desde el origen HTTPS de RutaHoy y preflight 204. Chrome confirmó la cabecera `PMTiles` desde ese origen. Se retiró la ruta temporal de prueba del Caddyfile. La URL nueva respondió 206 también desde el VPS; la URL antigua `r2.dev` ahora devuelve 401 tras deshabilitarla. Evidencias y backups continúan privados, sin dominios públicos.

Los tokens técnicos de Cloudflare para crear la zona y leer/escribir sus registros tuvieron vencimiento breve y fueron revocados después de usarlos. El token temporal de administración R2 que el responsable guardó en `.env` expira automáticamente; se quitó su copia local al terminar y nunca se transfirió al VPS. El [procedimiento DNS y de recuperación](DEPLOYMENT.md#dns-de-rutahoycom-para-mapas) conserva los nameservers anteriores de Namecheap.

### Procedimiento previsto antes del primer despliegue (histórico)

1. Mantener la credencial R2 antigua fuera de RutaHoy y coordinar su reemplazo en los otros proyectos antes de revocarla; esos proyectos no se modificaron.
2. LocationIQ queda limitado al plan gratuito y `LOCATIONIQ_RPS=1`; comprobar la cuota efectiva en el panel si se necesita. Ensayar una restauración con datos y adjuntos reales tras el primer deploy.
3. Comprobar el CI del SHA final de `main` y actualizar `/srv/rutahoy/bootstrap` a ese SHA antes del primer deploy.
4. Autorizar **primer deploy por separado**, con SHA, destino y recuperación definidos. Comprobar que la consulta de tablas devuelva `0`; sólo entonces crear la marca y ejecutar [DEPLOYMENT §3](DEPLOYMENT.md#3-primer-deploy):

   ```bash
   sudo -iu rutahoy psql -d rutahoy_production -Atqc "SELECT count(*) FROM pg_tables WHERE schemaname='public'"
   # Continuar únicamente si devuelve 0; ingresar el SHA que tenga CI aprobado.
   read -r -p 'SHA completo aprobado: ' DEPLOY_COMMIT
   sudo -iu rutahoy touch /srv/rutahoy/shared/data_state_verified
   sudo -iu rutahoy env DEPLOY_COMMIT="$DEPLOY_COMMIT" bash /srv/rutahoy/bootstrap/scripts/deploy.sh
   curl --fail --show-error https://app.rutahoy.com/up
   ```

   No ejecutar seeds ni restauraciones históricas. El deploy crea el esquema de una base nueva, carga localidades y verifica salud local. Si falla después de empezar migraciones, conservar dump/logs y servicios detenidos; el primer deploy no tiene una release previa a la cual volver.
5. Crear superadmin por el procedimiento de contraseña oculta de §3 y empresa vacía. Verificar PostgreSQL, Puma, job real, HTTPS, mapa/LocationIQ, foto R2 y backup externo según §7. Ensayar restauración con datos/archivos sintéticos, sin exigir un backup productivo inexistente.
6. Completar jornada Android y criterios del [PILOT_CHECKLIST.md](PILOT_CHECKLIST.md) antes de operar con clientes reales. No confundir instalación exitosa con piloto operativo validado.

## Estado observado por SSH (21/12/2026)

- Alias `rutahoy_production` accesible. VPS: Ubuntu **26.04.1 LTS**, x86_64, 1 CPU, 927 MiB de RAM, **sin swap**; disco de 19 GB con 17 GB libres.
- Git 2.53.0, OpenSSH 10.2p1 y systemd 259. Ruby, PostgreSQL, Caddy y rclone no están instalados. No existen `/srv/rutahoy`, la base productiva, las unidades `rutahoy-*` ni respaldos; por lo tanto no hay migraciones aplicadas ni un esquema productivo que comparar. La cantidad de migraciones corresponde a esa observación histórica; antes de instalar, revisar las migraciones del SHA aprobado.
- `app.rutahoy.com` resuelve al VPS, pero el puerto 443 no responde. `/up` todavía no está disponible.
- **Bloqueante:** `scripts/setup_server.sh` exige Ubuntu **24.04**. Elegir una imagen 24.04 para seguir el procedimiento probado, o validar y adaptar por separado el instalador para 26.04. No ejecutar el instalador actual en este VPS.

## Procedimiento SSH propuesto

Para la instalación limpia confirmada el 27/12, seguir el orden y los comandos de «Preparación de instalación limpia» al comienzo de esta guía. [DEPLOYMENT.md](DEPLOYMENT.md) conserva el detalle canónico de setup, secretos, primer deploy y recuperación; no aplicar la rama de migración histórica a este servidor nuevo.

## Checklist posterior al despliegue

Los controles ya ejecutados constan en «Primer despliegue en Hetzner». La instalación y apertura de la PWA en Android están confirmadas; la jornada completa en el teléfono sigue pendiente.

Marcar cada punto con hora, operador, resultado y evidencia mínima (captura sin datos personales, ID ficticio o salida resumida). Un HTTP 200 en `/up` no reemplaza las comprobaciones siguientes.

| Control | Prueba y criterio de aceptación |
| --- | --- |
| HTTPS | `curl -I https://app.rutahoy.com/up` da 200 con certificado válido; login y cookies funcionan por HTTPS. |
| PostgreSQL, Solid Queue y Solid Cable | `psql ... SELECT 1` devuelve 1. Encolar `OperationalCheckJob` y ver ejecución en journal y `finished_at`. En dos sesiones, un cierre ficticio actualiza Repartos / Tabla sin recarga; `wss://app.rutahoy.com/cable` conecta. |
| Mapas y recorridos | Repartos / Mapa carga teselas PMTiles sin errores; pines visibles y Tabla accesible. Una ruta nueva se ordena automáticamente; un orden habitual y un ajuste manual se conservan. Revisar ventanas horarias y estimaciones. |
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

1. **Preparación, 20–30 min:** crear/confirmar la demo, seleccionar 5–8 paradas pendientes y anotar conteos iniciales. Preparar un XLSX de clientes ficticios (nuevo, repetido y fila a revisar) y un CSV de entregas ficticias (dos remitos para una visita); cargar el remito manual desde «Parada puntual». Tomar un dump inicial. Iniciar sesión admin en computadora y repartidor en celular; cargar la hoja de ruta antes de cortar señal.
2. **Mañana, 20–30 min:** comprobar primero que el repartidor encuentra la jornada sin ingreso administrativo. Importar ambos archivos, revisar y confirmar sólo filas correctas. En Repartos / Mapa, verificar la incorporación automática, mover una parada a mano y comprobar que conserva el orden; intervenir sólo ante una excepción real. Verificar ruta en el celular y abrir navegación externa para una parada ficticia.
3. **Reparto, 30–45 min:** cerrar una parada entregada con cobro y evidencia ficticia; otra como no entregada con motivo; otra con cobro parcial y reprogramación al día siguiente. Desconectar el celular antes de cerrar una cuarta parada, reconectar y confirmar que el cierre se aplica una vez. En el otro navegador comprobar Repartos / Tabla y estado del job/cola.
4. **Cierre, 20–30 min:** exportar entregas y visitas/cobros de la jornada; conciliar número de visitas, remitos y suma cobrada contra los cierres observados. Confirmar que el remito manual aparece y que una parada con varios remitos tiene un solo movimiento de cobro. Verificar que el cobro parcial figure hoy y el saldo pendiente en la visita de mañana, sin atribución ficticia por remito. Revisar incidencias, jobs fallidos y recursos.
5. **Recuperación, 30–60 min:** ejecutar backup y comprobar copia externa. Descargarla y restaurarla en una base aislada; comparar conteos de empresas, clientes, entregas, visitas y operaciones con el registro previo. Confirmar recuperación de la evidencia ficticia desde R2. No restaurar sobre `rutahoy_production`.

**Salida del ensayo:** aprobar piloto sólo si cada control pasa o tiene una excepción documentada y aceptada. Conservar un registro breve de fecha, SHA, dispositivos, resultados, fallos y decisión. Para datos reales, usar una planilla anonimizada de muestra y acordar responsable del soporte durante la primera jornada.

## Decisiones y tiempo estimado

- **Sistema operativo:** conservar Ubuntu 26.04 LTS en el VPS actual; verificar compatibilidad y adaptar el instalador para 24.04 y 26.04.
- **Datos existentes:** el responsable confirmó el 27/12 que no hay producción anterior para migrar. Seguir instalación limpia; detenerse sólo si aparece contenido inesperado.
- **Secretos y R2:** designar quién configura credenciales de APIs, bucket de evidencias y bucket privado de backups, y quién conserva copia externa de claves y dumps.
- **Ensayo y piloto:** acordar ventana de mantenimiento, SHA aprobado, responsable de recuperación, celular/navegador a probar y momento en que se dejará de usar la demo en la base que recibirá clientes reales.

Con la infraestructura y los secretos listos, reservar **6–10 horas de trabajo** repartidas en uno o dos días: instalación y primer deploy 2–4 h, controles 2–3 h, jornada ficticia 1,5–2,5 h y restauración aislada 0,5–1 h. Reprovisionar el VPS, resolver DNS/credenciales o investigar fallos agrega tiempo; no es una garantía de calendario.
