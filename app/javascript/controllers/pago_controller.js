import { Controller } from "@hotwired/stimulus"

// Pago a proveedores: al escribir el proveedor muestra lo que llegó de él y
// todavía no se paga (Llegó mercancía), ya marcado, y dice en vivo si el
// pago cuadra con lo que suman esas entradas.
export default class extends Controller {
  static targets = ["supplier", "box", "list", "empty", "amount", "cuadre"]
  static values = { unpaid: Array, selected: Array }

  connect() {
    this.render()
  }

  key(s) {
    return String(s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/\s+/g, " ").trim()
  }

  render() {
    const key = this.key(this.supplierTarget.value)
    const rows = key ? this.unpaidValue.filter((e) => e.key === key) : []
    const keep = new Set(this.checkedIds())
    const first = this.lastKey === undefined
    const sameSupplier = key === this.lastKey
    this.lastKey = key
    this.listTarget.innerHTML = ""
    rows.forEach((e) => {
      const label = document.createElement("label")
      label.className = "prov-entrada"
      const box = document.createElement("input")
      box.type = "checkbox"
      // Saldo anterior: id "t12" → ticket_ids[]; regresado: "r5" → return_ids[]
      box.name = e.ticket ? "ticket_ids[]" : (e.return ? "return_ids[]" : "entrada_ids[]")
      box.value = e.ticket || e.return ? String(e.id).slice(1) : e.id
      box.dataset.key = e.id
      // Ya marcadas: lo normal es pagar todo lo que llegó de ese proveedor.
      box.checked = first && this.selectedValue.length ? this.selectedValue.includes(e.id) : (sameSupplier ? keep.has(e.id) : true)
      box.addEventListener("change", () => this.total())
      const text = document.createElement("span")
      text.textContent = `${e.label} · ${e.date}`
      const cost = document.createElement("strong")
      cost.textContent = e.cost < 0 ? `−$${this.money(-e.cost)}` : `$${this.money(e.cost)}`
      label.append(box, text, cost)
      this.listTarget.appendChild(label)
    })
    this.boxTarget.hidden = !key
    this.emptyTarget.hidden = rows.length > 0
    this.total()
  }

  checkedIds() {
    return [...this.listTarget.querySelectorAll("input:checked")].map((b) => (/^[tr]/.test(b.dataset.key) ? b.dataset.key : Number(b.dataset.key)))
  }

  total() {
    const ids = new Set(this.checkedIds())
    const sum = this.unpaidValue.filter((e) => ids.has(e.id)).reduce((a, e) => a + e.cost, 0)
    const amount = parseFloat(this.amountTarget.value)
    if (!ids.size || !(amount > 0)) {
      this.cuadreTarget.hidden = !ids.size
      this.cuadreTarget.textContent = ids.size ? `Lo que llegó suma $${this.money(sum)}.` : ""
      this.cuadreTarget.className = "prov-cuadre"
      return
    }
    const diff = amount - sum
    let text, cls
    if (Math.abs(diff) <= 1) { text = `✅ Cuadra: lo que llegó suma $${this.money(sum)}.`; cls = "ok" }
    else if (diff > 0) { text = `➕ Pagas $${this.money(diff)} más de lo que llegó ($${this.money(sum)}).`; cls = "warn" }
    else { text = `⚠️ Falta pagar $${this.money(-diff)}: lo que llegó suma $${this.money(sum)}.`; cls = "warn" }
    this.cuadreTarget.hidden = false
    this.cuadreTarget.textContent = text
    this.cuadreTarget.className = `prov-cuadre prov-cuadre--${cls}`
  }

  money(x) {
    return Number(x).toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 })
  }
}
