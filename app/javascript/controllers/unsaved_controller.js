import { Controller } from "@hotwired/stimulus"

// Asks before losing something typed, or a recording that isn't uploaded yet.
export default class extends Controller {
  static targets = ["form"]

  typed({ target }) {
    if (this.guards(target)) this.dirty = true
  }

  // Not when the confirm window stopped it: then nothing has been sent yet.
  sent(event) {
    if (!event.defaultPrevented && this.guards(event.target)) this.dirty = false
  }

  busy() { this.recording = true }
  idle() { this.recording = false }

  leave(event) {
    if (this.dirty || this.recording) event.preventDefault()
  }

  guards(element) {
    return this.formTargets.some((form) => form.contains(element))
  }
}
