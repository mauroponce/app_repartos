# Plantilla de importación de agua V2

La [plantilla XLSX V2](../app/assets/templates/plantilla_importacion_agua_v2.xlsx) define un intercambio para empresas `water_delivery`. Sus hojas de datos se entregan vacías. El parser, la revisión integral y la confirmación interna transaccional están disponibles para V2; todavía no hay interfaz ni endpoint de confirmación. El importador V1 conserva su plantilla y funcionamiento. No se habilita el catálogo dinámico para empresas de otros rubros.

## Contrato general

Las hojas deben aparecer en el orden indicado, con los encabezados exactos en la primera fila, sin columnas adicionales. `INSTRUCCIONES` debe indicar `2` en B1. Los códigos son **texto**, no números: `0007` y `7` son distintos. Todos los códigos son referencias internas del archivo, no identificadores de base de datos. No se relaciona ningún producto histórico por su nombre.

Una celda vacía es información no proporcionada (`nil`); `0` es un valor informado igual a cero, `No` es falso y `Sí` es verdadero. No se deben inventar direcciones, precios, saldos, cantidades, fechas ni frecuencias. El parser exige sólo los identificadores de cada fila y el día de un recorrido; valida los demás campos cuando se informan. La revisión contra la empresa exige los datos necesarios para crear cada registro y, para uno existente, conservar el valor anterior de cada campo vacío. No se admiten fórmulas. Límite: archivo de 5 MB, contenido descomprimido de 50 MB, 1000 componentes ZIP, 10.000 filas de datos y 32 columnas por hoja, y 1000 caracteres por celda.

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
| Activo | `Sí` o `No`, o booleano nativo de Excel `TRUE` o `FALSE`, si se informa. Debe coincidir con la disponibilidad vigente; el retiro y la reactivación se hacen desde Productos. Los booleanos se rechazan en las demás columnas. |
| Identidad histórica | Opcional: `water_20l` o `water_12l`, única por identidad. |

Un producto nuevo con tipo y cantidad es retornable; si ambos están vacíos es descartable. Una configuración parcial queda sujeta a revisión contra la empresa y debe bloquearse si no puede resolverse. En un producto existente, ambos campos vacíos conservan la configuración; cuando se informa alguno, la revisión valida la configuración efectiva. No se puede eliminar la configuración con celdas vacías: el cambio de retornable a descartable debe realizarse por el circuito administrativo.

Cada producto histórico debe usar `unit`, un envase por unidad y un tipo con la misma identidad histórica. El parser rechaza valores informados incompatibles; la revisión completa y valida los omitidos contra la empresa. Sus precios y estado dependen de la configuración de empresa. Estos datos no crean movimientos de envases.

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
| Precio especial en ARS | Columna heredada para compatibilidad con archivos anteriores. El importe se conserva, pero no se aplica a nuevas visitas. |

Para crear la configuración, al menos una de las dos últimas columnas debe estar informada; la revisión contra la empresa verifica esta condición. En una actualización, los vacíos conservan los valores existentes. Cero es un valor informado.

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
| Repartidor | Nombre; necesario para una recurrencia nueva y conservado al actualizar si está vacío. La revisión verifica su identidad en la empresa. |
| Día de entrega | Obligatorio: Lunes, Martes, Miércoles, Jueves, Viernes, Sábado o Domingo. |
| Frecuencia | Semanal o Quincenal si se informa; necesaria para una recurrencia nueva. |
| Fecha de próxima visita | Fecha Excel, `AAAA-MM-DD` o `DD/MM/AAAA`; si se informa debe coincidir con el día. La revisión exige una fase para una nueva recurrencia quincenal. |
| Orden habitual | Entero positivo opcional; no puede coincidir con el de otro recorrido del mismo repartidor y día si sus recurrencias pueden coincidir. |
| Franja horaria | Opcional: Mañana, Tarde, Sin horario, Cualquier horario, `HH:MM` o `HH:MM a HH:MM`. |

No se admiten dos recorridos del mismo cliente y día. Dos recorridos quincenales en fases opuestas pueden compartir orden; uno semanal coincide con ambas fases. Si falta repartidor, frecuencia, fase u orden, la revisión contra la empresa deberá completar los valores existentes y comprobar posibles conflictos. Una semanal nueva sin fecha utiliza la fecha de referencia de la revisión; esa misma fecha se conserva en la confirmación. Nunca se inventa una fase quincenal.

### INSTRUCCIONES

B1 contiene la versión `2`. La hoja entregada describe campos, obligatoriedad, valores, ejemplos y reglas de datos desconocidos. Los ejemplos están únicamente en esta hoja. El contenido de la plantilla y este documento describen el mismo contrato.

## Uso técnico

`Imports::ParseWaterWorkbookV2.new(io: archivo).call` devuelve `clients`, `products`, `container_types`, `usual_consumptions`, `opening_containers`, `routes` y `errors`. Las filas contienen `row_number` y `data` con los encabezados anteriores como claves; los clientes también conservan `routes`. Códigos son cadenas, cantidades enteros, importes `BigDecimal`, fechas `Date`, activo booleano y valores desconocidos `nil`. El resto de los textos de recorridos se conserva para su revisión. Cada error contiene `sheet`, `row`, `column`, `value` y `message`. Pueden devolverse datos parciales junto con errores: no deben utilizarse como importación confirmada.

El parser no consulta ni modifica registros, no valida que localidades o repartidores existan en una empresa ni concilia precios históricos con su configuración. La revisión y confirmación V1 no deben recibir resultados V2.

`Imports::ReviewWaterWorkbookV2.new(company: empresa, parsed: resultado).call` realiza una revisión integral sin escrituras. Devuelve `clients`, `products`, `container_types`, `consumptions`, `special_prices`, `monetary_openings`, `container_openings`, `routes`, `warnings` y `errors`. Cada fila indica `action` (`create`, `update`, `unchanged` o `conflict`), `record_id`, `existing`, `proposed`, `effective`, `references`, `errors` y `warnings`. Los precios especiales heredados son una selección de los consumos, no registros adicionales ni precios operativos nuevos. `complete?` indica que se revisaron todas las hojas; `valid?` además exige ausencia de errores. `confirmable?` sigue siendo falso para evitar habilitar la confirmación en interfaces existentes; el circuito interno usa una referencia de aprobación firmada. Los errores del parser impiden completar la revisión. Los clientes indican `address_changed`; no se geocodifica ni confirma ubicación.

Los códigos externos se comparan como texto dentro de la empresa, incluidos los ceros iniciales. Se buscan posibles duplicados de clientes con o sin código y entre filas nuevas o actualizadas; una coincidencia ambigua bloquea la fila, sin vincular ni fusionar clientes. Los históricos de productos y envases se identifican por `historical_key`, nunca sólo por nombre; `explicit_code_binding` identifica una vinculación propuesta de un histórico sin código. Las referencias a registros nuevos se conservan por código y los conflictos se propagan a sus dependientes. Un producto descartable nuevo conserva el valor técnico predeterminado de `containers_per_unit`; esto no representa envases ni genera movimientos.

Los consumos permiten conservar un precio especial heredado; al actualizar, un vacío conserva el valor anterior y cero es explícito. Las ventas nuevas usan el precio general del catálogo. Las cantidades históricas se revisan junto con los campos legados del cliente. En `ENVASES_INICIALES`, vacío significa desconocido y `0` confirma cero. La confirmación crea una cantidad estructurada y un movimiento de apertura por tipo, sin modificar observaciones libres. Una reimportación idéntica no duplica movimientos; si un cliente ya tiene actividad o una cantidad distinta, se requiere revisión manual. La cuenta monetaria sigue su circuito independiente.

Los recorridos se identifican por cliente y día. El repartidor debe ser activo, inequívoco y de la empresa; una recurrencia existente conserva los campos omitidos y no se reactiva automáticamente. Una quincenal nueva o un cambio que requiera fase nueva exige fecha explícita; una existente conserva su fase si se omite. Se comprueba el orden efectivo contra las filas y recurrencias existentes, considerando repartidor, día, inicio, fin y fase. Los recorridos ausentes no se eliminan.

La revisión no crea ni modifica registros. Para confirmar internamente, un administrador activo de la empresa o un Super Admin activo debe conservar el mismo resultado normalizado y ejecutar:

```ruby
approval = Imports::ApproveWaterWorkbookV2.new(company: company, parsed: parsed, actor: actor).call
batch = Imports::CommitWaterWorkbookV2.new(company: company, parsed: parsed, actor: actor,
  import_key: stable_import_id, approval_reference: approval.reference).call
```

La referencia firmada vincula empresa, operador, datos, fecha y revisión; la confirmación vuelve a revisar bajo bloqueos y rechaza cambios. El identificador identifica el intento: repetir la misma aprobación devuelve la auditoría anterior; datos o revisión distintos requieren otro identificador. Las aperturas nuevas incluyen evidencia persistente incluso cuando son cero, sin asientos financieros inválidos; las reimportaciones comparan la apertura original y conservan el saldo actual. No se reconstruye evidencia para aperturas históricas desconocidas. La auditoría registra al operador real; cuando es Super Admin, los movimientos de dominio conservan su actor vacío en vez de atribuirse a otro usuario. La migración `CreateWaterWorkbookV2Audits` crea las tablas de auditoría y evidencia separadas de V1.

La interfaz de Super Admin permite cargar, revisar y confirmar V2 para empresas de agua. No ejecuta geocodificación, materializa visitas ni publica rutas; la configuración de productos adicionales conserva sus reglas vigentes.

## Prompt reutilizable para ChatGPT

> Transformá los archivos de esta distribuidora en un único XLSX usando exactamente la plantilla RutaHoy V2 adjunta. Conservá las siete hojas, su orden y encabezados; completá sólo las hojas de datos. Leé la hoja INSTRUCCIONES y aplicá el contrato de `docs/plantilla_importacion_agua_v2.md`. Usá códigos de texto únicos y consistentes entre hojas, preservando ceros iniciales. No inventes valores ausentes: dejalos vacíos y enumerá aparte los identificadores faltantes, los datos necesarios para registros nuevos y los valores ambiguos. Los vacíos en actualizaciones conservan el dato anterior; no los reemplaces por cero ni por No. Un cero sólo se carga cuando está explícitamente confirmado. No infieras identidades históricas por nombre. Normalizá unidades a `unit`, `pack` o `crate`, frecuencias a Semanal o Quincenal y fechas a AAAA-MM-DD cuando la fuente sea inequívoca. Respetá importes y cantidades originales, sin fórmulas. Si no podés construir el XLSX, informalo sin afirmar que lo generaste. Entregá el archivo y una lista de dudas pendientes.

## Pruebas y PostgreSQL

Los tests que revierten y reaplican migraciones pueden dejar planes preparados de PostgreSQL incompatibles con el esquema y provocar `ActiveRecord::PreparedStatementCacheExpired` en otros tests de la suite. Es una fragilidad preexistente, no específica del parser. Ejecutar pruebas en una base de test aislada y nueva, siguiendo el README; para diagnosticar la suite completa puede deshabilitarse `prepared_statements` en la conexión de test. No utilizar una base de desarrollo o producción.

### Uso de los recorridos importados

Cada recurrencia importada conserva su repartidor y orden habitual por día; una visita nueva toma una copia de ambos y de la franja horaria. El repartidor efectivo puede cambiar por cobertura de ausencia o reasignación puntual sin alterar la recurrencia. Los órdenes informados se usan al crear una ruta; las visitas sin orden se ubican después. Los borradores existentes conservan su secuencia operativa y las nuevas visitas se agregan al final. Si la ruta del repartidor está publicada o no hay repartidor disponible, la visita queda sin asignar. Las modificaciones posteriores de recorridos no reemplazan los datos congelados en visitas ya materializadas.

## Procedimiento en Super Admin

Desde Empresas, elegí «Importar distribuidora» para una empresa de agua. Descargá la plantilla y este contrato, cargá el XLSX y revisá los contadores y detalles paginados. Si hay errores, descargá el CSV, corregí el archivo original y cargalo de nuevo. No se permiten confirmaciones parciales. Si cambian datos durante la revisión, seleccioná «Revisar nuevamente», comprobá los resultados y confirmá explícitamente. La carga privada vence a los siete días y se elimina mediante el trabajo diario; la auditoría confirmada permanece. El historial identifica al Super Admin real. Consultá [operación de Super Admin](super-admin-importaciones.md).
