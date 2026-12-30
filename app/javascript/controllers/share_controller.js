import { Controller } from "@hotwired/stimulus"

// Sends a link with the phone's own share menu. Browsers without one (like the ones inside some apps) copy it
// instead, and if even that isn't allowed the address gets selected so it can be copied by hand.
export default class extends Controller {
  static targets = ["address", "status"]
  static values = { url: String, text: String }

  async send() {
    if (navigator.share) {
      try {
        await navigator.share({ title: "Clanker", text: this.textValue, url: this.urlValue })
        return this.say("See you on your computer!")
      } catch (error) {
        if (error.name === "AbortError") return // they closed the menu
      }
    }
    this.copy()
  }

  async copy() {
    try {
      await navigator.clipboard.writeText(this.urlValue)
      this.say("Copied! Paste it in a message to yourself.")
    } catch {
      getSelection().selectAllChildren(this.addressTarget)
      this.say("Couldn't copy it. Press and hold the link below instead.")
    }
  }

  say(message) {
    this.statusTarget.textContent = message
  }
}
