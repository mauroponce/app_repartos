# Memoria de Clientes y Soporte

La memoria vive en PostgreSQL: `company_contacts` identifica contactos y puede apuntar a `users`; `support_cases` guarda casos y vínculos; `support_case_events` conserva el historial; `companies.support_summary` guarda el contexto editable. Solo Super Admin ve `/super-admin/empresas/:id/soporte`. La API `/internal/support/*` acepta únicamente el token de soporte y no da acceso a otros recursos.

## Configurar Codex

En el servidor, definir `RUTAHOY_SUPPORT_API_TOKEN` con un valor aleatorio de al menos 32 bytes (`openssl rand -hex 32`) en el entorno privado de systemd y reiniciar la aplicación. Guardar el mismo valor como secreto del entorno de Codex, junto con `RUTAHOY_SUPPORT_URL=https://<dominio-rutahoy>` (sin barra final). No agregar el token al repositorio. La CLI usa HTTPS, salvo localhost en desarrollo. Probar acceso con `bin/rutahoy clientes buscar "empresa"`; un error de conexión o HTTP 401 indica que todavía falta red o credencial. Si el entorno de Codex no llega al servidor, habilitar una conexión HTTPS autorizada antes de usar memoria persistente. Rotar el token cambiándolo en ambos entornos y reiniciando el servidor. El token solo permite operaciones de soporte: protegerlo como una credencial interna.

Para desarrollo local, fijar `RUTAHOY_SUPPORT_URL=http://localhost:3000` y un token de prueba en `.env`/entorno del proceso web y de Codex. No usar una base de producción para pruebas.
Si el host no tiene la versión de Ruby de `.ruby-version`, ejecutar los comandos con `docker compose exec -T web bin/rutahoy ...` y configurar URL y token también en el contenedor.

## Comandos

```bash
bin/rutahoy clientes buscar "+54 9 11 5555-1234"
bin/rutahoy clientes contexto 12 --detalle "saldos de bidones"
bin/rutahoy clientes casos 12
bin/rutahoy casos detalle 145
bin/rutahoy casos crear --cliente 12 --origen whatsapp --mensaje "No coinciden los saldos" --clave "uuid-del-mensaje"
bin/rutahoy casos registrar --caso 145 --tipo diagnosis --detalle "Causa comprobada..." --operacion "uuid-del-evento"
bin/rutahoy casos registrar --caso 145 --tipo code_change --detalle "Cambio aplicado" --referencia "commit:abc123"
bin/rutahoy casos estado --caso 145 --estado pending_validation
bin/rutahoy casos clasificar --caso 145 --alcance product --area envases --relacionado 132
bin/rutahoy clientes resumen 12 --resumen "Situación y compromisos vigentes..."
bin/rutahoy soluciones buscar "envases"
```

Los IDs de caso y evento permiten pedir detalles. `--clave` evita duplicar casos por reintento; sin ella, el mismo mensaje de una empresa y origen se deduplica durante el día. `--operacion` evita duplicar eventos. `casos registrar` acepta `--metadata '{"modulo":"envases"}'` para datos estructurados opcionales. Los tipos, estados y alcances válidos están en `SupportCase` y `SupportCaseEvent`. Los casos con alcance `configuration`, `product` o `improvement` aparecen en la búsqueda de soluciones sin mostrar su empresa ni textos privados.

## Operación

Crear la empresa por Super Admin; en **Historial / Soporte**, agregar teléfono y email del contacto. Pegar el mensaje original y guardar. El formulario permite elegir el contacto, pero no lo exige. Luego registrar notas, diagnósticos, acciones, referencias a commits y resultados en el caso. Revisar los pendientes y actualizar la memoria resumida cuando haya decisiones o compromisos duraderos. Mantener el caso pendiente de validación hasta obtener una confirmación real del cliente.

Los eventos se conservan sin edición desde la aplicación. Los cambios de contactos y resumen dejan una entrada inmutable en `support_audit_entries`. Para minimizar datos personales, registrar solo lo necesario; una eliminación excepcional requiere procedimiento administrativo de base de datos y autorización. La búsqueda textual inicial usa PostgreSQL y limita los resultados; no hace búsqueda semántica ni integra WhatsApp. La API registra como actor `codex`; el token es compartido entre entornos, por lo que no identifica a una persona específica y no conviene distribuirlo ampliamente.

## Prompts de ejemplo

> Me escribió +5491155551234 por WhatsApp: «Otra vez aparecen mal los saldos de bidones». Identificá la empresa, consultá antecedentes, registrá esta solicitud y analizá el problema. Documentá solo lo que compruebes.

> El cliente 12 no puede cerrar el reparto. Registrá el mensaje, buscá casos relacionados y revisá el código. Si corregís algo, registrá pruebas y dejá el caso pendiente de validación.

> Recibí un email de contacto@distribuidora.com sobre una capacitación pendiente. Consultá memoria y compromisos, registrá la interacción y decime qué respuesta corresponde.
