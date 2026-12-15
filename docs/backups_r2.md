# Backups R2: referencia histórica y formatos

La guía operativa vigente de configuración de R2, copias, verificación y recuperación está en [produccion_ubuntu.md](produccion_ubuntu.md). El backup diario usa age y rclone con clave pública en el VPS, privada fuera de él, checksum del archivo remoto, catálogo de adjuntos y timer a las 03:20 de Buenos Aires.

El formato **3** contiene `primary.dump` con negocio y Solid Queue en el mismo snapshot, `files.tar.gz`, `blobs.csv`, `primary-counts.json`, `files.json`, `manifest.json` y `SHA256SUMS`. El formato no contiene `queue.dump`. Los adjuntos se comprueban por tamaño y checksum contra el catálogo de la misma transacción que el dump. La copia de archivos no es atómica con PostgreSQL mientras hay escrituras; el deploy detiene web y workers antes de la copia previa.

Los formatos **1/2**, creados cuando la cola estaba separada, todavía pueden verificarse en una máquina aislada mediante `bin/verify-backup`; el formato 1 se convierte explícitamente con `--upgrade-legacy`. Restaurar una copia antigua en **dos bases descartables** y usar la transición única documentada en la guía nueva. `bin/vps-restore` no importa una copia de dos bases directamente en la base unificada.

El remoto R2 debe ser un bucket privado sin dominio público, con token limitado a Object Read & Write para el prefijo de backups. Si Active Storage usa R2, configurar `BACKUP_MEDIA_REMOTE` con un token separado de solo lectura para copiar y verificar los objetos referenciados. La clave privada age se conserva en dos sitios fuera del VPS. Probar la recuperación en un destino descartable antes de confiar en el procedimiento.
