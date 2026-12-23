# Auditoría previa a demos y pilotos — RutaHoy

> **Informe histórico:** refleja el estado observado al momento de la auditoría; sus hallazgos no describen necesariamente el estado actual. Consultá el [seguimiento actualizado](plan_pre_piloto.md) y la [visión vigente](product-vision.md).

**Fecha:** 20/12/2026. **Alcance:** repositorio local, pruebas en PostgreSQL de test, configuración de despliegue y landing pública `https://rutahoy.com` consultada hoy. No se accedió a cuentas ni datos de producción. Las afirmaciones sobre producción, dispositivos reales y proveedores externos quedan expresamente sin verificar.

## 1. Resumen ejecutivo

**Veredicto:** hay un producto demostrable para un recorrido guiado con datos ficticios, pero **no está listo para prometer la operación completa de una distribuidora de 5 vehículos y 100–150 entregas diarias**. La principal brecha funcional es que se importan *clientes*, no las entregas del día. Hay además riesgos comprobados de asociación equivocada de clientes, pines incorrectos, sobrescritura de cierres y exposición de datos offline entre usuarios que comparten navegador. El repositorio configura versiones con avisos de seguridad vigentes; falta verificar las versiones efectivamente desplegadas. No encontré evidencia de backup restaurado con éxito.

Conviene **agendar demos desde ahora** y mostrar un flujo acotado, sin afirmar que la planilla diaria o la operación offline ya están validadas en celulares reales. El primer piloto debería empezar con **1–2 vehículos y acompañamiento personal**, después de cerrar los P0 correspondientes. Resolver responsablemente todos los P0 para el escenario de 5 vehículos puede exceder las 2–3 jornadas adicionales propuestas.

**Tres cambios de mayor impacto:** (1) entrada simple, repetible y reconciliable de entregas diarias; (2) integridad de datos de clientes, pines y cierres; (3) seguridad de la PWA y del entorno desplegado. Una demo aislada puede prepararse antes de esos cambios; un piloto con datos reales, no.

## 2. Estado actual y evidencia de verificación

| Capacidad | Estado observado | Límite relevante |
| --- | --- | --- |
| Empresa, administradores, repartidores y vehículos | Implementado: superadmin crea empresa y admin; admin gestiona choferes, vehículos y configuración (`config/routes.rb:16-25,95-113`). | No hay planes, prueba de 30 días ni autoservicio de admin/recuperación de contraseña (`db/schema.rb:45-67,446-484`). Para tres pilotos puede mantenerse un registro manual. |
| Padrón y recurrencia | Alta, edición, búsqueda, semanal/quincenal, horarios, ubicación manual (`app/controllers/admin/customers_controller.rb`, `app/models/customer_schedule.rb`). | Buscar recurrentes con texto referencia la columna eliminada `customers.code` y falla (`app/controllers/admin/recurring_controller.rb:22-26`; `db/schema.rb:141-177`). |
| Importación de clientes | XLSX de primera hoja, alias de encabezados, job Gemini/LocationIQ, revisión y confirmación transaccional (`app/controllers/admin/customer_imports_controller.rb`, `app/jobs/customer_import_process_job.rb`, `app/services/imports/commit_import.rb`). | No importa pedidos/paradas; no preserva código externo; falla ante encabezados reales como «Chofer Habitual»; recuperación y revisión de cientos de filas son débiles. |
| Planificación | Materialización idempotente de recurrencias, alta de parada, asignación, reordenamiento, ausencias, optimización heurística y publicación (`app/controllers/admin/planning_controller.rb`, `app/controllers/admin/stops_controller.rb`, `app/services/routing/`). | Algunas mutaciones admiten cierres previos o fechas cruzadas; permite publicar visitas sin ubicación navegable. |
| Calle | PWA muestra ruta, cliente, remito, navegación externa, cierre, cobro y evidencia; sincronización por UUID (`app/controllers/driver/`, `app/javascript/controllers/driver_pwa_controller.js`). | El UUID evita repetir *la misma operación*, pero no protege contra un nuevo cierre del mismo stop; cache local compartida por cuentas; rechazo 422 descarta la operación pendiente. |
| Incidencias y resultados | Admin registra causas, parciales, incidencias y reprogramaciones; seguimiento con Turbo Streams e historial (`app/controllers/admin/incidents_controller.rb`, `app/controllers/admin/tracking_controller.rb`, `app/controllers/admin/history_controller.rb`). | Chofer sólo reporta `delivered`, `not_delivered` o `rescheduled`; parcial e incidencia detallada requieren admin. Historial resume como máximo 100 rutas. |

**Pruebas:** 37 casos críticos ejecutados inicialmente: 5 fallos; otros 30 casos: 9 fallos. Había datos preexistentes en `rutahoy_test` (4.037 localidades, 2 empresas y 200 clientes), por lo que ese resultado no representa una suite aislada. Al intentar aislarla, `database.yml:25-27` conservó el nombre fijo `rutahoy_test` pese a `DATABASE_URL`; `db:schema:load` **reinicializó por error esa base local de test**. Quedó vacía (0 localidades, 0 empresas); ni desarrollo ni producción fueron tocados. Una segunda ejecución de 67 casos obtuvo 9 fallos y 4 errores, **no comparable** por falta de catálogo. Este incidente debe constar antes de volver a preparar pruebas; no se ejecutaron más cargas ni seeds. Los fallos incluyen selectores/textos de vistas antiguos, una prueba dependiente del día de la semana y la planilla de muestra con encabezado «Chofer Habitual» mientras código y test esperan «Repartidor Habitual». No se considera que los 14 fallos iniciales equivalgan a 14 defectos de producción.

**Escáneres:** Brakeman señaló Ruby 3.4.1 (`.ruby-version`, `Dockerfile:11-12`) por avisos corregidos en 3.4.13; `bundler-audit` encontró dos avisos críticos para `image_processing` 1.14.0 (`Gemfile:50`, `Gemfile.lock:154`). [Ruby recomienda 3.4.13](https://www.ruby-lang.org/en/news/2026/11/18/multiple-vulnerabilities-in-regexp-and-string/); los avisos de la gema describen condiciones de explotación que requieren nombres de operaciones/opciones controlados por usuarios ([aplicación de operaciones](https://github.com/janko/image_processing/security/advisories/GHSA-jm85-wxjw-3vv5), [opciones MiniMagick](https://github.com/janko/image_processing/security/advisories/GHSA-v99p-m5vm-fqqc)). No se encontró ese paso de parámetros de usuario en la aplicación, por lo que **la exposición concreta de la gema no está demostrada**. No se verificó la imagen que corre en producción.

**Aislamiento servidor:** los controladores principales consultan por `current_company` y los endpoints del chofer exigen su `driver_id` (`admin/base_controller.rb`, `driver/today_controller.rb:31-36`, `driver/sync_operations_controller.rb`, `driver/stop_evidences_controller.rb:3-6`). Hay pruebas de acceso cruzado para clientes y rutas (`test/integration/access_and_planning_flow_test.rb:42-47`, `test/integration/tracking_and_history_test.rb:347-436`). No encontré un IDOR confirmado en esos caminos; faltan pruebas negativas de todas las mutaciones y de cambio de cuenta en la PWA. Los modelos dependen de validaciones de aplicación para varias asociaciones entre tenants, sin claves foráneas compuestas en `db/schema.rb`.

### Promesas de la landing frente al producto

| Mensaje público observado | Contraste |
| --- | --- |
| «Cargá los datos de tus clientes y pedidos desde Excel» y FAQ «Podés importar pedidos desde una planilla» | **No implementado para pedidos/entregas**: sólo existe `CustomerImport`; cada parada se crea manualmente o por recurrencia. Riesgo comercial P0 para el escenario solicitado. |
| «Probá RutaHoy durante 14 días» | Contradice la oferta planteada de **30 días**; la app no tiene período de prueba ni planes persistidos. Ajustar discurso y landing antes de repetir demos. |
| «Registrar entregas o problemas incluso sin señal» | Hay IndexedDB, service worker y cola UUID, pero no prueba real de desconexión/recarga en celulares económicos; los rechazos 422 se descartan localmente. Presentar como capacidad en validación. |
| «Consultá confirmaciones, pendientes e incidencias a medida que se sincronizan» | Los cierres se emiten por Turbo Streams. Un fallo simple queda como estado de parada; el expediente de incidencia se crea por separado desde administración. |
| «Hacé más entregas / recorridos más eficientes» | Hay 2-opt y kilómetros **estimados**, sin medición de kilómetros reales ni comparación antes/después. Tratarlo como hipótesis a medir, no resultado probado. |

## 3. Preparación para demos

**Sí, con alcance explícito.** El flujo manual cliente → parada → ruta → publicar → PWA → cerrar → seguimiento existe y tiene pruebas de integración que cubren el camino básico (`test/integration/access_and_planning_flow_test.rb:164-215`). Para mostrarlo sin datos reales, usar un entorno aislado y credenciales distintas por rol; abrir admin y repartidor en perfiles/navegadores separados. No hay una demo repetible lista: `db/seeds.rb:33-131` crea **dos** empresas con **tres** vehículos cada una, 100 clientes, rutas publicadas y todas las visitas pendientes; usa contraseña demo por defecto, y al ejecutarse elimina las empresas demo previas (`:43-47`). Está limitado a development, pero contradice `AGENTS.md` y `docs/product-vision.md` sobre arranque limpio, y `README.md:27-33` lo describe sólo como carga geográfica. **No ejecutar ese seed para preparar una demo sin separar primero el catálogo y la carga opcional.**

Para una demostración de cinco vehículos y cierres entregados/fallidos hace falta preparación puntual de datos ficticios coherentes, fuera de seeds por defecto, con reinicio acotado a una empresa demo aislada. La simulación de cierre y actualización admin está conectada por `DriverSync::BroadcastTrackingUpdate` (`app/services/driver_sync/broadcast_tracking_update.rb:10-45`); falta comprobarla en dos navegadores reales y sin señal. No compartir ni reciclar contraseñas demo con una cuenta de cliente.

## 4. Preparación para una operación real: escenario de 5 vehículos, 300 clientes y 100–150 entregas/día

**Leyenda:** Sí = flujo implementado; Asistido = viable con trabajo del implementador; Parcial = existe con riesgo o confusión; Bloqueado = no es viable al volumen indicado. Las filas describen código y pruebas locales, no una aceptación en campo.

| # | Paso | Estado y fricción/riesgo | Cambio mínimo o procedimiento |
| --- | --- | --- | --- |
| 1 | Crear empresa | **Asistido**: alta por superadmin, depósito obligatorio y búsqueda LocationIQ (`super_admin/companies_controller.rb:14-47`). | Confirmar pin de depósito, configurar admin; verificar credenciales e integración. |
| 2 | Usuarios y permisos | **Parcial**: roles superadmin/admin/driver; admin de empresa no crea otros admins; contraseña se exhibe en aviso (`admin/drivers_controller.rb:18-27`). | Alta asistida, clave única y cambio seguro; auditar soporte por suplantación. |
| 3 | Importar clientes Excel | **Parcial**: primera hoja XLSX; muestra de 15 filas; no código externo. | Plantilla/mapeo mínimo, revisión de duplicados y prueba con una planilla real anonimizada. |
| 4 | Corregir domicilios | **Parcial**: filas, filtros y pin manual; cambiar calle/localidad no invalida pin viejo (`customer_imports_controller.rb:79-100`). | Invalidar pin al cambiar domicilio; revisar autos confirmados y paginar. |
| 5 | Vehículos y repartidores | **Sí, asistido**: CRUD, estado y vehículo habitual. | Cargar 5 vehículos y teléfonos; comprobar acceso de cada chofer. |
| 6 | Destinos/pedidos del día | **Bloqueado a 100–150/día**: no hay importación de paradas; sólo recurrencia o alta manual (`routes.rb:67-93`, `stops_controller.rb:5-46`). | Entrada diaria sencilla desde exportación Excel/CSV, con remito/cliente/fecha, preview y repetición segura; sin módulo Pedidos. |
| 7 | Distribuir entre vehículos | **Parcial**: reparto por chofer habitual, localidad y capacidad opcional; vehículo puede quedar nulo/duplicado. | Revisar asignación de 5 rutas y capacidad antes de publicar. |
| 8 | Organizar/optimizar | **Sí, con límites**: cluster-first + Haversine × 1,30 + 2-opt; estimación a 25 km/h (`routing/`). | Mostrar que distancia/ETA son estimadas; comprobar paradas sin coordenadas. |
| 9 | Modificar rutas | **Parcial**: subir/bajar y mover paradas; el servidor permite mover cierres y asignar fecha cruzada. | Enforzar fecha y transición de estado; sólo pendientes, o corrección explícita auditada. |
| 10 | Publicar | **Parcial**: publicación individual o masiva; no bloquea `unlocated` ni `needs_review`. | Mostrar advertencia/bloqueo según calidad del pin y confirmar revisión humana. |
| 11 | Acceso celular | **Asistido**: login email/clave, PWA instalable; sesión persistente. | Instalar/abrir con señal, credenciales individuales y prueba en equipo real. |
| 12 | Navegar | **Parcial**: enlaces Maps/Waze sólo si hay coordenadas; pin erróneo puede mandar a otro lugar. | Validar mapa de todas las visitas piloto; ofrecer dirección copiable si falta pin. |
| 13 | Registrar entregas | **Parcial**: cierre y cobro offline, UUID por acción; cierre nuevo puede sobrescribir otro (`process_operation.rb:120-215`). | Bloqueo/transición idempotente por parada y tratamiento de conflictos. |
| 14 | Fallidas/rechazadas/pendientes | **Parcial**: motivo `absent/closed/rejected/address_not_found/other`, reprogramación; parcial sólo vía incidencia admin. | Acordar tipología piloto y procedimiento admin para parciales/devoluciones. |
| 15 | Ver avance | **Sí, parcial**: tabla/mapa y Turbo Streams; seguimiento no incluye paradas sin ruta (`tracking_controller.rb:11-63`). | Reconciliar total del día entre planificar y seguimiento; probar dos sesiones. |
| 16 | Resolver incidencias | **Asistido**: módulo admin de causas, notas, toma, resolución y reprogramación. | Definir responsable y horario de revisión; chofer usa cierre + WhatsApp para casos complejos. |
| 17 | Finalizar jornada | **Parcial**: cierre automático sin pendientes; botón finalizar acepta ruta con pendientes (`process_operation.rb:99-118`). | Exigir conciliación o cierre explícito de pendientes antes de marcar finalizada. |
| 18 | Consultar resultados | **Parcial**: historial y cobros; sólo últimas 100 rutas para resumen (`history_controller.rb:53-69`). | Cortar por semanas o corregir agregado antes del reporte de 30 días. |
| 19 | Día siguiente | **Asistido**: recurrencias se materializan al entrar a planificación; reprogramadas crean visita futura. | Revisar pendientes/fallidas, cargar exportación diaria, validar pines y publicar. |

### Importación: qué ocurre con una planilla real

| Caso | Comportamiento comprobado o límite | Consecuencia práctica |
| --- | --- | --- |
| Encabezados variables | Hay alias fijos (`parse_spreadsheet.rb:9-22`) pero no mapeo visible. La muestra trae «Chofer Habitual» y el parser no lo reconoce; tampoco hay `codigo`/ID externo en `customers` (`db/schema.rb:141-177`). | Requiere adaptar planilla; asociación habitual se pierde silenciosamente. |
| Datos incompletos, filas vacías | Se omiten filas vacías; al confirmar se saltan sin nombre/calle/localidad (`parse_spreadsheet.rb:45-59`, `commit_import.rb:27-31`). | Hay conteo final de omitidos, pero no errores por fila ni corrección de todos los campos. |
| Duplicados/reimportación | Identidad = localidad + nombre + calle; omite **altura** y código externo (`commit_import.rb:145-156`). Commit usa transacción y evita confirmar dos veces el mismo lote. | Dos sucursales/alturas pueden fusionarse; renombrar cliente crea otro; repetir otra planilla no es seguro. |
| Domicilio dudoso | LocationIQ devuelve `confirmed` con altura y alguna calle presente, pero no compara el nombre de la calle encontrada con la solicitada (`locationiq_client.rb:143-160`). | Posible pin automáticamente «confirmado» en otra calle de la misma localidad. |
| Corrección manual | Se pueden editar nombre, calle, altura, detalles, localidad, lat/lon y exclusión; no teléfono, recurrencia, chofer o bultos (`customer_imports_controller.rb:79-84`). | Cambios operativos requieren editar cliente después de importar o rearmar la planilla. |
| Error de job/API | Filas parciales quedan guardadas; job marca `failed` y relanza (`customer_import_process_job.rb:74-79`); no botón de reintento ni continuación en la UI. | Se vuelve a subir/consumir API y se repite revisión; no hay garantía de recuperar sin intervención. El commit transaccional sí evita una mitad de padrón persistida. |
| Volumen | Controller lee toda la primera hoja y crea filas sin paginar; revisión carga todas las filas y repite selector de localidades en cada una (`customer_imports_controller.rb:26-60,70-76`, `_workspace.html.erb:85-195`). Catálogo BA+CABA: 944 localidades. | Para 300 filas se generan alrededor de **283.000 opciones** sólo en selects; probable lentitud de navegador, aún no medida en dispositivo. Para 1.000: ~944.000. |
| Tiempo/costo externo | Job serializado y `LOCATIONIQ_RPS` por defecto 1 (`customer_import_process_job.rb:3,45-47`, `config/deploy.yml:38`). | 300 direcciones implican **mínimo teórico de ~5 min** de consultas; 1.000, ~17 min, más Gemini/reintentos. Cuotas/precios reales y credenciales no se verificaron. |

Para los primeros pilotos, pedir **una exportación de clientes con código estable y otra de entregas del día**. Acordar 5–8 columnas obligatorias, guardar el archivo original, hacer preview/reconciliación de filas y validar una muestra de pines con el encargado. No hace falta un importador universal.

La pantalla actual **sí permite revisar filas procesadas antes del commit** y corregir el pin, pero no previsualiza mapeo de columnas ni errores antes de llamar a Gemini/LocationIQ. El teléfono puede pasar sin normalización en el fallback y no se puede corregir desde la revisión. No hay límite de tamaño explícito para el XLSX en el controlador; no se midió consumo con miles de filas.

### Repartidor y administrador

El repartidor ve orden, dirección, teléfono, remito, bultos, importe y enlace Maps/Waze. Guardar un cierre requiere abrir el modal, elegir resultado y confirmar; iniciar ruta agrega una acción que puede omitirse porque el primer cierre la pasa a «en curso» (`process_operation.rb:195-204`). En móvil hay texto de 12–13 px y botones de 34–42 px (`driver/today/show.html.erb`, `driver_pwa_controller.js:141-229`), que conviene comprobar con choferes reales. Adjuntos y firma opcionales alargan el modal; para el piloto, enseñar primero sólo «entregado/no entregado».

La PWA guarda snapshot, cierres y evidencias en IndexedDB y sirve shell con service worker. El cierre ya encolado sobrevive recarga normal, pero la cache usa claves por fecha, **sin usuario ni empresa** (`offline_db.js:1-86`), y el service worker cachea respuestas autenticadas de `/repartidor/` (`service_worker.js.erb:47-57`). Al cambiar de cuenta en el mismo teléfono puede aparecer el recorrido anterior offline; no existe limpieza de cache al cerrar sesión. Además, ante 422 el cliente elimina el cierre/evidencia de la cola (`driver_pwa_controller.js:443-447,479-488`) mientras el snapshot optimista pudo quedar marcado como cerrado. No hay prueba automatizada de IndexedDB, cierre/reapertura real, cambio de cuenta ni pérdida de señal. Hasta resolverlo, **un teléfono por usuario y conciliación diaria** son mitigaciones operativas, no sustitutos de la corrección.

El admin sí puede ver estados y cobranzas en seguimiento y crear incidencias, pero el trabajo matinal exige alternar **Clientes → Importaciones → Planificar → Seguimiento → Incidencias → Historial**. La pregunta «¿qué tengo que repartir?» no tiene una bandeja de pedidos del día: son recurrencias + paradas puntuales. El seguimiento oculta lo sin asignar; para reconciliar se debe volver a Planificar. La prioridad UX no es rediseño: resumen diario consistente, advertencias de pines, y acciones de excepción claras.

### Ruteo, mapas e infraestructura

El optimizador es **heurístico interno**; usa depósito o primera parada, retorno configurable, ventanas flexibles, matriz de distancias Haversine con factor calle y 2-opt (`routing/distance_calculator.rb:5-55`, `time_window_evaluator.rb`, `two_opt_optimizer.rb`). No calcula calles reales, tráfico ni kilómetros efectivamente recorridos. Si falta coordenada, usa 3,5 km/15 min de fallback; la ruta puede publicarse aunque la navegación no tenga enlace. En benchmark aislado, sin DB/render/red, 30 paradas tomaron **0,373 s** y 50 **1,121 s**; 5×30 parece viable para la heurística, pero falta medir el request completo con 150 paradas y ventanas reales. Hay control manual de orden, sin plantilla de ruta histórica formal; recurrencias + chofer habitual cubren parte de ese uso.

Docker Compose local y Kamal 2 en VPS único están configurados (`compose.yml`, `config/deploy.yml`), con PostgreSQL 16 y Solid Queue en Puma. La configuración **usa una instancia PostgreSQL pero cuatro bases lógicas en producción** (primary/cache/queue/cable; `config/database.yml:29-46`), en tensión con la preferencia de una sola base; no se detectó impedimento técnico que obligue a cambiar el stack para este piloto. Hay `/up` y logs STDOUT; no encontré en el repo backup programado, prueba de restauración, alertas, ni procedimiento documentado de rollback. Eso **no prueba** que el VPS carezca de ellos. Antes de cargar datos reales, confirmar fuera del repo: backup de las cuatro bases y adjuntos R2, restauración de ensayo, health check externo, observación de jobs fallidos y rollback Kamal verificado. `db:seed` no debe usarse para provisionar clientes.

## 5. Matriz de funcionalidades que faltan: decisión de producto

| Función | Decisión antes de 3 clientes pagos |
| --- | --- |
| Toma de pedidos | **No construir módulo**. Necesaria la *entrada de destinos/entregas del día*, que puede ser una importación pequeña desde ERP/Excel; validar si el cliente ya exporta remitos. |
| Integración ERP | **Manual primero**: exportación diaria; validar formatos repetidos durante pilotos. API bidireccional después. |
| Cobranza/rendición | Ya guarda monto y medio; conciliación con caja/ERP **manual** al principio. Validar si hay cobro parcial, descuentos y efectivo por chofer. |
| Devoluciones y entregas parciales | Parcial existe vía incidencia admin; retorno físico/stock no. **Validar** frecuencia y cómo documentar la diferencia. |
| Evidencia | Fotos/firma opcionales disponibles; **validar** si de verdad las usan. No imponerlas al chofer. |
| Clientes recurrentes/zonas | Recurrencia y chofer habitual existen. **Validar** necesidad de zona/plantilla explícita antes de desarrollarla. |
| Reportes | Conteos y estimados existen, pero resumen de 30 días está limitado. **Imprescindible** conciliación simple del piloto; BI postergar. |
| Notificaciones | **Postergar**; llamadas/WhatsApp sirven en tres pilotos salvo que aparezca dolor cuantificado. |
| Seguimiento de vehículos / km reales | **Postergar**; sin telemetría confiable no afirmar km reales. Confirmaciones de paradas sí están disponibles. |

### Métricas del piloto y forma mínima de informar

| Métrica | Hoy | Cómo medir durante 30 días |
| --- | --- | --- |
| Tiempo de planificación | No hay duración de tarea. | Cronometrar inicio/fin en planilla antes y durante el piloto. |
| Entregas por vehículo, rutas, entregadas/fallidas/reprogramadas | `stops`, `delivery_routes`, estados y fechas. | Cierre diario de conteos por vehículo y comparación con planilla del encargado. |
| Km planificados | `estimated_distance_km` por ruta. | Sumar y etiquetar **estimación**; no vender ahorro probado sólo con esta cifra. |
| Km realmente recorridos | No hay odómetro/tracking continuo confiable. | Registrar odómetro al salir/volver para 1–2 vehículos de piloto, si el cliente acepta. |
| Motivos de falla/incidencias | `failure_reason` e `incidents`, pero caminos separados. | Reconciliar fallidas con motivos cada tarde. |
| Utilización de flota | Vehículos activos y asignaciones de ruta, con posibles duplicados/nulos. | Contar vehículos que salieron / disponibles en la planilla; validar con encargado. |

Informe al dueño: **una hoja semanal** con volumen, % entregado, fallidas por motivo, tiempo de planificación medido, km de odómetro cuando existan y tres observaciones operativas. Comparar con una línea base de 3–5 jornadas previas, sin adjudicar causalidad por una muestra mínima. En la UI actual, consultar semanas separadas para no truncar el historial de 100 rutas.

## 6. Backlog priorizado

**Esfuerzo** = estimación de implementación + prueba local, no promesa de fecha. **Confianza:** C = confirmado en código/prueba; A = alta confianza por código; V = verificar en producción/campo. Dependencias indican qué debe estar disponible antes. Cada hallazgo incluye impacto y corrección mínima.

### P0 — Bloqueantes para datos reales o el flujo principal indicado

| ID | Hallazgo, evidencia y efecto en cliente | Mínimo recomendado | Esfuerzo / dependencia / confianza |
| --- | --- | --- | --- |
| **AUDIT-001** | Build configurado con Ruby 3.4.1 e `image_processing` 1.14.0 (`.ruby-version`, `Dockerfile:11-12`, `Gemfile:50`, `Gemfile.lock:154`); escáneres detectan avisos graves. Riesgo de seguridad del entorno; versión productiva desconocida. | Verificar imagen en uso; subir a Ruby 3.4.13+ y gema corregida compatible, escanear y probar antes de desplegar. | 0,5–1 j / build y despliegue / C para repo, V para prod. |
| **AUDIT-002** | Snapshot/cola IndexedDB y cache SW sin clave de usuario/empresa (`offline_db.js:1-86`, `service_worker.js.erb:47-57`); posible exposición de cartera y operaciones al cambiar de cuenta en el mismo navegador. | Separar almacenamiento por identidad y limpiar cache/sesión de forma segura; prueba con dos empresas, logout, offline y recarga. | 0,5–1 j / dispositivo de prueba / A. |
| **AUDIT-003** | Un UUID nuevo puede sobrescribir cierre y cobro previo; `finish_route` finaliza con pendientes (`process_operation.rb:99-118,120-215`). Admin puede resetear cierre a `pending` y mover stop a ruta de otra fecha (`stops_controller.rb:76-116,184-210`; `stop.rb:75-91`). Riesgo de pérdida/corrupción operativa. | Validar transición y fecha del lado servidor, bloquear cierres ya confirmados salvo corrección auditada, asegurar operación concurrente; pruebas negativas. | 1–1,5 j / decidir regla de corrección / C. |
| **AUDIT-004** | Sólo existe importador de clientes; 100–150 entregas con remitos diarios no entran en lote (`routes.rb:67-93`, `stops_controller.rb:5-46`). La landing promete importar pedidos. | Importación diaria acotada a planilla acordada, preview, código/remito, conteos y repetición segura; alternativamente procedimiento asistido probado para 1–2 vehículos. | 1–2 j / planilla real anonimizada + AUDIT-005 / C. |
| **AUDIT-005** | Reimportación une por localidad+nombre+calle, sin altura ni código externo (`commit_import.rb:145-156`; `schema.rb:141-177`). Puede fusionar sucursales o duplicar clientes renombrados. | Añadir identificador externo por empresa y reconciliar duplicados antes de confirmar; usar dirección completa sólo como ayuda, no identidad automática. | 0,5–1 j / formato de cliente / C. |
| **AUDIT-006** | Cambiar calle/localidad deja pin anterior en importación/edición (`customer_imports_controller.rb:79-100`, `customers_controller.rb:119-129`); LocationIQ puede confirmar una calle distinta si coincide altura (`locationiq_client.rb:143-160`). Riesgo de enviar al chofer al domicilio equivocado. | Invalidar coordenadas al cambiar dirección, comparar calle encontrada y obligar revisión ante duda; no publicar visitas sin ubicación usable. | 0,5–1 j / AUDIT-005 y criterios de revisión / C. |
| **AUDIT-007** | No hay evidencia en repo de backup/restauración de cuatro bases PostgreSQL ni de R2 (`config/database.yml:29-46`, `config/deploy.yml:59-74`). Una falla podría perder repartos. **No se inspeccionó VPS.** | Confirmar backup existente y restaurar copia de ensayo; documentar responsable/frecuencia/retención y rollback. Si ya existe y pasa la prueba, cerrar hallazgo. | 0,5 j de verificación; más si falta / acceso operativo autorizado / V. |
| **AUDIT-008** | Superadmin puede suplantar admin con escritura (`super_admin/companies_controller.rb:75-88`, `concerns/authentication.rb:77-95`), sin evento de acceso/acciones de soporte visible en esquema. El cliente no puede atribuir cambios de soporte. | Evitar suplantación en pilotos hasta registrar quién, empresa, cuándo, motivo y acciones; permiso explícito de soporte y revisión de logs. | 0,5–1 j / política de soporte / A. |

### P1 — Necesario antes o al comienzo del primer piloto

| ID | Hallazgo, evidencia e impacto | Mínimo recomendado | Esfuerzo / dependencia / confianza |
| --- | --- | --- | --- |
| **AUDIT-009** | Planilla de muestra usa «Chofer Habitual», alias no reconocido (`parse_spreadsheet.rb:17`; muestra XLSX); prueba integral pierde el chofer. | Incluir alias comunes, mostrar mapeo/columnas ignoradas y corregir prueba de muestra. | 1–3 h / formato de planilla / C. |
| **AUDIT-010** | Job fallido no tiene reintento UI; sólo se editan parte de los campos; revisión repite 944 opciones por fila (`customer_import_process_job.rb:74-79`, `customer_imports_controller.rb:79-84`, `_workspace.html.erb:85-195`). Implementación de 300 clientes será lenta y repetitiva. | Reintentar/retomar fallos, detalle por fila y páginas/lotes; permitir corregir teléfono/chofer/recurrencia cuando haga falta. | 0,5–1,5 j / AUDIT-005 / C. |
| **AUDIT-011** | PWA descarta operaciones/evidencias con 422 y mantiene cierre optimista; botones/textos chicos (`driver_pwa_controller.js:443-488,141-229`). Chofer puede creer entregado algo no confirmado. | Mantener error recuperable y estado «requiere atención» hasta conciliación; probar señal intermitente y recarga en equipo económico. | 0,5–1 j / AUDIT-003 / C. |
| **AUDIT-012** | Seed de demo por defecto reescribe empresas demo y sólo prepara rutas pendientes de 3 vehículos (`db/seeds.rb:33-131`), contrario a visión; no permite reset seguro de escenario de 5 vehículos. | Separar catálogo del escenario opcional; script acotado a tenant demo aislado con estados variados y credenciales únicas. | 0,5–1 j / entorno aislado / C. |
| **AUDIT-013** | Landing anuncia 14 días frente a oferta de 30 y promete importar entregas (`rutahoy.com`, observado 20/12/2026). Crea expectativa errónea. | Ajustar copy y guion comercial a capacidades verificadas y prueba de 30 días; no prometer km ahorrados medidos. | 1–2 h / decisión comercial + AUDIT-004 / C. |
| **AUDIT-014** | Resumen de historial usa las últimas 100 rutas, no todo período (`history_controller.rb:53-69`); con 5 rutas × 30 días quedará incompleto. | Agregado por período independiente de paginación; hasta entonces cortes semanales y conciliación manual. | 0,5 j / definición de reporte / C. |
| **AUDIT-015** | Filtro de recurrentes consulta `customers.code`, columna ya eliminada (`recurring_controller.rb:22-26`, `schema.rb:141-177`). Búsqueda habitual falla. | Quitar referencia y cubrir búsqueda con una prueba de request. | 1–2 h / ninguna / C. |
| **AUDIT-016** | No hay límite de intentos ni recuperación de clave en `SessionsController`; cookies de sesión permanentes; claves iniciales se muestran en flash (`authentication.rb:55-63`, `sessions_controller.rb:18-36`, `admin/drivers_controller.rb:18-27`). Riesgo en celulares compartidos/soporte. | Límite simple de login, entrega individual de claves, rotación y procedimiento de reset asistido, cierre de sesión operativo. | 0,5–1 j / AUDIT-002 / A. |
| **AUDIT-017** | `/up` y STDOUT existen, pero no se verificaron alertas, cola fallida, R2/LocationIQ/Gemini ni rollback; `config/recurring.yml` sólo limpia jobs/adjuntos. Fallos pueden descubrirse tarde. | Health check externo, revisión diaria de jobs/errores e integraciones, ensayo de rollback; sin nueva infraestructura. | 0,5 j / acceso operativo / V. |
| **AUDIT-018** | Publicación no exige ubicación fiable; auto-plan puede asignar vehículo nulo y estimar 3,5 km/15 min al faltar pin (`planning_controller.rb:111-140`, `cluster_planner.rb:61-70`, `distance_calculator.rb:5-55`). Ruta parece lista y chofer no puede navegar. | Semáforo previo a publicar: sin pin, pin a revisar, sin vehículo/asignación duplicada; confirmación explícita. | 0,5 j / AUDIT-006 / C. |

### P2 — Validar con clientes

| ID | Hipótesis y evidencia | Experimento mínimo | Esfuerzo futuro / dependencia / confianza |
| --- | --- | --- | --- |
| **AUDIT-019** | Parcial/devolución puede ser frecuente; hoy se registra desde incidencia admin, no desde PWA (`driver/today/show.html.erb:57-63`, `incidents/report_incident.rb:52-64`). | Preguntar porcentaje semanal y observar 5 fallos reales antes de agregar opción al chofer. | 0,5–1 j si valida / datos piloto / hipótesis comercial. |
| **AUDIT-020** | Zonas o plantillas podrían reducir trabajo; hoy hay chofer habitual y recurrencia, no plantilla formal (`cluster_planner.rb:44-96`). | Comparar planificación semanal con ruta habitual del encargado. | 1–2 j / piloto / hipótesis comercial. |
| **AUDIT-021** | ERP/API, pedidos en línea y notificaciones pueden aportar valor, pero no hay demanda verificada; hoy la exportación manual es suficiente como experimento. | Pedir exportación existente y medir minutos por día; preguntar si WhatsApp ya resuelve avisos. | Alto / 3 pilotos / hipótesis comercial. |
| **AUDIT-022** | Planes y vencimiento de prueba no están modelados (`schema.rb`); para tres pilotos se pueden llevar en planilla. | Registrar fecha de inicio/fin, vehículos activos y decisión comercial manualmente; validar cobro antes de automatizar. | 0,5–1 j si valida / clientes pagos / C para ausencia, hipótesis para prioridad. |

### P3 — Postergar

| ID | Oportunidad y decisión | Esfuerzo / dependencia |
| --- | --- | --- |
| **AUDIT-023** | GPS de flota, kilómetros reales automáticos y optimizador vial avanzado: no hay telemetría, y el estimador actual basta para explorar valor. Usar odómetro manual. | Alto / evidencia de necesidad y consentimiento. |
| **AUDIT-024** | Catálogo de SKU, stock, ERP propio, onboarding autoservicio, BI y rediseño completo: fuera de visión para la validación inicial (`docs/product-vision.md`). | Alto / no iniciar antes de pilotos pagos. |
| **AUDIT-025** | Unificar las cuatro bases lógicas PostgreSQL y añadir más infraestructura: configuración actual funciona en una instancia; primero asegurar backup/restore y medir presión real (`config/database.yml:29-46`). | Medio / AUDIT-007 y evidencia operativa. |

## 7. Plan de los próximos días

**Etapa 1 — Preparado para demos, máximo una jornada.** En paralelo a agendar reuniones: alinear guion y landing a 30 días y a lo que sí funciona; preparar una empresa demo aislada con cinco vehículos, datos ficticios geográficamente plausibles, admin/chofer separados y cierres entregado/fallido/pendiente; verificar en dos navegadores el cierre en vivo y reinicio del escenario. Mostrar importación de **clientes**, planificación y PWA con señal. No ejecutar `db:seed` actual ni usar datos reales. Si la imagen pública usa versiones vulnerables, evitar usar esa instancia para demostraciones con datos/clientes hasta corregirla.

**Etapa 2 — Primer piloto, 2–3 jornadas adicionales como objetivo, sujeto a gates.** Elegir un cliente que acepte empezar con 1–2 vehículos y provea exportaciones. Resolver AUDIT-001/002/003/005/006/007/008; preparar entrada diaria asistida y repetible (AUDIT-004), más corrección mínima de importación (AUDIT-009/010) y prueba de señal real. Correr pruebas enfocadas en tenant, doble cierre, fecha cruzada, reimportación/duplicado, job fallido y reconciliación. Hacer ensayo completo con datos ficticios de 1–2 días. **El conjunto puede tomar 4–6 jornadas técnicas más coordinación**, especialmente si falta backup o el formato de exportación varía; no prometer arranque mañana ni convertirlo en dos semanas sólo de desarrollo.

**Etapa 3 — Durante pilotos.** Demos y entrevistas cada semana; fundador acompaña preparación y cierre diario. Anotar tiempo de carga, direcciones corregidas, cierres rechazados, incidencias y llamadas/WhatsApp residuales. Resolver P1 observados, decidir P2 con evidencia y presentar informe semanal simple. Empezar por una ruta real, ampliar a 5 vehículos sólo cuando el flujo de Excel y conciliación aguanten varios días seguidos.

## 8. Checklist para implementar el primer cliente

1. Acordar piloto de 30 días, responsable operativo, 1–2 vehículos iniciales, horario de soporte y exportaciones de clientes/entregas sin cambiar ERP.
2. Confirmar imagen segura, backup de PostgreSQL y R2, restauración de ensayo, monitoreo de jobs y procedimiento de rollback. Verificar aislamiento y registrar acceso de soporte.
3. Crear empresa/admin y claves únicas; confirmar depósito, provincia, choferes, teléfonos, vehículos y capacidades.
4. Recibir planilla de clientes; mapear columnas y código externo; revisar duplicados, faltantes y una muestra de pines. No confirmar lotes con identidades dudosas.
5. Recibir 1–2 jornadas de entregas; reconciliar total de filas, remitos y paradas creadas; distinguir recurrencias de visitas puntuales.
6. Asignar/optimizar rutas, revisar pines, horarios, capacidad y remitos; publicar sólo lo conciliado.
7. Abrir PWA en cada teléfono con señal y credencial propia; practicar navegación, entrega, fallo, recarga y pérdida/recuperación de señal.
8. Durante el día, comparar seguimiento con reparto real; resolver fallos y pendientes. Cierre diario de remitos, cobranzas e incidencias con encargado.
9. Registrar línea base y métricas semanales; revisar extensión o fin del piloto manualmente antes del día 30.

## 9. Qué no desarrollar todavía

Módulo de Pedidos, ERP/stock/facturación, integración bidireccional genérica, optimizador con servicios externos, GPS de flota, analítica avanzada, notificaciones automáticas, onboarding autoservicio y rediseño completo. Tampoco convertir seeds por defecto en una fábrica de demos: la demo debe ser opcional y aislada.

## 10. Preguntas para hacer en las demos

1. ¿De dónde sale cada mañana la lista de remitos/destinos y en qué formato la podés exportar? ¿Qué identificador se mantiene estable entre archivos?
2. ¿Cuántas entregas son recurrentes y cuántas cambian cada día? ¿Cuánto tardás hoy en armar 1–2 rutas?
3. ¿Qué errores de domicilio/localidad aparecen más, y quién sabe corregirlos?
4. Cuando hay un ausente, rechazo o entrega parcial, ¿qué decide el chofer y qué decide la oficina? ¿Qué datos deben volver al ERP?
5. ¿Qué necesita ver el dueño al mediodía y al cierre? ¿Qué llamadas o WhatsApp le gustaría evitar?
6. ¿Qué porcentaje de visitas cobra efectivo/transferencia? ¿Cómo se rinde hoy y qué discrepancias son habituales?
7. ¿Hay zonas o recorridos fijos que nunca cambiarías aunque la ruta estimada sea más corta?
8. ¿Qué teléfonos usan los choferes y dónde pierden señal? ¿Aceptan probar un día con papel como respaldo mientras se valida offline?
9. ¿Qué resultado concreto justificaría pagar al día 30: minutos ahorrados, menos visitas fallidas, más control u otro?

## Respuestas directas

- **¿Demos hoy?** Sí, **guiadas y acotadas**, con datos ficticios aislados y promesas corregidas; el escenario completo de cinco vehículos requiere preparación.
- **¿Distribuidora real mañana?** No responsablemente para 100–150 entregas diarias; un piloto reducido exige antes cerrar P0 de seguridad, datos, offline, backup y carga diaria.
- **¿Qué lo impide?** Falta de importación diaria, identidad y pines no confiables, cierres modificables, cache offline sin aislamiento y recuperación operativa no verificada.
- **¿Tres cambios con más impacto?** Entrada diaria de entregas; integridad de clientes/pines/cierres; seguridad y aislamiento de PWA/entorno.
- **¿Qué detener?** Pedidos/ERP/stock, GPS, analítica avanzada, notificaciones, plantillas complejas e infraestructura nueva hasta observar pilotos reales.
