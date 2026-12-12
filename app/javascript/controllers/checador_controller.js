import { Controller } from "@hotwired/stimulus"

// iPad: pide un QR nuevo y la lista de checadas cada 25 s (el QR vale 90 s).
export default class extends Controller {
  static values = { url: String }
  static targets = [ "qr", "list" ]

  connect() {
    this.timer = setInterval(() => this.refresh(), 25000)
    this.onVisible = () => { if (!document.hidden) this.refresh() }
    document.addEventListener("visibilitychange", this.onVisible)
  }

  disconnect() {
    clearInterval(this.timer)
    document.removeEventListener("visibilitychange", this.onVisible)
  }

  async refresh() {
    try {
      const response = await fetch(this.urlValue, { headers: { Accept: "application/json" }, credentials: "same-origin" })
      if (!response.ok) return
      const data = await response.json()
      this.qrTarget.innerHTML = data.svg
      if (this.hasListTarget) this.listTarget.innerHTML = data.list
    } catch (_) { /* sin red: se reintenta en el siguiente ciclo */ }
  }
}
