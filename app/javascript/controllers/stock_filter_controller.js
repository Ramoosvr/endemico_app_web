import { Controller } from "@hotwired/stimulus"

// Stock: buscador + filtros (sección, tienda, estado). Filtra en el navegador
// mientras escribes; las secciones sin resultados se esconden.
// Cada tarjeta trae data-search (nombre, código, marca, tienda en minúsculas
// y sin acentos), data-section, data-supplier y data-status.
export default class extends Controller {
  static targets = ["query", "section", "supplier", "status", "card", "group", "count", "empty"]

  connect() { this.filter() }

  filter() {
    const q = this.norm(this.queryTarget.value)
    const words = q.split(/\s+/).filter(Boolean)
    const section = this.sectionTarget.value
    const supplier = this.supplierTarget.value
    const status = this.statusTarget.value
    let shown = 0

    this.cardTargets.forEach((card) => {
      const d = card.dataset
      const ok =
        words.every((w) => d.search.includes(w)) &&
        (!section || d.section === section) &&
        (!supplier || d.supplier === supplier) &&
        this.statusMatches(d.status, status)
      card.hidden = !ok
      if (ok) shown++
    })

    this.groupTargets.forEach((group) => {
      const visible = group.querySelectorAll("[data-stock-filter-target='card']:not([hidden])").length
      group.hidden = visible === 0
      const n = group.querySelector("[data-group-count]")
      if (n) n.textContent = visible
    })

    this.countTarget.textContent = shown
    this.emptyTarget.hidden = shown > 0
  }

  clear() {
    this.queryTarget.value = ""
    this.sectionTarget.value = ""
    this.supplierTarget.value = ""
    this.statusTarget.value = ""
    this.filter()
    this.queryTarget.focus()
  }

  // statuses on a card: "low", "out", "negative", "no-min", "no-supplier" (space separated)
  statusMatches(cardStatus, wanted) {
    if (!wanted) return true
    const list = cardStatus.split(" ")
    if (wanted === "attention") return list.includes("low") || list.includes("out") || list.includes("negative")
    return list.includes(wanted)
  }

  norm(text) {
    return (text || "").toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").trim()
  }
}
