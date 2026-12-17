---
name: routing-engine
description: Usar al implementar, modificar o testear el armado automático de rutas, cálculo de distancias o reordenamiento de paradas.
---

# Motor de Ruteo en Ruby (Sin OSRM/VROOM)

1. **Cálculo de distancia y tiempo:**
   - Distancia entre dos coordenadas `(lat1, lon1)` y `(lat2, lon2)` mediante fórmula **Haversine** en km × factor de corrección urbana AMBA (`1.30` configurable por empresa).
   - Tiempo de viaje estimado usando velocidad promedio urbana configurable (ej. `25 km/h`) + `service_minutes_per_stop` de la empresa.

2. **Heurística de armado (`Cluster-First, Route-Second`):**
   - Agrupar paradas pendientes del día por Repartidor/zona habitual cuando exista afinidad, o por cercanía angular/geográfica (barrido radial desde el depósito) respetando capacidad máxima opcional de `bultos` o `peso_kg`.
   - Ordenar cada ruta partiendo del depósito (`company.depot_lat`, `company.depot_lon`), priorizando ventanas horarias preferenciales (`preferred_time_from` / `preferred_time_to`) como penalización suave (no bloqueo duro) y aplicando mejora local **2-opt** para eliminar cruces.
   - Retornar al depósito al final si `company.return_to_depot` es `true`.

3. **Reasignación rápida:**
   - Permitir mover una parada entre rutas o cambiar el Repartidor/vehículo asignado recalculando tiempos estimados sin perder los datos de carga (`numero_remito`, `resumen_mercaderia`, `monto_a_cobrar`).
