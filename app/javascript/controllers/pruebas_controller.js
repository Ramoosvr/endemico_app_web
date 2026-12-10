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
    if (typeof dialog.showModal === "function") dialog.showModal()
    else dialog.setAttribute("open", "")
  }

  close() {
    this.dialogTarget.close()
  }
}
