/* Recherche locale. Une sélection ne démarre jamais un test ni une conversation. */
const Finder = (() => {
  const hints = {
    dashboard:"accueil machine gpu mémoire ram activité", conv:"chat discussion projets messages claude",
    local:"gguf installer disque régler serveur", catalog:"chercher installer modèle gguf",
    tests:"campagne évaluer benchmark vitesse", results:"scores classement historique",
    compare:"duel modèles", queue:"journal suivi activité file", playground:"essayer chat",
    settings:"iphone écran accueil tailscale qr code configuration", suites:"exercices questions"
  };
  const clean = s => String(s).normalize("NFD").replace(/[\u0300-\u036f]/g,"").toLowerCase().trim();
  let dialog, input, list, items = [], selected = 0, batch = 0, models = [], runs = [];
  function source() {
    const pages = NAV.filter(([id]) => id !== "sep").map(([id,,name]) => ({
      id, title:name, sub:"Ouvrir", keywords:hints[id] || "", route:id
    }));
    pages.push({id:"results", title:"Tests pratiques", sub:"Outils, MCP et code Python", keywords:"outils tool code intégral python mcp", route:"results/pratique"});
    pages.push({id:"results", title:"Godot 4.7.2", sub:"Scripts et classement", keywords:"code test GDScript moteur jeu", route:"results/godot"});
    if (hubWindow) {
      ["Discussions Windows", "Projets du Hub", "Suivi de projet", "Labo du Hub", "Applis et réglages"].forEach((title,i) => {
        if (title) pages.push({id:"dashboard", title, sub:"Hub Windows", native:i+1});
      });
    }
    const modelPages = models.map(m => ({id:"tests", title:m.name, sub:"Préparer un test · " + (m.quant || "Local"),
      route:"tests/" + encodeURIComponent(m.key), keywords:"modèle " + (m.arch || "")}));
    const runPages = runs.map(r => ({id:"results", title:r.model_name,
      sub:`Exécution #${r.id} · ${r.status} · ${F.date(r.created)}`, keywords:r.tag || "", route:"run/"+r.id}));
    return [...pages,...Workspace.find(),...modelPages,...runPages];
  }
  function draw() {
    const q = clean(input.value), words = q.split(/\s+/);
    const pool = source();
    const recent = store.get("recentPages",[]);
    const rank = a => clean(a.title).startsWith(q) ? 2 : clean(a.title).includes(q) ? 1 : 0;
    items = q ? pool.filter(a => {
      const corpus = clean([a.title, a.sub, a.keywords].join(" "));
      return words.every(w => corpus.includes(w));
    }).sort((a,b) => rank(b)-rank(a)) :
      [...recent.map(id => pool.find(x => x.route === id)).filter(Boolean), ...pool.filter(x => !recent.includes(x.route))];
    selected = 0;
    list.innerHTML = items.slice(0,60).map((a,i) =>
      `<button type="button" id="choice-${i}" data-index="${i}" role="option" tabindex="-1">
        ${icon(a.id)}<span><strong>${esc(a.title)}</strong><small>${esc(a.sub)}</small></span>${icon("arrow")}</button>`).join("") ||
      '<p class="muted">Aucun résultat. Essaie un nom plus court.</p>';
    list.scrollTop = 0;
    select(0);
  }
  function select(index) {
    const buttons = $$("button",list);
    input.removeAttribute("aria-activedescendant");
    if (!buttons.length) return;
    selected = (index + buttons.length) % buttons.length;
    buttons.forEach((b,i) => b.setAttribute("aria-selected", String(i===selected)));
    input.setAttribute("aria-activedescendant",buttons[selected].id);
    buttons[selected].scrollIntoView({block:"nearest"});
  }
  function choose(i) {
    const target = items[i];
    if (!target) return;
    dialog.close();
    if (target.native) { hubWindow.postMessage("nav:"+target.native); return; }
    if (location.hash !== "#/"+target.route) go("#/"+target.route);
  }
  function setup() {
    dialog = $("#finder");
    dialog.innerHTML = `<div class="finder-field">${icon("catalog")}
      <input type="search" role="combobox" aria-controls="choices" aria-expanded="true" autofocus autocomplete="off"
        aria-label="Rechercher dans le Hub" placeholder="Projet, discussion, tâche, outil…" >
      <button aria-label="Fermer">${icon("close")}</button></div>
      <div id="choices" role="listbox" aria-label="Résultats de la recherche"></div>
      <div class="finder-foot" role="status"></div>`;
    input = $("input",dialog);
    list = $("#choices",dialog);
    input.oninput = draw;
    input.onkeydown = e => {
      if (e.isComposing) return;
      if (e.key === "Enter") { e.preventDefault(); choose(selected); }
      if (/^Arrow(Down|Up)$/.test(e.key)) { e.preventDefault(); select(selected + (e.key==="ArrowDown"?1:-1)); }
    };
    list.onclick = e => {
      const b = e.target.closest("button");
      if (b) choose(+b.dataset.index);
    };
    $(".finder-field button",dialog).onclick = () => dialog.close();
    dialog.onclick = e => {
      if (e.target !== dialog) return;
      const r = dialog.getBoundingClientRect();
      if (e.clientX<r.left || e.clientX>r.right || e.clientY<r.top || e.clientY>r.bottom) dialog.close();
    };
    document.addEventListener("keydown", e => {
      if ((e.ctrlKey || e.metaKey) && e.key.toLowerCase()==="k" && !e.shiftKey && !e.altKey) {
        e.preventDefault();
        if (dialog.open) dialog.close(); else open();
      }
    });
    document.addEventListener("click", e => { if (e.target.closest("[data-find]")) open(); });
  }
  function open() {
    if (!S.sys || $(".modal-bg")) return;
    const instance = ++batch;
    $("#more").close();
    models = S.local || [];
    runs = [];
    input.value = "";
    dialog.showModal();
    input.focus({preventScroll:true});
    draw();
    const foot = $(".finder-foot",dialog);
    foot.textContent = "Chargement des modèles et des résultats…";
    Promise.allSettled([localModels(true),api.get("/runs")]).then(([local,history]) => {
      if (instance !== batch || !dialog.open) return;
      const before = items[selected];
      if (local.status==="fulfilled") models = local.value;
      if (history.status==="fulfilled") runs = history.value;
      draw();
      if (before) select(Math.max(0,items.findIndex(i => i.route === before.route && i.native === before.native)));
      foot.textContent = local.status==="rejected" || history.status==="rejected"
        ? "Recherche partielle · PC indisponible" : `${models.length} modèles · ${runs.length} exécutions · Sur ce PC`;
    });
  }
  function remember(page) {
    if (!NAV.some(([id]) => id === page) || page === "dashboard") return;
    const previous = store.get("recentPages",[]);
    store.set("recentPages",[page,...previous.filter(p => p !== page)].slice(0,4));
  }
  return { setup, open, remember };
})();
