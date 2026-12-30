import { Controller } from "@hotwired/stimulus"

// Both start once per page load. Turbo swaps the body without loading the page again, so
// connect() runs on every visit.
let posthog
let plausibleStarted = false

const startPosthog = (token, host, recording) =>
  import("posthog-js").then(({ default: client }) => {
    client.init(token, {
      api_host: host,
      defaults: "2026-08-30", // includes a pageview for every Turbo visit
      person_profiles: "identified_only",
      // Report uncaught browser errors and unhandled promise rejections
      capture_exceptions: true,
      // Session replay is switched on in PostHog's project settings. Inputs are masked by default;
      // put class="ph-no-capture" on anything else private. Admin pages list everyone's addresses
      // and birthdays, so they are never recorded. The layout makes Turbo do a full page load
      // between admin and the rest of the site, so this is decided again there.
      disable_session_recording: !recording,
      // Send X-POSTHOG-DISTINCT-ID and X-POSTHOG-SESSION-ID on same-origin requests so
      // posthog-rails links backend events to the browser session
      tracing_headers: [window.location.hostname]
    })
    return client
  })

export default class extends Controller {
  static values = { token: String, host: String, recording: Boolean, plausible: Boolean, person: String, properties: Object, reset: Boolean }

  async connect() {
    if (this.plausibleValue && !plausibleStarted) this.startPlausible()
    // A preview is an old copy of the page, shown while the real one loads.
    if (!this.tokenValue || document.documentElement.hasAttribute("data-turbo-preview")) return
    // Read now: the page may have changed by the time PostHog has loaded.
    const { personValue: person, propertiesValue: properties, resetValue: reset } = this
    posthog ??= startPosthog(this.tokenValue, this.hostValue, this.recordingValue)
    try {
      const client = await posthog
      // Repeat calls with the same id are ignored. Reset once after logging out, so the next visitor starts clean.
      if (person) client.identify(person, properties)
      else if (reset) client.reset()
    } catch { /* blocked or offline: analytics must never break a page */ }
  }

  // Works whether Plausible's own script has loaded yet or not.
  startPlausible() {
    plausibleStarted = true
    const plausible = window.plausible ||= (...args) => { (plausible.q ||= []).push(args) }
    plausible.init ||= (options) => { plausible.o = options || {} }
    plausible.init()
  }
}
