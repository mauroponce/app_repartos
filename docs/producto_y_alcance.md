# Producto y alcance de RutaHoy

**Fuente de verdad de producto.** Esta página define el cliente, el alcance y los criterios para decidir nuevas funciones. Para procedimientos y contratos técnicos, consultar el [índice](README.md).

## Cliente y problema

RutaHoy es un SaaS para pequeñas distribuidoras argentinas con flota propia. Está pensado para empresas con 3–10 vehículos, unas 30–150 entregas diarias, uno o dos administrativos y repartidores que usan una PWA. Suelen coordinar clientes, pedidos y entregas recurrentes mediante Excel, WhatsApp y papel. El caso de referencia para diseñar y probar es una distribuidora con cinco camionetas y 60 entregas por día; no representa una empresa contratante ni una prueba comercial.

El administrativo necesita transformar pedidos cargados manualmente o desde Excel en hojas revisables, publicarlas al repartidor, seguir resultados confirmados, resolver incidencias y cerrar la jornada sin perder cantidades ni intentos históricos. Las pantallas principales son **Planificar rutas** y **Seguimiento**. La publicación efectiva determina dónde aparece cada hoja: lo pendiente de publicar se prepara en Planificar; lo disponible en la PWA se sigue en Seguimiento. Clientes, Productos, Flota y Configuración alimentan esos flujos.

## Objetivo comercial y UX

El objetivo estratégico es aproximadamente **USD 5.000 de ingresos mensuales recurrentes con 25–35 empresas y sin empleados**. No se ha alcanzado ni validado comercialmente. El producto debe ser fácil de implantar, requerir poco soporte y funcionar con costos operativos bajos.

Las decisiones de embudo, prueba, contratación, cancelación y métricas están en [proceso comercial](proceso_comercial.md). Una empresa registrada puede seguir siendo de prueba y no implica una venta.

La prioridad es **simplicidad de uso antes que cantidad de funciones**. Una jornada habitual debe poder prepararse con pocos pasos, con estados claros de borrador, cálculo, publicación y sincronización. Mostrar pedidos y paradas como cantidades distintas; conservar la selección y el contexto al actualizar; explicar datos desconocidos en vez de estimarlos sin fundamento. El [recorrido de cinco camionetas](guia_cinco_camionetas.md) sirve como referencia de UX administrativa y reparto.

La única identidad visual es [Cobalto](diseno_cobalto.md), con modos Claro y Oscuro. La primera apertura de la administración v2 muestra Vehículos en modo claro; acceso, Plataforma y PWA conservan su modo inicial propio. Una elección explícita se comparte entre superficies y se conserva localmente en el navegador; no es una marca por empresa.

No buscamos construir un Onfleet o SimpliRoute más barato, sino el mejor software posible para esta pequeña distribuidora argentina. Buscamos sencillez, puesta en marcha rápida, Excel como entrada, recurrencias, productos y cantidades, planes de carga, operación sin GPS obligatorio y precio simple y predecible. Son **ventajas buscadas**, no superioridad comercial, de rendimiento u optimización ya demostrada. La validación con clientes reales sigue pendiente.

## Decisión estratégica de acceso y alta

Todas las empresas usan una sola aplicación y un solo dominio: `app.rutahoy.com` es la referencia prevista para producción; `rutahoy.com` corresponde al sitio comercial. `/admin`, `/repartidor` y `/plataforma` separan las superficies. El usuario ingresa con email global y contraseña; la empresa surge de su identidad autenticada. El alta desde Plataforma no requiere slug, subdominio, DNS ni despliegue. Un dominio propio puede redirigir externamente por HTTPS; no es necesario para operar. El objetivo de alta en menos de dos minutos aún requiere medición. [Arquitectura](arquitectura_multiempresa.md) y [procedimiento](alta_de_empresas.md).

## Alcance del MVP

Incluye clientes, productos y cantidades, repartidores, vehículos, pedidos y visitas, recurrencias, importación de clientes y operación, planificación diaria, optimización individual con OSRM, publicación explícita, plan de carga, Seguimiento y novedades, incidencias y tareas operativas, reprogramación, PWA offline, auditoría y aislamiento multiempresa. VROOM multivehículo es opcional y separado del flujo diario.

Quedan fuera por defecto ERP, facturación, cobranzas, contabilidad, inventario completo, stock valorado, portal de clientes, integración WhatsApp, GPS obligatorio o de fondo, apps nativas, integraciones a medida, capacidades físicas no modeladas y funciones empresariales complejas. No agregar un módulo principal por anticipación.

## Límites verificables

- El mapa vial preparado por defecto es un recorte **AMBA** con perfil de **automóvil**. Un cliente fuera del recorte puede planificarse manualmente; no se promete optimización ni rutas de camiones. La cobertura de una localidad se comprueba con direcciones y trayectos representativos. [Configuración y ampliación OSRM](osrm.md).
- Leaflet muestra OpenStreetMap; las teselas y la geocodificación necesitan servicios configurados y conexión. El servidor público de teselas OSM no ofrece SLA comercial. Los puntos de demo son sintéticos; no verifican domicilios reales.
- Calcular y optimizar no publican. La publicación requiere revisión humana y validación transaccional. Sin geometría vial vigente no se muestran recorridos ni kilómetros inventados. [Planificador](planificador.md).
- La PWA conserva operaciones offline, pero una visita local aún no está confirmada en el servidor. GPS es voluntario, visible y no proporciona seguimiento de fondo. No se ha comprobado la PWA en Android/iPhone físicos. [PWA](pwa_offline.md) y [pruebas físicas](pruebas_dispositivos_piloto.md).
- El plan de carga suma cantidades solicitadas por producto y unidad; no calcula peso/capacidad física ni mueve inventario. Una visita realizada puede contener una entrega parcial. [Entregas y auditoría](entregas_y_auditoria.md).
- La infraestructura de producción está documentada y validada en pruebas locales; **no consta un despliegue comercial real**. Cuenta R2, restauración externa, cobertura de clientes reales y prueba física siguen pendientes. [Producción](produccion_ubuntu.md).

## Decidir una función nueva

Aceptar una función si resuelve un problema frecuente del cliente ideal, reduce trabajo o errores, puede mantenerse con poco soporte y no añade complejidad desproporcionada. Comprobar primero el flujo real y la evidencia de usuarios. Si no cumple estos criterios, normalmente queda fuera del MVP. Las reglas transaccionales, de roles, multiempresa, historial, idempotencia y backups no se negocian para simplificar una pantalla.
