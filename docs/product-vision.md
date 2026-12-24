# RutaHoy v2 — Visión Funcional y Perfil de Cliente

## 1. Cliente objetivo (ICP)
El foco comercial prioritario son las distribuidoras de agua de Argentina, locales y regionales, con entregas recurrentes o diarias. El producto también debe mantener compatibilidad con empresas `general_delivery` de otros rubros.

### Cómo operan hoy y qué les duele
- Hoy suelen depender de planillas, mensajes de WhatsApp, memoria del repartidor o sistemas viejos rígidos.
- El mayor dolor no es solo "calcular una ruta más corta", sino **rearmar rápido cuando pasa algo**: falta un conductor, entra una entrega urgente, un cliente cambia de horario o un repartidor no puede terminar su zona.
- Tampoco tienen tiempo para cargar catálogos complejos de SKUs, stock ni integraciones de ERP en el MVP.

## Modelo comercial

Ingreso recurrente mensual, con 14 días de prueba e implementación inicial asistida gratuita, que incluye carga inicial de clientes y configuración de rutas. Se busca automatizar progresivamente importaciones, capacitación, soporte y operación. No se ofrecen personalizaciones exclusivas que obliguen a mantener versiones diferentes.

| Flota | Precio mensual |
| --- | --- |
| Hasta 2 vehículos | USD 30 |
| Hasta 5 vehículos | USD 40 |
| Hasta 10 vehículos | USD 75 |

Todos los planes incluyen las mismas funcionalidades. Son decisiones comerciales, no una afirmación de que exista facturación o cobro de planes implementado.

## 2. Principios funcionales rectores
1. **Simplicidad, confiabilidad y bajo costo operativo:** evitar pantallas, módulos y pasos innecesarios.
2. **Cero fricción operativa:** Cargar una dirección, armar la ruta del día o reasignar paradas debe tomar segundos, no minutos.
3. **Estado inicial limpio:** Sin datos de ejemplo ni demos cargados por defecto; el sistema refleja la operación real de la empresa desde el día cero.
4. **Flexibilidad ante imprevistos:** Una parada puede moverse de ruta, reordenarse o pasar a otro conductor sin perder remito, carga ni cobranza.
5. **Respaldo humano sobre el mapa:** La geocodificación automática ayuda y el encargado puede ajustar el pin a mano. En `water_delivery`, revisar el pin es opcional: el domicilio escrito sirve para operar aunque no haya coordenadas; los estados de calidad no bloquean la jornada.
6. **La calle manda:** Lo que pasa en el celular del repartidor (entregado, no entregado, reprogramado, cobro, nota) debe ser simple, rápido y resistente a cortes de señal.

## 3. Capacidades funcionales clave (Qué SÍ debe hacer el producto)
- **Empresa y base operativa:**
  - Configurar datos de la empresa, catálogo de localidades válidas según provincia y ubicación del depósito (punto de partida y referencia del mapa).
  - Definir parámetros operativos base (hora de salida habitual, minutos estimados por parada, retorno al depósito).
- **Cartera de clientes:**
  - Registrar y editar clientes con dirección (`calle`, `altura`, `localidad` validada contra la provincia), recurrencia (`semanal`, `quincenal`, `puntual`), franja horaria preferencial y notas.
  - Resolver ubicación en el mapa al buscar o importar, permitiendo mover el pin manualmente y conservar el estado de calidad (`confirmed`, `needs_review`, `unlocated`). En `water_delivery`, ningún estado exige una confirmación adicional para guardar el cliente, planificar o publicar.
  - Nunca pisar coordenadas confirmadas manualmente por una reimportación automática.
- **Carga rápida e importación:**
  - Permitir alta manual ágil y carga/importación por lotes normalizando localidades contra el catálogo de la empresa y marcando qué requiere revisión humana.
- **Planificación y reasignación diaria:**
  - Armar las rutas del día por conductor/vehículo con un ordenamiento razonable y editable a mano.
  - Reasignar paradas entre conductores/rutas cuando hay ausencias o desbalances de carga, recalculando tiempos/distancias estimadas.
  - Registrar en cada parada solo lo que importa para el reparto y la rendición: número de remito, resumen libre de mercadería, bultos/peso, monto a cobrar y notas.
- **Ejecución del repartidor (PWA):**
  - Ver las paradas ordenadas del día, abrir navegación externa (Google Maps / Waze) y cerrar cada parada (`entregado`, `parcial`, `no entregado`, `reprogramar` y, para agua, `sin compra`) con monto cobrado, motivo/observación y evidencia opcional.
  - Lista reúne todas las visitas asignadas de la fecha, agrupadas por ruta cuando corresponde y en su orden operativo; muestra pendientes por defecto, búsqueda por nombre o domicilio y un interruptor para incluir realizadas. Mapa es una vista principal con pins sólo donde hay coordenadas válidas, ubicación del repartidor con permiso y una tarjeta inferior para abrir la visita. Incidencias conserva los problemas de la jornada y de sincronización. El detalle se abre como panel inferior; en agua prioriza consumo, deuda, envases, navegación, teléfono y tres accesos al formulario de cierre existente.
  - Funcionar aunque haya señal intermitente y sincronizar sin duplicar operaciones al volver la conexión.
  - Las jornadas descargadas se consultan sin conexión, incluso al reabrir la aplicación; si falta una, se necesita conexión para descargarla. Cada hoja queda aislada por empresa, repartidor y fecha. La cola de operaciones y evidencias permanece separada por cuenta y se sincroniza para todas las jornadas; la confirmación actualiza la hoja de la jornada correspondiente. Una hoja de una versión anterior sin fecha operativa requiere conectarse una vez para habilitar nuevos cierres.

### Integridad de visitas y cobranzas
- El cobro pertenece a la visita física y puede registrarse aunque la entrega no se complete, se reprograme o sea parcial. Cada reintento sugiere el saldo pendiente descontando lo cobrado antes; los pagos anteriores conservan su visita original.
- Un importe superior al previsto, o un cobro sin importe previsto, requiere confirmación y motivo. El importe real no se ajusta automáticamente.
- Una incidencia no cambia el resultado de una visita ya cerrada. La corrección administrativa requiere motivo y conserva el cierre anterior en el historial; si las entregas ya pasaron a un reintento, se concilian antes de corregir.
- En una visita parcial con varios remitos, administración indica cuáles siguen pendientes. El estado de la visita no establece el resultado individual de cada remito.

## 4. Límites funcionales explícitos (Qué NO debe hacer)
- **No** es un sistema de gestión de stock, inventario, compras ni facturación/ERP.
- **No** obliga a crear un catálogo de productos o SKUs para despachar una parada.
- **No** incluye recorridos guiados, datos de demostración preinstalados ni flujos de onboarding artificiales.
- **No** agrega complejidad de ruteo o mapas que no aporte valor directo al reparto local diario.

## 5. Perfil de reparto domiciliario de agua
- Una empresa `water_delivery` planifica visitas por consumo habitual estimado o cantidad confirmada, sin remitos ni bultos. Puede configurar productos y precios especiales por cliente. Las visitas dinámicas habilitadas admiten otros productos y envases; la activación comercial permanece deshabilitada mientras se completa la validación. La venta se calcula con las cantidades efectivamente entregadas y los precios congelados en la visita.
- Las visitas recurrentes de agua conservan el repartidor habitual por día y su orden al materializarse; la cobertura de una ausencia y el orden operativo son decisiones de la jornada. Las rutas publicadas no reciben visitas automáticamente.
- Los envases retornables y la cuenta corriente operativa del cliente se registran por separado. Efectivo confirmado, transferencia pendiente y saldo de cliente son conceptos distintos. Un anticipo queda a favor hasta una venta o ajuste posterior.
- Una visita sin compra puede incluir devolución de envases o pago de deuda; no genera venta ni reintento automático. Una entrega parcial requiere cantidades pendientes expresamente confirmadas.
- Las empresas existentes conservan el perfil general, incluso si usaban el módulo de agua legado. La conversión de una empresa existente exige revisión administrativa separada.
