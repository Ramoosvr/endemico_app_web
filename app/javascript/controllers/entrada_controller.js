import { Controller } from "@hotwired/stimulus"

// "Llegó mercancía": section -> insumo -> brand pickers (lists only, no free
// text), then a confirmation dialog showing exactly what will be added.
export default class extends Controller {
  static targets = ["section", "item", "brand", "stock", "amount", "mode", "note", "review", "dialog", "summary", "leftover", "leftoverText"]
  static values = { catalog: Array, selected: String }

  connect() {
    if (this.selectedValue && this.sectionFor(this.selectedValue)) {
      this.sectionTarget.value = this.selectedValue
      this.pickSection()
    }
  }

  sectionFor(name) {
    return this.catalogValue.find((s) => s.section === name)
  }

  currentItem() {
    const section = this.sectionFor(this.sectionTarget.value)
    if (!section) return null
    return section.items.find((i) => String(i.id) === this.itemTarget.value) || null
  }

  pickSection() {
    const section = this.sectionFor(this.sectionTarget.value)
    this.fill(this.itemTarget, section ? section.items.map((i) => [i.id, i.name]) : [],
              section ? "Elige el insumo…" : "Primero elige la sección")
    this.itemTarget.disabled = !section
    this.pickItem()
  }

  pickItem() {
    const item = this.currentItem()
    this.fill(this.brandTarget, item ? [[item.brand, item.brand]] : [], item ? null : "Primero elige el insumo")
    this.brandTarget.disabled = !item

    const modes = []
    if (item && item.package) modes.push(["paquetes", `paquetes de ${this.num(item.package)} ${item.unit}`])
    if (item) modes.push(["unidades", this.unitLabel(item.unit)])
    this.fill(this.modeTarget, modes, null)
    this.modeTarget.disabled = !item
    this.amountTarget.disabled = !item

    this.stockTarget.hidden = !item
    if (item) this.stockTarget.textContent = `Stock actual: ${this.num(item.stock)} ${item.unit}`
    this.refresh()
  }

  refresh() {
    const amount = parseFloat(this.amountTarget.value)
    this.reviewTarget.disabled = !(this.currentItem() && this.brandTarget.value && amount > 0)
  }

  review() {
    if (!this.element.reportValidity()) return
    const item = this.currentItem()
    const amount = parseFloat(this.amountTarget.value)
    if (!item || !(amount > 0)) return

    const byPackage = this.modeTarget.value === "paquetes" && item.package
    const total = byPackage ? amount * item.package : amount
    const how = byPackage ? `${this.num(amount)} paquete(s) de ${this.num(item.package)} ${item.unit} = ` : ""
    const big = byPackage ? amount > 50 : (item.package && amount > item.package * 50)

    this.summaryTarget.innerHTML = ""
    this.line(`Vas a sumar ${how}<strong>${this.num(total)} ${item.unit}</strong>`)
    this.line(`de <strong>${this.esc(item.name)}</strong> (${this.esc(item.brand)}).`)
    const leftoverNote = item.renew && item.stock > 0 ? ` (o ${this.num(total)} si lo anterior va a merma)` : ""
    this.line(`Stock pasa de ${this.num(item.stock)} a <strong>${this.num(item.stock + total)} ${item.unit}</strong>${leftoverNote}.`)
    if (big) this.line("⚠ Es una cantidad muy grande. Revisa que esté bien.", "entrada-warn")

    // Pan dulce: se renueva cada N días. Si queda del anterior, el barista
    // dice si va a merma o se sigue vendiendo (obligatorio).
    const ask = item.renew && item.stock > 0
    this.leftoverTarget.hidden = !ask
    this.leftoverTarget.disabled = !ask
    this.leftoverTarget.querySelectorAll("input").forEach((r) => { r.checked = false })
    if (ask) {
      this.leftoverTextTarget.textContent =
        `Quedaban ${this.num(item.stock)} ${item.unit} del pan anterior. ¿Qué pasa con ellos?`
    }
    this.dialogTarget.showModal()
  }

  close() {
    this.dialogTarget.close()
  }

  fill(select, options, placeholder) {
    select.innerHTML = ""
    if (placeholder) select.add(new Option(placeholder, ""))
    options.forEach(([value, label]) => select.add(new Option(label, value)))
    if (!placeholder && options.length) select.value = String(options[0][0])
  }

  line(html, cls) {
    const p = document.createElement("p")
    p.innerHTML = html
    if (cls) p.className = cls
    this.summaryTarget.appendChild(p)
  }

  unitLabel(unit) {
    return { g: "gramos (g)", kg: "kilos (kg)", ml: "mililitros (ml)", l: "litros (l)", pza: "piezas" }[unit] || unit
  }

  num(x) {
    return Number(x).toLocaleString("es-MX", { maximumFractionDigits: 3 })
  }

  esc(s) {
    const d = document.createElement("div")
    d.textContent = s
    return d.innerHTML
  }
}
