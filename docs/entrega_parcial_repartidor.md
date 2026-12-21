# Entrega parcial durante la jornada

La PWA del repartidor permite cerrar una visita como «Entrega parcial». El repartidor indica los bultos pendientes o describe la mercadería faltante, registra el cobro real y su medio de pago, y puede agregar observaciones, fotos, PDF y firma. La operación queda en la cola offline y, al sincronizar, cierra la visita como `partially_delivered` y crea una incidencia vinculada con el mismo `operation_id`.

Administración revisa la incidencia y, si corresponde, selecciona los remitos que pasan al reintento. Puede ajustar el saldo sugerido antes de confirmarlo. La sincronización no crea otra visita ni interpreta resultados individuales por remito. `DeliveryAttempt` conserva el vínculo histórico de cada remito cuando administración programa el reintento.

Este procedimiento usa `Stop`, `Incident`, `Delivery` y `DeliveryAttempt` existentes. Las evidencias se sincronizan por separado, ligadas a la operación de cierre, y quedan visibles en la incidencia.
