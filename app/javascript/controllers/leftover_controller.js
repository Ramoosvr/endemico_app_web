import { Controller } from "@hotwired/stimulus"

// Preparación de aderezos: si sobró algo del lote anterior, el barista tiene
// que elegir si se queda o se va a merma. Con 0 la pregunta se esconde.
export default class extends Controller {
  static targets = ["grams", "choice", "radio"]

  connect() { this.toggle() }

  toggle() {
    const value = parseFloat((this.gramsTarget.value || "").replace(",", "."))
    const show = value > 0
    this.choiceTarget.hidden = !show
    this.radioTargets.forEach((r) => {
      r.required = show
      if (!show) r.checked = false
    })
  }
}
