# RutaHoy

Monolito Rails **8.1.4.1**, Ruby **3.4.13**, PostgreSQL **18**, Hotwire (Turbo + Stimulus), Tailwind CSS y **Solid Queue**. Desarrollo con Docker Compose; producción preparada para un único VPS Hetzner con Docker, Kamal 2, Puma y Kamal Proxy. Sin Sidekiq, Redis ni servicios de optimización comerciales.

El flujo de [alta rápida de clientes, entregas y visitas recurrentes](docs/alta_rapida_rutahoy.md) está disponible en Planificar rutas.

El administrador se organiza en **Operaciones, Planificar rutas, Clientes, Productos y Flota**, con Configuración aparte. El [plan de carga](docs/administrador_rutahoy.md) suma cantidades solicitadas por producto y unidad para cada hoja. El MVP no incluye contabilidad, stock, costos, oportunidades automáticas ni comunicaciones comerciales. Las incidencias, comprobantes, auditoría y sincronización offline permanecen disponibles.

Para empezar con una flota pequeña, seguí [Cómo organizar mañana los repartos de una distribuidora con cinco camionetas](docs/guia_cinco_camionetas.md). El [escenario de piloto](docs/demo_piloto.md) contiene cinco repartidores, cinco vehículos y sesenta entregas sintéticas para preparar mañana.

Alcance del producto, cobertura AMBA, pasos para ofrecerlo en otras provincias y condiciones de uso: [Decisiones y limitaciones funcionales](docs/decisiones_y_limitaciones_funcionales.md).

Las decisiones sobre qué flujos se conservaron, simplificaron o reemplazaron están en [Decisiones de UX y arquitectura para el piloto](docs/decisiones_refactor_ux.md).

Los estados, el cumplimiento por producto, la reprogramación y la autoría de las visitas están documentados en [Entregas y auditoría](docs/entregas_y_auditoria.md).

## Desarrollo local

Requiere Docker Engine y Docker Compose. Desde esta carpeta:

```sh
docker compose up --build -d
```

Abrir **http://localhost:3006**. El servicio `setup` prepara las bases, carga datos de ejemplo en una instalación nueva y compila Tailwind antes de iniciar Rails y el worker. `css` recompila los estilos al editar. PostgreSQL y los jobs persisten en volúmenes; únicamente Rails publica un puerto, enlazado a localhost.

Cuentas de demostración, exclusivas del entorno de desarrollo:

El [escenario de piloto](docs/demo_piloto.md) se carga por separado con `docker compose exec -T web bin/rails demo:pilot`; usa una empresa aislada y puntos sintéticos claramente señalados.

| Empresa | Email | Contraseña |
| --- | --- | --- |
| Distribuidora Sur | `admin@repartos.test` | `Repartos-demo-2026` |
| Distribuidora Norte | `norte@repartos.test` | `Repartos-demo-2026` |

Cada cuenta ve su propio directorio. Para volver a ejecutar los seeds sin sobrescribir registros existentes:

```sh
docker compose exec web bin/rails db:seed
```

Comandos habituales:

```sh
docker compose logs -f web worker
docker compose exec web bin/rails console
docker compose exec web bin/rails db:migrate
docker compose exec web bin/rails test
docker compose exec web bin/rubocop
docker compose exec web bin/brakeman --no-pager
docker compose down
```

`docker compose down` conserva los datos. Agregar `--volumes` elimina las bases locales. Tras cambiar Gemfile/Gemfile.lock, reconstruir la imagen y actualizar el volumen de gems con `docker compose run --rm --no-deps setup bundle install` antes de iniciar los servicios.

## Integración continua

GitHub Actions ejecuta `bin/ci` en cada push y pull request: prepara ambas bases PostgreSQL 18, compila CSS y verifica Minitest, JavaScript, navegación offline con Chromium, RuboCop, Brakeman y las auditorías de gems, importmap y npm. Cualquier fallo deja el pipeline en rojo. Usa Ruby de `.ruby-version` (3.4.13), Node 24.19.0 y los lockfiles; no incluye deploy.

Para ejecutar las mismas comprobaciones localmente, incluidos el navegador y sus dependencias, sólo se necesita Docker Compose:

```sh
docker compose -f compose.ci.yml up --build --abort-on-container-exit --exit-code-from ci
```

El comando devuelve el código de salida de CI. El proyecto Compose `app_repartos_ci` usa PostgreSQL temporal, sin puertos públicos ni volúmenes compartidos con desarrollo. Después de revisar el resultado:

```sh
docker compose -f compose.ci.yml down --volumes --remove-orphans
```

Detalles de las comprobaciones, diagnóstico de fallos y ejecución sin contenedor: [CI](docs/ci.md).

## Funcionalidad inicial

- Inicio y cierre de sesión con el generador de autenticación de Rails.
- Empresas y usuarios con roles administrador, supervisor y repartidor. Cada usuario pertenece a una empresa; su email de acceso es único en el sistema.
- Listado de clientes en tarjetas, búsqueda por comercio/contacto/ciudad/teléfono, filtro por estado y paginación de 12 registros.
- Alta y edición con validación en servidor y consulta de los datos de un cliente. Modal accesible mediante Turbo Frames y un diálogo HTML nativo; las URLs también admiten acceso directo.
- Administradores y supervisores pueden administrar clientes. El rol repartidor tiene restringido el panel de clientes.

Las consultas y altas parten de `Current.company.customers`. La empresa se resuelve desde la sesión autenticada y no se acepta en los parámetros del formulario. Las claves foráneas y restricciones de estado/rol refuerzan la integridad en PostgreSQL. Los índices del directorio empiezan por `company_id`. Al agregar nuevas funciones, sus consultas, autorizaciones, streams y jobs también deben respetar la empresa; los jobs deben recibir un identificador explícito y no depender del contexto HTTP de `Current`.

El diseño usa `docs/mockups/dashboard_admin.html`. La interfaz del repartidor conserva `docs/mockups/pwa_repartidores.html` como referencia y ya permite trabajar offline con sincronización segura. Las métricas actuales muestran datos reales del directorio, sin simular repartos todavía inexistentes. La dirección corresponde al lugar de entrega del comercio, según el modelo de distribuidora del resumen técnico.

## Solid Queue

Corre como proceso independiente (`worker`, comando `bin/jobs`). Usa una base de jobs separada (`app_repartos_development_queue`) dentro del mismo servidor PostgreSQL. La base principal guarda los datos del negocio. `db:prepare` crea ambas; `db/queue_schema.rb`, `config/queue.yml` y `config/recurring.yml` definen la infraestructura de la cola. Los tests de comportamiento usan el adaptador de Active Job `test`.

## Producción con Kamal

El procedimiento oficial es Docker + Kamal 2.12, con PostgreSQL 18, worker Solid Queue, OSRM y Kamal Proxy en el mismo VPS. El registry local de Kamal mantiene privadas las imágenes sin contratar un registro. No se realizó un despliegue real: IP, dominio, usuario SSH y secretos deben aportarse para el servidor elegido.

La imagen `production` escucha en `0.0.0.0:3000`, compila assets y corre sin root. PostgreSQL y OSRM no publican puertos. Los adjuntos privados se conservan en un volumen del VPS; una instalación que ya usa R2 puede seleccionar explícitamente ese servicio, sin perder la integración existente.

Comprobaciones locales:

```sh
docker build --target production -t app-repartos-production:verify .
docker compose exec web bin/validate-deploy
```

Preparación de Ubuntu, secretos, primer despliegue, migraciones, actualización, rollback y restauración: [Producción con Kamal](docs/produccion_kamal.md). No hay dos procedimientos de producción: se retiraron las dependencias y plantillas anteriores de Capistrano.

## OSRM y optimización de una hoja existente

En `/admin/planificar-rutas`, cada borrador permite asignar chofer y salida, calcular el recorrido vial del **orden manual** con OSRM, pedir una propuesta de optimización y publicar explícitamente después de revisarla. Un cálculo manual se ejecuta en Solid Queue, no altera el orden ni publica, y solo aparece en Operaciones y PWA mientras su huella de paradas/mapa siga vigente. La PWA permite declarar inicio y fin de actividad sin GPS, incluso offline; administración recibe únicamente eventos sincronizados. El cierre en Operaciones reprograma lotes pendientes con auditoría y conserva intentos parciales/fallidos mediante nuevos pedidos vinculados. Aplicar migraciones y mantener activo el worker Solid Queue.

La planificación manual y la optimización individual con OSRM son el flujo del piloto. El asistente VROOM de distribución multivehículo permanece aislado como herramienta avanzada, sin enlace en el planificador cotidiano; Kamal lo deshabilita hasta configurar y verificar el servicio. Desde la tarjeta de un borrador, **Optimizar orden** solicita una propuesta en Solid Queue. Compara conducción vial, distancia, atención, espera, horarios y restricciones. Publicar el orden propuesto cambia posiciones mediante `DeliveryRunReorderer`; una propuesta desactualizada no se aplica.

La publicación cotidiana exige una confirmación explícita después de revisar la hoja. Una propuesta o borrador abandonado no aparece en la PWA. Las matrices viales, soluciones y trazados se reutilizan por empresa y versión de mapa; modificar las entradas relevantes invalida la revisión. También se puede publicar expresamente el orden manual, sin mostrar distancias ficticias cuando OSRM no esté disponible. El endpoint heredado de confirmación en segundo plano también exige una huella vigente de revisión.

Planificar rutas recibe avisos de Action Cable por empresa y comprueba versiones cada 15 segundos si se pierde la conexión de Cable. Conserva filtros, selecciones aún disponibles, paneles y vista del mapa; avisa cuando otro administrativo asigna un pedido seleccionado. Si se está editando una hoja, anuncia la nueva versión y espera a que se guarde o descarte el formulario antes de reemplazarlo. El alta rápida calcula y muestra la primera entrega semanal válida desde la fecha de inicio elegida.

La barra de ocho fechas usa conteos del servidor incluidos en la versión del planificador; solo se reemplaza cuando sus cifras cambian, conservando el desplazamiento horizontal incluso mientras se edita una hoja. Agregar, quitar o reordenar pedidos y paradas avanza `delivery_runs.updated_at`, que es la revisión de edición del borrador. `assignment_version`, `vehicle_version`, la huella de geometría OSRM y la clave de revisión de publicación siguen siendo conceptos separados: cambiar el nombre, repartidor o vehículo no invalida el trazado vial por sí solo. Si la primera fecha de una recurrencia permanece igual, el alta rápida conserva la hoja elegida; si cambia, solicita una nueva elección y el servidor comprueba fecha y revisión antes de guardar.

Preparación explícita del mapa AMBA (primera vez):

```sh
bin/routing download
bin/routing prepare
# El comando anterior imprime VERSION; usar ese valor en el siguiente comando.
bin/routing activate VERSION
docker compose --profile routing up -d osrm web worker css
bin/test-osrm
docker compose exec web bin/rails db:seed
```

Los seeds agregan escenarios **Demo OSRM** sin reemplazar datos existentes. OSRM nunca descarga/procesa mapas durante `docker compose up`, ni bloquea el arranque del panel. Sin OSRM, los cálculos fallan con un mensaje recuperable y la planificación manual sigue disponible.

Documentación de mapas, algoritmo, límites, configuración, tests reales y benchmarks: [OSRM y optimización](docs/osrm.md).

El [administrador de RutaHoy](docs/administrador_rutahoy.md) resume los flujos y límites actuales. El [planificador diario](docs/planificador.md) reúne pedidos sin ruta, mapa Leaflet y todas las hojas de la fecha en `/admin/planificar-rutas`. El [Centro de operaciones](docs/centro_operaciones.md) reúne hojas, paradas, riesgo, transferencias y mapa Leaflet en `/admin/operaciones`; documenta el endpoint interno, GPS consentido, cierre y configuración de teselas OSM autohospedadas.

## Direcciones y coordenadas

El alta y la edición incluyen búsqueda de direcciones con **Photon**, mapa **Leaflet 1.9.4** sobre OpenStreetMap y un marcador ajustable con clic o arrastre. La selección completa dirección y ciudad; conserva el nombre del comercio si ya fue ingresado. Las búsquedas se ejecutan desde el navegador después de 350 ms y 3 caracteres, priorizando el centro del mapa y limitando resultados a Argentina y Uruguay, como en el ejemplo suministrado. No se envían teléfono, email ni identificadores de empresa a Photon. Las respuestas antiguas se descartan y las búsquedas tienen cancelación y timeout.

Las coordenadas `latitude` y `longitude` se guardan en PostgreSQL con 7 decimales. Son obligatorias al guardar desde el alta o la edición, y se pueden ingresar directamente si no se encuentra la dirección o el servicio no responde. El detalle muestra el punto guardado y ofrece acceso a la edición. Cambiar la dirección o ciudad invalida el punto anterior: hay que ubicarlo de nuevo o confirmarlo en el mapa. La validación del servidor también impide reutilizar un punto sin confirmar al cambiar una dirección.

La migración preserva los clientes existentes con ambas coordenadas vacías, sin inventarles una ubicación. Se muestran como “Ubicación pendiente” hasta completarlos al editar. Los seeds conservan ese comportamiento. El contexto de validación `:geocoded` se exige en ambas acciones de guardado del panel; el modelo y PostgreSQL validan siempre el par y sus rangos. El campo transitorio `location_confirmed` registra una confirmación explícita en el formulario cuando el texto cambió pero el punto es el mismo; no es una columna ni sustituye los controles de empresa y rol.

Para aplicar el cambio en una instalación existente:

```sh
docker compose exec web bin/rails db:migrate
```

Leaflet y su CSS se sirven localmente desde el proyecto, con su licencia en `vendor/javascript/leaflet.LICENSE`. Photon y las imágenes del mapa requieren conexión. `PHOTON_URL` y `OSM_TILES_URL` permiten apuntar a instancias propias (reiniciar/recrear los servicios tras cambiar variables). Valores predeterminados: `https://photon.komoot.io/api/` y `https://tile.openstreetmap.org/{z}/{x}/{y}.png`.

La integración usa el [API de Photon](https://github.com/komoot/photon/blob/master/docs/api-v1.md), cuyo [servidor público](https://github.com/komoot/photon#demo-server) no garantiza disponibilidad y puede limitar uso intensivo. El mapa conserva la atribución de OpenStreetMap y utiliza la caché normal del navegador, sin descargas anticipadas ni almacenamiento offline de tiles; ver la [política de tiles](https://operations.osmfoundation.org/policies/tiles/). Los datos de reparto offline se gestionan de forma independiente mediante IndexedDB; los mapas públicos no se precachean.

## PWA offline del repartidor

En `/repartidor`, iniciar sesión con conexión y esperar **Datos descargados** y **Acceso offline preparado**. Las visitas se guardan primero en el dispositivo tanto online como offline, sobreviven al cierre y reapertura de la PWA y se sincronizan al abrir, recuperar conectividad, volver al primer plano o pulsar **Sincronizar ahora**. Requiere HTTPS o localhost.

La cola usa UUID e IndexedDB separado por empresa/usuario. Rails procesa cada UUID de forma atómica e idempotente. Las descargas firmadas permiten sincronizar hasta 48 horas después, incluso al día siguiente; una reasignación, cambio de planificación, visita ya registrada o descarga vencida produce un conflicto conservado. Administración lo revisa en **Sincronizaciones**. El GPS es voluntario, apagado por defecto y solo funciona con la PWA visible; no hay sincronización garantizada con la app cerrada.

El Service Worker sólo cachea recursos públicos y el shell. Los datos privados, presentaciones de hojas y operaciones están en IndexedDB; no se borran al actualizar ni al cerrar sesión. Con registros pendientes se avisa antes de salir. El navegador puede revocar almacenamiento: revisar/sincronizar o exportar registros antes de borrar datos del sitio.

Arquitectura, API, política de conflictos, comandos de tests y pruebas manuales pendientes de Android y Safari/iPhone: [PWA offline](docs/pwa_offline.md). Se verifica automáticamente con Rails, JavaScript y Chromium; eso no valida todavía dispositivos físicos ni iOS.

## Preparación del piloto comercial

### Importación de operación

En **Importar operación**, descargá la plantilla y cargá un CSV o XLSX de hasta 50.000 filas. Los códigos de cliente, referencias y orden de visita son opcionales. Si un cliente tiene dos pedidos del mismo tipo y fecha, asignales referencias distintas para que el sistema pueda separarlos sin adivinar. El sistema analiza los grupos y muestra primero conflictos y excepciones; revisá los detalles, corregí filas o grupos y descargá el CSV de errores. **Confirmar grupos válidos** guarda sólo los grupos listos. Un grupo con la misma identidad y otro contenido queda en conflicto: el pedido o programación anterior se conserva. Los resultados se pueden filtrar y paginar. Las direcciones sin verificación confiable no entran a la optimización; desde la ficha del cliente se pueden revisar candidatos y ajustar el marcador.

La tarea de mantenimiento reanuda importaciones detenidas tras un reinicio. `GEOREF_BATCH_SIZE` ajusta el lote (predeterminado 100) y `OSRM_MAX_SNAP_METERS` limita la distancia entre el punto elegido y la calle transitable (predeterminado 250 m). Una medición puntual del endpoint público de Georef v2 con direcciones de prueba únicas obtuvo: 25 direcciones en 1,045 s; 100 en 1,409 s; 250 en 2,725 s (HTTP 200 y todos los resultados presentes). El rendimiento y las cuotas pueden variar, por lo que el lote sigue configurable. Para medir localmente el flujo completo con geocodificadores simulados y bases de prueba aisladas:

```sh
docker compose exec -T -e BENCHMARK_IMPORT=1 web bin/rails test test/performance/operation_import_benchmark_test.rb
```

El benchmark imprime `IMPORT_BENCHMARK` con tiempos, consultas SQL, memoria y llamadas simuladas. No mide la latencia real ni la cuota de Georef o Photon; probá cambios de lote contra el proveedor bajo su cuota antes de subir el valor en producción.

- [Importación de clientes Excel/CSV](docs/importacion_clientes.md): código externo por empresa, mapeo libre, geocodificación asíncrona, provincia obligatoria, revisión y confirmación idempotente. Teléfono y coordenadas opcionales en la importación; ubicación pendiente hasta completarla.
- [GPS opcional](docs/gps_opcional.md): consentimiento explícito, revocación durable, primer plano y retención; sin recorridos históricos.
- [Sincronización y mediciones](docs/sincronizacion_rendimiento.md): lectura consistente sin lock de empresa y ETag/304 sin regenerar HTML.
- [Backups R2 cifrados y recuperación](docs/backups_r2.md): instalación, timers, alertas y restauración aislada; requiere configurar y verificar la cuenta real.
- [Pruebas físicas pendientes](docs/pruebas_dispositivos_piloto.md): Android, Safari e iPhone instalado.
- [Informe y checklist comercial](docs/piloto_comercial.md): implementado, evidencia de tests y verificaciones reales pendientes.

Los tests de integridad de backups y ShellCheck están en CI. `bin/test-backups` verifica además age/rclone y PostgreSQL reales con datos y remotes locales desechables; necesita las herramientas del host descritas en la documentación y no utiliza producción.

## Importación inteligente de clientes

Asistente CSV/XLSX con mapeo libre y lectura/geocodificación/alta en Solid Queue. Prioriza Georef, complementa con Photon y opcionalmente interpreta direcciones con Gemini Flash-Lite. Incluye revisión en Leaflet, estados de precisión, caché por empresa, cuotas e idempotencia. Las ubicaciones pendientes quedan excluidas de OSRM/VROOM.

Ver [uso, configuración, arquitectura y pruebas](docs/importacion_clientes.md). Hay [cuatro planillas de ejemplo](docs/ejemplos/clientes/), incluida una de 2.000 filas. Aplicar migraciones y reiniciar web/worker; Gemini está deshabilitado de forma predeterminada.
