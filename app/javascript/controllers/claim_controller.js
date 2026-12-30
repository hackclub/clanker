import { Controller } from "@hotwired/stimulus"
import { send } from "helpers/request"

// Keeps two people from reviewing the same project. Whoever opens it first holds it while the page is open.
export default class extends Controller {
  static targets = ["dialog", "banner", "holder"]
  static values = { url: String, heartbeatUrl: String, enabled: Boolean }

  connect() {
    if (!this.enabledValue) return
    this.fields = [...this.element.querySelectorAll("fieldset:not(:disabled), form.button_to button:not(:disabled)")]
    this.claim()
  }

  disconnect() {
    clearInterval(this.timer)
  }

  takeOver() {
    this.claim(true)
  }

  look() {
    this.dialogTarget.close()
  }

  // Also when it's closed with Escape.
  closed() {
    this.bannerTarget.hidden = this.mine
  }

  release() {
    if (this.mine) send("DELETE", this.urlValue, null, { keepalive: true })
  }

  // Back with the browser's Back button: it was let go when they left.
  returned(event) {
    if (event.persisted && this.enabledValue) this.claim()
  }

  async claim(force = false) {
    try {
      const response = await send("POST", this.urlValue, { force })
      if (response.ok) this.apply(await response.json())
    } catch { /* offline: the server still refuses a second verdict */ }
  }

  async heartbeat() {
    try {
      const response = await send("POST", this.heartbeatUrlValue)
      if (!response.ok) return
      const state = await response.json()
      // Nobody has it, for example because another tab of ours let go: take it back.
      if (!state.mine) state.holder ? this.apply(state) : this.claim()
    } catch { /* a blip: try again at the next beat */ }
  }

  apply({ mine, holder }) {
    clearInterval(this.timer)
    this.mine = mine
    const taken = !mine && holder
    this.fields.forEach((field) => { field.disabled = Boolean(taken) })
    if (taken) {
      this.holderTargets.forEach((name) => { name.textContent = holder })
      if (!this.dialogTarget.open) this.dialogTarget.showModal()
    } else {
      this.bannerTarget.hidden = true
      if (this.dialogTarget.open) this.dialogTarget.close()
    }
    if (mine) this.timer = setInterval(() => this.heartbeat(), 30_000)
  }
}
