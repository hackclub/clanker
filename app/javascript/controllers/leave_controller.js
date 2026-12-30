import { Controller } from "@hotwired/stimulus"

// The window that says what's next, then goes there by itself. Pressing the button goes right away, and closing the
// window stays here. Both stop the countdown: starting the login twice would break it.
export default class extends Controller {
  static targets = ["link"]
  static values = { seconds: Number }

  connect() {
    // They pressed Back over there. Sending them off again would trap them.
    if (performance.getEntriesByType("navigation")[0]?.type === "back_forward") return this.element.remove()
    this.returned = (event) => { if (event.persisted) this.element.remove() }
    addEventListener("pageshow", this.returned)

    if (this.element.showModal) {
      this.element.removeAttribute("open") // close() would count as them closing it
      this.element.showModal()
    }
    this.element.classList.add("counting")
    this.timer = setTimeout(() => location.assign(this.linkTarget.href), this.secondsValue * 1000)
  }

  disconnect() {
    removeEventListener("pageshow", this.returned)
    this.stop()
  }

  stop() {
    clearTimeout(this.timer)
  }
}
