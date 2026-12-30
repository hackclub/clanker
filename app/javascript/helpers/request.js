export const csrfToken = () => document.querySelector('meta[name="csrf-token"]')?.content ?? ""

// A request to our own server, with the CSRF token Rails wants.
export const send = (method, path, data, options = {}) =>
  fetch(path, { method, headers: { "X-CSRF-Token": csrfToken(), Accept: "application/json" }, body: data && new URLSearchParams(data), ...options })
