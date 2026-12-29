import maplibregl from "maplibre-gl"
import { Protocol } from "pmtiles"
import { layers, namedFlavor } from "@protomaps/basemaps"

let protocolRegistered = false

export function ensurePmtilesProtocol() {
  if (protocolRegistered) return
  const protocol = new Protocol()
  maplibregl.addProtocol("pmtiles", protocol.tile)
  protocolRegistered = true
}

export function getPmtilesUrl() {
  return document.querySelector('meta[name="rutahoy-pmtiles-url"]')?.content?.trim() || ""
}

export function getGlyphsUrl() {
  return document.querySelector('meta[name="rutahoy-glyphs-url"]')?.content?.trim() ||
    "https://protomaps.github.io/basemaps-assets/fonts/{fontstack}/{range}.pbf"
}

export function currentTheme() {
  return document.documentElement.dataset.theme === "dark" ? "dark" : "light"
}

export function buildMapStyle(theme = currentTheme()) {
  const pmtilesUrl = getPmtilesUrl()
  if (!pmtilesUrl) {
    // Estilo base liviano si aún no se configuró PMTILES_URL en .env
    return {
      version: 8,
      sources: {},
      layers: [
        {
          id: "background",
          type: "background",
          paint: { "background-color": theme === "dark" ? "#1e2636" : "#eaeef4" }
        }
      ]
    }
  }

  const flavorName = theme === "dark" ? "dark" : "light"
  const baseFlavor = namedFlavor(flavorName)
  const flavor = theme === "dark"
    ? baseFlavor
    : {
        ...baseFlavor,
        roads_label_minor: "#111827",
        roads_label_major: "#000000"
      }
  const tileUrl = pmtilesUrl.startsWith("pmtiles://") ? pmtilesUrl : `pmtiles://${pmtilesUrl}`

  return {
    version: 8,
    glyphs: getGlyphsUrl(),
    sources: {
      protomaps: {
        type: "vector",
        url: tileUrl,
        attribution: "© OpenStreetMap · Protomaps"
      }
    },
    layers: layers("protomaps", flavor, { lang: "es" })
  }
}

export function createMapLibreMap(container, { center = [-58.3816, -34.6037], zoom = 12 } = {}) {
  const probe = document.createElement("canvas")
  const context = probe.getContext("webgl2") || probe.getContext("webgl")
  if (!context) {
    throw new Error("WebGL no está disponible")
  }
  ensurePmtilesProtocol()
  const map = new maplibregl.Map({
    container,
    style: buildMapStyle(),
    center,
    zoom,
    attributionControl: false
  })
  map.addControl(new maplibregl.NavigationControl({ showCompass: false }), "bottom-left")
  return map
}

export { maplibregl }
