# Proceso comercial de RutaHoy

**Fuente principal de decisiones comerciales.** El CRM interno administra prospectos globales de RutaHoy, separado de los clientes operativos de cada distribuidora. Las acciones de la aplicación están descritas en [CRM comercial](crm_comercial.md).

## Cliente ideal y objetivos

Distribuidoras argentinas con flota propia de aproximadamente 3–10 vehículos, 30–150 entregas diarias, una administración pequeña y entregas recurrentes. Suelen operar con Excel, WhatsApp y papel. La referencia de diseño son cinco camionetas y 60 entregas diarias.

El objetivo pendiente de validación comercial es llegar a aproximadamente USD 5.000 mensuales recurrentes con 25–35 empresas, sin empleados, poco soporte y automatización progresiva de tareas repetitivas. Ninguna cifra representa ventas ya conseguidas.

## Embudo y acciones

| Estado | Entrada y significado | Salida o acción permitida |
| --- | --- | --- |
| Nuevo | Prospecto identificado, aún sin investigación. | Investigar y calificar. |
| Investigando / Calificado | Datos públicos en revisión / encaje preliminar conocido. | Contactar con autorización; registrar diagnóstico. |
| Contactado / Respondió / Interesado | Contacto realizado, respuesta recibida o interés explícito. | Agendar demostración. Una respuesta histórica no retrocede el estado. |
| Demo agendada / Demo realizada | Fecha acordada / demostración efectuada. | Iniciar piloto o enviar propuesta. |
| En piloto | Uso de prueba con empresa vinculada o demostración operativa. | Evaluar, proponer precio o cerrar la oportunidad. |
| Propuesta enviada | Precio propuesto registrado; aún no es ingreso. | Confirmar contrato explícitamente, renegociar o cerrar. |
| Ganado | Contratación confirmada con empresa, importe, moneda y fecha. | Corregir precio, cancelar o reactivar mediante acciones auditadas. Actividades ordinarias no degradan el estado. |
| Perdido / Descartado | Oportunidad cerrada sin contrato. | Reabrir explícitamente desde la ficha. |

Una nota o llamada agrega historial y no degrada el embudo. Las actividades de respuesta, demo, piloto y propuesta solo avanzan un estado abierto si su fecha no antecede la última interacción registrada. Una baja de comunicaciones o el archivo no cancela un contrato. El formulario general no confirma contratos ni corrige precios.

## Prospecto, empresa y contrato

Un **prospecto** es una oportunidad comercial. Una **empresa registrada** tiene acceso a la aplicación; puede ser una **empresa de prueba** o estar **en piloto**, sin generar MRR. Crear o vincular la empresa no confirma una venta. Un **cliente pago** tiene una contratación confirmada y activa, con precio mensual positivo, moneda y fecha explícitos. Un **cliente cancelado** conserva empresa, usuarios, datos, precio, fecha original e historial; sale del MRR desde la fecha efectiva de cancelación. La **reactivación** elimina la fecha de baja actual y agrega un evento histórico, sin recrear la empresa ni borrar el evento anterior. La corrección de precio también registra valor anterior y nuevo.

La primera confirmación es idempotente; una segunda solicitud no crea otra actividad. Las operaciones de alta, vinculación y contrato usan transacciones y bloqueo de fila. Los registros históricos con importe o fecha desconocidos no se completan retrospectivamente ni contribuyen al MRR hasta disponer de datos confirmados.

## Indicadores

Todas las fechas de agenda se interpretan en `America/Argentina/Buenos_Aires`.

| Indicador | Fórmula |
| --- | --- |
| Total de prospectos | Todos los registros comerciales, incluidos cerrados y archivados. |
| Sin contactar | Oportunidades abiertas y no archivadas sin fecha de primer contacto ni último contacto. |
| Calificados | Oportunidades abiertas y no archivadas con score de al menos 60 y cuatro criterios conocidos como mínimo. |
| Demostraciones agendadas | Oportunidades abiertas, no archivadas, en estado Demo agendada y con fecha de demo. |
| MRR USD / ARS | Suma por moneda de precios mensuales positivos contratados de prospectos con empresa, venta confirmada, estado Ganado, fecha de contrato no posterior a hoy y moneda válida, sin cancelación efectiva. No hay conversión entre monedas. |
| Clientes activos | Cantidad de contratos que cumplen el mismo filtro del MRR. |
| Conversión por cohorte | Prospectos creados en los últimos 7, 30 o 90 días que alguna vez llegaron a venta confirmada con empresa / total de prospectos creados en ese período. Una cancelación posterior no borra la conversión. No es una tasa histórica de todas las transiciones. |
| Pilotos | Oportunidades no archivadas cuyo estado actual es En piloto. |
| Propuestas abiertas | Oportunidades no archivadas cuyo estado actual es Propuesta enviada; el importe potencial se suma por moneda solo si fue informado. |
| Cancelaciones | Contrataciones confirmadas con fecha de cancelación igual o anterior a hoy. |
| Seguimientos vencidos / hoy | Oportunidades abiertas, no archivadas y sin baja de comunicaciones, cuya próxima acción es anterior al inicio de hoy / dentro del día local. |
| Respuestas del período | Cantidad de actividades de email recibido registradas en los últimos 7, 30 o 90 días; es un conteo de eventos, no de prospectos únicos. |

El tablero separa **estado actual**, **eventos ocurridos en un período** y **conversión por cohorte**. Una actividad nueva sobre un cliente pago no reduce el MRR. La fecha de contratación desconocida se muestra como desconocida.

## Procedimiento diario

1. Revisar seguimientos vencidos en la agenda.
2. Revisar tareas del día.
3. Identificar oportunidades prioritarias por score, estado y contexto.
4. Registrar investigaciones y contactos solo por canales autorizados.
5. Registrar respuestas recibidas.
6. Agendar demostraciones.
7. Crear empresas de prueba cuando haga falta acceso al producto.
8. Revisar pilotos y sus próximas acciones.
9. Registrar propuestas con importe y moneda sin contarlas como ingreso.
10. Confirmar contrataciones con precio, moneda y fecha acordados.
11. Revisar indicadores y corregir explícitamente cualquier precio erróneo.

## Evolución pendiente

Google Sheets, Google Apps Script, Gmail, formularios de diagnóstico, clasificación asistida por IA, borradores comerciales, recordatorios automáticos, procesamiento de respuestas e invitaciones por email son posibles automatizaciones futuras. Esta iteración no envía mensajes ni integra esos servicios.
