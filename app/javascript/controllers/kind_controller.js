import { Controller } from "@hotwired/stimulus"

// Shows what the link has to be for the kind of project that's picked.
export default class extends Controller {
  static targets = ["pick", "rules"]

  connect() { this.show() } // the browser can restore an earlier pick

  show() {
    this.rulesTargets.forEach((rules) => { rules.hidden = rules.dataset.kind !== this.pickTarget.value })
  }
}
