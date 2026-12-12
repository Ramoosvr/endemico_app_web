import { Controller } from "@hotwired/stimulus"

// Cuenta regresiva m:ss hasta una fecha (cambio ofrecido en un pedido de la app).
export default class extends Controller {
  static values = { until: String }

  connect() {
    this.tick()
    this.timer = setInterval(() => this.tick(), 1000)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  tick() {
    const left = Math.max(0, Math.round((Date.parse(this.untilValue) - Date.now()) / 1000))
    const m = Math.floor(left / 60)
    const s = String(left % 60).padStart(2, "0")
    this.element.textContent = `${m}:${s}`
  }
}
