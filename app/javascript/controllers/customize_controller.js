import { Controller } from "@hotwired/stimulus"

const MAX_COUNTER = 10

export default class extends Controller {
  static targets = ["form", "total", "qty", "error", "discountCustomBox", "discountCustom", "discountNote"]
  static values  = { basePrice: Number }

  connect() {
    this.element.querySelectorAll("[data-multi-group]").forEach(list => this.capMulti(list))
    this.recalc()
  }

  open(event) {
    const dialogId = event.currentTarget.dataset.dialogId
    const dialog = document.getElementById(dialogId)
    if (dialog && typeof dialog.showModal === "function") {
      dialog.showModal()
    } else if (dialog) {
      dialog.setAttribute("open", "")
    }
  }

  close() {
    const dialog = this.element
    if (typeof dialog.close === "function") dialog.close()
    else dialog.removeAttribute("open")
  }

  toggleRemove(event) {
    const id = event.target.dataset.removeId
    const hidden = this.element.querySelector(`[data-remove-hidden="${id}"]`)
    if (!hidden) return
    hidden.value = event.target.checked ? "" : id
    this.recalc()
  }

  selectSingle(event) {
    const groupId = event.target.dataset.groupId
    const choiceId = event.target.dataset.choiceId
    const hidden = this.element.querySelector(`[data-group-hidden="${groupId}"]`)
    if (hidden) hidden.value = choiceId
    this.toggleSachets(groupId, event.target.dataset.countable === "true")
    const msg = this.element.querySelector(`[data-required-error="${groupId}"]`)
    if (msg) msg.hidden = true
    this.recalc()
  }

  // Endulzante: "Sobres 1 · 2" solo con un endulzante (no con "Sin endulzante").
  // Al esconderse vuelve a 1 para que no se quede un 2 olvidado.
  toggleSachets(groupId, show) {
    const box = this.element.querySelector(`[data-sachets-group="${groupId}"]`)
    if (!box) return
    box.hidden = !show
    if (!show) {
      const one = box.querySelector('input[value="1"]')
      if (one) one.checked = true
    }
  }

  // Optional single-choice groups (e.g. Latte "Sabor"): tapping the chosen
  // chip again clears it.
  toggleOptional(event) {
    const radio = event.target
    if (radio.dataset.wasChecked === "true") {
      radio.checked = false
      radio.dataset.wasChecked = "false"
      const hidden = this.element.querySelector(`[data-group-hidden="${radio.dataset.groupId}"]`)
      if (hidden) hidden.value = ""
      this.recalc()
      return
    }
    this.element
      .querySelectorAll(`input[type="radio"][data-group-id="${radio.dataset.groupId}"]`)
      .forEach(el => { el.dataset.wasChecked = "false" })
    radio.dataset.wasChecked = "true"
  }

  // "Elegir varias" (Sandwich "Aderezo"): once the max is picked, the other
  // chips are disabled until one is unpicked.
  toggleMulti(event) {
    const list = event.target.closest("[data-multi-group]")
    if (list) {
      this.capMulti(list)
      const msg = this.element.querySelector(`[data-required-error="multi-${list.dataset.multiGroup}"]`)
      if (msg) msg.hidden = true
    }
    this.recalc()
  }

  capMulti(list) {
    const max = parseInt(list.dataset.maxPicks, 10)
    if (!max) return
    const boxes = list.querySelectorAll('input[type="checkbox"]')
    const picked = Array.from(boxes).filter(el => el.checked).length
    boxes.forEach(el => {
      if (el.hasAttribute("data-soldout") || el.checked) return
      el.disabled = picked >= max
    })
  }

  increment(event) { this.step(event, 1) }
  decrement(event) { this.step(event, -1) }

  step(event, delta) {
    const box = event.currentTarget.closest("[data-counter-group]")
    const input = box.querySelector("[data-counter-qty]")
    let n = parseInt(input.value, 10) || 0
    n = Math.min(MAX_COUNTER, Math.max(0, n + delta))
    input.value = n
    box.classList.toggle("is-active", n > 0)

    const flavors = box.querySelector(".cmz-counter-flavors")
    if (flavors) {
      flavors.hidden = n === 0
      if (n === 0) flavors.querySelectorAll("input").forEach(el => { el.checked = false })
    }
    this.hideError()
    this.recalc()
  }

  pickFlavor() { this.hideError() }

  validate(event) {
    // Required "elegir varias" with nothing picked (Sandwich "Aderezo").
    const emptyMulti = Array.from(this.element.querySelectorAll("[data-required-multi]"))
      .find(list => !list.querySelector('input[type="checkbox"]:checked'))
    if (emptyMulti) {
      event.preventDefault()
      const msg = this.element.querySelector(`[data-required-error="multi-${emptyMulti.dataset.multiGroup}"]`)
      if (msg) {
        msg.hidden = false
        msg.closest(".cmz-section")?.scrollIntoView({ block: "center", behavior: "smooth" })
      }
      return
    }

    // Required choices with nothing preselected (e.g. Sandwich "Pan").
    const unpicked = Array.from(this.element.querySelectorAll("[data-required-name]")).find(el => !el.value)
    if (unpicked) {
      event.preventDefault()
      const msg = this.element.querySelector(`[data-required-error="${unpicked.dataset.groupHidden}"]`)
      if (msg) {
        msg.hidden = false
        msg.closest(".cmz-section")?.scrollIntoView({ block: "center", behavior: "smooth" })
      }
      return
    }

    const missing = Array.from(this.element.querySelectorAll("[data-counter-group]")).find(box => {
      const n = parseInt(box.querySelector("[data-counter-qty]").value, 10) || 0
      const flavors = box.querySelector(".cmz-counter-flavors")
      return n > 0 && flavors && !flavors.querySelector("input:checked")
    })
    if (!missing) return

    event.preventDefault()
    const name = missing.querySelector(".cmz-counter-name")?.textContent?.trim() || "el extra"
    if (this.hasErrorTarget) {
      this.errorTarget.textContent = `Elige el sabor de ${name}.`
      this.errorTarget.hidden = false
    }
    missing.scrollIntoView({ block: "center", behavior: "smooth" })
  }

  hideError() {
    if (this.hasErrorTarget) this.errorTarget.hidden = true
  }

  recalc() {
    let qty = parseInt(this.hasQtyTarget ? this.qtyTarget.value : "1", 10)
    if (isNaN(qty) || qty < 1) qty = 1

    let modifiers = 0
    const extras = this.element.querySelectorAll('input[name="extra_product_ingredient_ids[]"]:checked')
    extras.forEach(el => modifiers += parseFloat(el.dataset.extraPrice || "0"))

    const singleRadios = this.element.querySelectorAll('input[type="radio"][data-choice-id]:checked')
    singleRadios.forEach(el => modifiers += parseFloat(el.dataset.extraPrice || "0"))

    // Same rule as the server: in groups with included picks, each pick after
    // the included ones adds the group's extra price (Aderezo: 1 incluido, +$10).
    this.element.querySelectorAll("[data-multi-group]").forEach(list => {
      const included = parseInt(list.dataset.includedPicks, 10) || 0
      const extraPick = parseFloat(list.dataset.extraPickPrice || "0")
      list.querySelectorAll('input[type="checkbox"][name="option_choice_ids[]"]:checked').forEach((el, i) => {
        modifiers += parseFloat(el.dataset.extraPrice || "0")
        if (extraPick > 0 && i >= included) modifiers += extraPick
      })
    })

    this.element.querySelectorAll("[data-counter-group]").forEach(box => {
      const n = parseInt(box.querySelector("[data-counter-qty]").value, 10) || 0
      modifiers += n * parseFloat(box.dataset.extraPrice || "0")
    })

    const list = (this.basePriceValue + modifiers) * qty
    const pct = this.discountPercent()
    const off = Math.round(list * pct) / 100
    const total = list - off
    if (this.hasTotalTarget) {
      this.totalTarget.textContent = "$" + total.toFixed(2)
    }
    if (this.hasDiscountNoteTarget) {
      this.discountNoteTarget.hidden = pct <= 0
      this.discountNoteTarget.textContent = pct > 0 ? `−$${off.toFixed(2)} (${pct}%) · antes $${list.toFixed(2)}` : ""
    }
  }

  // Descuento elegido: 0, 10…50, o el personalizado (1 a 100).
  discountPercent() {
    const picked = this.element.querySelector('input[name="discount_percent"]:checked')
    if (!picked) return 0
    const raw = picked.value === "custom" ? (this.hasDiscountCustomTarget ? this.discountCustomTarget.value : "") : picked.value
    const pct = parseFloat(String(raw).replace(",", "."))
    if (isNaN(pct) || pct <= 0) return 0
    return Math.min(pct, 100)
  }

  pickDiscount(event) {
    const custom = event.target.value === "custom"
    if (this.hasDiscountCustomBoxTarget) {
      this.discountCustomBoxTarget.hidden = !custom
      this.discountCustomTarget.required = custom
      if (custom) this.discountCustomTarget.focus()
      else this.discountCustomTarget.value = ""
    }
    this.recalc()
  }
}
