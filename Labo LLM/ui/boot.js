"use strict";
/* ---------- demarrage ---------- */
(async function boot() {
  if (document.getElementById("startup")?.dataset.incomplete) return;
  navRender();
  Finder.setup();
  try { S.sys = await api.get("/system"); } catch (e) {
    $("#main").innerHTML = `<div class="empty" style="padding-top:20vh">Le serveur du Labo ne répond pas.<p><button onclick="location.reload()">Réessayer</button></p></div>`; return;
  }
  suites().catch(() => { });
  lastSystem = Date.now();
  $("#offline button").onclick = wake;
  for (const event of ["pageshow","online","hubresume"]) window.addEventListener(event,wake);
  document.addEventListener("visibilitychange",wake);
  poll();
  render();
  document.addEventListener("keydown", e => {
    if (!embedded && e.ctrlKey && !e.shiftKey && /^[1-9]$/.test(e.key)) { const pages = MAIN_NAV; const p = pages[+e.key - 1]; if (p) { e.preventDefault(); go("#/" + p[0]); } }
    if (e.key === "F5" && !$(".modal-bg, dialog[open]")) { e.preventDefault(); S.local = null; render(); }
  });
})();
