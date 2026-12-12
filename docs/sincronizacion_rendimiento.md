# Descarga incremental y consistencia offline

`DriverWorkSnapshot.consistent_read` genera la descarga con PostgreSQL **REPEATABLE READ**. Todas las consultas y el HTML pertenecen al mismo estado confirmado de la planificación. No toma un lock exclusivo de empresa. Se vuelve a comprobar el usuario activo, rol, empresa y sesión dentro de la lectura. Una reasignación confirmada después de ese snapshot aparece en la siguiente comprobación; una operación contra el plan anterior sigue pasando por las verificaciones de autorización, revisión e idempotencia existentes y produce conflicto cuando corresponde.

`GET /repartidor/api/v1/work` conserva el protocolo versión 4 y el payload completo de clientes anteriores. Las operaciones, UUID, fotos, firmas y autorizaciones existentes no se migran ni se eliminan. Los bloqueos de escritura de confirmación, planificación y reasignación se conservan.

La revisión se calcula sobre filas ordenadas de hojas, visitas, ítems, clientes, pedidos, programaciones, publicación, datos de perfil, historia reciente y contador de avisos. Incluye altas, bajas y valores, no solo `MAX(updated_at)`: detecta también eliminaciones, reasignaciones y actualizaciones sin timestamp. Se vincula a la sesión y a la presentación del servidor. Un cambio de hora fuerza renovar los grants de 48 horas, aunque el plan no cambie.

El cliente conserva un ETag por cuenta en el store `meta` existente de IndexedDB. No cambia la versión de la base ni modifica operaciones pendientes. Envía `If-None-Match`; con revisión vigente, Rails responde **304**, sin serializar paquetes ni generar HTML. Devuelve cuenta, versión y un CSRF fresco en headers. El token queda solo en memoria. Cada comprobación requiere sesión válida: conocer un ETag no otorga acceso. Si faltan paquetes locales, el cliente solicita una descarga completa para recuperarlos. Al cambiar de cuenta, rechaza respuestas ajenas.

El HTML sigue usando las mismas vistas ERB. Las revisiones de visita utilizan las asociaciones precargadas y el dashboard reutiliza sus consultas dentro de la misma petición. No hay un segundo renderizador de la interfaz ni caché HTTP compartida de datos privados; se conserva `Cache-Control: no-store`. Las respuestas 304 se gestionan explícitamente en el cliente.

## Benchmark reproducible, exclusivamente local

```sh
# Recrea únicamente la base app_repartos_benchmark, nunca la principal/test.
docker compose exec -e RAILS_ENV=test -e CI=true -e RAILS_MAX_THREADS=55 \
  -e BENCHMARK_STOPS=30 -e BENCHMARK_REVISION=revision-a-medir web bin/benchmark-driver-work
# Repetir con BENCHMARK_STOPS=100 para hojas mayores.
```

La herramienta rechaza otros entornos, fuerza un nombre de base independiente y recrea allí el schema. Requiere que el usuario PostgreSQL local pueda crear esa base; no ejecutarla con credenciales ni red de producción. Genera 50 repartidores de una empresa y hojas de 30–100 paradas, un producto por parada. Simula olas de 5, 20 y 50 sesiones Rack independientes, incluyendo descarga inicial, actualización sin cambios y confirmación de visitas. Usa la API real y verifica las respuestas de sincronización.

Informa p50/p95, consultas por solicitud (sin hits de query cache), tiempo acumulado SQL, bytes de respuesta sin comprimir, RSS del proceso Ruby y un muestreo cada 20 ms de conexiones que esperan locks. Es un benchmark dentro del proceso Rack con PostgreSQL real, no una prueba HTTP de Puma, TLS, red móvil, compresión o balanceo. El GVL, pool de conexiones, caché del host y las otras aplicaciones del equipo afectan los resultados. No incluye archivos pesados ni permite inferir capacidad del VPS de 8 GB. Las escrituras siguen serializadas por empresa y deben medirse por separado de las lecturas. Repetir en un entorno equivalente al piloto antes de fijar límites comerciales.

La base queda local para inspección; se puede eliminar explícitamente con `dropdb app_repartos_benchmark` usando las credenciales del PostgreSQL de desarrollo. No borrar ni reutilizar las bases principales.

Referencias: [transacciones Rails](https://api.rubyonrails.org/classes/ActiveRecord/Transactions/ClassMethods.html), [aislamiento PostgreSQL 18](https://www.postgresql.org/docs/18/transaction-iso.html).

Las tablas de mediciones de noviembre de 2026 se conservan en Git y los datos originales en [30 paradas antes](benchmarks/driver-work-before.json), [30 paradas después](benchmarks/driver-work-after.json) y [100 paradas](benchmarks/driver-work-100.json). Son evidencia histórica de un equipo compartido, no resultados de la versión actual ni un SLA. Repetir el comando anterior en hardware y carga equivalentes al piloto antes de fijar límites comerciales.
