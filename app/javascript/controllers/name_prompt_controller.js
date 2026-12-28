import { Controller } from "@hotwired/stimulus"

// Pide "¿A nombre de quién?" hasta el momento de cobrar (pantalla Pedido): al
// tocar un método de pago sale el pop-up y, al continuar, sigue con ese método.
// Nombre y para aquí / para llevar viajan dentro del formulario del cobro.
export default class extends Controller {
  static targets = ["dialog", "name", "tab", "title", "payForm", "who", "whoText"]
  static values  = { needed: Boolean, tab: Boolean }

  // En captura, para ganarle al onclick del botón de pago.
  connect() {
    this.intercept = this.intercept.bind(this)
    this.element.addEventListener("click", this.intercept, true)
  }

  disconnect() {
    this.element.removeEventListener("click", this.intercept, true)
  }

  intercept(event) {
    if (!this.neededValue) return
    const button = event.target.closest("[data-name-prompt-pay]")
    if (!button) return

    event.preventDefault()
    event.stopPropagation()
    this.pending = button
    this.show("Antes de cobrar")
  }

  // Cuenta abierta: siempre lleva nombre, así se encuentra en Pendientes.
  openTab() {
    this.pending = null
    this.show("Abrir cuenta", { openTab: true })
  }

  change() {
    this.pending = null
    this.show(this.tabValue ? "Cuenta abierta" : "Cambiar nombre")
  }

  submit(event) {
    // Abrir cuenta, o corregir el nombre en Main: se guarda en el servidor.
    if (this.tabTarget.value === "1" || !this.hasPayFormTarget) return

    event.preventDefault()
    const mode = this.dialogTarget.querySelector("input[name=service_mode]:checked")
    const name = this.nameTarget.value.trim()
    this.payFormTargets.forEach((form) => {
      this.setField(form, "customer_name", name)
      this.setField(form, "service_mode", mode?.value || "")
    })
    this.whoTextTarget.textContent = [name, mode?.dataset.label].filter(Boolean).join(" · ")
    this.whoTarget.hidden = false
    this.neededValue = false
    this.dialogTarget.close()

    const button = this.pending
    this.pending = null
    button?.click()
  }

  cancel() {
    this.pending = null
    this.dialogTarget.close()
  }

  show(title, { openTab = false } = {}) {
    this.titleTarget.textContent = title
    this.tabTarget.value = openTab ? "1" : "0"
    this.nameTarget.required = openTab || this.tabValue
    this.dialogTarget.showModal()
    this.nameTarget.focus()
  }

  setField(form, name, value) {
    let input = form.querySelector(`input[type=hidden][name="${name}"]`)
    if (!input) {
      input = document.createElement("input")
      input.type = "hidden"
      input.name = name
      form.append(input)
    }
    input.value = value
  }
}
