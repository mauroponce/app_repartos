import { Controller } from "@hotwired/stimulus"
import { createRouteMap, numberedIcon, validLineGeometry, validPoint } from "route_map"

export default class extends Controller {
  static targets = ["date", "driver", "departure", "origin", "name", "state", "order", "selectedOrder", "marked", "search", "city", "timeFilter", "unlocated", "availableTab", "selectedTab", "list", "map", "mapMessage", "stops", "empty", "count", "distance", "duration", "finish", "message", "error", "retry"]
  static values = { availableUrl: String, tilesUrl: String, depotLatitude: Number, depotLongitude: Number, geometry: Object }

  connect() {
    this.groupOrder = []
    this.tab = "available"
    this.dirty = false
    this.mapFitted = false
    this.nameWasEdited = !!this.nameTarget.value
    this.onBeforeUnload = event => { if (this.dirty) { event.preventDefault(); event.returnValue = "" } }
    window.addEventListener("beforeunload", this.onBeforeUnload)
    this.render()
    this.initializeMap()
  }

  disconnect() {
    window.removeEventListener("beforeunload", this.onBeforeUnload)
    this.routeMap?.destroy()
  }

  nameEdited() { this.nameWasEdited = true; this.changed() }
  originChanged() { this.changed(); this.renderMap() }
  changed() {
    this.dirty = true
    this.stateTarget.textContent = "Cambios sin guardar"
    this.messageTarget.textContent = "Cambios sin guardar · estimaciones anteriores invalidadas"
    this.distanceTarget.textContent = "Sin calcular"
    this.durationTarget.textContent = "Sin calcular"
    this.finishTarget.textContent = "Sin calcular"
    if (this.routeLine) { this.map?.removeLayer(this.routeLine); this.routeLine = null }
    this.autoName()
  }

  autoName() {
    if (this.nameWasEdited) return
    const driver = this.driverTarget.selectedOptions[0]?.textContent || "Sin repartidor"
    const [year, month, day] = this.dateTarget.value.split("-")
    const cities = [...new Set([...this.groups.values()].flat().map(order => order.dataset.city))].sort()
    const zone = cities.length === 1 ? cities[0] : cities.length ? "Varias zonas" : "Sin zona"
    this.nameTarget.placeholder = `${zone} · ${driver} · ${day || "--"}/${month || "--"}/${year || "----"}`
  }

  dateChanged() {
    if ((this.dirty || this.selectedOrderTargets.some(input => input.checked)) && !window.confirm("Cambiar la fecha quitará las entregas elegidas y los cambios sin guardar. ¿Continuar?")) {
      this.dateTarget.value = this.previousDate || this.dateTarget.defaultValue
      return
    }
    this.previousDate = this.dateTarget.value
    this.selectedOrderTargets.forEach(input => { input.checked = false; input.disabled = true })
    this.groupOrder = []
    this.changed()
    this.messageTarget.textContent = "Cargando entregas de la nueva fecha…"
    this.render()
    const url = new URL(this.availableUrlValue, window.location.origin)
    url.searchParams.set("date", this.dateTarget.value)
    this.element.querySelector("turbo-frame#available_orders").src = url.toString()
  }

  frameLoaded() {
    this.retryTarget.hidden = true
    this.messageTarget.textContent = "Entregas actualizadas · cambios sin guardar"
    this.cityTarget.replaceChildren(new Option("Todas las localidades", ""))
    ;[...new Set(this.orderTargets.map(order => order.dataset.city))].sort().forEach(city => this.cityTarget.add(new Option(city, city)))
    this.render()
  }

  frameFailed() {
    this.messageTarget.textContent = "No sincronizado: no se cargaron las entregas de la fecha. Reintentá la carga."
    this.retryTarget.hidden = false
  }

  retryAvailability() {
    this.messageTarget.textContent = "Cargando entregas…"
    const url = new URL(this.availableUrlValue, window.location.origin)
    url.searchParams.set("date", this.dateTarget.value)
    url.searchParams.set("retry", Date.now())
    this.element.querySelector("turbo-frame#available_orders").src = url.toString()
  }

  selectionChanged() { this.changed(); this.render() }
  showAvailable() { this.tab = "available"; this.render() }
  showSelected() { this.tab = "selected"; this.render() }
  filter() { this.renderList() }

  selectVisible() {
    this.orderTargets.filter(order => !order.hidden).forEach(order => order.querySelector('[data-route-workspace-target="marked"]').checked = true)
  }
  addVisible() {
    const visible = this.orderTargets.filter(order => !order.hidden)
    if (visible.length > 10 && !window.confirm(`Agregar las ${visible.length} entregas visibles, ¿continuar?`)) return
    visible.forEach(order => order.querySelector('[data-route-workspace-target="selectedOrder"]').checked = true)
    if (visible.length) { this.tab = "selected"; this.changed(); this.render() }
  }
  addMarked() { this.updateMarked(true) }
  removeMarked() { this.updateMarked(false) }
  clearSelection() {
    const selected = this.selectedOrderTargets.filter(input => input.checked)
    if (selected.length > 10 && !window.confirm(`Quitar las ${selected.length} entregas de la ruta, ¿continuar?`)) return
    selected.forEach(input => input.checked = false)
    if (selected.length) this.changed()
    this.render()
  }
  focusOrder(event) { this.focusMap(event.currentTarget) }
  updateMarked(value) {
    const marked = this.orderTargets.filter(order => order.querySelector('[data-route-workspace-target="marked"]').checked)
    if (marked.length > 10 && !window.confirm(`${value ? "Agregar" : "Quitar"} ${marked.length} entregas, ¿continuar?`)) return
    marked.forEach(order => {
      order.querySelector('[data-route-workspace-target="selectedOrder"]').checked = value
      order.querySelector('[data-route-workspace-target="marked"]').checked = false
    })
    if (value && marked.length) this.tab = "selected"
    if (marked.length) this.changed()
    this.render()
  }

  render() {
    this.groups = new Map()
    this.orderTargets.filter(order => order.querySelector('[data-route-workspace-target="selectedOrder"]').checked).forEach(order => {
      if (!this.groups.has(order.dataset.key)) this.groups.set(order.dataset.key, [])
      this.groups.get(order.dataset.key).push(order)
    })
    this.groupOrder = this.groupOrder.filter(key => this.groups.has(key))
    const newKeys = [...this.groups.keys()].filter(key => !this.groupOrder.includes(key))
    newKeys.sort((a, b) => Number(this.groups.get(a)[0].dataset.position || Infinity) - Number(this.groups.get(b)[0].dataset.position || Infinity))
    this.groupOrder.push(...newKeys)
    this.renderList()
    this.renderStops()
    this.renderMap()
    this.autoName()
  }

  renderList() {
    const query = this.searchTarget.value.toLocaleLowerCase("es").trim()
    this.availableTabTarget.setAttribute("aria-selected", String(this.tab === "available"))
    this.selectedTabTarget.setAttribute("aria-selected", String(this.tab === "selected"))
    this.orderTargets.forEach(order => {
      const selected = order.querySelector('[data-route-workspace-target="selectedOrder"]').checked
      order.hidden = (this.tab === "available" ? selected : !selected) ||
        (query && !order.dataset.search.includes(query)) ||
        (this.cityTarget.value && order.dataset.city !== this.cityTarget.value) ||
        (this.timeFilterTarget.value === "morning" && (order.dataset.hour === "" || Number(order.dataset.hour) >= 12)) ||
        (this.timeFilterTarget.value === "afternoon" && (order.dataset.hour === "" || Number(order.dataset.hour) < 12)) ||
        (this.timeFilterTarget.value === "unknown" && order.dataset.hour !== "") ||
        (this.unlocatedTarget.checked && order.dataset.located === "true")
    })
  }

  renderStops() {
    this.stopsTarget.replaceChildren()
    const count = [...this.groups.values()].reduce((sum, group) => sum + group.length, 0)
    this.countTarget.textContent = `${count} ${count === 1 ? "entrega" : "entregas"} · ${this.groups.size} ${this.groups.size === 1 ? "parada" : "paradas"}`
    this.emptyTarget.hidden = this.groups.size > 0
    this.groupOrder.forEach((key, index) => {
      const group = this.groups.get(key)
      const stop = document.createElement("li")
      stop.className = "planning-stop"
      stop.dataset.key = key
      const details = document.createElement("div")
      const title = document.createElement("strong")
      title.textContent = `${index + 1}. ${group[0].dataset.customer}`
      const address = document.createElement("p")
      address.textContent = `${group[0].dataset.address} · ${group[0].dataset.time}`
      const orders = document.createElement("p")
      orders.textContent = `${group.length} ${group.length === 1 ? "pedido" : "pedidos"}: ${group.map(row => `#${row.dataset.id}`).join(", ")}`
      details.append(title, address, orders)
      group.forEach(row => {
        const hidden = document.createElement("input")
        hidden.type = "hidden"; hidden.name = "ordered_order_ids[]"; hidden.value = row.dataset.id
        details.append(hidden)
      })
      const controls = document.createElement("div")
      controls.className = "heading-actions"
      const drag = this.control("⋮⋮", `Arrastrar parada ${index + 1}`, () => {})
      drag.classList.add("planner-drag-handle")
      drag.tabIndex = -1
      drag.setAttribute("aria-hidden", "true")
      drag.addEventListener("pointerdown", event => this.startPointerDrag(event, key, stop))
      const up = this.control("↑", `Subir parada ${index + 1}`, () => this.move(index, -1))
      up.disabled = index === 0
      const down = this.control("↓", `Bajar parada ${index + 1}`, () => this.move(index, 1))
      down.disabled = index === this.groupOrder.length - 1
      const remove = this.control("×", `Quitar parada ${index + 1}`, () => { group.forEach(row => row.querySelector('[data-route-workspace-target="selectedOrder"]').checked = false); this.changed(); this.render() })
      controls.append(drag, up, down, remove)
      stop.append(details, controls)
      stop.addEventListener("click", event => { if (event.target.closest("button")) return; this.focusMap(group[0]) })
      this.stopsTarget.append(stop)
    })
  }

  startPointerDrag(event, key, stop) {
    if (event.button !== 0) return
    event.preventDefault()
    const handle = event.currentTarget
    handle.setPointerCapture(event.pointerId)
    stop.classList.add("planner-dragging")
    const destination = pointer => document.elementFromPoint(pointer.clientX, pointer.clientY)?.closest(".planner-stops .planning-stop")
    const move = pointer => {
      this.stopsTarget.querySelectorAll(".planner-drop-target").forEach(node => node.classList.remove("planner-drop-target"))
      destination(pointer)?.classList.add("planner-drop-target")
    }
    const finish = pointer => {
      handle.removeEventListener("pointermove", move)
      handle.removeEventListener("pointercancel", finish)
      stop.classList.remove("planner-dragging")
      this.stopsTarget.querySelectorAll(".planner-drop-target").forEach(node => node.classList.remove("planner-drop-target"))
      const target = destination(pointer)
      if (pointer.type === "pointerup" && target) this.reorder(key, target.dataset.key)
    }
    handle.addEventListener("pointermove", move)
    handle.addEventListener("pointerup", finish, { once: true })
    handle.addEventListener("pointercancel", finish, { once: true })
  }

  control(text, label, callback) {
    const button = document.createElement("button")
    button.type = "button"; button.className = "btn btn-white btn-sm"; button.textContent = text
    button.setAttribute("aria-label", label); button.addEventListener("click", callback)
    return button
  }

  move(index, direction) {
    const other = index + direction
    ;[this.groupOrder[index], this.groupOrder[other]] = [this.groupOrder[other], this.groupOrder[index]]
    this.changed(); this.render()
    this.stopsTarget.children[other]?.querySelector('button[aria-label^="Subir"]')?.focus()
  }

  reorder(from, to) {
    if (!this.groupOrder.includes(from) || !this.groupOrder.includes(to) || from === to) return
    const destination = this.groupOrder.indexOf(to)
    this.groupOrder.splice(this.groupOrder.indexOf(from), 1)
    this.groupOrder.splice(destination, 0, from)
    this.changed(); this.render()
  }

  async initializeMap() {
    try {
      this.routeMap = await createRouteMap(this.mapTarget, { tilesUrl: this.tilesUrlValue,
        tileError: () => { this.mapMessageTarget.textContent = "No se pudieron cargar las teselas. La lista y los puntos disponibles siguen utilizables." } })
      if (!this.routeMap) return
      this.L = this.routeMap.L
      this.map = this.routeMap.map
      this.map.on("dragstart", () => { this.mapFitted = true })
      this.map.on("zoomstart", () => { this.mapFitted = true })
      this.markers = this.L.layerGroup().addTo(this.map)
      this.renderMap()
    } catch {
      this.mapMessageTarget.textContent = "Mapa no disponible. Podés seguir planificando y guardar el orden manual."
    }
  }

  renderMap() {
    if (!this.map || !this.markers) return
    this.markers.clearLayers()
    if (this.routeLine) { this.map.removeLayer(this.routeLine); this.routeLine = null }
    const bounds = []
    const positions = new Map(this.groupOrder.map((key, index) => [key, index + 1]))
    const mapped = new Set()
    if (this.hasOriginTarget && this.originTarget.value === "depot" && this.hasDepotLatitudeValue && this.hasDepotLongitudeValue) {
      const depot = [this.depotLatitudeValue, this.depotLongitudeValue]
      const icon = numberedIcon(this.L, "D", "depot")
      this.L.marker(depot, { icon, title: "Depósito" }).addTo(this.markers)
      bounds.push(depot)
    }
    this.orderTargets.forEach(order => {
      if (order.dataset.located !== "true") return
      if (mapped.has(order.dataset.key)) return
      mapped.add(order.dataset.key)
      const lat = Number(order.dataset.latitude), lon = Number(order.dataset.longitude)
      if (!validPoint(lat, lon)) return
      const selected = order.querySelector('[data-route-workspace-target="selectedOrder"]').checked
      const point = [lat, lon]
      const icon = numberedIcon(this.L, selected ? positions.get(order.dataset.key) : "·", selected ? "chosen" : "")
      const marker = this.L.marker(point, { icon, title: order.dataset.customer }).addTo(this.markers)
      marker.on("click", () => { this.tab = selected ? "selected" : "available"; this.renderList(); order.hidden = false; order.scrollIntoView({ block: "center", behavior: "smooth" }); order.classList.add("planner-focused"); setTimeout(() => order.classList.remove("planner-focused"), 1600) })
      bounds.push(point)
    })
    const geometry = this.hasGeometryValue ? this.geometryValue : null
    if (!this.dirty && validLineGeometry(geometry)) {
      this.routeLine = this.L.geoJSON(geometry, { style: { color: "#7958b6", weight: 4 } }).addTo(this.map)
    }
    if (bounds.length || this.routeLine) {
      const mapBounds = bounds.length ? this.L.latLngBounds(bounds) : this.routeLine.getBounds()
      if (this.routeLine) mapBounds.extend(this.routeLine.getBounds())
      if (!this.mapFitted) { this.map.fitBounds(mapBounds, { padding: [35, 35], maxZoom: 13 }); this.mapFitted = true }
      this.mapMessageTarget.textContent = this.routeLine ? "Recorrido vial OSRM del orden actual. Los horarios y kilómetros son estimaciones." : "Puntos de entregas verificadas. El trazado vial aparece únicamente tras un cálculo OSRM válido."
    }
    else this.mapMessageTarget.textContent = "No hay ubicaciones verificadas para mostrar. Podés guardar la hoja manualmente."
  }

  focusMap(order) {
    if (!this.map || order.dataset.located !== "true") return
    this.map.setView([Number(order.dataset.latitude), Number(order.dataset.longitude)], Math.max(this.map.getZoom(), 14))
  }

  fitVisible() {
    if (!this.map || !this.markers) return
    const points = this.markers.getLayers().map(layer => layer.getLatLng()).filter(Boolean)
    if (points.length) this.map.fitBounds(points, { padding: [35, 35], maxZoom: 13 })
  }

  submit(event) {
    this.errorTarget.textContent = ""
    const action = event.submitter?.value
    if (action === "optimize" && !this.groups.size) {
      event.preventDefault(); this.errorTarget.textContent = "Agregá entregas antes de optimizar."; return
    }
    if (action === "review" && !this.groups.size) {
      event.preventDefault(); this.errorTarget.textContent = "Agregá entregas antes de revisar."; return
    }
    this.dirty = false
  }
}
