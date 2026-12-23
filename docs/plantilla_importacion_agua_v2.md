# Plantilla de importación de agua V2

La [plantilla XLSX V2](../app/assets/templates/plantilla_importacion_agua_v2.xlsx) define un intercambio para empresas `water_delivery`. Sus hojas de datos se entregan vacías. Esta etapa sólo analiza y valida el archivo: **no existe confirmación ni persistencia de V2**. El importador V1 conserva su plantilla y funcionamiento. No se habilita el catálogo dinámico para empresas de otros rubros.

## Contrato general

Las hojas deben aparecer en el orden indicado, con los encabezados exactos en la primera fila, sin columnas adicionales. `INSTRUCCIONES` debe indicar `2` en B1. Los códigos son **texto**, no números: `0007` y `7` son distintos. Todos los códigos son referencias internas del archivo, no identificadores de base de datos. No se relaciona ningún producto histórico por su nombre.

Una celda vacía es desconocida o no informada; `0` es conocido y equivale a cero. No se deben inventar direcciones, precios, saldos, cantidades, fechas ni frecuencias. Los campos obligatorios desconocidos deben quedar vacíos y serán informados como errores para su resolución. No se admiten fórmulas. Límite: archivo de 5 MB, contenido descomprimido de 50 MB, 1000 componentes ZIP, 10.000 filas de datos y 32 columnas por hoja, y 1000 caracteres por celda.

Los importes son ARS no negativos, máximo 9999999999,99 y hasta dos decimales: `1500`, `1500,50`, `1500.50` o `1.500,50`. `1.234` es ambiguo y se rechaza. Las cantidades son enteros entre 0 y 2147483647, salvo los envases por unidad y el orden, que deben ser positivos.

### CLIENTES

| Columna, en orden | Contrato |
| --- | --- |
| Código cliente | Obligatorio, texto único. |
| Nombre | Obligatorio. |
| Teléfono | Opcional; conservar como texto. |
| Calle | Obligatoria. |
| Altura | Opcional. |
| Localidad | Obligatoria; su pertenencia al catálogo se verificará en una etapa posterior. |
| Detalles del domicilio | Opcional. |
| Observaciones | Opcional. |
| Deuda inicial | Importe opcional. |
| Saldo a favor inicial | Importe opcional; no puede ser positivo si la deuda también lo es. |

### PRODUCTOS

| Columna, en orden | Contrato |
| --- | --- |
| Código producto | Obligatorio, texto único. |
| Nombre | Obligatorio. |
| Unidad de venta | Obligatoria: `unit`, `pack` o `crate`. |
| Precio en ARS | Obligatorio para productos no históricos; opcional para históricos. |
| Código tipo de envase | Referencia opcional a TIPOS_DE_ENVASE. |
| Envases por unidad de venta | Entero positivo obligatorio si hay tipo de envase; vacío para descartables. |
| Activo | Obligatorio: `Sí` o `No`. |
| Identidad histórica | Opcional: `water_20l` o `water_12l`, única por identidad. |

Cada producto histórico debe usar `unit`, un envase por unidad y un tipo de envase con la misma identidad histórica. Sus precios y estado actuales dependen de la configuración de empresa; la futura etapa de revisión deberá conciliar esa fuente de verdad. Un producto descartable se representa sin tipo ni cantidad de envases; esto no crea movimientos de envases.

### TIPOS_DE_ENVASE

| Columna, en orden | Contrato |
| --- | --- |
| Código tipo de envase | Obligatorio, texto único. |
| Nombre | Obligatorio. |
| Identidad histórica | Opcional: `water_20l` o `water_12l`, única por identidad. |

### CONSUMOS_HABITUALES

| Columna, en orden | Contrato |
| --- | --- |
| Código cliente | Obligatorio, referencia a CLIENTES. |
| Código producto | Obligatorio, referencia a PRODUCTOS. La combinación con cliente no puede repetirse. |
| Cantidad habitual | Entero no negativo opcional. |
| Precio especial en ARS | Importe opcional. Es válido informar sólo precio especial. |

Al menos una de las dos últimas columnas debe estar informada. Cero es un valor informado.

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
| Repartidor | Obligatorio, nombre; la futura revisión verificará su identidad en la empresa. |
| Día de entrega | Obligatorio: Lunes, Martes, Miércoles, Jueves, Viernes, Sábado o Domingo. |
| Frecuencia | Obligatoria: Semanal o Quincenal. |
| Fecha de próxima visita | Fecha Excel, `AAAA-MM-DD` o `DD/MM/AAAA`; obligatoria para Quincenal y debe coincidir con el día. |
| Orden habitual | Entero positivo opcional; no puede coincidir con el de otro recorrido del mismo repartidor y día si sus recurrencias pueden coincidir. |
| Franja horaria | Opcional: Mañana, Tarde, Sin horario, Cualquier horario, `HH:MM` o `HH:MM a HH:MM`. |

No se admiten dos recorridos del mismo cliente y día. Dos recorridos quincenales en fases opuestas pueden compartir orden; uno semanal coincide con ambas fases.

### INSTRUCCIONES

B1 contiene la versión `2`. La hoja entregada describe campos, obligatoriedad, valores, ejemplos y reglas de datos desconocidos. Los ejemplos están únicamente en esta hoja.

## Uso técnico

`Imports::ParseWaterWorkbookV2.new(io: archivo).call` devuelve `clients`, `products`, `container_types`, `usual_consumptions`, `opening_containers`, `routes` y `errors`. Las filas contienen `row_number` y `data` con los encabezados anteriores como claves; los clientes también conservan `routes`. Códigos son cadenas, cantidades enteros, importes `BigDecimal`, fechas `Date`, activo booleano y valores desconocidos `nil`. El resto de los textos de recorridos se conserva para su revisión. Cada error contiene `sheet`, `row`, `column`, `value` y `message`. Pueden devolverse datos parciales junto con errores: no deben utilizarse como importación confirmada.

El parser no consulta ni modifica registros, no valida que localidades o repartidores existan en una empresa ni concilia precios históricos con su configuración. La revisión y persistencia V2 quedan pendientes, incluidos los controles de multitenencia y la creación de movimientos financieros y de envases. La revisión y confirmación V1 no deben recibir resultados V2.

## Prompt reutilizable para ChatGPT

> Transformá los archivos de esta distribuidora en un único XLSX usando exactamente la plantilla RutaHoy V2 adjunta. Conservá las siete hojas, su orden y encabezados; completá sólo las hojas de datos. Leé la hoja INSTRUCCIONES y aplicá el contrato de `docs/plantilla_importacion_agua_v2.md`. Usá códigos de texto únicos y consistentes entre hojas, preservando ceros iniciales. No inventes valores ausentes: dejalos vacíos y enumerá aparte los datos obligatorios faltantes o ambiguos. Un cero sólo se carga cuando está explícitamente confirmado. No infieras identidades históricas por nombre. Normalizá unidades a `unit`, `pack` o `crate`, frecuencias a Semanal o Quincenal y fechas a AAAA-MM-DD cuando la fuente sea inequívoca. Respetá importes y cantidades originales, sin fórmulas. Si no podés construir el XLSX, informalo sin afirmar que lo generaste. Entregá el archivo y una lista de dudas pendientes.

## Pruebas y PostgreSQL

Los tests que revierten y reaplican migraciones pueden dejar planes preparados de PostgreSQL incompatibles con el esquema y provocar `ActiveRecord::PreparedStatementCacheExpired` en otros tests de la suite. Es una fragilidad preexistente, no específica del parser. Ejecutar pruebas en una base de test aislada y nueva, siguiendo el README; para diagnosticar la suite completa puede deshabilitarse `prepared_statements` en la conexión de test. No utilizar una base de desarrollo o producción.
