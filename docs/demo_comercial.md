# Demo comercial opcional

La demo usa una empresa ficticia separada dentro de `rutahoy_production` en el mismo VPS de `app.rutahoy.com`, mientras no haya clientes reales. `db:seed` no la crea. El generador no consulta servicios externos; los pines son coordenadas ficticias aproximadas y los clientes demo se marcan confirmados para mostrar recorridos disponibles. **No representan domicilios reales verificados.** El perfil general incluye un lote de importación de muestra preparado para revisión.

## Preparación

1. Completá el primer deploy de [DEPLOYMENT.md](DEPLOYMENT.md) y creá el superadmin. El deploy ya aplica migraciones y carga el catálogo. No uses `db:seed` para reiniciar demos.
2. Ingresá `DEMO_ADMIN_EMAIL`, `DEMO_ADMIN_PASSWORD` y `DEMO_DRIVER_PASSWORD` con los comandos interactivos de la sección 8 de la guía de despliegue. Los choferes usan `chofer1@demo.rutahoy.test` a `chofer5@demo.rutahoy.test`. No guardes contraseñas en el repositorio ni en un video.
3. Ejecutá `ALLOW_DEMO_IN_PRODUCTION=1 bin/rails demo:prepare` con esas variables cargadas. Anotá el ID de empresa que muestra el comando. El comando se detiene si ya existe una empresa marcada como demo, con el nombre reservado o si hay empresas no demo.

`ALLOW_DEMO_IN_PRODUCTION=1` habilita sólo la invocación de la tarea; no debe agregarse a `rutahoy.env`. La tarea se niega si la base contiene empresas no demo. Al incorporar clientes reales, dejá de reiniciar demos en esta base.

El escenario contiene 150 clientes ficticios en Banfield, Lomas de Zamora, Temperley, Adrogué y Quilmes; cinco repartidores; 150 visitas de hoy; recorridos pendientes de inicio, en curso y finalizados; cobranzas, cuatro fallos e incidencias abiertas/resuelta. Los primeros 100 clientes tienen recurrencia. Hay un lote de cinco clientes nuevos **preparado para revisión** en Importaciones. Es una simulación de la etapa posterior al procesamiento, sin archivo adjunto y sin consumo de APIs; no demuestra el tiempo ni la calidad de una importación real.

## Reinicio seguro

El borrado requiere el ID exacto y la frase `REINICIAR DEMO <ID>` en `DEMO_CONFIRMATION`. Ejemplo para ID 42:

```bash
ALLOW_DEMO_IN_PRODUCTION=1 DEMO_COMPANY_ID=42 DEMO_CONFIRMATION='REINICIAR DEMO 42' bin/rails demo:reset
```

La tarea comprueba `demo=true` y el nombre reservado antes de borrar. El catálogo y las otras empresas quedan intactos. Al recrear, el ID cambia. No hay borrado automático al crear ni al ejecutar seeds.

## Guion prioritario: distribuidora de agua

### Conversación y demostración breve (5 a 10 minutos)

Preguntá primero: ¿cómo organizan hoy los repartos?, ¿quién los prepara y cuánto tarda?, ¿cómo recuerdan las visitas?, ¿qué pasa si falta alguien?, ¿cómo registran deudas y envases?, ¿qué tarea molesta más? Elegí un solo problema para mostrar. En 2 minutos enseñá los clientes y recurrencias; en 2, la jornada preparada y una excepción; en 2, el recorrido del repartidor y su cierre; reservá 1 minuto para la puesta en marcha asistida. Mostrá ventas, cobros o envases sólo si surgieron en la conversación. Terminá acordando qué resultado comprobarán en la prueba.

| Si hoy usan… | Mostrá | Evitá prometer |
| --- | --- | --- |
| Cuadernos | Pasar un listado a clientes, días habituales y repartidor; jornada preparada. | Digitalización sin revisión de domicilios o duplicados. |
| Excel | Vista previa de importación, normalización y preservación del orden conocido. | Compatibilidad perfecta con cualquier planilla sin preparación. |
| WhatsApp | Agregar una visita del día y mostrar cómo llega al recorrido conectado. | Cambios instantáneos en un teléfono sin señal. |
| Otro sistema | Usar su exportación para organizar recorridos; sumar controles gradualmente. | Integración automática no implementada. |

Los números y personas de la demo son ficticios. No presentar sus ventas o ahorros como resultados de clientes reales.

Prepará el perfil `PROFILE=water` con las mismas credenciales y restricciones de producción anteriores. West Water contiene **90 clientes, tres repartidores** (`chofer1` a `chofer3`); los datos y pines son ficticios. Los estados varían y las acciones modifican la demo: revisá los datos antes de cada presentación. El perfil general es el predeterminado. La tarea `demo:deliveries_sample` corresponde al perfil general.

1. En **Clientes**, mostrá el alta de un cliente nuevo o existente, consumo habitual y apertura conocida o desconocida de envases y cuenta. Mostrá la importación CSV/XLSX y su revisión; usar un archivo ficticio preparado para la demostración. La normalización es local; la geocodificación real depende de LocationIQ.
2. En **Clientes** y **Repartos / Mapa**, mostrá cómo las recurrencias preparan la jornada, conservan repartidores y órdenes habituales y permiten sumar cambios. Explicá la diferencia entre consumo estimado y cantidad confirmada. Mostrá una ausencia desde **Repartidores** y cuándo administración debe resolver una visita sin destino.
3. En la PWA, con otro perfil de navegador, abrí el recorrido disponible sin publicación manual y cerrá una visita con bidones entregados y envases retirados. Mostrá una entrega parcial con pendientes confirmados o una visita sin compra según el escenario disponible.
4. Registrá efectivo y/o transferencia; revisá la transferencia desde administración. En **Clientes / Cobranzas**, mostrá deuda, filtros, búsqueda, pago y cuenta individual; distinguí saldo confirmado y transferencia pendiente.
5. En **Repartos / Tabla**, revisá resultado y rendición del día, con efectivo y transferencias separados. Mostrá Incidencias y un reintento si existe.
6. Explicá la recuperación con la hoja abierta: sin señal el cierre queda pendiente; al reconectar se sincroniza. Un conflicto requiere revisión administrativa y, si corresponde, conciliación como duplicado. Revisá evidencias por separado. No prometas recuperar todos los rechazos ni demuestres una recarga completamente offline como garantizada.

## Guion separado: reparto general

Con `PROFILE=general`, mostrá Clientes e importación, **Repartos / Mapa** para consultar la jornada preparada y resolver excepciones, cierre desde la PWA y **Repartos / Tabla** para resultados y rendición. La demo general incluye 150 clientes y cinco repartidores. Una visita puede agrupar remitos: el cobro pertenece a la visita y una entrega parcial con varios remitos requiere selección administrativa de los pendientes. Se puede generar una planilla con `DEMO_COMPANY_ID=<ID> bin/rails demo:deliveries_sample` y revisarla antes de confirmar.

Usá perfiles de navegador separados y cerrá sesión sólo con la cola al día. Verificá login, mapas, jobs y cierres antes de cada reunión. El escenario ficticio no valida domicilios, calidad de importación ni pruebas de campo. Para reiniciar, seguí el procedimiento seguro anterior; en agua agregá `PROFILE=water` al volver a preparar.

## Escenarios para pruebas piloto

Usá el perfil ficticio de agua y ajustá sus permisos en Super Admin antes de cada recorrido; no cargues estos datos en cuentas reales.

1. **Solo recorridos:** activá «solo organizar recorridos», conservá el alta de clientes y recorré la lista sin confirmar visitas. Cambiá la visita seleccionada, reabrí la PWA y comprobá que conserva la posición. Registrá excepciones y terminá con la confirmación conjunta de las visitas efectivamente realizadas.
2. **Solo ventas:** desactivá «solo recorridos» y elegí «Registrar ventas». Mostrá la venta habitual con precios previstos y una venta modificada desde el cierre completo. No registres cobros ni devoluciones ficticias.
3. **Ventas, cobros y envases:** elegí «Registrar ventas, cobros y envases». Mostrá una operación compacta con efectivo o transferencia y vacíos realmente retirados. Para pago mixto o cobro de deuda usá el cierre completo o la cobranza independiente autorizada.
4. **Trabajo por excepciones:** con un repartidor que conoce su zona, usá navegación solo si hace falta. Registrá «No atendió» o «Volver más tarde» y comprobá que una visita seleccionada no aumenta el progreso confirmado.
5. **Sin conexión:** abrí la hoja con señal, desconectá el dispositivo, guardá visitas y reconectá. Distinguí «Guardado en el teléfono» de la confirmación del servidor; una operación rechazada requiere revisión.
