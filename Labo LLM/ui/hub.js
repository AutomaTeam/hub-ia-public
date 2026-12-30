/* Navigation commune au Labo intégré et à la web app iPhone. */
const embedded = new URLSearchParams(location.search).get("hub") === "1";
const hubWindow = embedded && window.chrome?.webview;
let hubHidden = false;
if (hubWindow) {
  hubWindow.addEventListener("message", e => {
    if (e.data === "refresh-projects") {
      if (["projects","suivi"].includes(currentPage) && !document.querySelector("dialog[open]")) render();
      return;
    }
    hubHidden = e.data === "hidden";
    if (!hubHidden) { fitViewport(); window.dispatchEvent(new Event("hubresume")); }
  });
  document.addEventListener("keydown", e => {
    const key = e.code.match(/^(?:Digit|Numpad)([0-9])$/);
    if (e.ctrlKey && !e.altKey && e.code==="Tab") {
      e.preventDefault();
      hubWindow.postMessage(e.shiftKey ? "nav:previous" : "nav:next");
    }
    if (e.ctrlKey && !e.shiftKey && !e.altKey && key) {
      e.preventDefault();
      hubWindow.postMessage("nav:" + key[1]);
    }
  });
}
const compact = matchMedia("(max-width:760px), (pointer:coarse) and (max-height:520px)");
document.documentElement.classList.toggle("embedded", embedded);
const paths = {
  dashboard: "M3 3h7v8H3z M14 3h7v5h-7z M3 15h7v6H3z M14 12h7v9h-7z",
  conv: "M21 11a9 8 0 0 1-9 8H8l-5 3 1-6a9 8 0 1 1 17-5Z M8 10h8 M8 14h5",
  catalog: "M17 10a7 7 0 1 1-14 0 7 7 0 1 1 14 0ZM15 15l6 6",
  local: "m12 3 10 5-10 5L2 8zM2 12l10 5 10-5M2 16l10 5 10-5",
  downloads: "M12 3v12m-5-5 5 5 5-5M4 16v5h16v-5",
  tests: "M9 3h6M10 3v7L4 19q-1 2 2 2h12q3 0 2-2l-6-9V3M7 15h10",
  queue: "M2 12h5l3-9 4 18 3-9h5",
  results: "M4 21V10h4v11zm6 0V3h4v18zm6 0V7h4v14z",
  compare: "M3 7h17l-4-4M21 17H4l4 4",
  suites: "M3 6l2 2 4-5M12 6h9M3 16l2 2 4-5M12 16h9",
  playground: "m10 3 2 6 6 2-6 2-2 7-2-7-6-2 6-2zM19 3v4m-2-2h4M19 16v5m-2-2h4",
  settings: "M3 7h5m5 0h8M3 17h10m5 0h3M8 5h5v4H8zM13 15h5v4h-5z",
  expand: "M9 4H4v5m11-5h5v5M4 15v5h5m11-5v5h-5",
  shrink: "M4 9h5V4m6 0v5h5M4 15h5v5m6 0v-5h5",
  more: "M4 6h16M4 12h16M4 18h16",
  up: "M12 20V4m-7 7 7-7 7 7", down: "M12 4v16m-7-7 7 7 7-7",
  clip: "M20 11.5l-8.2 8.2a5 5 0 0 1-7.1-7.1l8.5-8.5a3.3 3.3 0 0 1 4.7 4.7l-8.5 8.5a1.7 1.7 0 0 1-2.4-2.4l7.8-7.8",
  photo: "M3 5h18v15H3zM4 17l5-5 4 4 3-3 5 5M16 9h.1",
  close: "M6 6l12 12M6 18 18 6", arrow: "M4 12h16m-6-6 6 6-6 6"
};
function icon(key) {
  return `<svg aria-hidden="true" class="symbol" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="${paths[key]}"/></svg>`;
}
const shortcuts = {discussions:"Discussions", projects:"Projets", suivi:"Suivi", labo:"Labo"};
Object.assign(paths, {
  discussions:paths.conv, labo:paths.tests, projects:"M3 6V5a2 2 0 0 1 2-2h5l3 3h6a2 2 0 0 1 2 2v10a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2ZM3 10h18",
  suivi:"M4 4h16v16H4z M9 4v16 M15 4v16 M6 8h1 M11 12h2 M17 9h1",
  notes:"M5 3h14v12l-6 6H5z M13 21v-6h6 M8 7h8 M8 11h6",
  plus:"M12 5v14M5 12h14", pin:"m15 3 6 6-4 1-5 6-4-4 6-5z M10 14l-7 7",
  edit:"m4 16 12-12 4 4-12 12H4v-4z M14 6l4 4", clock:"M21 12a9 9 0 1 1-18 0 9 9 0 1 1 18 0 M12 7v5l3 2",
  check:"M5 12l5 5L20 6",calendar:"M4 5h16v15H4z M8 3v4M16 3v4M4 10h16"
});
function mountMobile() {
  const bar = $("#dock"), sheet = $("#more");
  bar.innerHTML = Object.entries(shortcuts).map(([k, label]) =>
    `<a href="#/${k}" data-route="${k}">${icon(k)}${label}</a>`).join("") +
    `<button aria-haspopup="dialog" aria-controls="more">${icon("more")}Plus<i hidden></i></button>`;
  sheet.innerHTML = `<div class="row between"><h2>HUB IA</h2><button aria-label="Fermer">${icon("close")}</button></div>
    <button data-find class="find-button" aria-haspopup="dialog">Rechercher</button>
    <div class="destinations">${MAIN_NAV.filter(([k]) => !shortcuts[k]).map(([k,,title]) =>
      `<a href="#/${k}" data-route="${k}">${icon(k)}<span>${title}</span><b hidden></b></a>`).join("")}</div>`;
  $$("[data-find]").forEach(b => b.innerHTML = icon("catalog") + "Rechercher<kbd>Ctrl K</kbd>");
  $("button",bar).onclick = () => sheet.showModal();
  sheet.onclick = e => { if (e.target.closest("a,button") || e.clientY < sheet.getBoundingClientRect().top) sheet.close(); };
  compact.addEventListener("change", () => { sheet.close(); fitViewport(); });
}
function highlight(page) {
  const route = Workspace.group(page);
  $("#more").close();
  $("#finder").close();
  $$("[data-route]").forEach(a => a.dataset.route === route ? a.setAttribute("aria-current","page") : a.removeAttribute("aria-current"));
  $("#dock button").classList.toggle("selected", !shortcuts[route]);
  document.body.dataset.page = page;
}
function mobileCounts(queue, downloads) {
  for (const [k,v] of Object.entries({queue,downloads})) {
    const badge = $(`#more [data-route="${k}"] b`);
    if (!badge) continue;
    badge.hidden = !v;
    badge.textContent = v;
  }
  $("#dock i").hidden = true;
  $('#dock [data-route="labo"]').classList.toggle("running", !!queue || !!downloads);
}
// Depuis n'importe quelle page du téléphone : Qwen attend un accord, travaille ou vient de finir.
let finVue = null;
function mission(conv = S.conv) {
  S.conv = conv;
  if (embedded) return;
  const ailleurs = currentPage !== "conv", accords = conv?.accords || 0, fil = $('#dock [data-route="discussions"]');
  let bande = $("#mission");
  if (accords && ailleurs) {
    if (!bande) document.body.append(bande = h('<a id="mission" href="#/conv" role="status"><span class="dot warn"></span><span><b>Qwen attend ton accord</b><small></small></span><em>Voir</em></a>'));
    const detail = conv.nom + (accords > 1 ? ` · ${accords} demandes` : "");
    if ($("small",bande).textContent !== detail) $("small",bande).textContent = detail;
  } else bande?.remove();
  if (fil) { fil.classList.toggle("running", !!conv?.occupe); fil.classList.toggle("accord", accords > 0); }
  const fin = conv?.fin || 0;
  if (finVue != null && fin > finVue && ailleurs && !accords) toast(`Qwen a fini · <a href="#/conv">${esc(conv.nom || "Voir la réponse")}</a>`, "good", 7000);
  finVue = fin;
}
// Une app lancée depuis l'écran d'accueil utilise tout le cadre iOS.
// La hauteur visible peut rester réduite après une reprise ou la fermeture du clavier.
const homeApp = navigator.standalone || matchMedia("(display-mode: standalone)").matches;
const iosPhone = /iPhone|iPod/.test(navigator.userAgent);
document.documentElement.classList.toggle("ios-home", Boolean(homeApp && iosPhone));
function fitViewport() {
  const vv = window.visualViewport, root = document.documentElement;
  if (!vv || vv.scale > 1.05) return;
  const fil = document.querySelector("#cv-fil, #p-chat");
  const bottom = fil && fil.scrollHeight - fil.scrollTop - fil.clientHeight < 70;
  const field = document.activeElement;
  const editing = field?.matches("textarea, input:not([type=button],[type=submit],[type=checkbox],[type=radio],[type=range],[type=file])") || field?.isContentEditable;
  const keyboard = compact.matches && editing && innerHeight - vv.height > 100;
  root.classList.toggle("typing", Boolean(keyboard));
  if (keyboard) {
    root.style.setProperty("--screen", Math.round(vv.height) + "px");
    root.style.setProperty("--offset", Math.max(0, Math.round(vv.offsetTop)) + "px");
  } else {
    root.style.removeProperty("--screen");
    root.style.removeProperty("--offset");
  }
  if (bottom) requestAnimationFrame(() => { fil.scrollTop = fil.scrollHeight; });
}
let viewportFrame, settleViewport;
function scheduleViewport() {
  cancelAnimationFrame(viewportFrame);
  viewportFrame = requestAnimationFrame(fitViewport);
}
function restoreViewport() {
  scheduleViewport();
  clearTimeout(settleViewport);
  settleViewport = setTimeout(fitViewport, 350);
}
window.visualViewport?.addEventListener("resize", scheduleViewport);
window.visualViewport?.addEventListener("scroll", scheduleViewport);
window.addEventListener("resize", scheduleViewport);
for (const event of ["pageshow","orientationchange","focusin","focusout"]) {
  window.addEventListener(event, restoreViewport);
}
document.addEventListener("visibilitychange", restoreViewport);
fitViewport();

function phoneSettings(el) {
  const installed = navigator.standalone || matchMedia("(display-mode: standalone)").matches;
  el.innerHTML = `<div class="head"><h1>Mon iPhone</h1></div>
    <div class="card stack"><h2>${installed ? "Plein écran activé" : "Ouvrir HUB IA en plein écran"}</h2>
      ${installed ? "L’application est ouverte depuis son icône." : `<ol class="guide"><li>Dans Safari, touche <b>Partager</b>.</li><li>Choisis <b>Sur l’écran d’accueil</b> et active « Ouvrir comme app web » si proposé.</li><li>Touche <b>Ajouter</b>, puis lance HUB IA depuis son icône.</li></ol>`}
      <p class="muted">Garde Tailscale connecté. Si le code est redemandé, retrouve-le sur le PC dans Applis &amp; réglages.</p></div>
    <div class="card stack"><h2>Accès au PC</h2>
      <span class="good">Connecté au Labo LLM</span>
      <p>Conversations Qwen ${S.sys.settings.remote_chat ? "autorisées" : "désactivées sur ce PC"}.</p>
      <p class="muted">Les autorisations, les clés d’accès et les réglages du serveur se gèrent depuis le Hub sur le PC.</p></div>`;
}
