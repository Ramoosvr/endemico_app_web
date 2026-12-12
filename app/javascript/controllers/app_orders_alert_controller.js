import { Controller } from "@hotwired/stimulus"

// Revisa cada 5 s si llegaron pedidos de la app. Si hay uno nuevo, suena un
// timbre y el botón "app" del menú se ilumina, en cualquier pantalla del POS.
// Safari en el iPad solo deja sonar audio después de que alguien toca la
// pantalla, así que el sonido se "despierta" con el primer toque.
const LAST_KEY = "appOrders:lastNewest"
const CHIME_AT_KEY = "appOrders:lastChimeAt"
const INTERVAL_MS = 5000
// Si un pedido sigue en "Nuevos" (nadie tocó Preparando), vuelve a sonar cada 2 minutos.
const REMIND_MS = 2 * 60 * 1000

let audioContext = null
function unlockAudio() {
  if (!audioContext) {
    const Ctx = window.AudioContext || window.webkitAudioContext
    if (!Ctx) return
    audioContext = new Ctx()
  }
  if (audioContext.state === "suspended") audioContext.resume()
}
document.addEventListener("touchstart", unlockAudio, { passive: true })
document.addEventListener("click", unlockAudio)

function chime() {
  if (!audioContext || audioContext.state !== "running") return
  const now = audioContext.currentTime
  // Dos notas suaves, como un timbre de mostrador.
  ;[ [ 880, 0 ], [ 1318.5, 0.18 ] ].forEach(([ freq, delay ]) => {
    const osc = audioContext.createOscillator()
    const gain = audioContext.createGain()
    osc.type = "sine"
    osc.frequency.value = freq
    gain.gain.setValueAtTime(0.0001, now + delay)
    gain.gain.exponentialRampToValueAtTime(0.35, now + delay + 0.02)
    gain.gain.exponentialRampToValueAtTime(0.0001, now + delay + 0.6)
    osc.connect(gain).connect(audioContext.destination)
    osc.start(now + delay)
    osc.stop(now + delay + 0.65)
  })
}

export default class extends Controller {
  static targets = [ "badge", "link" ]
  static values = { url: String }

  connect() {
    this.check()
    this.timer = setInterval(() => this.check(), INTERVAL_MS)
  }

  disconnect() {
    clearInterval(this.timer)
  }

  async check() {
    if (this.busy) return
    this.busy = true
    try {
      const response = await fetch(this.urlValue, { headers: { Accept: "application/json" }, credentials: "same-origin" })
      if (!response.ok) return
      const data = await response.json()
      this.render(data)
    } catch (_) {
      // Sin internet: se intenta otra vez en 5 s.
    } finally {
      this.busy = false
    }
  }

  render(data) {
    this.badgeTargets.forEach((badge) => {
      badge.textContent = data.in_progress
      badge.hidden = !(data.in_progress > 0)
    })
    this.linkTargets.forEach((link) => link.classList.toggle("appo-waiting", data.waiting > 0))

    const newest = data.newest || 0
    const last = Number(localStorage.getItem(LAST_KEY) || 0)
    const now = Date.now()
    const lastChimeAt = Number(localStorage.getItem(CHIME_AT_KEY) || 0)

    if (newest > last) {
      localStorage.setItem(LAST_KEY, String(newest))
      this.alert(now)
      // En las pantallas de pedidos, mostrar el nuevo de una vez.
      const path = window.location.pathname
      if ((path === "/pedidos-app" || path === "/pendientes") && !document.querySelector("dialog[open]") && window.Turbo) {
        window.Turbo.visit(window.location.href, { action: "replace" })
      }
    } else if (data.waiting > 0 && now - lastChimeAt >= REMIND_MS) {
      this.alert(now)
    }
  }

  alert(now) {
    localStorage.setItem(CHIME_AT_KEY, String(now))
    chime()
    this.linkTargets.forEach((link) => {
      link.classList.remove("pos-nav-link--ping")
      void link.offsetWidth
      link.classList.add("pos-nav-link--ping")
    })
  }
}
