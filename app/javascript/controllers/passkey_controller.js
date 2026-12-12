import { Controller } from "@hotwired/stimulus"

// Face ID / huella del celular con passkeys (WebAuthn).
// mode "create": da de alta el Face ID de la barista. mode "get": checa entrada/salida.
// El servidor manda las opciones en JSON (base64url) y aquí se convierten para el navegador.
export default class extends Controller {
  static values = { mode: String, optionsUrl: String, submitUrl: String, token: String }
  static targets = [ "button", "status", "result" ]

  connect() {
    if (!window.PublicKeyCredential) {
      this.fail("Este navegador no permite Face ID. Abre el enlace en Safari (iPhone) o Chrome (Android).")
      this.buttonTarget.disabled = true
    }
  }

  async run() {
    this.buttonTarget.disabled = true
    this.statusTarget.textContent = this.modeValue === "create" ? "Registrando…" : "Confirmando…"
    this.statusTarget.classList.remove("phone-status--error")
    try {
      const options = await this.post(this.optionsUrlValue, { t: this.tokenValue })
      const credential = this.modeValue === "create"
        ? await navigator.credentials.create({ publicKey: this.creationOptions(options) })
        : await navigator.credentials.get({ publicKey: this.requestOptions(options) })
      const data = await this.post(this.submitUrlValue, { t: this.tokenValue, credential: this.serialize(credential) })
      this.done(data)
    } catch (error) {
      if (error.name === "InvalidStateError") this.fail("Este celular ya tiene el Face ID de una barista. Cada quien da de alta el suyo en su propio celular.")
      else if (error.name === "NotAllowedError") this.fail("Se canceló o no se reconoció tu cara. Toca otra vez para intentar.")
      else this.fail(error.message || "Algo salió mal. Intenta otra vez.")
      this.buttonTarget.disabled = false
    }
  }

  done(data) {
    this.statusTarget.textContent = ""
    this.buttonTarget.hidden = true
    if (this.modeValue === "create") {
      this.resultTarget.innerHTML = `<p class="phone-ok-title">Listo, ${this.escape(data.name)}</p>
        <p class="phone-ok-sub">Tu Face ID quedó dado de alta. Ya puedes checar escaneando el QR del iPad.</p>`
    } else {
      const verb = data.kind === "entrada" ? "Entrada" : "Salida"
      const lead = data.lead ? `<p class="phone-ok-sub">Quedaste como responsable del ${this.escape(data.shift)}.</p>` : ""
      this.resultTarget.innerHTML = `<p class="phone-ok-kind">${verb} registrada</p>
        <p class="phone-ok-title">${this.escape(data.name)}</p>
        <p class="phone-ok-time">${this.escape(data.time)} · ${this.escape(data.shift)}</p>${lead}`
    }
    this.resultTarget.hidden = false
  }

  fail(message) {
    this.statusTarget.textContent = message
    this.statusTarget.classList.add("phone-status--error")
  }

  async post(url, body) {
    const response = await fetch(url, {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        "Accept": "application/json",
        "X-CSRF-Token": document.querySelector("meta[name=csrf-token]")?.content
      },
      body: JSON.stringify(body),
      credentials: "same-origin"
    })
    const data = await response.json().catch(() => ({}))
    if (!response.ok) throw new Error(data.error || "No se pudo conectar. Intenta otra vez.")
    return data
  }

  creationOptions(o) {
    return {
      ...o,
      challenge: this.decode(o.challenge),
      user: { ...o.user, id: this.decode(o.user.id) },
      excludeCredentials: (o.excludeCredentials || []).map((c) => ({ ...c, id: this.decode(c.id) }))
    }
  }

  requestOptions(o) {
    return {
      ...o,
      challenge: this.decode(o.challenge),
      allowCredentials: (o.allowCredentials || []).map((c) => ({ ...c, id: this.decode(c.id) }))
    }
  }

  serialize(credential) {
    const r = credential.response
    const response = { clientDataJSON: this.encode(r.clientDataJSON) }
    if (r.attestationObject) {
      response.attestationObject = this.encode(r.attestationObject)
      if (r.getTransports) response.transports = r.getTransports()
    }
    if (r.authenticatorData) response.authenticatorData = this.encode(r.authenticatorData)
    if (r.signature) response.signature = this.encode(r.signature)
    if (r.userHandle) response.userHandle = this.encode(r.userHandle)
    return {
      id: credential.id,
      rawId: this.encode(credential.rawId),
      type: credential.type,
      response,
      clientExtensionResults: credential.getClientExtensionResults ? credential.getClientExtensionResults() : {}
    }
  }

  decode(value) {
    const base64 = value.replace(/-/g, "+").replace(/_/g, "/").padEnd(Math.ceil(value.length / 4) * 4, "=")
    return Uint8Array.from(atob(base64), (c) => c.charCodeAt(0)).buffer
  }

  encode(buffer) {
    let binary = ""
    new Uint8Array(buffer).forEach((b) => { binary += String.fromCharCode(b) })
    return btoa(binary).replace(/\+/g, "-").replace(/\//g, "_").replace(/=+$/, "")
  }

  escape(text) {
    const div = document.createElement("div")
    div.textContent = text ?? ""
    return div.innerHTML
  }
}
