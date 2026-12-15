import { Controller } from "@hotwired/stimulus"

// Procesos > cerrar: al tomar la foto de una tarea, la achica (para que suba
// rápido desde el iPad) y manda el formulario, que la marca como hecha.
const MAX_SIDE = 1600

export default class extends Controller {
  static targets = ["label", "hint"]

  async picked(event) {
    const input = event.target
    const file = input.files[0]
    if (!file) return

    this.labelTarget.classList.add("proc-task-btn--busy")
    this.hintTarget.textContent = "Subiendo foto…"

    try {
      const small = await this.shrink(file)
      if (small) {
        const dt = new DataTransfer()
        dt.items.add(small)
        input.files = dt.files
      }
    } catch (_) {
      // Si el navegador no puede achicarla, se sube la original.
    }
    this.element.requestSubmit()
  }

  async shrink(file) {
    if (!file.type.startsWith("image/") || typeof DataTransfer === "undefined") return null
    const bitmap = await createImageBitmap(file)
    const scale = Math.min(1, MAX_SIDE / Math.max(bitmap.width, bitmap.height))
    const canvas = document.createElement("canvas")
    canvas.width = Math.round(bitmap.width * scale)
    canvas.height = Math.round(bitmap.height * scale)
    canvas.getContext("2d").drawImage(bitmap, 0, 0, canvas.width, canvas.height)
    bitmap.close?.()
    const blob = await new Promise((resolve) => canvas.toBlob(resolve, "image/jpeg", 0.82))
    if (!blob || blob.size >= file.size) return null
    return new File([blob], "foto.jpg", { type: "image/jpeg" })
  }
}
