# Documentación de RutaHoy

Empezar por [producto y alcance](producto_y_alcance.md). Este índice señala la **fuente principal** de cada tema; las guías de ejecución y las mediciones locales no sustituyen el código ni certifican producción. Leer solo los documentos relacionados con la tarea.

## Producto y operación

| Documento | Para qué y cuándo leerlo | Carácter |
| --- | --- | --- |
| [Producto y alcance](producto_y_alcance.md) | Cliente ideal, decisiones del MVP y criterios para nuevas funciones; al iniciar un trabajo. | Fuente de producto |
| [Cinco camionetas](guia_cinco_camionetas.md) | Jornada de referencia; para UX administrativa, planificación y reparto. | Guía de ejecución |
| [Planificador](planificador.md) | Alta rápida, recurrencias, borradores, cálculo y publicación; al tocar planificación. | Fuente del flujo |
| [Seguimiento](centro_operaciones.md) | Rutas publicadas, mapa, incidencias, transferencia, cierre y teselas; al tocar Seguimiento. | Fuente del flujo |
| [Entregas y auditoría](entregas_y_auditoria.md) | Estados, cantidades, incidencias, reprogramación e historial; al cambiar resultados. | Fuente del contrato |
| [Identidad Cobalto](diseno_cobalto.md) | Variables, dos modos, persistencia y reglas para nuevas pantallas. | Fuente de diseño |

## Desarrollo e infraestructura

| Documento | Para qué y cuándo leerlo | Carácter |
| --- | --- | --- |
| [README del proyecto](../README.md#estructura) | Componentes del monolito y entrada a desarrollo. | Mapa general |
| [Arquitectura multiempresa](arquitectura_multiempresa.md) | Dominio compartido, identidad, roles, aislamiento y redirección opcional. | Decisión de arquitectura |
| [Alta de empresas](alta_de_empresas.md) | Procedimiento del operador y evolución de invitaciones. | Procedimiento actual y futuro |
| [PWA offline](pwa_offline.md) | Cola local, API y conflictos; al tocar la PWA. | Fuente del contrato |
| [GPS voluntario](gps_opcional.md) | Consentimiento, revocación y retención; al tocar ubicación. | Fuente del protocolo |
| [OSRM](osrm.md) | Mapas, cobertura, cálculo, actualización y diagnóstico. | Fuente técnica |
| [Importación de operación](importacion_operacion.md) | Plantillas, revisión y confirmación de pedidos/recurrencias. | Guía técnica |
| [Importación de clientes](importacion_clientes.md) | Geocodificación, cuotas, revisión y ejemplos. | Fuente técnica |
| [Sincronización y rendimiento](sincronizacion_rendimiento.md) | ETag y lectura consistente; mediciones fechadas solo como referencia. | Fuente técnica y evidencia histórica |
| [CI](ci.md) | Comandos de pruebas, lint, auditorías y navegador. | Procedimiento vigente |
| [Producción Ubuntu](produccion_ubuntu.md) | VPS, secretos, deploy manual, backups y recuperación. | Procedimiento de producción |
| [Backups R2](backups_r2.md) | Formatos anteriores y referencia a la guía vigente. | Histórico |
| [Geocodificación](../config/geocoding/README.md) | Datos provinciales y actualización de límites. | Documentación local del componente |

## Validación comercial

| Documento | Para qué y cuándo leerlo | Carácter |
| --- | --- | --- |
| [Proceso comercial](proceso_comercial.md) | Embudo, contratos, cancelaciones, indicadores y uso diario; antes de cambiar reglas del CRM. | Fuente de negocio |
| [CRM comercial interno](crm_comercial.md) | Prospectos globales de RutaHoy, agenda, importación y conversión a empresa. | Guía del módulo |
| [Demo piloto](demo_piloto.md) | Datos sintéticos, carga y guion de demostración. | Guía de ejecución, no validación comercial |
| [Dispositivos físicos](pruebas_dispositivos_piloto.md) | Matriz pendiente Android/iPhone. | Plan de validación |
| [Límites pendientes](producto_y_alcance.md#límites-verificables) | Cobertura, GPS, mapas y despliegue no comprobados. | Fuente de producto |
