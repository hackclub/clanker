import { Controller } from "@hotwired/stimulus"

// Hides the sign-up bar while the big sign-up button is on screen, so there's only ever one.
export default class extends Controller {
  static targets = ["button", "bar"]

  connect() {
    this.observer = new IntersectionObserver(([entry]) => { this.barTarget.classList.toggle("away", entry.isIntersecting) })
    this.observer.observe(this.buttonTarget)
  }

  disconnect() {
    this.observer.disconnect()
  }
}
