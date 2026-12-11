# Escenario local para demostrar el piloto

En una base de **desarrollo aislada**, ejecutar:

```sh
docker compose exec -T web bin/rails demo:pilot
```

La tarea crea una empresa independiente, `distribuidora-demo-piloto`. Puede ejecutarse de nuevo: si encuentra su hoja `pilot:v1:published:1`, conserva todos los cambios hechos durante la demostración. No corre en producción ni mediante `db:seed`. Para empezar de cero, crear una base de desarrollo nueva y volver a ejecutar la tarea; no borrar empresas de una base compartida.

Con el dataset OSRM AMBA preparado, activar el perfil y esperar que figure `healthy` antes de validar:

```sh
docker compose --profile routing up -d osrm
docker compose --profile routing ps osrm
bin/test-osrm
docker compose exec -T web bin/rails demo:pilot:prepare_routes
```

La última tarea consulta OSRM para las **dos hojas publicadas**, comprueba el ajuste vial de cada punto mediante `Osrm::Client` y guarda solo geometría, kilómetros y duración devueltos por el motor. Es idempotente: vuelve a calcular únicamente si cambió la huella de la hoja o la versión del mapa. Si OSRM falla, no publica ni inventa recorrido y la lista manual sigue disponible. Una vez preparado, abrir Operaciones y comprobar que ambas líneas siguen calles y que las paradas aparecen en el orden esperado. En este entorno local, `bin/test-osrm` devolvió 5 ubicaciones de matriz y 745 puntos de geometría el 11/12/2026; `demo:pilot:prepare_routes` guardó recorridos vigentes de 118 y 95 puntos, 6,12 y 5,82 km. Una comprobación adicional de `nearest` para los 36 clientes y el depósito dio ajuste máximo de 59,1 m y promedio de 16,9 m. El borrador procesado por Solid Queue terminó en `ready` con 4,2366 km OSRM. Estos valores corresponden al mapa local y a puntos sintéticos, no a domicilios reales.

| Acceso | Correo | Contraseña local |
| --- | --- | --- |
| Administración | `admin@demo-piloto.test` | `Piloto-demo-2026` |
| Choferes | `juan@demo-piloto.test`, `camila@demo-piloto.test`, `martin@demo-piloto.test` | `Piloto-demo-2026` |

La empresa contiene 3 choferes, 3 vehículos, 3 productos con distintas unidades, 36 clientes ficticios, 36 entregas del día actual, 20 de mañana y un pedido sin resolver de ayer. Del día actual hay dos hojas publicadas, una en borrador y ocho entregas sin asignar. Cinco entregas tienen resultado completo, una parcial, una fallida y el resto conserva estado pendiente. Una hoja tiene jornada declarada terminada con pendientes; otra muestra una reasignación auditada de Juan a Martín después de confirmar visitas. Hay incidencias generadas por los resultados parciales/fallidos. Los datos de mañana permiten recorrer el planificador desde la selección de pedidos hasta la publicación y consultar el plan de carga.

Las coordenadas son **puntos sintéticos de demostración**, marcados como tales en el contacto del cliente. No representan sus domicilios ilustrativos ni una geocodificación real. Se guardan como ubicación manual para practicar la interfaz. El cálculo vial requiere OSRM con cobertura de esos puntos y validación de ajuste a calles; si no está disponible, el mapa mantiene marcadores y el flujo manual sin kilómetros o geometrías inventadas. No hay tráfico en vivo ni perfil para camiones. La jornada máxima de 480 minutos es un ajuste explícito de esta empresa demo, no una estimación histórica.

Para grabar el flujo, abrir **Planificar rutas** con la fecha de mañana, crear una hoja con los pedidos disponibles, asignar chofer, calcular u optimizar si OSRM está operativo, revisar y publicar. En **Operaciones**, cambiar a la fecha actual para mostrar avance, incidencias, cambio de chofer y cierre. La recepción en la PWA requiere sincronización; una jornada declarada terminada no transforma las visitas pendientes en fallidas.

### Guion de dos minutos

1. **0:00–0:20** Entrar como administración en Operaciones. Mostrar las dos hojas, puntos y recorridos OSRM; señalar que el avance procede de visitas confirmadas y funciona sin GPS.
2. **0:20–0:50** Abrir Planificar rutas para **hoy**, seleccionar algunos de los ocho pedidos sin asignar, crear un borrador y asignar a Juan. Solicitar cálculo manual y mostrar cómo aparecen kilómetros y horario al terminar el job. La optimización propone un orden separado que requiere revisión.
3. **0:50–1:15** Revisar y publicar explícitamente la hoja de hoy. Abrir la PWA de Juan sin permiso GPS, descargar la hoja, iniciar el recorrido y registrar una visita; mostrar el estado local antes de sincronizar. Las 20 entregas de mañana sirven para ensayar planificación futura por separado: una hoja futura no aparece en la PWA de hoy.
4. **1:15–1:40** Volver a Operaciones, mostrar la visita confirmada, una entrega parcial, una fallida y la reasignación auditada de una hoja. Explicar que un dispositivo desconectado conserva sus registros para revisión.
5. **1:40–2:00** Abrir Cierre, seleccionar un pendiente de hoy y otro de ayer y reprogramarlos para mañana. Mostrar el pedido de reintento vinculado y las cantidades faltantes, sin alterar la entrega original.

### Repetir y preparar la grabación

`demo:pilot` también incorpora una programación ficticia de martes y jueves y otra de visita semanal sin mercadería. Se pueden preparar sus próximas ocurrencias desde Planificar rutas o con `PrepareRecurringWorkJob` para mostrarlas sin alterar las hojas ya publicadas.

`demo:pilot` y `demo:pilot:prepare_routes` pueden ejecutarse varias veces sin borrar resultados operativos. Para repetir exactamente el guion después de modificar visitas o reprogramar pedidos, usar otra **base de desarrollo aislada** y ejecutar ambas tareas allí. No existe una tarea que borre datos de una base compartida. Antes de grabar, comprobar en el navegador de la demo que las teselas configuradas con `OSM_TILES_URL` cargan con atribución y respuesta 200. No evadir un 403 del servidor público OSM; configurar teselas OSM propias por HTTPS si el uso comercial excede la política pública. La PWA necesita conexión para sincronizar y recibir una publicación; los puntos sintéticos solo sirven para ensayar el producto.

Antes de un piloto real hay que geocodificar y verificar cada domicilio, comprobar la cobertura vial y el ajuste de OSRM, configurar una fuente de teselas OSM autorizada para el volumen previsto y hacer pruebas físicas en Android y iPhone.
