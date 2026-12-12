import { Controller } from "@hotwired/stimulus"

// Cierre: conteo físico de piezas contra el stock del sistema.
export default class extends Controller {
  static targets = ["cell", "diff", "alert", "reasonBox", "reason"]

  connect() { this.check() }

  check() {
    let bad = false
    this.cellTargets.forEach((cell, i) => {
      const input = cell.querySelector("input")
      const diff = this.diffTargets[i]
      cell.classList.remove("caja-stock-cell--ok", "caja-stock-cell--bad")
      if (input.value === "") { diff.textContent = ""; return }
      const delta = Math.round((parseFloat(input.value) - parseFloat(cell.dataset.system)) * 1000) / 1000
      if (delta === 0) {
        diff.textContent = "✓ coincide"
        cell.classList.add("caja-stock-cell--ok")
      } else {
        diff.textContent = delta > 0 ? `sobran ${delta}` : `faltan ${-delta}`
        cell.classList.add("caja-stock-cell--bad")
        bad = true
      }
    })
    // Si no cuadra: aviso y motivo obligatorio.
    if (this.hasAlertTarget) this.alertTarget.hidden = !bad
    if (this.hasReasonBoxTarget) this.reasonBoxTarget.hidden = !bad
    if (this.hasReasonTarget) this.reasonTarget.required = bad
  }
}
