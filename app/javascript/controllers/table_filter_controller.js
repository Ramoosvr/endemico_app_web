import { Controller } from "@hotwired/stimulus"

// Filtra renglones de una tabla: búsqueda de texto + tienda + estado.
// Cada renglón trae data-search, data-supplier y data-status.
export default class extends Controller {
  static targets = ["query", "supplier", "status", "row", "empty"]

  filter() {
    const words = this.norm(this.queryTarget.value).split(/\s+/).filter(Boolean)
    const supplier = this.hasSupplierTarget ? this.supplierTarget.value : ""
    const status = this.hasStatusTarget ? this.statusTarget.value : ""
    let shown = 0
    this.rowTargets.forEach((row) => {
      const d = row.dataset
      const search = this.norm(d.search)
      const ok = words.every((w) => search.includes(w)) &&
        (!supplier || d.supplier === supplier) &&
        (!status || d.status === status)
      row.hidden = !ok
      if (ok) shown++
    })
    if (this.hasEmptyTarget) this.emptyTarget.hidden = shown > 0
  }

  norm(text) {
    return (text || "").toLowerCase().normalize("NFD").replace(/[̀-ͯ]/g, "").trim()
  }
}
