import { Controller } from "@hotwired/stimulus"

// Procesos › Almacén: una tarjeta de conteo. Botones − / +, fichas del abierto
// y una vista previa del total contra lo que dice el POS.
export default class extends Controller {
  static targets = ["form", "closed", "open", "loose", "pieces", "preview"]
  static values = { mode: String, size: Number, system: Number, unit: String, pieces: String, saved: Boolean }

  connect() {
    this.update()
    // Recién guardada: pasa sola a la siguiente que falta.
    if (this.savedValue && this.formTarget.hidden) {
      const next = this.element.parentElement?.querySelector(".alm-card--pending")
      if (next) next.scrollIntoView({ behavior: "smooth", block: "center" })
    }
  }

  toggle(event) {
    const open = this.formTarget.hidden
    this.formTarget.hidden = !open
    event.currentTarget.setAttribute("aria-expanded", String(open))
    if (open) this.update()
  }

  inc(event) { this.step(event, 1) }
  dec(event) { this.step(event, -1) }

  step(event, delta) {
    const input = this[`${event.currentTarget.dataset.field}Target`]
    input.value = Math.max(0, (parseInt(input.value, 10) || 0) + delta)
    this.update()
  }

  total() {
    const size = this.sizeValue
    const closed = this.hasClosedTarget ? (parseFloat(this.closedTarget.value) || 0) : 0
    if (this.modeValue === "envases") {
      const open = this.openTargets.find(r => r.checked)
      return (closed + (open ? parseFloat(open.value) : 0)) * size
    }
    if (this.modeValue === "bascula") {
      const loose = this.hasLooseTarget ? (parseFloat(String(this.looseTarget.value).replace(",", ".")) || 0) : 0
      return closed * size + loose
    }
    const pieces = this.hasPiecesTarget ? (parseFloat(this.piecesTarget.value) || 0) : 0
    return pieces * (size > 0 ? size : 1)
  }

  update() {
    if (!this.hasPreviewTarget) return
    const total = this.total()
    const diff = Math.round((total - this.systemValue) * 1000) / 1000
    const text = diff === 0 ? "cuadra" : `${diff < 0 ? "faltan" : "sobran"} ${this.human(Math.abs(diff))}`
    this.previewTarget.textContent = `Total ${this.human(total)} · ${text}`
    this.previewTarget.classList.toggle("alm-preview--bad", diff !== 0)
  }

  human(qty) {
    if (this.modeValue === "piezas") {
      const n = Math.round(qty / (this.sizeValue > 0 ? this.sizeValue : 1))
      return `${n} ${this.piecesValue}`
    }
    const fmt = n => String(Math.round(n * (n >= 10 ? 10 : 100)) / (n >= 10 ? 10 : 100))
    if (this.unitValue === "ml") return qty >= 1000 ? `${fmt(qty / 1000)} L` : `${fmt(qty)} ml`
    if (this.unitValue === "g") return qty >= 1000 ? `${fmt(qty / 1000)} kg` : `${fmt(qty)} g`
    return `${fmt(qty)} ${this.unitValue}`
  }
}
