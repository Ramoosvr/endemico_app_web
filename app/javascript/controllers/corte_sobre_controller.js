import { Controller } from "@hotwired/stimulus"

// Cierre de caja: venta en efectivo − pagos a proveedores con efectivo de caja
// = fondo (fijo) + sobre. pagos llega por turno ({ manana: 300, tarde: 0 }) y
// sigue al turno elegido. Los pagos con dinero semanal salen de los sobres.
// Si no cuadra se puede guardar igual, explicando la diferencia en Notas.
export default class extends Controller {
  static targets = ["venta", "pagos", "fondo", "sobre", "hint"]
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
    const disponible = this.round(venta - pagos)
    const fondo = empty ? this.fondoValue : Math.min(this.fondoValue, Math.max(disponible, 0))
    const esperado = this.round(disponible - fondo)

    this.pagosTarget.textContent = `−${this.fmt(pagos)}`
    this.fondoTarget.textContent = this.fmt(fondo)

    const hint = this.hintTarget
    hint.classList.remove("caja-reparto-hint--ok", "caja-reparto-hint--error")
    const menos = pagos > 0 ? ` − ${this.fmt(pagos)} a proveedores` : ""

    if (empty) {
      hint.textContent = `Escribe la venta total en efectivo. Se restan los pagos a proveedores con efectivo de caja, se quedan ${this.fmt(this.fondoValue)} de fondo y el resto va en el sobre.`
      return
    }
    if (this.sobreTarget.value === "") {
      hint.textContent = `${this.fmt(venta)}${menos} − ${this.fmt(fondo)} de fondo: en el sobre van ${this.fmt(esperado)}.`
      return
    }

    const sobre = this.num(this.sobreTarget.value)
    const diff = this.round(sobre - esperado)
    if (diff === 0) {
      hint.textContent = `Cuadra: ${this.fmt(venta)}${menos} = ${this.fmt(fondo)} de fondo + ${this.fmt(sobre)} en el sobre.`
      hint.classList.add("caja-reparto-hint--ok")
    } else {
      const que = diff > 0 ? `Sobran ${this.fmt(diff)}` : `Faltan ${this.fmt(-diff)}`
      hint.textContent = `${que} en el sobre: deben ir ${this.fmt(esperado)}. Vuelve a contar, o explica la diferencia en Notas y guarda así.`
      hint.classList.add("caja-reparto-hint--error")
    }
    if (disponible < this.fondoValue) {
      hint.textContent += ` No alcanza para el fondo de ${this.fmt(this.fondoValue)}.`
    }
  }

  num(v) { return parseFloat(v || "0") || 0 }
  round(n) { return Math.round(n * 100) / 100 }
  fmt(n) { return `$${n.toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` }
}
