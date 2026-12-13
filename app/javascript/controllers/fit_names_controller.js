import { Controller } from "@hotwired/stimulus"

// Nombres de productos en el main: nunca se parten a la mitad de una palabra
// ("Smoothi/e", "Refreshe/r"). Si la palabra más larga no cabe, el botón se hace
// 1.5× más ancho; si aun así no cabe, la letra baja un poco (mínimo 10 px).
export default class extends Controller {
  connect() {
    this.frame = null
    this.observer = new ResizeObserver(() => this.schedule())
    this.observer.observe(this.element)
    this.schedule()
  }

  disconnect() {
    this.observer?.disconnect()
    if (this.frame) cancelAnimationFrame(this.frame)
  }

  schedule() {
    if (this.frame) cancelAnimationFrame(this.frame)
    this.frame = requestAnimationFrame(() => {
      this.frame = null
      this.fit()
    })
  }

  fit() {
    const names = [ ...this.element.querySelectorAll(".pos-grid .pcard-name") ]

    // 1) Limpia lo de la vez pasada (cambió el tamaño de la pantalla).
    names.forEach((name) => {
      name.style.fontSize = ""
      name.closest(".pcard")?.classList.remove("pcard--wide")
    })

    // 2) Ensancha los botones cuyo nombre no cabe (solo en Bebidas, que tiene columnas de sobra).
    const tooNarrow = names.filter((name) => this.overflows(name))
    tooNarrow.forEach((name) => {
      const card = name.closest(".pcard")
      if (!card || card.classList.contains("pcard--sized")) return
      if (this.columnCount(card.closest(".pos-grid")) > 4) card.classList.add("pcard--wide")
    })

    // 3) Si aun así no cabe, baja la letra poco a poco.
    tooNarrow.forEach((name) => {
      let size = parseFloat(getComputedStyle(name).fontSize)
      while (this.overflows(name) && size > 10) {
        size -= 0.5
        name.style.fontSize = `${size}px`
      }
    })
  }

  overflows(el) {
    return el.scrollWidth > el.clientWidth + 1
  }

  columnCount(grid) {
    if (!grid) return 0
    return getComputedStyle(grid).gridTemplateColumns.split(" ").filter(Boolean).length
  }
}
