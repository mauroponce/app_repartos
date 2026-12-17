---
name: driver-pwa
description: Usar al desarrollar vistas móviles del repartidor, Service Worker, IndexedDB/localStorage offline o endpoints de cierre de parada.
---

# PWA Offline-First para Repartidores

1. **Experiencia móvil:**
   - Interfaz móvil limpia centrada en la ruta activa del día del Repartidor autenticado.
   - Botones directos por parada para abrir navegación externa (`https://www.google.com/maps/dir/?api=1&destination=LAT,LON` y `https://waze.com/ul?ll=LAT,LON&navigate=yes`).

2. **Cierre de parada y cola offline:**
   - Estados de cierre: `delivered` (entregado), `not_delivered` (no entregado) y `rescheduled` (reprogramar).
   - Campos de cierre: `collected_amount`, `driver_notes`, motivo si no entregó, y adjunto opcional (`photo` o `signature` vía Active Storage).
   - Si no hay conexión, guardar la mutación en cola local (IndexedDB / localStorage) con un `operation_id` (UUID v4 generado en cliente) y reintentar automáticamente al recuperar conectividad (`online` event).

3. **Idempotencia en backend:**
   - El endpoint de cierre en Rails verifica `operation_id` antes de aplicar cambios: si ya fue procesado, devuelve `200 OK` con el estado actual sin duplicar cobros ni eventos.
