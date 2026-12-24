import { Controller } from "@hotwired/stimulus"

// Conteo físico de piezas contra el stock del sistema. Si no cuadra, el corte
// no se guarda: se recuenta, se registra lo que faltó o se pide autorización.
export default class extends Controller {
  static targets = ["cell", "diff", "alert", "reason", "ask"]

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
    if (this.hasAlertTarget) this.alertTarget.hidden = !bad
    this.bad = bad
    this.checkReason()
  }

  checkReason() {
    const missing = this.cellTargets.some((cell) => cell.querySelector("input").value === "")
    const written = this.hasReasonTarget && this.reasonTarget.value.trim().length >= 5
    if (this.hasAskTarget) this.askTarget.disabled = !(this.bad && written && !missing)
  }
}
