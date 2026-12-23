# Plantilla de importación de agua V2

La [plantilla XLSX V2](../app/assets/templates/plantilla_importacion_agua_v2.xlsx) define un intercambio para empresas `water_delivery`. Sus hojas de datos se entregan vacías. Esta etapa analiza el archivo y ofrece una revisión parcial de clientes, productos y envases contra la empresa: **no existe confirmación ni persistencia de V2**. El importador V1 conserva su plantilla y funcionamiento. No se habilita el catálogo dinámico para empresas de otros rubros.

## Contrato general

Las hojas deben aparecer en el orden indicado, con los encabezados exactos en la primera fila, sin columnas adicionales. `INSTRUCCIONES` debe indicar `2` en B1. Los códigos son **texto**, no números: `0007` y `7` son distintos. Todos los códigos son referencias internas del archivo, no identificadores de base de datos. No se relaciona ningún producto histórico por su nombre.

Una celda vacía es información no proporcionada (`nil`); `0` es un valor informado igual a cero, `No` es falso y `Sí` es verdadero. No se deben inventar direcciones, precios, saldos, cantidades, fechas ni frecuencias. El parser exige sólo los identificadores de cada fila y el día de un recorrido; valida los demás campos cuando se informan. La futura revisión contra la empresa deberá exigir los datos necesarios para crear cada registro y, para uno existente, conservar el valor anterior de cada campo vacío. No se admiten fórmulas. Límite: archivo de 5 MB, contenido descomprimido de 50 MB, 1000 componentes ZIP, 10.000 filas de datos y 32 columnas por hoja, y 1000 caracteres por celda.

Los importes son ARS no negativos, máximo 9999999999,99 y hasta dos decimales: `1500`, `1500,50`, `1500.50` o `1.500,50`. `1.234` es ambiguo y se rechaza. Las cantidades son enteros entre 0 y 2147483647, salvo los envases por unidad y el orden, que deben ser positivos.

### CLIENTES

| Columna, en orden | Contrato |
| --- | --- |
| Código cliente | Obligatorio, texto único. |
| Nombre | Necesario para crear; vacío conserva el anterior al actualizar. |
| Teléfono | Opcional; conservar como texto. |
| Calle | Necesaria para crear; vacío conserva la anterior al actualizar. |
| Altura | Opcional. |
| Localidad | Necesaria para crear; su pertenencia al catálogo se verificará en una etapa posterior. |
| Detalles del domicilio | Opcional. |
| Observaciones | Opcional. |
| Deuda inicial | Importe opcional. |
| Saldo a favor inicial | Importe opcional; no puede ser positivo si la deuda también lo es. |

### PRODUCTOS

| Columna, en orden | Contrato |
| --- | --- |
| Código producto | Obligatorio, texto único. |
| Nombre | Necesario para crear. |
| Unidad de venta | Necesaria para crear: `unit`, `pack` o `crate`. |
| Precio en ARS | Necesario para crear productos no históricos; opcional para históricos. |
| Código tipo de envase | Referencia opcional a TIPOS_DE_ENVASE. |
| Envases por unidad de venta | Entero positivo si se informa. |
| Activo | `Sí` o `No`, o booleano nativo de Excel `TRUE` o `FALSE`, si se informa; necesario para crear. Los booleanos se rechazan en las demás columnas. |
| Identidad histórica | Opcional: `water_20l` o `water_12l`, única por identidad. |

Un producto nuevo con tipo y cantidad es retornable; si ambos están vacíos es descartable. Una configuración parcial queda sujeta a revisión contra la empresa y debe bloquearse si no puede resolverse. En un producto existente, ambos campos vacíos conservan la configuración; cuando se informa alguno, la futura revisión debe validar la configuración efectiva. No se puede eliminar la configuración con celdas vacías: el cambio de retornable a descartable debe realizarse por el circuito administrativo.

Cada producto histórico debe usar `unit`, un envase por unidad y un tipo con la misma identidad histórica. El parser rechaza valores informados incompatibles; la futura revisión completará y validará los omitidos contra la empresa. Sus precios y estado dependen de la configuración de empresa. Estos datos no crean movimientos de envases.

### TIPOS_DE_ENVASE

| Columna, en orden | Contrato |
| --- | --- |
| Código tipo de envase | Obligatorio, texto único. |
| Nombre | Necesario para crear; vacío conserva el anterior al actualizar. |
| Identidad histórica | Opcional: `water_20l` o `water_12l`, única por identidad. |

### CONSUMOS_HABITUALES

| Columna, en orden | Contrato |
| --- | --- |
| Código cliente | Obligatorio, referencia a CLIENTES. |
| Código producto | Obligatorio, referencia a PRODUCTOS. La combinación con cliente no puede repetirse. |
| Cantidad habitual | Entero no negativo opcional. |
| Precio especial en ARS | Importe opcional. Es válido informar sólo precio especial. |

Para crear la configuración, al menos una de las dos últimas columnas debe estar informada; la futura revisión contra la empresa verificará esta condición. En una actualización, los vacíos conservan los valores existentes. Cero es un valor informado.

### ENVASES_INICIALES

| Columna, en orden | Contrato |
| --- | --- |
| Código cliente | Obligatorio, referencia a CLIENTES. |
| Código tipo de envase | Obligatorio, referencia a TIPOS_DE_ENVASE. La combinación con cliente no puede repetirse. |
| Cantidad inicial | Entero no negativo opcional. Vacío indica saldo desconocido; cero indica saldo conocido igual a cero. |

### RECORRIDOS

| Columna, en orden | Contrato |
| --- | --- |
| Código cliente | Obligatorio, referencia a CLIENTES. |
| Repartidor | Nombre; necesario para una recurrencia nueva y conservado al actualizar si está vacío. La futura revisión verificará su identidad en la empresa. |
| Día de entrega | Obligatorio: Lunes, Martes, Miércoles, Jueves, Viernes, Sábado o Domingo. |
| Frecuencia | Semanal o Quincenal si se informa; necesaria para una recurrencia nueva. |
| Fecha de próxima visita | Fecha Excel, `AAAA-MM-DD` o `DD/MM/AAAA`; si se informa debe coincidir con el día. La revisión exigirá una fase para una nueva recurrencia quincenal. |
| Orden habitual | Entero positivo opcional; no puede coincidir con el de otro recorrido del mismo repartidor y día si sus recurrencias pueden coincidir. |
| Franja horaria | Opcional: Mañana, Tarde, Sin horario, Cualquier horario, `HH:MM` o `HH:MM a HH:MM`. |

No se admiten dos recorridos del mismo cliente y día. Dos recorridos quincenales en fases opuestas pueden compartir orden; uno semanal coincide con ambas fases. Si falta repartidor, frecuencia, fase u orden, la revisión contra la empresa deberá completar los valores existentes y comprobar posibles conflictos. Nunca se inventa la fecha.

### INSTRUCCIONES

B1 contiene la versión `2`. La hoja entregada describe campos, obligatoriedad, valores, ejemplos y reglas de datos desconocidos. Los ejemplos están únicamente en esta hoja. El contenido de la plantilla y este documento describen el mismo contrato.

## Uso técnico

`Imports::ParseWaterWorkbookV2.new(io: archivo).call` devuelve `clients`, `products`, `container_types`, `usual_consumptions`, `opening_containers`, `routes` y `errors`. Las filas contienen `row_number` y `data` con los encabezados anteriores como claves; los clientes también conservan `routes`. Códigos son cadenas, cantidades enteros, importes `BigDecimal`, fechas `Date`, activo booleano y valores desconocidos `nil`. El resto de los textos de recorridos se conserva para su revisión. Cada error contiene `sheet`, `row`, `column`, `value` y `message`. Pueden devolverse datos parciales junto con errores: no deben utilizarse como importación confirmada.

El parser no consulta ni modifica registros, no valida que localidades o repartidores existan en una empresa ni concilia precios históricos con su configuración. La revisión y confirmación V1 no deben recibir resultados V2.

`Imports::ReviewWaterWorkbookV2.new(company: empresa, parsed: resultado).call` realiza una **revisión parcial, no confirmable** y sin escrituras. Devuelve `clients`, `products`, `container_types`, `warnings` y `errors`; cada fila incluye acción (`create`, `update`, `unchanged` o `conflict`), identificador resuelto, valores `existing`, `proposed` y `effective`, y errores. `partial?` siempre es verdadero y `confirmable?` siempre es falso. Los clientes indican `address_changed`, para que una futura confirmación aplique el circuito de cambios de domicilio; no se geocodifica ni confirma ubicación.

Los códigos externos son opcionales en registros existentes y únicos dentro de cada empresa. Los códigos del archivo se comparan como texto, con ceros iniciales. Los históricos se identifican por `historical_key`; cuando aún no tienen código externo, `explicit_code_binding` marca la vinculación propuesta. Si el código y la identidad histórica discrepan, o si una creación podría duplicar un registro sin código, se informa un conflicto. Una coincidencia por nombre o domicilio nunca vincula registros automáticamente. Un valor vacío conserva el dato existente; cero y `false` son valores informados. Un tipo de envase nuevo del mismo archivo se representa por su código hasta que una etapa posterior pueda asignarle identificador.

Esta revisión no verifica consumos, precios especiales, saldos, movimientos ni recorridos, y no crea ni modifica registros. Falta implementar la revisión completa, su revalidación transaccional y la persistencia; no debe utilizarse esta previsualización como autorización de importación.

## Prompt reutilizable para ChatGPT

> Transformá los archivos de esta distribuidora en un único XLSX usando exactamente la plantilla RutaHoy V2 adjunta. Conservá las siete hojas, su orden y encabezados; completá sólo las hojas de datos. Leé la hoja INSTRUCCIONES y aplicá el contrato de `docs/plantilla_importacion_agua_v2.md`. Usá códigos de texto únicos y consistentes entre hojas, preservando ceros iniciales. No inventes valores ausentes: dejalos vacíos y enumerá aparte los identificadores faltantes, los datos necesarios para registros nuevos y los valores ambiguos. Los vacíos en actualizaciones conservan el dato anterior; no los reemplaces por cero ni por No. Un cero sólo se carga cuando está explícitamente confirmado. No infieras identidades históricas por nombre. Normalizá unidades a `unit`, `pack` o `crate`, frecuencias a Semanal o Quincenal y fechas a AAAA-MM-DD cuando la fuente sea inequívoca. Respetá importes y cantidades originales, sin fórmulas. Si no podés construir el XLSX, informalo sin afirmar que lo generaste. Entregá el archivo y una lista de dudas pendientes.

## Pruebas y PostgreSQL

Los tests que revierten y reaplican migraciones pueden dejar planes preparados de PostgreSQL incompatibles con el esquema y provocar `ActiveRecord::PreparedStatementCacheExpired` en otros tests de la suite. Es una fragilidad preexistente, no específica del parser. Ejecutar pruebas en una base de test aislada y nueva, siguiendo el README; para diagnosticar la suite completa puede deshabilitarse `prepared_statements` en la conexión de test. No utilizar una base de desarrollo o producción.
