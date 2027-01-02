import { Controller } from "@hotwired/stimulus"

// Pagar a un proveedor con dólares: lo mismo que al cobrar (usd_controller),
// pero al revés. Dice cuántos dólares dar y cuánto regresa el proveedor en
// pesos. Si salieron de los sobres, el selector de sobres va abajo.
export default class extends Controller {
  static targets = ["box", "due", "dueMxn", "input", "quick", "change", "hint", "drawerNote"]
  static values = { methodName: String, amountName: String, rate: Number, drawer: Number }

  connect() {
    this.form = this.element.closest("form")
    this.onForm = () => this.refresh()
    for (const type of ["input", "change", "submit"]) this.form.addEventListener(type, this.onForm)
    this.refresh()
  }

  disconnect() {
    for (const type of ["input", "change", "submit"]) this.form.removeEventListener(type, this.onForm)
  }

  get method() {
    const field = this.form.elements[this.methodNameValue]
    return field && !field.disabled ? field.value : ""
  }

  get active() { return this.method === "dolares" || this.method === "dolares_sobres" }

  get total() {
    const field = this.form.elements[this.amountNameValue]
    return parseFloat(String(field ? field.value : "").replace(",", ".")) || 0
  }

  get usd() { return parseFloat(this.inputTarget.value) || 0 }

  // Lo que falta o está mal; vacío si ya se puede registrar.
  get problem() {
    const change = this.round(this.usd * this.rateValue) - this.total
    if (!(this.total > 0)) return "Escribe primero cuánto se pagó en pesos."
    if (!(this.usd > 0)) return "Escribe con cuántos dólares pagaste."
    if (this.round(change) < 0) return `Faltan ${this.mxn(-change)}: da más dólares.`
    if (this.method === "dolares" && this.hasDrawerValue && this.usd > this.drawerValue) {
      return `En la caja solo hay US$${this.fmt(this.drawerValue)}. Si salieron de un sobre, elige "Dólares de los sobres".`
    }
    return ""
  }

  // Lo usa Llegó mercancía para saber si ya está completo.
  get ready() {
    if (!this.active) return true
    return !this.problem && (!this.picker || this.picker.ready)
  }

  get picker() {
    const el = this.element.querySelector('[data-controller~="sobre-picker"]')
    return el && this.application.getControllerForElementAndIdentifier(el, "sobre-picker")
  }

  setAmount(event) {
    this.inputTarget.value = event.currentTarget.dataset.amount
    // Que se enteren también los sobres y el ticket.
    this.inputTarget.dispatchEvent(new Event("input", { bubbles: true }))
    this.dispatch("changed")
  }

  changed() { this.dispatch("changed") }

  refresh() {
    const on = this.active
    this.boxTarget.hidden = !on
    this.inputTarget.disabled = !on
    if (!on) { this.inputTarget.setCustomValidity(""); return }
    if (this.hasDrawerNoteTarget) this.drawerNoteTarget.hidden = this.method !== "dolares"

    const due = this.rateValue > 0 ? Math.ceil(this.round(this.total / this.rateValue * 100)) / 100 : 0
    this.dueTarget.textContent = `$${this.fmt(due)}`
    this.dueMxnTarget.textContent = `Total ${this.mxn(this.total)} · Tipo de cambio ${this.fmt(this.rateValue)}`
    this.renderQuick(due)

    const problem = this.problem
    const change = this.round(this.usd * this.rateValue - this.total)
    const short = this.usd > 0 && change < 0
    this.changeTarget.textContent = short ? `faltan ${this.mxn(-change)}` : this.mxn(this.usd > 0 ? change : 0)
    this.changeTarget.classList.toggle("usd-row-value--short", short)
    this.hintTarget.textContent = problem ||
      (change > 0 ? `El proveedor te regresa ${this.mxn(change)} en pesos: mételos a la caja.` : "Monto exacto, sin cambio.")
    this.hintTarget.classList.toggle("usd-hint--error", !!problem && this.usd > 0)
    this.inputTarget.setCustomValidity(problem)
  }

  // Billetes que alcanzan: el exacto hacia arriba y los múltiplos de 5, 10, 20…
  renderQuick(due) {
    if (due === this.lastDue) return
    this.lastDue = due
    const options = due > 0 ? [1, 5, 10, 20, 50, 100].map((b) => Math.ceil(due / b) * b) : []
    this.quickTarget.replaceChildren(...[...new Set(options)].sort((a, b) => a - b).slice(0, 5).map((v) => {
      const b = document.createElement("button")
      b.type = "button"
      b.className = "usd-quick-btn"
      b.dataset.amount = v
      b.dataset.action = "usd-pay#setAmount"
      b.textContent = `$${v}`
      return b
    }))
  }

  round(n) { return Math.round(n * 100) / 100 }
  fmt(n) { return Number(n).toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 }) }
  mxn(n) { return `$${this.fmt(n)} MXN` }
}
