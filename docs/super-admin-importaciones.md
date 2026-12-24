# Importación de distribuidoras desde Super Admin

En Empresas, abrí «Importar distribuidora» en la empresa de agua elegida. Descargá la plantilla XLSX V2 y el contrato; completá el archivo sin cambiar hojas ni encabezados. Los códigos se cargan como texto y los datos desconocidos quedan vacíos. El archivo puede normalizarse externamente con el prompt del contrato; RutaHoy no envía datos a servicios de inteligencia artificial.

Antes de validar, configurá las localidades de servicio de la empresa y los repartidores activos mencionados en la planilla. Sus nombres deben identificar a una sola persona de esa empresa. Si usaste acceso como administrador para configurarlos, volvé a la sesión real de Super Admin para importar.

Cargá un único XLSX de hasta 5 MB y seleccioná «Validar archivo». La revisión separa clientes, productos, envases, consumos, precios especiales, aperturas y recorridos; los detalles se consultan por sección y página. Si hay errores bloqueantes descargá el CSV, corregí el XLSX original y cargalo de nuevo. No se ignoran errores ni se importa parcialmente.

Comprobá los valores anteriores y propuestos. Si la información de la empresa cambia durante la revisión, elegí «Revisar nuevamente», inspeccioná el resultado y confirmá de forma explícita. La confirmación usa el archivo y la revisión aprobados, conserva los movimientos y visitas históricos y no geocodifica ni publica rutas. Repetir una confirmación devuelve el mismo resultado.

El lote y su archivo privado vencen a los siete días; un trabajo diario elimina los vencidos. La auditoría confirmada permanece en el historial de la empresa y registra al Super Admin real. Después de importar, revisar ubicaciones y repartidores, preparar la jornada y publicar recorridos. Las ubicaciones pendientes no impiden publicar. El circuito no está disponible durante impersonación ni para administradores de la distribuidora.

### Ubicaciones después de importar

En el resultado de una importación V2, Super Admin puede abrir **Buscar ubicaciones de clientes**. La pantalla muestra la cantidad máxima de búsquedas antes de encolarlas. Se consultan únicamente clientes de ese lote que necesiten ubicación; el trabajo corre en la cola de geocodificación, fuera de la transacción de importación. Se reutilizan respuestas del mismo lote para domicilios idénticos. Las consultas comparten un bloqueo de PostgreSQL y respetan el intervalo configurado, incluso con búsquedas manuales simultáneas. LocationIQ puede cobrar por consulta según el plan contratado. No se envían domicilios a servicios de inteligencia artificial.

Los resultados se guardan como propuestas: ninguna ubicación se confirma automáticamente. Para confirmar varias a la vez se exige una sola respuesta, coincidencia exacta de calle, altura y localidad, y calidad `exact` del proveedor. Revisá el domicilio encontrado y seleccioná las propuestas. Las respuestas ambiguas o aproximadas y los domicilios no encontrados se revisan individualmente en el mapa. Los errores temporales y los domicilios que cambiaron pueden buscarse nuevamente con el mismo botón; el trabajo interrumpido continúa con las filas pendientes. Una ubicación confirmada manualmente se conserva y se rechazan resultados de direcciones que hayan cambiado durante la búsqueda o antes de la confirmación. Las confirmaciones registran fecha y operador.

Los lotes históricos confirmados antes de esta etapa no conservan una lista verificable de sus clientes; no se reconstruye esa lista a partir de toda la empresa. Sus ubicaciones deben revisarse desde la administración de clientes. Las importaciones V1 de empresas de agua quedan disponibles solamente para consulta.
