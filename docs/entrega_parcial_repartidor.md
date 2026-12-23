# Entrega parcial del repartidor

En `general_delivery`, la visita parcial registra bultos o descripción de mercadería pendiente. `Delivery` identifica cada entrega/remito y `DeliveryAttempt` conserva los intentos; si hay varios remitos, administración selecciona cuáles siguen pendientes al reprogramar. El cobro pertenece a la visita, no a un remito individual.

En `water_delivery`, se registran bidones efectivamente entregados y cantidades pendientes confirmadas por formato, vacíos retirados y fecha del reintento. La venta se calcula con lo entregado y el precio de la visita; los pagos en efectivo y transferencia se registran por separado, con transferencia pendiente de revisión. El consumo habitual es estimado y no convierte automáticamente la diferencia en pedido confirmado. Ver [reparto de agua](water-delivery.md).
