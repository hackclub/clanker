import { Controller } from "@hotwired/stimulus"
import { send } from "helpers/request"

// Saves the fields inside it whenever one changes, and says so next to them.
export default class extends Controller {
  static targets = ["status"]
  static values = { url: String }

  async save() {
    this.statusTarget.textContent = "Saving..."
    const fields = [...this.element.querySelectorAll("[name]")].filter((field) => field.type !== "checkbox" || field.checked)
    const data = fields.map((field) => [field.name, field.value])
    // keepalive: also finishes when they leave the page right after typing
    const ok = await send("PUT", this.urlValue, data, { keepalive: true }).then((response) => response.ok, () => false)
    this.statusTarget.textContent = ok ? "Saved." : "Couldn't save. Check your connection and try again."
  }
}
