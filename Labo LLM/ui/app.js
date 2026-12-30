/* Labo LLM — interface. Une page par onglet, rafraichissement en direct via /api/live. */
"use strict";
const $ = (s, el = document) => el.querySelector(s);
const $$ = (s, el = document) => [...el.querySelectorAll(s)];
const esc = s => String(s ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const h = (html) => { const t = document.createElement("template"); t.innerHTML = html.trim(); return t.content.firstElementChild; };
// N'écrire que ce qui change : la sélection, le défilement et les boutons restent en place.
const setHTML = (el, html) => { if (!el || el._last === html) return; el.innerHTML = html; el._last = html; };

/* ---------- formats ---------- */
const F = {
  gb: b => b == null ? "—" : F.g(b / 2 ** 30),
  g: v => v == null ? "—" : v.toLocaleString("fr-FR", { minimumFractionDigits: v >= 100 ? 0 : 1, maximumFractionDigits: v >= 100 ? 0 : 1 }) + " Go",
  n: (v, d = 1) => v == null || isNaN(v) ? "—" : Number(v).toLocaleString("fr-FR", { maximumFractionDigits: d, minimumFractionDigits: 0 }),
  big: v => v == null ? "—" : v >= 1e6 ? (v / 1e6).toFixed(1).replace(".", ",") + " M" : v >= 1e3 ? (v / 1e3).toFixed(1).replace(".", ",") + " k" : String(v),
  params: (p, a) => p == null ? "—" : (p >= 1 ? F.n(p, p >= 10 ? 0 : 1) + " Md" : F.n(p * 1000, 0) + " M") + (a ? ` (${F.n(a, 1)} actifs)` : ""),
  tps: v => v == null ? "—" : F.n(v, v >= 100 ? 0 : 1) + " j/s",
  ms: s => s == null ? "—" : s < 1 ? Math.round(s * 1000) + " ms" : F.n(s, 2) + " s",
  dur: s => { if (s == null) return "—"; s = Math.round(s); if (s < 60) return s + " s"; const m = Math.floor(s / 60); if (m < 60) return m + " min " + String(s % 60).padStart(2, "0"); return Math.floor(m / 60) + " h " + String(m % 60).padStart(2, "0"); },
  date: t => t ? new Date(t * 1000).toLocaleString("fr-FR", { day: "2-digit", month: "2-digit", hour: "2-digit", minute: "2-digit" }) : "—",
  ago: iso => { if (!iso) return "—"; const d = (Date.now() - new Date(iso).getTime()) / 86400000; return d < 1 ? "aujourd'hui" : d < 2 ? "hier" : d < 30 ? `il y a ${Math.floor(d)} j` : d < 365 ? `il y a ${Math.floor(d / 30)} mois` : `il y a ${Math.floor(d / 365)} an${d >= 730 ? "s" : ""}`; },
  ctx: c => c == null ? "—" : c >= 1024 ? Math.round(c / 1024) + "k" : String(c),
  score: v => v == null ? "—" : F.n(v, 1),
};
const scoreColor = (v, a = 1) => v == null ? "var(--dim)" : `hsla(${Math.max(0, Math.min(120, v * 1.25 - 5))},48%,62%,${a})`;
const scoreCell = v => v == null ? `<span class="dim">—</span>` : `<span class="cell-score" style="background:${scoreColor(v, .16)};color:${scoreColor(v)}">${F.score(v)}</span>`;
const scoreBar = v => `<div class="scorebar"><div class="t"><i style="width:${v || 0}%;background:${scoreColor(v)}"></i></div><b class="num" style="color:${scoreColor(v)}">${F.score(v)}</b></div>`;
const fitPill = f => !f ? `<span class="pill">taille inconnue</span>` :
  `<span class="pill ${f.level === "gpu" ? "good" : f.level === "mixte" ? "warn" : "bad"}" title="Estimation à partir de la taille du fichier, de la VRAM et de la RAM">${f.level === "gpu" ? "●" : f.level === "mixte" ? "◐" : "○"} ${esc(f.label)}${f.est_tg ? ` · ~${F.n(f.est_tg, 0)} j/s` : ""}</span>`;
const statusPill = s => `<span class="pill ${{ "terminé": "good", "erreur": "bad", "annulé": "", "interrompu": "warn", "en cours": "acc", "en attente": "" }[s] ?? ""}">${esc(s)}</span>`;

/* ---------- API ---------- */
const api = {
  async req(method, path, body) {
    // Seules les lectures ont un délai. Un envoi ou un test ne doit jamais être rejoué.
    if (method !== "GET") actionUntil = Date.now() + 120000;   // suivre l'effet d'une commande de près
    const ms = method !== "GET" ? 0 : /^\/(live|conv\/state)/.test(path) ? 8000 : path.startsWith("/hf/") ? 90000 : 30000;
    const controller = new AbortController();
    const timeout = ms && setTimeout(() => controller.abort(), ms);
    try {
      const r = await fetch("/api" + path, { method, signal:controller.signal, headers: body ? { "Content-Type": "application/json" } : {}, body: body ? JSON.stringify(body) : undefined });
      const d = await r.json().catch(() => null);
      if (r.status === 401 && d?.login) { location.reload(); throw new Error("Connexion requise"); }
      if (!r.ok) throw new Error(d?.error || r.statusText || "Le PC ne répond pas.");
      if (d == null) throw new Error("Réponse incomplète du PC.");
      return d;
    } catch (e) {
      if (controller.signal.aborted) throw new Error("Le PC met trop de temps à répondre.");
      throw e;
    } finally {
      clearTimeout(timeout);
      if (method !== "GET" && ON_DEMAND.includes(currentPage)) wake();
    }
  },
  get: p => api.req("GET", p), post: (p, b) => api.req("POST", p, b || {}), del: p => api.req("DELETE", p),
};

/* ---------- toasts et dialogues ---------- */
function toast(msg, kind = "", ms = 4500) {
  const t = h(`<div class="toast ${kind}">${msg}</div>`);
  $("#toasts").appendChild(t);
  setTimeout(() => { t.style.opacity = "0"; t.style.transition = "opacity .3s"; setTimeout(() => t.remove(), 300); }, ms);
}
const fail = e => toast("⚠ " + esc(e.message || e), "bad", 7000);
function modal({ title, body, buttons = [{ label: "Fermer", value: null }], wide = false, onOpen }) {
  return new Promise(res => {
    const bg = h(`<dialog class="modal-bg" aria-labelledby="modal-heading"><div class="modal ${wide ? "wide" : ""}"><h2 id="modal-heading">${title}</h2><div class="mbody"></div><div class="row end" style="margin-top:18px"></div></div></dialog>`);
    const mb = $(".mbody", bg);
    if (typeof body === "string") mb.innerHTML = body; else if (body) mb.appendChild(body);
    const close = v => { bg.close(); bg.remove(); res(v); };
    buttons.forEach(b => { const btn = h(`<button class="${b.kind || ""}">${b.label}</button>`); btn.onclick = () => close(typeof b.value === "function" ? b.value(bg) : b.value); $(".row.end", bg).appendChild(btn); });
    bg.oncancel = e => { e.preventDefault(); close(null); };
    bg.onclick = e => { if (e.target === bg) close(null); };
    document.body.appendChild(bg);
    bg.showModal();
    onOpen && onOpen(bg);
  });
}
const confirmDlg = (title, text, ok = "Confirmer", danger = false) =>
  modal({ title, body: `<p>${text}</p>`, buttons: [{ label: "Annuler", value: false }, { label: ok, kind: danger ? "danger" : "primary", value: true }] });

/* ---------- etat partage + direct ---------- */
const S = { sys: null, samples: [], logs: [], runner: { current: null, queue: [] }, engine: {}, downloads: [], suites: [], local: null,
  lastT: 0, lastLog: 0, online: true, listeners: new Set(), prevRun: null, prevDl: {} };
function invokeLive(fn) {
  try { Promise.resolve(fn()).catch(console.error); } catch (e) { console.error(e); }
}
const onLive = fn => { S.listeners.add(fn); invokeLive(fn); };
let liveTimer, polling = false, missed = 0, lastSystem = 0, actionUntil = 0;
const ON_DEMAND = ["downloads","local","playground"];   // suivies chaque seconde seulement si quelque chose avance
function wake() {
  if (document.hidden || hubHidden || !S.sys) return;
  CV.tick?.();
  if (polling) return;
  clearTimeout(liveTimer);
  liveTimer = setTimeout(poll, 80);
}
async function refreshSystem() {
  if (Date.now() - lastSystem < 15000) return;
  lastSystem = Date.now();
  try { S.sys = await api.get("/system"); } catch { lastSystem = 0; }
}
function connection(online) {
  $("#offline").hidden = online;
  const badge = $(".live-link");
  if (badge && badge.dataset.online !== String(online)) {
    badge.dataset.online = String(online);
    badge.classList.toggle("off", !online);
    badge.innerHTML = online ? '<span class="dot good"></span>En direct' : '<span class="dot warn"></span>Hors ligne';
    badge.setAttribute("aria-label", online ? "En direct · Voir l’activité" : "Hors ligne");
  }
}
async function poll() {
  if (polling || hubHidden || document.hidden) return;
  polling = true;
  try {
    const d = await api.get(`/live?t=${S.lastT}&log=${S.lastLog}&hub=${embedded ? 1 : 0}`);
    if (missed) { lastSystem = 0; S.local = null; }
    missed = 0;
    refreshSystem();
    mission(d.conv);
    if (d.samples.length) { S.samples.push(...d.samples); S.lastT = d.samples[d.samples.length - 1].t; if (S.samples.length > 900) S.samples.splice(0, S.samples.length - 900); }
    if (d.logs.length) { S.logs.push(...d.logs); S.lastLog = d.logs[d.logs.length - 1].id; if (S.logs.length > 500) S.logs.splice(0, S.logs.length - 500); }
    const cur = d.runner.current?.run_id ?? null;
    if (S.prevRun != null && cur !== S.prevRun) runFinished(S.prevRun);
    S.prevRun = cur;
    d.downloads.forEach(x => { const p = S.prevDl[x.id]; if (p && p !== x.status && x.status === "terminé") { toast(`✔ Modèle installé : <b>${esc(x.name)}</b>`, "good", 8000); S.local = null; }
      if (p && p !== x.status && x.status === "erreur") toast(`Téléchargement en erreur : ${esc(x.error)}`, "bad", 9000); S.prevDl[x.id] = x.status; });
    if (S.tuner?.status === "en cours" && d.tuner && d.tuner.status !== "en cours") {
      toast(d.tuner.status === "terminé" ? `✔ Réglage du serveur enregistré pour <b>${esc(d.tuner.model)}</b> : ${esc(d.tuner.best?.libelle || "")}` : `Réglage du serveur ${esc(d.tuner.status)} : ${esc(d.tuner.error || "")}`,
        d.tuner.status === "terminé" ? "good" : "bad", 10000);
      S.local = null;
    }
    Object.assign(S, { runner: d.runner, engine: d.engine, downloads: d.downloads, tuner: d.tuner, online: true });
    if (!embedded && !S.sys.remote?.me && d.goto != null) { const h = "#/" + d.goto; if (location.hash !== h) location.hash = h; else render(); }
  } catch { S.online = false; missed++; }
  try {
    connection(S.online);
    sidebar();
    if (S.online) S.listeners.forEach(invokeLive);
  } finally {
    polling = false;
    const active = S.runner.current || S.tuner?.status === "en cours" || S.downloads.some(d => ["en cours", "vérification"].includes(d.status));
    const delay = missed ? Math.min(12000, 1000 * 2 ** Math.min(4,missed)) :
      active || ["dashboard","queue"].includes(currentPage) ||
      (Date.now() < actionUntil && ON_DEMAND.includes(currentPage)) ? 1000 : 4000;
    clearTimeout(liveTimer);
    liveTimer = setTimeout(poll,delay);
  }
}
async function runFinished(id) {
  try {
    const r = await api.get("/runs/" + id);
    const sc = r.summary?.score;
    if (currentPage === "dashboard" && !document.querySelector("dialog[open], .modal-bg")) render();
    toast(`${r.status === "terminé" ? "✔" : "■"} Exécution #${id} ${esc(r.status)} : <b>${esc(r.model_name)}</b>${sc != null ? ` — score <b>${F.score(sc)}</b>/100` : ""} <a href="#/run/${id}">voir</a>`,
      r.status === "terminé" ? "good" : r.status === "erreur" ? "bad" : "", 9000);
  } catch (e) { }
}
const last = () => S.samples[S.samples.length - 1] || {};

/* ---------- navigation ---------- */
const LAB_NAV = [
  ["dashboard", "◈", "Tableau de bord"], ["sep", "Modèles"], ["catalog", "🔎", "Catalogue Hugging Face"], ["local", "🗄", "Mes modèles"],
  ["downloads", "⬇", "Téléchargements"], ["sep", "Tests"], ["tests", "▶", "Lancer des tests"], ["queue", "⏱", "En cours"],
  ["results", "🏆", "Résultats"], ["compare", "⚖", "Comparer"], ["suites", "🧪", "Suites de tests"], ["sep", "Outils"],
  ["playground", "💬", "Bac à sable"],
];
const MAIN_NAV = [["discussions","","Discussions"],["projects","","Projets"],["suivi","","Suivi"],["labo","","Labo"],["settings","","Réglages"]];
const NAV = [...MAIN_NAV,...LAB_NAV,["conv","","Conversation en cours"]];
function navRender() {
  mountMobile();
  Workspace.nav();
}
function sidebar() {
  const s = last(), vt = s.vram_total || S.sys?.machine?.vram_total || 8;
  const cur = S.runner.current, q = S.runner.queue?.length || 0;
  const dls = S.downloads.filter(d => ["en cours", "en attente", "vérification"].includes(d.status)).length;
  mobileCounts((cur ? 1 : 0) + q, dls);
  const labBadge = $("#b-labo"), count = (cur ? 1 : 0) + q + dls;
  if (labBadge) { labBadge.hidden = !count; labBadge.textContent = count; }
  const bq = $("#b-queue"), bd = $("#b-downloads");
  if (bq) { bq.style.display = cur || q ? "" : "none"; bq.textContent = (cur ? 1 : 0) + q; }
  if (bd) { bd.style.display = dls ? "" : "none"; bd.textContent = dls; }
  const hub = S.sys?.hub?.running;
  if (compact.matches) return;
  if (document.body.dataset.section !== "labo") {
    setHTML($("#sidefoot"), `<div class="ws-status"><span class="dot ${S.online && hub ? "good" : "warn"}"></span>${!S.online ? "Hors ligne" : hub ? "Serveur actif" : "Serveur au repos"}</div>`);
    return;
  }
  setHTML($("#sidefoot"), `
    <div class="mini"><span>VRAM</span><div class="bar"><i style="width:${(s.vram_used || 0) / vt * 100}%;background:${(s.vram_used || 0) / vt > .92 ? "var(--warn)" : "var(--accent)"}"></i></div><span class="v">${F.n(s.vram_used, 1)}/${F.n(vt, 0)}</span></div>
    <div class="mini"><span>GPU</span><div class="bar"><i style="width:${s.gpu_util || 0}%;background:var(--accent2)"></i></div><span class="v">${F.n(s.gpu_util, 0)} %</span></div>
    <div class="mini"><span>RAM</span><div class="bar"><i style="width:${(s.ram_used || 0) / (s.ram_total || 1) * 100}%"></i></div><span class="v">${F.n(s.ram_used, 0)} Go</span></div>
    <div class="row" style="gap:6px"><span class="dot ${S.online ? (cur ? "warn" : "good") : "bad"}"></span>${S.online ? (cur ? "Test en cours…" : S.engine.running ? "Modèle chargé" : "Prêt") : "Labo arrêté"}
      <span class="spacer"></span><span title="Serveur Qwen du hub (port 8080)" class="pill ${hub ? "warn" : ""}" style="font-size:11px">hub ${hub ? "actif" : "arrêté"}</span></div>`);
}

const PAGES = {};
let currentPage = null;
// Une page redessinée, ou retrouvée avec « Précédent », garde sa position, ses filtres et le bouton actif.
const positions = new Map();
let shown = null, traversing = false;
window.navigation?.addEventListener("navigate", e => { traversing = e.navigationType === "traverse"; });
function focusPath(el, main) {
  if (!el || !main.contains(el)) return "";
  if (el.id) return "#" + CSS.escape(el.id);
  const task = el.closest("[data-task]");
  const own = ["act","move","session","chat"].filter(k => el.dataset[k] != null).map(k => `[data-${k}="${CSS.escape(el.dataset[k])}"]`).join("");
  return own && (task && task !== el ? `[data-task="${CSS.escape(task.dataset.task)}"] ` : "") + own;
}
function pageState(main) {
  const fields = $$("input[type=search][id], #ws-urgent, #ws-late", main).filter(f => f.type === "search" ? f.value : f.checked)
    .map(f => [f.id, f.type === "search" ? "value" : "checked", f.type === "search" ? f.value : true]);
  return { fields, focus: focusPath(document.activeElement, main) };
}
function restorePage(main, { fields, focus }) {
  for (const [id, prop, value] of fields) {
    const f = document.getElementById(id);
    if (!f || f[prop] === value) continue;
    f[prop] = value;
    f.dispatchEvent(new Event(prop === "value" ? "input" : "change", { bubbles: true }));
  }
  if (focus && !main.contains(document.activeElement)) $(focus, main)?.focus({ preventScroll: true });
}
async function render() {
  // QR code scanne alors que le telephone est deja connecte (ou onglet deja ouvert) : on retire le code de l'adresse
  if (/^#code=/.test(location.hash)) { const p = new URLSearchParams(location.hash.slice(1)).get("p") || ""; history.replaceState(null, "", location.pathname + (/^[a-z]+$/.test(p) ? "#/" + p : "")); }
  let [page, ...rest] = location.hash.replace(/^#\/?/, "").split("/");
  if (!S.sys) return;
  if (!Object.hasOwn(PAGES, page)) page = embedded || (S.sys.remote?.me && !S.sys.settings.remote_chat) ? "labo" : "projects";
  const fn = PAGES[page] || PAGES.dashboard;
  CV.leave?.();
  S.listeners.clear();
  Charts.tip(null);
  currentPage = page;
  Finder.remember(page);
  try { rest = rest.map(decodeURIComponent); } catch { rest = []; }
  const navItem = NAV.find(n => n[0] === page);
  document.title = "HUB IA · " + (navItem ? navItem[2] : page === "model" ? rest[0] || "" : page === "run" ? "Exécution #" + rest[0] : "");
  $$("#nav a").forEach(a => a.classList.toggle("on", a.dataset.p === page || (page === "model" && a.dataset.p === "catalog") || (page === "run" && a.dataset.p === "results")));
  highlight(page);
  Workspace.section(page);
  if (Workspace.group(page) === "labo") suites().catch(() => { });      // inutile aux discussions et aux projets
  mission();
  sidebar();
  const main = $("#main"), key = location.hash, same = shown === key;
  if (shown != null && !main.hasAttribute("aria-busy")) positions.set(shown, main.scrollTop);
  if (!same && !traversing) positions.delete(key);
  traversing = false;
  const state = same ? pageState(main) : null;
  shown = key;
  main.setAttribute("aria-busy","true");
  main.innerHTML = `<div class="page fadein" id="pg"></div>`;
  main.scrollTop = 0;
  const pg = $("#pg");
  try {
    await fn(pg, rest);
    if (pg.isConnected) {
      connection(S.online);
      if (state) restorePage(main, state);
      if (positions.get(key)) main.scrollTop = positions.get(key);
    }
  } catch (e) {
    if (!pg.isConnected) return;
    pg.innerHTML = `<div class="card retry-page" role="alert"><h2>Chargement interrompu</h2><p>${esc(e.message)}</p>
      <button class="primary">Réessayer</button> <a class="btn" href="#/projects">Projets</a></div>`;
    $("button",pg).onclick = render;
  } finally {
    if (pg.isConnected) main.removeAttribute("aria-busy");
  }
}
window.addEventListener("hashchange", render);
const go = hash => { location.hash = hash; };

async function suites() { if (!S.suites.length) S.suites = await api.get("/suites"); return S.suites; }
const suiteName = id => S.suites.find(s => s.id === id)?.name || (id === "godot_4" ? "Godot 4.7.2" : id);
const SHORT = { godot_4:"Godot", outils_reels:"Outils réels", mcp_reel:"MCP", code_integral:"Python", vitesse: "Vitesse", raisonnement: "Raisonn.", code: "Code", consignes: "Consignes", francais: "Français", connaissances: "Culture", outils: "Outils", contexte_long: "Contexte", redaction: "Rédaction" };
const suiteShort = id => id.startsWith("expert_") ? "★ " + (SHORT[id.slice(7)] || suiteName(id).replace("Expert · ","").slice(0,10)) : SHORT[id] || suiteName(id).slice(0,10);
const suiteIcon = id => (S.suites.find(s => s.id === id) || {}).icon || "•";
let inventoryRequest;
function auxiliaryWeight(path) {
  return /^mtp[-_.]|(?:^|[-_.])dflash(?:[-_.]?2)?[-_.]/i.test(String(path).split(/[\\/]/).pop());
}

// Le serveur peut rester ouvert pendant une mise à jour de l'interface et une campagne.
function standaloneVariants(model) {
  model.variants = model.variants.filter(v => !auxiliaryWeight(v.key));
  if (!auxiliaryWeight(model.recommended)) return;
  const candidates = model.variants.filter(v => ["gpu", "mixte"].includes(v.fit?.level) && v.bits >= 3.5);
  candidates.sort((a, b) => Number(b.fit.level === "gpu") - Number(a.fit.level === "gpu")
    || Math.min(b.bits, 8.5) - Math.min(a.bits, 8.5) || a.size - b.size);
  model.recommended = candidates[0]?.key ?? null;
}

async function localModels(force) {
  if (!S.local || force) {
    inventoryRequest ??= api.get("/local").then(list => {
      S.local = list.filter(m => !auxiliaryWeight(m.path || m.key));
      return S.local;
    }).finally(() => { inventoryRequest = null; });
    return inventoryRequest;
  }
  return S.local;
}
const store = {
  get: (k, d) => { try { return JSON.parse(localStorage.getItem("labo." + k)) ?? d; } catch { return d; } },
  set: (k, v) => {
    try { localStorage.setItem("labo." + k, JSON.stringify(v)); }
    catch { if (k !== "recentPages") toast("Stockage indisponible sur cet appareil.", "warn"); }
  },
};

/* ====================================================================================================== */
/*  TABLEAU DE BORD                                                                                        */
/* ====================================================================================================== */
PAGES.dashboard = async (el) => {
  // L'inventaire du disque est la lecture la plus lente : afficher la dernière liste connue puis la mettre à jour.
  const known = S.local;
  const [lb, runs, local] = await Promise.all([api.get("/leaderboard"), api.get("/runs"), known || localModels()]);
  const sys = S.sys;
  if (!el.isConnected) return;
  const done = runs.filter(r => r.status === "terminé");
  const expert = expertRows(runs);
  const inventory = list => `<div class="k">Modèles installés</div><div class="v">${list.length}</div><div class="s">${F.gb(list.reduce((a, m) => a + (m.bytes || 0), 0))} · ${F.g(sys.disk.free)} libres</div>`;
  el.innerHTML = `
  <div class="home-title"><div><h1>Tableau de bord</h1></div>
    <div class="home-actions"><a class="live-link" href="#/queue"><span class="dot good"></span>En direct</a>
      <button data-find aria-haspopup="dialog" aria-label="Rechercher dans le Hub">${icon("catalog")}</button></div></div>
  <div class="launch">
    <a class="lead" href="#/conv">${icon("conv")}<span><b>Conversations Qwen</b><small id="home-server"></small></span>${icon("arrow")}</a>
    <a href="#/catalog">${icon("catalog")}Catalogue</a><a href="#/tests">${icon("tests")}Lancer des tests</a>
  </div>
  <div class="server-line"><div class="machine">${esc(sys.machine.gpu || "Carte graphique")} · ${F.n(sys.machine.vram_total,0)} Go VRAM · ${F.n(sys.machine.ram_total,0)} Go RAM</div></div>
  <div class="grid g5 metrics">

    <div class="tile"><div class="k">VRAM</div><div class="v" id="t-vram">—</div><div class="s" id="t-vram-s"></div><div class="spark" id="sp-vram"></div></div>
    <div class="tile"><div class="k">GPU</div><div class="v" id="t-gpu">—</div><div class="s" id="t-gpu-s"></div><div class="spark" id="sp-gpu"></div></div>
    <div class="tile"><div class="k">RAM</div><div class="v" id="t-ram">—</div><div class="s">${F.n(sys.machine.ram_total, 0)} Go au total</div><div class="spark" id="sp-ram"></div></div>
    <a class="tile" href="#/local" id="t-local">${inventory(local)}</a>
    <a class="tile" href="#/results"><div class="k">Exécutions</div><div class="v">${done.length}</div><div class="s">${lb.length} au classement</div></a>
  </div>
  <div class="grid g2" style="margin-top:16px">
    <div class="card home-activity"><div class="row between"><h2 id="activity-title">Activité</h2><a id="activity-link" href="#/queue">Suivre →</a></div><div id="activity"></div></div>
    <div class="card home-live"><div class="row between"><h2>Carte graphique</h2>
      <div class="time-window" role="group" aria-label="Période affichée">${[1,3,15].map(m => `<button data-minutes="${m}">${m} min</button>`).join("")}</div></div>
      <div class="chart" id="ch-live"></div></div>
  </div>
  <details class="card fold" id="home-more" style="margin-top:16px"><summary>Classement et historique</summary>
  <div class="grid g3">
    <div class="card"><div class="row between"><h2>Classement</h2><a href="#/results">tout voir →</a></div><div id="lb"></div></div>
    <div class="card"><h2>Champions</h2><div id="champs"></div></div>
    <div class="card"><div class="row between"><h2>Dernières exécutions</h2><a href="#/results">historique →</a></div><div id="recent"></div></div>
  </div>
  ${expert.length ? `<a class="expert-entry" href="#/results/expert"><span><small>★ Classement Expert · ${expert.length} modèle${expert.length>1?"s":""}</small><b>${esc(expert[0].model_name)}</b></span><strong>${F.score(expert[0].summary.score)}</strong>${icon("arrow")}</a>` : ""}
  <div class="row"><a class="btn" href="#/results/pratique">${icon("tests")} Tests pratiques · Outils, MCP et Python ${icon("arrow")}</a>
    <a class="btn" href="#/results/godot">Godot 4.7.2 · GDScript ${icon("arrow")}</a></div>
  </details>
  <div class="card" style="margin-top:16px" id="hubcard"></div>`;
  const more = $("#home-more", el);
  more.open = store.get("homeMore", false) === true;
  more.ontoggle = () => store.set("homeMore", more.open);
  Charts.bars($("#lb"), lb.slice(0, 8).map(r => ({ label: r.model_name, sub: r.quant || "", value: r.summary.score, color: scoreColor(r.summary.score) })), { max: 100, empty: "Aucun test terminé pour l'instant. Lancez une première série !" });
  champions($("#champs"), lb);
  $("#recent").innerHTML = runs.length ? `<table><tbody>${runs.slice(0, 7).map(r => `<tr class="click" onclick="go('#/run/${r.id}')"><td class="dim">#${r.id}</td><td style="max-width:0;width:100%"><div style="overflow:hidden;text-overflow:ellipsis;white-space:nowrap" title="${esc(r.model_name)}">${esc(r.model_name)}</div><div class="dim small">${F.date(r.created)} · ${r.suites.map(suiteIcon).join(" ")}</div></td><td>${statusPill(r.status)}</td><td class="right">${scoreCell(r.summary?.score)}</td></tr>`).join("")}</tbody></table>`
    : `<div class="empty small">Aucune exécution.</div>`;
  if (known) localModels(true).then(list => { if (el.isConnected) setHTML($("#t-local",el), inventory(list)); }).catch(() => { });
  let period = Number(store.get("period",3));
  if (![1,3,15].includes(period)) period = 3;
  const timeButtons = $$("[data-minutes]",el);
  function paintChart() {
    const end = last().t || 0;
    const history = S.samples.filter(s => s.t >= end - period * 60);
    liveChart($("#ch-live",el), history);
    for (const b of timeButtons) b.setAttribute("aria-pressed", String(+b.dataset.minutes===period));
  }
  for (const btn of timeButtons) btn.onclick = () => {
    period = +btn.dataset.minutes;
    store.set("period",period);
    paintChart();
  };
  let previousHub;
  function refreshHub() {
  const hub = S.sys.hub;
  const signature = JSON.stringify([hub.running,hub.model_path,hub.n_ctx,S.sys.settings.remote_chat]);
  if (signature === previousHub) return;
  previousHub = signature;
  $("#home-server").textContent = S.sys.remote?.me && !S.sys.settings.remote_chat ? "À autoriser sur le PC" :
    hub.running ? "Serveur actif · Ouvrir un projet" : "Démarrer ou reprendre un projet";
  $("#hubcard").innerHTML = `<div class="row"><span class="dot ${hub.running ? "warn" : ""}"></span><b>Serveur Qwen du hub</b>
    <span class="muted">${hub.running ? `actif sur le port 8080 — ${esc((hub.model_path || "").split("\\").pop())} (${F.ctx(hub.n_ctx)} de contexte). Il occupe la carte graphique : les tests de modèles locaux seront plus lents tant qu'il tourne.` : "arrêté : la carte graphique est libre pour les tests."}</span>
    <span class="spacer"></span>${hubWindow ? `<button onclick="hubWindow.postMessage('section:serveur')">Ouvrir Serveur Qwen</button>` : ""}${hub.running ? `<button onclick="testHub()">Tester ce serveur</button><button class="danger" onclick="stopHub()">Libérer le GPU</button>` : ""}</div>`;
  }
  onLive(() => {
    const s = last(), sm = S.samples.slice(-180);
    if (!el.isConnected) return;
    refreshHub();
    $("#t-vram").textContent = F.n(s.vram_used, 1) + " Go"; $("#t-vram-s").textContent = `sur ${F.n(s.vram_total, 0)} Go`;
    $("#t-gpu").textContent = F.n(s.gpu_util, 0) + " %"; $("#t-gpu-s").textContent = `${F.n(s.gpu_temp, 0)} °C · ${F.n(s.gpu_power, 0)} W`;
    $("#t-ram").textContent = F.n(s.ram_used, 0) + " Go";
    Charts.spark($("#sp-vram"), sm.map(x => x.vram_used), "var(--c-menthe)", s.vram_total);
    Charts.spark($("#sp-gpu"), sm.map(x => x.gpu_util), "var(--c-menthe)", 100);
    Charts.spark($("#sp-ram"), sm.map(x => x.ram_used), "var(--c-menthe)", s.ram_total);
    paintChart();
    activity($("#activity"),runs);
  });
};
function champions(el, lb) {
  const best = (fn, hi = true) => { let b = null; lb.forEach(r => { const v = fn(r); if (v != null && (b == null || (hi ? v > b.v : v < b.v))) b = { r, v }; }); return b; };
  const rows = [
    ["🏆", "Meilleur score (≥ 4 suites)", best(r => Object.values(r.summary.by_suite).filter(v => v.score != null).length >= 4 ? r.summary.score : null), v => F.score(v) + "/100"],
    ["⚡", "Le plus rapide", best(r => r.summary.bench_tg ?? r.summary.tg), F.tps],
    ["💎", "Meilleur rapport score / taille", best(r => r.summary.score != null && r.size_bytes ? r.summary.score / (r.size_bytes / 2 ** 30) : null), v => F.n(v, 1) + " pts/Go"],
    ["💻", "Meilleur en code", best(r => r.summary.by_suite.code?.score), v => F.score(v)],
    ["🧮", "Meilleur en raisonnement", best(r => r.summary.by_suite.raisonnement?.score), v => F.score(v)],
    ["🛠", "Meilleur agent (outils)", best(r => r.summary.by_suite.outils?.score), v => F.score(v)],
    ["🗣️", "Meilleur en français", best(r => r.summary.by_suite.francais?.score), v => F.score(v)],
  ].filter(x => x[2]);
  el.innerHTML = rows.length ? rows.map(([ic, lab, b, f]) => `<div class="champ click" onclick="go('#/run/${b.r.run_id}')" style="cursor:pointer"><span class="ic">${ic}</span><span class="lab">${lab}</span><b class="num right" style="grid-row:span 2">${f(b.v)}</b><span>${esc(b.r.model_name)}</span></div>`).join("")
    : `<div class="empty small">Les champions apparaîtront après les premiers tests.</div>`;
}
function liveChart(el, sm, height = 170) {
  if (!el) return;
  const t0 = sm.length ? sm[sm.length - 1].t : 0;
  Charts.line(el, [
    { name: "VRAM %", unit: "%", color: "var(--c-glace)", points: sm.map(s => [s.t - t0, s.vram_total ? s.vram_used / s.vram_total * 100 : null]) },
    { name: "Charge GPU %", unit: "%", color: "var(--c-menthe)", points: sm.map(s => [s.t - t0, s.gpu_util]) },
    { name: "Température °C", unit: "°C", color: "var(--c-ambre)", points: sm.map(s => [s.t - t0, s.gpu_temp]) },
  ], { height, ymax: 100, xfmt: v => (v > -1 ? "maintenant" : F.dur(-v)), yfmt: v => v.toFixed(0), area: false, legend: true });
}
function activity(el, history) {
  if (!el) return;
  const c = S.runner.current, q = S.runner.queue || [];
  const dl = S.downloads.filter(d => ["en cours", "vérification", "en attente"].includes(d.status));
  let html = "";
  if (c) {
    const pct = c.total ? c.done / c.total * 100 : 0;
    html += `<div class="stack"><div class="row"><span class="loader"></span><b>${esc(c.model)}</b><span class="muted">${esc(c.phase)}</span><span class="spacer"></span><span class="num">${c.done}/${c.total || "?"}</span></div>
      <div class="progress ${c.total ? "" : "indet"}"><i style="width:${pct}%"></i></div>
      <div class="small muted">${c.suite ? esc(c.suite) + " · " + esc(c.test || "") : ""}${c.eta ? ` · reste ~${F.dur(c.eta)}` : ""}</div></div>`;
  }
  if (q.length) html += `<div class="small muted" style="margin-top:8px">${q.length} exécution(s) en attente</div>`;
  for (const d of dl) {
    const percent = d.total ? Math.min(100, 100*d.done/d.total) : 0;
    html += `<a class="job-row" href="#/downloads">${icon("downloads")}<span><b>${esc(d.name)}</b>
      <small>${esc(d.status)} · ${F.gb(d.done)} / ${F.gb(d.total)}</small>
      <div class="progress ${d.total ? "" : "indet"}"><i style="width:${percent}%"></i></div></span>${icon("arrow")}</a>`;
  }
  if (S.tuner?.status==="en cours") html += `<a class="job-row" href="#/local">${icon("settings")}<span><b>${esc(S.tuner.model)}</b><small>Réglage · ${S.tuner.done}/${S.tuner.total} essais</small></span>${icon("arrow")}</a>`;
  if (S.engine.running && !c) html += `<a class="job-row" href="#/playground">${icon("playground")}<span><b>${esc(S.engine.model)}</b><small>Modèle chargé · Bac à sable</small></span>${icon("arrow")}</a>`;
  const busy = Boolean(html);
  if (!busy) {
    html = history.slice(0,3).map(r => `<a class="job-row" href="#/run/${r.id}">${icon("results")}<span>
      <b>${esc(r.model_name)}</b><small>${F.date(r.created)} · ${esc(r.status)} · #${r.id}</small></span>
      <strong class="score" style="color:${scoreColor(r.summary?.score)}">${F.score(r.summary?.score)}</strong></a>`).join("") ||
      '<p class="muted">Aucun test pour le moment.</p><a class="btn" href="#/tests">Préparer un test</a>';
  }
  const link = $("#activity-link");
  $("#activity-title").textContent = busy ? "Activité" : "Derniers tests";
  link.href = !busy ? "#/results" : c || q.length ? "#/queue" : dl.length ? "#/downloads" : S.tuner?.status==="en cours" ? "#/local" : "#/playground";
  link.textContent = busy ? "Suivre →" : "Résultats →";
  setHTML(el, html);
}
async function stopHub() {
  if (!await confirmDlg("Arrêter le serveur Qwen du hub ?", "Claude Code sur Qwen (et l'Atelier s'il l'utilise) ne répondra plus tant que vous ne le redémarrez pas depuis le hub. La carte graphique sera entièrement libre pour les tests.", "Arrêter le serveur", true)) return;
  try { const r = await api.post("/hub/stop", { confirm: true }); toast("Hub : " + esc((r.output || "").split("\n").pop() || "arrêté"), "good"); S.sys = await api.get("/system"); render(); } catch (e) { fail(e); }
}
function testHub() { store.set("preselect", [{ kind: "hub" }]); go("#/tests"); }

/* ====================================================================================================== */
/*  CATALOGUE HUGGING FACE                                                                                 */
/* ====================================================================================================== */
const CAT = { items: [], next: null, hidden: 0, loading: false, f: null };
const CAT_DEFAULT = { q: "", author: "", task: "", sort: "downloads", llm: true, fit: "", pmin: "", pmax: "", moe: false, hideInst: false, arch: "", lic: "", fr: false, mindl: "" };
const PRESETS = [
  ["⚡ Rapides (≤ 8 Md, sur le GPU)", { pmax: 8, fit: "gpu" }],
  ["🎯 Meilleurs pour ma machine", { fit: "ok", sort: "trendingScore" }],
  ["🧩 MoE (gros mais rapides)", { moe: true, fit: "ok" }],
  ["💻 Code", { q: "coder" }],
  ["🧠 Raisonnement", { q: "thinking" }],
  ["🗣️ Français", { fr: true }],
  ["🔥 Tendances", { sort: "trendingScore" }],
  ["🆕 Récents", { sort: "createdAt" }],
];
const AUTHORS = ["unsloth", "bartowski", "ggml-org", "lmstudio-community", "mradermacher", "Qwen", "mistralai", "google"];
PAGES.catalog = async (el) => {
  CAT.f = CAT.f || store.get("catf", { ...CAT_DEFAULT });
  const f = CAT.f;
  el.innerHTML = `
  <div class="head"><div><h1>Catalogue Hugging Face</h1><p>Modèles GGUF utilisables par llama.cpp, filtrés selon votre machine. Cliquez sur un modèle pour voir ses variantes et l'installer.</p></div></div>
  <div class="card catalog-search">
    <div class="row">
      <input id="c-q" aria-label="Rechercher un modèle" placeholder="Rechercher (ex. qwen, llama, mistral, gemma…)" style="flex:1;min-width:260px" value="${esc(f.q)}">
      <button class="primary" id="c-go">Rechercher</button>
    </div>
    <details id="c-options" ${compact.matches ? "" : "open"}><summary>Filtres et tri</summary>
    <div class="row">
      <input id="c-author" placeholder="Auteur" style="width:150px" value="${esc(f.author)}" list="authors"><datalist id="authors">${AUTHORS.map(a => `<option>${a}</option>`).join("")}</datalist>
      <select id="c-task"><option value="">Tous les LLM</option><option value="text-generation">Texte</option><option value="image-text-to-text">Texte + image</option></select>
      <select id="c-sort"><option value="downloads">Plus téléchargés</option><option value="likes">Plus aimés</option><option value="trendingScore">Tendances</option><option value="lastModified">Mis à jour récemment</option><option value="createdAt">Nouveaux</option></select>
    </div>
    <div class="row" style="margin-top:10px;gap:6px">${PRESETS.map((p, i) => `<button type="button" class="pill chip" data-pre="${i}">${p[0]}</button>`).join("")}<span class="spacer"></span><button class="ghost sm" id="c-reset">Réinitialiser</button></div>
    <div class="row" style="margin-top:12px;gap:14px">
      <label class="f"><span>Paramètres (milliards)</span><span><input id="c-pmin" type="number" min="0" step="0.5" placeholder="min" style="width:70px" value="${f.pmin}"> – <input id="c-pmax" type="number" min="0" step="0.5" placeholder="max" style="width:70px" value="${f.pmax}"></span></label>
      <label class="f"><span>Sur ma machine</span><select id="c-fit"><option value="">Peu importe</option><option value="gpu">Tout sur le GPU</option><option value="ok">GPU ou GPU + RAM</option></select></label>
      <label class="f"><span>Architecture</span><select id="c-arch"><option value="">Toutes</option></select></label>
      <label class="f"><span>Licence</span><select id="c-lic"><option value="">Toutes</option></select></label>
      <label class="f"><span>Téléchargements min.</span><input id="c-mindl" type="number" min="0" step="1000" style="width:110px" value="${f.mindl}"></label>
      <label class="chk"><input type="checkbox" id="c-moe" ${f.moe ? "checked" : ""}> MoE seulement</label>
      <label class="chk"><input type="checkbox" id="c-fr" ${f.fr ? "checked" : ""}> Français déclaré</label>
      <label class="chk"><input type="checkbox" id="c-hide" ${f.hideInst ? "checked" : ""}> Masquer les installés</label>
      <label class="chk" title="Masque les modèles audio, image, embeddings…"><input type="checkbox" id="c-llm" ${f.llm ? "checked" : ""}> LLM uniquement</label>
    </div>
    </details>
  </div>
  <div class="row between" style="margin:14px 2px 8px"><div class="muted small" id="c-count"></div><div class="row"><span class="small dim">Estimation de taille en Q4_K_M · vitesse d'écriture estimée d'après la bande passante mémoire</span></div></div>
  <div id="c-list"></div>
  <div class="row" style="justify-content:center;margin-top:16px"><button id="c-more" style="display:none">Charger plus</button></div>`;
  $("#c-task").value = f.task; $("#c-sort").value = f.sort; $("#c-fit").value = f.fit;
  const read = () => Object.assign(f, { q: $("#c-q").value.trim(), author: $("#c-author").value.trim(), task: $("#c-task").value, sort: $("#c-sort").value,
    pmin: $("#c-pmin").value, pmax: $("#c-pmax").value, fit: $("#c-fit").value, arch: $("#c-arch").value, lic: $("#c-lic").value, mindl: $("#c-mindl").value,
    moe: $("#c-moe").checked, fr: $("#c-fr").checked, hideInst: $("#c-hide").checked, llm: $("#c-llm").checked });
  const search = async (more) => {
    read(); store.set("catf", f);
    const token = Symbol();
    CAT.loading = token;
    const key = JSON.stringify([f.q, f.author, f.task, f.sort, f.llm]);
    $("#c-go").innerHTML = `<span class="loader"></span> Recherche…`;
    try {
      const p = new URLSearchParams(more && CAT.next ? { next: CAT.next, llm: f.llm ? 1 : 0 } : { q: f.q, author: f.author, task: f.task, sort: f.sort, limit: 100, llm: f.llm ? 1 : 0 });
      const d = await api.get("/hf/search?" + p);
      if (CAT.loading !== token || !el.isConnected) return;
      CAT.items = more ? CAT.items.concat(d.items) : d.items;
      CAT.next = d.next; CAT.hidden = (more ? CAT.hidden : 0) + (d.hidden || 0); CAT.key = key;
      draw();
    } catch (e) { fail(e); }
    if (!el.isConnected || CAT.loading !== token) return;
    CAT.loading = false;
    $("#c-go").textContent = "Rechercher";
  };
  const draw = () => {
    read(); store.set("catf", f);
    const archs = [...new Set(CAT.items.map(i => i.arch).filter(Boolean))].sort();
    const lics = [...new Set(CAT.items.map(i => i.license).filter(Boolean))].sort();
    $("#c-arch").innerHTML = `<option value="">Toutes</option>` + archs.map(a => `<option ${a === f.arch ? "selected" : ""}>${esc(a)}</option>`).join("");
    $("#c-lic").innerHTML = `<option value="">Toutes</option>` + lics.map(a => `<option ${a === f.lic ? "selected" : ""}>${esc(a)}</option>`).join("");
    const items = CAT.items.filter(i => {
      if (f.pmin && !(i.params_b >= +f.pmin)) return false;
      if (f.pmax && !(i.params_b <= +f.pmax)) return false;
      if (f.fit === "gpu" && i.fit?.level !== "gpu") return false;
      if (f.fit === "ok" && !["gpu", "mixte"].includes(i.fit?.level)) return false;
      if (f.moe && !i.moe) return false;
      if (f.fr && !(i.langs || []).includes("fr")) return false;
      if (f.hideInst && i.installed) return false;
      if (f.arch && i.arch !== f.arch) return false;
      if (f.lic && i.license !== f.lic) return false;
      if (f.mindl && !(i.downloads >= +f.mindl)) return false;
      return true;
    });
    $("#c-count").textContent = `${items.length} modèle(s) affiché(s) sur ${CAT.items.length} chargé(s)` + (CAT.hidden ? ` · ${CAT.hidden} non-LLM masqué(s)` : "");
    $("#c-more").style.display = CAT.next ? "" : "none";
    if (!items.length) { $("#c-list").innerHTML = `<div class="card empty"><div class="big">🔍</div>Aucun modèle ne correspond. Élargissez les filtres ou chargez plus de résultats.</div>`; return; }
    $("#c-list").innerHTML = `<div class="card" style="padding:0"><div class="tablewrap" style="max-height:none"><table>
      <thead><tr><th>Modèle</th><th>Paramètres</th><th>Archi · contexte</th><th>Sur ma machine (Q4)</th><th class="right">Téléch.</th><th class="right">♥</th><th>Mis à jour</th><th>Licence</th></tr></thead><tbody>
      ${items.map(i => `<tr class="click" data-repo="${esc(i.id)}">
        <td><div style="font-weight:600">${esc(i.name)} ${i.installed ? `<span class="pill good">installé</span>` : ""} ${i.moe ? `<span class="pill teal">MoE</span>` : ""}</div><div class="small dim">${esc(i.author)}${i.base_model ? " · base " + esc(i.base_model) : ""}</div></td>
        <td class="nowrap">${F.params(i.params_b, i.active_b)}</td>
        <td class="small">${esc(i.arch || "—")}<div class="dim">${F.ctx(i.ctx)}</div></td>
        <td>${fitPill(i.fit)}<div class="small dim">${i.est_q4_gb ? "~" + F.n(i.est_q4_gb, 1) + " Go" : ""}</div></td>
        <td class="right num">${F.big(i.downloads)}</td><td class="right num">${F.big(i.likes)}</td>
        <td class="small nowrap">${F.ago(i.modified)}</td><td class="small">${esc(i.license || "—")}</td></tr>`).join("")}
      </tbody></table></div></div>`;
    $$("#c-list tr[data-repo]").forEach(tr => tr.onclick = () => go("#/model/" + encodeURIComponent(tr.dataset.repo)));
  };
  $("#c-go").onclick = () => {
    if (compact.matches) $("#c-options").open = false;
    search(false);
  };
  $("#c-q").onkeydown = e => { if (e.key === "Enter") search(false); };
  $("#c-author").onkeydown = e => { if (e.key === "Enter") search(false); };
  $("#c-more").onclick = () => search(true);
  ["c-pmin", "c-pmax", "c-fit", "c-arch", "c-lic", "c-mindl", "c-moe", "c-fr", "c-hide"].forEach(id => $("#" + id).addEventListener("input", draw));
  ["c-task", "c-sort", "c-llm"].forEach(id => $("#" + id).addEventListener("change", () => search(false)));
  $("#c-reset").onclick = () => { CAT.f = { ...CAT_DEFAULT }; store.set("catf", CAT.f); CAT.items = []; render(); };
  $$("[data-pre]").forEach(c => c.onclick = () => { const p = PRESETS[+c.dataset.pre][1]; CAT.f = { ...CAT_DEFAULT, ...p }; store.set("catf", CAT.f); CAT.items = []; render(); });
  const key = JSON.stringify([f.q, f.author, f.task, f.sort, f.llm]);
  if (CAT.items.length && CAT.key === key) draw(); else search(false);
};

/* ---------- fiche d'un modele HF ---------- */
PAGES.model = async (el, [repo]) => {
  el.innerHTML = `<div class="empty"><span class="loader"></span> Chargement de ${esc(repo)}…</div>`;
  const m = await api.get("/hf/model?repo=" + encodeURIComponent(repo));
  standaloneVariants(m);
  const mach = m.machine;
  const vbars = (g) => { const gpu = Math.min(1, (mach.vram_total - 0.9) / (g.size / 2 ** 30)); return `<div class="fitbar" title="part sur le GPU (estimation)"><i style="width:${Math.max(0, gpu) * 100}%;background:var(--good)"></i><i style="width:${(1 - Math.max(0, gpu)) * 100}%;background:${g.fit.level === "trop" ? "var(--bad)" : "var(--warn)"}"></i></div>`; };
  el.innerHTML = `
  <div class="head"><div><div class="small"><a href="#/catalog">← Catalogue</a></div><h1>${esc(m.name)}</h1><p>${esc(m.author)} · ${F.params(m.params_b, m.active_b)} · ${esc(m.arch || "?")} · contexte ${F.ctx(m.ctx)} · ${F.big(m.downloads)} téléchargements · ♥ ${F.big(m.likes)} · mis à jour ${F.ago(m.modified)}</p></div>
    <div class="row"><a class="btn" href="https://huggingface.co/${esc(m.id)}" target="_blank" rel="noopener">Ouvrir sur Hugging Face ↗</a></div></div>
  ${m.gated ? `<div class="card warn" style="margin-bottom:16px">🔒 Modèle protégé : acceptez ses conditions sur Hugging Face et ajoutez votre jeton dans Réglages pour le télécharger.</div>` : ""}
  <div class="grid" style="grid-template-columns:1fr 330px">
    <div class="card" style="padding:0"><div style="padding:16px 18px 6px"><h2>Variantes (${m.variants.length})</h2><p class="small muted" style="margin:0">Plus le nombre de bits est élevé, plus le modèle est fidèle… et gros. ★ = conseillé pour votre machine. Barre : part estimée sur le GPU (vert) et en RAM (orange).</p></div>
      ${(() => { const rec = m.variants.find(v => v.key === m.recommended), inst = m.variants.filter(v => v.local_key);
        return rec || inst.length ? `<div class="row" style="padding:8px 18px 12px;gap:10px">
          ${rec && !rec.local_key ? `<span class="pill acc">★ Conseillée : ${esc(rec.quant)} · ${F.gb(rec.size)}${rec.fit.est_tg ? " · ~" + F.n(rec.fit.est_tg, 0) + " j/s" : ""}</span><button class="sm primary" data-v="${esc(rec.key)}">Installer la conseillée</button>` : ""}
          ${inst.map(v => `<span class="pill good">✓ Installée : ${esc(v.quant)}</span><button class="sm" data-test="${esc(v.local_key)}">▶ Tester</button>`).join("")}</div>` : ""; })()}
      <div class="tablewrap"><table><thead><tr><th>Quantification</th><th class="right">Bits/poids</th><th class="right">Taille</th><th>Répartition</th><th>Sur ma machine</th><th></th></tr></thead><tbody>
      ${m.variants.map(g => `<tr class="${g.key === m.recommended ? "sel" : ""}"><td><b>${esc(g.quant)}</b> ${g.key === m.recommended ? `<span class="pill acc">★ conseillé</span>` : ""}<div class="small dim mono">${esc(g.label)}${g.parts > 1 ? ` · ${g.parts} parties` : ""}</div></td>
        <td class="right num">${g.bits ? F.n(g.bits, 1) : "—"}</td><td class="right num nowrap">${F.gb(g.size)}</td><td style="width:110px">${vbars(g)}</td><td>${fitPill(g.fit)}</td>
        <td class="right">${g.local_key ? `<span class="pill good">installé</span> <button class="sm" data-test="${esc(g.local_key)}">▶ Tester</button>` : `<button class="sm ${g.key === m.recommended ? "primary" : ""}" data-v="${esc(g.key)}" ${g.fit.level === "trop" ? "disabled title='trop gros pour cette machine'" : ""}>Installer</button>`}</td></tr>`).join("") || `<tr><td colspan="6" class="empty">Aucun modèle GGUF autonome dans ce dépôt.</td></tr>`}
      </tbody></table></div></div>
    <div class="stack">
      <div class="card"><h2>Fiche</h2><div class="kv">
        <span>Auteur</span><span>${esc(m.author)}</span><span>Paramètres</span><span>${F.params(m.params_b, m.active_b)}</span>
        <span>Architecture</span><span>${esc(m.arch || "—")}</span><span>Contexte max</span><span>${m.ctx ? F.n(m.ctx, 0) + " jetons" : "—"}</span>
        <span>Tâche</span><span>${esc(m.pipeline || "—")}</span><span>Licence</span><span>${esc(m.license || m.card_license || "—")}</span>
        <span>Modèle de base</span><span>${m.base_model ? `<a href="#/model/${encodeURIComponent(m.base_model)}">${esc(m.base_model)}</a>` : "—"}</span>
        <span>Créé</span><span>${F.ago(m.created)}</span><span>Langues</span><span>${esc((m.langs || []).join(", ") || "—")}</span>
      </div></div>
      ${m.mmproj.length ? `<div class="card"><h2>Vision (projecteur)</h2><p class="small muted">Ce modèle comprend les images avec un fichier mmproj en plus.</p><select id="m-proj" style="width:100%"><option value="">Ne pas installer la vision</option>${m.mmproj.map(p => `<option value="${esc(p.path)}">${esc(p.path.split("/").pop())} · ${F.gb(p.size)}</option>`).join("")}</select></div>` : ""}
      <div class="card"><h2>Ma machine</h2><div class="kv"><span>GPU</span><span>${esc(mach.gpu)}</span><span>VRAM</span><span>${F.n(mach.vram_total, 0)} Go</span><span>RAM</span><span>${F.n(mach.ram_total, 0)} Go</span><span>Disque libre</span><span>${F.g(S.sys.disk.free)}</span></div>
        <p class="hint">Installation dans le dossier HuggingFace du hub : le modèle sera aussi visible par l'Atelier.</p></div>
      <div class="card"><h2>Étiquettes</h2><div class="row" style="gap:5px">${(m.tags || []).map(t => `<span class="pill">${esc(t)}</span>`).join("")}</div></div>
    </div>
  </div>
  ${m.readme ? `<div class="card" style="margin-top:16px"><details><summary><b>Présentation du modèle (README)</b></summary><div class="md" style="margin-top:12px">${md(m.readme.replace(/<!--[\s\S]*?-->|<\/?[a-z][^<>]*>/gi, ""))}</div></details></div>` : ""}`;
  $$("[data-test]").forEach(b => b.onclick = () => { store.set("preselect", [{ kind: "local", key: b.dataset.test }]); go("#/tests"); });
  $$("[data-v]").forEach(b => b.onclick = async () => {
    const g = m.variants.find(v => v.key === b.dataset.v);
    const proj = $("#m-proj")?.value || null;
    const alias = (m.name.replace(/-GGUF$/i, "") + "-" + g.quant).toLowerCase().replace(/[^a-z0-9._-]+/g, "-");
    const r = await modal({ title: "Installer " + esc(m.name) + " " + esc(g.quant), body: `
      <div class="kv"><span>Taille</span><span>${F.gb(g.size + (proj ? m.mmproj.find(p => p.path === proj).size : 0))}${g.parts > 1 ? ` (${g.parts} parties)` : ""}</span><span>Place libre</span><span>${F.g(S.sys.disk.free)}</span><span>Sur ma machine</span><span>${fitPill(g.fit)}</span></div>
      <label class="f" style="margin-top:14px"><span>Nom du dossier (alias)</span><input id="d-alias" value="${esc(alias)}"></label>
      <p class="hint">Le téléchargement reprend où il s'était arrêté en cas de coupure ; l'empreinte SHA-256 de chaque fichier est vérifiée à la fin.</p>`,
      buttons: [{ label: "Annuler", value: null }, { label: "Télécharger", kind: "primary", value: bg => $("#d-alias", bg).value }] });
    if (!r) return;
    try { await api.post("/downloads", { repo: m.id, variant: g.key, mmproj: proj, alias: r }); toast("Téléchargement lancé", "good"); go("#/downloads"); } catch (e) { fail(e); }
  });
};

/* ====================================================================================================== */
/*  MES MODELES                                                                                            */
/* ====================================================================================================== */
/* ---------- serveur Qwen du hub (Claude Code) ---------- */
// Les écrans locaux et les téléchargements sont dans modeles.js.

/* ---------- Préparer les tests ---------- */
const EXPERT = ["raisonnement","code","consignes","francais","connaissances","outils","contexte","redaction"].map(id => "expert_" + id);
const hasExpert = ids => EXPERT.every(k => ids.includes(k));
const PRACTICE = ["outils_reels","mcp_reel","code_integral"];
const GODOT = ["godot_4"];
const inFullPreset = id => id !== "diagnostic_format" && !GODOT.includes(id);
const SUITE_PRESETS = {
  "Pratique · Outils, MCP et Python": PRACTICE,
  "Godot 4.7.2": GODOT,
  "⏱ Essai court": ["diagnostic_format"],
  "★ Expert": [...EXPERT, "vitesse"],
  "⚡ Express": ["vitesse", "consignes", "raisonnement"],
  "🎯 Standard": ["vitesse", "raisonnement", "code", "consignes", "francais", "connaissances", "outils"],
  "💯 Complet": "all",
  "🏎 Vitesse seule": ["vitesse"],
  "🤖 Agent (code + outils)": ["code", "outils", "consignes"],
};
PAGES.tests = async (el, [arg]) => {
  const [inventory, availableSuites] = await Promise.all([localModels(true), suites()]);
  const godotReady = Boolean(S.sys.godot && availableSuites.some(s=>s.id === "godot_4"));
  if (arg === "godot" && !godotReady) {
    el.innerHTML = `<div class="head"><h1>Godot 4.7.2</h1></div>
      <section class="card stack"><p role="status">${Godot.restart}</p>
      <div class="row"><a class="btn primary" href="#/results/godot">Résultats Godot</a><a href="#/tests">Autres tests</a></div></section>`;
    return;
  }
  const ss = availableSuites.filter(s => (S.sys.practical || !PRACTICE.includes(s.id)) &&
    (godotReady || !GODOT.includes(s.id)));
  const full = ss.map(s=>s.id).filter(inFullPreset);
  const ms = inventory.filter(m => !m.error && m.complete !== false);
  if (!el.isConnected) return;
  const hub = S.sys.hub;
  const endpoints = store.get("endpoints", []);
  // #/tests/<cle> (lien du Hub IA) : ce modele pre-coche ; #/tests/hub : le serveur Qwen du hub
  const fromLink = arg ? (arg === "hub" ? [{ kind: "hub" }] : ms.filter(m => m.key.toLowerCase() === arg.toLowerCase()).map(m => ({ kind: "local", key: m.key }))) : null;
  const pre = fromLink && fromLink.length ? fromLink : store.get("preselect", null); store.set("preselect", null);
  const sel = new Set((pre || store.get("lastModels", [])).map(x => JSON.stringify(x)));
  const profile = arg === "godot" ? GODOT : arg === "pratique" && S.sys.practical ? PRACTICE : null;
  const selSuites = new Set(profile || store.get("lastSuites", SUITE_PRESETS["🎯 Standard"]));
  const o = Object.assign({ ctx: 16384, ngl: "auto", n_cpu_moe: "", kv_type: "f16", reasoning: "off", think_tokens: 4096, temperature: 0, repeats: 1, bench: true,
    bench_depth: 0, stop_hub: false, keep_loaded: false, timeout: 300, extra_args: "", mmproj: false, max_tokens_scale: 1 }, store.get("lastOpts", {}));
  const models = [
    ...ms.map(m => ({ spec: { kind: "local", key: m.key }, name: m.name, sub: `${m.quant || "?"} · ${F.gb(m.bytes)} · ${F.params(m.params_b, m.active_b)}`, fit: m.fit, runs: m.runs, ctx: m.ctx_train })),
    ...(hub.running ? [{ spec: { kind: "hub" }, name: "Serveur Qwen du hub (déjà chargé)", sub: `port 8080 · ${F.ctx(hub.n_ctx)} · aucun chargement`, hub: true }] : []),
    ...endpoints.map((e, i) => ({ spec: { kind: "endpoint", ...e }, name: e.name || e.model, sub: "API · " + e.url, ep: i })),
  ];
  el.innerHTML = `
  <div class="head"><div><h1>Lancer des tests</h1><p>Choisissez un ou plusieurs modèles et les suites : tout s'enchaîne automatiquement (chargement, banc de vitesse, tests, correction, statistiques).</p></div></div>
  <div class="grid" style="grid-template-columns:minmax(0,1fr) 360px;align-items:start">
  <div class="stack" style="gap:16px">
    <div class="card"><div class="row between"><h2>1 · Modèles</h2><div class="row"><button class="ghost sm" id="t-all">Tout</button><button class="ghost sm" id="t-none">Aucun</button><button class="sm" id="t-ep">+ API compatible OpenAI</button></div></div>
      <div class="grid g2" id="t-models">${models.map((m, i) => `<label class="card suitecard ${sel.has(JSON.stringify(m.spec)) ? "on" : ""}" style="padding:10px 12px;grid-template-columns:auto 1fr auto">
        <input type="checkbox" data-m="${i}" ${sel.has(JSON.stringify(m.spec)) ? "checked" : ""}><div><div style="font-weight:600">${esc(m.name)}</div><div class="small dim">${esc(m.sub)}</div>${m.fit ? `<div style="margin-top:4px">${fitPill(m.fit)}</div>` : ""}</div>
        <div class="small dim right">${m.runs ? m.runs + " test(s)" : m.hub ? `<span class="pill warn">hub</span>` : m.ep != null ? `<button class="ghost sm" data-del-ep="${m.ep}" title="retirer">✕</button>` : "nouveau"}</div></label>`).join("") || `<div class="empty">Aucun modèle : <a href="#/catalog">installez-en un</a>.</div>`}</div></div>
    <div class="card"><div class="row between"><h2>2 · Suites de tests</h2><div class="row" style="gap:6px">${Object.keys(SUITE_PRESETS).filter(k=>(S.sys.practical || SUITE_PRESETS[k]!==PRACTICE) && (godotReady || SUITE_PRESETS[k]!==GODOT)).map(k => `<button type="button" class="pill chip" data-sp="${esc(k)}">${k}</button>`).join("")}</div></div>
      <div class="expert-hint"><a href="#/results/pratique">Tests pratiques →</a> · ${S.sys.practical ? "10 scénarios d’outils et de MCP, puis 4 programmes Python sur 36 entrées cachées. Docker Desktop est requis pour le code intégral." : "Relance le Labo pour activer les épreuves d’outils, MCP et Python."}</div>
      <div class="expert-hint"><a href="#/results/godot">Godot 4.7.2 →</a> · ${godotReady ? "5 scripts GDScript, 30 cas exécutés dans Docker sans réseau. Profil séparé du test Complet." : Godot.restart}</div>
      <div class="expert-hint"><b>★ Expert</b> · ${ss.filter(s=>EXPERT.includes(s.id)).reduce((n,s)=>n+s.tests.length,0)} épreuves dans huit domaines. Chaque domaine pèse autant. La vitesse est mesurée séparément. <a href="#/results/expert">Classement Expert →</a></div>
      <div class="grid g3" id="t-suites">${ss.map(s => `<label class="card suitecard ${selSuites.has(s.id) ? "on" : ""}" style="padding:10px 12px">
        <span class="ico">${esc(s.icon || "🧪")}</span><div class="row" style="gap:6px"><input type="checkbox" data-s="${esc(s.id)}" ${selSuites.has(s.id) ? "checked" : ""}><b>${esc(s.name)}</b><span class="dim small">${s.generated ? "auto" : (s.tests || []).length + " tests"}</span></div>
        <div class="small muted">${esc(s.description || "")}</div></label>`).join("")}</div></div>
    <div class="card"><h2>3 · Réglages du test</h2>
      <div id="short-test" class="expert-hint" hidden>
        <b>Essai court · 5 réponses brutes</b>
        <p>Les épreuves demandent une réponse sans explication. Sélectionne uniquement Qwen4 UD Q4 pour essayer la prédiction de plusieurs jetons sur ce PC.</p>
        <label class="chk" hidden id="quick-option"><input id="quick-mtp" type="checkbox"> Activer la prédiction multi-jetons pour cet essai</label>
        <small id="quick-note" hidden>Ce profil utilise 16 384 jetons de contexte, 10 threads et un cache q8_0. Il peut ralentir la rédaction longue.</small>
      </div>
      <div class="grid g4">
        <label class="f"><span>Contexte (jetons)</span><select id="o-ctx">${[4096, 8192, 16384, 32768, 65536, 131072, 262144].map(c => `<option value="${c}">${F.ctx(c)}</option>`).join("")}</select></label>
        <label class="f"><span>Couches sur le GPU</span><input id="o-ngl" placeholder="auto" value="${esc(o.ngl)}"></label>
        <label class="f"><span title="MoE : nombre de couches dont les experts restent en RAM">Experts MoE en RAM (couches)</span><input id="o-moe" type="number" min="0" placeholder="auto" value="${esc(o.n_cpu_moe)}"></label>
        <label class="f"><span>Cache KV</span><select id="o-kv"><option value="f16">f16 (précis)</option><option value="q8_0">q8_0 (moitié)</option><option value="q4_0">q4_0 (quart)</option></select></label>
        <label class="f"><span>Réflexion (thinking)</span><select id="o-rsn"><option value="off">Désactivée (rapide)</option><option value="auto">Laisser le modèle décider</option><option value="2048">Budget 2 048 jetons</option><option value="8192">Budget 8 192 jetons</option></select></label>
        <label class="f"><span>Température</span><input id="o-temp" type="number" min="0" max="2" step="0.1" value="${o.temperature}"></label>
        <label class="f"><span>Répétitions par test</span><input id="o-rep" type="number" min="1" max="10" value="${o.repeats}"></label>
        <label class="f"><span>Délai max par réponse (s)</span><input id="o-to" type="number" min="30" step="30" value="${o.timeout}"></label>
      </div>
      <div class="row" style="margin-top:14px;gap:18px">
        <label class="chk"><input type="checkbox" id="o-bench" ${o.bench ? "checked" : ""}> llama-bench (suite Vitesse)</label>
        <label class="chk">profondeur <select id="o-depth"><option value="0">aucune</option><option value="4096">4k</option><option value="16384">16k</option></select></label>
        <label class="chk"><input type="checkbox" id="o-keep" ${o.keep_loaded ? "checked" : ""}> Garder le dernier modèle chargé (bac à sable)</label>
        <label class="chk"><input type="checkbox" id="o-proj" ${o.mmproj ? "checked" : ""}> Charger la vision (mmproj)</label>
      </div>
      <label class="chk" style="margin-top:14px" title="Les tests attendent 1 h du matin. Le serveur Qwen du hub est alors arrêté s'il ne répond à rien, et le hub le relance et t'envoie le bilan au réveil."><input type="checkbox" id="o-nuit" ${o.nuit ? "checked" : ""}> 🌙 <b>Cette nuit</b> (entre 1 h et 7 h : carte graphique libérée si Qwen ne travaille pas, bilan au réveil)</label>
      ${hub.running ? `<div class="card" style="margin-top:14px;background:rgba(var(--c-ambre-rgb),.05);border-color:rgba(var(--c-ambre-rgb),.267)"><label class="chk"><input type="checkbox" id="o-stophub" ${o.stop_hub ? "checked" : ""}> <b>Arrêter le serveur Qwen du hub avant les tests de modèles locaux</b></label>
        <div class="hint" style="margin-top:4px">Il occupe ${F.n(last().vram_used, 1)} Go de VRAM. Sans l'arrêter, les modèles testés auront peu de VRAM et les vitesses mesurées seront faussées. Claude Code sur Qwen ne répondra plus jusqu'au redémarrage depuis le hub.</div></div>` : ""}
      <details style="margin-top:12px"><summary class="small">Options avancées</summary><div class="grid g3" style="margin-top:10px">
        <label class="f"><span>Arguments llama-server en plus</span><input id="o-extra" class="mono" placeholder="ex. --ubatch-size 1024" value="${esc(o.extra_args)}"></label>
        <label class="f"><span>Jetons de réflexion autorisés en plus</span><input id="o-think" type="number" min="0" step="512" value="${o.think_tokens}"></label>
        <label class="f"><span>Multiplicateur de longueur max</span><input id="o-mts" type="number" min="0.5" max="8" step="0.5" value="${o.max_tokens_scale}"></label>
        <label class="f"><span>Étiquette de la série</span><input id="o-tag" placeholder="ex. comparatif Q4 vs Q6"></label>
      </div></details>
    </div>
  </div>
  <div class="card sticky" id="t-sum"></div>
  </div>`;
  $("#o-ctx").value = o.ctx; $("#o-kv").value = o.kv_type; $("#o-rsn").value = String(o.reasoning); $("#o-depth").value = String(o.bench_depth || 0);
  const pickedModels = () => $$("[data-m]:checked").map(c => models[+c.dataset.m]);
  const pickedSuites = () => $$("[data-s]:checked").map(c => c.dataset.s);
  const opts = () => ({ ctx: +$("#o-ctx").value, ngl: $("#o-ngl").value.trim() || "auto", n_cpu_moe: $("#o-moe").value || null, kv_type: $("#o-kv").value,
    reasoning: $("#o-rsn").value, temperature: +$("#o-temp").value, repeats: +$("#o-rep").value, timeout: +$("#o-to").value, bench: $("#o-bench").checked,
    bench_depth: +$("#o-depth").value, keep_loaded: $("#o-keep").checked, mmproj: $("#o-proj").checked, stop_hub: $("#o-stophub")?.checked || false, nuit: $("#o-nuit").checked,
    extra_args: $("#o-extra").value, think_tokens: +$("#o-think").value, max_tokens_scale: +$("#o-mts").value });
  let beforeQuick = null;
  const quickFields = {ctx:"16384", ngl:"99", moe:"41", kv:"q8_0", rsn:"2048", think:"3072", temp:"0", keep:false};
  function showQuickSettings(active) {
    if (active === Boolean(beforeQuick)) return;
    if (active) beforeQuick = {};
    for (const [k,v] of Object.entries(quickFields)) {
      const field = $("#o-"+k);
      const prop = typeof v === "boolean" ? "checked" : "value";
      if (active) beforeQuick[k] = field[prop];
      field[prop] = active ? v : beforeQuick[k];
      field.disabled = active;
    }
    if (!active) beforeQuick = null;
  }
  const quickAvailable = (pm, ps, op) => pm.length === 1 && pm[0].spec.kind === "local" &&
    /[\\/]qwen4-35b-a3b-ud-q4_k_m[\\/]Qwen4-35B-A3B-UD-Q4_K_M-00001-of-00002\.gguf$/i.test(pm[0].spec.key) &&
    ps.length === 1 && ps[0] === "diagnostic_format" && !op.extra_args.trim() && !op.mmproj &&
    /3060 Ti/i.test(S.sys.machine.gpu || "") && S.sys.machine.ram_total >= 64 && !S.sys.hub.running;
  const summary = () => {
    const pm = pickedModels(), ps = pickedSuites(), op = opts();
    $("#short-test").hidden = !ps.includes("diagnostic_format");
    const available = quickAvailable(pm,ps,op);
    $("#quick-option").hidden = !available;
    const quick = $("#quick-mtp");
    if (!available) quick.checked = false;
    $("#quick-note").hidden = !available;
    showQuickSettings(quick.checked);
    Object.assign(op, opts());
    $$("#t-models label").forEach(l => l.classList.toggle("on", $("input", l).checked));
    $$("#t-suites label").forEach(l => l.classList.toggle("on", $("input", l).checked));
    let n = 0; ps.forEach(id => { const s = ss.find(x => x.id === id); n += id === "vitesse" ? 3 : id === "contexte_long" ? Math.max(1, [2000, 8000, 16000, 32000, 64000, 120000].filter(x => x <= op.ctx * .85 - 600).length) * 3 + 1 : (s.tests || []).length; });
    n *= op.repeats;
    $$("[data-sp]",el).forEach(b => {
      const selected = SUITE_PRESETS[b.dataset.sp];
      const preset = selected === "all" ? full : selected;
      const active = preset.length === ps.length && preset.every(id => ps.includes(id));
      b.setAttribute("aria-pressed", String(active));
      b.classList.toggle("on", active);
    });
    const perTest = op.reasoning === "off" ? 6 : 25;
    const est = pm.length * (n * perTest + (pm.some(m => m.spec.kind === "local") ? 60 : 0) + (ps.includes("vitesse") && op.bench ? 90 : 0));
    const warn = [];
    if (quick.checked) warn.push("Essai MTP · 16k, 2 048 jetons de réflexion, température 0, déchargement en fin de test.");
    if (ps.includes("expert_contexte") && op.ctx < 16384) warn.push("Contexte Expert demande au moins 16 384 jetons pour les tables longues.");
    if (ps.some(id => id.startsWith("expert_")) && op.reasoning === "auto") warn.push("La réflexion libre peut épuiser la réponse. Le profil Expert réserve du temps pour la réponse finale.");
    if (ps.includes("code_integral") && !S.sys.settings.run_code) warn.push("Active l’exécution du code dans les réglages ou décoche Code intégral.");
    const godotBlock = ps.includes("godot_4") && Godot.blocked();
    if (godotBlock) warn.push(godotBlock);
    if (ps.includes("expert_code") && S.sys.settings.run_code === false) warn.push("L’exécution Python est désactivée. Le code restera sans note et la campagne sera absente du classement Expert.");
    const bigCtx = pm.filter(m => m.ctx && op.ctx > m.ctx);
    if (bigCtx.length) warn.push(`Contexte supérieur à celui d'entraînement pour ${bigCtx.map(m => esc(m.name)).join(", ")} : il sera réduit.`);
    if (pm.some(m => m.fit?.level === "trop")) warn.push("Un modèle choisi semble trop gros pour cette machine.");
    if (ps.includes("redaction") && !S.sys.settings.judge?.url) warn.push("Rédaction : aucun juge configuré, seuls des contrôles simples seront faits (Réglages).");
    if (hub.running && pm.some(m => m.spec.kind === "local") && !op.stop_hub && !op.nuit) warn.push("Le serveur du hub occupe le GPU : vitesses faussées.");
    $("#t-sum").innerHTML = `<h2>Récapitulatif</h2>
      <div class="kv"><span>Modèles</span><span>${pm.length}</span><span>Suites</span><span>${ps.length}</span><span>Tests</span><span>${n} par modèle · ${n * pm.length} au total</span><span>Durée estimée</span><span>~${F.dur(est)}</span></div>
      ${pm.length ? `<div class="small muted" style="margin-top:10px">${pm.map(m => "• " + esc(m.name)).join("<br>")}</div>` : ""}
      ${warn.map(w => `<div class="small warn" style="margin-top:8px">⚠ ${w}</div>`).join("")}
      <button class="primary" id="t-go" style="width:100%;justify-content:center;margin-top:16px;padding:10px" ${!pm.length || !ps.length || godotBlock ? "disabled" : ""}>${op.nuit ? "🌙 Programmer pour la nuit" : `▶ Lancer ${pm.length > 1 ? pm.length + " exécutions" : "le test"}`}</button>
      <div class="hint center" style="margin-top:8px">Les tests continuent même si vous fermez la fenêtre.</div>`;
    $("#t-go").onclick = launch;
  };
  let launching = false;
  const launch = async () => {
    if (launching) return;
    const pm = pickedModels(), ps = pickedSuites(), op = opts();
    if (!pm.length || !ps.length) return;
    if (ps.includes("godot_4") && Godot.blocked()) return toast(Godot.blocked(),"warn");
    if (ps.includes("code_integral") && !S.sys.settings.run_code) return toast("Active l’exécution du code dans les réglages ou décoche Code intégral.", "warn");
    const invalid = $$("input[type=number]",el).find(x => !x.checkValidity());
    if (invalid) { invalid.reportValidity(); return; }
    if (op.stop_hub && pm.some(m => m.spec.kind === "hub")) {
      return toast("Décoche l’arrêt du serveur Qwen pour pouvoir le tester.", "warn");
    }
    const quick = $("#quick-mtp").checked && quickAvailable(pm,ps,op);
    const onlyGodot = ps.length === 1 && ps.includes("godot_4");
    const onlyPractice = ps.length === PRACTICE.length && PRACTICE.every(id => ps.includes(id));
    const tag = $("#o-tag").value.trim() || (onlyGodot ? "Godot 4.7.2 · GDScript" : onlyPractice ? "Pratique · Outils + MCP + Python" : hasExpert(ps) ? "Expert v1" : quick ? "Essai court · MTP" : ps.length === 1 && ps[0] === "diagnostic_format" ? "Essai court" : "");
    const savedOptions = {...op, stop_hub:false, nuit:false};
    if (quick && beforeQuick) Object.assign(savedOptions, {ctx:+beforeQuick.ctx,ngl:beforeQuick.ngl||"auto",n_cpu_moe:beforeQuick.moe||null,
      kv_type:beforeQuick.kv,reasoning:beforeQuick.rsn,think_tokens:+beforeQuick.think,temperature:+beforeQuick.temp,keep_loaded:beforeQuick.keep});
    if ((onlyPractice || onlyGodot) && op.reasoning==="off" && !op.extra_args.trim()) {
      op.extra_args = "--reasoning off";
    }
    if (quick) Object.assign(op,{ctx:16384,kv_type:"q8_0",threads:10,ngl:"99",n_cpu_moe:41,ubatch:1024,
      reasoning:"2048",think_tokens:3072,temperature:0,keep_loaded:false,
      extra_args:"--load-mode none --spec-type draft-mtp --spec-draft-n-max 3 --spec-draft-n-ubatch 512 -ctkd q8_0 -ctvd q8_0"});
    launching = true;
    try {
      if (op.stop_hub && !await confirmDlg("Libérer la carte graphique ?", "Le serveur Qwen sera arrêté pour les tests. Les conversations en cours pourraient être interrompues.", "Confirmer", true)) return;
      if (!el.isConnected) return;
      const submit = $("#t-go",el);
      submit.disabled = true; submit.textContent = "Ajout à la file…";
      const r = await api.post("/jobs", { models: pm.map(m => m.spec), suites: ps, options: op, tag });
      store.set("lastModels", pm.map(m => m.spec)); store.set("lastSuites", ps);
      store.set("lastOpts", savedOptions);
      toast(`${r.runs.length} test${r.runs.length>1 ? "s" : ""} en file`, "good");
      if (el.isConnected) go("#/queue");
    } catch (e) { fail(e); }
    finally { launching = false; if (el.isConnected) summary(); }
  };
  el.addEventListener("input", summary); el.addEventListener("change", summary);
  $("#t-all").onclick = () => { $$("[data-m]").forEach(c => c.checked = true); summary(); };
  $("#t-none").onclick = () => { $$("[data-m]").forEach(c => c.checked = false); summary(); };
  $$("[data-sp]").forEach(c => c.onclick = () => { const p = SUITE_PRESETS[c.dataset.sp]; $$("[data-s]").forEach(x => x.checked = p === "all" ? full.includes(x.dataset.s) : p.includes(x.dataset.s));
    $("#quick-mtp").checked = false;
    showQuickSettings(false);
    if (p === PRACTICE || p === GODOT) {
      $("#o-ctx").value = "16384";
      $("#o-kv").value = "q8_0";
      $("#o-rsn").value = "off";
      $("#o-temp").value = "0";
      $("#o-mts").value = "1";
      $("#o-rep").value = "1";
    }
    if (p !== "all" && (hasExpert(p) || p.includes("diagnostic_format"))) {
      if (+$("#o-ctx").value < 16384) $("#o-ctx").value = 16384;
      $("#o-rsn").value = "2048";
      $("#o-think").value = "3072";
      $("#o-temp").value = "0";
      toast("Réglages · réflexion limitée à 2 048 jetons et température à zéro. Réglages modifiables.");
    }
    summary(); });
  $$("[data-del-ep]").forEach(b => b.onclick = e => { e.preventDefault(); const l = store.get("endpoints", []); l.splice(+b.dataset.delEp, 1); store.set("endpoints", l); render(); });
  $("#t-ep").hidden = !!S.sys.remote?.me;
  $("#t-ep").onclick = () => endpointDialog().then(ok => ok && render());
  if (profile) $$("[data-sp]",el).find(b=>SUITE_PRESETS[b.dataset.sp]===profile).click();
  else summary();
};
async function endpointDialog() {
  const r = await modal({ title: "Ajouter une API compatible OpenAI", body: `
    <p class="small muted">Tout serveur qui parle le format OpenAI : LM Studio (http://127.0.0.1:1234/v1), Ollama (http://127.0.0.1:11434/v1), vLLM, un autre llama-server, ou une API en ligne.</p>
    <div class="stack"><label class="f"><span>Adresse de base (jusqu'à /v1)</span><input id="e-url" placeholder="http://127.0.0.1:1234/v1"></label>
    <div class="row"><label class="f" style="flex:1"><span>Modèle</span><input id="e-model" list="e-models" placeholder="nom du modèle"><datalist id="e-models"></datalist></label><button class="sm" id="e-list" style="margin-top:18px">Lister</button></div>
    <label class="f"><span>Clé d'API (facultative)</span><input id="e-key" type="password"></label>
    <label class="f"><span>Nom affiché</span><input id="e-name"></label></div>`,
    buttons: [{ label: "Annuler", value: null }, { label: "Ajouter", kind: "primary", value: bg => ({ url: $("#e-url", bg).value.trim(), model: $("#e-model", bg).value.trim(), api_key: $("#e-key", bg).value, name: $("#e-name", bg).value.trim() }) }],
    onOpen: bg => { $("#e-list", bg).onclick = async () => { try { const d = await api.post("/endpoint/models", { url: $("#e-url", bg).value.trim(), api_key: $("#e-key", bg).value }); $("#e-models", bg).innerHTML = d.models.map(m => `<option>${esc(m)}</option>`).join(""); toast(d.models.length + " modèle(s) trouvé(s)"); if (d.models[0] && !$("#e-model", bg).value) $("#e-model", bg).value = d.models[0]; } catch (e) { fail(e); } }; } });
  if (!r || !r.url) return false;
  const l = store.get("endpoints", []); l.push(r); store.set("endpoints", l); return true;
}

/* ====================================================================================================== */
/*  EN COURS                                                                                               */
/* ====================================================================================================== */
PAGES.queue = async (el) => {
  await suites();
  el.innerHTML = `
  <div class="head"><div><h1>En cours</h1><p>Suivi en direct de la file de tests.</p></div><div class="row"><button class="danger" id="q-stop">■ Tout arrêter</button></div></div>
  <div class="card" id="q-cur"><div id="q-state"></div><div id="q-last"></div></div>
  <div id="q-expert" class="expert-hint" hidden></div>
  <div class="grid g2" style="margin-top:16px">
    <div class="card"><h2>Carte graphique</h2><div class="chart" id="q-gpu"></div></div>
    <div class="card"><h2>Vitesse d'écriture par réponse</h2><div class="chart" id="q-tps"></div></div>
  </div>
  <div class="grid g2" style="margin-top:16px">
    <div class="card"><h2>File d'attente</h2><div id="q-list"></div></div>
    <div class="card"><div class="row between"><h2>Journal</h2><button class="ghost sm" id="q-copy">Copier</button></div><div class="console" id="q-log"></div></div>
  </div>
  <div class="card" style="margin-top:16px"><h2>Derniers résultats de l'exécution</h2><div id="q-res"></div></div>`;
  $("#q-stop").onclick = async () => { if (await confirmDlg("Tout arrêter ?", "L'exécution en cours est annulée (les résultats déjà obtenus sont gardés) et la file est vidée.", "Tout arrêter", true)) api.post("/jobs/cancel_all").catch(fail); };
  $("#q-copy").onclick = () => { convCopy(S.logs.map(l => new Date(l.t * 1000).toLocaleTimeString("fr-FR") + " " + l.msg).join("\n")); };
  let lastRun = null, lastDone = -1, runCache = null, logN = -1, queueSignature = "";
  let queueNames = {};
  async function refreshQueue(signature) {
    try {
      const runs = await api.get("/runs");
      if (!el.isConnected || signature !== queueSignature) return;
      queueNames = Object.fromEntries(runs.map(r=>[r.id,r.model_name]));
      const active = runs.filter(r=>hasExpert(r.suites || []) && ["en cours","en attente"].includes(r.status));
      const info = $("#q-expert",el);
      info.hidden = !active.length && !expertRows(runs).length;
      info.innerHTML = `<b>★ Expert</b> · ${active.length ? active.length + " exécution" + (active.length > 1 ? "s" : "") + " à terminer" : "Campagne terminée"} · <a href="#/results/expert">Classement Expert →</a>`;
    } catch { if (queueSignature === signature) queueSignature = ""; }
  }
  onLive(async () => {
    const c = S.runner.current, q = S.runner.queue || [];
    if (!el.isConnected || !$("#q-cur")) return;
    const signature = JSON.stringify([c?.run_id, q]);
    if (signature !== queueSignature) { queueSignature = signature; refreshQueue(signature); }
    $("#q-stop").disabled = !c && !q.length;
    if (c) {
      const pct = c.total ? c.done / c.total * 100 : 0;
      setHTML($("#q-state"), `<div class="row"><span class="loader"></span><h2 style="margin:0">#${c.run_id} · ${esc(c.model)}</h2><span class="pill acc">${esc(c.phase)}</span><span class="spacer"></span>
        <span class="muted small" id="q-time"></span><button class="sm danger" onclick="api.post('/jobs/${c.run_id}/cancel').catch(fail)">Annuler</button></div>
        ${stepper(c.phase)}
        <div class="progress ${c.total ? "" : "indet"}" style="margin:4px 0 8px;height:10px"><i style="width:${pct}%"></i></div>
        <div class="row small"><span class="num">${c.done} / ${c.total || "?"} tests</span>${c.suite ? `<span class="muted">· ${esc(c.suite)} › ${esc(c.test || "")}</span>` : ""}<span class="spacer"></span>
          ${S.engine.info?.offload ? `<span class="pill">${esc(S.engine.info.offload)}</span>` : ""}${S.engine.load_time ? `<span class="pill">chargé en ${F.n(S.engine.load_time, 1)} s</span>` : ""}</div>`);
      // Le temps change chaque seconde : le garder à part laisse le bouton et le texte de la réponse en place.
      $("#q-time").textContent = `démarré il y a ${F.dur(Date.now() / 1000 - c.started)}${c.eta ? ` · fin dans ~${F.dur(c.eta)}` : ""}`;
      setHTML($("#q-last"), c.last_title ? `<div style="margin-top:12px"><div class="row small"><span class="muted">Dernière réponse :</span><b>${esc(c.last_title)}</b>${c.last_score != null ? scoreCell(c.last_score * 100) : ""}${c.last_tg ? `<span class="dim">${F.tps(c.last_tg)}</span>` : ""}</div><pre class="out" style="max-height:120px;margin-top:6px">${esc(c.last_output || "(vide)")}</pre></div>` : "");
    } else {
      setHTML($("#q-last"), "");
      setHTML($("#q-state"), `<div class="empty"><div class="big">✓</div>Aucun test en cours. ${lastRun ? `<a href="#/run/${lastRun}">Voir la dernière exécution</a> · ` : ""}<a href="#/tests">Lancer des tests</a></div>`);
    }
    liveChart($("#q-gpu"), S.samples.slice(-300), 190);
    setHTML($("#q-list"), q.length ? `<table><tbody>${q.map((id, i) => `<tr><td class="dim">${i + 1}.</td><td>${esc(S.runner.models?.[id] || queueNames[id] || "Exécution")} · #${id}${S.runner.nuits?.includes(id) ? ` <span class="pill" title="Attend la plage de nuit (1 h – 7 h)">🌙 cette nuit</span>` : ""}</td><td class="right"><button class="sm ghost danger" onclick="api.post('/jobs/${id}/cancel').catch(fail)">Retirer</button></td></tr>`).join("")}</tbody></table>` : `<div class="empty small">File vide.</div>`);
    if (S.lastLog !== logN) {
      logN = S.lastLog;
      const lg = $("#q-log"); const atBottom = lg.scrollHeight - lg.scrollTop - lg.clientHeight < 30;
      lg.innerHTML = S.logs.slice(-200).map(l => `<div><span class="t">${new Date(l.t * 1000).toLocaleTimeString("fr-FR")}</span>${esc(l.msg)}</div>`).join("");
      if (atBottom) lg.scrollTop = lg.scrollHeight;
    }
    const rid = c?.run_id ?? lastRun;
    if (rid && (rid !== lastRun || (c && c.done !== lastDone))) {
      lastRun = rid; lastDone = c?.done ?? lastDone;
      const requested = lastDone;
      try {
        const data = await api.get("/runs/" + rid + "?view=progress");
        if (rid !== lastRun || requested !== lastDone) return;
        runCache = data;
      } catch {
        if (rid === lastRun && requested === lastDone) lastDone = -1;
        return;
      }
      if (runCache && el.isConnected && $("#q-res")) {
        const rs = runCache.results.slice().reverse();
        $("#q-res").innerHTML = rs.length ? `<div class="tablewrap" style="max-height:340px"><table><thead><tr><th>Suite</th><th>Test</th><th>Score</th><th>Détail</th><th class="right">Écriture</th><th class="right">1er jeton</th></tr></thead><tbody>${rs.slice(0, 40).map(r => `<tr><td class="nowrap">${suiteIcon(r.suite)} ${esc(suiteName(r.suite))}</td><td>${esc(r.title)}</td><td>${r.score == null ? `<span class="dim">mesure</span>` : scoreCell(r.score * 100)}</td><td class="small muted" style="max-width:420px">${esc((r.detail || "").split("\n")[0])}</td><td class="right num nowrap">${F.tps(r.tg_tps)}</td><td class="right num">${F.ms(r.ttft)}</td></tr>`).join("")}</tbody></table></div>` : `<div class="empty small">Pas encore de résultat.</div>`;
        const pts = runCache.results.filter(r => r.tg_tps && !r.test_id.startsWith("bench")).map((r, i) => [i + 1, r.tg_tps]);
        Charts.line($("#q-tps"), [{ name: "écriture (j/s)", unit: "j/s", color: "var(--c-menthe)", points: pts }], { height: 190, dots: true, xfmt: v => "test " + Math.round(v), empty: "Les vitesses apparaîtront au fil des réponses" });
      }
    }
  });
};

function stepper(phase) {
  const steps = [["préparation", "Préparation"], ["llama-bench", "Banc de vitesse"], ["chargement", "Chargement du modèle"], ["tests", "Tests"], ["stats", "Statistiques"]];
  const i = steps.findIndex(s => (phase || "").startsWith(s[0]));
  return `<div class="steps" style="margin-top:12px">${steps.map((s, j) => `<span class="${j < i ? "done" : j === i ? "on" : ""}">${j < i ? "✓ " : ""}${s[1]}</span>`).join("")}</div>`;
}

/* ====================================================================================================== */
/*  RESULTATS                                                                                              */
/* ====================================================================================================== */
// Une seule exécution complète par modèle, sans fusion avec les anciennes épreuves.
function expertRows(runs) {
  const seen = new Set(), rows = [];
  for (const r of [...runs].sort((a,b) => b.id-a.id)) {
    if (r.status !== "terminé" || seen.has(r.model_key)) continue;
    const scores = r.summary?.by_suite;
    if (!scores || !EXPERT.every(k => scores[k]?.score != null && scores[k].n === scores[k].scored)) continue;
    const by_suite = Object.fromEntries(EXPERT.map(k => [k,scores[k]]));
    const score = Math.round(EXPERT.reduce((v,k) => v+scores[k].score,0)*10/EXPERT.length)/10;
    rows.push({...r, kind:r.model_kind, run_id:r.id, runs:[r.id], summary:{...r.summary,by_suite,score}});
    seen.add(r.model_key);
  }
  return rows.sort((a,b) => b.summary.score - a.summary.score);
}
function expertCsv(rows) {
  const quote = value => {
    let v = String(value ?? "");
    if (/^\s*[=+@-]/.test(v)) v = "'" + v;
    return '"' + v.replaceAll('"','""') + '"';
  };
  const table = [["Modèle","Exécution","Score Expert",...EXPERT.map(suiteName),"Écriture (j/s)"],
    ...rows.map(r => [r.model_name,r.id,r.summary.score,...EXPERT.map(k=>r.summary.by_suite[k].score),r.summary.bench_tg ?? r.summary.tg])];
  const data = "\uFEFF"+table.map(row=>row.map(quote).join(";")).join("\r\n");
  const link = document.createElement("a");
  link.download = "Hub-IA-Expert.csv";
  link.href = URL.createObjectURL(new Blob([data],{type:"text/csv;charset=utf-8"}));
  link.click();
  setTimeout(()=>URL.revokeObjectURL(link.href),30000);
}
PAGES.results = async (el, [scope]) => {
  if (scope === "pratique") return Pratique.page(el);
  if (scope === "godot") return Godot.page(el);
  const ss = await suites();
  let mode = scope === "expert" ? "expert" : store.get("lbmode", "latest"), sortK = store.get("lbsort", "score"), asc = false;
  el.innerHTML = `
  <div class="head"><div><h1>Résultats</h1><p>Classement automatique de tous les modèles testés. Cliquez sur une ligne pour le détail.</p></div>
    <div class="row"><a class="btn" href="#/results/pratique">Tests pratiques</a><a class="btn" href="#/results/godot">Godot 4.7.2</a><select id="r-mode" aria-label="Exécutions"><option value="expert">★ Expert · 8 domaines</option><option value="latest">Dernier score par suite</option><option value="best">Meilleure exécution</option></select><a class="btn" id="r-export" href="/api/export.csv">⤓ Exporter CSV</a><button id="r-cmp" disabled>⚖ Comparer la sélection</button></div></div>
  <div id="expert-ranking" class="expert-hint" hidden></div>
  <section id="expert-review" class="card review" aria-label="Analyse Expert" hidden></section>
  <div class="rank-sort"><select id="rank-by" aria-label="Trier par"></select><button id="rank-order" aria-label="Inverser le tri"></button></div>
  <div class="card" style="padding:0"><div class="tablewrap" id="r-lb"></div></div>
  <details class="fold r-graphes" id="r-graphes" ${compact.matches ? "" : "open"}><summary>Graphiques</summary>
  <div class="grid g2" style="margin-top:16px">
    <div class="card"><h2>Score selon la vitesse d'écriture</h2><div class="chart" id="r-scatter"></div><div class="hint">En haut à droite : les modèles à la fois bons et rapides.</div></div>
    <div class="card"><h2>Profil par suite (5 premiers)</h2><div class="chart" id="r-radar"></div></div>
  </div>
  <div class="grid g2" style="margin-top:16px">
    <div class="card"><h2>Vitesse d'écriture (llama-bench / API)</h2><div id="r-tg"></div></div>
    <div class="card"><h2>Score par Go de modèle (efficacité)</h2><div id="r-eff"></div></div>
  </div></details>
  <div class="card" style="margin-top:16px"><div class="row between"><h2>Historique des exécutions</h2><input id="r-filter" placeholder="Filtrer…" style="width:220px"></div><div class="tablewrap" id="r-hist"></div></div>`;
  $("#r-mode").value = mode;
  const runs = await api.get("/runs");
  if (!el.isConnected) return;
  let revision = 0, touteHistoire = false;
  $("#r-graphes",el).ontoggle = e => { if (e.target.open && e.target.dataset.vu !== "1") draw(); };
  const draw = async () => {
    const token = ++revision;
    const lb = mode === "expert" ? expertRows(runs) : await api.get("/leaderboard?mode=" + mode);
    if (!el.isConnected || token !== revision) return;
    const expert = mode === "expert";
    const hint = $("#expert-ranking",el);
    hint.hidden = !expert;
    if (expert) hint.innerHTML = `<b>Expert · ${lb.length} modèle${lb.length !== 1 ? "s" : ""}</b> · Dernière exécution terminée et notée dans les huit domaines, à poids égaux. La vitesse est hors note. <a href="#/queue">Voir la file →</a>`;
    const panel = $("#expert-review",el);
    const signature = expert ? lb.map(r=>r.id).sort().join(",") : "";
    if (signature !== panel.dataset.runs) {
      panel.dataset.runs = signature;
      Review.panel(panel,expert ? lb : []);
    }
    const button = $("#r-export",el);
    button.href = expert ? "#/results/expert" : "/api/export.csv?mode="+mode;
    button.onclick = expert ? e => { e.preventDefault(); expertCsv(lb); } : null;
    const checked = new Set($$(".r-sel:checked",el).map(c => c.value));
    const sids = ss.map(s => s.id).filter(id => lb.some(r => r.summary.by_suite[id]?.score != null));
    const keys = [["score","Score global"],["name","Modèle"],["size","Taille"],["tg","Écriture"],["pp","Lecture"],["ttft","Premier jeton"],["vram","Pic de VRAM"], ...sids.map(k => [k,suiteName(k)])];
    const by = $("#rank-by"), order = $("#rank-order");
    by.innerHTML = keys.map(([k,label]) => `<option value="${esc(k)}">Tri · ${esc(label)}</option>`).join("");
    if (!keys.some(([k]) => k === sortK)) sortK = "score";
    by.value = sortK;
    order.textContent = asc ? "↑ Croissant" : "↓ Décroissant";
    by.onchange = () => { sortK = by.value; asc = ["name","ttft"].includes(sortK); store.set("lbsort",sortK); draw(); };
    order.onclick = () => { asc = !asc; draw(); };
    const val = (r, k) => k === "score" ? r.summary.score : k === "tg" ? (r.summary.bench_tg ?? r.summary.tg) : k === "pp" ? (r.summary.bench_pp ?? r.summary.pp) : k === "ttft" ? r.summary.ttft : k === "vram" ? r.summary.vram_peak : k === "size" ? r.size_bytes : k === "name" ? r.model_name : r.summary.by_suite[k]?.score;
    lb.sort((a, b) => { const x = val(a, sortK), y = val(b, sortK); if (x == null) return 1; if (y == null) return -1; return (typeof x === "string" ? x.localeCompare(y) : x - y) * (asc ? 1 : -1); });
    const th = (k, label, cls = "") => `<th class="sort ${cls} ${sortK === k ? "on" + (asc ? " asc" : "") : ""}" data-k="${k}">${label}</th>`;
    $("#r-lb").innerHTML = lb.length ? `<table><thead><tr><th></th><th>#</th>${th("name", "Modèle")}${th("size", "Taille", "right")}${th("score", "Score global")}${sids.map(id => th(id, `<span title="${esc(suiteName(id))}">${suiteIcon(id)}<br>${esc(suiteShort(id))}</span>`, "center")).join("")}${th("tg", "Écriture", "right")}${th("pp", "Lecture", "right")}${th("ttft", "1er jeton", "right")}${th("vram", "VRAM pic", "right")}</tr></thead>
      <tbody>${lb.map((r, i) => `<tr class="click" data-run="${r.run_id}"><td><input type="checkbox" class="r-sel" aria-label="Comparer ${esc(r.model_name)}" ${checked.has(r.model_key) ? "checked" : ""} value="${esc(r.model_key)}" onclick="event.stopPropagation()"></td><td class="dim">${i + 1}</td>
        <td><b>${esc(r.model_name)}</b><div class="small dim">${esc(r.quant || "")} ${r.params_b ? "· " + F.params(r.params_b) : ""} ${r.kind === "endpoint" ? "· API" : ""} ${r.tag ? `· <span class="pill">${esc(r.tag)}</span>` : ""}</div></td>
        <td class="right num nowrap">${r.size_bytes ? F.gb(r.size_bytes) : "—"}</td><td style="min-width:150px">${scoreBar(r.summary.score)}<div class="small dim">${(n => `${n} suite${n === 1 ? "" : "s"} notée${n === 1 ? "" : "s"}${n < 3 ? ` <span class="pill warn" title="Score calculé sur peu de suites : peu comparable aux modèles testés plus largement">partiel</span>` : ""}`)(Object.values(r.summary.by_suite).filter(v => v.score != null).length)}</div></td>
        ${sids.map(id => `<td class="center r-sec">${scoreCell(r.summary.by_suite[id]?.score)}</td>`).join("")}
        <td class="right num nowrap r-tg">${F.tps(r.summary.bench_tg ?? r.summary.tg)}</td><td class="right num nowrap r-sec">${F.tps(r.summary.bench_pp ?? r.summary.pp)}</td><td class="right num r-sec">${F.ms(r.summary.ttft)}</td><td class="right num nowrap r-sec">${F.g(r.summary.vram_peak)}</td>
        <td class="r-plus"><button class="ghost" aria-expanded="false">Détails ${icon("down")}</button></td></tr>`).join("")}</tbody></table>`
      : `<div class="empty"><div class="big">🏆</div>Aucun résultat pour l'instant. <a href="#/tests">Lancer des tests</a></div>`;
    $("#r-cmp").disabled = $$(".r-sel:checked").length < 2;
    const labels = ["","","","Taille","",...sids.map(suiteShort),"Écriture","Lecture","1er jeton","Pic VRAM"];
    $$("#r-lb tr[data-run]").forEach(row => {
      [...row.cells].forEach((cell,i) => { if (labels[i]) cell.dataset.label = labels[i]; });
    });
    $$("#r-lb .r-plus button").forEach(b => b.onclick = e => { e.stopPropagation(); b.setAttribute("aria-expanded", String(b.closest("tr").classList.toggle("ouvert"))); });
    $$("#r-lb th.sort").forEach(t => t.onclick = () => { if (sortK === t.dataset.k) asc = !asc; else { sortK = t.dataset.k; asc = t.dataset.k === "name" || t.dataset.k === "ttft"; } store.set("lbsort", sortK); draw(); });
    // Un appui à côté de la petite case coche le modèle au lieu d'ouvrir la page.
    $$("#r-lb tr[data-run]").forEach(tr => tr.onclick = e => e.target.closest("td")?.cellIndex === 0 ? $(".r-sel", tr).click() : go("#/run/" + tr.dataset.run));
    $$(".r-sel").forEach(c => c.onchange = () => {
      if ($$(".r-sel:checked").length > 6) { c.checked = false; toast("Choisis jusqu’à six modèles.", "warn"); }
      $("#r-cmp").disabled = $$(".r-sel:checked").length < 2;
    });
    $("#r-cmp").onclick = () => { store.set("lbmode",mode); store.set("compare", $$(".r-sel:checked").map(c => c.value)); go("#/compare"); };
    // Graphiques repliés (téléphone) : dessinés seulement quand on les ouvre.
    if (!$("#r-graphes",el).open) { delete $("#r-graphes",el).dataset.vu; return; }
    $("#r-graphes",el).dataset.vu = "1";
    Charts.scatter($("#r-scatter"), lb.map((r, i) => ({ x: r.summary.bench_tg ?? r.summary.tg, y: r.summary.score, label: r.model_name, color: Charts.PALETTE[i % 8], onclick: () => go("#/run/" + r.run_id), extra: F.gb(r.size_bytes) })), { xlabel: "écriture (jetons/s)", ylabel: "score", ymax: 100, empty: "Il faut un score et une vitesse (suite Vitesse)" });
    const top = lb.filter(r => r.summary.score != null).slice(0, 5);
    Charts.radar($("#r-radar"), sids.map(id => ({ key: id, label: suiteShort(id) })), top.map(r => ({ name: r.model_name, values: Object.fromEntries(sids.map(id => [id, r.summary.by_suite[id]?.score])) })));
    Charts.bars($("#r-tg"), lb.filter(r => r.summary.bench_tg ?? r.summary.tg).sort((a, b) => (b.summary.bench_tg ?? b.summary.tg) - (a.summary.bench_tg ?? a.summary.tg)).map((r, i) => ({ label: r.model_name, value: r.summary.bench_tg ?? r.summary.tg, color: Charts.PALETTE[(i + 1) % 8] })), { unit: "j/s" });
    Charts.bars($("#r-eff"), lb.filter(r => r.summary.score != null && r.size_bytes).map(r => ({ label: r.model_name, value: r.summary.score / (r.size_bytes / 2 ** 30), color: "var(--c-lilas)" })).sort((a, b) => b.value - a.value), { fmt: v => v.toFixed(1), unit: "pts/Go" });
  };
  const drawHist = () => {
    if (!el.isConnected) return;
    const f = ($("#r-filter").value || "").toLowerCase();
    const rs = runs.filter(r => !f || (r.model_name + " " + r.status + " " + (r.tag || "") + " " + r.suites.join(" ")).toLowerCase().includes(f));
    const montre = compact.matches && !touteHistoire ? rs.slice(0, 10) : rs;
    $("#r-hist").innerHTML = rs.length ? `<table><thead><tr><th>#</th><th>Date</th><th>Modèle</th><th>Suites</th><th>Statut</th><th>Score</th><th class="right">Durée</th><th></th></tr></thead><tbody>
      ${montre.map(r => `<tr class="click" data-run="${r.id}"><td class="dim">${r.id}</td><td class="small nowrap">${F.date(r.created)}</td><td>${esc(r.model_name)} ${r.tag ? `<span class="pill">${esc(r.tag)}</span>` : ""}</td>
        <td class="small">${r.suites.map(s => suiteIcon(s)).join(" ")}</td><td>${statusPill(r.status)}</td><td>${scoreCell(r.summary?.score)}</td><td class="right small num">${F.dur(r.summary?.duration ?? (r.finished && r.started ? r.finished - r.started : null))}</td>
        <td class="right"><button class="ghost sm danger" data-del="${r.id}" title="supprimer">🗑</button></td></tr>`).join("")}</tbody></table>${montre.length < rs.length ? `<button class="ghost" id="r-tout">Voir les ${rs.length} exécutions</button>` : ""}` : `<div class="empty small">Aucune exécution.</div>`;
    if ($("#r-tout",el)) $("#r-tout",el).onclick = () => { touteHistoire = true; drawHist(); };
    $$("#r-hist tr[data-run]").forEach(tr => tr.onclick = () => go("#/run/" + tr.dataset.run));
    $$("#r-hist [data-del]").forEach(b => b.onclick = async e => { e.stopPropagation(); if (!await confirmDlg("Supprimer cette exécution ?", "Ses résultats et mesures sont effacés définitivement de la base.", "Supprimer", true)) return; try { await api.del("/runs/" + b.dataset.del); runs.splice(runs.findIndex(r => r.id == b.dataset.del), 1); drawHist(); draw(); } catch (e) { fail(e); } });
  };
  $("#r-mode").onchange = () => {
    mode = $("#r-mode").value;
    store.set("lbmode", mode);
    history.replaceState(null,"",mode === "expert" ? "#/results/expert" : "#/results");
    draw();
  };
  $("#r-filter").oninput = drawHist;
  await draw(); drawHist();
};

/* ---------- detail d'une execution ---------- */
PAGES.run = async (el, [id]) => {
  await suites();
  const r = await api.get("/runs/" + id);
  if (!el.isConnected) return;
  const s = r.summary || {}, o = r.options || {};
  const bySuite = s.by_suite || {};
  el.innerHTML = `
  <div class="head"><div><div class="small"><a href="#/results">← Résultats</a></div><h1>#${r.id} · ${esc(r.model_name)}</h1><p>${statusPill(r.status)} ${esc(r.quant || "")} ${r.size_bytes ? "· " + F.gb(r.size_bytes) : ""} ${r.params_b ? "· " + F.params(r.params_b) : ""} · ${F.date(r.created)} ${r.tag ? `· <span class="pill">${esc(r.tag)}</span>` : ""}</p></div>
    <div class="row"><button id="x-tag">🏷 Étiquette</button><button id="x-again">↻ Relancer</button>${r.model_kind === "local" ? `<button id="x-use" title="Choisir ce modèle pour le serveur Qwen du hub (conversations Claude Code)">⚡ Utiliser pour Claude Code</button>` : ""}${s.log ? `<button id="x-log">📜 Journal du moteur</button>` : ""}<a class="btn" href="/api/runs/${r.id}/export.json">⤓ JSON</a><button class="danger" id="x-del">🗑</button></div></div>
  ${r.error ? `<div class="card" style="border-color:rgba(var(--c-corail-rgb),.40);margin-bottom:16px"><b class="bad">Erreur</b><pre class="out" style="margin-top:8px">${esc(r.error)}</pre></div>` : ""}
  ${(s.warnings || []).map(w => `<div class="card" style="border-color:rgba(var(--c-ambre-rgb),.333);margin-bottom:12px"><span class="warn">⚠</span> ${esc(w)}</div>`).join("")}
  <div class="grid g5">
    <div class="tile"><div class="k">Score global</div><div class="v" style="color:${scoreColor(s.score)}">${F.score(s.score)}</div><div class="s">${s.passed ?? 0}/${s.tests ?? 0} tests réussis${s.marge != null ? ` · <span title="Marge d'erreur à 95 % : un écart plus petit entre deux modèles n'est pas significatif">± ${F.n(s.marge, 1)}</span>` : ""}${s.partial ? " · partiel" : ""}</div></div>
    <div class="tile"><div class="k">Écriture</div><div class="v">${F.tps(s.bench_tg ?? s.tg)}</div><div class="s">${s.bench_tg ? "llama-bench · API " + F.tps(s.tg) : "médiane des réponses"}</div></div>
    <div class="tile"><div class="k">Lecture</div><div class="v">${F.tps(s.bench_pp ?? s.pp)}</div><div class="s">${s.bench_pp ? "llama-bench pp512" : "meilleure mesure"}</div></div>
    <div class="tile"><div class="k">Premier jeton</div><div class="v">${F.ms(s.ttft)}</div><div class="s">médiane</div></div>
    <div class="tile"><div class="k">VRAM pic</div><div class="v">${F.g(s.vram_peak)}</div><div class="s">${s.load_time ? "chargement " + F.n(s.load_time, 1) + " s" : ""} ${s.engine?.offload ? "· " + esc(s.engine.offload) : ""}</div></div>
  </div>
  <div class="grid g2" style="margin-top:16px">
    <div class="card"><h2>Score par suite</h2><div id="x-suites"></div></div>
    <div class="card"><h2>Matériel pendant le test</h2><div class="chart" id="x-metrics"></div></div>
  </div>
  <div class="grid g2" style="margin-top:16px" id="x-extra"></div>
  ${s.bench?.length ? `<div class="card" style="margin-top:16px"><h2>llama-bench</h2><table><thead><tr><th>Test</th><th>Profondeur</th><th class="right">Jetons/s</th><th class="right">Écart-type</th><th class="right">Couches GPU</th></tr></thead><tbody>${s.bench.map(b => `<tr><td>${b.kind === "pp" ? "Lecture" : "Écriture"} ${b.kind}${b.n}</td><td>${b.depth || 0}</td><td class="right num"><b>${F.n(b.tps, 1)}</b></td><td class="right num">± ${F.n(b.stddev, 1)}</td><td class="right">${b.ngl == null || b.ngl < 0 ? "auto" : b.ngl}</td></tr>`).join("")}</tbody></table></div>` : ""}
  <div class="card" style="margin-top:16px"><div class="row between"><h2>Résultats détaillés (${r.results.length})</h2><div class="row"><select id="x-fs"><option value="">Toutes les suites</option>${Object.keys(bySuite).map(k => `<option value="${k}">${esc(suiteName(k))}</option>`).join("")}</select><label class="chk small"><input type="checkbox" id="x-fail"> échecs seulement</label></div></div><div id="x-res"></div></div>
  <div class="card" style="margin-top:16px"><details><summary><b>Configuration</b></summary><div class="kv small" style="margin-top:10px">
    ${Object.entries(o).map(([k, v]) => `<span>${esc(k)}</span><span class="mono">${esc(JSON.stringify(v))}</span>`).join("")}
    <span>contexte effectif</span><span class="mono">${esc(s.ctx)}</span>${s.args ? `<span>llama-server</span><span class="mono" style="word-break:break-all">${esc(s.args)}</span>` : ""}
    ${s.engine ? `<span>moteur</span><span class="mono">${esc(JSON.stringify(s.engine))}</span>` : ""}<span>jetons</span><span>${F.n(s.tokens_in, 0)} lus · ${F.n(s.tokens_out, 0)} écrits</span><span>durée</span><span>${F.dur(s.duration)}</span>
  </div></details></div>`;
  Charts.bars($("#x-suites"), Object.entries(bySuite).filter(([, v]) => v.score != null).map(([k, v]) => ({ label: suiteIcon(k) + " " + suiteName(k), sub: `${v.passed}/${v.scored}${v.marge != null ? " · ± " + F.n(v.marge, 0) : ""}`, value: v.score, color: scoreColor(v.score) })), { max: 100, empty: "Aucune suite notée (Vitesse seule ?)" });
  const t0 = r.metrics[0]?.t || 0;
  Charts.line($("#x-metrics"), [
    { name: "VRAM (Go)", unit: "Go", color: "var(--c-glace)", points: r.metrics.map(m => [m.t - t0, m.vram_used]) },
    { name: "GPU %", unit: "%", color: "var(--c-menthe)", points: r.metrics.map(m => [m.t - t0, m.gpu_util]) },
    { name: "Temp. °C", unit: "°C", color: "var(--c-ambre)", points: r.metrics.map(m => [m.t - t0, m.gpu_temp]) },
    { name: "Puissance W", unit: "W", color: "var(--c-corail)", points: r.metrics.map(m => [m.t - t0, m.gpu_power]) },
  ], { height: 200, xfmt: v => F.dur(v), area: false, legend: true, empty: "Pas de mesures" });
  // carte « aiguille » (contexte long) et points faibles
  const extra = [];
  const lc = r.results.filter(x => x.suite === "contexte_long" && /^lc\d+k_\d+$/.test(x.test_id));
  if (lc.length) {
    const sizes = [...new Set(lc.map(x => +x.test_id.match(/^lc(\d+)k/)[1]))].sort((a, b) => a - b);
    const depths = [10, 50, 90];
    const cell = (sz, d) => lc.find(x => x.test_id === `lc${sz}k_${d}`);
    extra.push(`<div class="card"><h2>Contexte long : où retrouve-t-il l'information ?</h2>
      <div class="heat" style="grid-template-columns:90px repeat(${depths.length},1fr)"><div></div>${depths.map(d => `<div class="dim">à ${d} %</div>`).join("")}
      ${sizes.map(sz => `<div class="dim" style="text-align:right">${sz}k jetons</div>${depths.map(d => { const x = cell(sz, d); return x ? `<div class="click" data-res="${r.results.indexOf(x)}" style="cursor:pointer;background:${scoreColor(x.score * 100, .22)};color:${scoreColor(x.score * 100)}">${x.score >= .999 ? "✓ trouvé" : "✗ raté"}<div class="small dim" style="font-weight:400">${F.ms(x.ttft)}</div></div>` : `<div class="dim">—</div>`; }).join("")}`).join("")}</div>
      <div class="hint" style="margin-top:8px">Un code secret est caché à 10 %, 50 % ou 90 % d'un long texte. Le temps indiqué est celui de lecture du texte (premier jeton).</div></div>`);
  }
  const weak = Object.entries(bySuite).filter(([, v]) => v.score != null).sort((a, b) => a[1].score - b[1].score);
  const fails = r.results.filter(x => x.score != null && x.score < 0.5);
  if (weak.length) extra.push(`<div class="card"><h2>Points forts et faibles</h2>
    <div class="kv"><span>Point fort</span><span>${suiteIcon(weak[weak.length - 1][0])} ${esc(suiteName(weak[weak.length - 1][0]))} ${scoreCell(weak[weak.length - 1][1].score)}</span>
    <span>Point faible</span><span>${suiteIcon(weak[0][0])} ${esc(suiteName(weak[0][0]))} ${scoreCell(weak[0][1].score)}</span>
    <span>Tests ratés</span><span>${fails.length} sur ${r.results.filter(x => x.score != null).length}</span></div>
    ${fails.length ? `<div class="small muted" style="margin-top:10px">Exemples d'échecs :</div><div class="stack" style="gap:4px;margin-top:6px">${fails.slice(0, 6).map(x => `<div class="small click" data-res="${r.results.indexOf(x)}" style="cursor:pointer">✗ <b>${esc(x.title)}</b> <span class="dim">— ${esc((x.detail || "").split("\n")[0].slice(0, 90))}</span></div>`).join("")}</div>` : ""}</div>`);
  $("#x-extra").innerHTML = extra.join("");
  if (!extra.length) $("#x-extra").remove();
  $$("#x-extra [data-res]").forEach(d => d.onclick = () => showResult(r.results[+d.dataset.res]));
  const drawRes = () => {
    const fs = $("#x-fs").value, fo = $("#x-fail").checked;
    const rs = r.results.filter(x => (!fs || x.suite === fs) && (!fo || (x.score != null && x.score < 0.999)));
    $("#x-res").innerHTML = rs.length ? `<table><thead><tr><th>Suite</th><th>Test</th><th>Score</th><th>Correction</th><th class="right">Jetons</th><th class="right">Écriture</th><th class="right">Durée</th></tr></thead><tbody>
      ${rs.map((x, i) => `<tr class="click" data-i="${r.results.indexOf(x)}"><td class="nowrap small">${suiteIcon(x.suite)} ${esc(suiteName(x.suite))}</td><td>${esc(x.title)}</td><td>${x.score == null ? `<span class="dim">mesure</span>` : scoreCell(x.score * 100)}</td>
        <td class="small muted" style="max-width:460px">${esc((x.detail || "").split("\n")[0])}</td><td class="right num small">${x.completion_tokens ?? "—"}</td><td class="right num nowrap">${F.tps(x.tg_tps)}</td><td class="right num">${F.ms(x.duration)}</td></tr>`).join("")}</tbody></table>` : `<div class="empty small">Rien à afficher.</div>`;
    $$("#x-res tr[data-i]").forEach(tr => tr.onclick = () => showResult(r.results[+tr.dataset.i]));
  };
  $("#x-fs").onchange = drawRes; $("#x-fail").onchange = drawRes; drawRes();
  if ($("#x-log")) $("#x-log").onclick = async () => { try { const l = await api.get(`/runs/${r.id}/log`); modal({ title: "Journal llama-server", wide: true, body: `<div class="small dim mono" style="margin-bottom:8px">${esc(l.path)}</div><pre class="out" style="max-height:65vh">${esc(l.text)}</pre>` }); } catch (e) { fail(e); } };
  $("#x-del").onclick = async () => { if (!await confirmDlg("Supprimer cette exécution ?", "Ses résultats et mesures sont effacés définitivement.", "Supprimer", true)) return; try { await api.del("/runs/" + r.id); go("#/results"); } catch (e) { fail(e); } };
  $("#x-tag").onclick = async () => { const t = await modal({ title: "Étiquette", body: `<input id="tg" style="width:100%" value="${esc(r.tag || "")}" placeholder="ex. Q4 contre Q6">`, buttons: [{ label: "Annuler", value: null }, { label: "Enregistrer", kind: "primary", value: bg => $("#tg", bg).value }] }); if (t != null) { await api.post(`/runs/${r.id}/tag`, { tag: t }); render(); } };
  if ($("#x-use")) $("#x-use").onclick = async () => {
    const tools = bySuite.expert_outils ?? bySuite.outils ?? bySuite.tools;
    if (!await confirmDlg("Utiliser pour Claude Code ?", `<b>${esc(r.model_name)}</b> deviendra le modèle du serveur Qwen du hub. Il sera chargé au prochain démarrage du serveur, ou tout de suite avec « Appliquer les réglages » (hub, onglet Serveur Qwen).${tools == null ? `<br><br><span class="muted small">Cette campagne ne contient pas la suite d'appels d'outils : Claude Code en a besoin.</span>` : ""}`, "Utiliser ce modèle")) return;
    try { await api.post("/server/use", { key: r.model_key }); toast(`<b>${esc(r.model_name)}</b> choisi pour le serveur Qwen`, "good"); S.local = null; } catch (e) { fail(e); }
  };
  if (r.suites.some(id=>PRACTICE.includes(id))) {
    $("#x-again").insertAdjacentHTML("beforebegin",'<a class="btn" href="#/results/pratique">Tests pratiques</a>');
  }
  if (r.suites.includes("godot_4")) {
    const again = $("#x-again",el);
    again.insertAdjacentHTML("beforebegin",'<a class="btn" href="#/results/godot">Classement Godot</a>');
    const block = Godot.blocked();
    if (block) {
      again.disabled = true;
      again.insertAdjacentHTML("afterend", `<span class="small warn">${esc(block)}</span>`);
    }
  }
  $("#x-again").onclick = async () => {
    if (r.suites.includes("godot_4") && Godot.blocked()) return toast(Godot.blocked(),"warn");
    if (!S.sys.practical && r.suites.some(id=>PRACTICE.includes(id))) return toast("Relance le Labo pour utiliser les nouvelles épreuves.", "warn");
    const spec = r.model_kind === "local" ? { kind: "local", key: r.model_key } : r.model_key.startsWith("hub:") ? { kind: "hub" } : null;
    if (!spec) { toast("Relance automatique possible seulement pour les modèles locaux et le hub", "warn"); return; }
    const btn = $("#x-again",el);
    if (!btn || btn.disabled) return;
    btn.disabled = true;
    try {
      if (o.stop_hub && !await confirmDlg("Relancer et arrêter le serveur Qwen ?", "Cette exécution avait été configurée pour arrêter le serveur. Les conversations en cours pourraient être interrompues.", "Confirmer",true)) return;
      if (!el.isConnected) return;
      await api.post("/jobs", { models: [spec], suites:r.suites, options:o, tag:r.tag });
      toast("Relancé", "good");
      if (el.isConnected) go("#/queue");
    } catch (e) { fail(e); }
    finally { btn.disabled=false; }
  };
};
function showResult(x) {
  const marker = "\n\nDiagnostic sans balises, hors note\n";
  const detail = x.detail || "";
  const split = x.suite === "godot_4" ? detail.indexOf(marker) : -1;
  const strict = split < 0 ? detail : detail.slice(0,split);
  const diagnostic = split < 0 ? "" : detail.slice(split+marker.length);
  modal({ title: `${esc(suiteName(x.suite))} › ${esc(x.title)}`, wide: true,
    onOpen: dialog => {
      const title = $("h2",dialog);
      title.tabIndex = -1;
      title.focus({preventScroll:true});
      $(".modal",dialog).scrollTop = 0;
    }, body: `
    <div class="row" style="margin-bottom:10px">${x.score == null ? `<span class="pill">${PRACTICE.includes(x.suite) || GODOT.includes(x.suite) ? "Non évalué" : "mesure"}</span>` : scoreCell(x.score * 100)}<span class="muted small">${F.tps(x.tg_tps)} · ${x.completion_tokens ?? "?"} jetons écrits · ${x.prompt_tokens ?? "?"} lus · premier jeton ${F.ms(x.ttft)} · ${F.ms(x.duration)}</span></div>
    ${Review.detected(x) ? `<div class="expert-hint"><b>Résultat attendu trouvé · ${esc(Review.expected(x))}</b><br>Le format demandé n’a pas été respecté. La note stricte est conservée.</div>` : ""}
    <h3>Consigne</h3><pre class="out">${esc(x.prompt)}</pre>
    <h3 style="margin-top:12px">${x.suite === "godot_4" ? "Script GDScript brut" : x.suite==="code_integral" ? "Programme brut" : PRACTICE.includes(x.suite) ? "Appels, résultats et réponse" : "Réponse"}</h3>${Pratique.trace(x)}
    ${x.reasoning ? `<details style="margin-top:10px"><summary>Raisonnement (${x.reasoning.length} caractères)</summary><pre class="out">${esc(x.reasoning)}</pre></details>` : ""}
    <h3 style="margin-top:12px">${x.suite === "godot_4" ? "Correction du fichier brut" : "Correction"}</h3><pre class="out">${esc(strict)}${x.expected ? "\n\nRéponse attendue · " + esc(Review.expected(x) || x.expected) : ""}</pre>
    ${diagnostic ? `<h3 style="margin-top:12px">Diagnostic sans balises · hors note</h3><pre class="out">${esc(diagnostic)}</pre>` : ""}` });
}

/* ====================================================================================================== */
/*  COMPARER                                                                                               */
/* ====================================================================================================== */
// Une comparaison partagée par numéro conserve les mesures de ces seules exécutions.
async function compareRuns(el, ids) {
  if (ids.length !== 2 || ids[0] === ids[1] || !ids.every(id => /^[1-9]\d*$/.test(id)))
    throw new Error("Choisis deux numéros d’exécution différents.");
  const all = await api.get("/runs");
  const rows = ids.map(id => all.find(r => String(r.id) === id));
  if (rows.some(r => !r)) throw new Error("Une des deux exécutions est introuvable.");
  if (rows.every(r => r.status === "terminé")) {
    return rows.map(r => ({...r, run_id:r.id, runs:[r.id], model_key:String(r.id),
      model_name:`#${r.id} · ${r.model_name}`,
      summary:{...r.summary, vram_peak:Number(r.options.ngl) === 0 ? null : r.summary.vram_peak}}));
  }
  if (!el.isConnected) return;
  const pending = rows.filter(r => ["en cours","en attente"].includes(r.status));
  el.innerHTML = `<div class="head"><div><h1>Comparer deux exécutions</h1>
    <p>${pending.length ? "Le comparatif s’affichera ici à la fin des deux essais." : "Comparaison incomplète. Consulte les détails de chaque essai."}</p></div></div>
    <div class="grid g2">${rows.map(r => `<div class="card"><div class="row between"><a href="#/run/${r.id}">Essai #${r.id} ↗</a>${statusPill(r.status)}</div>
      <h2>${esc(r.model_name)}</h2><p class="muted">${esc(r.tag || "")}</p>
      <div data-run-progress="${r.id}">${r.status === "terminé" ? scoreBar(r.summary.score) : ""}</div></div>`).join("")}</div>`;
  if (!pending.length) return;
  let next = Date.now() + 15000;
  onLive(() => {
    if (!el.isConnected) return;
    const c = S.runner.current;
    const target = c && $(`[data-run-progress="${c.run_id}"]`,el);
    if (target) target.textContent = c.total ? `${c.done} / ${c.total} · ${c.suite || ""} · ${c.test || ""}` : c.phase;
    if (Date.now() >= next && pending.some(r => r.status === "en cours" ? c?.run_id !== r.id : !S.runner.queue?.includes(r.id))) {
      next = Infinity;
      render();
    }
  });
}

PAGES.compare = async (el, ids = []) => {
  const ss = await suites();
  const mode = ids.length ? "runs" : store.get("lbmode","latest");
  const lb = ids.length ? await compareRuns(el, ids) : mode === "expert" ? expertRows(await api.get("/runs")) : await api.get("/leaderboard?mode="+mode);
  if (!lb || !el.isConnected) return;
  let picked = ids.length ? ids : store.get("compare", lb.slice(0, 3).map(r => r.model_key)).filter(k => lb.some(r => r.model_key === k)).slice(0,6);
  el.innerHTML = `<div class="head"><div><h1>Comparer</h1><p>Choisis de 2 à 6 modèles. ${mode === "expert" ? "Expert · huit domaines à poids égaux." : mode === "best" ? "Meilleure exécution par modèle." : "Dernier score disponible pour chaque suite."}</p></div></div>
    <div class="card"><div class="row" id="cm-pick" style="gap:6px">${lb.map(r => `<button class="pill chip ${picked.includes(r.model_key) ? "on" : ""}" aria-pressed="${picked.includes(r.model_key)}" data-k="${esc(r.model_key)}">${esc(r.model_name)}</button>`).join("") || `<span class="muted">Aucun modèle testé.</span>`}</div></div>
    <div id="cm-body"></div>`;
  if (ids.length) {
    $(".head p",el).textContent = "Résultats de ces deux essais uniquement. " + (lb[0].tag === lb[1].tag ? lb[0].tag || "" : "");
    $("#cm-pick",el).innerHTML = lb.map(r => `<a href="#/run/${r.id}">Essai #${r.id} ↗</a>`).join(" · ");
  }
  const cache = new Map();
  let revision = 0;
  const draw = async () => {
    const token = ++revision;
    const rows = picked.map(k => lb.find(r => r.model_key === k)).filter(Boolean);
    if (rows.length < 2) { $("#cm-body").innerHTML = `<div class="card empty" style="margin-top:16px">Choisissez au moins deux modèles ci-dessus.</div>`; return; }
    const sids = ss.map(s => s.id).filter(id => rows.some(r => r.summary.by_suite[id]));
    const shared = sids.filter(id => rows.every(r => r.summary.by_suite[id]?.score != null));
    const average = r => shared.length ? shared.reduce((sum,id) => sum+r.summary.by_suite[id].score,0)/shared.length : null;
    const metrics = [["Suites communes", average, scoreCell, true], ["Score global", r => r.summary.score, scoreCell, null], ["Écriture (j/s)", r => r.summary.bench_tg ?? r.summary.tg, F.tps, true], ["Lecture (j/s)", r => r.summary.bench_pp ?? r.summary.pp, F.tps, true],
      ["Premier jeton", r => r.summary.ttft, F.ms, false], ["VRAM pic", r => r.summary.vram_peak, F.g, false], ["Taille", r => r.size_bytes, F.gb, false], ["Chargement", r => r.summary.load_time, v => v == null ? "—" : F.n(v, 1) + " s", false]];
    const best = (fn, hi) => { const v = rows.map(fn).filter(x => x != null); return v.length ? (hi ? Math.max(...v) : Math.min(...v)) : null; };
    $("#cm-body").innerHTML = `
      <div class="common-summary">
        <strong>${shared.length ? `${shared.length} suite${shared.length>1?"s":""} en commun` : "Aucune suite notée en commun"}</strong>
        <div class="muted small">${shared.length ? "Moyenne des mêmes suites pour chaque modèle · "+shared.map(id => esc(suiteName(id))).join(" · ") : "Le score global couvre des tests différents. Lance les mêmes suites pour comparer la qualité."}</div>
        <div class="common-scores">${shared.length ? rows.map((r,i) => `<a href="#/run/${r.run_id}"><span><i style="background:${Charts.PALETTE[i%8]}"></i>${esc(r.model_name)}</span>${scoreBar(average(r))}</a>`).join("") : ""}</div>
      </div>
      <div class="grid g2" style="margin-top:16px"><div class="card"><h2>Profil</h2><div id="cm-radar"></div></div>
      <div class="card comparison-table" style="padding:0"><table><thead><tr><th></th>${rows.map((r, i) => `<th style="color:${Charts.PALETTE[i % 8]}">${esc(r.model_name)}</th>`).join("")}</tr></thead><tbody>
        ${metrics.map(([l, fn, f, hi]) => { const b = hi==null ? null : best(fn, hi); return `<tr><td class="muted">${l}</td>${rows.map(r => `<td class="num" style="${fn(r) != null && fn(r) === b ? "font-weight:700" : ""}">${f(fn(r))}${fn(r) != null && fn(r) === b && rows.length > 1 ? " 🏅" : ""}</td>`).join("")}</tr>`; }).join("")}
        ${sids.map(id => `<tr><td class="muted">${suiteIcon(id)} ${esc(suiteName(id))}</td>${rows.map(r => `<td>${scoreCell(r.summary.by_suite[id]?.score)}</td>`).join("")}</tr>`).join("")}
      </tbody></table></div></div>
      <div class="card" style="margin-top:16px"><div class="row between"><h2>Test par test</h2><label class="chk small"><input type="checkbox" id="cm-diff"> seulement les tests où ils diffèrent</label></div><div class="tablewrap" id="cm-tests"></div></div>`;
    Charts.radar($("#cm-radar"), shared.map(id => ({ key: id, label: suiteShort(id) })), rows.map(r => ({ name: r.model_name, values: Object.fromEntries(sids.map(id => [id, r.summary.by_suite[id]?.score])) })));
    const details = $("#cm-tests",el);
    details.innerHTML = '<button id="cm-load">Afficher le détail des tests</button>';
    $("#cm-diff").disabled = true;
    const load = async () => {
      details.innerHTML = '<p><span class="loader"></span> Lecture des résultats…</p>';
      // Charger seulement sur demande, avec au plus trois lectures en parallèle.
      const ids = [...new Set(rows.flatMap(r => r.runs))].filter(id => !cache.has(id));
      async function worker() {
        while (ids.length && el.isConnected && token === revision) {
          const id = ids.shift();
          cache.set(id,await api.get("/runs/"+id+"?view=compare"));
        }
      }
      try { await Promise.all([worker(),worker(),worker()]); }
      catch (e) {
        ids.length = 0;
        if (token !== revision || !el.isConnected) return;
        details.innerHTML = '<button>Réessayer</button>';
        $("button",details).onclick = load;
        return fail(e);
      }
      if (token !== revision || !el.isConnected) return;
      $("#cm-diff").disabled = false;
      const runs = rows.map(r => r.runs.map(id => cache.get(id)));
      const resMap = runs.map(rs => { const m = {}; rs.forEach(run => run.results.forEach(x => { const k = x.suite + "/" + x.test_id; if (!m[k]) m[k] = x; })); return m; });
      const keys = [...new Set(resMap.flatMap(m => Object.keys(m)))].filter(k => (mode !== "expert" || EXPERT.includes(k.split("/")[0])) && resMap.some(m => m[k]?.score != null)).sort();
      const drawT = () => {
        const diff = $("#cm-diff").checked;
        const ks = keys.filter(k => !diff || new Set(resMap.map(m => m[k]?.score ?? "absent")).size > 1);
        if (!ks.length) { $("#cm-tests").textContent = diff ? "Aucune différence de score." : "Aucun test noté."; return; }
        $("#cm-tests").innerHTML = `<table><thead><tr><th>Suite</th><th>Test</th>${rows.map((r, i) => `<th class="center" style="color:${Charts.PALETTE[i % 8]}">${esc(r.model_name.slice(0, 22))}</th>`).join("")}</tr></thead><tbody>
          ${ks.map(k => { const any = resMap.find(m => m[k])[k]; return `<tr><td class="small nowrap">${suiteIcon(any.suite)} ${esc(suiteName(any.suite))}</td><td>${esc(any.title)}</td>${resMap.map((m, i) => `<td class="center click" data-k="${esc(k)}" data-i="${i}" style="cursor:pointer">${m[k]?.score != null ? scoreCell(m[k].score * 100) : `<span class="dim">—</span>`}</td>`).join("")}</tr>`; }).join("")}</tbody></table>`;
        $$("#cm-tests td[data-k]").forEach(td => td.onclick = () => { const x = resMap[+td.dataset.i][td.dataset.k]; if (x) showResult(x); });
      };
      $("#cm-diff").onchange = drawT; drawT();
    };
    $("#cm-load").onclick = load;
  };
  $$("#cm-pick [data-k]").forEach(c => c.onclick = () => { const k = c.dataset.k; if (picked.length >= 6 && !picked.includes(k)) return toast("Retire un modèle avant d’en ajouter un autre."); picked = picked.includes(k) ? picked.filter(x => x !== k) : picked.concat(k).slice(-6); store.set("compare", picked); $$("#cm-pick [data-k]").forEach(x => { const on = picked.includes(x.dataset.k); x.classList.toggle("on",on); x.setAttribute("aria-pressed",String(on)); }); draw(); });
  draw();
};

/* ====================================================================================================== */
/*  SUITES DE TESTS                                                                                        */
/* ====================================================================================================== */
const EVAL_TYPES = { number: "Nombre attendu", choice: "Lettre de QCM", contains: "Contient les termes", not_contains: "Ne contient pas", exact: "Réponse exacte", regex: "Expression régulière",
  words: "Nombre de mots", lines: "Nombre de lignes", upper: "Tout en majuscules", startswith: "Commence par", endswith: "Finit par", max_chars: "Longueur max", lang: "Langue",
  json: "JSON valide", python: "Code Python + tests", tool: "Appel d'outil", no_tool: "Sans appel d'outil", judge: "Note d'un juge", all: "Combinaison" };
PAGES.suites = async (el) => {
  S.suites = await api.get("/suites");
  const ss = S.suites;
  el.innerHTML = `<div class="head"><div><h1>Suites de tests</h1><p>Les suites intégrées et les vôtres (enregistrées dans ${esc(S.sys.paths.suites)}).</p></div><div class="row"><button class="primary" id="s-new">+ Nouvelle suite</button></div></div>
  <div class="grid g3">${ss.map(s => `<div class="card modelcard" data-id="${esc(s.id)}"><div class="row"><span style="font-size:22px">${esc(s.icon || "🧪")}</span><div><div class="title">${esc(s.name)}</div><div class="small dim">${s.generated ? "générée automatiquement" : (s.tests || []).length + " tests"} · ${s.builtin ? "intégrée" : "personnelle"}</div></div></div><div class="small muted">${esc(s.description || "")}</div>${s.error ? `<div class="bad small">${esc(s.error)}</div>` : ""}</div>`).join("")}</div>`;
  $$("[data-id]").forEach(c => c.onclick = () => suiteDialog(ss.find(s => s.id === c.dataset.id)));
  $("#s-new").hidden = !!S.sys.remote?.me;
  $("#s-new").onclick = () => editSuite({ name: "Ma suite", icon: "🧪", description: "", max_tokens: 512, tests: [{ title: "Exemple", prompt: "Combien font 2 + 2 ? Termine par « Réponse : <nombre> ».", eval: { type: "number", value: 4 } }] });
};
function suiteDialog(s) {
  const tests = s.tests || [];
  modal({ title: `${s.icon || ""} ${esc(s.name)}`, wide: true, body: `<p class="muted">${esc(s.description || "")}</p>
    ${s.generated ? `<p>Cette suite est générée au moment du test (dépend du contexte choisi et du type de modèle).</p>` :
      `<div class="tablewrap" style="max-height:60vh"><table><thead><tr><th>Test</th><th>Consigne</th><th>Correction</th></tr></thead><tbody>${tests.map(t => `<tr><td class="nowrap"><b>${esc(t.title || t.id)}</b></td><td class="small" style="white-space:pre-wrap">${esc(t.system ? "[système] " + t.system + "\n" : "")}${esc(t.prompt.slice(0, 400))}</td><td class="small"><span class="pill">${esc(EVAL_TYPES[t.eval.type] || t.eval.type)}</span><div class="mono dim" style="margin-top:4px;word-break:break-all">${esc(JSON.stringify(t.eval).slice(0, 160))}</div></td></tr>`).join("")}</tbody></table></div>`}`,
    buttons: S.sys.remote?.me ? [{ label: "Fermer", value: null }] : [...(!s.generated ? [{ label: s.builtin ? "Dupliquer pour modifier" : "Modifier", value: "edit" }] : []), ...(!s.builtin ? [{ label: "Supprimer", kind: "danger", value: "del" }] : []), { label: "Fermer", value: null }],
  }).then(async v => {
    if (v === "edit") editSuite(s.builtin ? { ...JSON.parse(JSON.stringify(s)), id: "", name: s.name + " (perso)" } : s);
    if (v === "del" && await confirmDlg("Supprimer la suite ?", esc(s.name), "Supprimer", true)) { await api.del("/suites/" + s.id); S.suites = []; render(); }
  });
}
function editSuite(s) {
  const json = JSON.stringify({ id: s.id || undefined, name: s.name, icon: s.icon, description: s.description, max_tokens: s.max_tokens, system: s.system, tools: s.tools, tests: s.tests }, null, 1);
  modal({ title: "Éditer la suite", wide: true, body: `
    <p class="small muted">Format JSON. Chaque test : <span class="mono">title</span>, <span class="mono">prompt</span>, <span class="mono">eval</span> (et éventuellement <span class="mono">system</span>, <span class="mono">max_tokens</span>). Correcteurs : ${Object.entries(EVAL_TYPES).map(([k, v]) => `<span class="pill mono" title="${esc(v)}">${k}</span>`).join(" ")}</p>
    <details class="small" style="margin-bottom:8px"><summary>Exemples de correcteurs</summary><pre class="out">{"type":"number","value":42,"tol":0.5}
{"type":"choice","value":"B"}
{"type":"contains","value":["Paris","France"]}        (ajouter "any":true pour « l'un des termes »)
{"type":"regex","value":"^oui\\\\W*$"}
{"type":"words","min":10,"max":20}
{"type":"json","keys":["nom","age"],"values":{"nom":"Léa"}}
{"type":"python","tests":["f(2)==4","f(0)==0"]}
{"type":"tool","name":"meteo","args":{"ville":{"re":"lyon"}}}   (suite avec "tools":[...] au format OpenAI)
{"type":"judge","criteria":"clarté, exactitude","fallback":{"type":"lang","value":"fr"}}
{"type":"all","checks":[{"type":"lines","value":3},{"type":"lang","value":"fr"}]}</pre></details>
    <textarea id="se" class="mono" style="min-height:52vh" spellcheck="false">${esc(json)}</textarea><div id="se-err" class="bad small"></div>`,
    buttons: [{ label: "Annuler", value: null }, { label: "Enregistrer", kind: "primary", value: bg => $("#se", bg).value }],
  }).then(async txt => {
    if (txt == null) return;
    try { const d = JSON.parse(txt); await api.post("/suites", d); toast("Suite enregistrée", "good"); S.suites = []; render(); }
    catch (e) { fail(e); editSuite({ ...s, ...(() => { try { return JSON.parse(txt); } catch { return {}; } })() }); }
  });
}

/* ====================================================================================================== */
/*  BAC A SABLE                                                                                            */
/* ====================================================================================================== */
// Conversations, modèles et bac à sable sont chargés avant boot.js.

/* ====================================================================================================== */
/*  REGLAGES                                                                                               */
/* ====================================================================================================== */
PAGES.settings = async (el) => {
  S.sys = await api.get("/system");
  if (S.sys.remote?.me) return phoneSettings(el);
  const st = S.sys.settings, p = S.sys.paths;
  el.innerHTML = `<div class="head"><div><h1>Réglages</h1><p>Labo LLM ${esc(S.sys.version)} · llama.cpp ${esc(S.sys.llama || "?")}</p></div><div class="row"><button class="primary" id="st-save">Enregistrer</button></div></div>
  <div class="grid g2">
    <div class="card stack"><h2>Hugging Face</h2>
      <label class="f"><span>Jeton d'accès (pour les modèles protégés)</span><input id="st-tok" type="password" placeholder="${st.has_token ? esc(st.hf_token) : "hf_…"}"></label>
      <div class="hint">Créé sur huggingface.co → Settings → Access Tokens (lecture seule suffit). Gardé uniquement dans ${esc(p.data)}\\reglages.json.</div>
      <label class="chk"><input type="checkbox" id="st-sha" ${st.verify_sha ? "checked" : ""}> Vérifier l'empreinte SHA-256 après téléchargement</label>
    </div>
    <div class="card stack"><h2>Moteur de test</h2>
      <div class="grid g3"><label class="f"><span>Contexte par défaut</span><select id="st-ctx">${[4096, 8192, 16384, 32768, 65536].map(c => `<option value="${c}" ${c === st.default_ctx ? "selected" : ""}>${F.ctx(c)}</option>`).join("")}</select></label>
      <label class="f"><span>Threads CPU</span><input id="st-thr" type="number" min="1" value="${st.threads}"></label>
      <label class="f"><span>Port de test</span><input id="st-port" type="number" value="${st.test_port}"></label></div>
      <label class="chk"><input type="checkbox" id="st-code" ${st.run_code ? "checked" : ""}> Évaluer le code produit par les modèles. Code intégral et Godot exigent Docker Desktop en mode Linux. La limite de Code intégral est de 2 s par entrée Python.</label>
    </div>
    <div class="card stack"><h2>Juge (suite Rédaction)</h2>
      <div class="hint">Un modèle qui note les réponses ouvertes de 0 à 10. Le serveur Qwen du hub fait un bon juge.</div>
      <label class="f"><span>Adresse (OpenAI, jusqu'à /v1)</span><input id="st-jurl" value="${esc(st.judge?.url || "")}" placeholder="http://127.0.0.1:8080/v1"></label>
      <div class="row"><label class="f" style="flex:1"><span>Modèle</span><input id="st-jmodel" value="${esc(st.judge?.model || "")}"></label><label class="f" style="flex:1"><span>Clé</span><input id="st-jkey" type="password" value="${esc(st.judge?.api_key || "")}"></label></div>
      <div class="row"><button class="sm" id="st-jhub">Utiliser le serveur du hub</button><button class="sm" id="st-jtest">Tester le juge</button><button class="sm ghost" id="st-jnone">Aucun juge</button></div>
    </div>
    <div class="card stack"><h2>Estimations de vitesse</h2>
      <div class="hint">Servent au catalogue pour estimer la vitesse d'écriture avant téléchargement.</div>
      <div class="row"><label class="f" style="flex:1"><span>Bande passante VRAM (Go/s)</span><input id="st-gbw" type="number" value="${st.gpu_bandwidth_gbs}"></label><label class="f" style="flex:1"><span>Bande passante RAM (Go/s)</span><input id="st-rbw" type="number" value="${st.ram_bandwidth_gbs}"></label></div>
    </div>
    <div class="card stack"><h2>Dossiers de modèles</h2>
      <div class="kv small"><span>Principal</span><span class="mono">${esc(p.models)}</span></div>
      <label class="f"><span>Dossiers supplémentaires à scanner (un par ligne, ex. LM Studio)</span><textarea id="st-dirs" class="mono" style="min-height:60px">${esc((st.extra_model_dirs || []).join("\n"))}</textarea></label>
    </div>
    ${remoteCard()}
    <div class="card stack"><h2>Application</h2>
      <label class="f"><span>Fermer automatiquement après (minutes sans fenêtre, si rien ne tourne ; 0 = jamais)</span><input id="st-quit" type="number" min="0" value="${st.auto_quit_minutes}"></label>
      <div class="kv small"><span>Données</span><a href="#" data-open="${esc(p.data)}" class="mono">${esc(p.data)}</a><span>llama.cpp</span><a href="#" data-open="${esc(p.llama)}" class="mono">${esc(p.llama)}</a><span>Suites perso</span><a href="#" data-open="${esc(p.suites)}" class="mono">${esc(p.suites)}</a></div>
      <div class="hint">API locale pour le hub : http://127.0.0.1:8765/api (ping, system, local, leaderboard, jobs, runs…)</div>
      <div class="row">${S.sys.hub.running ? `<button class="danger" onclick="stopHub()">Arrêter le serveur Qwen du hub</button>` : ""}<span class="spacer"></span><button class="danger" id="st-quitnow">Quitter le Labo</button></div>
    </div>
  </div>`;
  $$("[data-open]").forEach(a => a.onclick = e => { e.preventDefault(); api.post("/open", { path: a.dataset.open }).catch(fail); });
  if ($("#st-remote")) $("#st-remote").onchange = async e => {
    const on = e.target.checked;
    if (on && !await confirmDlg("Ouvrir l'accès depuis le téléphone ?", `Le Labo écoutera aussi sur l'adresse Tailscale de ce PC : seuls vos appareils connectés à votre réseau Tailscale peuvent l'atteindre, et ils devront saisir le code d'accès.<br><br>Windows peut demander d'autoriser Python sur le réseau : acceptez pour les réseaux <b>privés</b>. Tant que l'accès est ouvert, le Labo ne se ferme plus tout seul.`, "Ouvrir l'accès")) { e.target.checked = false; return; }
    try { const r = await api.post("/settings", { remote_enabled: on }); if (on && !r.remote.running) toast("Accès impossible : " + esc(r.remote.error || "?"), "bad", 9000); S.sys = await api.get("/system"); render(); } catch (err) { fail(err); }
  };
  if ($("#st-newcode")) $("#st-newcode").onclick = async e => {
    e.preventDefault();
    if (!await confirmDlg("Nouveau code ?", "Les téléphones déjà connectés devront saisir le nouveau code.", "Changer le code")) return;
    try { await api.post("/remote/code"); S.sys = await api.get("/system"); render(); } catch (e) { fail(e); }
  };
  if ($("#st-appareils")) {
    const montrer = ({appareils}) => {
      const box = $("#st-appareils");
      if (!box) return;
      box.innerHTML = `<h3>Téléphones enregistrés</h3>` + (appareils.length ? appareils.map(a => `<div class="appareil"><span><b>${esc(a.nom)}</b><small>Ajouté le ${F.date(a.cree)} · vu le ${F.date(a.vu)}</small></span><button class="danger" data-retirer="${esc(a.id)}">Retirer</button></div>`).join("")
        : `<div class="hint">Aucun. Un téléphone apparaît ici après avoir saisi le code.</div>`);
      $$("[data-retirer]",box).forEach(b => b.onclick = async () => {
        if (!await confirmDlg("Retirer ce téléphone ?", "Il est déconnecté tout de suite et devra saisir le code à nouveau. S’il est perdu, change aussi le code.", "Retirer", true)) return;
        try { montrer(await api.post("/remote/revoquer", {id:b.dataset.retirer})); } catch (e) { fail(e); }
      });
    };
    api.get("/remote/appareils").then(montrer).catch(() => { });
  }
  if ($("#st-qr")) api.post("/remote/qr").then(r => { if ($("#st-qr")) $("#st-qr").innerHTML = r.svg; }).catch(() => { });
  if ($("#st-copyurl")) $("#st-copyurl").onclick = e => { e.preventDefault(); navigator.clipboard.writeText(S.sys.remote.url).then(() => toast("Adresse copiée", "good")); };
  $("#st-jhub").onclick = () => { $("#st-jurl").value = "http://127.0.0.1:8080/v1"; $("#st-jmodel").value = (S.sys.hub.models || ["claude-sonnet-4-5"])[0]; };
  $("#st-jnone").onclick = () => { $("#st-jurl").value = ""; $("#st-jmodel").value = ""; };
  $("#st-jtest").onclick = async () => {
    const b = $("#st-jtest"); b.innerHTML = `<span class="loader"></span> Test…`;
    try {
      await api.post("/settings", { judge: { url: $("#st-jurl").value.trim(), model: $("#st-jmodel").value.trim(), api_key: $("#st-jkey").value } });
      const r = await api.post("/judge/test"); toast(`Juge opérationnel : ${esc(r.detail.slice(0, 120))}`, "good", 8000);
    } catch (e) { fail(e); }
    b.textContent = "Tester le juge";
  };
  $("#st-quitnow").hidden = embedded;
  $("#st-quitnow").onclick = async () => { if (await confirmDlg("Quitter le Labo LLM ?", "Les tests et téléchargements en cours sont arrêtés (les téléchargements reprendront au prochain lancement).", "Quitter", true)) { await api.post("/quit"); document.body.innerHTML = `<div class="empty" style="padding-top:30vh"><div class="big">👋</div>Labo LLM fermé. Vous pouvez fermer cette fenêtre.</div>`; } };
  $("#st-save").onclick = async () => {
    const b = { default_ctx: +$("#st-ctx").value, threads: +$("#st-thr").value, test_port: +$("#st-port").value, run_code: $("#st-code").checked, verify_sha: $("#st-sha").checked,
      judge: { url: $("#st-jurl").value.trim(), model: $("#st-jmodel").value.trim(), api_key: $("#st-jkey").value }, gpu_bandwidth_gbs: +$("#st-gbw").value, ram_bandwidth_gbs: +$("#st-rbw").value,
      extra_model_dirs: $("#st-dirs").value.split("\n").map(x => x.trim()).filter(Boolean), auto_quit_minutes: +$("#st-quit").value };
    if ($("#st-tok").value) b.hf_token = $("#st-tok").value.trim();
    try { await api.post("/settings", b); toast("Réglages enregistrés", "good"); S.sys = await api.get("/system"); S.local = null; render(); } catch (e) { fail(e); }
  };
};

function remoteCard() {
  const r = S.sys.remote || {}, st = S.sys.settings;
  if (r.me) return `<div class="card stack"><h2>📱 Accès depuis le téléphone</h2><div class="hint">Vous êtes connecté depuis le téléphone. Les réglages, les suites personnalisées et la fermeture du Labo se font sur le PC.</div></div>`;
  return `<div class="card stack"><h2>📱 Accès depuis le téléphone</h2>
    <div class="hint">Suivre et lancer des tests depuis l'iPhone, par <b>Tailscale</b> (réseau privé entre vos appareils, déjà utilisé par le hub). Rien n'est ouvert sur Internet ni sur le Wi-Fi.</div>
    <label class="chk"><input type="checkbox" id="st-remote" ${st.remote_enabled ? "checked" : ""}> Ouvrir l'accès depuis le téléphone</label>
    ${st.remote_enabled ? `
      ${r.running ? `<div class="kv small"><span>Adresse</span><span><b class="mono" style="word-break:break-all">${esc(r.url)}</b> <a href="#" id="st-copyurl">copier</a></span><span>Code</span><span><b class="mono" style="font-size:16px;letter-spacing:3px">${esc(st.remote_code)}</b> <a href="#" id="st-newcode">changer</a></span></div>
        <div class="qr-tel"><div id="st-qr" class="qr-img"></div><div class="hint">Sur l'iPhone (Tailscale connecté) : visez ce QR code avec l'appareil photo, Safari s'ouvre et se connecte tout seul. Sinon : l'adresse dans Safari, puis le code (une fois tous les 30 jours). Partager › « Sur l'écran d'accueil » en fait une appli.</div></div>
        <div id="st-appareils"></div>`
      : `<div class="bad small">Pas encore ouvert : ${esc(r.error || "Tailscale ne répond pas")}. Nouvel essai toutes les 30 s.</div>`}` : ""}
  </div>`;
}
