import { Controller } from "@hotwired/stimulus"

// Without JavaScript the tabs stay hidden and everything is shown one after another.
export default class extends Controller {
  static targets = ["list", "tab", "panel"]
  static values = { index: Number }

  connect() {
    this.listTarget.hidden = false
  }

  open({ currentTarget }) {
    this.indexValue = this.tabTargets.indexOf(currentTarget)
  }

  indexValueChanged(index) {
    this.tabTargets.forEach((tab, i) => tab.setAttribute("aria-selected", i === index))
    this.panelTargets.forEach((panel, i) => { panel.hidden = i !== index })
  }
}
