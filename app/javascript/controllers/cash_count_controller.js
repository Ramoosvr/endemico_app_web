import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["input", "subtotal", "total", "usdInput", "usdSubtotal", "usdTotal"]

  connect() { this.recalc() }

  recalc() {
    const total = this.sumGroup(this.inputTargets, this.subtotalTargets, "$")
    if (this.hasTotalTarget) this.totalTarget.textContent = this.fmt(total, "$")

    const usd = this.sumGroup(this.usdInputTargets, this.usdSubtotalTargets, "US$")
    if (this.hasUsdTotalTarget) this.usdTotalTarget.textContent = this.fmt(usd, "US$")
  }

  sumGroup(inputs, subtotals, prefix) {
    let total = 0
    inputs.forEach((input) => {
      const denom = parseInt(input.dataset.denom, 10)
      const qty = Math.max(0, parseInt(input.value || "0", 10) || 0)
      const sub = qty * denom
      total += sub
      const subEl = subtotals.find((el) => parseInt(el.dataset.denom, 10) === denom)
      if (subEl) subEl.textContent = `${prefix}${sub.toLocaleString("es-MX")}`
    })
    return total
  }

  fmt(n, prefix) { return `${prefix}${n.toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` }
}
