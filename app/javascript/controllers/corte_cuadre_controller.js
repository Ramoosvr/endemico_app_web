import { Controller } from "@hotwired/stimulus"

// Corte de caja: compara lo contado con lo que debe haber según el sistema.
// Si no cuadra, el corte no se guarda (el servidor también lo revisa): se
// cuenta otra vez o se pide autorización. El fondo y el sobre salen solos.
export default class extends Controller {
  static targets = ["row", "card", "block", "reason", "ask", "fondo", "sobre"]
  static values = { system: Object, known: Boolean, tolerance: Number, fondo: Number, authorized: Object }

  connect() {
    this.onInput = () => this.recalc()
    this.element.addEventListener("input", this.onInput)
    this.recalc()
  }

  disconnect() { this.element.removeEventListener("input", this.onInput) }

  // Los mismos campos que suma cash_count_controller.
  count(kind) {
    return [...this.element.querySelectorAll(`[data-cash-count-target="${kind}"]`)]
      .reduce((sum, i) => sum + Math.max(0, parseInt(i.value || "0", 10) || 0) * parseInt(i.dataset.denom, 10), 0)
  }

  recalc() {
    const counted = {
      efectivo: this.count("input"),
      dolares: this.count("usdInput"),
      tarjeta: this.hasCardTarget && this.cardTarget.value !== "" ? parseFloat(this.cardTarget.value) || 0 : null
    }
    if (this.hasFondoTarget) {
      const fondo = Math.min(this.fondoValue, counted.efectivo)
      this.fondoTarget.textContent = this.fmt(fondo)
      this.sobreTarget.textContent = this.fmt(counted.efectivo - fondo) + (counted.dolares ? ` + ${this.fmt(counted.dolares, "US$")}` : "")
    }
    if (!this.knownValue) return

    // Antes de contar nada no se regaña a nadie.
    const started = counted.efectivo > 0
    const deltas = {}
    this.rowTargets.forEach((row) => {
      const key = row.dataset.key
      const prefix = key === "dolares" ? "US$" : "$"
      const system = this.systemValue[key]
      const value = counted[key]
      const delta = value === null ? null : Math.round((value - system) * 100) / 100
      const bad = delta !== null && (key === "efectivo" ? Math.abs(delta) > this.toleranceValue : Math.abs(delta) >= 1)
      if (bad) deltas[key] = delta
      const cell = (name) => row.querySelector(`[data-cell="${name}"]`)
      cell("system").textContent = this.fmt(system, prefix)
      cell("counted").textContent = value === null || !started ? "—" : this.fmt(value, prefix)
      cell("diff").textContent = value === null || !started ? "" : Math.abs(delta) < 1 ? "✓ cuadra" : `${delta > 0 ? "sobran" : "faltan"} ${this.fmt(Math.abs(delta), prefix)}`
      row.classList.toggle("cuadre-row--bad", started && bad)
      row.classList.toggle("cuadre-row--ok", started && delta !== null && !bad)
    })

    const ok = !Object.keys(deltas).length || this.authorized(deltas)
    this.blockTarget.hidden = !started || ok
    this.askTarget.disabled = !(started && counted.tarjeta !== null || !this.hasCardTarget) || this.reasonTarget.value.trim().length < 5
  }

  // Se autoriza la diferencia, no el total: si venden algo mientras, sigue sirviendo.
  authorized(deltas) {
    const auth = this.hasAuthorizedValue ? this.authorizedValue : null
    if (!auth || !Object.keys(auth).length) return false
    return [...new Set([...Object.keys(auth), ...Object.keys(deltas)])].every((k) => Math.abs((auth[k] || 0) - (deltas[k] || 0)) < 1)
  }

  fmt(n, prefix = "$") { return `${prefix}${n.toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` }
}
