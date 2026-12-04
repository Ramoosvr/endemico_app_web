import { Controller } from "@hotwired/stimulus"

// Cierre de caja: venta en efectivo = fondo (fijo) + sobre.
// Los pagos a proveedores no se restan aquí: salen de los sobres de la semana.
// Si no cuadra se puede guardar igual, explicando la diferencia en Notas.
export default class extends Controller {
  static targets = ["venta", "fondo", "sobre", "hint"]
  static values  = { fondo: Number }

  connect() { this.recalc() }

  recalc() {
    const venta = this.num(this.ventaTarget.value)
    const empty = this.ventaTarget.value === ""
    const fondo = empty ? this.fondoValue : Math.min(this.fondoValue, Math.max(venta, 0))
    const esperado = this.round(venta - fondo)

    this.fondoTarget.textContent = this.fmt(fondo)

    const hint = this.hintTarget
    hint.classList.remove("caja-reparto-hint--ok", "caja-reparto-hint--error")

    if (empty) {
      hint.textContent = `Escribe la venta total en efectivo. Se quedan ${this.fmt(this.fondoValue)} de fondo y el resto va en el sobre.`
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
      hint.textContent = `${que} en el sobre: deben ir ${this.fmt(esperado)}. Vuelve a contar, o explica la diferencia en Notas y guarda así.`
      hint.classList.add("caja-reparto-hint--error")
    }
    if (venta < this.fondoValue) {
      hint.textContent += ` No alcanza para el fondo de ${this.fmt(this.fondoValue)}.`
    }
  }

  num(v) { return parseFloat(v || "0") || 0 }
  round(n) { return Math.round(n * 100) / 100 }
  fmt(n) { return `$${n.toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` }
}
