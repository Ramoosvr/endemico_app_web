import { Controller } from "@hotwired/stimulus"

// "Llegó mercancía" por ticket: "+ Nuevo ticket" → proveedor → un renglón por
// insumo (sección, insumo, marca, cantidad, en, cuánto se pagó; solo de las
// listas) con "+ Otro insumo" → pago (ahorita, ya estaba pagado, después) →
// foto del ticket (obligatoria, cámara del iPad). Antes de guardar, un
// diálogo muestra todo y pregunta por el pan dulce que quedaba.
export default class extends Controller {
  static targets = ["start", "ticket", "supplier", "supplierPick", "supplierOtherBox", "supplierOther",
                    "linesBox", "lines", "rest", "total", "missing", "template",
                    "payValue", "payOptions", "payTerms", "payConsignaPill", "payConsignaText", "payEarlierPill", "payEarlierBox", "payEarlier",
                    "payNow", "paidWith", "payAmount", "payCuadre", "sobres", "photoBox", "photo", "photoPreview", "photoText", "note",
                    "review", "dialog", "summary", "extraBox", "extraNote", "extraCost",
                    "newDialog", "newForm", "newError", "newAlternate", "saved"]
  static values = { catalog: Array, payments: Array, terms: Object, newUrl: String }

  connect() {
    this.seq = 0
    // Diego (14/12): "Sí, registrar" no hacía nada. El navegador frenaba el
    // envío por un campo fuera de rango (caducidad de más de 3 años) que está
    // detrás del diálogo y no lo podía enseñar. Ahora se cierra el diálogo y
    // se marca en rojo el campo con lo que dice el navegador.
    this.onInvalid = (event) => this.invalidField(event)
    this.element.addEventListener("invalid", this.onInvalid, true)
    // Al enviar, el selector de sobres también repinta el ticket (refresh), y
    // eso volvía a guardar el borrador como "a medias": el ticket ya guardado
    // reaparecía lleno (28/12, Fresko se registró dos veces).
    this.onSubmit = () => { this.submitting = true; this.saveDraft() }
    this.onSubmitEnd = () => { this.submitting = false }
    this.element.addEventListener("submit", this.onSubmit)
    this.element.addEventListener("turbo:submit-end", this.onSubmitEnd)
    this.restoreDraft()
  }

  disconnect() {
    this.element.removeEventListener("invalid", this.onInvalid, true)
    this.element.removeEventListener("submit", this.onSubmit)
    this.element.removeEventListener("turbo:submit-end", this.onSubmitEnd)
  }

  // ── Borrador (Diego 14/12): lo que ya se llenó no se pierde si la página se
  // recarga o el registro no pasa. Se guarda en este iPad y se borra solo
  // cuando el ticket se registró bien o se toca "Cancelar". La foto no se
  // puede guardar: hay que tomarla otra vez. ──

  static DRAFT_KEY = "entrada-ticket-borrador-v1"

  draftData() {
    const val = (el) => (el ? el.value : "")
    return {
      at: Date.now(),
      supplierPick: this.supplierPickTarget.value, supplierOther: this.supplierOtherTarget.value,
      lines: this.lines().map((l) => Object.fromEntries(
        ["section", "ingredient_id", "brand", "amount", "expires_on", "cost"].map((f) => [f, val(this.field(l, f))])
      )),
      extra_kind: this.checked("extra_kind"), extraNote: this.extraNoteTarget.value, extraCost: this.extraCostTarget.value,
      pay_kind: this.checked("pay_kind"), payEarlier: this.payEarlierTarget.value,
      paidWith: this.paidWithTarget.value, payAmount: this.payAmountTarget.value, payAuto: this.payAmountTarget.dataset.auto, usdPaid: val(this.usdInput()),
      note: this.noteTarget.value
    }
  }

  saveDraft() {
    if (this.restoring || this.ticketTarget.hidden) return
    try {
      const d = this.draftData()
      if (!d.supplierPick && !d.lines.some((l) => l.ingredient_id)) return
      d.submitting = !!this.submitting
      localStorage.setItem(this.constructor.DRAFT_KEY, JSON.stringify(d))
    } catch (e) { /* sin espacio o modo privado: no pasa nada */ }
  }

  clearDraft() {
    try { localStorage.removeItem(this.constructor.DRAFT_KEY) } catch (e) { /* nada */ }
  }

  closeSaved() {
    this.savedTarget.close()
  }

  restoreDraft() {
    // El servidor dice que el ticket se guardó: pantalla limpia y ventana de
    // "Ticket guardado", sin importar cómo quedó el borrador.
    if (this.hasSavedTarget) {
      this.clearDraft()
      if (!this.savedTarget.open) this.savedTarget.showModal()
      return
    }
    let d = null
    try { d = JSON.parse(localStorage.getItem(this.constructor.DRAFT_KEY) || "null") } catch (e) { d = null }
    if (!d) return
    if (Date.now() - d.at > 3 * 24 * 3600 * 1000) { this.clearDraft(); return }

    this.restoring = true
    this.start()
    const setVal = (el, v) => { if (el && v != null) el.value = v }
    if ([...this.supplierPickTarget.options].some((o) => o.value === d.supplierPick)) this.supplierPickTarget.value = d.supplierPick
    this.supplierOtherTarget.value = d.supplierOther || ""
    this.pickSupplier()
    this.linesTarget.innerHTML = ""
    ;(d.lines || []).forEach((saved) => {
      this.addLine()
      const line = this.lines()[this.lines().length - 1]
      const sec = this.field(line, "section")
      if (![...sec.options].some((o) => o.value === saved.section)) return
      sec.value = saved.section
      this.pickSection({ target: sec })
      const ing = this.field(line, "ingredient_id")
      if (![...ing.options].some((o) => o.value === saved.ingredient_id)) return
      ing.value = saved.ingredient_id
      this.pickItem({ target: ing })
      const brand = this.field(line, "brand")
      if ([...brand.options].some((o) => o.value === saved.brand)) brand.value = saved.brand
      ;["amount", "expires_on", "cost"].forEach((f) => setVal(this.field(line, f), saved[f]))
    })
    if (!this.lines().length) this.addLine()
    const radio = (name, v) => { const r = v && this.element.querySelector(`input[name="${name}"][value="${v}"]`); if (r) r.checked = true }
    radio("extra_kind", d.extra_kind)
    radio("pay_kind", d.pay_kind)
    this.extraNoteTarget.value = d.extraNote || ""
    this.extraCostTarget.value = d.extraCost || ""
    this.refresh()
    if ([...this.payEarlierTarget.options].some((o) => o.value === d.payEarlier)) this.payEarlierTarget.value = d.payEarlier
    this.paidWithTarget.value = d.paidWith || ""
    this.payAmountTarget.value = d.payAmount || ""
    this.payAmountTarget.dataset.auto = d.payAuto || "1"
    if (this.usdInput()) this.usdInput().value = d.usdPaid || ""
    this.noteTarget.value = d.note || ""
    this.restoring = false
    this.refresh()
    this.draftNotice = d.submitting
      ? "Se recuperó el ticket que no se pudo registrar. Revisa el aviso de arriba, toma la foto otra vez y vuelve a registrar."
      : "Se recuperó el ticket que estaba a medias. Toma la foto otra vez."
    this.missingTarget.textContent = this.draftNotice
    this.missingTarget.classList.add("tk-missing--on")
  }

  invalidField(event) {
    const el = event.target
    if (this.dialogTarget.contains(el)) return // las preguntas del diálogo las enseña el navegador
    event.preventDefault()
    if (this.reported) return
    this.reported = true
    setTimeout(() => { this.reported = false }, 0)
    if (this.dialogTarget.open) this.dialogTarget.close()
    this.showMissing = true
    this.refresh()
    this.bad(el, true)
    const box = el.closest(".tk-field, .tk-pills, .tk-photo") || el
    const name = box.querySelector(":scope > span")
    const line = el.closest("[data-line]")
    const where = [line && line.querySelector("[data-num]")?.textContent, name && name.textContent.trim()].filter(Boolean).join(" · ")
    this.missingTarget.textContent = `Revisa ${where || "este campo"}: ${el.validationMessage}`
    this.missingTarget.classList.add("tk-missing--on")
    box.scrollIntoView({ behavior: "smooth", block: "center" })
  }

  // ── Ticket ──

  start() {
    this.startTarget.hidden = true
    this.ticketTarget.hidden = false
    this.supplierPickTarget.focus()
    this.refresh()
  }

  cancel() {
    this.linesTarget.innerHTML = ""
    this.element.querySelectorAll('input[type="radio"]').forEach((r) => { r.checked = false })
    ;[this.supplierPickTarget, this.supplierOtherTarget, this.photoTarget, this.payAmountTarget, this.paidWithTarget,
      this.extraCostTarget, this.extraNoteTarget, this.noteTarget].forEach((el) => { el.value = "" })
    this.payAmountTarget.dataset.auto = "1"
    this.termKey = undefined
    this.clearPhoto()
    this.clearDraft()
    this.showMissing = false
    this.element.querySelectorAll(".tk-bad").forEach((el) => el.classList.remove("tk-bad"))
    this.ticketTarget.hidden = true
    this.startTarget.hidden = false
    this.startTarget.scrollIntoView({ block: "center" })
  }

  // Proveedor: de la lista, o "Otro proveedor…" con su nombre escrito.
  pickSupplier() {
    const other = this.supplierPickTarget.value === "__otro__"
    this.supplierOtherBoxTarget.hidden = !other
    if (other) this.supplierOtherTarget.focus()
    this.refresh()
  }

  supplierName() {
    const v = this.supplierPickTarget.value
    return (v === "__otro__" ? this.supplierOtherTarget.value : v).trim()
  }

  photoPicked() {
    const file = this.photoTarget.files[0]
    if (this.photoUrl) URL.revokeObjectURL(this.photoUrl)
    if (file) {
      this.photoUrl = URL.createObjectURL(file)
      this.photoPreviewTarget.src = this.photoUrl
      this.photoPreviewTarget.hidden = false
      this.photoTextTarget.innerHTML = "<strong>✓ Foto lista</strong><small>Toca para tomarla otra vez.</small>"
      this.photoBoxTarget.classList.add("tk-photo--on")
    } else {
      this.clearPhoto()
    }
    this.refresh()
  }

  clearPhoto() {
    this.photoPreviewTarget.hidden = true
    this.photoPreviewTarget.removeAttribute("src")
    this.photoTextTarget.innerHTML = "<strong>📷 Tomar foto del ticket</strong><small>Obligatoria. Que se lean el total y la fecha.</small>"
    this.photoBoxTarget.classList.remove("tk-photo--on")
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
    if (!this.lines().length) this.addLine()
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
    ;["amount", "cost"].forEach((f) => { this.field(line, f).disabled = !item })
    this.renderUnitHint(line, item)
    // Caducidad: obligatoria salvo en lo que no caduca (desechables, equipo…).
    const expires = !!(item && item.expires)
    line.querySelector("[data-expiry]").hidden = !expires
    const date = this.field(line, "expires_on")
    date.disabled = !expires
    if (!expires) date.value = ""
    this.refresh()
  }

  // ── Unidad (Diego 14/12): todo en la unidad de STOCK de Matriz, columna J ──

  unitWord(unit, n = 2) {
    const w = { g: ["gramo", "gramos"], ml: ["mililitro", "mililitros"], pza: ["pieza", "piezas"],
                kg: ["kilo", "kilos"], l: ["litro", "litros"] }[unit]
    return w ? w[n === 1 ? 0 : 1] : unit
  }

  renderUnitHint(line, item) {
    const box = line.querySelector("[data-unit-hint]")
    const label = line.querySelector("[data-amount-label]")
    box.hidden = !item
    label.textContent = item ? `¿${item.unit === "pza" ? "Cuántas" : "Cuántos"} ${this.unitWord(item.unit)} llegaron?` : "Cantidad"
    if (!item) return
    const word = this.unitWord(item.unit)
    let text = `Se registra en <strong>${word} (${this.esc(item.unit)})</strong>, como en el inventario. Escribe el total que llegó, no los paquetes.`
    if (item.sachet) {
      // Diego (21/12): el azúcar llega en sobres o en bolsa; siempre se anota en gramos.
      text = `Se registra en <strong>gramos</strong>. Si llegó en <strong>sobres</strong>: sobres × ${this.num(item.sachet)} g ` +
             `(ej. 500 sobres = <strong>${this.num(item.sachet * 500)}</strong>). Si llegó en <strong>bolsa</strong>: los gramos que dice la bolsa.`
    } else if (item.package) {
      const pkg = `${this.num(item.package)} ${this.esc(item.unit)}`
      text += ` Ej.: 2 paquetes de ${pkg} = <strong>${this.num(item.package * 2)}</strong>.`
    } else if (item.unit === "pza") {
      text += " Ej.: 4 paquetes de 50 vasos = <strong>200</strong>."
    }
    line.querySelector("[data-unit-text]").innerHTML = text
  }

  // ── "No está en la lista": alta de insumo con los datos de Matriz ──

  openNew(line) {
    this.newLine = line
    const n = (f) => this.newFormTarget.querySelector(`[data-n="${f}"]`)
    this.newFormTarget.querySelectorAll("[data-n]").forEach((el) => { if (el.tagName !== "SELECT") el.value = "" })
    n("section").value = this.field(line, "section").value
    const sup = n("supplier")
    const name = this.supplierName()
    if (name && ![...sup.options].some((o) => o.value === name)) sup.add(new Option(name, name))
    sup.value = name
    this.fillAlternates(this.field(line, "section").value)
    this.newErrorTarget.hidden = true
    this.newConfirmed = false
    this.newDialogTarget.showModal()
  }

  // "¿Es otra marca de algo que ya tenemos?" (Diego 14/12: Yogurt oikos llegó
  // cuando se acabó el Kirkland). Solo insumos principales; los de la sección
  // del renglón van primero.
  fillAlternates(here) {
    const sel = this.newAlternateTarget
    sel.innerHTML = ""
    sel.add(new Option("No, es otra cosa", ""))
    const sections = [...this.catalogValue].sort((x, y) => (y.section === here) - (x.section === here))
    sections.forEach((s) => {
      const items = s.items.filter((i) => !i.alt)
      if (!items.length) return
      const group = document.createElement("optgroup")
      group.label = s.section
      items.forEach((i) => group.appendChild(new Option(i.brand && i.brand !== "Sin marca" ? `${i.name} · ${i.brand}` : i.name, String(i.id))))
      sel.appendChild(group)
    })
  }

  sameThingOtherBrand(event) {
    this.newAlternateTarget.value = event.currentTarget.dataset.id
    this.confirmNew()
  }

  closeNew() {
    this.newDialogTarget.close()
  }

  // Antes de dar de alta, los insumos que se parecen (Diego 14/12: "Frutos del
  // bosque" se dio de alta y ya existía "Té Frutos Rojos").
  similarItems(name) {
    const stop = new Set(["de", "del", "la", "el", "los", "las", "con", "sin", "y", "para", "oz", "te", "pza", "jarabe", "vaso", "tapa", "leche", "salsa", "base"])
    const words = (s) => this.key(s).split(/[^a-z0-9ñ]+/).filter((w) => w.length > 2 && !stop.has(w))
                                   .map((w) => w.replace(/(es|s)$/, ""))
    const mine = new Set(words(name))
    if (!mine.size) return []
    const out = []
    this.catalogValue.forEach((s) => s.items.forEach((i) => {
      if (words(i.name).some((w) => mine.has(w))) out.push({ ...i, section: s.section })
    }))
    // Primero los de la misma sección que eligió el barista.
    const here = this.newLine ? this.field(this.newLine, "section").value : null
    out.sort((x, y) => (y.section === here) - (x.section === here))
    return out.slice(0, 5)
  }

  useExisting(event) {
    const id = event.currentTarget.dataset.id
    const section = this.catalogValue.find((s) => s.items.some((i) => String(i.id) === id))
    this.newDialogTarget.close()
    const line = this.newLine
    if (!line || !section) return
    const sectionSel = this.field(line, "section")
    sectionSel.value = section.section
    this.pickSection({ target: sectionSel })
    this.field(line, "ingredient_id").value = id
    this.pickItem({ target: this.field(line, "ingredient_id") })
  }

  confirmNew() {
    this.newConfirmed = true
    this.saveNew()
  }

  async saveNew() {
    const nameEl = this.newFormTarget.querySelector('[data-n="name"]')
    const similar = this.newConfirmed || this.newAlternateTarget.value ? [] : this.similarItems(nameEl ? nameEl.value : "")
    if (similar.length) {
      const err = this.newErrorTarget
      err.innerHTML = "<strong>¿Es alguno de estos? Ya están en la lista:</strong>"
      similar.forEach((i) => {
        const b = document.createElement("button")
        b.type = "button"
        b.className = "tk-similar"
        b.dataset.id = String(i.id)
        b.dataset.action = "entrada#useExisting"
        b.textContent = `Es este: ${i.name} · ${i.section}`
        err.appendChild(b)
        if (!i.alt) {
          const alt = document.createElement("button")
          alt.type = "button"
          alt.className = "tk-similar tk-similar--alt"
          alt.dataset.id = String(i.id)
          alt.dataset.action = "entrada#sameThingOtherBrand"
          alt.textContent = `Misma cosa, otra marca que ${i.name}`
          err.appendChild(alt)
        }
      })
      const no = document.createElement("button")
      no.type = "button"
      no.className = "tk-similar tk-similar--new"
      no.dataset.action = "entrada#confirmNew"
      no.textContent = "No, es otro: darlo de alta"
      err.appendChild(no)
      err.hidden = false
      return
    }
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
    this.newConfirmed = false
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
    const expiresOn = item.expires ? this.field(line, "expires_on").value : null
    const exp = this.field(line, "expires_on")
    if (item.expires && !(expiresOn && expiresOn >= exp.min && expiresOn <= exp.max)) return null
    return {
      index: line.dataset.index, id: item.id, name: item.name, unit: item.unit, amount, cost,
      pkg: null, total: amount,
      renew: item.renew, swap: item.swap, stock: item.stock, unitCost: item.unit_cost, expiresOn
    }
  }

  lines() {
    return [...this.linesTarget.querySelectorAll("[data-line]")]
  }

  // ── Estado de todo el ticket ──

  refresh() {
    const supplier = this.supplierName()
    this.supplierTarget.value = supplier
    this.linesBoxTarget.hidden = !supplier
    if (supplier && !this.lines().length) { this.addLine(); return }

    let total = 0
    let complete = 0
    const ids = new Set()
    let dup = false
    this.lines().forEach((line, n) => {
      line.querySelector("[data-num]").textContent = `Insumo ${n + 1}`
      line.querySelector(".tk-remove").hidden = this.lines().length < 2
      const item = this.itemOf(line)
      const d = this.lineData(line)
      const info = line.querySelector("[data-info]")
      const diff = d && this.matrizDiff(d, true)
      const odd = d && this.oddPrice(d)
      info.innerHTML = odd ? `<b>⚠️ ${odd.text}</b>`
                     : d ? this.priceLine(d) + (diff ? ` · <b>${diff}</b>` : "")
                         : (item ? `Hay ${this.num(item.stock)} ${item.unit} en stock` +
                                   (item.expires && !this.field(line, "expires_on").value ? " · falta la caducidad" : "") : "")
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

    const extraKind = this.checked("extra_kind")
    const extraOn = extraKind === "si"
    this.extraBoxTarget.hidden = !extraOn
    this.extraBoxTarget.querySelectorAll("input").forEach((el) => { el.disabled = !extraOn })
    const extra = extraOn ? (parseFloat(this.extraCostTarget.value) || 0) : 0
    total += extra
    this.total = total
    this.totalTarget.textContent = `$${this.money(total)}`

    // Diego (14/12): todo el ticket se ve desde que hay proveedor, aunque un
    // renglón esté incompleto (antes se escondía y no se sabía qué faltaba).
    this.restTarget.hidden = !supplier
    this.renderPay(supplier)
    this.renderPayNow()
    this.paintingSobres = true
    this.sobrePicker()?.refresh()
    this.usdPay()?.refresh()
    this.usdPay()?.picker?.refresh()
    this.paintingSobres = false

    const missing = []
    if (!supplier) missing.push("proveedor")
    if (complete < this.lines().length || !complete) missing.push("datos de cada insumo")
    if (dup) missing.push("juntar insumos repetidos")
    if (!extraKind || (extraOn && !(extra > 0 && this.extraNoteTarget.value.trim()))) missing.push("otros cargos")
    if (!this.payReady()) missing.push("pago")
    if (!this.photoTarget.files.length) missing.push("foto")
    if (!this.noteTarget.value.trim()) missing.push("nota")
    this.missingTarget.textContent = missing.length ? `Falta: ${missing.join(", ")}` : "Todo listo ✓"
    this.missingTarget.classList.toggle("tk-missing--on", !!(this.showMissing && missing.length))
    this.missingList = missing
    if (this.showMissing) this.markMissing()
    this.saveDraft()
  }

  // ── Lo que falta, en rojo (Diego 14/12: el botón siempre prendido) ──

  bad(el, on) {
    const box = el && (el.closest(".tk-field, .tk-pills, .tk-photo") || el)
    if (box && on) box.classList.add("tk-bad")
  }

  markMissing() {
    this.element.querySelectorAll(".tk-bad").forEach((el) => el.classList.remove("tk-bad"))
    if (!this.supplierName()) {
      this.bad(this.supplierPickTarget.value === "__otro__" ? this.supplierOtherTarget : this.supplierPickTarget, true)
    }
    this.lines().forEach((line) => {
      const item = this.itemOf(line)
      const f = (n) => this.field(line, n)
      this.bad(f("section"), !f("section").value)
      this.bad(f("ingredient_id"), !item)
      if (!item) return
      this.bad(f("brand"), !f("brand").value)
      this.bad(f("amount"), !(parseFloat(f("amount").value) > 0))
      this.bad(f("cost"), !(parseFloat(f("cost").value) > 0))
      if (item.expires) {
        const d = f("expires_on").value
        this.bad(f("expires_on"), !(d && d >= f("expires_on").min && d <= f("expires_on").max))
      }
    })
    if (!this.supplierName()) return
    const extraKind = this.checked("extra_kind")
    this.bad(this.extraBoxTarget.previousElementSibling, !extraKind)
    if (extraKind === "si") {
      this.bad(this.extraNoteTarget, !this.extraNoteTarget.value.trim())
      this.bad(this.extraCostTarget, !(parseFloat(this.extraCostTarget.value) > 0))
    }
    const k = this.checked("pay_kind")
    this.bad(this.payOptionsTarget, !k)
    if (k === "antes") this.bad(this.payEarlierTarget, !this.payEarlierTarget.value)
    if (k === "ahora") {
      this.bad(this.paidWithTarget, !this.paidWithTarget.value)
      this.bad(this.payAmountTarget, !(parseFloat(this.payAmountTarget.value) > 0))
      this.bad(this.sobresTarget, !this.sobresReady())
    }
    this.bad(this.photoBoxTarget, !this.photoTarget.files.length)
    this.bad(this.noteTarget, !this.noteTarget.value.trim())
  }

  checked(name) {
    const r = this.element.querySelector(`input[name="${name}"]:checked`)
    return r ? r.value : null
  }

  key(s) {
    return String(s || "").normalize("NFD").replace(/[̀-ͯ]/g, "").toLowerCase().replace(/\s+/g, " ").trim()
  }

  // Ahorita, un pago anterior de ese proveedor que no se completa, o después.
  renderPay(supplier) {
    const key = this.key(supplier)
    const earlier = key ? this.paymentsValue.filter((p) => p.key === key) : []
    const sig = earlier.map((p) => p.id).join(",")
    if (sig !== this.paySig) {
      this.paySig = sig
      const before = this.payEarlierTarget.value
      this.fill(this.payEarlierTarget, earlier.map((p) => [p.id, p.label]), "Elige el pago…")
      if (earlier.some((p) => String(p.id) === before)) this.payEarlierTarget.value = before
    }
    const pill = this.payEarlierPillTarget
    pill.hidden = !earlier.length
    if (!earlier.length) pill.querySelector("input").checked = false

    // Forma de pago del proveedor (Ajustes): a consigna o por adelantado.
    const term = (key && this.termsValue[key]) || { type: "momento" }
    const consigna = term.type === "consigna"
    const cPill = this.payConsignaPillTarget
    cPill.hidden = !consigna
    this.payConsignaTextTarget.textContent = `A consigna (se paga el ${term.day || "viernes"})`
    if (!consigna) cPill.querySelector("input").checked = false
    // Al cambiar de proveedor, se elige solo lo que toca; el barista puede cambiarlo.
    if (key !== this.termKey) {
      this.termKey = key
      if (consigna) cPill.querySelector("input").checked = true
      else if (earlier.length) {
        pill.querySelector("input").checked = true
        if (earlier.length === 1) this.payEarlierTarget.value = earlier[0].id
      }
    }
    // A consigna nunca se paga al llegar: no hay otra opción que elegir.
    this.payOptionsTarget.querySelectorAll('input[value="ahora"], input[value="antes"], input[value="despues"]').forEach((r) => {
      if (r.value !== "antes") r.closest("label").hidden = consigna
      else if (consigna) r.closest("label").hidden = true
      if (consigna) r.checked = false
    })
    if (consigna) cPill.querySelector("input").checked = true
    this.renderTerms(term, earlier)

    const kind = this.checked("pay_kind")
    this.payEarlierBoxTarget.hidden = kind !== "antes"
    this.payValueTarget.value = kind === "antes" ? this.payEarlierTarget.value : (kind || "")
  }

  // Aviso arriba del pago: que el barista sepa si ya está pagado o es a consigna.
  renderTerms(term, earlier) {
    const box = this.payTermsTarget
    let text = null, cls = "ok"
    if (term.type === "consigna") {
      text = `📦 Este proveedor es a consigna: no se le paga al llegar. Se le paga solo lo vendido, el ${term.day || "viernes"}.`
    } else if (earlier.length && term.type === "adelantado") {
      text = `💳 Se paga del abono: ${earlier[0].label}. No le pagues.`
    } else if (earlier.length) {
      text = earlier.length === 1
        ? `✅ Ya está pagado: ${earlier[0].label}. No le pagues.`
        : "✅ Este proveedor tiene pagos hechos por adelantado. Elige cuál cubre esto y no le pagues."
    } else if (term.type === "adelantado") {
      text = "⚠️ Este proveedor se paga por adelantado, pero no hay pago registrado. No le pagues: elige Pago pendiente y avisa al encargado."
      cls = "warn"
    }
    box.hidden = !text
    box.textContent = text || ""
    box.className = `tk-note tk-note--${cls}`
  }

  paidWithLabel() {
    const o = this.paidWithTarget.selectedOptions[0]
    return this.paidWithTarget.value && o ? o.textContent.trim() : null
  }

  payAmountTyped() {
    this.payAmountTarget.dataset.auto = "0"
    this.refresh()
  }

  renderPayNow() {
    const now = this.checked("pay_kind") === "ahora"
    this.payNowTarget.hidden = !now
    this.payNowTarget.querySelectorAll("input, select").forEach((el) => { el.disabled = !now })
    if (!now) { this.payCuadreTarget.hidden = true; return }
    if (!this.payAmountTarget.value || this.payAmountTarget.dataset.auto !== "0") {
      this.payAmountTarget.value = this.total ? this.total.toFixed(2) : ""
      this.payAmountTarget.dataset.auto = "1"
    }
    const paid = parseFloat(this.payAmountTarget.value)
    const diff = paid - this.total
    this.payCuadreTarget.hidden = !(paid > 0 && this.total > 0)
    if (Math.abs(diff) <= 1) {
      this.payCuadreTarget.textContent = "✅ Cuadra con lo que llegó."
      this.payCuadreTarget.className = "tk-note tk-note--ok"
    } else {
      this.payCuadreTarget.textContent = diff > 0
        ? `➕ Se pagan $${this.money(diff)} más de lo que llegó ($${this.money(this.total)}).`
        : `⚠️ Se pagan $${this.money(-diff)} menos de lo que llegó ($${this.money(this.total)}).`
      this.payCuadreTarget.className = "tk-note tk-note--warn"
    }
  }

  payReady() {
    const k = this.checked("pay_kind")
    if (!k) return false
    if (k === "antes") return !!this.payEarlierTarget.value
    if (k === "despues" || k === "consigna") return true
    return !!this.paidWithLabel() && parseFloat(this.payAmountTarget.value) > 0 && this.sobresReady()
  }

  // Pagado con sobres: hay que decir de cuáles salió (sobre_picker_controller).
  sobrePicker() {
    const el = this.sobresTarget.querySelector('[data-controller~="sobre-picker"]')
    return el && this.application.getControllerForElementAndIdentifier(el, "sobre-picker")
  }

  sobresReady() {
    const picker = this.sobrePicker()
    const usd = this.usdPay()
    return (!picker || picker.ready) && (!usd || usd.ready)
  }

  // Pagado con dólares (usd_pay_controller).
  usdPay() {
    const el = this.sobresTarget.querySelector('[data-controller~="usd-pay"]')
    return el && this.application.getControllerForElementAndIdentifier(el, "usd-pay")
  }

  usdInput() { return this.sobresTarget.querySelector('input[name="usd_paid"]') }

  // El selector avisa al marcar un sobre; refresh() lo vuelve a pintar, sin ciclo.
  sobresChanged() {
    if (this.paintingSobres) return
    this.refresh()
  }

  // ── Confirmación ──

  review() {
    this.showMissing = true
    this.refresh()
    if (this.missingList.length) {
      const first = this.element.querySelector(".tk-bad")
      if (first) {
        first.scrollIntoView({ behavior: "smooth", block: "center" })
        const input = first.matches("input, select, textarea") ? first : first.querySelector("input:not([type=radio]):not([type=file]), select, textarea")
        if (input && !input.disabled) input.focus({ preventScroll: true })
      }
      return
    }
    const items = this.lines().map((l) => this.lineData(l))

    this.summaryTarget.innerHTML = ""
    this.line(`Proveedor: <strong>${this.esc(this.supplierName())}</strong>`)
    items.forEach((it) => {
      const how = it.pkg ? `${this.num(it.amount)} paq. de ${this.num(it.pkg)} ${it.unit} = ` : ""
      const exp = it.expiresOn ? ` · caduca <strong>${this.dateLabel(it.expiresOn)}</strong>` : ""
      this.line(`• ${how}<strong>${this.num(it.total)} ${it.unit}</strong> de <strong>${this.esc(it.name)}</strong> por <strong>$${this.money(it.cost)}</strong>${exp}<br><small>${this.priceLine(it)}</small>`)
      const odd = this.oddPrice(it)
      if (odd) this.confirmOdd(odd)
      const diff = odd ? null : this.matrizDiff(it)
      if (diff) this.line(diff, "entrada-warn")
      if (it.pkg && it.amount > 50) this.line("⚠ Es una cantidad muy grande. Revisa que esté bien.", "entrada-warn")
      if (it.renew && it.stock > 0) this.leftoverQuestion(it)
      if (it.swap && it.stock >= 1) this.swapQuestion(it)
    })
    const extra = this.checked("extra_kind") === "si" ? (parseFloat(this.extraCostTarget.value) || 0) : 0
    if (extra > 0) this.line(`• Otros cargos: ${this.esc(this.extraNoteTarget.value.trim())} <strong>$${this.money(extra)}</strong>`)
    this.line(`Total del ticket: <strong>$${this.money(this.total)}</strong>`)

    const c = this.payValueTarget.value
    if (c === "ahora") {
      this.line(`Pago: <strong>$${this.money(this.payAmountTarget.value)}</strong> ahorita, con ${this.esc(this.paidWithLabel().toLowerCase())}.`)
      const usd = this.usdPay()
      if (usd?.active) {
        const change = usd.round(usd.usd * usd.rateValue - usd.total)
        this.line(`💲 Se dan <strong>US$${this.money(usd.usd)}</strong>` + (change > 0 ? ` y el proveedor regresa <strong>$${this.money(change)}</strong> en pesos (a la caja).` : ", sin cambio."))
      }
    } else if (c === "despues") {
      this.line("Pago: <strong>pendiente</strong> (se quedó a deber; se anota en Deudas).")
    } else if (c === "consigna") {
      this.line("Pago: <strong>a consigna</strong> (no se paga ahorita; se paga solo lo vendido, el día de corte).")
    } else {
      const p = this.paymentsValue.find((x) => String(x.id) === c)
      this.line(`Pago: ya estaba pagado (<strong>${this.esc(p ? p.label : "")}</strong>).`)
    }
    this.line(`Nota: ${this.esc(this.noteTarget.value.trim())}`)
    this.line("📷 Foto del ticket lista.")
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

  // A consigna (Calido): cuántos de los viejos se llevó. No se pagan ni son merma.
  swapQuestion(it) {
    const label = document.createElement("label")
    label.className = "entrada-leftover"
    const text = document.createElement("strong")
    text.textContent = `Quedaban ${this.num(it.stock)} ${it.name}. ¿Cuántos se llevó ${it.swap}? (0 si ninguno)`
    const input = document.createElement("input")
    input.type = "number"
    input.name = `items[${it.index}][taken]`
    input.min = 0
    input.max = Math.floor(it.stock)
    input.step = 1
    input.required = true
    input.inputMode = "numeric"
    input.className = "tk-input tk-input--num entrada-swap"
    label.append(text, input)
    this.summaryTarget.appendChild(label)
  }

  close() {
    this.dialogTarget.close()
  }

  // Diego (14/12): llegaron 8 paquetes de 50 vasos y se capturaron "8 pza".
  // Diego (21/12): los precios tienen que tener sentido. Si cada unidad sale
  // al doble (o más) o a la mitad (o menos) de lo que cuesta en Matriz, casi
  // seguro la cantidad o el precio están mal: se avisa en el renglón y hay
  // que confirmarlo para guardar.
  oddPrice(it) {
    if (!(it.unitCost > 0)) return null
    const paid = it.cost / it.total
    const head = `Sale a $${this.money(paid)} por ${it.unit} y en el inventario cuesta $${this.money(it.unitCost)}`
    const confirm = ` Sí, de verdad llegaron ${this.num(it.total)} ${it.unit} de ${it.name} por $${this.money(it.cost)}.`
    if (paid >= it.unitCost * 2) {
      return { confirm, text: `${head}: el doble o más. ¿Escribiste paquetes? Se registra en ${this.unitWord(it.unit, 2)}: suma lo que trae cada paquete.` }
    }
    if (paid <= it.unitCost / 2) {
      return { confirm, text: `${head}: la mitad o menos. Revisa que la cantidad no esté de más y que el precio sea el del ticket.` }
    }
    return null
  }

  confirmOdd(odd) {
    this.line(odd.text, "entrada-warn")
    const label = document.createElement("label")
    label.className = "entrada-leftover"
    const box = document.createElement("input")
    box.type = "checkbox"
    box.required = true
    label.append(box, document.createTextNode(odd.confirm))
    this.summaryTarget.appendChild(label)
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
    if (short) return `${diff > 0 ? "+" : "−"}${pct}% vs inventario`
    return `En el inventario ${this.esc(it.name)} cuesta $${this.money(matriz)}: ${diff > 0 ? "más caro" : "más barato"} por <strong>$${this.money(Math.abs(diff))}</strong> (${pct}%). Se va a registrar la diferencia.`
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

  // "2026-12-20" → "20 dic 2026"
  dateLabel(iso) {
    const [y, m, d] = iso.split("-").map(Number)
    return new Date(y, m - 1, d).toLocaleDateString("es-MX", { day: "numeric", month: "short", year: "numeric" })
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
