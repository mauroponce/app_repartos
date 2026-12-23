---
name: maps-geocoding
description: Usar cuando se trabaje con MapLibre GL JS, PMTiles, pins arrastrables, LocationIQ o importación de clientes.
---

# Mapas y Geocodificación en RutaHoy v2

1. **Renderizado de mapa (MapLibre + PMTiles):**
   - Usar `maplibre-gl` + librería `pmtiles` registrando `maplibregl.addProtocol("pmtiles", protocol.tile)`.
   - Fuente vectorial desde `PMTILES_URL` (Cloudflare R2). Nunca usar tiles raster de OSM ni Leaflet.
   - Mantener paridad visual con los tokens light/dark definidos en CSS (`--brand`, `--primary`, `--ok`, `--amber`).

2. **Geocodificación de cliente / depósito (LocationIQ):**
   - Solo disparar `Forward Geocoding` al presionar **"Buscar en el mapa"** o dentro del job de importación masiva.
   - Construir consulta acotada a `"#{street} #{number}, #{locality}, #{province}, Argentina"`.
   - Permitir arrastrar el pin en MapLibre; al confirmar, guardar `lat`, `lon` y marcar `location_status = :confirmed` (`manual_location_confirmed = true`).

3. **Importación masiva (`Solid Queue`):**
   - Paso 1: Normalizar el lote de forma determinista y validar localidades contra el catálogo de la empresa, sin APIs de inteligencia artificial.
   - Paso 2: Geocodificar en LocationIQ respetando rate limit (ej. pausa/throttle entre requests). Si el confidence es alto → `confirmed`; si es ambiguo → `needs_review`; si falla → `unlocated`.
