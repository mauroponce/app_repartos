import { createRouteMap, validLineGeometry, validPoint } from "route_map"

const resultName = stop => {
  if (stop.localState === "conflict" || stop.localState === "invalid") return "Registro en conflicto"
  if (stop.status === "pending") return "Pendiente"
  if (stop.status === "completed") return stop.outcome === "partial" ? "Visita realizada, entrega parcial" :
    stop.outcome === "no_merchandise" ? "Visita realizada sin mercadería" :
    stop.outcome === "attention" ? "Visita realizada, requiere revisión" : "Visita realizada"
  return "Visita intentada sin entrega"
}

export class DriverRouteMap {
  constructor({ element, tilesUrl, stops, geometry, onSelect, onOpen, onTileError }) {
    Object.assign(this, { element, tilesUrl, stops, geometry, onSelect, onOpen, onTileError })
    this.markers = new Map()
    this.pendingOnly = false
  }

  async connect() {
    this.shared = await createRouteMap(this.element, { tilesUrl: this.tilesUrl, tileError: this.onTileError })
    if (!this.shared) return
    const { L, map } = this.shared
    this.layer = L.layerGroup().addTo(map)
    if (validLineGeometry(this.geometry)) {
      this.road = L.geoJSON(this.geometry, { style: { color: "#4258f5", weight: 5, opacity: .82 } }).addTo(map)
    }
    this.update(this.stops)
    this.fit()
  }

  disconnect() { this.shared?.destroy(); this.shared = null; this.markers.clear() }

  update(stops) {
    this.stops = stops
    if (!this.shared) return
    const { L } = this.shared
    this.groups = new Map()
    for (const stop of stops.filter(row => this.visible(row) && validPoint(row.latitude, row.longitude))) {
      const key = this.key(stop)
      if (!this.groups.has(key)) this.groups.set(key, [])
      this.groups.get(key).push(stop)
    }
    for (const [key, marker] of this.markers) if (!this.groups.has(key)) { this.layer.removeLayer(marker); this.markers.delete(key) }
    for (const [key, group] of this.groups) {
      const stop = group[0]
      let marker = this.markers.get(key)
      if (!marker) {
        marker = L.marker([stop.latitude, stop.longitude])
        marker.on("click", () => {
          const current = this.groups.get(key) || []
          if (current.length) this.select(current[0].id)
          marker.bindPopup(this.popupForGroup(current)).openPopup()
        })
        this.markers.set(key, marker)
      }
      marker.setIcon(this.icon(group))
      const tooltip = document.createElement("span")
      tooltip.textContent = group.length === 1 ? `Parada ${stop.position}: ${stop.name}. ${resultName(stop)}${stop.localState && stop.localState !== "synced" ? ", guardada en este dispositivo" : ""}` :
        `${group.length} paradas en esta ubicación: ${group.map(row => row.position).join(", ")}`
      marker.bindTooltip(tooltip)
      this.layer.addLayer(marker)
    }
  }

  key(stop) { return `${stop.latitude},${stop.longitude}` }
  markerFor(id) { const stop = this.stops.find(row => String(row.id) === String(id)); return stop && this.markers.get(this.key(stop)) }

  icon(group) {
    const { L } = this.shared
    const stop = group[0]
    const pin = document.createElement("span")
    const state = group.length > 1 ? "cluster" : stop.localState === "conflict" || stop.localState === "invalid" ? "conflict" :
      stop.status === "completed" ? stop.outcome === "partial" || stop.outcome === "attention" ? "partial" : "completed" :
        stop.status === "pending" ? "pending" : "failed"
    const local = group.some(row => row.localState && row.localState !== "synced")
    const conflict = group.some(row => row.localState === "conflict" || row.localState === "invalid")
    pin.className = `stop-pin ${state}${local ? " local" : ""}${group.some(row => String(this.selected) === String(row.id)) ? " selected" : ""}`
    pin.textContent = group.length > 1 ? `${group.length} paradas${conflict ? " !" : local ? " •" : ""}` :
      `${stop.position}${conflict ? "!" : local ? "•" : ""}`
    return L.divIcon({ className: "stop-icon-anchor", html: pin.outerHTML, iconSize: [group.length > 1 ? 70 : 38, 38], iconAnchor: [group.length > 1 ? 35 : 19, 19] })
  }

  popupForGroup(group) {
    if (group.length === 1) return this.popupFor(group[0])
    const node = document.createElement("div")
    const title = document.createElement("strong")
    title.textContent = `${group.length} paradas en esta ubicación`
    node.append(title)
    for (const stop of group) {
      const detail = document.createElement("details")
      const summary = document.createElement("summary")
      summary.textContent = `Parada ${stop.position} · ${stop.name} · ${resultName(stop)}`
      detail.append(summary, this.popupFor(stop))
      node.append(detail)
    }
    return node
  }

  popupFor(stop) {
    const node = document.createElement("div")
    if (!stop) return node
    const line = (tag, value) => { const child = document.createElement(tag); child.textContent = value; node.append(child) }
    line("strong", `Parada ${stop.position} · ${stop.name}`)
    line("p", stop.address || "Sin dirección")
    line("p", stop.window || "Sin horario indicado")
    line("p", `${resultName(stop)}${stop.localState && stop.localState !== "synced" ? " · resultado local, sin confirmar en servidor" : " · confirmado en servidor"}`)
    line("p", `${stop.order_count || 0} pedidos · ${(stop.items || []).map(item => item.description).join(", ") || "Sin productos detallados"}`)
    if (stop.orders?.length) line("p", `Pedidos: ${stop.orders.map(order => `#${order.id} (${order.fulfillment === "full" ? "completo" : order.fulfillment === "partial" ? "parcial" : order.status})`).join(", ")}`)
    if (stop.notes) line("p", `Indicaciones: ${stop.notes}`)
    const button = document.createElement("button")
    button.type = "button"
    button.textContent = "Ver detalle de la visita"
    button.addEventListener("click", () => this.onOpen(stop.id))
    node.append(button)
    return node
  }

  select(id, { center = false } = {}) {
    const previous = this.stops.find(stop => String(stop.id) === String(this.selected))
    this.selected = String(id)
    const stop = this.stops.find(row => String(row.id) === String(id))
    for (const item of [previous, stop]) if (item && this.groups?.has(this.key(item))) this.markerFor(item.id)?.setIcon(this.icon(this.groups.get(this.key(item))))
    if (center && stop && validPoint(stop.latitude, stop.longitude)) this.shared?.map.setView([stop.latitude, stop.longitude], 16)
    this.onSelect(id)
  }

  setPendingOnly(value) { this.pendingOnly = value; this.update(this.stops) }
  visible(stop) { return !this.pendingOnly || stop.status === "pending" || stop.localState === "conflict" || stop.localState === "invalid" }

  fit() {
    const points = this.stops.filter(stop => this.visible(stop) && validPoint(stop.latitude, stop.longitude)).map(stop => [stop.latitude, stop.longitude])
    if (points.length) this.shared?.map.fitBounds(points, { padding: [28, 28], maxZoom: 15 })
  }

  next() {
    const stop = this.stops.find(row => row.status === "pending" && validPoint(row.latitude, row.longitude))
    if (stop) this.select(stop.id, { center: true })
    return !!stop
  }
}
