import { Controller } from "@hotwired/stimulus"

export default class extends Controller {
  static targets = ["dialog", "productId", "reason", "title", "submit"]

  open(event) {
    const btn = event.currentTarget
    const name = btn.dataset.productName
    const reason = btn.dataset.reason
    this.productIdTarget.value = btn.dataset.productId
    this.reasonTarget.value = reason

    const label = reason === "prueba" ? "prueba" : "cortesía"
    this.titleTarget.textContent = `Registrar ${name} como ${label}`
    this.submitTarget.textContent = `Registrar ${label}`

    this.resetWho(this.dialogTarget, reason)

    const textarea = this.dialogTarget.querySelector("textarea[name='note']")
    if (textarea) textarea.value = ""

    if (typeof this.dialogTarget.showModal === "function") {
      this.dialogTarget.showModal()
      textarea?.focus()
    }
  }

  // Products with choices open the same pop-up as the POS (size, flavor,
  // milk…), set to prueba or cortesía by the button that was tapped.
  openCustomize(event) {
    const btn = event.currentTarget
    const dialog = document.getElementById(btn.dataset.dialogId)
    if (!dialog) return
    const reason = btn.dataset.reason
    const label = reason === "prueba" ? "prueba" : "cortesía"
    const field = dialog.querySelector("[data-courtesy-reason]")
    if (field) field.value = reason
    const title = dialog.querySelector("[data-courtesy-label]")
    if (title) title.textContent = `· ${label}`
    const submit = dialog.querySelector("[data-courtesy-submit]")
    if (submit) submit.textContent = `Registrar ${label}`
    this.resetWho(dialog, reason)
    if (typeof dialog.showModal === "function") dialog.showModal()
    else dialog.setAttribute("open", "")
  }

  // "¿Para quién?" solo sale en cortesías y arranca sin nadie elegido.
  resetWho(dialog, reason) {
    const section = dialog.querySelector("[data-courtesy-for]")
    if (!section) return
    section.hidden = reason === "prueba"
    section.querySelectorAll("input[name='courtesy_for']").forEach(input => { input.checked = false })
    const error = section.querySelector("[data-courtesy-for-error]")
    if (error) error.hidden = true
  }

  // Una cortesía no se registra sin elegir para quién es.
  checkWho(event) {
    const section = event.target.querySelector("[data-courtesy-for]")
    if (!section || section.hidden) return
    if (section.querySelector("input[name='courtesy_for']:checked")) return
    event.preventDefault()
    event.stopImmediatePropagation()
    const error = section.querySelector("[data-courtesy-for-error]")
    if (error) error.hidden = false
    section.scrollIntoView({ block: "center", behavior: "smooth" })
  }

  close() {
    this.dialogTarget.close()
  }
}
