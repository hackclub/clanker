import { Controller } from "@hotwired/stimulus"
import { send } from "helpers/request"

// Approving and sending back first show the message that goes out. The server writes the
// preview, and refuses here for the same reasons it would refuse the verdict.
export default class extends Controller {
  static targets = ["dialog", "title", "body", "confirm"]
  static values = { previewUrl: String }

  async ask(event) {
    const { target: form, submitter: button } = event
    const decision = button?.dataset.decision
    if (!decision || this.confirmed) return
    event.preventDefault()
    this.confirmTarget.hidden = true
    if (this.recording) {
      this.titleTarget.textContent = "Your recording isn't done"
      this.say("Stop it, or wait until it's uploaded, and try again.")
      this.dialogTarget.showModal()
      return
    }

    const mine = this.waiting = { form, button }
    const forGood = decision === "send_back" && form.querySelector('[name="for_good"]')?.checked
    this.titleTarget.textContent = decision === "approve" ? "Approve and send this?" : forGood ? "Reject for good and send this?" : "Send back with this message?"
    this.confirmTarget.textContent = decision === "approve" ? "Approve" : forGood ? "Reject for good" : "Send back"
    this.say("Writing the message...")
    this.dialogTarget.showModal()
    const data = new URLSearchParams(new FormData(form))
    data.set("decision", decision)
    try {
      const response = await send("POST", this.previewUrlValue, data)
      const text = await response.text()
      if (this.waiting !== mine) return
      if (response.ok) {
        this.bodyTarget.innerHTML = text
        this.confirmTarget.hidden = false
        this.confirmTarget.focus()
      } else if (response.status === 422 && response.headers.get("content-type")?.startsWith("text/plain")) {
        this.titleTarget.textContent = "Not yet"
        this.say(text)
      } else throw new Error(response.status)
    } catch {
      if (this.waiting === mine) this.say("Couldn't load the message. Check your connection and try again.")
    }
  }

  confirm() {
    if (!this.waiting) return
    const { form, button } = this.waiting
    this.confirmed = true
    this.confirmTarget.disabled = true
    form.requestSubmit(button)
  }

  // On the drafts page this page stays open, so a lost connection has to be possible to recover from.
  failed({ detail }) {
    if (detail.success || !this.waiting) return
    this.confirmed = this.confirmTarget.disabled = false
    this.say("That didn't go through. Check your connection and try again.")
  }

  cancel() {
    this.dialogTarget.close()
  }

  // Also stops the video.
  closed() {
    this.waiting = null
    this.bodyTarget.replaceChildren()
  }

  // Back from the next page with the browser's Back button: ask again.
  reset() {
    this.confirmed = false
    this.confirmTarget.disabled = false
    if (this.dialogTarget.open) this.dialogTarget.close()
  }

  busy() { this.recording = true }
  idle() { this.recording = false }

  say(text) {
    const line = document.createElement("p")
    line.textContent = text
    this.bodyTarget.replaceChildren(line)
  }
}
