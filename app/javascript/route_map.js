export const validLineGeometry = geometry => geometry?.type === "LineString" &&
  Array.isArray(geometry.coordinates) && geometry.coordinates.length >= 2 &&
  geometry.coordinates.length <= 100000 && geometry.coordinates.every(point =>
    Array.isArray(point) && point.length === 2 &&
    Number.isFinite(point[0]) && Number.isFinite(point[1]) &&
    Math.abs(point[0]) <= 180 && Math.abs(point[1]) <= 90)

export const validPoint = (latitude, longitude) =>
  Number.isFinite(latitude) && Number.isFinite(longitude) &&
  Math.abs(latitude) <= 90 && Math.abs(longitude) <= 180

export async function createRouteMap(element, { tilesUrl, tileError, center = [-34.6, -58.45], zoom = 10, referenceStyle = false } = {}) {
  const L = await import("leaflet")
  if (!element.isConnected) return null
  const map = L.map(element, referenceStyle ? { preferCanvas: true, zoomControl: false, zoomSnap: 1,
    zoomAnimation: true, minZoom: 4, maxZoom: 19 } : { scrollWheelZoom: false }).setView(center, zoom)
  if (referenceStyle) {
    map.attributionControl.setPrefix(false)
    map.zoomControl = L.control.zoom({ position: "bottomleft", zoomInTitle: "Acercar", zoomOutTitle: "Alejar" }).addTo(map)
  }
  L.tileLayer(tilesUrl || "https://tile.openstreetmap.org/{z}/{x}/{y}.png", {
    maxZoom: 19, attribution: referenceStyle ? '© <a href="https://www.openstreetmap.org/copyright" target="_blank" rel="noopener">OpenStreetMap</a>' : '&copy; <a href="https://www.openstreetmap.org/copyright">OpenStreetMap</a> contributors'
  }).on("tileerror", () => tileError?.()).addTo(map)
  const observer = new ResizeObserver(() => { if (element.clientWidth && element.clientHeight) map.invalidateSize({ pan: false }) })
  observer.observe(element)
  return { L, map, observer, destroy() { observer.disconnect(); map.remove() } }
}

export function numberedIcon(L, text, className = "") {
  const span = document.createElement("span")
  span.textContent = String(text)
  return L.divIcon({ className: `planner-pin ${className}`, html: span.outerHTML, iconSize: [28, 28] })
}
