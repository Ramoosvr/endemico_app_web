import { Controller } from "@hotwired/stimulus"

// Corte de un proveedor a consigna: al escribir cuántas piezas quedan dice
// cuántas se pagan y el total. El servidor vuelve a hacer la cuenta.
export default class extends Controller {
  static targets = ["line", "left", "sold", "note", "total", "amount", "submit"]
  static values = { extras: Number }

  connect() { this.refresh() }

  refresh() {
    let total = this.extrasValue
    let complete = true
    this.lineTargets.forEach((line, i) => {
      const raw = this.leftTargets[i].value
      const note = this.noteTargets[i]
      note.hidden = true
      if (raw === "") { complete = false; this.soldTargets[i].textContent = "—"; return }
      const left = Number(raw)
      const sold = Number(line.dataset.net) - left
      const prices = JSON.parse(line.dataset.prices)
      const amount = sold > 0 ? prices[sold - 1] || 0 : 0
      total += amount
      this.soldTargets[i].textContent = sold > 0 ? `${sold} = $${this.money(amount)}` : "0"
      const diff = left - Number(line.dataset.stock)
      if (diff) {
        note.hidden = false
        note.className = "tk-note tk-note--warn"
        note.textContent = diff < 0
          ? `El sistema dice que quedan ${line.dataset.stock.replace(/\.0$/, "")}. Las ${-diff} que faltan se cuentan como vendidas y se pagan.`
          : `El sistema dice que quedan ${line.dataset.stock.replace(/\.0$/, "")}. Revisa el conteo: hay ${diff} de más.`
      }
    })
    total = Math.round(total * 100) / 100
    this.totalTarget.textContent = complete ? `$${this.money(total)}` : "Falta contar"
    this.amountTarget.value = complete && total > 0 ? total.toFixed(2) : ""
    this.submitTarget.disabled = !(complete && total > 0)
  }

  money(n) { return Number(n).toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 }) }
}
