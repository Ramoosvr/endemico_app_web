import { Controller } from "@hotwired/stimulus"

// Pago dividido: varias filas (método + monto en MXN) que deben sumar el total exacto.
export default class extends Controller {
  static targets = ["rows", "template", "remaining", "hint", "submit"]
  static values  = { total: Number, rate: Number }

  connect() {
    this.addRow(null, "efectivo")
    this.addRow(null, "tarjeta")
    this.recalc()
  }

  addRow(event, method = null) {
    const node = this.templateTarget.content.firstElementChild.cloneNode(true)
    if (method) node.querySelector(".split-method").value = method
    this.rowsTarget.appendChild(node)
    this.recalc()
  }

  removeRow(event) {
    if (this.rowsTarget.children.length <= 2) return
    event.currentTarget.closest(".split-row").remove()
    this.recalc()
  }

  fill(event) {
    const row = event.currentTarget.closest(".split-row")
    const input = row.querySelector(".split-amount")
    input.value = ""
    const rest = this.round(this.totalValue - this.paid())
    if (rest > 0) input.value = rest.toFixed(2)
    this.recalc()
  }

  paid() {
    return Array.from(this.rowsTarget.querySelectorAll(".split-amount"))
      .reduce((sum, el) => sum + (parseFloat(el.value || "0") || 0), 0)
  }

  recalc() {
    this.rowsTarget.querySelectorAll(".split-row").forEach(row => {
      const method = row.querySelector(".split-method").value
      const amount = parseFloat(row.querySelector(".split-amount").value || "0") || 0
      const usd = row.querySelector(".split-usd")
      usd.textContent = (method === "dolares" && amount > 0 && this.rateValue > 0)
        ? `≈ ${(amount / this.rateValue).toFixed(2)} USD`
        : ""
    })

    const filled = Array.from(this.rowsTarget.querySelectorAll(".split-amount"))
      .filter(el => (parseFloat(el.value || "0") || 0) > 0).length
    const diff = this.round(this.totalValue - this.paid())

    this.remainingTarget.classList.toggle("cash-row-value--short", diff !== 0)
    this.hintTarget.classList.toggle("cash-hint--error", diff < 0)

    if (diff > 0) {
      this.remainingTarget.textContent = this.fmt(diff)
      this.hintTarget.textContent = `Faltan ${this.fmt(diff)} para cubrir el total.`
      this.submitTarget.disabled = true
    } else if (diff < 0) {
      this.remainingTarget.textContent = `sobran ${this.fmt(-diff)}`
      this.hintTarget.textContent = `Los montos pasan el total por ${this.fmt(-diff)}.`
      this.submitTarget.disabled = true
    } else if (filled < 2) {
      this.remainingTarget.textContent = this.fmt(0)
      this.hintTarget.textContent = "Usa al menos dos métodos (si es uno solo, usa su botón)."
      this.submitTarget.disabled = true
    } else {
      this.remainingTarget.textContent = this.fmt(0)
      this.hintTarget.textContent = "Montos completos."
      this.submitTarget.disabled = false
    }
  }

  round(n) { return Math.round(n * 100) / 100 }

  fmt(n) {
    return `$${n.toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}`
  }
}
