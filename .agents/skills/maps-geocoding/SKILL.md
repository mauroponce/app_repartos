---
name: maps-geocoding
description: Usar cuando se trabaje con MapLibre GL JS, PMTiles, pins arrastrables, LocationIQ o importación con Gemini Flash-Lite.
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
   - Paso 1: Si hay clave, normalizar el lote con `gemini-3.5-flash-lite` y salida JSON estructurada; sin clave o ante fallas, usar el fallback determinista local. Validar localidades contra el catálogo de la empresa. La operación diaria no requiere IA; `scripts/deploy.sh` exige hoy `GEMINI_API_KEY` para desplegar.
   - Paso 2: Geocodificar en LocationIQ respetando rate limit (ej. pausa/throttle entre requests). Si el confidence es alto → `confirmed`; si es ambiguo → `needs_review`; si falla → `unlocated`.
