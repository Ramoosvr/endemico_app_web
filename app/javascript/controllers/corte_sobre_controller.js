import { Controller } from "@hotwired/stimulus"

// Cierre de caja: venta total en efectivo = fondo (fijo) + sobre.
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
      hint.textContent = `En el sobre van ${this.fmt(esperado)}.`
      return
    }

    const sobre = this.num(this.sobreTarget.value)
    const diff = this.round(sobre - esperado)
    if (diff === 0) {
      hint.textContent = `Cuadra: ${this.fmt(fondo)} de fondo + ${this.fmt(sobre)} en el sobre = ${this.fmt(venta)}.`
      hint.classList.add("caja-reparto-hint--ok")
    } else {
      hint.textContent = diff > 0
        ? `Sobran ${this.fmt(diff)} en el sobre: deben ir ${this.fmt(esperado)}.`
        : `Faltan ${this.fmt(-diff)} en el sobre: deben ir ${this.fmt(esperado)}.`
      hint.classList.add("caja-reparto-hint--error")
    }
    if (venta < this.fondoValue) {
      hint.textContent += ` La venta no alcanza para el fondo de ${this.fmt(this.fondoValue)}.`
    }
  }

  num(v) { return parseFloat(v || "0") || 0 }
  round(n) { return Math.round(n * 100) / 100 }
  fmt(n) { return `$${n.toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 })}` }
}
