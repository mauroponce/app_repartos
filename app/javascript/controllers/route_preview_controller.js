import { Controller } from "@hotwired/stimulus"
import { createRouteMap, numberedIcon, validLineGeometry, validPoint } from "route_map"

export default class extends Controller {
  static values = { geometry: Object, stops: Array, tilesUrl: String }

  async connect() {
    try {
      this.routeMap = await createRouteMap(this.element, { tilesUrl: this.tilesUrlValue,
        tileError: () => { this.element.setAttribute("aria-description", "Teselas no disponibles; el recorrido vial y las paradas siguen visibles.") } })
      if (!this.routeMap) return
      const { L, map } = this.routeMap
      if (!validLineGeometry(this.geometryValue)) { this.element.setAttribute("aria-description", "Sin geometría vial calculada."); return }
      const route = L.geoJSON(this.geometryValue, { style: { color: "#7958b6", weight: 4 } }).addTo(map)
      const bounds = route.getBounds()
      this.stopsValue.forEach((stop, index) => {
        const point = stop.coordinates
        if (!Array.isArray(point) || !validPoint(point[1], point[0])) return
        const label = document.createElement("span"); label.textContent = `${index + 1}. ${stop.name}`
        L.marker([point[1], point[0]], { icon: numberedIcon(L, index + 1, "chosen") }).bindTooltip(label).addTo(map)
        bounds.extend([point[1], point[0]])
      })
      map.fitBounds(bounds, { padding: [35, 35], maxZoom: 14 })
    } catch { this.element.textContent = "No se pudo mostrar el mapa. Revisá el orden y las métricas antes de publicar." }
  }
  disconnect() { this.routeMap?.destroy() }
}
