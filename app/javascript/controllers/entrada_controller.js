import { Controller } from "@hotwired/stimulus"

// "Llegó mercancía" por ticket: "+ Nuevo ticket" → proveedor → un renglón por
// insumo (sección, insumo, marca, cantidad, en, cuánto se pagó; solo de las
// listas) con "+ Otro insumo" → pago (ahorita, ya estaba pagado, después) →
// foto del ticket (obligatoria, cámara del iPad). Antes de guardar, un
// diálogo muestra todo y pregunta por el pan dulce que quedaba.
export default class extends Controller {
  static targets = ["start", "ticket", "supplier", "linesBox", "lines", "total", "template",
                    "pay", "payOptions", "payNow", "payAmount", "payCuadre", "photoBox", "photo", "noteBox",
                    "review", "dialog", "summary", "extraNote", "extraCost", "invoiceBox",
                    "newDialog", "newForm", "newError"]
  static values = { catalog: Array, payments: Array, newUrl: String }

  connect() {
    this.seq = 0
  }

  // ── Ticket ──

  start() {
    this.startTarget.hidden = true
    this.ticketTarget.hidden = false
    this.supplierTarget.focus()
    this.refresh()
  }

  cancel() {
    this.linesTarget.innerHTML = ""
    this.supplierTarget.value = ""
    this.photoTarget.value = ""
    this.payAmountTarget.value = ""
    this.payAmountTarget.dataset.auto = "1"
    this.extraCostTarget.value = ""
    this.extraNoteTarget.value = ""
    this.invoiceBoxTarget.querySelectorAll("input").forEach((r) => { r.checked = false })
    this.paySig = null
    this.ticketTarget.hidden = true
    this.startTarget.hidden = false
  }

  addLine() {
    const node = this.templateTarget.content.firstElementChild.cloneNode(true)
    const i = this.seq++
    node.querySelectorAll("[data-f]").forEach((el) => { el.name = `items[${i}][${el.dataset.f}]` })
    node.dataset.index = i
    const section = node.querySelector('[data-f="section"]')
    this.fill(section, this.catalogValue.map((s) => [s.section, s.section]), "Sección…")
    this.linesTarget.appendChild(node)
    this.refresh()
  }

  removeLine(event) {
    event.target.closest("[data-line]").remove()
    this.refresh()
  }

  // ── Un renglón ──

  field(line, f) {
    return line.querySelector(`[data-f="${f}"]`)
  }

  itemOf(line) {
    const section = this.catalogValue.find((s) => s.section === this.field(line, "section").value)
    if (!section) return null
    return section.items.find((i) => String(i.id) === this.field(line, "ingredient_id").value) || null
  }

  pickSection(event) {
    const line = event.target.closest("[data-line]")
    const section = this.catalogValue.find((s) => s.section === event.target.value)
    const sel = this.field(line, "ingredient_id")
    this.fill(sel, section ? section.items.map((i) => [i.id, i.name]) : [], "Insumo…")
    if (section) sel.add(new Option("➕ No está en la lista…", "__nuevo__"))
    sel.disabled = !section
    this.pickItem({ target: sel })
  }

  pickItem(event) {
    const line = event.target.closest("[data-line]")
    if (event.target.value === "__nuevo__") {
      event.target.value = ""
      this.openNew(line)
    }
    const item = this.itemOf(line)
    const brand = this.field(line, "brand")
    this.fill(brand, item ? [[item.brand, item.brand]] : [], item ? null : "Marca")
    brand.disabled = !item
    const modes = []
    if (item && item.package) modes.push(["paquetes", `paq. de ${this.num(item.package)} ${item.unit}`])
    if (item) modes.push(["unidades", item.unit])
    const mode = this.field(line, "mode")
    this.fill(mode, modes, null)
    ;["amount", "cost"].forEach((f) => { this.field(line, f).disabled = !item })
    mode.disabled = !item
    this.refresh()
  }

  // ── "No está en la lista": alta de insumo con los datos de Matriz ──

  openNew(line) {
    this.newLine = line
    const n = (f) => this.newFormTarget.querySelector(`[data-n="${f}"]`)
    this.newFormTarget.querySelectorAll("[data-n]").forEach((el) => { if (el.tagName !== "SELECT") el.value = "" })
    n("section").value = this.field(line, "section").value
    n("supplier").value = this.supplierTarget.value.trim()
    this.newErrorTarget.hidden = true
    this.newDialogTarget.showModal()
  }

  closeNew() {
    this.newDialogTarget.close()
  }

  async saveNew() {
    const body = new FormData()
    this.newFormTarget.querySelectorAll("[data-n]").forEach((el) => body.append(el.dataset.n, el.value))
    const token = document.querySelector('meta[name="csrf-token"]')
    let data
    try {
      const res = await fetch(this.newUrlValue, { method: "POST", body, headers: { "X-CSRF-Token": token ? token.content : "", Accept: "application/json" } })
      data = await res.json()
      if (!res.ok) throw new Error(data.error || "No se pudo dar de alta.")
    } catch (e) {
      this.newErrorTarget.textContent = e.message
      this.newErrorTarget.hidden = false
      return
    }
    const catalog = this.catalogValue
    let section = catalog.find((s) => s.section === data.section)
    if (!section) {
      section = { section: data.section, items: [] }
      catalog.push(section)
    }
    section.items.push(data.item)
    this.catalogValue = catalog
    this.newDialogTarget.close()
    const line = this.newLine
    if (!line) return
    const sectionSel = this.field(line, "section")
    this.fill(sectionSel, this.catalogValue.map((s) => [s.section, s.section]), "Sección…")
    sectionSel.value = data.section
    this.pickSection({ target: sectionSel })
    this.field(line, "ingredient_id").value = String(data.item.id)
    this.pickItem({ target: this.field(line, "ingredient_id") })
    line.querySelector("[data-info]").textContent = `Insumo nuevo dado de alta (${data.item.code}). Escribe cuánto llegó.`
  }

  // El renglón como dato, o null si le falta algo.
  lineData(line) {
    const item = this.itemOf(line)
    const amount = parseFloat(this.field(line, "amount").value)
    const cost = parseFloat(this.field(line, "cost").value)
    if (!item || !this.field(line, "brand").value || !(amount > 0) || !(cost > 0)) return null
    const byPackage = this.field(line, "mode").value === "paquetes" && item.package
    return {
      index: line.dataset.index, id: item.id, name: item.name, unit: item.unit, amount, cost,
      pkg: byPackage ? item.package : null, total: byPackage ? amount * item.package : amount,
      renew: item.renew, stock: item.stock, unitCost: item.unit_cost
    }
  }

  lines() {
    return [...this.linesTarget.querySelectorAll("[data-line]")]
  }

  // ── Estado de todo el ticket ──

  refresh() {
    const supplier = this.supplierTarget.value.trim()
    this.linesBoxTarget.hidden = !supplier
    if (supplier && !this.lines().length) { this.addLine(); return }

    let total = 0
    let complete = 0
    const ids = new Set()
    let dup = false
    this.lines().forEach((line) => {
      const d = this.lineData(line)
      const info = line.querySelector("[data-info]")
      const item = this.itemOf(line)
      const diff = d && this.matrizDiff(d, true)
      info.innerHTML = d ? this.priceLine(d) + (diff ? ` · <b>${diff}</b>` : "")
                         : (item ? `Stock actual: ${this.num(item.stock)} ${item.unit}` : "")
      if (d) {
        total += d.cost
        complete++
        if (ids.has(d.id)) {
          dup = true
          info.innerHTML = "<b>Este insumo ya está en otro renglón: júntalos en uno.</b>"
        }
        ids.add(d.id)
      }
    })
    const extra = parseFloat(this.extraCostTarget.value) || 0
    total += extra
    this.totalTarget.textContent = complete ? `Total del ticket: $${this.money(total)}` : ""
    this.total = total

    const showRest = !!supplier && complete > 0
    this.invoiceBoxTarget.hidden = !showRest
    this.invoiceBoxTarget.disabled = !showRest
    this.payTarget.hidden = !showRest
    this.payTarget.disabled = !showRest
    this.photoBoxTarget.hidden = !showRest
    this.noteBoxTarget.hidden = !showRest
    this.renderPay()
    this.renderPayNow()

    const allComplete = complete > 0 && complete === this.lines().length
    const extraOk = extra <= 0 || this.extraNoteTarget.value.trim()
    this.reviewTarget.disabled = !(supplier && allComplete && !dup && extraOk && this.invoice() && this.payReady() && this.photoTarget.files.length)
  }

  invoice() {
    const r = this.invoiceBoxTarget.querySelector("input:checked")
    return r ? r.parentElement.textContent.trim() : null
  }

  key(s) {
    return String(s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/\s+/g, " ").trim()
  }

  // Ahorita, pagos anteriores de ese proveedor que no se completan, o después.
  renderPay() {
    const key = this.key(this.supplierTarget.value)
    const earlier = key ? this.paymentsValue.filter((p) => p.key === key).slice(0, 3) : []
    const choices = [["ahora", "Ya se pagó ahorita"]]
      .concat(earlier.map((p) => [String(p.id), `Ya estaba pagado: ${p.label}`]))
      .concat([["despues", "Se paga después"]])
    const sig = choices.map((c) => c[0]).join(",")
    if (sig === this.paySig) return
    const before = this.payChoice()
    this.paySig = sig
    this.payOptionsTarget.innerHTML = ""
    choices.forEach(([value, text]) => {
      const label = document.createElement("label")
      label.className = "prov-method-option"
      const radio = document.createElement("input")
      radio.type = "radio"
      radio.name = "pay"
      radio.value = value
      radio.checked = value === before
      radio.addEventListener("change", () => this.refresh())
      label.append(radio, document.createTextNode(` ${text}`))
      this.payOptionsTarget.appendChild(label)
    })
  }

  payChoice() {
    const r = this.payOptionsTarget.querySelector("input:checked")
    return r ? r.value : null
  }

  paidWithLabel() {
    const r = this.payNowTarget.querySelector('input[name="paid_with"]:checked')
    return r ? r.parentElement.textContent.trim() : null
  }

  payAmountTyped() {
    this.payAmountTarget.dataset.auto = "0"
    this.refresh()
  }

  renderPayNow() {
    const now = this.payChoice() === "ahora"
    this.payNowTarget.hidden = !now
    if (!now) return
    if (!this.payAmountTarget.value || this.payAmountTarget.dataset.auto !== "0") {
      this.payAmountTarget.value = this.total ? this.total.toFixed(2) : ""
      this.payAmountTarget.dataset.auto = "1"
    }
    const paid = parseFloat(this.payAmountTarget.value)
    const diff = paid - this.total
    this.payCuadreTarget.hidden = !(paid > 0 && this.total > 0)
    if (Math.abs(diff) <= 1) {
      this.payCuadreTarget.textContent = "✅ Cuadra con lo que llegó."
      this.payCuadreTarget.className = "prov-cuadre prov-cuadre--ok"
    } else {
      this.payCuadreTarget.textContent = diff > 0
        ? `➕ Pagas $${this.money(diff)} más de lo que llegó ($${this.money(this.total)}).`
        : `⚠️ Pagas $${this.money(-diff)} menos de lo que llegó ($${this.money(this.total)}).`
      this.payCuadreTarget.className = "prov-cuadre prov-cuadre--warn"
    }
  }

  payReady() {
    const c = this.payChoice()
    if (!c) return false
    if (c !== "ahora") return true
    return !!this.paidWithLabel() && parseFloat(this.payAmountTarget.value) > 0
  }

  // ── Confirmación ──

  review() {
    this.refresh()
    if (this.reviewTarget.disabled) return
    const items = this.lines().map((l) => this.lineData(l))

    this.summaryTarget.innerHTML = ""
    this.line(`Proveedor: <strong>${this.esc(this.supplierTarget.value.trim())}</strong>`)
    items.forEach((it) => {
      const how = it.pkg ? `${this.num(it.amount)} paq. de ${this.num(it.pkg)} ${it.unit} = ` : ""
      this.line(`• ${how}<strong>${this.num(it.total)} ${it.unit}</strong> de <strong>${this.esc(it.name)}</strong> por <strong>$${this.money(it.cost)}</strong><br><small>${this.priceLine(it)}</small>`)
      const diff = this.matrizDiff(it)
      if (diff) this.line(diff, "entrada-warn")
      if (it.pkg && it.amount > 50) this.line("⚠ Es una cantidad muy grande. Revisa que esté bien.", "entrada-warn")
      if (it.renew && it.stock > 0) this.leftoverQuestion(it)
    })
    const extra = parseFloat(this.extraCostTarget.value) || 0
    if (extra > 0) this.line(`• Otros cargos: ${this.esc(this.extraNoteTarget.value.trim())} <strong>$${this.money(extra)}</strong>`)
    this.line(`Total del ticket: <strong>$${this.money(this.total)}</strong> · ${this.esc(this.invoice().toLowerCase())}`)

    const c = this.payChoice()
    if (c === "ahora") {
      this.line(`Pago: <strong>$${this.money(this.payAmountTarget.value)}</strong> ahorita, con ${this.esc(this.paidWithLabel().toLowerCase())}.`)
    } else if (c === "despues") {
      this.line("Pago: <strong>se paga después</strong> (queda pendiente).")
    } else {
      const p = this.paymentsValue.find((x) => String(x.id) === c)
      this.line(`Pago: ya estaba pagado (<strong>${this.esc(p ? p.label : "")}</strong>).`)
    }
    this.line(`📷 Foto del ticket: ${this.esc(this.photoTarget.files[0].name)}`)
    this.dialogTarget.showModal()
  }

  // Pan dulce: si queda del anterior, el barista dice si va a merma (obligatorio).
  leftoverQuestion(it) {
    const box = document.createElement("fieldset")
    box.className = "entrada-leftover"
    const legend = document.createElement("legend")
    legend.textContent = `Quedaban ${this.num(it.stock)} ${it.unit} de ${it.name} del pan anterior. ¿Qué pasa con ellos?`
    box.appendChild(legend)
    ;[["merma", "Va a merma (ya no se vende)"], ["sigue", "Se sigue vendiendo"]].forEach(([v, t]) => {
      const label = document.createElement("label")
      const r = document.createElement("input")
      r.type = "radio"
      r.name = `items[${it.index}][leftover]`
      r.value = v
      r.required = true
      label.append(r, document.createTextNode(` ${t}`))
      box.appendChild(label)
    })
    this.summaryTarget.appendChild(box)
  }

  close() {
    this.dialogTarget.close()
  }

  // "Sale a $12.50 por paquete · $1.04 por pza" (ml y g: por litro y por kg)
  priceLine(it) {
    const perBig = { ml: [1000, "litro"], g: [1000, "kg"] }[it.unit]
    const per = [perBig ? `$${this.money(it.cost / it.total * perBig[0])} por ${perBig[1]}` : `$${this.money(it.cost / it.total)} por ${it.unit}`]
    if (it.pkg) per.unshift(`$${this.money(it.cost / it.amount)} por paquete`)
    return `Sale a ${per.join(" · ")}`
  }

  // Precio real contra Matriz: se guarda y se avisa si es distinto.
  matrizDiff(it, short = false) {
    const matriz = it.unitCost > 0 ? it.total * it.unitCost : null
    if (!matriz) return null
    const diff = it.cost - matriz
    if (Math.abs(diff) < 1 || Math.abs(diff) / matriz <= 0.02) return null
    const pct = Math.abs(diff / matriz * 100).toFixed(1).replace(/\.0$/, "")
    if (short) return `${diff > 0 ? "+" : "−"}${pct}% vs Matriz`
    return `En Matriz ${this.esc(it.name)} cuesta $${this.money(matriz)}: ${diff > 0 ? "más caro" : "más barato"} por <strong>$${this.money(Math.abs(diff))}</strong> (${pct}%). Se va a registrar la diferencia.`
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
