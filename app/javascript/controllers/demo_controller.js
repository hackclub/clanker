import { Controller } from "@hotwired/stimulus"

// Someone else's site is only loaded when asked for: swaps in the frame waiting in the <template>.
export default class extends Controller {
  static targets = ["template"]

  load() {
    this.element.replaceChildren(this.templateTarget.content.cloneNode(true))
  }
}
