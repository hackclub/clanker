import { Controller } from "@hotwired/stimulus"
import { csrfToken } from "helpers/request"

const LONGEST = 8 * 60 // seconds, which stays under the size limit at BITRATE
const BITRATE = 1_200_000
// MP4 plays everywhere, so it's used when the browser can make it.
const FORMATS = ["video/mp4;codecs=avc1.42E01F,mp4a.40.2", "video/webm;codecs=vp9,opus", "video/webm"]

// The screen recording: made here or picked from a file, then uploaded right away.
// Dispatches recorder:busy and recorder:idle, so nothing is decided or left halfway.
export default class extends Controller {
  static targets = ["start", "stop", "mic", "file", "player", "status"]
  static values = { url: String, video: String, max: Number }

  connect() {
    this.format = window.MediaRecorder && FORMATS.find((type) => MediaRecorder.isTypeSupported(type))
    if (this.format && navigator.mediaDevices?.getDisplayMedia) return
    this.startTarget.hidden = this.micTarget.parentElement.hidden = true
    this.say("This browser can't record the screen, so upload a video.")
  }

  disconnect() {
    this.finish()
    this.cleanUp()
  }

  async start() {
    this.setBusy(true)
    this.streams = []
    try {
      // This page has private notes, so the browser is asked not to offer it.
      const screen = await navigator.mediaDevices.getDisplayMedia({ video: { frameRate: { max: 20 }, width: { max: 1920 }, height: { max: 1080 } }, audio: true, selfBrowserSurface: "exclude" })
      this.streams.push(screen)
      if (this.micTarget.checked && !(await this.addMicrophone())) return
      this.record(screen)
    } catch (error) {
      this.cleanUp()
      this.setBusy(false)
      this.say(error.name === "NotAllowedError" ? "Nothing was shared, so nothing was recorded." : "Couldn't record the screen. Try again, or upload a video.")
    }
  }

  finish() {
    if (this.media && this.media.state !== "inactive") this.media.stop()
  }

  pick() {
    const [video] = this.fileTarget.files
    if (video) this.save(video)
    this.fileTarget.value = ""
  }

  retry() {
    if (!this.busy && this.unsaved) this.save(this.unsaved)
  }

  async addMicrophone() {
    this.say("Waiting for the microphone. Allow it if the browser asks.")
    try {
      this.streams.push(await navigator.mediaDevices.getUserMedia({ audio: true }))
      return true
    } catch {
      this.cleanUp()
      this.setBusy(false)
      this.say("The browser didn't allow the microphone. Allow it, or untick \"With my voice\".")
      return false
    }
  }

  record(screen) {
    const tracks = [...screen.getVideoTracks(), ...this.mixedSound()]
    const media = this.media = new MediaRecorder(new MediaStream(tracks), { mimeType: this.format, videoBitsPerSecond: BITRATE, audioBitsPerSecond: 64_000 })
    const parts = []
    media.addEventListener("dataavailable", (event) => { if (event.data.size) parts.push(event.data) })
    media.addEventListener("stop", () => {
      this.cleanUp()
      const type = this.format.split(";")[0]
      if (parts.length) return this.save(new File(parts, `review.${type.split("/")[1]}`, { type }))
      this.setBusy(false)
      this.say("Nothing was recorded. Try again.")
    })
    screen.getVideoTracks()[0].addEventListener("ended", () => this.finish()) // the browser's own "Stop sharing"
    media.start(1000)
    this.began = Date.now()
    this.timer = setInterval(() => this.tick(), 1000)
    this.tick()
    this.startTarget.hidden = true
    this.stopTarget.hidden = false
  }

  // A recording keeps one audio track, so the tab's sound and the voice are mixed.
  mixedSound() {
    const heard = this.streams.filter((stream) => stream.getAudioTracks().length)
    if (!heard.length) return []
    this.audio = new AudioContext()
    const mix = this.audio.createMediaStreamDestination()
    heard.forEach((stream) => this.audio.createMediaStreamSource(stream).connect(mix))
    return mix.stream.getAudioTracks()
  }

  tick() {
    const seconds = Math.floor((Date.now() - this.began) / 1000)
    this.say(`Recording: ${Math.floor(seconds / 60)}:${String(seconds % 60).padStart(2, "0")}`)
    if (seconds >= LONGEST) this.finish()
  }

  cleanUp() {
    clearInterval(this.timer)
    this.streams?.forEach((stream) => stream.getTracks().forEach((track) => track.stop()))
    this.audio?.close()
    this.streams = this.audio = null
    this.stopTarget.hidden = true
    this.startTarget.hidden = !this.format
  }

  async save(video) {
    this.setBusy(true)
    const problem = video.size > this.maxValue ? `That video is over ${this.maxValue / 1024 / 1024} MB. Make it shorter or smaller.` : await this.upload(video)
    this.setBusy(false)
    this.unsaved = problem ? video : null
    if (problem) {
      this.say(problem)
      this.offerRetry(video)
    } else {
      this.show(`${this.videoValue}?v=${Date.now()}`)
      this.startTarget.textContent = "Record again"
      this.say("Saved. The maker gets it with your verdict.")
    }
  }

  upload(video) {
    return new Promise((done) => {
      const request = new XMLHttpRequest() // fetch can't tell how far an upload is
      const data = new FormData()
      data.append("recording", video)
      request.open("POST", this.urlValue)
      request.setRequestHeader("X-CSRF-Token", csrfToken())
      request.upload.addEventListener("progress", (event) => {
        if (event.lengthComputable) this.say(event.loaded < event.total ? `Uploading: ${Math.floor(event.loaded * 100 / event.total)}%` : "Saving...")
      })
      request.addEventListener("loadend", () => {
        if (request.status === 204) return done("")
        const reason = request.getResponseHeader("content-type")?.startsWith("text/plain") && request.responseText
        done(reason || "Couldn't upload it. Check your connection.")
      })
      request.send(data)
    })
  }

  show(src) {
    const video = Object.assign(document.createElement("video"), { src, controls: true, className: "recording" })
    this.playerTarget.replaceChildren(video)
  }

  // Keep what they recorded: they can try again, or save it and upload it later.
  offerRetry(video) {
    const row = document.createElement("p")
    const again = Object.assign(document.createElement("button"), { type: "button", className: "btn", textContent: "Try again" })
    again.dataset.action = "recorder#retry"
    const link = Object.assign(document.createElement("a"), { href: URL.createObjectURL(video), download: video.name, textContent: "Download the video" })
    row.append(again, " ", link)
    this.playerTarget.replaceChildren(row)
  }

  setBusy(busy) {
    this.busy = busy
    this.startTarget.disabled = this.fileTarget.disabled = this.micTarget.disabled = busy
    this.dispatch(busy ? "busy" : "idle")
  }

  say(text) {
    this.statusTarget.textContent = text
  }
}
