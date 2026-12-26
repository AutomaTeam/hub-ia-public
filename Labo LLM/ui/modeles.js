const CTXS = { 65536: "64k", 131072: "128k", 262144: "256k", 524288: "512k" };
function serverBlock(m, i) {
  if (!m.server_key) return "";
  const prof = m.server_profiles || {};
  const ctxs = Object.keys(prof).map(c => `${CTXS[c] || c} : ${prof[c].ngl == null ? "auto" : prof[c].n_cpu_moe ? `experts de ${prof[c].n_cpu_moe} couches sur le CPU` : `${prof[c].ngl} couches GPU`} · ${F.n(prof[c].tg, 0)} j/s`);
  const etat = m.server_builtin ? "réglé à la main dans le hub" : ctxs.length ? "réglé : " + ctxs.join(" • ") : "réglage automatique (non mesuré)";
  return `<details class="srvbox"><summary>${icon("settings")} Serveur Qwen ${m.server_current ? `<span class="pill good">sélectionné</span>` : ""}</summary>
    <div class="small muted">${esc(etat)}</div>
    <div class="row" style="gap:6px;margin-top:6px"><button class="sm" data-act="use" data-i="${i}" ${m.server_current ? "disabled" : ""}>Utiliser pour Claude Code</button>${m.server_builtin ? "" : `<button class="sm ghost" data-act="tune" data-i="${i}" title="Essaie plusieurs répartitions carte graphique / processeur au contexte du serveur et garde la plus rapide">Régler pour le serveur</button>`}</div></details>`;
}
function tunerCard() {
  const t = S.tuner;
  if (!t) return "";
  const run = t.status === "en cours";
  const rows = (t.trials || []).map(x => `<tr><td>${esc(x.label)}</td><td class="num">${x.ok ? F.n(x.tg, 1) : "—"}</td><td class="num">${x.ok ? F.n(x.pp, 0) : "—"}</td><td class="num">${x.vram != null ? F.n(x.vram, 1) + " Go" : "—"}</td><td class="small ${x.ok && !x.overflow ? "" : "bad"}">${x.ok ? (x.overflow ? "mémoire de la carte pleine" : esc(x.offload || "ok")) : esc(x.error || "échec")}</td></tr>`).join("");
  return `<div class="card" style="margin-bottom:16px"><div class="row between"><h2>Réglage pour le serveur Qwen : ${esc(t.model)} · ${esc(CTXS[t.ctx] || t.ctx)}</h2>
    ${run ? `<button class="sm danger" id="tu-cancel">Annuler</button>` : `<span class="pill ${t.status === "terminé" ? "good" : "bad"}">${esc(t.status)}</span>`}</div>
    <div class="small muted" style="margin:4px 0 8px">${run ? esc(t.phase) + ` · ${t.done}/${t.total} essais` : t.status === "terminé" ? `Retenu : <b>${esc(t.best?.libelle || "")}</b> (${F.n(t.best?.tg, 1)} j/s en écriture). Le serveur Qwen l'utilisera à son prochain démarrage avec ce modèle et ce contexte.` : esc(t.error || "")}</div>
    ${run && t.total ? `<div class="progress"><i style="width:${t.done / t.total * 100}%"></i></div>` : ""}
    ${rows ? `<div class="tablewrap"><table class="small" style="margin-top:8px"><tr><th>Répartition</th><th class="num">Écriture j/s</th><th class="num">Lecture j/s</th><th class="num">VRAM</th><th></th></tr>${rows}</table></div>` : ""}</div>`;
}
async function tuneDialog(m) {
  const info = await api.get("/server");
  const hub = S.sys?.hub?.running;
  const v = await modal({ title: "Régler pour le serveur Qwen", body: `
    <p><b>${esc(m.name)}</b> : le Labo démarre le modèle plusieurs fois au contexte choisi, avec différentes répartitions entre la carte graphique et le processeur, mesure les vitesses et garde la plus rapide. Le serveur Qwen du hub l'utilisera ensuite pour ce modèle.</p>
    <div class="row" style="gap:10px;margin:10px 0"><span>Contexte</span><select id="tu-ctx">${Object.entries(CTXS).map(([c, l]) => `<option value="${c}" ${+c === info.ctx ? "selected" : ""}>${l}${+c === info.ctx ? " (celui du serveur)" : ""}</option>`).join("")}</select></div>
    ${hub ? `<label class="row" style="gap:8px"><input type="checkbox" id="tu-hub"> Arrêter le serveur Qwen du hub pendant le réglage (il occupe la carte graphique)</label>` : ""}
    <p class="small muted">Durée : de 1 à 2 minutes par essai pour un gros modèle (5 à 8 essais). Les tests du Labo attendent la fin.</p>`,
    buttons: [{ label: "Annuler", value: null }, { label: "Lancer le réglage", kind: "primary", value: bg => ({ ctx: +$("#tu-ctx", bg).value, stop_hub: !!$("#tu-hub", bg)?.checked }) }] });
  if (!v) return;
  try { S.tuner = await api.post("/server/tune", { key: m.key, ...v }); toast("Réglage du serveur lancé", "good"); render(); } catch (e) { fail(e); }
}


function modelSearch(query) {
  const clean = text => text.normalize("NFD").replace(/[\u0300-\u036f]/g, "").toLowerCase();
  const words = clean(query.trim()).split(/\s+/);
  return fields => {
    const haystack = clean(fields.join(" "));
    return words.every(w => haystack.includes(w));
  };
}

function prepareModels(models, play = false) {
  const specs = models.map(m => ({ kind: "local", key: m.key }));
  store.set(play ? "play" : "preselect", play ? specs[0] : specs);
  go(play ? "#/playground" : "#/tests");
}

const modelStar = '<svg aria-hidden="true" class="symbol" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round"><path d="m12 2 3 6.5 7 .9-5.2 5 1.4 7-6.2-3.5-6.2 3.5 1.4-7-5.2-5 7-.9z"/></svg>';

// Les réglages sont propres au modèle. Ils ne modifient pas les autorisations du Hub.
const capabilityLabels = { vision:"Vision", tools:"Outils" };
function modelCapabilities(m, i) {
  const c = m.capabilities;
  if (!c) return "";
  const controls = [], notes = [], unavailable = [];
  for (const [key,label] of Object.entries(capabilityLabels)) {
    const available = c[key+"_available"] === true;
    const enabled = available && c[key] === true;
    const state = !available ? "Indisponible" : enabled ? (key === "vision" ? "Activée" : "Activés") :
      (key === "vision" ? "Désactivée" : "Désactivés");
    const note = c[key+"_note"] || (key === "vision" ? "Analyse des images jointes à la conversation." : "Utilisation des outils dans une conversation.");
    const id = `lib-${key}-${i}`;
    controls.push(`<button type="button" class="lib-switch" role="switch" data-act="capability" data-cap="${key}"
      aria-label="${label} · ${esc(m.name)}" aria-checked="${enabled}" aria-describedby="${id}" title="${esc(note)}" ${available ? "" : "disabled"}>
      <span>${label}<small>${state}</small></span><i aria-hidden="true"></i></button>`);
    (available ? notes : unavailable).push(`<div id="${id}"><b>${label}</b> · ${esc(note)}</div>`);
  }
  return `<div class="lib-caps" role="group" aria-label="Conversations Qwen · ${esc(m.name)}">
    ${notes.length ? `<details class="lib-cap-info"><summary>Conversations Qwen</summary>
      <div class="lib-cap-notes">${notes.join("")}
        ${c.tools_available ? "<div>Activer les outils n’accorde aucune autorisation supplémentaire.</div>" : ""}
      </div></details>` : '<div class="small muted">Conversations Qwen</div>'}
    <div class="lib-switches">${controls.join("")}</div>
    ${unavailable.length ? `<div class="lib-cap-notes">${unavailable.join("")}</div>` : ""}
  </div>`;
}

PAGES.local = async el => {
  let ms = await localModels(true);
  if (!el.isConnected) return;
  const remote = S.sys.remote?.me;
  const favs = new Set(store.get("modelFavorites", [])), picked = new Set();
  const nameOrder = new Intl.Collator("fr", { numeric:true, sensitivity:"base" });
  const sorters = {
    name: (a,b) => nameOrder.compare(a.name,b.name),
    big: (a,b) => (b.bytes || 0) - (a.bytes || 0),
    small: (a,b) => (a.bytes || 0) - (b.bytes || 0),
    context: (a,b) => (b.ctx_train || 0) - (a.ctx_train || 0),
    speed: (a,b) => (b.fit?.est_tg || 0) - (a.fit?.est_tg || 0),
    runs: (a,b) => (b.runs || 0) - (a.runs || 0)
  };
  const filters = {
    all: () => true, gpu: m => m.fit?.level === "gpu", mixte: m => m.fit?.level === "mixte",
    untested: m => !m.runs, vision: m => m.capabilities?.vision_available ?? !!m.mmproj,
    tools: m => m.capabilities?.tools_available, server: m => m.server_key,
    issue: m => m.complete === false || m.error || m.fit?.level === "trop"
  };
  el.classList.add("library");
  el.innerHTML = `<div class="head"><div><h1>Mes modèles</h1><p><span id="l-total"></span>
    ${remote ? "" : ` · <a href="#" id="l-open" title="${esc(S.sys.paths.models)}">Ouvrir le dossier</a>`}</p></div>
    <div class="row">${hubWindow ? '<button id="l-native">Modèles et disque</button>' : ""}
    <button id="l-refresh">Actualiser</button><a class="btn" href="#/downloads" title="Téléchargements" aria-label="Téléchargements">${icon("downloads")}</a>
    <a class="btn lib-add" href="#/catalog">+ Ajouter</a></div></div>
    <div id="l-tuner"></div>
    <div id="l-tools" class="lib-tools">
      <label class="lib-search">${icon("catalog")}<input type="search" id="l-q" aria-label="Rechercher un modèle" placeholder="Nom, archi., quantification…" autocomplete="off"></label>
      <button id="l-stars" aria-label="Favoris" aria-pressed="false">${modelStar} Favoris</button>
      <select id="l-filter" aria-label="Filtrer les modèles">
        <option value="all">Tous</option><option value="gpu">Tout sur GPU</option><option value="mixte">GPU + CPU</option>
        <option value="vision">Vision</option><option value="tools">Outils</option><option value="untested">Jamais testés</option><option value="server">Serveur Qwen</option><option value="issue">À vérifier</option>
      </select>
      <select id="l-sort" aria-label="Trier les modèles">
        <option value="name">Nom A–Z</option><option value="small">Taille ↑</option><option value="big">Taille ↓</option>
        <option value="context">Contexte ↓</option><option value="speed">Vitesse ↓</option><option value="runs">Tests ↓</option>
      </select>
    </div>
    <div id="l-select" class="row lib-select">
      <label class="chk"><input type="checkbox" id="l-all" aria-label="Sélectionner tous les modèles affichés"> <span id="l-count" role="status"></span></label>
      <button class="sm ghost" id="l-clear" hidden>Tout désélectionner</button>
      <button class="primary" id="l-test" disabled>Tester la sélection</button>
    </div>
    <p id="l-legacy" class="small dim" hidden>Relancez le Labo sur le PC pour gérer Vision et Outils.</p>
    <div class="grid" id="l-grid"></div>
    <div class="card empty lib-empty" id="l-empty" hidden>${icon("local")}<h2>Aucun modèle installé</h2>
      <p>Choisissez un modèle GGUF dans le catalogue ou actualisez la liste après un ajout sur le PC.</p>
      <a class="btn" href="#/catalog">Parcourir le catalogue</a></div>
    <div class="card empty lib-empty" id="l-no" hidden><h2>Aucun modèle trouvé</h2><p></p><button>Effacer les filtres</button></div>`;
  const grid = $("#l-grid"), search = $("#l-q"), filter = $("#l-filter"), sort = $("#l-sort"), stars = $("#l-stars");
  const all = $("#l-all"), clear = $("#l-clear"), test = $("#l-test"), reload = $("#l-refresh");
  const order = store.get("modelSort", "name");
  if (Object.hasOwn(sorters, order)) sort.value = order;
  let visible = [], cards = [];
  function build() {
    $("#l-total").textContent = `${ms.length} modèle${ms.length > 1 ? "s" : ""} · ${F.gb(ms.reduce((sum,m) => sum + (m.bytes || 0), 0))}`;
    $("#l-empty").hidden = !!ms.length;
    $("#l-legacy").hidden = !ms.some(m => !m.capabilities);
    $('option[value="tools"]',filter).disabled = !ms.some(m => m.capabilities);
    $("#l-tools").hidden = $("#l-select").hidden = !ms.length;
    const keys = new Set(ms.map(m => m.key));
    for (const k of picked) if (!keys.has(k)) picked.delete(k);
    grid.innerHTML = ms.map((m,i) => `
      <article class="card modelcard" data-i="${i}">
        <div class="lib-title">
          <label class="title"><input type="checkbox" class="l-sel" data-i="${i}" aria-label="Sélectionner ${esc(m.name)}">${esc(m.name)}</label>
          <button class="ghost lib-star" data-act="fav" aria-pressed="${favs.has(m.key)}" aria-label="Favori · ${esc(m.name)}" title="Favori sur cet appareil">${modelStar}</button>
        </div>
        <div class="meta"><span class="pill acc">${esc(m.quant || "GGUF")}</span><span class="pill">${F.gb(m.bytes)}</span>
        ${m.params_b ? `<span class="pill">${F.params(m.params_b,m.active_b)}</span>` : ""}
        ${m.experts ? `<span class="pill teal">MoE ${esc(m.experts_used)}/${esc(m.experts)}</span>` : ""}
        ${!m.capabilities && m.mmproj ? '<span class="pill teal">Vision</span>' : ""}
        ${m.used_by_hub ? '<span class="pill warn">Utilisé par le Hub</span>' : ""}</div>
        <div class="row between small muted">${fitPill(m.fit)}<span>${m.runs ? m.runs+" test"+(m.runs>1?"s":"") : "Jamais testé"}</span></div>
        ${m.complete === false ? '<a class="bad small" href="#/downloads">Fichiers manquants · Voir les téléchargements</a>' : ""}
        ${m.error ? `<div class="bad small">${esc(m.error)}</div>` : ""}
        <details class="lib-options"><summary>Options</summary>
        <div class="lib-specs small muted"><span>${esc(m.arch || "—")} · ${m.layers != null ? F.n(m.layers,0)+" couches" : "couches inconnues"}</span>
          <span title="Contexte entraîné · ${F.n(m.ctx_train,0)} jetons">Contexte ${F.ctx(m.ctx_train)}</span></div>
        ${modelCapabilities(m,i)}
        ${serverBlock(m,i)}
        </details>
        <div class="row lib-actions"><button class="sm" data-act="test">${icon("tests")}Tester</button>
          <button class="sm" data-act="play">${icon("playground")}Essayer</button><span class="spacer"></span>
          ${remote ? "" : '<button class="sm ghost" data-act="open" title="Ouvrir le dossier">Dossier</button>'}
          <button class="sm ghost danger" data-act="del" aria-label="Supprimer ${esc(m.name)}" ${m.used_by_hub ? 'disabled title="Utilisé par le Hub"' : 'title="Supprimer"'}>
            <svg class="symbol" aria-hidden="true" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"><path d="M3 6h18M9 6V3h6v3m-9 0 1 15h10l1-15m-8 4v7m4-7v7"/></svg></button>
        </div>
      </article>`).join("");
    cards = $$(".modelcard",grid);
    draw();
  }
  function selection() {
    const n = visible.filter(m => picked.has(m.key)).length, hidden = picked.size - n;
    all.disabled = !visible.length;
    all.checked = !!visible.length && n === visible.length;
    all.indeterminate = !!n && !all.checked;
    $("#l-count").textContent = `${visible.length} affiché${visible.length > 1 ? "s" : ""}` + (hidden ? ` · ${hidden} hors filtre` : "");
    test.disabled = clear.hidden = !picked.size;
    test.textContent = picked.size ? `Tester (${picked.size})` : "Tester la sélection";
    cards.forEach((card,i) => {
      const active = picked.has(ms[i].key);
      $(".l-sel",card).checked = active;
      card.classList.toggle("selected",active);
    });
  }
  function draw() {
    const match = modelSearch(search.value), onlyFav = stars.getAttribute("aria-pressed") === "true";
    const sorted = ms.map((m,i) => ({m,i})).sort((a,b) => sorters[sort.value](a.m,b.m));
    visible = [];
    sorted.forEach(({m,i}, index) => {
      const show = (!onlyFav || favs.has(m.key)) && filters[filter.value](m) &&
        match([m.name,m.arch,m.alias,m.quant,m.repo,m.fit?.label,filters.vision(m) ? "vision" : "",filters.tools(m) ? "outils tools" : ""]);
      cards[i].hidden = !show;
      if (show) visible.push(m);
      if (grid.children[index] !== cards[i]) grid.insertBefore(cards[i],grid.children[index]);
    });
    $("#l-no").hidden = !ms.length || !!visible.length;
    $("#l-no p").textContent = onlyFav && !ms.some(m => favs.has(m.key)) ? "Touchez l’étoile d’un modèle pour le retrouver ici." : "Essayez un autre nom ou élargissez les filtres.";
    selection();
  }
  search.oninput = filter.onchange = draw;
  sort.onchange = () => { store.set("modelSort",sort.value); draw(); };
  stars.onclick = () => { stars.setAttribute("aria-pressed", stars.getAttribute("aria-pressed") !== "true"); draw(); };
  $("#l-no button").onclick = () => { search.value = ""; filter.value = "all"; stars.setAttribute("aria-pressed","false"); draw(); };
  all.onchange = () => { visible.forEach(m => all.checked ? picked.add(m.key) : picked.delete(m.key)); selection(); };
  clear.onclick = () => { picked.clear(); selection(); };
  test.onclick = () => prepareModels(ms.filter(m => picked.has(m.key)));
  grid.onchange = e => {
    const cb = e.target.closest(".l-sel");
    if (!cb) return;
    const key = ms[cb.dataset.i].key;
    cb.checked ? picked.add(key) : picked.delete(key);
    selection();
  };
  if (hubWindow) $("#l-native").onclick = () => hubWindow.postMessage("section:fichiers");
  if (!remote) $("#l-open").onclick = e => { e.preventDefault(); api.post("/open", { path:S.sys.paths.models }).catch(fail); };
  async function refresh() {
    if (reload.disabled || !el.isConnected) return;
    reload.disabled = true;
    try {
      ms = await localModels(true);
      if (el.isConnected) build();
    } catch (e) { fail(e); }
    finally { reload.disabled = false; }
  }
  reload.onclick = refresh;
  // Un seul envoi à la fois par modèle. L'état affiché reste celui confirmé par le PC.
  const saving = new Set();
  async function changeCapability(m, button, card) {
    const key = button.dataset.cap;
    if (saving.has(m.key) || !m.capabilities?.[key+"_available"]) return;
    if (reload.disabled && !saving.size) return toast("Actualisation en cours. Réessayez dans un instant.");
    const group = $(".lib-caps",card);
    saving.add(m.key);
    reload.disabled = true;
    group.setAttribute("aria-busy","true");
    $$(".lib-switch",group).forEach(b => b.setAttribute("aria-disabled","true"));
    button.setAttribute("aria-busy","true");
    try {
      const updated = await api.post("/capabilities", { key:m.key, [key]:!m.capabilities[key] });
      if (typeof updated?.[key] !== "boolean") throw new Error("Le PC n’a pas confirmé le réglage.");
      m.capabilities = updated;
      const cached = S.local?.find(x => x.key === m.key);
      if (cached) cached.capabilities = updated;
      if (card.isConnected) {
        const focused = document.activeElement?.closest(".lib-switch");
        const open = $("details",group)?.open;
        const next = h(modelCapabilities(m,card.dataset.i));
        if (open && $("details",next)) $("details",next).open = true;
        group.replaceWith(next);
        if (focused && group.contains(focused)) $(`[data-cap="${focused.dataset.cap}"]`,next)?.focus({preventScroll:true});
        draw();
      }
      const hint = key === "vision" ? "Appliquer les réglages du serveur depuis le Hub." :
        "À la prochaine conversation. Les autorisations restent inchangées.";
      toast(`<b>${capabilityLabels[key]} · ${esc(m.name)}</b><br>${hint}`,"good",7000);
    } catch (err) {
      group.removeAttribute("aria-busy");
      button.removeAttribute("aria-busy");
      $$(".lib-switch",group).forEach(b => b.removeAttribute("aria-disabled"));
      fail(err);
    } finally {
      saving.delete(m.key);
      reload.disabled = !!saving.size;
    }
  }
  grid.onclick = async e => {
    const card = e.target.closest(".modelcard"), b = e.target.closest("[data-act]");
    if (!card) return;
    if (!b) {
      if (!e.target.closest("details,label,input,a,.lib-caps") && !window.getSelection()?.toString()) $(".l-sel",card).click();
      return;
    }
    const m = ms[card.dataset.i];
    if (b.dataset.act === "capability") return changeCapability(m,b,card);
    if (b.dataset.act === "fav") {
      favs.has(m.key) ? favs.delete(m.key) : favs.add(m.key);
      store.set("modelFavorites", [...favs]);
      b.setAttribute("aria-pressed", favs.has(m.key));
      draw();
      if (card.hidden) stars.focus({preventScroll:true});
      return;
    }
    if (["play","test"].includes(b.dataset.act)) return prepareModels([m],b.dataset.act === "play");
    b.disabled = true;
    try {
      if (b.dataset.act === "open" && !remote) await api.post("/open", {path:m.path});
      if (b.dataset.act === "use") {
        if (!await confirmDlg("Utiliser pour Claude Code ?", `<b>${esc(m.name)}</b> deviendra le modèle du serveur Qwen du hub (conversations Claude Code). Il sera chargé au prochain démarrage du serveur, ou tout de suite avec « Appliquer les réglages » (hub, onglet Serveur Qwen).<br><br><span class="muted small">Claude Code a besoin d'un modèle qui sait appeler des outils : vérifiez la suite « Appels d'outils » de ce modèle.</span>`, "Utiliser ce modèle")) return;
        try { await api.post("/server/use", { key: m.key }); toast(`<b>${esc(m.name)}</b> choisi pour le serveur Qwen`, "good"); S.local = null; await refresh(); } catch (e) { fail(e); }
      }
      if (b.dataset.act === "tune") await tuneDialog(m);
      if (b.dataset.act === "del" && !m.used_by_hub) {
        if (!await confirmDlg("Supprimer ce modèle ?", `<b>${esc(m.name)}</b> (${F.gb(m.bytes)}) sera envoyé à la corbeille Windows. S’il est seul dans son dossier, tout le dossier sera envoyé à la corbeille. Les résultats de tests sont conservés.`, "Envoyer à la corbeille", true)) return;
        try { await api.post("/local/delete", { key: m.key }); toast("Modèle envoyé à la corbeille", "good"); S.local = null; await refresh(); } catch (e) { fail(e); }
      }
    } catch (err) { fail(err); }
    finally { b.disabled = false; }
  };
  build();
  let lastTuner, invalidated = false;
  const tuner = $("#l-tuner");
  tuner.onclick = e => {
    if (e.target.closest("#tu-cancel")) api.post("/server/tune/cancel", {}).catch(fail);
  };
  onLive(() => {
    if (!el.isConnected) return;
    const next = tunerCard();
    if (lastTuner !== next) { tuner.innerHTML = next; lastTuner = next; }
    if (!S.local && !invalidated) refresh();
    invalidated = !S.local && !saving.size;
  });
};

/* Les éléments de chaque transfert restent en place pendant la progression.
   Le détail déplié, le focus et les commandes ne changent pas à chaque seconde. */
PAGES.downloads = async el => {
  el.classList.add("library");
  el.innerHTML = `<div class="head"><div><h1>Téléchargements</h1><p id="d-info"></p></div>
    <div class="row"><a class="btn" href="#/local">${icon("local")} Mes modèles</a><a href="#/catalog" class="btn lib-add">+ Ajouter</a></div></div>
    <div class="lib-tools" id="d-tools"><label class="lib-search">${icon("catalog")}<input type="search" id="d-q" aria-label="Rechercher un téléchargement" placeholder="Modèle, dépôt ou fichier…" autocomplete="off"></label>
      <select id="d-filter" aria-label="Filtrer les téléchargements"></select></div>
    <div id="d-list" class="stack"></div>
    <div class="card empty lib-empty" id="d-empty" hidden>${icon("downloads")}<h2>Aucun téléchargement</h2>
      <p>Choisissez un modèle dans le catalogue pour l’installer sur le PC.</p><a class="btn" href="#/catalog">Parcourir le catalogue</a></div>
    <div class="card empty lib-empty" id="d-no" hidden><h2>Aucun transfert trouvé</h2><button>Effacer les filtres</button></div>
    <p class="small dim" id="d-note">Le PC télécharge un modèle à la fois et reprend les fichiers partiels. Vous pouvez fermer cette fenêtre en laissant le Labo actif sur le PC.</p>`;
  const list = $("#d-list"), search = $("#d-q"), filter = $("#d-filter");
  const groups = [
    ["Dans la file", ["en cours","vérification","en attente"]],
    ["En pause", ["en pause"]], ["En erreur", ["erreur"]],
    ["Terminés", ["terminé"]], ["Annulés", ["annulé"]]
  ];
  const group = d => groups.findIndex(([,states]) => states.includes(d.status));
  const buttons = {
    pause: ["Pause", ["en cours","en attente"]],
    resume: ["Reprendre", ["en pause","erreur"], "primary"],
    cancel: ["Annuler", ["en cours","en attente","en pause","erreur"], "danger"],
    test: ["Tester", ["terminé"]], play: ["Essayer", ["terminé"], "primary"],
    remove: ["Retirer de la liste", ["terminé","annulé","erreur"], "ghost"]
  };
  const labels = ["Tous les transferts", ...groups.map(g => g[0])];
  filter.innerHTML = labels.map((label,i) => `<option value="${i-1}">${label}</option>`).join("");
  const cards = new Map(), pending = new Set();
  const volume = n => !n ? "0 Mo" : n < 2**27 ? F.n(n/2**20,1)+" Mo" : F.gb(n);
  const done = d => d.status === "terminé" ? d.total : Math.max(d.done || 0, d.files.reduce((n,f) => n+(f.done||0),0));
  function makeCard(d) {
    const active = ["en cours","vérification"].includes(d.status);
    return h(`<article class="card dl-card" data-active="${active}" data-id="${esc(d.id)}">
      <div class="row"><h2>${esc(d.name)}</h2>${statusPill(d.status)}</div>
      <div class="row small muted"><a href="#/model/${encodeURIComponent(d.repo)}">${esc(d.repo)}</a><span>${F.date(d.finished || d.created)}</span></div>
      ${["annulé","terminé"].includes(d.status) ? "" : `<div role="progressbar" aria-label="${esc(d.name)}" class="progress ${d.status === "vérification" || !d.total ? "indet" : ""}"><i></i></div>`}
      <div class="row small num muted"><span class="dl-volume"></span><span class="dl-time"></span><span class="spacer"></span><span class="dl-percent"></span></div>
      ${d.error && d.status==="erreur" ? `<div class="bad small">${esc(d.error)}</div>` : ""}
      <div class="dl-foot"><details><summary>${d.files.length} fichier${d.files.length > 1 ? "s" : ""}</summary>
        ${d.files.map(f => `<div class="dl-file"><span class="mono">${esc(f.path)}</span><span class="num small muted"></span></div>`).join("")}</details>
        <div class="row">${Object.entries(buttons).filter(([,v]) => v[1].includes(d.status)).map(([a,[title,,kind]]) =>
          `<button class="sm ${kind || ""}" data-id="${esc(d.id)}" data-a="${a}">${title}</button>`).join("")}</div></div>
      </article>`);
  }
  function update(card,d) {
    const bytes = done(d), remaining = Math.max(0,d.total-bytes), bar = $(".progress",card);
    if (bar && d.total && d.status !== "vérification") {
      const percent = Math.min(100, 100*bytes/d.total);
      $("i",bar).style.width = percent+"%";
      bar.setAttribute("aria-valuenow", Math.round(percent));
      $(".dl-percent",card).textContent = F.n(percent,1)+" %";
    }
    $(".dl-volume",card).textContent = bar ? volume(bytes)+" / "+(d.total ? volume(d.total) : "—") : volume(d.total);
    $(".dl-time",card).textContent = d.status === "vérification" ? "Vérification SHA-256…" :
      d.status === "en cours" ? (d.speed > 0 ? F.n(d.speed/2**20,1)+" Mo/s"+(remaining ? " · encore ≈ "+F.dur(remaining/d.speed) : "") : "Calcul du débit…") : "";
    $$(".dl-file .num",card).forEach((span,i) => {
      const f = d.files[i];
      span.textContent = bar ? volume(f.done)+" / "+volume(f.size) : volume(f.size);
    });
  }
  function draw() {
    if (!el.isConnected) return;
    const ds = [...S.downloads], match = modelSearch(search.value);
    const queue = ds.filter(d => group(d) === 0);
    $("#d-info").textContent = queue.length ? `${queue.length} dans la file · ${volume(queue.reduce((n,d) => n+Math.max(0,d.total-done(d)),0))} à télécharger` : "Aucun transfert actif";
    $("#d-tools").hidden = $("#d-note").hidden = !ds.length;
    $("#d-empty").hidden = !!ds.length;
    labels.forEach((label,i) => {
      const title = `${label} (${i ? ds.filter(d => group(d)===i-1).length : ds.length})`;
      if (filter.options[i].text !== title) filter.options[i].text = title;
    });
    const rank = d => d.status === "en attente" ? 1 : group(d) === 0 ? 0 : ["en pause","erreur"].includes(d.status) ? 2 : 3;
    ds.sort((a,b) => rank(a)-rank(b) || (rank(a) === 1 ? a.id-b.id : b.id-a.id));
    const present = new Set(ds.map(d => d.id));
    for (const [id,entry] of cards) if (!present.has(id)) { entry.card.remove(); cards.delete(id); }
    let count = 0;
    ds.forEach((d,index) => {
      let entry = cards.get(d.id);
      if (!entry || entry.status !== d.status || entry.created !== d.created) {
        const card = makeCard(d);
        if (entry) {
          $("details",card).open = $("details",entry.card).open;
          entry.card.replaceWith(card);
        }
        entry = { card, status:d.status, created:d.created };
        cards.set(d.id,entry);
      }
      const {card} = entry;
      if (list.children[index] !== card) list.insertBefore(card,list.children[index] || null);
      card.hidden = (+filter.value !== -1 && group(d) !== +filter.value) || !match([d.name,d.alias,d.repo,...d.files.map(f => f.path)]);
      if (!card.hidden) count++;
      if (entry.bytes !== done(d) || entry.speed !== d.speed || !entry.updated) {
        update(card,d);
        entry.bytes = done(d); entry.speed = d.speed; entry.updated = true;
      }
      $$("button",card).forEach(b => b.disabled = pending.has(d.id));
    });
    $("#d-no").hidden = !ds.length || !!count;
  }
  search.oninput = filter.onchange = draw;
  $("#d-no button").onclick = () => { filter.value = "-1"; search.value = ""; draw(); };
  list.onclick = async e => {
    const b = e.target.closest("button[data-a]");
    if (!b) return;
    const id = Number(b.dataset.id), a = b.dataset.a, d = S.downloads.find(x => x.id === id);
    if (!d || pending.has(id)) return;
    pending.add(id);
    draw();
    try {
      if (a === "test" || a === "play") {
        const ms = await localModels(true);
        if (!el.isConnected) return;
        const matches = ms.filter(m => d.dest ? m.folder?.toLowerCase() === d.dest.toLowerCase() : m.alias?.toLowerCase() === d.alias?.toLowerCase());
        const m = matches.length === 1 ? matches[0] : matches.find(m => d.files.some(f => f.path.split("/").pop().toLowerCase() === m.path.split(/[\\/]/).pop().toLowerCase()));
        if (m) prepareModels([m],a === "play");
        else toast('Modèle introuvable. <a href="#/local">Vérifier mes modèles</a>', "warn");
        return;
      }
      if (a === "cancel" && !await confirmDlg("Annuler le téléchargement ?", `Les fichiers partiels de <b>${esc(d.name)}</b> seront supprimés. Pour les conserver, choisissez la pause.`, "Annuler le téléchargement", true)) return;
      if (a === "remove" && d.status === "erreur" && !await confirmDlg("Retirer de la liste ?", "Les fichiers partiels resteront sur le PC. Vous perdrez la commande de reprise.", "Retirer")) return;
      if (!el.isConnected || !S.downloads.some(x => x.id === id && x.created === d.created && buttons[a][1].includes(x.status))) return;
      await api.post(`/downloads/${id}/${a}`);
      wake();
      if (a === "remove") toast("Transfert retiré de la liste. Les fichiers sont conservés.");
    } catch (err) { fail(err); }
    finally { pending.delete(id); draw(); }
  };
  onLive(draw);
};
