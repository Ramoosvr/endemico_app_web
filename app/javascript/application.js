// Configure your import map in config/importmap.rb. Read more: https://github.com/rails/importmap-rails
import "@hotwired/turbo-rails"
import "controllers"

// Our own "¿Seguro?" window for every data-turbo-confirm button. Safari on the
// iPad can silently block window.confirm(), which made "Quitar" do nothing.
function posConfirm(message) {
  let dialog = document.getElementById("pos-confirm")
  if (!dialog) {
    dialog = document.createElement("dialog")
    dialog.id = "pos-confirm"
    dialog.className = "pos-confirm"
    dialog.innerHTML = `
      <form method="dialog">
        <p class="pos-confirm-msg"></p>
        <div class="pos-confirm-actions">
          <button type="submit" value="no" class="pos-confirm-no">Cancelar</button>
          <button type="submit" value="si" class="pos-confirm-yes">Sí</button>
        </div>
      </form>`
    document.body.appendChild(dialog)
  }
  if (typeof dialog.showModal !== "function") return Promise.resolve(window.confirm(message))

  dialog.querySelector(".pos-confirm-msg").textContent = message
  dialog.returnValue = ""
  return new Promise((resolve) => {
    dialog.addEventListener("close", () => resolve(dialog.returnValue === "si"), { once: true })
    dialog.showModal()
    dialog.querySelector(".pos-confirm-yes").focus()
  })
}

if (window.Turbo?.config?.forms) window.Turbo.config.forms.confirm = posConfirm
else window.Turbo?.setConfirmMethod?.(posConfirm)
