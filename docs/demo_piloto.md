# Escenario local para demostrar el piloto

Esta es una **guía de ejecución con datos sintéticos**, no evidencia de una validación con clientes reales. La fuente vigente de producto es [producto y alcance](producto_y_alcance.md).

En una base de **desarrollo aislada**, ejecutar:

```sh
docker compose exec -T web bin/rails demo:pilot
```

La tarea crea una empresa independiente, `distribuidora-demo-piloto`. Puede ejecutarse de nuevo: si encuentra su hoja `pilot:v1:published:1`, conserva los cambios hechos durante la demostración y agrega solo los registros ficticios faltantes de la ampliación a cinco unidades. No corre en producción ni mediante `db:seed`. Para empezar de cero, crear una base de desarrollo nueva y volver a ejecutar la tarea; no borrar empresas de una base compartida.

Con el dataset OSRM AMBA preparado, activar el perfil y esperar que figure `healthy` antes de validar:

```sh
docker compose --profile routing up -d osrm
docker compose --profile routing ps osrm
bin/test-osrm
docker compose exec -T web bin/rails demo:pilot:prepare_routes
```

La última tarea consulta OSRM para las **dos hojas publicadas**, comprueba el ajuste vial de cada punto mediante `Osrm::Client` y guarda solo geometría, kilómetros y duración devueltos por el motor. Es idempotente: vuelve a calcular únicamente si cambió la huella de la hoja o la versión del mapa. Los tres borradores nuevos no se calculan ni publican automáticamente. Si OSRM falla, no publica ni inventa recorrido y la lista manual sigue disponible. Una vez preparado, abrir Operaciones y comprobar que ambas líneas siguen calles y que las paradas aparecen en el orden esperado. Los valores previos de rutas sintéticas no verifican la cobertura de los doce clientes adicionales; ejecutá la comprobación vial antes de usar esos pedidos en una demostración.

| Acceso | Correo | Contraseña local |
| --- | --- | --- |
| Administración | `admin@demo-piloto.test` | `Piloto-demo-2026` |
| Choferes | `juan@demo-piloto.test`, `camila@demo-piloto.test`, `martin@demo-piloto.test`, `lucia@demo-piloto.test`, `diego@demo-piloto.test` | `Piloto-demo-2026` |

La empresa contiene 5 choferes, 5 vehículos, 12 productos con distintas unidades, 48 clientes ficticios, 60 entregas del día actual, 60 entregas más una visita sin mercadería para mañana y un pedido sin resolver de ayer. Del día actual hay dos hojas publicadas, tres borradores y doce entregas sin asignar. Cinco entregas tienen resultado completo, una parcial, una fallida y el resto conserva estado pendiente. Una hoja tiene jornada declarada terminada con pendientes; otra muestra una reasignación auditada de Juan a Martín después de confirmar visitas. Hay incidencias automáticas por los resultados parciales/fallidos y una incidencia manual ficticia. Dos clientes de las entregas de mañana tienen ubicación pendiente en una base recién creada. Los datos de mañana permiten preparar cinco hojas desde el planificador; no se publican por el seed. Al repetir la tarea en otra fecha, se completa la próxima jornada hasta 60 entregas sin alterar las anteriores.

Las coordenadas son **puntos sintéticos de demostración**, marcados como tales en el contacto del cliente. No representan sus domicilios ilustrativos ni una geocodificación real. Se guardan como ubicación manual para practicar la interfaz. El cálculo vial requiere OSRM con cobertura de esos puntos y validación de ajuste a calles; si no está disponible, el mapa mantiene marcadores y el flujo manual sin kilómetros o geometrías inventadas. No hay tráfico en vivo ni perfil para camiones. La jornada máxima de 480 minutos es un ajuste explícito de esta empresa demo, no una estimación histórica.

Para grabar el flujo, abrir **Planificar rutas** con la fecha de mañana, crear una hoja con los pedidos disponibles, asignar chofer, calcular u optimizar si OSRM está operativo, revisar y publicar. En **Operaciones**, cambiar a la fecha actual para mostrar avance, incidencias, cambio de chofer y cierre. La recepción en la PWA requiere sincronización; una jornada declarada terminada no transforma las visitas pendientes en fallidas.

### Recorrido demostrable

1. Entrar como administración en **Planificar rutas**, elegir mañana y revisar 60 entregas más una visita sin mercadería. Crear cinco borradores desde la selección de pedidos, asignar los cinco choferes y vehículos, y abrir **Carga** para comprobar producto, unidad y cantidad por hoja. La selección se agrupa por visita.
2. En una hoja con todas las direcciones verificadas, solicitar **Optimizar orden**, revisar la propuesta y publicarla explícitamente. Repetir la publicación con las otras hojas después de comprobar los resultados. Si OSRM no responde o hay ubicación pendiente, mostrar el aviso y continuar manualmente sin kilómetros ni ETA inventados. Las hojas futuras no aparecen en la PWA de hoy.
3. Abrir **Operaciones** para hoy. Las dos hojas publicadas del seed permiten mostrar progreso, una entrega parcial, una fallida y una incidencia sin GPS. Preparar con algunos de los doce pedidos sin asignar una hoja adicional de hoy, publicarla y abrir la PWA del chofer. Una visita registrada sin conexión se presenta como local; solo aparece en administración después de sincronizar.
4. Desde la tarjeta o el mapa, transferir un pedido pendiente a otra hoja, cambiar el repartidor con motivo y revisar las novedades confirmadas. Mostrar el pedido sin coordenadas en la lista, sin marcador inventado.
5. Abrir **Revisar cierre**, distinguir pendientes sin resultado de fallidos y parciales, y reprogramar un pendiente y un faltante. Verificar el vínculo al intento nuevo y que la mercadería ya entregada sigue en el historial.

### Repetir y preparar la grabación

`demo:pilot` también incorpora una programación ficticia de martes y jueves y otra de visita semanal sin mercadería. Se pueden preparar sus próximas ocurrencias desde Planificar rutas o con `PrepareRecurringWorkJob` para mostrarlas sin alterar las hojas ya publicadas.

`demo:pilot` y `demo:pilot:prepare_routes` pueden ejecutarse varias veces sin borrar resultados operativos. Para repetir exactamente el guion después de modificar visitas o reprogramar pedidos, usar otra **base de desarrollo aislada** y ejecutar ambas tareas allí. No existe una tarea que borre datos de una base compartida. Antes de grabar, comprobar en el navegador de la demo que las teselas configuradas con `OSM_TILES_URL` cargan con atribución y respuesta 200. No evadir un 403 del servidor público OSM; configurar teselas OSM propias por HTTPS si el uso comercial excede la política pública. La PWA necesita conexión para sincronizar y recibir una publicación; los puntos sintéticos solo sirven para ensayar el producto.

Antes de un piloto real hay que geocodificar y verificar cada domicilio, comprobar la cobertura vial y el ajuste de OSRM, configurar una fuente de teselas OSM autorizada para el volumen previsto y hacer pruebas físicas en Android y iPhone.

## Escenario alternativo de onboarding

La tarea `docker compose exec -T web bin/rails demo:onboarding` carga en desarrollo otra empresa aislada con tres repartidores, clientes, productos y programaciones. Sirve para recorrer el alta de plataforma, las importaciones de catálogos y las próximas hojas de la PWA; no se mezcla con `demo:pilot`. Las planillas versionadas en `docs/ejemplos/onboarding/` se pueden regenerar con `python3 script/generate_onboarding_examples.py`; `datos_demo.json` es su fuente. Sus direcciones son ilustrativas y sus puntos de mapa sintéticos. Para importar clientes desde cero, usar una empresa vacía: el importador señala códigos ya existentes y no fusiona registros automáticamente. El procedimiento de revisión y sus límites están en [importación de clientes](importacion_clientes.md); las pruebas de navegador y sus requisitos, en [CI](ci.md).

Para ensayar el alta desde cero en desarrollo, entrar en `/plataforma` con la cuenta de plataforma creada por los seeds, crear una empresa con nombre comercial, provincia, zona horaria y administrador propios, cerrar esa sesión e ingresar como administrador de la empresa. Importar primero `docs/ejemplos/onboarding/clientes_demo.xlsx` desde Clientes y revisar ubicaciones; importar `productos_demo.xlsx` desde Productos, verificar mapeo y unidades, y confirmar. Luego crear repartidores en Flota, programar entregas o cargar pedidos puntuales, formar borradores en `/admin/planificar-rutas`, revisar y publicar. Entrar por separado en la PWA de cada repartidor: las hojas futuras se consultan con conexión y el registro offline corresponde a las hojas descargadas del día. No usar cuentas ni datos demo en producción.

Para medir el flujo en una base de test aislada, ejecutar `BENCHMARK_PILOT=1 bin/rails test test/performance/pilot_workflow_benchmark_test.rb`. Registrar hardware, versión, carga concurrente y condiciones de red antes de comparar resultados; las cifras de iteraciones anteriores permanecen en Git y no son un SLA.
