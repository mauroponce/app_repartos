# Demo comercial opcional

La demo usa una empresa ficticia separada dentro de `rutahoy_production` en el mismo VPS de `app.rutahoy.com`, mientras no haya clientes reales. `db:seed` no la crea. El generador no consulta Gemini ni LocationIQ; los pines son coordenadas ficticias aproximadas y los clientes demo se marcan confirmados sólo para permitir publicar rutas. **No representan domicilios reales verificados.** El lote de importación de muestra sí queda para revisión.

## Preparación

1. Completá el primer deploy de [DEPLOYMENT.md](DEPLOYMENT.md) y creá el superadmin. El deploy ya aplica migraciones y carga el catálogo. No uses `db:seed` para reiniciar demos.
2. Ingresá `DEMO_ADMIN_EMAIL`, `DEMO_ADMIN_PASSWORD` y `DEMO_DRIVER_PASSWORD` con los comandos interactivos de la sección 8 de la guía de despliegue. Los choferes usan `chofer1@demo.rutahoy.test` a `chofer5@demo.rutahoy.test`. No guardes contraseñas en el repositorio ni en un video.
3. Ejecutá `ALLOW_DEMO_IN_PRODUCTION=1 bin/rails demo:prepare` con esas variables cargadas. Anotá el ID de empresa que muestra el comando. El comando se detiene si ya existe una empresa marcada como demo, con el nombre reservado o si hay empresas no demo.

`ALLOW_DEMO_IN_PRODUCTION=1` habilita sólo la invocación de la tarea; no debe agregarse a `rutahoy.env`. La tarea se niega si la base contiene empresas no demo. Al incorporar clientes reales, dejá de reiniciar demos en esta base.

El escenario contiene 150 clientes ficticios en Banfield, Lomas de Zamora, Temperley, Adrogué y Quilmes; cinco vehículos y choferes; 150 visitas de hoy; rutas borrador, publicadas, en curso y finalizadas; cobranzas, cuatro fallos e incidencias abiertas/resuelta. Los primeros 100 clientes tienen recurrencia. Hay un lote de cinco clientes nuevos **preparado para revisión** en Importaciones. Es una simulación de la etapa posterior al procesamiento, sin archivo adjunto y sin consumo de APIs; no demuestra el tiempo ni la calidad de una importación real.

## Reinicio seguro

El borrado requiere el ID exacto y la frase `REINICIAR DEMO <ID>` en `DEMO_CONFIRMATION`. Ejemplo para ID 42:

```bash
ALLOW_DEMO_IN_PRODUCTION=1 DEMO_COMPANY_ID=42 DEMO_CONFIRMATION='REINICIAR DEMO 42' bin/rails demo:reset
```

La tarea comprueba `demo=true` y el nombre reservado antes de borrar. El catálogo y las otras empresas quedan intactos. Al recrear, el ID cambia. No hay borrado automático al crear ni al ejecutar seeds.

## Guion de 20 minutos

1. **0–3 min, importación:** en Clientes → Importaciones, abrí el lote preparado; mostrá filas, estado del pin, corrección manual y confirmación. Para enseñar la subida real, usá `docs/samples/clientes_importacion_rutahoy.xlsx` sólo si Gemini, LocationIQ, R2 y el job están disponibles; el procesamiento puede tardar y no forma parte del recorrido cronometrado.
2. **3–7 min, planificación:** abrí Planificar de hoy. Mostrá las 5 rutas y la ruta borrador; asigná vehículo/chofer, ejecutá la optimización y ajustá manualmente una parada. Los kilómetros y horarios son estimaciones.
3. **7–9 min, publicación:** publicá la ruta borrador. Explicá que la publicación real exige pines confirmados, vehículo y repartidor, y que los pines de demo no representan domicilios verificados.
4. **9–14 min, repartidor:** en otro perfil de navegador, ingresá como `chofer2@demo.rutahoy.test`. Mostrá hoja de ruta, navegación externa y cerrá una parada pendiente como entregada. Usá señal estable; la recuperación offline requiere validación en celular real. Si hay operaciones sin confirmar o rechazadas, el logout se bloquea hasta conciliarlas.
5. **14–17 min, seguimiento:** en el perfil admin, actualizá Seguimiento y comprobá el cierre y el cobro. Si Turbo Streams no actualiza en vivo, registrá el fallo; no afirmes sincronización instantánea.
6. **17–20 min, incidencia/resultados:** abrí Incidencias, resolvé un caso abierto y consultá Historial con la ruta finalizada.

La demo permite mostrar ambos roles sin exponer clientes reales. Usá perfiles de navegador separados para admin y chofer; al cambiar de repartidor en un mismo perfil, cerrá la sesión anterior sólo cuando la cola indique «Al día». Antes de cada reunión, verificá login, mapa, cola de jobs y el recorrido de cierre en los dos navegadores. No hagas una recarga sin señal como demostración de offline: los cierres guardados se conservan, pero el HTML de la hoja de ruta puede necesitar conexión para abrirse. La demo no sustituye las pruebas de seguridad y operación pendientes para un piloto.

## Guion de Fase 3: planilla diaria y resultados

Los 150 clientes ficticios ahora tienen códigos `DEMO-C001` a `DEMO-C150`. Después de `demo:prepare`, generá la planilla del **día siguiente** con `DEMO_COMPANY_ID=<ID> bin/rails demo:deliveries_sample`. El comando escribe `tmp/entregas_demo_150_<fecha>.csv`; el [ejemplo estático](samples/entregas_demo_150.csv) usa el 21/12/2026. Preferí regenerarla para que fecha, códigos y remitos coincidan con la jornada de la demo. La planilla contiene 150 filas, entre ellas dos preparadas para mostrar revisión: la fila 150 tiene un código de cliente inexistente y la fila 151 repite el código de entrega de la primera fila. Corregí el cliente a `DEMO-C149` y el código de la última entrega a `DEMO-AAAAMMDD-E150` usando la fecha de la planilla; después confirmá. No hay consultas a Gemini ni LocationIQ.

En Planificar, abrí **Importar entregas** y subí la planilla. Revisá conteos y filas problemáticas; confirmá y entrá a **Bandeja** para ver 150 entregas sin asignar. Creá o elegí cinco rutas borrador para la fecha de la planilla, asigná un grupo de entregas desde la bandeja o usá **Armar rutas** para el resto. Revisá pines y vehículos, publicá, abrí la hoja del repartidor para esa fecha, cerrá una visita y exportá el CSV de resultados por fecha. El archivo conserva códigos y remitos; si una visita reúne varios remitos, el cobro total de la parada aparece sólo una vez. No uses el mapa ficticio como prueba de exactitud vial.

### Cuatro ejemplos sobre la misma empresa ficticia

Usá la fecha de mañana y clientes `DEMO-C001`/`DEMO-C002` ya creados. Cargá cada planilla en un lote separado y evitá repetir los identificadores entre demostraciones.

| Caso | Columnas y fila de ejemplo |
| --- | --- |
| ERP | `Código entrega;Código cliente;Número remito;Fecha entrega;Bultos;Importe a cobrar` → `ERP-001;DEMO-C001;R-ERP-001;DD/MM/AAAA;3;12500` |
| Excel | `Código cliente;Número remito;Fecha entrega;Observaciones` → `DEMO-C002;R-EXCEL-001;DD/MM/AAAA;Dejar en recepción` |
| Manual sin remito | Planificar → **Parada puntual** → cliente `DEMO-C001`, fecha de mañana, remito vacío. |
| Varios remitos | En una sola planilla, dos filas para `DEMO-C002` y la misma fecha, con remitos `R-MULTI-001` y `R-MULTI-002`; al confirmar, verificá una parada y dos entregas. |

Antes de subir, reemplazá `DD/MM/AAAA` por la fecha elegida. Mostrá el CSV de resultados como estado de visita y cobro total; el resultado individual por remito figura «No registrado».

La ruta borrador de hoy incluye una parada ficticia con dos remitos `R-DEMO-A` y `R-DEMO-B`. Para mostrar un reintento, publicá esa ruta, cerrá la parada como **Reprogramada** para mañana y abrí la bandeja de mañana: aparecen las mismas dos entregas en una visita pendiente. Cerrá esa visita en el perfil del repartidor y exportá los resultados de mañana. El CSV conserva los códigos originales, la fecha original, el historial de visitas y los cobros por parada sin repetirlos. Hacé esta secuencia sólo en una demo descartable, porque modifica el estado de la ruta.

## Perfil agua y soda en Adrogué

Con las mismas tres variables de credenciales de la sección Preparación, ejecutá `bin/rails demo:prepare PROFILE=water` (en producción, agregá `ALLOW_DEMO_IN_PRODUCTION=1` y respetá la restricción de base sin empresas reales). `PROFILE=general` reproduce el escenario original y es el valor predeterminado. Sólo puede existir una empresa demo por base.

«Aguas del Sur — Demo RutaHoy» contiene 90 clientes ficticios de Adrogué, tres utilitarios y tres repartidores (`chofer1` a `chofer3` en `@demo.rutahoy.test`). Las coordenadas son aproximadas, generadas para la presentación; las calles son reales pero **no se verifican domicilios ni alturas**. La ruta del repartidor 1 está en curso, la del 2 queda en borrador para publicar y la del 3 está finalizada. Hay cobros en efectivo y transferencia, una entrega parcial, una ausencia con incidencia y un remito reprogramado con nueva visita pendiente para mañana. El retiro de envases se registra en notas; no hay saldo ni inventario de envases.

Para mostrar una nueva jornada, ejecutá `DEMO_COMPANY_ID=<ID> bin/rails demo:deliveries_sample`. Se genera `tmp/entregas_demo_90_<fecha>.csv`, con 90 filas fechadas mañana. Dos filas requieren revisión: la penúltima tiene el código de cliente `CODIGO-A-REVISAR` y la última repite el código de entrega de la primera. Corregilas antes de confirmar el lote. Luego abrí **Planificar → Importar entregas**, confirmá el lote, asigná entregas a los tres repartidores, revisá los pines y publicá las rutas. En otra sesión, ingresá como repartidor, cerrá una parada y verificá el cobro en Seguimiento. La ruta finalizada y el reintento se pueden consultar en Historial y en la bandeja de mañana.

Para reiniciar, usá `DEMO_COMPANY_ID=<ID> DEMO_CONFIRMATION='REINICIAR DEMO <ID>' bin/rails demo:reset` y después repetí `demo:prepare PROFILE=water`. En producción, agregá `ALLOW_DEMO_IN_PRODUCTION=1` a ambos comandos.
