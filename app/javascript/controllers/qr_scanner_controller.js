import { Controller } from "@hotwired/stimulus"

// Lee un QR de la app con la cámara del iPad y manda el formulario solo:
// ENDEMICO:XXXXXXXX (sellos) o EPAY:... (pago con saldo), según data-qr-scanner-prefix-value.
// Usa jsQR (public/vendor), cargado con <script> en la vista.
export default class extends Controller {
  static targets = ["dialog", "video", "input", "form", "status"]
  static values = { prefix: { type: String, default: "ENDEMICO:" }, hint: { type: String, default: "Apunta al QR de la app del cliente." } }

  open() {
    this.dialogTarget.showModal()
    this.start()
  }

  close() {
    this.stop()
    if (this.dialogTarget.open) this.dialogTarget.close()
  }

  disconnect() {
    this.stop()
  }

  async start() {
    if (!navigator.mediaDevices?.getUserMedia) {
      this.statusTarget.textContent = "Este navegador no deja usar la cámara."
      return
    }
    try {
      this.stream = await navigator.mediaDevices.getUserMedia({ video: { facingMode: "environment" }, audio: false })
    } catch (_e) {
      this.statusTarget.textContent = "No se pudo abrir la cámara. Revisa el permiso de cámara en Ajustes > Safari."
      return
    }
    this.videoTarget.srcObject = this.stream
    this.videoTarget.setAttribute("playsinline", "")
    await this.videoTarget.play().catch(() => {})
    this.canvas = this.canvas || document.createElement("canvas")
    this.statusTarget.textContent = this.hintValue
    this.tick()
  }

  tick = () => {
    if (!this.stream) return
    const video = this.videoTarget
    if (video.readyState >= 2 && window.jsQR) {
      // Escala chica: más rápido y suficiente para un QR en pantalla.
      const scale = Math.min(1, 640 / video.videoWidth)
      const w = Math.floor(video.videoWidth * scale)
      const h = Math.floor(video.videoHeight * scale)
      this.canvas.width = w
      this.canvas.height = h
      const ctx = this.canvas.getContext("2d", { willReadFrequently: true })
      ctx.drawImage(video, 0, 0, w, h)
      const code = window.jsQR(ctx.getImageData(0, 0, w, h).data, w, h, { inversionAttempts: "dontInvert" })
      if (code?.data && code.data.trim().toUpperCase().startsWith(this.prefixValue.toUpperCase())) {
        this.found(code.data.trim())
        return
      }
    }
    this.frame = requestAnimationFrame(this.tick)
  }

  found(value) {
    this.stop()
    this.statusTarget.textContent = "Listo ✓"
    this.inputTarget.value = value
    this.formTarget.requestSubmit()
  }

  stop() {
    if (this.frame) cancelAnimationFrame(this.frame)
    this.frame = null
    this.stream?.getTracks().forEach((t) => t.stop())
    this.stream = null
  }
}
