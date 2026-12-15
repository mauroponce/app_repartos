# RutaHoy: instrucciones permanentes

Antes de cada trabajo: revisar `git status` y HEAD, leer [producto y alcance](docs/producto_y_alcance.md), consultar en el [índice](docs/README.md) solo la documentación del módulo afectado e inspeccionar el código real. Ejecutar pruebas relevantes e informar qué se verificó y qué quedó pendiente. Para UX administrativa, planificación o reparto, leer también la [guía de cinco camionetas](docs/guia_cinco_camionetas.md).

## Producto y prioridades

RutaHoy es un SaaS de planificación y control de repartos para pequeñas distribuidoras argentinas con flota propia. Cliente ideal: 3–10 vehículos, 30–150 entregas diarias, uno o dos administrativos, repartidores con PWA, clientes y entregas recurrentes; hoy trabajan con Excel, WhatsApp y papel. Referencia de diseño: cinco camionetas y 60 entregas diarias. El objetivo estratégico es llegar a unos USD 5.000 mensuales recurrentes con 25–35 empresas y sin empleados; **no es un resultado alcanzado**. Priorizar simplicidad, poco soporte y costos operativos bajos.

Las superficies principales del administrativo son **Planificar rutas** y **Seguimiento**. La publicación efectiva separa ambas: lo sin ruta, los borradores y las publicaciones pendientes o fallidas se resuelven en Planificar; las rutas disponibles para el repartidor se gestionan en Seguimiento. Clientes, Productos, Flota y Configuración son secundarios. El MVP incluye entregas y visitas, recurrencias, importaciones, OSRM individual, publicación explícita, plan de carga, incidencias, reprogramación, PWA offline, auditoría y seguridad multiempresa. No añadir módulos principales sin necesidad comprobada. Dejar fuera ERP, facturación, cobranzas, inventario completo, contabilidad, GPS obligatorio, integraciones a medida, apps nativas y funciones empresariales complejas.

La identidad visual única es Cobalto, con modos Claro y Oscuro. La administración v2 abre en claro sin preferencia previa; acceso, Plataforma y PWA conservan el inicio oscuro. Las variables y reglas para nuevas pantallas están en [la guía Cobalto](docs/diseno_cobalto.md). La preferencia elegida es local del navegador, independiente de la empresa.

El acceso usa un dominio de aplicación compartido: la empresa se obtiene del usuario autenticado, no del host ni de un identificador en la URL. El alta se hace desde Plataforma sin configuración técnica por cliente. Ver [arquitectura multiempresa](docs/arquitectura_multiempresa.md) y [alta de empresas](docs/alta_de_empresas.md).

## Desarrollo y seguridad

Preferir soluciones sencillas y problemas comprobados. Eliminar código realmente obsoleto, sin duplicar flujos para conservar pantallas que no llegaron a producción; tampoco reescribir componentes estables sin una razón concreta. Mantener Rails, Hotwire/Turbo/Stimulus, PostgreSQL, Leaflet/OSM, OSRM y Solid Queue. Evitar frameworks frontend nuevos y dependencias operativas pagas obligatorias. Diseñar para infraestructura económica.

No debilitar aislamiento multiempresa, roles, integridad, auditoría, idempotencia, concurrencia, historial de entregas, sincronización offline, validación de publicación ni backups. Nunca ejecutar resets o acciones destructivas contra bases remotas o entornos no verificados.

Guardar un borrador, calcular u optimizar **no publica** una hoja. Publicar exige confirmación humana y validación del servidor. Un evento offline solo queda confirmado tras sincronizar. GPS es voluntario. No inventar posiciones, recorridos, distancias ni ETA. Conservar cantidades solicitadas y entregadas por intento y unidad: una entrega parcial no es completa. La unidad técnica de carga no demuestra capacidad física del vehículo.

## Lectura según la tarea

- Planificación, alta rápida o recurrencias: [planificador](docs/planificador.md) y [entregas y auditoría](docs/entregas_y_auditoria.md).
- Seguimiento, incidencias, cierre o reasignación: [guía de Seguimiento](docs/centro_operaciones.md) y [entregas y auditoría](docs/entregas_y_auditoria.md).
- PWA: [PWA offline](docs/pwa_offline.md); para ubicación, [GPS voluntario](docs/gps_opcional.md).
- Optimización o cobertura vial: [OSRM](docs/osrm.md).
- Importaciones: [operación](docs/importacion_operacion.md) o [clientes](docs/importacion_clientes.md), según el flujo.
- Producción o recuperación: [Ubuntu y backups](docs/produccion_ubuntu.md).
- Pruebas/CI: [CI](docs/ci.md). Piloto: [demo](docs/demo_piloto.md) y [dispositivos físicos](docs/pruebas_dispositivos_piloto.md).
- CRM comercial, conversión, cancelaciones o MRR: leer [proceso comercial](docs/proceso_comercial.md) antes de cambiar sus reglas.
