import { Controller } from "@hotwired/stimulus"

// Borrador del corte de caja (Diego 15/12): si a media captura llega un cliente
// y la barista se sale a vender, al regresar sigue todo lo que ya había escrito.
// Se guarda en este iPad (localStorage) y se borra al tocar "Guardar" o
// "Empezar de nuevo". Si el guardado falla, la pantalla regresa con los datos
// y se vuelve a guardar como borrador.
export default class extends Controller {
  static targets = ["notice"]
  static values = { key: String, maxAgeHours: { type: Number, default: 14 } }

  connect() {
    this.onInput = () => this.scheduleSave()
    // "Pedir autorización" manda el conteo pero no guarda el corte: el borrador sigue.
    this.onSubmit = (event) => {
      if (event.submitter?.hasAttribute("data-keep-draft")) { this.save(); return }
      this.submitting = true
      this.clear()
    }
    this.element.addEventListener("input", this.onInput)
    this.element.addEventListener("change", this.onInput)
    this.element.addEventListener("submit", this.onSubmit)

    // Después de que conecten los demás controladores (sumas, stock, sobre),
    // para que recalculen con lo recuperado.
    setTimeout(() => this.restore(), 0)
  }

  disconnect() {
    this.element.removeEventListener("input", this.onInput)
    this.element.removeEventListener("change", this.onInput)
    this.element.removeEventListener("submit", this.onSubmit)
    clearTimeout(this.timer)
    if (!this.submitting) this.save()
  }

  // La llave es tipo + turno (p. ej. "cierre:tarde"): cada corte tiene su borrador.
  get storageKey() { return `corte-borrador-v1:${this.keyValue}` }

  fields() {
    return Array.from(this.element.elements).filter((el) =>
      el.name && !el.disabled &&
      !["hidden", "submit", "button", "file", "password", "radio", "checkbox"].includes(el.type))
  }

  isBlank(value) { return value === "" || value === "0" }

  scheduleSave() {
    if (this.restoring) return
    clearTimeout(this.timer)
    this.timer = setTimeout(() => this.save(), 300)
  }

  save() {
    const values = {}
    let anything = false
    this.fields().forEach((el) => {
      values[el.name] = el.value
      if (!this.isBlank(el.value.trim())) anything = true
    })
    try {
      if (anything) localStorage.setItem(this.storageKey, JSON.stringify({ at: Date.now(), values }))
      else localStorage.removeItem(this.storageKey)
    } catch (e) { /* sin espacio o modo privado: no pasa nada */ }
  }

  clear() {
    clearTimeout(this.timer)
    try { localStorage.removeItem(this.storageKey) } catch (e) { /* nada */ }
  }

  restore() {
    let draft = null
    try { draft = JSON.parse(localStorage.getItem(this.storageKey) || "null") } catch (e) { draft = null }
    if (!draft || !draft.values || Date.now() - draft.at > this.maxAgeHoursValue * 3600 * 1000) {
      this.clear()
      this.save() // p. ej. regresó con error del servidor: lo que se ve queda como borrador
      return
    }

    this.restoring = true
    let restored = false
    this.fields().forEach((el) => {
      if (!(el.name in draft.values)) return
      const saved = draft.values[el.name]
      // Un 0 escrito en el conteo de stock también cuenta como capturado.
      if (this.isBlank(el.value.trim()) && saved.trim() !== "" && saved !== el.value) {
        el.value = saved
        el.dispatchEvent(new Event("input", { bubbles: true }))
        restored = true
      }
    })
    this.restoring = false
    if (restored && this.hasNoticeTarget) this.noticeTarget.hidden = false
  }

  // "Empezar de nuevo": borra el borrador y recarga la pantalla en blanco.
  discard(event) {
    event.preventDefault()
    this.submitting = true
    this.clear()
    window.location.reload()
  }
}
