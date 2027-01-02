import { Controller } from "@hotwired/stimulus"

// De qué sobres salió el dinero (Diego 23/12). Solo se ve cuando en el
// formulario se eligió "sobres". Al marcar un sobre pone lo que falta por
// cubrir; se pueden usar varios y la suma tiene que dar el total.
export default class extends Controller {
  static targets = ["row", "check", "amount", "hint"]
  static values = { methodName: String, amountName: String, methodValue: { type: String, default: "sobres" }, sign: { type: String, default: "$" } }

  connect() {
    this.form = this.element.closest("form")
    this.onForm = (event) => { if (!this.element.contains(event.target)) this.refresh() }
    this.form.addEventListener("input", this.onForm)
    this.form.addEventListener("change", this.onForm)
    // Los borradores y otros controladores llenan campos sin avisar.
    this.form.addEventListener("submit", this.onForm)
    this.refresh()
  }

  disconnect() {
    this.form.removeEventListener("input", this.onForm)
    this.form.removeEventListener("change", this.onForm)
    this.form.removeEventListener("submit", this.onForm)
  }

  get active() {
    const field = this.form.elements[this.methodNameValue]
    return !!field && !field.disabled && field.value === this.methodValueValue
  }

  get total() {
    const field = this.form.elements[this.amountNameValue]
    return this.round(parseFloat(String(field ? field.value : "").replace(",", ".")) || 0)
  }

  get picked() {
    return this.round(this.checkTargets.reduce((sum, c, i) => sum + (c.checked ? this.num(this.amountTargets[i]) : 0), 0))
  }

  // Lo usa Llegó mercancía para saber si ya está completo.
  get ready() { return !this.active || (this.total > 0 && this.picked === this.total) }

  toggle(event) {
    const i = this.checkTargets.indexOf(event.target)
    const input = this.amountTargets[i]
    input.value = ""
    if (event.target.checked) {
      const left = this.round(this.total - this.picked)
      input.value = Math.max(0, Math.min(left, Number(this.rowTargets[i].dataset.max))).toFixed(2)
    }
    this.auto = !this.manual
    this.refresh()
  }

  typed() { this.manual = true; this.auto = false; this.refresh() }

  // Si cambia el total y nadie tocó las cantidades, se vuelven a repartir.
  spread() {
    let left = this.total
    this.checkTargets.forEach((c, i) => {
      if (!c.checked) return
      const part = Math.max(0, Math.min(left, Number(this.rowTargets[i].dataset.max)))
      this.amountTargets[i].value = part.toFixed(2)
      left = this.round(left - part)
    })
  }

  refresh() {
    const on = this.active
    if (on && this.auto && this.lastTotal !== this.total) this.spread()
    this.lastTotal = this.total
    this.element.hidden = !on
    this.checkTargets.forEach((c, i) => {
      const input = this.amountTargets[i]
      c.disabled = !on
      input.disabled = !on || !c.checked
      input.closest("label").hidden = !c.checked
      this.rowTargets[i].classList.toggle("sobre-pick-row--on", c.checked)
    })
    const left = this.round(this.total - this.picked)
    const first = this.checkTargets.find((c) => !c.disabled)
    let text = "", bad = false
    if (!this.total) text = "Escribe primero cuánto se pagó."
    else if (!this.picked) text = `Marca el sobre de donde salieron ${this.fmt(this.total)}. Pueden ser varios.`
    else if (left > 0) { text = `Faltan ${this.fmt(left)}: marca otro sobre o revisa las cantidades.`; bad = true }
    else if (left < 0) { text = `Te pasaste por ${this.fmt(-left)}.`; bad = true }
    else text = `✓ Completo: ${this.fmt(this.picked)}`
    this.hintTarget.textContent = text
    this.hintTarget.classList.toggle("sobre-pick-hint--bad", bad)
    this.hintTarget.classList.toggle("sobre-pick-hint--ok", !!this.total && left === 0)
    // El navegador no deja enviar y enseña el motivo.
    if (first) first.setCustomValidity(this.ready ? "" : text)
    this.dispatch("changed")
  }

  num(input) { return parseFloat(input.value) || 0 }
  round(n) { return Math.round(n * 100) / 100 }
  fmt(n) { return `${this.signValue}${n.toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` }
}
