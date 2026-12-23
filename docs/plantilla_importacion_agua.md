# Contrato de la plantilla de importación de agua

La plantilla descargable es un XLSX de hasta 5 MB con tres hojas llamadas exactamente `CLIENTES`, `RECORRIDOS` e `INSTRUCCIONES`, en ese orden. Los encabezados de las hojas de datos van en la primera fila, exactamente como se indican abajo y en el mismo orden. La plantilla no trae clientes ni recorridos de ejemplo en las hojas de datos.

**Estado actual:** el parser valida los datos sin guardar registros. La carga y confirmación del XLSX con `RECORRIDOS` todavía están deshabilitadas en el importador; la validación de repartidores y localidades contra la empresa y la persistencia de recorridos corresponden a una etapa posterior.

## Hoja CLIENTES

| Encabezado | Obligatorio | Tipo y ejemplo |
| --- | --- | --- |
| Código cliente | Sí | Texto único; `0007`. Escribilo como texto para conservar ceros iniciales. |
| Nombre | Sí | Texto; `Casa Pérez`. |
| Teléfono | No | Texto; `011 4444-5555`. |
| Calle | Sí | Nombre de calle sin altura; `Ruta 3` o `Calle 25`. |
| Altura | No | Texto; `123`, `s/n` o vacío. |
| Localidad | Sí | Texto; `Banfield`. Debe estar en el catálogo de la empresa al importar. |
| Detalles del domicilio | No | Texto; `Piso 2`. |
| Observaciones | No | Texto; `Llamar antes`. |
| Bidones habituales 20 L | No | Entero de 0 a 2147483647; `2`. |
| Bidones habituales 12 L | No | Entero de 0 a 2147483647; `0`. |
| Envases iniciales 20 L | No | Entero de 0 a 2147483647; `3`. |
| Envases iniciales 12 L | No | Entero de 0 a 2147483647; `0`. |
| Deuda inicial | No | Importe no negativo; `1234,50`. |
| Saldo a favor inicial | No | Importe no negativo; `250.00`. |

Cada cliente ocupa una fila; el código es único y vincula sus recorridos. Los códigos y teléfonos deben conservarse como texto: si un origen ya eliminó ceros, no se pueden recuperar automáticamente. La plantilla aplica formato de texto a la columna de códigos. Si un XLSX trae un código numérico, se usa su valor mostrado por la planilla; guardarlo originalmente como texto sigue siendo la opción segura.

Los importes admiten enteros (`1234`), hasta dos decimales con coma (`1234,50`) o punto (`1234.50`), y miles con punto únicamente acompañados de coma decimal (`1.234,50`). Se admite el símbolo `$`. `1.234` es ambiguo y se rechaza. No se permiten importes negativos ni deuda y saldo a favor positivos simultáneamente.

Un campo vacío representa información desconocida; en una actualización conserva el dato existente. `0` confirma un valor conocido igual a cero. Los saldos y envases existentes no se reemplazan automáticamente: deben revisarse según el circuito vigente. No inventes saldos ni cantidades. Calle y altura son independientes: `Ruta 3` con `s/n` conserva el nombre completo de la calle.

## Hoja RECORRIDOS

| Encabezado | Obligatorio | Tipo y ejemplo |
| --- | --- | --- |
| Código cliente | Sí | Texto exactamente igual a un código de `CLIENTES`; `0007`. |
| Repartidor | Sí | Texto; `Ana Pérez`. Su existencia, empresa y estado activo se revisarán al importar. |
| Día de entrega | Sí | Un día: `Lunes`, `Martes`, `Miércoles`, `Jueves`, `Viernes`, `Sábado` o `Domingo`. |
| Frecuencia | Sí | `Semanal` o `Quincenal`. |
| Fecha de próxima visita | Sí para quincenal | `AAAA-MM-DD`, `DD/MM/AAAA` o fecha de Excel; `2026-01-07`. Debe coincidir con el día. |
| Orden habitual | No | Entero positivo hasta 2147483647; `1`. Vacío significa orden desconocido. |
| Franja horaria | No | `Mañana`, `Tarde`, `Sin horario`, `Cualquier horario`, `09:30` o `08:00 a 12:00`. |

Cada fila representa un día para un cliente. Un cliente puede tener varias filas en días diferentes, con distinto repartidor, frecuencia, orden y franja. No se permite repetir el mismo código y día, ni asignar el mismo orden a dos recorridos del mismo repartidor y día. La comparación del nombre del repartidor ignora mayúsculas y acentos. La fecha quincenal fija la fase del ciclo; no se debe inventar.

El servicio `Imports::ParseWaterWorkbook.new(io: archivo).call` devuelve `clients`, `routes` y `errors`. Cada cliente contiene `row_number`, `data` y `routes`; cada recorrido tiene `row_number` y `data`. Los códigos son cadenas, las cantidades y órdenes son enteros, los importes son `BigDecimal` y las fechas son `Date`; un valor omitido es `nil`. Los errores contienen `sheet`, `row`, `column`, `value` y `message`. Los errores de encabezados aparecen en la fila 1. La validación del archivo no verifica todavía la existencia de empresas, clientes, repartidores o localidades en la base de datos. Puede devolver datos parciales junto con errores: no deben persistirse hasta resolverlos.

## Ejemplos de errores frecuentes

- Un código `0007` en `RECORRIDOS` no coincide con `7` en `CLIENTES`.
- Una fecha miércoles para un recorrido de lunes es inválida.
- Una frecuencia quincenal sin próxima visita requiere revisión.
- `Lunes y feriados`, `cada 12 días`, `-1` envases y `1.234` de deuda no son valores admitidos.
- Un código repetido o dos órdenes iguales para el mismo repartidor y día requieren corrección.

## Prompt reutilizable

> Transformá los archivos adjuntos a un XLSX compatible con el contrato de `docs/plantilla_importacion_agua.md`. Creá exactamente las hojas y encabezados indicados, con una sola fila por cliente y una fila por cada día de recorrido, vinculadas por el código original como texto. Conservá los ceros iniciales. Separá calle y altura solo cuando la fuente lo permita, conservando números que formen parte del nombre de la calle. No inventes datos, códigos, fechas, repartidores, importes, envases ni saldos; no asumas que un dato desconocido es cero. Dejá vacíos los datos desconocidos y señalá por separado los valores ambiguos y las excepciones que requieren revisión humana. No resuelvas duplicados ambiguos por suposición. Comprobá las relaciones entre códigos, días, fechas y órdenes antes de entregar el archivo.
