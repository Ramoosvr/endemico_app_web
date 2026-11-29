import { Controller } from "@hotwired/stimulus"

// "Editar pago" dialog on Pendientes: shows the cash or dollar fields only
// for the method that needs them.
export default class extends Controller {
  static targets = ["cash", "usd", "usdInput", "submit"]

  connect() {
    this.toggle()
  }

  toggle() {
    const checked = this.element.querySelector("input[name='payment_method']:checked")
    const method = checked ? checked.value : null
    this.cashTarget.hidden = method !== "efectivo"
    this.usdTarget.hidden = method !== "dolares"
    this.usdInputTarget.required = method === "dolares"
    this.usdInputTarget.disabled = method !== "dolares"
    this.submitTarget.disabled = !method || checked.defaultChecked
  }
}
