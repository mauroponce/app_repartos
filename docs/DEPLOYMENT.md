# Despliegue de RutaHoy en un VPS

Producción: Ubuntu Server **24.04 o 26.04 LTS** x86_64, Ruby 3.4.13, Rails 8.1.4.1, Puma, PostgreSQL local (16 en 24.04; 18 en 26.04), Solid Queue, Caddy y systemd. Una base `rutahoy_production` contiene aplicación, Queue, Cache y Cable. `app.rutahoy.com` aloja la app; `rutahoy.com` puede seguir mostrando la landing. Docker Compose continúa siendo el entorno local.

## 1. Crear el servidor

1. En Hetzner Cloud, verificar que el VPS tenga Ubuntu Server 24.04 o 26.04 LTS x86_64, 20 GB o más y acceso mediante tu clave SSH. En los comandos locales, `rutahoy_production` es el alias de `~/.ssh/config`, que ya define la IP, el usuario `root` y la clave.
2. Desde tu equipo, comprobar el acceso: `ssh rutahoy_production`. Salir con `exit` y verificar que podés iniciar una **segunda sesión** con tu clave antes de desactivar contraseñas SSH.
3. Preparar un registro DNS `A` para `app.rutahoy.com` apuntando a `95.216.211.50`. Caddy emitirá el certificado cuando DNS y puertos 80/443 funcionen.
4. El puerto SSH se obtiene de la sesión actual. Si ejecutás la instalación desde consola web o un puerto especial, pasar `SSH_PORT=PUERTO` expresamente.

### DNS de rutahoy.com para mapas

`tiles.rutahoy.com` es el dominio público del bucket `rutahoy-tiles`. La zona `rutahoy.com` está activa en Cloudflare **Free**, delegada desde Namecheap a `art.ns.cloudflare.com` y `shaz.ns.cloudflare.com`. La migración se completó el 27/12/2026. Para repetirla o recuperarla:

1. Capturar **todos** los registros de Namecheap Advanced DNS, las reglas de correo y el estado DNSSEC; guardar una copia privada. Contrastar el inventario con la zona de Cloudflare, incluidos subdominios, verificaciones, DKIM, CAA, SRV y redirecciones. El escaneo automático puede omitir registros. Mantener GitHub Pages y `app` en **DNS only**. El inventario verificado de RutaHoy está en la [guía del piloto](primer_piloto_operativo.md#dns-y-mapas-27122026-activos).
2. Confirmar que no hay direcciones `@rutahoy.com` activas antes de omitir los MX y SPF de Email Forwarding de Namecheap. Esa confirmación se recibió para este cambio. Si se habilita correo en el futuro, configurar antes un proveedor y sus MX/SPF; los MX `eforward*.registrar-servers.com` no preservan el servicio al dejar Namecheap. Resolver también cualquier URL forwarding o Dynamic DNS presente.
3. Confirmar ausencia de DS antiguo en el registrador; si existiera, desactivar DNSSEC allí y esperar su TTL antes del cambio. Comparar respuestas de los nameservers asignados por Cloudflare con los de Namecheap para todos los registros. En esta migración DNSSEC estaba desactivado y los seis Host Records coincidían antes de cambiar la delegación.
4. Tras la activación, comprobar `rutahoy.com`, `www.rutahoy.com`, `app.rutahoy.com`, correo y TLS. Si falla un servicio, corregir la zona Cloudflare; como recuperación, volver a los autoritativos originales `dns1.registrar-servers.com` y `dns2.registrar-servers.com` en Namecheap, conservando allí los registros y las reglas originales de correo. Considerar TTL y cachés de los resolvers.
5. Conectar `tiles.rutahoy.com` únicamente a `rutahoy-tiles` mediante la API actual `/domains/custom`. La Cache Rule se limita a `/amba.pmtiles`, con TTL de borde de 24 horas; al reemplazar ese objeto, purgar esa URL de caché. Verificar certificado HTTPS, `Range: bytes=0-15` con respuesta **206** y `Content-Range`, CORS desde `https://app.rutahoy.com` y `CF-Cache-Status` tras solicitudes repetidas. `PMTILES_URL` local y del VPS ya apunta al dominio propio; se probó la carga desde el origen HTTPS y se deshabilitó `r2.dev`. Evidencias y backups siguen privados, sin dominios públicos.

El cambio DNS y de mapas está completado. [Estado verificado](primer_piloto_operativo.md#dns-y-mapas-27122026-activos). Las actualizaciones de la aplicación requieren autorización separada.

## 2. Instalación inicial

Primero, desde tu equipo y con estos cambios ya publicados en `main`, copiar sólo los archivos de arranque (sin `.env` ni claves):

```bash
ssh rutahoy_production 'mkdir -p /root/rutahoy-bootstrap'
scp -r .ruby-version scripts ops rutahoy_production:/root/rutahoy-bootstrap/
ssh rutahoy_production
```

Desde la primera sesión SSH abierta en el VPS, ejecutar:

```bash
cat /etc/os-release | grep -E '^(ID|VERSION_ID)='
df -h /
sudo SSH_PORT="${SSH_CONNECTION##* }" bash /root/rutahoy-bootstrap/scripts/setup_server.sh
swapon --show
sudo systemctl status postgresql caddy --no-pager
test -x /opt/rutahoy/ruby/bin/ruby
sudo -iu rutahoy test -r /etc/rutahoy/rutahoy.env
sudo -iu rutahoy test -w /srv/rutahoy/releases
sudo -iu rutahoy psql -d rutahoy_production -Atqc 'SELECT 1'
```

El instalador exige 6 GB libres, crea **2 GB de swap antes de APT**, compila Ruby con `make -j1` y SHA256 verificado, crea `rutahoy`, PostgreSQL y su base, Caddy, servicios, backup diario, firewall y actualizaciones de seguridad. Usa los repositorios Ubuntu configurados: PostgreSQL 16 y `libvips` en 24.04; PostgreSQL 18 y `libvips42t64` en 26.04. Los archivos públicos de la instalación de Ruby y Bundler quedan legibles por `rutahoy`; el primer deploy comprobó que `umask 027` había dejado `VERSION` y una especificación de Bundler en `0640`. Reemplaza el sitio de ejemplo de Caddy por el import del subdominio y guarda una copia del archivo original; se detiene si encuentra un Caddyfile personalizado. Los archivos de Caddy quedan `root:caddy 0640` para que el servicio pueda leerlos sin abrirlos a otros usuarios. Puede tardar varios minutos en 1 vCPU. Es repetible y **no** carga clientes ni ejecuta seeds. Web y jobs quedan habilitados e inactivos; el timer de backup queda deshabilitado hasta que el primer deploy instale `/srv/rutahoy/current` y lo habilite.

Agregá la clave pública mostrada al repositorio GitHub `mauroponce/app_repartos` en *Settings → Deploy keys*, con acceso **sólo lectura**. Antes de confiar en GitHub, comparar las huellas SSH con [las huellas oficiales de GitHub](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints):

```bash
ssh-keyscan github.com >/tmp/github_hosts
ssh-keygen -lf /tmp/github_hosts
# Comparar huellas; sólo después:
sudo install -o rutahoy -g rutahoy -m 0644 /tmp/github_hosts /srv/rutahoy/.ssh/known_hosts
sudo -iu rutahoy git clone --depth 1 --branch main git@github.com:mauroponce/app_repartos.git /srv/rutahoy/bootstrap
```

Editar `/etc/rutahoy/rutahoy.env` como root (`sudoedit /etc/rutahoy/rutahoy.env`). Sustituir todos los `REEMPLAZAR` de [production.env.example](../ops/production.env.example), especialmente `RAILS_MASTER_KEY` del archivo local no versionado `config/master.key`, R2, LocationIQ y `PMTILES_URL`. Usar una asignación `CLAVE='valor'` por línea, sin `export`, espacios alrededor de `=` ni comentarios al final. Las comillas simples permiten que **systemd y Bash lean el mismo valor**, incluso si una URL contiene `&` o un secreto contiene `$`; el valor no puede contener una comilla simple ni un salto de línea. El archivo debe seguir con `root:rutahoy` y modo `0640`:

```bash
sudo chown root:rutahoy /etc/rutahoy/rutahoy.env
sudo chmod 0640 /etc/rutahoy/rutahoy.env
sudo bash -n /etc/rutahoy/rutahoy.env
sudo -iu rutahoy bash -c 'set -a; source /etc/rutahoy/rutahoy.env; test "$APP_HOST" = app.rutahoy.com && test -n "$RAILS_MASTER_KEY" && test "$ACTIVE_STORAGE_SERVICE" = cloudflare_r2'
```

Las evidencias se suben a R2 desde el navegador. `R2_EVIDENCES_*` identifica exclusivamente el bucket privado de evidencias; `R2_TILES_*` corresponde al bucket público de mapas, y `BACKUP_R2_*` al bucket privado de backups. Usar credenciales limitadas por bucket. Configurar CORS de evidencias para `https://app.rutahoy.com`, método `PUT` y encabezados indicados en README. `ACTIVE_STORAGE_SERVICE=cloudflare_r2` es obligatorio. PostgreSQL usa el socket Unix y autenticación local del usuario `rutahoy`; no necesita contraseña de base. Rails imprime logs en journald. Los informes por correo son optativos: para habilitarlos, configurar `SMTP_ADDRESS`, `REPORT_EMAIL_FROM` y, según proveedor, `SMTP_PORT`, `SMTP_USERNAME` y `SMTP_PASSWORD`; comprobar la entrega antes de activar destinatarios.

En Cloudflare R2 → Overview → API Tokens → Manage, crear dos **Account API tokens** con permiso **Object Read & Write** y alcance de un único bucket: `rutahoy-evidences` y `rutahoy-backups`, respectivamente. Guardar cada Access Key ID y Secret Access Key fuera de Git; el secreto sólo se muestra una vez. La política reproducible de evidencias está en [r2_evidences_cors.json](../ops/r2_evidences_cors.json) y se aplica con `npx wrangler r2 bucket cors set rutahoy-evidences --file ops/r2_evidences_cors.json`. Ambos buckets deben tener `r2.dev` deshabilitado y ningún dominio público; backups no necesita CORS. El OAuth de Wrangler no ofrece permisos granulares por producto. Si vuelve a ser necesaria la administración por CLI/API, crear en Cloudflare **Account settings → Access management → Account API tokens → Create token → Start from scratch** un token con sólo **Account → Workers R2 Storage → Write**, recurso **la cuenta de RutaHoy** y vencimiento corto. Ese permiso administra todos los buckets R2 de esa cuenta, por lo que debe revocarse tras el uso; no agregar permisos de DNS, Workers, Zero Trust ni facturación. Pasarlo a Wrangler mediante `CLOUDFLARE_API_TOKEN` y `CLOUDFLARE_ACCOUNT_ID` en el entorno local seguro, sin ponerlo en argumentos ni Git. Las credenciales S3 restringidas por bucket quedan como único acceso permanente.

`rutahoy-tiles` es el único bucket público. Su `amba.pmtiles` responde `206 Partial Content` a solicitudes Range, con cabecera `PMTiles` y CORS accesible desde `https://app.rutahoy.com`; probar con un User-Agent de navegador, porque Cloudflare puede rechazar clientes automatizados con error 1010. `PMTILES_URL` sólo contiene la URL pública: la aplicación no necesita credenciales S3 para mapas. El dominio definitivo es `https://tiles.rutahoy.com/amba.pmtiles`; `r2.dev` está deshabilitado. La zona DNS está en la misma cuenta de Cloudflare bajo el plan gratuito.

Para **crear Account API tokens por API**, el token temporal requiere `Account API Tokens Write` en esa cuenta; es distinto del permiso para administrar buckets. Usar `POST /accounts/{account_id}/tokens` con `Workers R2 Storage Bucket Item Write` y el recurso exacto `com.cloudflare.edge.r2.bucket.<ACCOUNT_ID>_default_<BUCKET>` para cada bucket. En la respuesta, `id` es el Access Key ID de S3 y el SHA-256 hexadecimal de `value` es el Secret Access Key. Revocar el token temporal al terminar. Si se creó como **token de usuario**, su eliminación por API exige además `API Tokens Write` y puede requerir revocación manual en Perfil → API Tokens; verificarla antes de retirar el valor local.

La app acepta `Host: app.rutahoy.com`, genera URLs HTTPS, limita el origen de Action Cable a `https://app.rutahoy.com` y usa `wss://app.rutahoy.com/cable`; Caddy reenvía WebSockets. Las cookies son `Secure` y quedan limitadas al subdominio porque no se configura `Domain`. La landing `rutahoy.com` sigue en GitHub Pages con sus registros en modo DNS only.

Verificar la clave SSH de acceso al VPS; luego deshabilitar autenticación por contraseña en `/etc/ssh/sshd_config.d/90-rutahoy.conf` con `PasswordAuthentication no`, ejecutar `sudo sshd -t && sudo systemctl reload ssh` y probar una sesión nueva. El script no cambia SSH a ciegas para evitar bloquear el acceso.

## 3. Primer deploy

**Confirmar antes si ya existe producción con datos.** En un servidor realmente nuevo, la tabla pública debe estar vacía:

```bash
sudo -iu rutahoy psql -d rutahoy_production -Atqc "SELECT count(*) FROM pg_tables WHERE schemaname='public'"
```

Si devuelve `0` y no hay datos de producción en otro VPS o contenedor, registrar esa revisión una sola vez:

```bash
sudo -iu rutahoy touch /srv/rutahoy/shared/data_state_verified
sudo -iu rutahoy env DEPLOY_COMMIT=SHA_COMPLETO_APROBADO bash /srv/rutahoy/bootstrap/scripts/deploy.sh
curl -I https://app.rutahoy.com/up
```

El primer deploy ejecuta las migraciones y carga sólo el catálogo oficial de localidades. **No usar `db:seed`**. Para crear el primer superadmin sin guardar la clave en el historial de shell:

```bash
sudo -iu rutahoy
cd /srv/rutahoy/current
set -a; source /etc/rutahoy/rutahoy.env; set +a
export PATH="/opt/rutahoy/ruby/bin:$PATH" BUNDLE_PATH=/srv/rutahoy/shared/bundle BUNDLE_WITHOUT=development:test RAILS_ENV=production
bin/rails console
```

Dentro de la consola Rails (reemplazar sólo el email; la clave se escribe oculta):

```ruby
require "io/console"
print "Clave: "; password = STDIN.noecho(&:gets).chomp; puts
User.create!(name: "Super Admin", email_address: "tu-email@dominio.com", password: password, password_confirmation: password, role: "super_admin", company: nil)
password = nil
```

Salir con `exit`. No apuntar DNS a una instancia vacía si hay datos anteriores sin migrar.

## 4. Deploys siguientes

Conectarse por SSH, entrar como `rutahoy` y ejecutar siempre:

```bash
sudo -iu rutahoy
cd /srv/rutahoy/current
DEPLOY_COMMIT=SHA_COMPLETO_APROBADO bash scripts/deploy.sh
```

El script toma un lock, comprueba espacio, clona `main` en una release nueva (o el SHA indicado con `DEPLOY_COMMIT`), registra el SHA en `/srv/rutahoy/shared/deployments.log`, detiene web y jobs para mantener RAM disponible, reutiliza gemas/assets si no cambiaron, hace backup antes de migrar, migra, cambia el symlink de forma atómica y comprueba `/up`. Ante un fallo previo a migrar, vuelve al código anterior. Desde que empieza `db:migrate`, deja los servicios detenidos y exige revisar compatibilidad antes de recuperar; no restaura datos automáticamente. Conserva el backup previo y las últimas tres releases gestionadas por el script. Los archivos persistentes viven en PostgreSQL, R2 y `/srv/rutahoy/shared`; nunca dentro de una release. El downtime abarca instalación de gemas y assets cuando cambian, por lo que puede durar varios minutos en 1 GB. Programarlo fuera del reparto activo.

Antes de incorporar los cambios de jornadas y repasos sobre datos reales, restaurar el backup en una base aislada y ejecutar allí todas las migraciones pendientes. Verificar especialmente `stops.postponement_time` (conserva `HH:MM`), operaciones offline aún en teléfonos, rutas rendidas y movimientos de envases históricos. Si la migración `20261226121200` ya se ejecutó con su versión anterior, el cambio de archivo no recupera horarios borrados: compararlos con el backup previo y restaurarlos explícitamente si hace falta. Mantener web y jobs detenidos durante la migración; reanudar Solid Queue sólo con el código nuevo. No activar control estricto de carga ni informes por correo hasta revisar saldos físicos, destinatarios y SMTP con la distribuidora.

### Ensayo aislado de restauración y actualización

Con un `pg_dump -Fc` real de la base principal, ejecutar desde este checkout `bash scripts/rehearse_restore_upgrade.sh /ruta/al/backup.dump rutahoy_test_ensayo_<identificador>`. El nombre debe ser nuevo: el script se niega a restaurar sobre una base existente. Restaura en PostgreSQL local, ejecuta `containers:preflight` antes de migrar si la tabla de tipos de envase ya existe y detiene el ensayo ante nombres normalizados duplicados, indicando empresa e IDs; los esquemas anteriores sin esa tabla omiten el control. Luego corre las migraciones y compara todas las tablas de datos presentes en el respaldo, excepto `schema_migrations` y `ar_internal_metadata`. Conserva la base de ensayo para inspección; no modifica producción. Si el dump precede a `20261229030000` y contiene aperturas sin conteo inicial verificable, usar `CONTAINER_REVIEW_BACKFILL=1` delante del comando: compara intactos cantidades, movimientos, importes y referencias, y verifica por ID que sólo la certeza/revisión de esas aperturas cambió según la migración. Si además precede a `20261228120000`, usar `CATALOG_TIMESTAMP_REFRESH=1`: excluye de la huella únicamente `customer_products.updated_at` de las filas de agua que esa migración actualiza por conflicto; sus demás campos y los timestamps de otras filas siguen comparándose. Revisar el informe privado antes de aprobar; sin esas opciones, cualquier cambio de estado detiene el ensayo.

El dump del VPS con PostgreSQL 18 no se restaura con `pg_restore` 16. Para ensayarlo sin tocar la base local habitual, usar el [override aislado](../ops/compose.rehearsal.pg18.yml) y un nombre de proyecto Compose exclusivo; no publica puertos:

```bash
COMPOSE_PROJECT_NAME=rutahoy_piloto_pg18 COMPOSE_FILE=compose.yml:ops/compose.rehearsal.pg18.yml docker compose up -d --build db web
COMPOSE_PROJECT_NAME=rutahoy_piloto_pg18 COMPOSE_FILE=compose.yml:ops/compose.rehearsal.pg18.yml CONTAINER_REVIEW_BACKFILL=1 CATALOG_TIMESTAMP_REFRESH=1 bash scripts/rehearse_restore_upgrade.sh tmp/backup_autorizado.dump rutahoy_test_ensayo_nombre_nuevo
```

Al terminar, detener ese proyecto con `docker compose stop db web` usando las mismas dos variables Compose; conservar su volumen y los informes hasta revisar el resultado. No ejecutar `down -v`.

Antes de autorizar un despliegue, comparar además muestras y sumas por empresa de saldos y pagos, recorridos históricos, precios congelados de visitas y movimientos de envases. Abrir evidencias de prueba contra una copia autorizada de R2: el dump sólo conserva metadatos, no los bytes de los archivos. Probar con una copia cuyo `schema_migrations` **no** incluya `20261226121200` y con otra donde sí figure. En la primera, los horarios `time` no nulos deben transformarse a texto `HH:MM` sin pérdida. En la segunda, Rails omite la migración; si se ejecutó la versión anterior que eliminaba y recreaba la columna, los horarios anteriores ya no pueden reconstruirse desde esa base. Compararlos con un backup previo y restaurarlos explícitamente en una copia antes de continuar. Si no hay backup real ni copia de R2, la conservación de datos y archivos reales queda pendiente de verificar.

La instalación de gemas usa `bundle install --jobs=1`; la compilación de assets corre con web y jobs detenidos. El deploy exige 1,5 GB libres antes de empezar. En un VPS de 20 GB, revisar `df -h /` antes de cada actualización y copiar backups fuera del VPS.

## 5. Datos existentes en las cuatro bases antiguas

La migración de [ConsolidateSolidTablesIntoPrimary](../db/migrate/20261220120000_consolidate_solid_tables_into_primary.rb) crea las tablas Solid en `rutahoy_production`. El deploy **se niega a arrancar** si detecta bases `_queue`, `_cache` o `_cable` sin revisión. No restaura ni elimina datos automáticamente.

Para una instalación anterior, programar downtime y hacer una migración asistida:

1. Identificar dónde están realmente las cuatro bases (el antiguo PostgreSQL puede estar en Docker). Guardar `pg_dump -Fc -Z 6` de **cada una** y verificar con `pg_restore --list`; copiar las cuatro copias fuera del VPS. Guardar también credenciales y contenido R2. Si PostgreSQL antiguo ocupa 5432, usar otro VPS para preparar el nuevo o detenerlo sólo en la ventana acordada.
2. Detener el Puma/Queue antiguos; verificar que no queden trabajos en ejecución (`solid_queue_claimed_executions` debe estar vacío o cada trabajo debe resolverse antes de copiar). Restaurar el dump de la base principal en una `rutahoy_production` **vacía** del PostgreSQL nuevo, con `--no-owner --no-acl` y sin `--clean` sobre una base existente. Comparar conteos de `companies`, `customers`, `stops`, `active_storage_blobs` y `schema_migrations`.
3. En el checkout nuevo, con el entorno de producción cargado, instalar gemas y ejecutar `bin/rails db:migrate` para crear las tablas Solid. Importar el **data-only** de todas las tablas y secuencias `public.solid_queue_*` desde la base Queue antigua a la base principal mediante `pg_dump -Fc --data-only --table='public.solid_queue_*' --exclude-table-data='public.solid_queue_processes'` y `pg_restore --data-only --single-transaction --exit-on-error`. No copiar filas de `solid_queue_processes`: representan procesos ya detenidos. Cache y Cable son datos temporales; sus tablas quedan vacías en la base nueva.
4. Comparar por tabla los conteos de jobs pendientes, programados, fallidos, recurrentes y batches, junto con `max(id)`/secuencias. Probar un job inocuo en el entorno nuevo. Guardar los dumps y **no borrar** las bases antiguas durante la validación. Sólo entonces crear `data_state_verified` y `legacy_consolidated` en `/srv/rutahoy/shared`, ejecutar el deploy y verificar el seguimiento en dos sesiones.

Este procedimiento necesita adaptar los comandos de extracción a la ubicación real de PostgreSQL antiguo. Una migración de esquema posterior puede impedir volver al código antiguo; el rollback de código **no** revierte migraciones. Ante duda, restaurar dumps en un servidor de ensayo y comparar datos antes de la ventana real.

## 6. Backups, restauración y rollback

Tras el primer deploy, `rutahoy-backup.timer` queda habilitado y crea un `pg_dump` comprimido diario en `/srv/rutahoy/shared/backups` (retención 7 días por defecto). Antes del deploy permanece deshabilitado porque la unidad requiere `/srv/rutahoy/current`. También puede iniciarse manualmente cuando esa release exista:

```bash
sudo systemctl start rutahoy-backup.service
sudo systemctl status rutahoy-backup.service
sudo -iu rutahoy pg_restore --list /srv/rutahoy/shared/backups/ARCHIVO.dump | head
```

Ensayo local del 20/12/2026: un `pg_dump -Fc` de una base aislada con dos filas ficticias pasó `pg_restore --list` y una restauración transaccional en otra base nueva devolvió ambas filas. Repetir el ensayo con una copia real **en otra base vacía** antes del primer piloto y luego cada mes; comparar empresas, clientes, rutas, paradas, operaciones y adjuntos. No se tocó producción.

**Un backup en el mismo VPS no cubre pérdida total del VPS.** Para el piloto, `rutahoy-backups` es un bucket R2 **privado y distinto del bucket de evidencias**, sin acceso público ni CORS, con credenciales limitadas a ese bucket. Configurar `BACKUP_R2_*` de [production.env.example](../ops/production.env.example) en `/etc/rutahoy/rutahoy.env` (root:rutahoy, 0640); nunca poner secretos en Git ni en argumentos de comandos. `setup_server.sh` instala `rclone`; si el VPS ya está instalado, instalarlo con `sudo apt-get install rclone`. La versión 1.60.1 de Ubuntu 26.04 requiere `--s3-no-head` al subir a R2 para evitar un HTTP 501 en la comprobación HEAD posterior al PUT; el script conserva `rclone check --download` para verificar los bytes del dump. Reiniciar el timer no es necesario: cada ejecución lee el archivo de entorno. Probar con `sudo systemctl start rutahoy-backup.service` después del primer deploy y revisar `journalctl -u rutahoy-backup.service -n 30 --no-pager`. El backup local se conserva, el archivo remoto se verifica descargando y comparando contenido, y sólo luego se eliminan dumps remotos de más de 30 días (configurable). Ante fallo de transferencia/verificación/retención, el servicio falla, registra el error en journald y conserva el dump local. Supervisar diariamente el timer; sin variables R2 continúa sólo el backup local. El operador debe comprobar la privacidad y política de las credenciales en Cloudflare antes de habilitarlo. El dump guarda metadatos de adjuntos, no los bytes del bucket de evidencias.

El mismo timer ejecuta [backup_evidences.sh](../scripts/backup_evidences.sh) después de subir el dump: copia desde `rutahoy-evidences` a `rutahoy-backups/evidences/` (prefijo configurable con `BACKUP_R2_EVIDENCES_PREFIX`), usando **las dos credenciales separadas**. `rclone copy --immutable --checksum` copia sólo objetos nuevos, limita la transferencia a un archivo y dos verificadores para el VPS de 1 GB y falla si un objeto existente cambió. `rclone check --one-way --checksum` coteja los objetos actuales; la copia transita por el VPS sin archivo temporal completo. Nunca usa `sync`: una foto, firma o comprobante borrado del origen permanece en el backup. **No hay borrado automático ni vencimiento para evidencias respaldadas**; revisar mensualmente crecimiento, necesidad de conservación y costos antes de aprobar cualquier purga manual. Los dumps conservan su retención separada de 7 días local y 30 días en R2. Conservar credenciales y `RAILS_MASTER_KEY` fuera del VPS y de Git; revisar el timer cada mañana de reparto.

Para recuperar un objeto faltante, identificar su `key` desde `active_storage_blobs`, comprobar el objeto en `rutahoy-backups/evidences/<key>`, descargarlo y comparar bytes/checksum en un entorno aislado. Sólo después de autorizar la restauración, copiarlo a la **misma key** de `rutahoy-evidences` con la credencial de ese bucket; no sobrescribir un objeto existente sin investigar el conflicto. En pérdida total, recuperar todos los objetos conservando sus keys antes de iniciar web/jobs y cotejar una muestra con los blobs de la base restaurada. El ensayo del 27/12 usó un objeto sintético en prefijos `infra-check/`: verificó copia repetida sin duplicados, conservación tras eliminar el origen y recuperación íntegra; ambos objetos de prueba se retiraron. La restauración con datos y adjuntos reales queda para después del primer deploy.

Para restaurar tras pérdida total: crear otro VPS, repetir instalación y configuración Git, detener web/jobs, restaurar los objetos R2 y colocar el mismo `RAILS_MASTER_KEY` y demás secretos. Copiar desde tu equipo el dump conservado fuera del VPS y, ya dentro del VPS, instalarlo con permisos del usuario `rutahoy`:

Si el dump está en R2, descargarlo primero a un equipo seguro con las credenciales de backup y `rclone copyto offsite:BUCKET/PREFIJO/ARCHIVO.dump ./ARCHIVO.dump`; comprobar `pg_restore --list ./ARCHIVO.dump` antes de transferirlo por SSH. No restaurar sobre una base con datos.

```bash
# En tu equipo:
scp ./backups-rutahoy/ARCHIVO.dump rutahoy_production:/root/ARCHIVO.dump
# En el VPS:
sudo install -o rutahoy -g rutahoy -m 0600 /root/ARCHIVO.dump /srv/rutahoy/shared/backups/ARCHIVO.dump
```

La base creada por el instalador debe seguir vacía (`SELECT count(*) FROM pg_tables WHERE schemaname='public'` devuelve `0`). Restaurar el dump sin `--clean` ni `--create`, marcar el estado de datos y desplegar el SHA completo del código compatible con ese dump:

```bash
sudo systemctl stop rutahoy-jobs.service rutahoy-web.service
sudo -iu rutahoy psql -d rutahoy_production -Atqc "SELECT count(*) FROM pg_tables WHERE schemaname='public'"
sudo -iu rutahoy pg_restore --exit-on-error --single-transaction --no-owner --no-acl -d rutahoy_production /srv/rutahoy/shared/backups/ARCHIVO.dump
sudo -iu rutahoy touch /srv/rutahoy/shared/data_state_verified
sudo -iu rutahoy
read -r -p 'SHA completo compatible con el backup: ' DEPLOY_COMMIT
cd /srv/rutahoy/bootstrap
DEPLOY_COMMIT="$DEPLOY_COMMIT" bash scripts/deploy.sh
git -C /srv/rutahoy/current rev-parse HEAD
exit
curl -I https://app.rutahoy.com/up
```

El SHA debe existir en el repositorio GitHub y contener los scripts de despliegue de esta arquitectura; guardalo junto con cada backup copiado fuera del VPS. `deploy.sh` rechaza un SHA que no tenga 40 caracteres hexadecimales o que no pueda obtener de GitHub. Comparar luego conteos de empresas, clientes, rutas, paradas, operaciones y una evidencia R2 con el respaldo. **Nunca restaurar encima de una base con datos sin preparar antes una base vacía de ensayo.**

Rollback de código a una release conservada:

```bash
sudo -iu rutahoy env ROLLBACK_SCHEMA_COMPATIBLE=1 bash /srv/rutahoy/current/scripts/rollback.sh SHA_DEL_COMMIT
```

Antes de definir `ROLLBACK_SCHEMA_COMPATIBLE=1`, comparar migraciones ejecutadas y consultas del código anterior con el esquema actual; si hubo una migración incompatible, recuperar hacia adelante o restaurar **una copia** del backup en una base aislada y planificar el corte. El rollback cambia sólo el symlink y reinicia servicios. Conservá al menos dos releases. No es una restauración de datos.

## 7. Operación y recursos

```bash
sudo systemctl status rutahoy-web rutahoy-jobs caddy postgresql rutahoy-backup.timer
sudo systemctl restart rutahoy-web.service
sudo systemctl restart rutahoy-jobs.service
sudo journalctl -u rutahoy-web -u rutahoy-jobs -n 100 --no-pager
sudo journalctl -u postgresql -n 100 --no-pager
sudo journalctl -u rutahoy-backup.service -n 30 --no-pager
free -h
swapon --show
vmstat 1 5
df -h /srv/rutahoy
systemd-cgtop
journalctl -k -g 'Out of memory|Killed process' -n 30 --no-pager
curl -I https://app.rutahoy.com/up
```

Para trabajos fallidos, entrar a consola Rails como `rutahoy` con las variables cargadas como en el primer deploy y consultar `SolidQueue::FailedExecution.count`; revisar el journal de jobs antes de reintentar. Vigilar también errores LocationIQ/R2 y espacio libre. El health check comprueba boot HTTP, no garantiza integraciones externas ni procesamiento de jobs.

Comprobación operativa breve después de cada deploy, con la empresa demo y sin datos personales:

1. **PostgreSQL y job real:** `sudo -iu rutahoy psql -d rutahoy_production -Atqc 'SELECT 1'` debe devolver `1`. En la consola Rails de producción, ejecutar `job = OperationalCheckJob.perform_later(SecureRandom.uuid); puts job.job_id`. Luego comprobar en `sudo journalctl -u rutahoy-jobs -n 50 --no-pager` la línea «Verificación de Solid Queue completada» y consultar `SolidQueue::Job.find_by(active_job_id: ID)&.finished_at` antes de la limpieza horaria. Un job encolado sin esa confirmación no valida el worker.
2. **Caddy, HTTPS y Cable:** `curl -I https://app.rutahoy.com/up` debe devolver 200 con certificado válido. Con sesión de administración, abrir Repartos / Tabla en dos navegadores y cerrar una parada ficticia en uno; el cambio debe aparecer en el otro sin recargar. En herramientas del navegador, verificar conexión `wss://app.rutahoy.com/cable` con respuesta 101 y mensajes recibidos.
3. **Mapas y geocodificación:** abrir Repartos / Mapa y verificar en red que cargan teselas PMTiles sin error; en un cliente ficticio usar «Buscar en el mapa», confirmar respuesta LocationIQ y pin correcto. Registrar errores HTTP sin copiar claves.
4. **Importación:** subir una planilla ficticia de clientes; comprobar que pasa de procesamiento a revisión, que las filas esperadas se confirman y que no hay jobs fallidos. Probar una entrega diaria ficticia por separado.
5. **Evidencia R2:** desde la PWA subir una foto ficticia, abrirla desde administración y verificar que se descarga el mismo contenido. Confirmar que el bucket sigue privado; retirar la evidencia ficticia según el flujo normal de la demo.
6. **Recursos:** `free -h`, `swapon --show`, `df -h /srv/rutahoy`, `systemd-cgtop` y `journalctl -k -g 'Out of memory|Killed process' -n 30 --no-pager`. Registrar memoria, swap y espacio libre después de importar y generar rutas.

Con Puma sin workers, 2 threads, Queue async con 1 worker y PostgreSQL limitado a 64 MB de `shared_buffers`, **1 GB es una prueba de capacidad, no una garantía**. Reservar aproximadamente 150–250 MB para Ubuntu/Caddy/PostgreSQL, 200–350 MB para Puma y 180–320 MB para Queue; importaciones y precompilación elevan el pico. El swap de 2 GB amortigua picos. Si hay OOM, swap sostenido, demoras al abrir rutas, jobs acumulados o más de 80 % de RAM en uso durante varios días, escalar a **2 GB**; con importaciones simultáneas y varias rutas grandes, considerar **4 GB**. Tras Hetzner Rescale, subir `RAILS_MAX_THREADS`, `DB_POOL` y `JOB_THREADS` gradualmente en `/etc/rutahoy/rutahoy.env`, reiniciar servicios y medir. No subirlos todos por defecto.

Para migrar a otro servidor: copiar dumps verificados, objetos R2, `RAILS_MASTER_KEY`, entorno y despliegue Git; repetir setup, restaurar en base vacía, marcar estado de datos, desplegar SHA compatible, probar antes de cambiar DNS. Mantener el VPS anterior sin escrituras durante el corte para evitar divergencia.

## 8. Empresa demo para reuniones

En esta etapa, `app.rutahoy.com` y la **misma base `rutahoy_production`** alojan una empresa ficticia para demos. No se crea otra instancia ni otra base. El primer deploy deja la app vacía salvo el catálogo de localidades; crear el superadmin antes de preparar la demo. `demo:prepare` se niega si existe cualquier empresa no demo, o si ya existe la demo. La variable de habilitación se aplica sólo al comando, nunca al archivo de entorno de systemd. No ejecutar `db:seed`.

Desde la sesión SSH como `root`, con el primer deploy terminado, ejecutar lo siguiente. Las claves se ingresan sin eco y no quedan en el historial de shell:

```bash
sudo -iu rutahoy
cd /srv/rutahoy/current
set -a; source /etc/rutahoy/rutahoy.env; set +a
export PATH="/opt/rutahoy/ruby/bin:$PATH" BUNDLE_PATH=/srv/rutahoy/shared/bundle BUNDLE_WITHOUT=development:test RAILS_ENV=production
read -r -p 'Email del admin demo: ' DEMO_ADMIN_EMAIL
read -r -s -p 'Clave nueva del admin demo: ' DEMO_ADMIN_PASSWORD; echo
read -r -s -p 'Clave distinta para los repartidores demo: ' DEMO_DRIVER_PASSWORD; echo
export DEMO_ADMIN_EMAIL DEMO_ADMIN_PASSWORD DEMO_DRIVER_PASSWORD
ALLOW_DEMO_IN_PRODUCTION=1 bin/rails demo:prepare
unset DEMO_ADMIN_EMAIL DEMO_ADMIN_PASSWORD DEMO_DRIVER_PASSWORD
exit
```

Anotá el ID que informa la tarea. Ingresá en `https://app.rutahoy.com/ingresar` con el email/clave del admin demo. Los repartidores ficticios usan `chofer1@demo.rutahoy.test` a `chofer5@demo.rutahoy.test` y la clave ingresada. No usar esas claves para clientes reales. La preparación crea sólo registros asociados a la empresa demo; no borra empresas ni datos existentes. Los pines son ficticios y sirven sólo para mostrar la interfaz.

Para reiniciar la demo, anotá el ID exacto y ejecutá desde una sesión `rutahoy` con el mismo entorno Rails cargado:

```bash
read -r -p 'ID de la empresa demo a borrar: ' DEMO_COMPANY_ID
DEMO_CONFIRMATION="REINICIAR DEMO $DEMO_COMPANY_ID" ALLOW_DEMO_IN_PRODUCTION=1 DEMO_COMPANY_ID="$DEMO_COMPANY_ID" bin/rails demo:reset
unset DEMO_COMPANY_ID
```

`demo:reset` exige marca `demo=true`, nombre reservado, ID y frase coincidentes; también se niega si ya hay empresas reales en la base. El borrado queda limitado a esa empresa. Una vez incorporado un cliente real, desactivar las demos en este entorno y no ejecutar el reinicio hasta definir una separación operativa. El guion está en [demo_comercial.md](demo_comercial.md).

## 9. Validación funcional después del primer deploy

Usar sólo cuentas y datos ficticios de la empresa demo. Registrar el resultado de cada paso antes de empezar reuniones:

1. **Autenticación y permisos:** entrar como superadmin, admin demo y repartidor en perfiles distintos; comprobar que cada rol ve sólo sus pantallas, salir y volver a entrar.
2. **Importaciones Excel:** subir la planilla ficticia de clientes desde la UI, comprobar procesamiento por job, revisión de filas y confirmación; probar la importación diaria de entregas con la planilla de [demo_comercial.md](demo_comercial.md), revisar conteos y errores antes de confirmar.
3. **Recorridos:** abrir primero la cuenta del repartidor y comprobar que la jornada recurrente ya está disponible sin ingreso administrativo. Revisar pines y asignaciones en Repartos / Mapa; resolver sólo excepciones reales y comprobar que los cambios aparecen en Repartos / Tabla y en la PWA correspondiente.
4. **Repartidor y cobranzas:** en un navegador aparte, cerrar una parada pendiente como entregada con cobro ficticio; comprobar en Repartos / Tabla el estado, importe y medio. Probar también una fallida con motivo.
5. **Mapas:** cargar mapa de planificación, confirmar que llegan las teselas de R2 y abrir el enlace de navegación de una parada. Los pines ficticios no validan direcciones reales.
6. **R2:** subir una foto ficticia de evidencia desde la PWA, abrirla desde administración y confirmar que se guardó en el bucket privado. No usar imágenes personales.
7. **Jobs y salud:** confirmar que `rutahoy-web`, `rutahoy-jobs`, `postgresql` y `caddy` siguen activos, que `/up` responde 200 y que no hay trabajos fallidos nuevos ni errores de LocationIQ o R2 en el journal.

Si falla un paso, conservar la empresa y el estado para diagnóstico; no reiniciar la demo hasta conciliar operaciones pendientes.

## 10. Validaciones locales previas al primer deploy (20/12/2026)

- Suite completa en base `rutahoy_test_deploycheck` y contenedor Ruby 3.4.13: **123 tests, 1.094 aserciones, 0 fallos, 0 errores, 0 omisiones**. No se desactivaron tests; las expectativas corregidas acompañan los cambios reales de pantalla y transiciones.
- Se creó una base PostgreSQL 16 vacía y se ejecutó únicamente `RAILS_ENV=production bin/rails db:migrate`, igual que hará el primer deploy. Resultado: 42 tablas de aplicación según `db/schema.rb`, más `schema_migrations` y `ar_internal_metadata`; ninguna faltante. Otra base nueva pasó `db:create db:migrate`. Primary, Solid Queue, Solid Cache y Solid Cable apuntaron a la misma base. Las dos bases de ensayo se borraron al terminar.
- `RAILS_ENV=production bin/rails assets:precompile` completó. En peticiones simuladas de producción, `app.rutahoy.com/ingresar` respondió 200, `rutahoy.com/ingresar` respondió 403 y `127.0.0.1/up` respondió 200. URLs de Rails y Mailer apuntaron a HTTPS; Action Cable a WSS.
- `docker compose build web` completó con la imagen Ruby 3.4.13; después de `docker compose up -d --no-deps --force-recreate web`, `ruby -v` mostró 3.4.13, `bundle check` pasó, Puma y Solid Queue arrancaron y `http://127.0.0.1:3000/up` devolvió 200. La primera construcción local tardó por I/O de Docker; no es una medición del VPS.
- En una imagen limpia de Ubuntu 24.04 se encontraron todos los paquetes del instalador. `bash -n`, `docker compose config --quiet` y `git diff --check` pasaron; `systemd-analyze verify` sólo señaló que la ruta de Ruby del VPS todavía no existe en el equipo local.
- `bundler-audit check --no-update` no encontró vulnerabilidades y Brakeman 8.1.1 informó 0 advertencias. La tarea demo pasó su test de aislamiento y reinicio confirmado.
- Ajustes finales: `Demo::CommercialTest` pasó en una base nueva aislada (**1 test, 31 aserciones**). Un clon superficial de Git pudo obtener y activar un SHA anterior; el script ahora acepta `DEPLOY_COMMIT` y verifica el SHA resultante. Bash y una unidad transitoria de systemd leyeron el mismo archivo de entorno con `$`, `&` y `#` literales. Pasaron `bash -n`, `docker compose config --quiet` y `git diff --check` tras estos cambios.

No se ejecutó el instalador en un CPX02 ni se verificaron DNS, certificado, R2, correo o rendimiento con 1 GB reales. Esos controles se hacen en el primer deploy antes de usar datos de clientes. No se desplegó producción.

## 11. Control previo al piloto: intentos de entrega

La migración `20261220231000_create_delivery_attempts.rb` crea una relación intermedia y registra la visita actualmente asociada a cada `Delivery`. Es aditiva y no borra entregas, paradas, cierres, cobros ni evidencias. El script de deploy la aplicará **sólo cuando se autorice un despliegue**. Antes: guardar backup verificable y anotar `SELECT count(*) FROM deliveries`. Después: comprobar que cada entrega tenga al menos un intento y que el total inicial de vínculos coincida con el total de entregas previo:

```sql
SELECT count(*) FROM delivery_attempts;
SELECT d.id, d.external_code, d.remito_number, d.stop_id, s.customer_id, s.scheduled_date, s.rescheduled_to_date
FROM deliveries d JOIN stops s ON s.id = d.stop_id
WHERE s.status = 'rescheduled'
ORDER BY d.company_id, d.id;
```

La segunda consulta enumera entregas con reprogramación histórica cuyo reintento no puede atribuirse inequívocamente. Conciliarlas con el cliente antes de usar el CSV como seguimiento de reintentos; no enlazarlas por coincidencia de cliente/fecha. Probar en la demo una visita con dos remitos, reprogramarla, reasignar el reintento, cerrarlo y exportar ambos días. Comprobar una sola entrega por código, visitas y cobros preservados, foto visible en la visita original y ningún nuevo trabajo fallido. Si se vuelve a un SHA anterior después de operar reintentos, verificar compatibilidad de datos: el código anterior no conoce los vínculos históricos.


Antes de habilitar un piloto de agua, completar y registrar los controles de cuenta corriente, envases, transferencias, conciliación y recuperación offline del [checklist operativo](primer_piloto_operativo.md). Las verificaciones de servidor, producción y dispositivos no se consideran realizadas sin evidencia específica.

## Validación del piloto y restauración ampliada (26/12/2026)

Usar [PILOT_CHECKLIST.md](PILOT_CHECKLIST.md) para la jornada de agua y soda y [PILOT_VALIDATION.md](PILOT_VALIDATION.md) para resultados y pendientes. No habilitar datos reales por el solo hecho de pasar pruebas locales.

Este código requiere `20261226160000_track_receipt_resolutions`: agrega referencias y auditoría de revisión de comprobantes; no mueve archivos ni modifica pagos o asientos. Aplicarla siguiendo la ventana y detención de servicios del procedimiento existente, después del respaldo y ensayo aprobados. No se ejecutó en producción.

`scripts/rehearse_restore_upgrade.sh BACKUP.dump rutahoy_test_nombre_unico` exige una base nueva con ese prefijo. Restaura en una transacción; neutraliza `DATABASE_URL` y comprueba `current_database()` contra el nombre solicitado **en el mismo proceso que ejecuta las migraciones**. Nunca migra una conexión de producción. No elimina la base ni el respaldo al terminar; conservar ambos hasta revisar los informes privados de `tmp/restore-rehearsal.*`.

Los informes comparan conteos, sumas numéricas y SHA-256 de los registros ordenados: empresas, usuarios, clientes, recurrencias, precios, visitas y horarios, rutas, operaciones sincronizadas, ventas, pagos, cuentas, movimientos/saldos de envases, carga, rendiciones, entregas y referencias a archivos. La comparación usa las columnas existentes antes de actualizar: las columnas nuevas no causan falsos cambios. Los horarios de repaso se comparan como HH:MM al pasar de `time` a texto. Una tabla o columna preexistente perdida o cualquier cambio de datos debe detener el ensayo. Los informes contienen huellas e importes, no copias de nombres ni documentos.

Sin backup real autorizado, crear exclusivamente datos sintéticos en una base vacía aislada:

```bash
# Elegir nombres nuevos; comprobar antes que no existan. No usar db:prepare ni seeds.
docker compose exec -T -e RAILS_ENV=test -e RUTAHOY_TEST_DATABASE=rutahoy_test_piloto_sintetico web env -u DATABASE_URL bin/rails db:create db:schema:load
docker compose exec -T -e RAILS_ENV=test -e RUTAHOY_TEST_DATABASE=rutahoy_test_piloto_sintetico web env -u DATABASE_URL bin/rails runner scripts/build_pilot_rehearsal.rb
docker compose exec -T db pg_dump -U rutahoy -Fc rutahoy_test_piloto_sintetico > tmp/piloto-sintetico.dump
bash scripts/rehearse_restore_upgrade.sh tmp/piloto-sintetico.dump rutahoy_test_piloto_restaurado
```

El escenario incluye agua, soda retornable, deuda inicial, venta mixta, efectivo, transferencia con comprobante, carga, rendición, pedido futuro, recurrencia y repaso con horario. Para probar `20261226121200` pendiente, hacer **otra copia aislada** del escenario, convertir allí `postponement_time` a `time` y quitar sólo su fila de `schema_migrations`; generar otro dump y ensayarlo con otro nombre. Probar también el dump con la migración registrada. Si se ejecutó la versión antigua que borraba horarios, no es posible reconstruirlos desde la base posterior: hace falta respaldo previo y cotejo autorizado. El ensayo sintético no verifica esa recuperación histórica ni la calidad de un backup real.

### Recuperación comprobable de archivos R2

Realizar este procedimiento sólo con autorización de lectura del respaldo y con una base/bucket de recuperación aislados. Este trabajo local no accedió a R2 ni a producción.

1. Conservar junto al dump y SHA un manifiesto privado de `active_storage_blobs`: `id`, `key`, `service_name`, `byte_size`, `checksum` y referencias de `active_storage_attachments`. Incluir evidencias de visitas, comprobantes de pagos y archivos retenidos en operaciones rechazadas, incluso los ya vinculados. El dump guarda las referencias; no contiene los bytes.
2. Copiar los objetos desde la copia externa hacia **otro bucket privado vacío**, manteniendo exactamente las claves. Usar credenciales restringidas al respaldo y al destino de ensayo. No usar `sync --delete`, ni apuntar credenciales de escritura al bucket productivo. Registrar objetos ausentes y sobrantes; no purgar ninguno automáticamente.
3. Configurar el servicio `cloudflare_r2` del entorno aislado con el bucket de recuperación. Verificar explícitamente nombre de bucket, cuenta, endpoint y base antes de iniciar web/jobs; dejar jobs detenidos durante el cotejo. Las claves no se publican ni se guardan en Git.
4. Descargar cada objeto referenciado y comprobar tamaño y MD5 codificado en Base64 contra `byte_size` y `checksum` de Active Storage. Calcular el digest de los bytes, **no usar ETag de R2 como checksum** (las subidas multipart pueden diferir). Registrar ID y resultado, sin contenido sensible. Cero objetos faltantes o alterados para aprobar; cualquier exclusión requiere motivo y aceptación antes de operar.
5. Abrir desde la aplicación aislada una foto, una firma y un comprobante por cada flujo usado, incluido un archivo pendiente de conciliación. Comprobar que usuario/empresa autorizados pueden verlos y otra empresa no. No generar nuevos pagos ni modificar los confirmados por recuperar archivos.
6. Registrar fecha del dump/copia, antigüedad recuperable, cantidad y bytes, fallos, responsables y tiempo total de recuperación. Si falta un objeto, conservar su referencia y buscar otra copia; no borrar el registro para conseguir un cotejo positivo. Guardar manifiesto e informe fuera del VPS con acceso restringido.

Antes de actualizar una instalación con datos existentes siguen pendientes el ensayo con backup real autorizado y la recuperación efectiva de objetos R2. Para una instalación nueva, ensayar al menos archivos sintéticos contra el bucket de recuperación y luego el circuito HTTPS/PWA del dispositivo real.

### Ensayo sintético de evidencias, sin producción

Preparar en el equipo del operador dos buckets **nuevos, privados y vacíos**, uno de origen de ensayo y otro de recuperación. No reutilizar el bucket de mapas, evidencias reales o dumps. Se necesitan autorización para escribir en esos dos buckets y credenciales limitadas a ellos, guardadas fuera de Git. Registrar cuenta, endpoint y nombres; comprobarlos en Cloudflare antes de copiar. Los remotos rclone `ensayo-origen` y `ensayo-recuperacion` deben usar esas credenciales; no reutilizar la configuración productiva.

1. Crear una base sintética nueva con el procedimiento anterior. Conservar su dump, SHA e informes. Exportar **sólo de esa base** el manifiesto descrito en «Recuperación comprobable de archivos R2» y los bytes de sus tres blobs locales (`blob.download`), bajo sus `key` exactas en `tmp/r2-ensayo/originales/`. El escenario incluye evidencia de visita, comprobante válido y comprobante rechazado; agregar una foto y firma sintéticas si esos formatos se usarán en el piloto. Comprobar `Rails.env.test?`, prefijo `rutahoy_test_` y `current_database()` antes de exportar. No ejecutar este paso en una consola productiva.
2. Definir los dos nombres revisados y copiar sin borrar. `COPIA_EXTERNA` debe ser un directorio nuevo privado en el equipo del operador, fuera del VPS; conservar manifiesto y dump junto a esa copia.

   ```bash
   # En el equipo del operador, después de configurar los dos remotos aislados.
   read -r -p 'Bucket origen sintético: ' ENSAYO_ORIGEN
   read -r -p 'Bucket recuperación vacío: ' ENSAYO_RECUPERACION
   read -r -p 'Directorio nuevo para copia externa: ' COPIA_EXTERNA
   test -n "$ENSAYO_ORIGEN" && test -n "$ENSAYO_RECUPERACION" && test "$ENSAYO_ORIGEN" != "$ENSAYO_RECUPERACION"
   test -n "$COPIA_EXTERNA" && test ! -e "$COPIA_EXTERNA"
   (umask 077; mkdir -p "$COPIA_EXTERNA")
   rclone copy tmp/r2-ensayo/originales "ensayo-origen:$ENSAYO_ORIGEN" --s3-no-check-bucket
   rclone check tmp/r2-ensayo/originales "ensayo-origen:$ENSAYO_ORIGEN" --download
   rclone copy "ensayo-origen:$ENSAYO_ORIGEN" "$COPIA_EXTERNA" --s3-no-check-bucket
   rclone check tmp/r2-ensayo/originales "$COPIA_EXTERNA" --download
   rclone copy "$COPIA_EXTERNA" "ensayo-recuperacion:$ENSAYO_RECUPERACION" --s3-no-check-bucket
   rclone check "$COPIA_EXTERNA" "ensayo-recuperacion:$ENSAYO_RECUPERACION" --download
   ```

   Ejecutar cada comando sólo si el anterior terminó con código 0. No borrar el origen para simular la pérdida: la recuperación debe funcionar usando exclusivamente la copia externa. No usar `sync`, `delete` ni `purge`.
3. Restaurar el dump en otra base nueva con `rehearse_restore_upgrade.sh`. Configurar **sólo el entorno aislado** para usar el bucket de recuperación. Los blobs del constructor usan `service_name=test`: después de verificar base, bucket y credenciales, cambiar ese atributo a `cloudflare_r2` únicamente en esa copia sintética para probar lectura desde la aplicación. No basta con cambiar `ACTIVE_STORAGE_SERVICE`: las referencias existentes conservan su servicio.
4. Completar los controles de tamaño/checksum, permisos y apertura de la sección anterior. Conservar comprobantes pendientes y vínculos originales; recuperar archivos no debe cambiar ventas, pagos ni saldos. Registrar cantidad/bytes esperados y recuperados, cero faltantes/alterados, duración y responsable. Un cotejo fallido no se corrige borrando la referencia. La prueba queda pendiente hasta ejecutar y conservar esta evidencia.

## 12. Habilitación operativa del primer piloto

La instalación inicial y el primer despliegue en `rutahoy_production` se completaron el 27/12/2026. Cada actualización requiere autorización separada, con SHA, ventana y recuperación definidos.

### Elegir instalación nueva o actualización

| Situación confirmada por el responsable | Procedimiento |
| --- | --- |
| Instalación nueva, sin datos reales en ningún VPS/contenedor anterior | Secciones 1–3: Ubuntu 24.04 o 26.04, setup y entorno; confirmar base vacía antes de `data_state_verified`. Ensayos sintéticos de base y R2, deploy del SHA aprobado y alta de empresa vacía. No ejecutar seeds ni crear demo en la cuenta real. |
| Instalación con datos reales, aunque el VPS destino esté vacío | Secciones 4–6: inventario de bases y archivos, backup real autorizado fuera del VPS, ensayo aislado de actualización y recuperación R2; revisar `20261226121200` y horarios. Si hay cuatro bases antiguas, aplicar sección 5 antes de marcar consolidación. Ventana sin escrituras y colas de teléfonos identificadas. No reinstalar, crear marcadores de revisión ni restaurar sobre datos existentes para saltar controles. |

### Inspección de infraestructura y comprobación posterior

Registrar fecha, operador, servidor y SHA; no copiar secretos ni datos personales a los informes. Los controles posteriores que escriben datos (job, geocodificación, foto) se realizan sólo tras autorizar esa fase y con datos sintéticos aislados de la empresa real.

| Control | Evidencia y condición para aprobar |
| --- | --- |
| Sistema operativo | `cat /etc/os-release` y `uname -m`: Ubuntu **24.04 o 26.04 LTS x86_64**, como exige `setup_server.sh`. Verificar la versión real antes de instalar y elegir los paquetes de esa distribución. |
| RAM, swap y disco | Usar comandos de recursos de sección 7. Swap 2 GB activo, ≥6 GB libres antes de setup y ≥1,5 GB antes de deploy, además de espacio para dump y crecimiento. Con 1 GB medir importación/ruta/sincronización: sin OOM, cola creciente ni swap sostenido; si falla, subir a 2 GB antes del piloto. |
| PostgreSQL | `pg_lsclusters`, servicio activo y `SELECT 1` por socket como `rutahoy`; versión 16 en 24.04 o 18 en 26.04, base correcta y sin exposición pública de 5432. No considerar suficiente el estado del servicio contenedor `postgresql` sin comprobar conexión. |
| Puma y jobs | `systemctl is-active rutahoy-web rutahoy-jobs`; `ss -lnt` muestra Puma en `127.0.0.1:3000`. Después del deploy autorizado: `/up` local y job real confirmado según sección 7; revisar fallidos y journal. |
| HTTPS/certificado | `curl --fail --show-error --silent https://app.rutahoy.com/up` sin `-k`; certificado válido para el dominio, DNS correcto, puertos 80/443 y Caddy activo. Verificar fecha de expiración y ausencia de errores ACME en journal; abrir desde Android usando datos móviles. |
| R2 | Bucket de evidencias privado, CORS del origen HTTPS y upload/download desde PWA; credenciales recuperables fuera del VPS. Ensayo sintético anterior aprobado. El bucket público de mapas no reemplaza al privado de evidencias. |
| Mapas y LocationIQ | Pruebas de PMTiles y «Buscar en el mapa» de sección 7: respuesta correcta sin 401/403/429 ni pin incorrecto; no mostrar API keys al registrar evidencia. |
| Backup externo | `systemctl list-timers rutahoy-backup.timer --all` y resultado/journal del último backup; dump realmente descargado desde fuera del VPS y restaurado. Copia de objetos separada y ensayada. Para el piloto el respaldo externo es obligatorio, aunque las variables R2 sean optativas para el script. Acordar pérdida máxima aceptable y horario; el timer diario no protege lo que sigue sólo en el teléfono. |
| Logs y servicios | `systemctl --failed`, journals acotados de web/jobs/Caddy/PostgreSQL/backup y consulta de fallidos de sección 7. Cero errores sin resolver que afecten el circuito. Revisar recursos y colas otra vez al finalizar el ensayo Android. |

La jornada Android y los criterios de continuar/detener están en [PILOT_CHECKLIST.md](PILOT_CHECKLIST.md). Registrar los resultados concretos en [PILOT_VALIDATION.md](PILOT_VALIDATION.md); no declarar verificado un control sólo por tener su procedimiento.
