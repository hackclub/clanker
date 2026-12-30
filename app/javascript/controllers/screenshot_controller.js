import { Controller } from "@hotwired/stimulus"

const MB = 1024 * 1024

// Says right away when a picture can't be used, and unpicks it so the rest of the form still saves.
export default class extends Controller {
  static targets = ["input", "problem"]
  static values = { max: Number, types: Array }

  check() {
    const file = this.inputTarget.files[0]
    const problem = file ? this.problemWith(file) : ""
    this.problemTarget.textContent = problem
    if (problem) this.inputTarget.value = ""
  }

  problemWith({ size, type }) {
    if (type && !this.typesValue.includes(type)) return "We can't use that kind of file. Pick a PNG, JPEG or WebP picture."
    if (size <= this.maxValue) return ""
    // Rounded up, so it never says 5.0 MB is over 5 MB.
    return `That picture is ${Math.ceil(size / MB * 10) / 10} MB, and the limit is ${this.maxValue / MB} MB. Pick a smaller one, or crop it.`
  }
}
