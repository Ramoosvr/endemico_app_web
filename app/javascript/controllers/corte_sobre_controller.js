import { Controller } from "@hotwired/stimulus"

// Cierre de caja: venta en efectivo (lo contado, que ya trae descontado lo
// pagado a proveedores) = fondo (fijo) + sobre. Los pagos a proveedores con
// efectivo de caja solo se muestran como dato: llegan por turno
// ({ manana: 300, tarde: 0 }) y siguen al turno elegido.
// Si no cuadra se puede guardar igual, pero hay que escribir por qué
// (campo obligatorio que aparece debajo).
export default class extends Controller {
  static targets = ["venta", "pagos", "fondo", "sobre", "hint", "reasonBox", "reason"]
  static values  = { fondo: Number, pagos: Object }

  connect() {
    this.form = this.element.closest("form")
    this.onShift = () => this.recalc()
    this.form?.addEventListener("change", this.onShift)
    this.recalc()
  }

  disconnect() { this.form?.removeEventListener("change", this.onShift) }

  currentPagos() {
    const checked = this.form?.querySelector('input[name="cash_count[shift]"]:checked')
    return this.num(checked ? this.pagosValue[checked.value] : 0)
  }

  recalc() {
    const venta = this.num(this.ventaTarget.value)
    const empty = this.ventaTarget.value === ""
    const pagos = this.currentPagos()
    const disponible = this.round(venta)
    const fondo = empty ? this.fondoValue : Math.min(this.fondoValue, Math.max(disponible, 0))
    const esperado = this.round(disponible - fondo)

    this.pagosTarget.textContent = this.fmt(pagos)
    this.fondoTarget.textContent = this.fmt(fondo)

    const hint = this.hintTarget
    hint.classList.remove("caja-reparto-hint--ok", "caja-reparto-hint--error")
    this.showReason(false)

    if (empty) {
      hint.textContent = `Escribe el efectivo total que hay en caja (ya sin lo pagado a proveedores). Se quedan ${this.fmt(this.fondoValue)} de fondo y el resto va en el sobre.`
      return
    }
    if (this.sobreTarget.value === "") {
      hint.textContent = `${this.fmt(venta)} − ${this.fmt(fondo)} de fondo: en el sobre van ${this.fmt(esperado)}.`
      return
    }

    const sobre = this.num(this.sobreTarget.value)
    const diff = this.round(sobre - esperado)
    if (diff === 0) {
      hint.textContent = `Cuadra: ${this.fmt(venta)} = ${this.fmt(fondo)} de fondo + ${this.fmt(sobre)} en el sobre.`
      hint.classList.add("caja-reparto-hint--ok")
    } else {
      const que = diff > 0 ? `Sobran ${this.fmt(diff)}` : `Faltan ${this.fmt(-diff)}`
      hint.textContent = `${que} en el sobre: deben ir ${this.fmt(esperado)}. Vuelve a contar, o escribe abajo por qué no cuadra y guarda así.`
      hint.classList.add("caja-reparto-hint--error")
      this.showReason(true)
    }
    if (disponible < this.fondoValue) {
      hint.textContent += ` No alcanza para el fondo de ${this.fmt(this.fondoValue)}.`
    }
  }

  showReason(on) {
    if (!this.hasReasonBoxTarget) return
    this.reasonBoxTarget.hidden = !on
    this.reasonTarget.required = on
  }

  num(v) { return parseFloat(v || "0") || 0 }
  round(n) { return Math.round(n * 100) / 100 }
  fmt(n) { return `$${n.toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` }
}
