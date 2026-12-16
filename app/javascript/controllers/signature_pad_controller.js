import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["canvas"]

  connect() {
    this.drawing = false
    this.hasStrokes = false
    this.setupCanvas()
  }

  setupCanvas() {
    const canvas = this.canvasTarget
    const rect = canvas.getBoundingClientRect()
    const dpr = window.devicePixelRatio || 1
    canvas.width = Math.max(280, Math.round(rect.width || 320)) * dpr
    canvas.height = 140 * dpr
    this.ctx = canvas.getContext("2d")
    this.ctx.scale(dpr, dpr)
    this.ctx.lineWidth = 2.2
    this.ctx.lineCap = "round"
    this.ctx.lineJoin = "round"
    this.ctx.strokeStyle = "#17233b"
  }

  pointerDown(e) {
    e.preventDefault()
    if (!this.ctx) this.setupCanvas()
    this.drawing = true
    this.hasStrokes = true
    const pos = this.coords(e)
    this.ctx.beginPath()
    this.ctx.moveTo(pos.x, pos.y)
  }

  pointerMove(e) {
    if (!this.drawing) return
    e.preventDefault()
    const pos = this.coords(e)
    this.ctx.lineTo(pos.x, pos.y)
    this.ctx.stroke()
  }

  pointerUp() {
    this.drawing = false
  }

  clear() {
    if (!this.ctx) return
    const c = this.canvasTarget
    this.ctx.save()
    this.ctx.setTransform(1, 0, 0, 1, 0, 0)
    this.ctx.clearRect(0, 0, c.width, c.height)
    this.ctx.restore()
    this.hasStrokes = false
  }

  async toBlob() {
    if (!this.hasStrokes) return null
    return new Promise((resolve) => this.canvasTarget.toBlob((blob) => resolve(blob), "image/png"))
  }

  coords(e) {
    const rect = this.canvasTarget.getBoundingClientRect()
    return { x: e.clientX - rect.left, y: e.clientY - rect.top }
  }
}
