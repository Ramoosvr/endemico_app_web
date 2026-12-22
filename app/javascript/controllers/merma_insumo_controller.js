import { Controller } from "@hotwired/stimulus"

// Merma › Otro insumo: filtra la lista mientras escribes (sin acentos).
export default class extends Controller {
  static targets = ["query", "item", "empty", "unit", "detail"]

  connect() {
    this.itemTargets.forEach((item) => { item.dataset.search = this.norm(item.dataset.search) })
  }

  filter() {
    const words = this.norm(this.queryTarget.value).split(/\s+/).filter(Boolean)
    let shown = 0
    this.itemTargets.forEach((item) => {
      // El que ya está elegido no se esconde: se ve qué se va a registrar.
      const ok = item.querySelector("input").checked || words.every((w) => item.dataset.search.includes(w))
      item.hidden = !ok
      if (ok) shown++
    })
    this.emptyTarget.hidden = shown > 0
  }

  // Al elegir: la unidad del insumo, y "¿Qué pasó?" solo si el motivo es Otro.
  picked() {
    const item = this.itemTargets.find((i) => i.querySelector("input").checked)
    this.unitTarget.textContent = item ? ` (${item.dataset.unit})` : ""
    const other = this.element.querySelector("input[name=motive]:checked")?.value === "Otro"
    this.detailTarget.hidden = !other
    this.detailTarget.querySelector("input").required = other
  }

  // Enter en el buscador no manda el formulario.
  hold(event) { event.preventDefault() }

  norm(text) { return (text || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase() }
}
