// The review page: tabs, panels that load late, notes and checklist that save themselves,
// and the claim that keeps two people from reviewing the same project.
(() => {
  const page = document.getElementById("review");
  if (!page) return;
  const url = page.dataset.url;
  const token = document.querySelector('meta[name="csrf-token"]')?.content ?? "";
  const send = (method, path, data, options = {}) =>
    fetch(path, { method, headers: { "X-CSRF-Token": token, Accept: "application/json" }, body: data && new URLSearchParams(data), ...options });

  // Tabs. Without JavaScript everything is simply shown one after another.
  const tabs = [...page.querySelectorAll('[role="tab"]')];
  const openTab = (tab) => tabs.forEach((other) => {
    other.setAttribute("aria-selected", other === tab);
    document.getElementById(other.getAttribute("aria-controls")).hidden = other !== tab;
  });
  tabs.forEach((tab) => tab.addEventListener("click", () => openTab(tab)));
  page.querySelector(".tabs").hidden = false;
  // After a refusal, or for the final check, the form is what matters.
  const formFirst = document.querySelector('.flash[role="alert"]') || document.querySelector('form[action$="/pay"]');
  openTab(formFirst ? tabs.at(-1) : tabs[0]);

  page.querySelectorAll("[data-panel]").forEach(async (panel) => {
    try {
      const response = await fetch(panel.dataset.panel);
      if (!response.ok) throw new Error(response.status);
      panel.innerHTML = await response.text();
    } catch {
      panel.innerHTML = '<p class="dim">Couldn\'t load this. Reload the page to try again.</p>';
    }
  });

  page.querySelector("[data-demo]")?.addEventListener("click", (event) => {
    const frame = document.createElement("iframe");
    frame.className = "demo-frame";
    frame.title = "Demo";
    frame.sandbox = "allow-scripts allow-same-origin allow-popups allow-forms allow-pointer-lock";
    frame.src = event.currentTarget.dataset.demo;
    event.currentTarget.parentElement.replaceWith(frame);
  });

  // Saves by itself, and says so next to the field.
  const save = async (status, path, data) => {
    status.textContent = "Saving...";
    const ok = await send("PUT", path, data, { keepalive: true }).then((response) => response.ok, () => false);
    status.textContent = ok ? "Saved." : "Couldn't save. Check your connection and try again.";
  };
  page.querySelectorAll("[data-note]").forEach((note) => {
    note.addEventListener("change", () => save(note.parentElement.querySelector('[role="status"]'), note.dataset.note, { note: note.value }));
  });
  const checklist = document.getElementById("checklist");
  checklist.addEventListener("change", () => {
    const items = [...checklist.querySelectorAll("input:checked")].map((box) => ["items[]", box.value]);
    save(checklist.querySelector('[role="status"]'), checklist.dataset.url, items);
  });

  // Ask before losing something typed.
  let dirty = false;
  page.querySelectorAll("form[data-guard]").forEach((form) => {
    form.addEventListener("input", () => { dirty = true; });
    form.addEventListener("submit", () => { dirty = false; });
  });
  window.addEventListener("beforeunload", (event) => { if (dirty) event.preventDefault(); });

  // Claims.
  if (page.dataset.claim !== "true") return;
  const dialog = document.getElementById("claimed");
  const banner = document.getElementById("read-only");
  const fields = [...page.querySelectorAll("fieldset:not(:disabled), form.button_to button:not(:disabled)")];
  let timer;
  let mine = false;

  const apply = (state) => {
    clearInterval(timer);
    mine = state.mine;
    const taken = !mine && state.holder;
    fields.forEach((field) => { field.disabled = Boolean(taken); });
    if (taken) {
      page.querySelectorAll("[data-holder]").forEach((name) => { name.textContent = state.holder; });
      if (!dialog.open) dialog.showModal();
    } else {
      banner.hidden = true;
      if (dialog.open) dialog.close();
    }
    if (mine) timer = setInterval(heartbeat, 30_000);
  };
  const claim = async (force = false) => {
    try {
      const response = await send("POST", `${url}/claim`, { force });
      if (response.ok) apply(await response.json());
    } catch { /* offline: the server still refuses a second verdict */ }
  };
  const heartbeat = async () => {
    try {
      const response = await send("POST", `${url}/heartbeat`);
      if (!response.ok) return;
      const state = await response.json();
      // Nobody has it, for example because another tab of ours let go: take it back.
      if (!state.mine) state.holder ? apply(state) : claim();
    } catch { /* a blip: try again at the next beat */ }
  };
  page.querySelectorAll("[data-take-over]").forEach((button) => button.addEventListener("click", () => claim(true)));
  // Also when it's closed with Escape.
  dialog.addEventListener("close", () => { banner.hidden = mine; });
  dialog.querySelector("[data-look]").addEventListener("click", () => dialog.close());
  window.addEventListener("pagehide", () => { if (mine) send("DELETE", `${url}/claim`, null, { keepalive: true }); });
  window.addEventListener("pageshow", (event) => { if (event.persisted) claim(); });
  claim();
})();
