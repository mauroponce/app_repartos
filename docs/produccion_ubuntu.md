# Producción RutaHoy: Ubuntu, un VPS y un comando

La operación diaria es `rutahoy-deploy`, ejecutado por SSH como `deploy` desde cualquier directorio y sin argumentos. Publica el SHA actual de `main` de `git@github.com:mauroponce/app_repartos.git`. Este repositorio no configura un servidor real ni hace push. Docker Compose continúa siendo exclusivo de desarrollo y CI.

## Primera instalación

Usar Ubuntu 24.04 LTS **x86_64** en un VPS nuevo. Apuntar `app.rutahoy.com` al VPS (A y, si existe, AAAA) antes del primer deploy. En el firewall de Hetzner permitir 80/443 públicos y SSH solo desde la IP administradora. Hacer la preparación inicial desde una cuenta administradora con `sudo` y clave SSH comprobada; `deploy` tendrá permisos acotados. Si el VPS entrega solo `root`, crear primero una cuenta administradora, asignarle contraseña para `sudo`, copiar su clave pública y probar otra sesión SSH y `sudo -v` antes de seguir:

```bash
# Solo en el primer acceso root, si todavía no existe una cuenta administradora:
adduser rutahoy-admin
usermod -aG sudo rutahoy-admin
install -d -m 700 -o rutahoy-admin -g rutahoy-admin /home/rutahoy-admin/.ssh
echo 'TU_CLAVE_PUBLICA_SSH' > /home/rutahoy-admin/.ssh/authorized_keys
chown rutahoy-admin:rutahoy-admin /home/rutahoy-admin/.ssh/authorized_keys
chmod 600 /home/rutahoy-admin/.ssh/authorized_keys
# Desde otra terminal: ssh rutahoy-admin@IP_DEL_VPS y sudo -v.
```

Preparar la clave de acceso de `deploy`, comprobar una segunda sesión y conservar la primera abierta durante la instalación. El paquete de bootstrap debe salir de un checkout **revisado** en la computadora local; el instalador root no ejecuta código descargado por Git.

```bash
# En la computadora local, desde la raíz del repositorio:
tar -czf /tmp/rutahoy-bootstrap.tar.gz .ruby-version bin/prepare-vps bin/rutahoy-deploy bin/rutahoy-maintenance bin/rutahoy-predeploy-backup bin/merge-queue-database bin/install-osrm-native bin/install-backups bin/vps-backup bin/vps-restore bin/verify-backup bin/backup-remote bin/check-backup bin/backup-alert lib/backup config/backup config/production
scp /tmp/rutahoy-bootstrap.tar.gz ADMIN@IP_DEL_VPS:/tmp/

# En el VPS, como ADMIN con sudo. Pegar la clave pública de SSH ya probada:
sudo useradd --create-home --shell /bin/bash deploy
sudo install -d -m 700 -o deploy -g deploy /home/deploy/.ssh
echo 'TU_CLAVE_PUBLICA_SSH' | sudo tee /home/deploy/.ssh/authorized_keys >/dev/null
sudo chown deploy:deploy /home/deploy/.ssh/authorized_keys
sudo chmod 600 /home/deploy/.ssh/authorized_keys
mkdir -p ~/rutahoy-bootstrap
tar -xzf /tmp/rutahoy-bootstrap.tar.gz -C ~/rutahoy-bootstrap
# Abrir otra sesión SSH como deploy antes de activar UFW.
sudo SSH_ALLOW_CIDR=TU_IP/32 RUTAHOY_APP_HOST=app.rutahoy.com bash ~/rutahoy-bootstrap/bin/prepare-vps
```

El instalador instala PostgreSQL 18 nativo, Caddy, Ruby 3.4.13 y Bundler 2.6.2, compila OSRM v6.0.0 como usuario `deploy`, y prepara las unidades systemd. Crea una sola vez el rol `repartos` sin privilegios administrativos y la base `app_repartos_production`; una ejecución repetida conserva el password, `SECRET_KEY_BASE` y los datos. No inicia Rails antes de configurar Git y R2. Los secretos de Rails quedan en `/etc/rutahoy/rails.env`, legible solo por root y `deploy`. Comprobar que `DATABASE_URL`, `APP_HOST`, `OSM_TILES_URL` y cualquier SMTP/servicio opcional estén correctos allí. No guardar secretos en el repositorio ni en las versiones.

El pool predeterminado de cinco conexiones por proceso cubre los cinco hilos Puma y los trabajadores de Solid Queue (dos, uno y uno por proceso); `JOB_CONCURRENCY=1` y `WEB_CONCURRENCY=1` limitan el arranque inicial. Medir conexiones reales antes de subir concurrencia. Las tareas recurrentes de `config/recurring.yml` y los límites `limits_concurrency` siguen a cargo de Solid Queue.

Crear una **deploy key de solo lectura** para este repositorio privado y añadir su clave pública en GitHub. Configurar `~deploy/.ssh/config` con `IdentityFile ~/.ssh/rutahoy_github`, `IdentitiesOnly yes` y `StrictHostKeyChecking yes`. Comparar la huella de `github.com` con la [publicada por GitHub](https://docs.github.com/en/authentication/keeping-your-account-and-data-secure/githubs-ssh-key-fingerprints) antes de completar `known_hosts`; verificar `ssh -T git@github.com`. No usar una clave con escritura ni desactivar la verificación de host.

```bash
# En el VPS, como deploy:
ssh-keygen -t ed25519 -f ~/.ssh/rutahoy_github -C rutahoy-deploy-readonly
cat ~/.ssh/rutahoy_github.pub  # registrar esta pública como deploy key sin Allow write access
ssh-keyscan -t ed25519 github.com > /tmp/github-known-hosts
ssh-keygen -lf /tmp/github-known-hosts  # comparar con la huella oficial antes de copiar
cat /tmp/github-known-hosts >> ~/.ssh/known_hosts
chmod 600 ~/.ssh/known_hosts
```

Como ADMIN, configurar R2 y la clave **pública** age antes de una actualización con datos. La privada se guarda fuera del VPS en dos ubicaciones protegidas. La copia de ejemplo no contiene valores reales:

```bash
sudo install -m 600 /usr/local/lib/app-repartos/config/backup/backup.env.example /etc/app-repartos/backup.env
sudo install -m 600 /usr/local/lib/app-repartos/config/backup/rclone.conf.example /etc/app-repartos/rclone.conf
sudoedit /etc/app-repartos/backup.env
sudoedit /etc/app-repartos/rclone.conf
```

Definir `AGE_RECIPIENT`, `RCLONE_CONFIG` y `BACKUP_RCLONE_REMOTE`. Después del primer deploy, ejecutar como ADMIN `sudo systemctl start app-repartos-backup.service` y `sudo systemctl enable --now app-repartos-backup.timer app-repartos-backup-check.timer`; revisar en `/var/backups/app-repartos/last-external.json` el éxito de la copia. La [configuración de R2](backups_r2.md) describe permisos y restauración. El timer corre a las 03:20 de Buenos Aires. Cada copia nueva contiene un solo `primary.dump` con negocio y `solid_queue_*`, adjuntos privados, catálogo y checksums; el formato 3 no requiere `queue.dump`. La verificación aislada puede usar Docker en otra máquina.

Para el primer deploy con base vacía, `main` debe contener la migración de base unificada. El comando obtiene el SHA remoto, prepara gems y assets antes del corte, aplica `db:prepare` una vez, verifica `/up` y el heartbeat nuevo de Solid Queue, y conserva el release anterior. No carga seeds demo.

```bash
rutahoy-deploy
sudo journalctl -u rutahoy-web.service -u rutahoy-jobs.service -n 100 --no-pager
curl -fsSI https://app.rutahoy.com/up
```

Crear la cuenta interna por separado, una sola vez: cargar `PLATFORM_ADMIN_NAME`, `PLATFORM_ADMIN_EMAIL` y `PLATFORM_ADMIN_PASSWORD` en un entorno privado temporal, luego ejecutar como `deploy`:

```bash
cd /srv/rutahoy/current
set -a; source /etc/rutahoy/rails.env; set +a
export PATH=/srv/rutahoy/shared/ruby/3.4.13/bin:$PATH
export BUNDLE_PATH=/srv/rutahoy/shared/bundle BUNDLE_WITHOUT=development:test
RAILS_ENV=production bin/rails platform:bootstrap
```

Eliminar las variables de plataforma del shell. No usar `db:seed`. En una transición desde Kamal, copiar el `SECRET_KEY_BASE` anterior y las variables reales (SMTP, OSM, importaciones y servicios opcionales) al archivo privado antes de iniciar la aplicación; no adoptar el secreto recién generado por el instalador para datos preexistentes.

## Mapa y OSRM

Preparar el mapa con `bin/routing download`, `bin/routing prepare` y `bin/routing activate VERSION` en la computadora de desarrollo con Docker; verificar versión, checksum y cobertura según [OSRM](osrm.md). Transferir el release completo a `/srv/rutahoy/shared/storage/routing/releases/`, ajustar el enlace `current` y activar el servicio nativo. El binario v6.0.0 usa MLD, `--mmap=true`, loopback y tablas de hasta 101 puntos. El deploy habitual no recompila mapas ni reinicia OSRM.

```bash
rsync -a storage/routing/releases/ deploy@IP_DEL_VPS:/srv/rutahoy/shared/storage/routing/releases/
rsync -a storage/routing/current deploy@IP_DEL_VPS:/srv/rutahoy/shared/storage/routing/
ssh ADMIN@IP_DEL_VPS 'sudo systemctl start rutahoy-osrm.service && curl -fsS http://127.0.0.1:5000/nearest/v1/driving/-58.3816,-34.6037'
```

Si falta el mapa o falla OSRM, se conserva planificación manual; revisar `journalctl -u rutahoy-osrm.service`. Para cambiar mapa, detener jobs, activar el nuevo enlace y reiniciar **solo** OSRM; comprobar el endpoint antes de reanudar jobs. `storage/files` y `storage/routing` son directorios persistentes fuera de los releases. Los mapas y secretos se respaldan por separado.

## Actualización y recuperación

```bash
ssh deploy@IP_DEL_VPS
rutahoy-deploy
sudo journalctl -u rutahoy-web.service -u rutahoy-jobs.service -f
```

`rutahoy-deploy` usa `flock`; un segundo intento falla sin intervenir. Si Git o la compilación fallan, la versión activa sigue sirviendo. Si falla antes de migrar, recupera web/jobs anteriores. Si una migración pudo comenzar, mantiene HTTP 503 sin caché y jobs detenidos; **no** revierte schema ni datos. Inspeccionar `/srv/rutahoy/shared/deploy.state`, `journalctl` y `db:migrate:status`. Comprobar compatibilidad del schema antes de volver al código anterior. Una caída de SSH deja ese estado durable: entrar de nuevo y diagnosticar; no borrar el archivo a ciegas.

La versión previa está en `/srv/rutahoy/previous`. Si el schema sigue compatible, recuperación manual de código:

```bash
sudo /usr/local/sbin/rutahoy-maintenance on
sudo systemctl stop rutahoy-jobs.service
sudo systemctl stop rutahoy-web.service
ln -sfn "$(readlink -f /srv/rutahoy/previous)" /srv/rutahoy/.current-recover
mv -Tf /srv/rutahoy/.current-recover /srv/rutahoy/current
sudo systemctl start rutahoy-web.service
sudo systemctl start rutahoy-jobs.service
curl -fsS http://127.0.0.1:3000/up
sudo /usr/local/sbin/rutahoy-maintenance off
```

No ejecutar ese rollback tras una migración incompatible. Para recuperar datos desde cero, instalar Ubuntu, recuperar `/etc/rutahoy/rails.env`, mapa y la clave privada age **en una máquina separada**. Allí descargar y verificar el archivo cifrado con `bin/verify-backup`, preparar el directorio descifrado con `bin/backup-remote prepare` y transferirlo temporalmente por SSH al VPS con permisos 0700. Con Caddy en mantenimiento y ambos servicios detenidos, ejecutar `RESTORE_MAINTENANCE=1 RESTORE_CONFIRM=app_repartos_production sudo -E /usr/local/sbin/app-repartos-restore /RUTA_PRIVADA/backup-preparado`. El comando verifica, conserva una copia cifrada previa si existe una base poblada, restaura una sola base, revoca sesiones y GPS, y conserva el directorio de adjuntos anterior. Verificar conteos, adjuntos y trabajos antes de abrir tráfico; eliminar el directorio descifrado.

Una instalación vieja con `app_repartos_production_queue` requiere una transición **separada** antes del primer deploy unificado. Detener escrituras y workers antiguos, respaldar y verificar ambas bases y adjuntos con el formato 2, y restaurarlas en PostgreSQL 18 nativo. Copiar también los adjuntos privados a `/srv/rutahoy/shared/storage/files` y conservar sus permisos de `deploy`. La base nueva creada por `prepare-vps` debe seguir vacía; este procedimiento se detiene si ya tiene tablas. En una máquina aislada, descifrar y verificar el formato 2 con `bin/verify-backup`, transferir temporalmente `primary.dump` y `queue.dump` al VPS con permisos 0700 y, como ADMIN:

```bash
sudo /usr/local/sbin/rutahoy-maintenance on
sudo systemctl stop rutahoy-jobs.service
sudo systemctl stop rutahoy-web.service
test "$(sudo -u postgres psql -X -qAt -d app_repartos_production -c "SELECT count(*) FROM pg_tables WHERE schemaname='public'")" = 0 || { echo 'La base destino no está vacía'; exit 1; }
sudo -u postgres dropdb app_repartos_production
sudo -u postgres createdb -O repartos app_repartos_production
sudo -u postgres createdb -O repartos app_repartos_production_queue
sudo -u postgres pg_restore --exit-on-error --no-owner --no-acl --role=repartos -d app_repartos_production /RUTA_PRIVADA/primary.dump
sudo -u postgres pg_restore --exit-on-error --no-owner --no-acl --role=repartos -d app_repartos_production_queue /RUTA_PRIVADA/queue.dump
```

Preparar una copia temporal del commit de `main` como usuario `deploy`, instalar gems congeladas y ejecutar `RAILS_ENV=production bin/rails db:prepare` contra la base principal para crear las tablas vacías de Solid Queue. Esta es una operación única; no se repite en deploys diarios. Verificar que la fuente aún tenga todos los pendientes/programados y que no haya trabajos reclamados. Ejecutar la herramienta de transición con su confirmación explícita. El script exige cero conexiones de clientes, compara columnas e índices, crea y verifica un respaldo cifrado de ambas bases y adjuntos en R2, copia solo tablas `solid_queue_*` sin procesos obsoletos ni `schema_migrations`, compara recuentos, IDs y secuencias, y conserva la base fuente. Si hay reclamados, divergencia o un error, detenerse y reconciliar efectos antes de reanudar. Solo tras el marcador `transition-complete` ejecutar `rutahoy-deploy`. Los backups de formato 1/2 siguen verificables por `bin/verify-backup` en un equipo aislado y se restauran a dos bases para esta transición.

```bash
# Solo para esa transición, tras restaurar y verificar las dos bases antiguas.
# Ejecutar como deploy; no usar el checkout de una versión que no sea main.
git clone --depth 1 --branch main git@github.com:mauroponce/app_repartos.git /srv/rutahoy/transition-work
cd /srv/rutahoy/transition-work
set -a; source /etc/rutahoy/rails.env; set +a
export PATH=/srv/rutahoy/shared/ruby/3.4.13/bin:$PATH
export BUNDLE_PATH=/srv/rutahoy/shared/bundle BUNDLE_WITHOUT=development:test BUNDLE_FROZEN=true
bundle check || bundle install --jobs 4
RAILS_ENV=production bin/rails db:prepare
RAILS_ENV=production bin/rails db:abort_if_pending_migrations
sudo /usr/local/sbin/rutahoy-maintenance on
sudo /usr/local/sbin/rutahoy-merge-queue-database merge-app_repartos_production_queue
rutahoy-deploy
```

La creación/restauración de la base antigua de cola es una tarea administrativa única; `prepare-vps` crea solo la base nueva. Restaurar el dump antiguo en `app_repartos_production_queue` bajo el rol `repartos`, sin importar `schema_migrations` de esa base a la principal. El script no borra la fuente ni las copias previas. El primer `rutahoy-deploy` con datos ya migrados crea otra copia cifrada antes del corte y la etiqueta con el SHA objetivo, ya que todavía no existe un release anterior. Eliminar `transition-work` solo después de comprobar web, trabajos y archivos restaurados.

**Pendiente de validación real:** DNS, HTTPS, SSH, compilación OSRM en el VPS concreto, R2 remoto y una restauración externa. Las pruebas locales verifican scripts, migraciones y dumps descartables; no certifican un deploy productivo.
