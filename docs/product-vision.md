# RutaHoy v2 — Visión Funcional y Perfil de Cliente

## 1. Cliente objetivo (ICP)
Distribuidoras locales y regionales pymes (panificados, alimentos, bebidas, insumos comerciales/gastronómicos) que operan con una flota chica o mediana (1 a 15 vehiculos) y entregas recurrentes o diarias.

### Cómo operan hoy y qué les duele
- Hoy suelen depender de planillas, mensajes de WhatsApp, memoria del repartidor o sistemas viejos rígidos.
- El mayor dolor no es solo "calcular una ruta más corta", sino **rearmar rápido cuando pasa algo**: falta un conductor, entra una entrega urgente, un cliente cambia de horario o un repartidor no puede terminar su zona.
- Tampoco tienen tiempo para cargar catálogos complejos de SKUs, stock ni integraciones de ERP en el MVP.

## 2. Principios funcionales rectores
1. **Cero fricción operativa:** Cargar una dirección, armar la ruta del día o reasignar paradas debe tomar segundos, no minutos.
2. **Estado inicial limpio:** Sin datos de ejemplo ni demos cargados por defecto; el sistema refleja la operación real de la empresa desde el día cero.
3. **Flexibilidad ante imprevistos:** Una parada puede moverse de ruta, reordenarse o pasar a otro conductor sin perder remito, carga ni cobranza.
4. **Respaldo humano sobre el mapa:** La geocodificación automática ayuda, pero el encargado/operador siempre puede verificar y ajustar el pin a mano y confirmar (`confirmed`).
5. **La calle manda:** Lo que pasa en el celular del repartidor (entregado, no entregado, reprogramado, cobro, nota) debe ser simple, rápido y resistente a cortes de señal.

## 3. Capacidades funcionales clave (Qué SÍ debe hacer el producto)
- **Empresa y base operativa:**
  - Configurar datos de la empresa, catálogo de localidades válidas según provincia y ubicación del depósito (punto de partida y referencia del mapa).
  - Definir parámetros operativos base (hora de salida habitual, minutos estimados por parada, retorno al depósito).
- **Cartera de clientes:**
  - Registrar y editar clientes con dirección (`calle`, `altura`, `localidad` validada contra la provincia), recurrencia (`semanal`, `quincenal`, `puntual`), franja horaria preferencial y notas.
  - Resolver ubicación en el mapa al buscar o importar, permitiendo mover el pin manualmente y dejar el estado claro (`confirmed`, `needs_review`, `unlocated`).
  - Nunca pisar coordenadas confirmadas manualmente por una reimportación automática.
- **Carga rápida e importación:**
  - Permitir alta manual ágil y carga/importación por lotes normalizando localidades contra el catálogo de la empresa y marcando qué requiere revisión humana.
- **Planificación y reasignación diaria:**
  - Armar las rutas del día por conductor/vehículo con un ordenamiento razonable y editable a mano.
  - Reasignar paradas entre conductores/rutas cuando hay ausencias o desbalances de carga, recalculando tiempos/distancias estimadas.
  - Registrar en cada parada solo lo que importa para el reparto y la rendición: número de remito, resumen libre de mercadería, bultos/peso, monto a cobrar y notas.
- **Ejecución del repartidor (PWA):**
  - Ver las paradas ordenadas del día, abrir navegación externa (Google Maps / Waze) y cerrar cada parada (`entregado`, `no entregado`, `reprogramar`) con monto cobrado, motivo/observación y evidencia opcional.
  - Funcionar aunque haya señal intermitente y sincronizar sin duplicar operaciones al volver la conexión.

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
- Una empresa `water_delivery` planifica visitas por consumo habitual estimado o cantidad confirmada, sin remitos, bultos ni catálogo de productos. La venta se calcula sólo con bidones entregados y precio congelado en la visita.
- Los envases retornables y la cuenta corriente operativa del cliente se registran por separado. Efectivo confirmado, transferencia pendiente y saldo de cliente son conceptos distintos. Un anticipo queda a favor hasta una venta o ajuste posterior.
- Una visita sin compra puede incluir devolución de envases o pago de deuda; no genera venta ni reintento automático. Una entrega parcial requiere cantidades pendientes expresamente confirmadas.
- Las empresas existentes conservan el perfil general, incluso si usaban el módulo de agua legado. La conversión de una empresa existente exige revisión administrativa separada.
