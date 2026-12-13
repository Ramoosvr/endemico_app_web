import { Controller } from "@hotwired/stimulus"

// "Llegó mercancía": section -> insumo -> brand pickers (lists only, no free
// text), then a confirmation dialog showing exactly what will be added.
export default class extends Controller {
  static targets = ["section", "item", "brand", "stock", "amount", "mode", "cost", "supplier", "paid", "paidOptions", "note", "review", "dialog", "summary", "leftover", "leftoverText"]
  static values = { catalog: Array, selected: String, payments: Array }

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
    this.costTarget.disabled = !item
    this.supplierTarget.disabled = !item
    // Proveedor: la tienda del insumo en Matriz, si el barista no escribió otro.
    if (item && (!this.supplierTarget.value || this.supplierTarget.dataset.auto === "1")) {
      this.supplierTarget.value = item.supplier || ""
      this.supplierTarget.dataset.auto = "1"
    }

    this.stockTarget.hidden = !item
    if (item) this.stockTarget.textContent = `Stock actual: ${this.num(item.stock)} ${item.unit}`
    this.refresh()
  }

  key(s) {
    return String(s || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase().replace(/\s+/g, " ").trim()
  }

  // "¿Ya se pagó?": pagos recientes sin completar de ese proveedor, o "Aún no".
  paidChoices() {
    const key = this.key(this.supplierTarget.value)
    const list = this.currentItem() && key ? this.paymentsValue.filter((p) => p.key === key) : []
    const sig = list.map((p) => p.id).join(",")
    if (sig === this.paidSig) return
    this.paidSig = sig
    this.paidOptionsTarget.innerHTML = ""
    const choices = list.map((p) => [String(p.id), `Sí: ${p.label}`]).concat(list.length ? [["no", "Aún no"]] : [])
    choices.forEach(([value, text]) => {
      const label = document.createElement("label")
      label.className = "prov-method-option"
      const radio = document.createElement("input")
      radio.type = "radio"
      radio.name = "payment_id"
      radio.value = value
      radio.required = true
      radio.addEventListener("change", () => this.refresh())
      label.append(radio, document.createTextNode(` ${text}`))
      this.paidOptionsTarget.appendChild(label)
    })
    this.paidTarget.hidden = !list.length
    this.paidTarget.disabled = !list.length
  }

  paidAnswer() {
    const r = this.paidOptionsTarget.querySelector("input:checked")
    if (!r) return null
    return r.parentElement.textContent.trim()
  }

  refresh(event) {
    if (event && event.target === this.supplierTarget) this.supplierTarget.dataset.auto = "0"
    this.paidChoices()
    const needsPaid = !this.paidTarget.hidden && !this.paidAnswer()
    const amount = parseFloat(this.amountTarget.value)
    const cost = parseFloat(this.costTarget.value)
    this.reviewTarget.disabled = !(this.currentItem() && this.brandTarget.value && amount > 0 &&
                                   cost > 0 && this.supplierTarget.value.trim() && !needsPaid)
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
    this.line(`Se pagó <strong>$${this.money(this.costTarget.value)}</strong> por todo · proveedor <strong>${this.esc(this.supplierTarget.value.trim())}</strong>.`)
    // Precio por paquete y por unidad, para que se note si el total está mal.
    const cost = parseFloat(this.costTarget.value)
    const perBig = { ml: [1000, "litro"], g: [1000, "kg"] }[item.unit]
    const per = [perBig ? `$${this.money(cost / total * perBig[0])} por ${perBig[1]}` : `$${this.money(cost / total)} por ${item.unit}`]
    if (byPackage) per.unshift(`$${this.money(cost / amount)} por paquete`)
    this.line(`Sale a ${per.join(" · ")}.`)
    // Precio real contra Matriz: se guarda y se avisa si es distinto.
    const matriz = item.unit_cost > 0 ? total * item.unit_cost : null
    if (matriz && Math.abs(cost - matriz) >= 1 && Math.abs(cost - matriz) / matriz > 0.02) {
      const diff = cost - matriz
      const pct = Math.abs(diff / matriz * 100).toFixed(1).replace(/\.0$/, "")
      this.line(`En Matriz cuesta $${this.money(matriz)}: ${diff > 0 ? "más caro" : "más barato"} por <strong>$${this.money(Math.abs(diff))}</strong> (${pct}%). Se va a registrar la diferencia.`, "entrada-warn")
    }
    const paid = this.paidTarget.hidden ? null : this.paidAnswer()
    if (paid) this.line(`¿Ya se pagó? <strong>${this.esc(paid.replace(/^Sí: /, "Sí, con el pago de "))}</strong>`)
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

  money(x) {
    return Number(x).toLocaleString("es-MX", { minimumFractionDigits: 2, maximumFractionDigits: 2 })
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
