import { Controller } from "@hotwired/stimulus"

// Pruebas › Nueva bebida: buscar en el stock, picar lo que lleva, poner la
// cantidad y ver cuánto se descuenta de cada cosa antes de guardar.
export default class extends Controller {
  static targets = ["query", "list", "rows", "empty", "template", "total", "error"]
  static values = { catalog: Array, rows: Array }

  static UNIT_LABELS = { shot: "shots", pump: "pumps", pza: "pzas" }
  static OUTSIDE_UNITS = ["ml", "oz", "g", "pza"]

  connect() {
    this.next = 0
    this.byId = new Map(this.catalogValue.map((i) => [String(i.id), i]))
    // Turbo puede devolver la página desde su caché: se arma de cero.
    this.rowsTarget.replaceChildren()
    this.renderList()
    this.rowsValue.forEach((r) => {
      const item = this.byId.get(String(r.ingredient_id))
      if (item || !r.ingredient_id) this.addRow(item, r)
    })
    this.refresh()
  }

  // ── Lista del stock ──
  renderList() {
    this.listTarget.replaceChildren()
    this.groups = []
    const bySection = Map.groupBy ? Map.groupBy(this.catalogValue, (i) => i.section) : this.groupBy(this.catalogValue)
    bySection.forEach((items, section) => {
      const box = document.createElement("div")
      const title = document.createElement("h3")
      title.textContent = section
      box.append(title)
      const buttons = items.map((item) => {
        const b = document.createElement("button")
        b.type = "button"
        b.dataset.id = item.id
        const name = document.createElement("span")
        name.textContent = item.name
        const left = document.createElement("small")
        left.textContent = `hay ${this.num(item.stock)} ${item.unit}`
        b.append(name, left)
        b.addEventListener("click", () => this.pick(item))
        box.append(b)
        return { b, search: this.norm(`${item.search} ${section}`) }
      })
      this.listTarget.append(box)
      this.groups.push({ box, buttons })
    })
    this.none = document.createElement("p")
    this.none.className = "mm-empty"
    this.none.textContent = "No está en el stock. Agrégalo aquí abajo."
    this.none.hidden = true
    this.listTarget.append(this.none)
  }

  // iPads viejos no traen Map.groupBy.
  groupBy(items) {
    const map = new Map()
    items.forEach((i) => map.has(i.section) ? map.get(i.section).push(i) : map.set(i.section, [i]))
    return map
  }

  filter() {
    const words = this.norm(this.queryTarget.value).split(/\s+/).filter(Boolean)
    let shown = 0
    this.groups.forEach(({ box, buttons }) => {
      let here = 0
      buttons.forEach(({ b, search }) => {
        b.hidden = !words.every((w) => search.includes(w))
        if (!b.hidden) here++
      })
      box.hidden = here === 0
      shown += here
    })
    this.none.hidden = shown > 0
    this.listTarget.scrollTop = 0
  }

  // Enter en el buscador no manda el formulario.
  hold(event) { event.preventDefault() }

  // ── Renglones ──
  pick(item) {
    const already = this.rows().find((r) => r.dataset.id === String(item.id))
    const row = already || this.addRow(item)
    this.refresh()
    this.part(row, "amount").focus()
    row.scrollIntoView({ block: "nearest" })
  }

  addOutside() {
    const typed = this.none.hidden ? "" : this.queryTarget.value.trim()
    const row = this.addRow(null, { name: typed })
    this.refresh()
    this.part(row, typed ? "amount" : "outsideName").focus()
    row.scrollIntoView({ block: "nearest" })
  }

  addRow(item, saved = {}) {
    const row = this.templateTarget.content.firstElementChild.cloneNode(true)
    const n = this.next++
    const field = (name) => `lines[${n}][${name}]`
    const amount = this.part(row, "amount")
    amount.name = field("amount")
    amount.value = saved.amount || ""

    if (item) {
      row.dataset.id = item.id
      this.part(row, "name").textContent = item.name
      this.part(row, "outsideName").remove()
      this.part(row, "cost").remove()
      const hidden = document.createElement("input")
      hidden.type = "hidden"
      hidden.name = field("ingredient_id")
      hidden.value = item.id
      row.append(hidden)
    } else {
      this.part(row, "name").remove()
      this.part(row, "outsideName").name = field("name")
      this.part(row, "outsideName").value = saved.name || ""
      this.part(row, "cost").name = field("cost")
      this.part(row, "cost").value = saved.cost || ""
    }

    const units = item ? Object.keys(item.units) : this.constructor.OUTSIDE_UNITS
    const chosen = units.includes(saved.unit) ? saved.unit : units[0]
    units.forEach((unit) => {
      const label = document.createElement("label")
      label.className = "cmz-seg-item"
      const input = document.createElement("input")
      input.type = "radio"
      input.name = field("unit")
      input.value = unit
      input.checked = unit === chosen
      input.addEventListener("change", () => this.refresh())
      const text = document.createElement("span")
      text.textContent = this.constructor.UNIT_LABELS[unit] || unit
      label.append(input, text)
      this.part(row, "units").append(label)
    })
    this.rowsTarget.append(row)
    return row
  }

  remove(event) {
    event.currentTarget.closest(".dt-row").remove()
    this.refresh()
  }

  // Cuánto se descuenta de cada cosa, cuánto queda y cuánto cuesta todo.
  refresh() {
    let total = 0
    this.rows().forEach((row) => {
      const item = this.byId.get(row.dataset.id)
      const typed = this.value(this.part(row, "amount"))
      const effect = this.part(row, "effect")
      effect.classList.remove("is-short")
      if (!item) {
        const cost = this.value(this.part(row, "cost"))
        total += cost
        effect.textContent = "No está en el stock: queda anotado, no descuenta." + (cost > 0 ? ` Costó ${this.money(cost)}.` : "")
        return
      }
      const used = typed * item.units[row.querySelector("input[type=radio]:checked").value]
      if (!(used > 0)) {
        effect.textContent = `Hay ${this.num(item.stock)} ${item.unit}`
        return
      }
      const cost = used * item.cost
      const left = item.stock - used
      total += cost
      effect.classList.toggle("is-short", left < 0)
      effect.textContent = `Se descuentan ${this.num(used)} ${item.unit} · ` +
        (left < 0 ? `el stock dice que solo hay ${this.num(item.stock)} ${item.unit}` : `quedan ${this.num(left)} ${item.unit}`) +
        ` · ${this.money(cost)}`
    })
    this.totalTarget.textContent = this.money(total)
    this.emptyTarget.hidden = this.rows().length > 0
    this.errorTarget.hidden = true
  }

  validate(event) {
    const rows = this.rows()
    let message = rows.length ? null : "Agrega al menos una cosa que lleve la bebida."
    let focus = rows.length ? null : this.queryTarget
    for (const row of rows) {
      const nameField = this.part(row, "outsideName")
      if (nameField && !nameField.value.trim()) {
        message = "Escribe qué es lo que no está en el stock."
        focus = nameField
      } else if (!(this.value(this.part(row, "amount")) > 0)) {
        message = `Escribe cuánto lleva de ${nameField ? nameField.value.trim() : this.part(row, "name").textContent}.`
        focus = this.part(row, "amount")
      }
      if (message) break
    }
    if (!message) return
    event.preventDefault()
    event.stopImmediatePropagation()
    this.errorTarget.textContent = message
    this.errorTarget.hidden = false
    focus.focus()
  }

  rows() { return [...this.rowsTarget.children] }
  part(row, name) { return row.querySelector(`[data-part=${name}]`) }
  value(input) { return parseFloat((input.value || "").replace(",", ".")) || 0 }
  num(n) { return n.toLocaleString("es-MX", { maximumFractionDigits: 1 }) }
  money(n) { return n.toLocaleString("es-MX", { style: "currency", currency: "MXN" }) }
  norm(text) { return (text || "").normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase() }
}
