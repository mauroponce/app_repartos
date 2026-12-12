# CRM comercial interno

El CRM está en `/plataforma`, dentro del monolito Rails y la base PostgreSQL. Usa exclusivamente `PlatformAdmin` y `PlatformSession`; las sesiones de empresas no dan acceso. Los prospectos son globales de RutaHoy y nunca son `Customer` de una distribuidora. El procedimiento de conversión y acceso está en [alta de empresas](alta_de_empresas.md).

## Acceso y uso diario

1. Crear una cuenta de plataforma con la tarea existente `platform:bootstrap` (requiere `PLATFORM_ADMIN_NAME`, `PLATFORM_ADMIN_EMAIL` y `PLATFORM_ADMIN_PASSWORD`) y entrar en `/plataforma/session/new`.
2. **Inicio** muestra estado actual, eventos de 7/30/90 días, seguimientos y montos separados por moneda.
3. **Prospectos** permite alta rápida por nombre, edición progresiva, filtros combinables, exportación CSV y cambio de estado. La ficha muestra score, criterios pendientes, actividades y seguimiento.
4. **Agenda comercial** muestra vencidos, hoy, próximos siete días, demos, pilotos y oportunidades sin próxima acción. Se puede completar o reprogramar un seguimiento desde allí; la ficha permite registrar resultado y nueva acción.
5. Desde la ficha se puede abrir el alta de empresa existente, completar los datos del administrador y confirmar el vínculo, o vincular una empresa existente. Una empresa de prueba no cuenta como venta. El monto mensual contratado se registra por separado del propuesto.

Los enlaces directos de email y WhatsApp aparecen solo si hay una autorización o solicitud de contacto registrada con fecha y fuente, el canal está permitido, no existe una baja y no hay bloqueo de email por rebotes. El CRM no envía mensajes ni extrae datos por sí mismo.

## Importar la primera base

Exportar Google Sheets a CSV UTF-8 o XLSX. En **Prospectos → Importar CSV/XLSX**, subir el archivo (máximo 5 MB y 10.000 filas), verificar el mapeo de encabezados y guardar la revisión. El asistente reconoce las siete columnas originales: Empresa, Web, Rubro, Fecha de contacto, Localidad, Evidencia pública y Flota declarada. Las columnas adicionales de provincia, email, teléfono y CUIT se pueden mapear si existen.

El resumen muestra filas nuevas, existentes, ambiguas y con error. Es posible filtrar y paginar las filas antes de confirmar. Solo la confirmación crea las filas nuevas. Las coincidencias existentes o ambiguas se omiten y nunca se sobrescriben; los registros ambiguos requieren revisión y alta manual si corresponde. El mismo archivo, identificado por SHA-256, vuelve al mismo lote y no crea duplicados. La confirmación repetida tampoco crea duplicados. Se detectan posibles coincidencias por CUIT, email exacto, teléfono, dominio corporativo o nombre normalizado más localidad; un dominio de directorio o red social no se usa como identidad corporativa.

La evidencia y la flota declarada se conservan como texto original. Una cifra de flota no se interpreta automáticamente como cantidad confirmada. La importación se ejecuta en la solicitud HTTP: para archivos cercanos al límite conviene revisar el tiempo de respuesta del servidor. No hay fusión de registros ni resolución masiva de coincidencias ambiguas.

## Datos y reglas

`PlatformProspect` guarda información comercial y operacional, con valores desconocidos como `NULL`. `PlatformProspectScoring` contiene las ocho reglas iniciales y el umbral A/B/C/D. La ficha muestra puntos, criterios conocidos y datos pendientes; con menos de cuatro criterios conocidos se muestra «Información insuficiente». El criterio geográfico requiere localidad para Buenos Aires, salvo CABA.

`PlatformProspectActivity` conserva el historial con responsable y fecha real. Las notas y los cambios de estado no actualizan el último contacto. Las bajas se guardan en el prospecto y una nueva importación no las borra. Los seguimientos se completan bajo bloqueo de fila; la confirmación de importación usa un bloqueo transaccional para serializar lotes. La relación con `Company` es única. El alta desde un prospecto usa `PlatformCompanyRegistration` y sus validaciones actuales, sin crear contraseñas automáticamente.

Los importes propuestos abiertos y los montos contratados confirmados se muestran separados por moneda. El porcentaje de conversión usa la cohorte de prospectos creados dentro del período y su estado actual; no representa una tasa histórica completa del embudo. No se suman ARS y USD.

## Desarrollo y límites

Migrar la base local correspondiente con `bin/rails db:migrate`; en Docker, `docker compose exec -T web bin/rails db:migrate`. La migración agrega cuatro tablas comerciales y dos columnas de monto contratado. No modifica tablas de empresas, clientes ni repartos.

Para poblar únicamente el entorno de desarrollo con veinte empresas ficticias, ejecutar `docker compose exec -T web bin/rails platform:crm_demo`. La tarea no corre en test ni producción y no contiene datos reales.

La primera versión no incluye formularios públicos, envíos, Gmail, Google Forms, IA ni búsqueda automática de datos. Los campos y servicios actuales permiten incorporar esos flujos después de definir autenticación, permisos y procedencia de datos. Los eventos de la línea de tiempo se muestran hasta los 100 más recientes en cada ficha; los anteriores siguen persistidos. Las demos y pilotos se registran manualmente.
